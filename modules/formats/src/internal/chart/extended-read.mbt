///|
pub const ChartExUri : String = "http://schemas.microsoft.com/office/drawing/2014/chartex"

///|
pub const ChartExRelationship : String = "http://schemas.microsoft.com/office/2014/relationships/chartEx"

///|
pub struct ExtendedChart {
  kind : String
  subtotals : Set[Int32]
  colors : Array[String]
  gap : Double
  labels : Bool
}

///|
fn Ref::extended_child(self : Ref, name : String) -> Ref raise @failure.Failure {
  guard self.child(name, uri=ChartExUri) is Some(node) else {
    @failure.reject(
      "unsupported-chart",
      "Missing extended chart " + name,
      part=self.tree.part,
    )
  }
  node
}

///|
fn extended_dimension(data : Ref, kind : String) -> Ref? raise @failure.Failure {
  let dimensions = data.tree.children
    .get(data.node.id)
    .unwrap_or([])
    .filter(node => {
      node.uri == ChartExUri &&
      ["numDim", "strDim"].contains(node.name) &&
      node.attribute("type") == Some(kind)
    })
  guard dimensions.length() <= 1 else {
    @failure.reject("unsupported-chart", "Duplicate extended chart dimension")
  }
  dimensions.get(0).map(node => { tree: data.tree, node, })
}

///|
fn extended_points(dimension : Ref) -> Array[String] raise @failure.Failure {
  let level = dimension.extended_child("lvl")
  let count = number(level.node.attribute("ptCount").unwrap_or(""), 1, 256).to_int()
  let points = Array::make(count, "")
  let indices : Set[Int32] = Set([])
  for node in level.tree.all(level.node.id, "pt", uri=ChartExUri) {
    let index = number(
      node.attribute("idx").unwrap_or(""),
      0,
      (count - 1).to_double(),
    ).to_int()
    guard !indices.contains(index) else {
      @failure.reject(
        "unsupported-chart", "Duplicate extended chart point index",
      )
    }
    indices.insert(index)
    points[index] = node.text
  }
  points
}

///|
fn extended_series_title(series : Ref) -> String raise @failure.Failure {
  series
  .child("tx", uri=ChartExUri)
  .bind(tx => tx.child("txData", uri=ChartExUri))
  .bind(tx => tx.child("v", uri=ChartExUri))
  .map(node => node.node.text)
  .unwrap_or("")
}

///|
pub fn read_extended(
  opc : @opc.Package,
  part : String,
  parts : Map[String, @xml.Document],
  colors : Array[String],
) -> Resource raise @failure.Failure {
  let document = parts.get(part).unwrap_or_else(() => opc.xml(part))
  guard document.nodes().length() <= 16384 &&
    document.source().length() <= 1048576 else {
    @failure.reject(
      "limit-exceeded", "Extended chart XML exceeds layout limits",
    )
  }
  let tree = Tree::new(part, document)
  let root : Ref = { tree, node: tree.root("chartSpace", uri=ChartExUri), }
  let chart = root.extended_child("chart")
  let plot = chart.extended_child("plotArea")
  let region = plot.extended_child("plotAreaRegion")
  let sources = tree.all(region.node.id, "series", uri=ChartExUri)
  guard sources.length() <= 32 else {
    @failure.reject("limit-exceeded", "Extended chart exceeds 32 series")
  }
  let shown = sources.filter(node => {
    ![Some("1"), Some("true")].contains(node.attribute("hidden"))
  })
  guard shown is [series] &&
    series.attribute("layoutId") is Some("waterfall" | "funnel" as kind) else {
    @failure.reject(
      "unsupported-chart", "Extended chart requires one visible waterfall or funnel series",
    )
  }
  let series : Ref = { tree, node: series, }
  let binding = series.extended_child("dataId").node
    .attribute("val")
    .unwrap_or("")
  let chart_data = root.extended_child("chartData")
  let datasets = tree
    .all(chart_data.node.id, "data", uri=ChartExUri)
    .filter(node => node.attribute("id") == Some(binding))
  guard datasets is [data] && !binding.is_empty() else {
    @failure.reject("unsupported-chart", "Extended chart source is ambiguous")
  }
  let data : Ref = { tree, node: data, }
  guard extended_dimension(data, "val") is Some(values) &&
    values.node.name == "numDim" else {
    @failure.reject(
      "unsupported-chart", "Extended chart series requires numeric values",
    )
  }
  let values = extended_points(values).map(value => {
    if value.is_empty() {
      None
    } else {
      Some(line_real(value, -1.0e300, 1.0e300))
    }
  })
  let categories = match extended_dimension(data, "cat") {
    Some(categories) => extended_points(categories)
    None => Array::makei(values.length(), index => (index + 1).to_string())
  }
  let subtotals : Set[Int32] = Set([])
  if series
    .child("layoutPr", uri=ChartExUri)
    .bind(layout => layout.child("subtotals", uri=ChartExUri))
    is Some(subtotal) {
    for node in tree.all(subtotal.node.id, "idx", uri=ChartExUri) {
      let index = number(
        node.attribute("val").unwrap_or(""),
        0,
        (values.length() - 1).to_double(),
      ).to_int()
      subtotals.insert(index)
    }
  }
  let title = chart
    .child("title", uri=ChartExUri)
    .map(title => {
      document
      .nodes()
      .filter(node => {
        node.start >= title.node.opening_end &&
        node.end <= title.node.closing_start &&
        node.uri == drawing_uri &&
        node.name == "t"
      })
      .map(node => node.text)
      .join("")
    })
    .unwrap_or("")
  let legend = match
    chart
    .child("legend", uri=ChartExUri)
    .bind(legend => legend.node.attribute("pos")) {
    Some("t") => "top"
    Some("b") => "bottom"
    Some("l") => "left"
    Some("r") => "right"
    _ => "none"
  }
  let labels = series
    .child("dataLabels", uri=ChartExUri)
    .bind(labels => labels.child("visibility", uri=ChartExUri))
    .map(visibility => {
      [Some("1"), Some("true")].contains(visibility.node.attribute("value"))
    })
    .unwrap_or(false)
  let gap = tree
    .all(plot.node.id, "axis", uri=ChartExUri)
    .filter_map(axis => {
      let axis : Ref = { tree, node: axis, }
      axis
      .child("catScaling", uri=ChartExUri)
      .bind(scale => scale.node.attribute("gapWidth"))
    })
    .get(0)
    .map(value => line_real(value, 0, 5))
    .unwrap_or(0.5)
  let data : @layout.ChartData = {
    kind: if kind == "waterfall" {
      "column"
    } else {
      "bar"
    },
    hole_size: None,
    title,
    label: "",
    legend,
    categories,
    series: [{ name: extended_series_title(series), values, }],
  }
  data.validate()
  let link_id = chart_data.extended_child("externalData").node
    .attribute("id", uri=relationship_uri)
    .unwrap_or("")
  let workbook = link(opc, part, link_id, "package", parts)
  {
    part,
    workbook,
    data,
    native_pie: None,
    extended: Some({ kind, subtotals, colors, gap, labels, }),
    combination: None,
  }
}
