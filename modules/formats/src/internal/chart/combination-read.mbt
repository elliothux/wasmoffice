///|
priv struct CombinationAxis {
  id : String
  side : String
  low : Double?
  high : Double?
  unit : Double?
  reversed : Bool
  hidden : Bool
  labels_hidden : Bool
  label_position : String?
  label_offset : Double
  grid : Bool
  percent : Bool
  text : @layout.TextStyle?
  pen : (String, Double)?
  grid_pen : (String, Double)?
}

///|
priv struct CombinationSeries {
  categories : Array[String]
  values : @layout.ChartSeries
  color : (String, Double)
  marker : Bool
  labels : Bool
}

///|
priv struct CombinationGroup {
  kind : String
  category_axis : String
  value_axis : String
  gap : Double
  overlap : Double
  series : Array[CombinationSeries]
}

///|
pub struct CombinationChart {
  priv axes : Map[String, CombinationAxis]
  priv groups : Array[CombinationGroup]
  priv background : String
  priv inner_plot : CombinationPlot?
}

///|
fn Ref::chart_value(
  self : Ref,
  name : String,
) -> String? raise @failure.Failure {
  self.child(name, uri=chart_uri).bind(item => item.node.attribute("val"))
}

///|
fn combination_kind(group : Ref) -> String raise @failure.Failure {
  let base = match group.node.name {
    "barChart" =>
      if group.chart_value("barDir") == Some("col") {
        "Column"
      } else {
        "Bar"
      }
    "areaChart" => "Area"
    "lineChart" => "Line"
    _ =>
      @failure.reject(
        "unsupported-chart", "Unsupported combination chart group",
      )
  }
  match
    group
    .chart_value("grouping")
    .unwrap_or(
      if base == "Column" || base == "Bar" {
        "clustered"
      } else {
        "standard"
      },
    ) {
    "standard" | "clustered" => base.to_lower()
    "stacked" => "stacked" + base
    "percentStacked" => "percentStacked" + base
    _ =>
      @failure.reject(
        "unsupported-chart", "Unsupported combination chart grouping",
      )
  }
}

///|
fn combination_axis(
  source : Ref,
  preview : Bool,
) -> CombinationAxis raise @failure.Failure {
  let scaling = chart_child(source, "scaling")
  guard scaling.child("logBase", uri=chart_uri) is None else {
    @failure.reject(
      "unsupported-chart", "Logarithmic combination chart axes require support",
    )
  }
  let id = source.chart_value("axId").unwrap_or("")
  let side = source.chart_value("axPos").unwrap_or("")
  guard !id.is_empty() && ["l", "r", "b", "t"].contains(side) else {
    @failure.reject(
      "unsupported-chart", "Invalid combination axis identity or side",
    )
  }
  {
    id,
    side,
    low: scaling
    .chart_value("min")
    .map(value => line_real(value, -1.0e300, 1.0e300)),
    high: scaling
    .chart_value("max")
    .map(value => line_real(value, -1.0e300, 1.0e300)),
    unit: source
    .chart_value("majorUnit")
    .map(value => line_real(value, 1.0e-300, 1.0e300)),
    reversed: scaling.chart_value("orientation") == Some("maxMin"),
    hidden: [Some("1"), Some("true")].contains(source.chart_value("delete")),
    labels_hidden: preview && source.chart_value("tickLblPos") == Some("none"),
    label_position: if preview {
      source.chart_value("tickLblPos")
    } else {
      None
    },
    label_offset: if preview {
      source
      .chart_value("lblOffset")
      .map(value => line_real(value, 0, 1000))
      .unwrap_or(100) /
      100
    } else {
      1
    },
    grid: source.child("majorGridlines", uri=chart_uri) is Some(_),
    percent: source
    .child("numFmt", uri=chart_uri)
    .bind(format => format.node.attribute("formatCode"))
    .map(value => value.contains("%"))
    .unwrap_or(false),
    text: if preview {
      source
      .child("txPr", uri=chart_uri)
      .bind(style => preview_style(() => line_text(style)))
    } else {
      None
    },
    pen: if preview {
      source
      .child("spPr", uri=chart_uri)
      .bind(style => preview_style(() => preview_pen(style)))
    } else {
      None
    },
    grid_pen: if preview {
      source
      .child("majorGridlines", uri=chart_uri)
      .bind(grid => grid.child("spPr", uri=chart_uri))
      .bind(style => preview_style(() => preview_pen(style)))
    } else {
      None
    },
  }
}

///|
fn combination_cache(
  source : Ref,
  numeric : Bool,
) -> Array[String] raise @failure.Failure {
  let reference_type = if numeric { "numRef" } else { "strRef" }
  let cache_type = if numeric { "numCache" } else { "strCache" }
  let literal_type = if numeric { "numLit" } else { "strLit" }
  let cache = if source.child(reference_type, uri=chart_uri) is Some(reference) {
    chart_child(reference, cache_type)
  } else {
    chart_child(source, literal_type)
  }
  chart_points(cache, numeric, allow_sparse=true)
}

///|
fn combination_series(
  source : Ref,
  group : Ref,
  kind : String,
  palette : Array[String],
  color : (Int32) -> (String, Double) raise @failure.Failure,
) -> CombinationSeries raise @failure.Failure {
  let index = number(source.chart_value("idx").unwrap_or(""), 0, 4294967295).to_int64()
  let fallback = (
    palette
    .get((index % 6).to_int())
    .unwrap_or(@layout.chart_color((index % 8).to_int())),
    1.0,
  )
  let fill = source
    .child("spPr", uri=chart_uri)
    .bind(properties => {
      if @layout.line_chart(kind) {
        properties.child("ln").bind(line => line.child("solidFill"))
      } else {
        properties.child("solidFill")
      }
    })
    .map(node => color(node.node.id))
    .unwrap_or(fallback)
  let values = combination_cache(chart_child(source, "val"), true).map(value => {
    if value.is_empty() {
      None
    } else {
      Some(line_real(value, -1.0e300, 1.0e300))
    }
  })
  let categories = source
    .child("cat", uri=chart_uri)
    .map(category => {
      combination_cache(
        category,
        category.child("numRef", uri=chart_uri) is Some(_) ||
        category.child("numLit", uri=chart_uri) is Some(_),
      )
    })
    .unwrap_or(Array::makei(values.length(), i => (i + 1).to_string()))
  let name = source
    .child("tx", uri=chart_uri)
    .map(title => {
      if title.child("v", uri=chart_uri) is Some(value) {
        value.node.text
      } else {
        let names = combination_cache(title, false)
        guard names is [name] else {
          @failure.reject(
            "unsupported-chart", "Combination series requires one title",
          )
        }
        name
      }
    })
    .unwrap_or("Series " + (index + 1).to_string())
  let labels = match source.child("dLbls", uri=chart_uri) {
    Some(_) as labels => labels
    None => group.child("dLbls", uri=chart_uri)
  }
  {
    categories,
    values: { name, values, },
    color: fill,
    marker: source
    .child("marker", uri=chart_uri)
    .map(marker => marker.chart_value("symbol") != Some("none"))
    .unwrap_or(group.chart_value("marker") == Some("1")),
    labels: labels
    .map(labels => labels.chart_value("showVal") == Some("1"))
    .unwrap_or(false),
  }
}

///|
pub fn read_combination(
  opc : @opc.Package,
  part : String,
  parts : Map[String, @xml.Document],
  palette : Array[String],
  color : (Int32) -> (String, Double) raise @failure.Failure,
) -> Resource raise @failure.Failure {
  read_cartesian(opc, part, parts, palette, color, preview=false)
}

///|
pub fn read_native_cartesian_preview(
  opc : @opc.Package,
  part : String,
  parts : Map[String, @xml.Document],
  palette : Array[String],
  color : (Int32) -> (String, Double) raise @failure.Failure,
) -> Resource raise @failure.Failure {
  read_cartesian(opc, part, parts, palette, color, preview=true)
}

///|
fn read_cartesian(
  opc : @opc.Package,
  part : String,
  parts : Map[String, @xml.Document],
  palette : Array[String],
  color : (Int32) -> (String, Double) raise @failure.Failure,
  preview~ : Bool,
) -> Resource raise @failure.Failure {
  let document = parts.get(part).unwrap_or_else(() => opc.xml(part))
  guard document.nodes().length() <= 16384 &&
    document.source().length() <= 1048576 else {
    @failure.reject(
      "limit-exceeded", "Combination chart XML exceeds layout limits",
    )
  }
  let tree = Tree::new(part, document)
  let root : Ref = { tree, node: tree.root("chartSpace"), }
  let chart = chart_child(root, "chart")
  let plot = chart_child(chart, "plotArea")
  let children = tree.children.get(plot.node.id).unwrap_or([])
  let group_nodes = children.filter(node => {
    node.uri == chart_uri && node.name.has_suffix("Chart")
  })
  if preview {
    guard group_nodes is [group] &&
      ["barChart", "lineChart"].contains(group.name) &&
      (
        chart.child("title", uri=chart_uri) is None ||
        plot
        .child("catAx", uri=chart_uri)
        .bind(axis => axis.child("title", uri=chart_uri))
        is None
      ) &&
      [None, Some("gap")].contains(chart.chart_value("dispBlanksAs")) &&
      [None, Some("0"), Some("false")].contains(
        root
        .child("externalData", uri=chart_uri)
        .bind(data => data.chart_value("autoUpdate")),
      ) else {
      @failure.reject(
        "unsupported-chart", "Unsupported native Cartesian preview source",
      )
    }
  } else if group_nodes.length() < 2 || group_nodes.length() > 8 {
    @failure.reject(
      "unsupported-chart", "Combination chart requires two to eight groups",
    )
  }
  let axes : Map[String, CombinationAxis] = Map([])
  let types : Map[String, String] = Map([])
  for node in children {
    if node.uri == chart_uri && ["catAx", "valAx", "dateAx"].contains(node.name) {
      let axis = combination_axis({ tree, node, }, preview)
      guard !axes.contains(axis.id) && axes.length() < 4 else {
        @failure.reject(
          "unsupported-chart", "Combination chart axis identity is ambiguous",
        )
      }
      axes[axis.id] = axis
      types[axis.id] = node.name
    }
  }
  let groups = group_nodes.map(node => {
    let group : Ref = { tree, node, }
    let kind = combination_kind(group)
    let links = tree
      .all(node.id, "axId", uri=chart_uri)
      .map(node => node.attribute("val").unwrap_or(""))
    guard links.length() == 2 &&
      links.filter(id => types.get(id) == Some("valAx")) is [value_axis] &&
      links.filter(id => [Some("catAx"), Some("dateAx")].contains(types.get(id)))
      is [category_axis] else {
      @failure.reject(
        "unsupported-chart", "Combination chart group requires a category and value axis",
      )
    }
    let sources = tree.all(node.id, "ser", uri=chart_uri)
    guard !sources.is_empty() && sources.length() <= 32 else {
      @failure.reject(
        "limit-exceeded", "Combination chart group series exceeds limits",
      )
    }
    let gap = group
      .chart_value("gapWidth")
      .map(value => number(value, 0, 500) / 100)
      .unwrap_or(1.5)
    let overlap = group
      .chart_value("overlap")
      .map(value => number(value, -100, 100) / 100)
      .unwrap_or(0)
    {
      kind,
      category_axis,
      value_axis,
      gap,
      overlap,
      series: sources.map(node => {
        combination_series({ tree, node, }, group, kind, palette, color)
      }),
    }
  })
  guard groups.all(group => !@layout.horizontal_bar_chart(group.kind)) else {
    @failure.reject(
      "unsupported-chart", "Horizontal combination charts require support",
    )
  }
  let series = groups.map(group => group.series).flatten()
  let categories : Array[String] = series.fold(init=[], (longest, item) => {
    if item.categories.length() > longest.length() {
      item.categories
    } else {
      longest
    }
  })
  let legend = match
    chart
    .child("legend", uri=chart_uri)
    .bind(legend => legend.chart_value("legendPos")) {
    Some("t") => "top"
    Some("b") => "bottom"
    Some("l") => "left"
    Some("r" | "tr") => "right"
    _ => "none"
  }
  let title = if chart.child("title", uri=chart_uri) is Some(title) {
    if preview &&
      title.child("tx", uri=chart_uri) is None &&
      [None, Some("0"), Some("false")].contains(
        chart.chart_value("autoTitleDeleted"),
      ) &&
      title.node.attributes.is_empty() &&
      title.node.text.trim().is_empty() &&
      tree.children
      .get(title.node.id)
      .unwrap_or([])
      .all(node => {
        node.uri == chart_uri &&
        ["layout", "overlay", "spPr", "txPr"].contains(node.name)
      }) {
      let source = tree
        .all(group_nodes[0].id, "ser", uri=chart_uri)
        .get(0)
        .bind(node => tree.one(node.id, "tx", uri=chart_uri))
      if series is [item] && source is Some(_) && !item.values.name.is_empty() {
        item.values.name
      } else {
        "Diagram Title"
      }
    } else {
      chart_rich_title(chart)
    }
  } else {
    ""
  }
  let data : @layout.ChartData = {
    kind: if preview {
      groups[0].kind
    } else {
      "column"
    },
    hole_size: None,
    legend,
    title,
    label: "",
    categories,
    series: series.map(series => series.values),
  }
  data.validate_sources()
  let workbook = root
    .child("externalData", uri=chart_uri)
    .map(external => {
      link(
        opc,
        part,
        external.node.attribute("id", uri=relationship_uri).unwrap_or(""),
        "package",
        parts,
      )
    })
    .unwrap_or("")
  let background = root
    .child("spPr", uri=chart_uri)
    .bind(properties => properties.child("solidFill"))
    .map(fill => color(fill.node.id).0)
    .unwrap_or("ffffff")
  {
    part,
    workbook,
    data,
    native_pie: None,
    extended: None,
    combination: Some({
      groups,
      axes,
      background,
      inner_plot: if preview {
        preview_style(() => preview_inner_plot(plot))
      } else {
        None
      },
    }),
  }
}

///|
pub fn Resource::uses_cartesian_preview(self : Resource) -> Bool {
  self.combination.map(chart => chart.groups.length() == 1).unwrap_or(false)
}
