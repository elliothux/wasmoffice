///|
pub fn worksheet_color_valid(color : String) -> Bool {
  color.length() == 6 &&
  color
  .iter()
  .all(c => {
    (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')
  })
}

///|
pub fn WorksheetChart::color(self : WorksheetChart, index : Int32) -> String {
  self.colors.get(index).unwrap_or_else(() => @layout.chart_color(index))
}

///|
pub fn is_bar_point_chart(kind : String) -> Bool {
  [
    "column", "bar", "stackedColumn", "stackedBar", "percentStackedColumn", "percentStackedBar",
  ].contains(kind)
}

///|
fn worksheet_point_colors(
  root : Ref,
  data : @layout.ChartData,
) -> Map[(Int32, Int32), String] raise @failure.Failure {
  let plot = chart_child(chart_child(root, "chart"), "plotArea")
  let bars = chart_child(plot, "barChart")
  let colors : Map[(Int32, Int32), String] = Map([])
  for series, source in bars.tree.all(bars.node.id, "ser", uri=chart_uri) {
    for node in bars.tree.all(source.id, "dPt", uri=chart_uri) {
      let point : Ref = { tree: bars.tree, node, }
      line_fields(point, ["idx", "spPr"])
      let identity = chart_child(point, "idx")
      line_fields(identity, [], attributes=["val"])
      let raw = identity.node.attribute("val").unwrap_or("")
      let index = @string.parse_int(raw) catch {
        _ => @failure.reject("unsupported-chart", "Invalid chart point index")
      }
      let key = (series, index)
      let properties = chart_child(point, "spPr")
      line_fields(properties, ["solidFill", "ln"], uri=drawing_uri)
      let fill = properties.child("solidFill", uri=drawing_uri)
      let outline = properties.child("ln", uri=drawing_uri)
      guard index >= 0 &&
        index < data.series[series].values.length() &&
        !colors.contains(key) &&
        point.tree.children.get(point.node.id).unwrap_or([]).length() == 2 &&
        properties.tree.children.get(properties.node.id).unwrap_or([]).length() ==
        (if outline is Some(_) { 2 } else { 1 }) &&
        fill is Some(fill) &&
        fill.child("srgbClr", uri=drawing_uri) is Some(rgb) &&
        [point, identity, properties, fill, rgb].all(element => {
          element.node.text.trim().is_empty()
        }) else {
        @failure.reject(
          "unsupported-chart", "Invalid or duplicate chart point style",
        )
      }
      if outline is Some(outline) {
        line_fields(outline, ["noFill"], uri=drawing_uri)
        guard outline.tree.children.get(outline.node.id).unwrap_or([]) is [node] &&
          outline.node.text.trim().is_empty() &&
          node.text.trim().is_empty() else {
          @failure.reject(
            "unsupported-chart", "Unsupported chart point outline",
          )
        }
        line_fields({ tree: outline.tree, node, }, [])
      }
      colors[key] = line_color(fill)
    }
  }
  colors
}

///|
fn worksheet_color(
  document : @xml.Document,
  parent : @xml.Node,
) -> String raise @failure.Failure {
  let color = document
    .nodes()
    .iter()
    .find_first(node => {
      node.start > parent.start &&
      node.end < parent.end &&
      node.uri == drawing_uri &&
      node.name == "srgbClr"
    })
    .bind(node => node.attribute("val"))
    .unwrap_or("")
  guard worksheet_color_valid(color) else {
    @failure.reject("unsupported-chart", "Chart palette requires RGB colors")
  }
  color
}

///|
fn worksheet_palette(
  document : @xml.Document,
  kind : String,
  native : Bool,
) -> Array[String] raise @failure.Failure {
  let series = document
    .nodes()
    .iter()
    .filter(node => node.uri == chart_uri && node.name == "ser")
    .to_array()
  if ["pie", "doughnut"].contains(kind) {
    guard series.get(0) is Some(first) else {
      @failure.reject("unsupported-chart", "Missing chart series")
    }
    let tree = Tree::new("chart.xml", document)
    let points = tree.all(first.id, "dPt", uri=chart_uri)
    guard points.length() <= 256 else {
      @failure.reject("limit-exceeded", "Chart palette exceeds point limit")
    }
    points.map(point => worksheet_color(document, point))
  } else if native {
    series.map(series => worksheet_color(document, series))
  } else {
    let tree = Tree::new("chart.xml", document)
    series.map(node => {
      let source : Ref = { tree, node, }
      let style = if kind == "scatter" {
        chart_child(chart_child(source, "marker"), "spPr")
      } else {
        chart_child(source, "spPr")
      }
      worksheet_color(document, style.node)
    })
  }
}

///|
fn WorksheetChart::palette_changes(
  self : WorksheetChart,
  document : @xml.Document,
) -> Array[@xml.SourceChange] raise @failure.Failure {
  let nodes = document.nodes()
  let series = nodes.filter(node => node.uri == chart_uri && node.name == "ser")
  let tree = Tree::new("chart.xml", document)
  let changes : Array[@xml.SourceChange] = []
  for index, series in series {
    if !self.point_colors.is_empty() {
      let xml = StringBuilder()
      for point in 0..<self.data.series[index].values.length() {
        if self.point_colors.get((index, point)) is Some(color) {
          // Editable bar series have no outline, whether the point inherits or overrides it.
          xml <+
            "<c:dPt><c:idx val=\"\{point}\"/><c:spPr><a:solidFill><a:srgbClr val=\"\{color}\"/></a:solidFill><a:ln><a:noFill/></a:ln></c:spPr></c:dPt>"
        }
      }
      let xml = xml.to_string()
      if !xml.is_empty() {
        let anchor = tree.one(series.id, "cat", uri=chart_uri).unwrap()
        changes.push({
          node: series.id,
          offset: anchor.start - series.start,
          length: 0,
          xml,
        })
      }
    }
    if self.data.kind == "pie" &&
      index > 0 &&
      tree.all(series.id, "dPt", uri=chart_uri).is_empty() &&
      self.colors
      .mapi((index, color) => color.to_lower() != @layout.chart_color(index))
      .any(value => value) {
      let anchor = tree.one(series.id, "cat", uri=chart_uri).unwrap()
      let count = self.layout_data().categories.length()
      let xml = Array::makei(count, index => {
        pie_point_markup(index, self.color(index))
      }).join("")
      changes.push({
        node: series.id,
        offset: anchor.start - series.start,
        length: 0,
        xml,
      })
    }
    let targets = if ["pie", "doughnut"].contains(self.data.kind) {
      tree
      .all(series.id, "dPt", uri=chart_uri)
      .mapi((index, node) => (node, self.color(index)))
    } else {
      [(series, self.color(index))]
    }
    for (target, color) in targets {
      for node in nodes {
        if node.start > target.start &&
          node.end < target.end &&
          node.uri == drawing_uri &&
          node.name == "srgbClr" {
          changes.push({
            node: node.parent,
            offset: node.start - nodes[node.parent].start,
            length: node.end - node.start,
            xml: "<a:srgbClr val=\"\{color}\"/>",
          })
        }
      }
    }
  }
  changes
}

///|
fn WorksheetChart::layout_data(self : WorksheetChart) -> @layout.ChartData {
  let count = self.data.series.fold(init=self.data.categories.length().max(1), (
    count,
    series,
  ) => count.max(series.values.length()))
  {
    ..self.data,
    categories: Array::makei(count, index => {
      self.data.categories
      .get(index)
      .unwrap_or(
        if self.data.kind == "scatter" {
          ""
        } else {
          (index + 1).to_string()
        },
      )
    }),
    series: self.data.series.map(series => {
      ..series,
      values: Array::makei(count, index => {
        series.values.get(index).bind(value => value)
      }),
    }),
  }
}
