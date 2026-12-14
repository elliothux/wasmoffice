///|
fn read_chart(
  opc : @opc.Package,
  source : Ref,
  parts : Map[String, @xml.Document],
  theme : Theme,
) -> @chart.Resource raise @failure.Failure {
  let frame = source.child("graphic").bind(g => g.child("graphicData")).unwrap()
  if frame.child("chart", uri=@chart.ChartExUri) is Some(reference) {
    let link = reference.node
      .attribute("id", uri=relationship_uri)
      .unwrap_or("")
    let part = @chart.link_type(
      opc,
      source.tree.part,
      link,
      @chart.ChartExRelationship,
      parts,
    )
    let colors = chart_theme_colors(theme)
    return @chart.read_extended(opc, part, parts, colors)
  }
  let link = frame.child("chart", uri=chart_uri).unwrap().node
    .attribute("id", uri=relationship_uri)
    .unwrap_or("")
  let part = @chart.link(opc, source.tree.part, link, "chart", parts)
  @chart.read(opc, part, parts) catch {
    @failure.Failure(code="unsupported-chart", ..) as original => {
      let document = parts.get(part).unwrap_or_else(() => opc.xml(part))
      let tree = Tree::new(part, document)
      let root = tree.root("chartSpace", uri=chart_uri)
      let chart = tree.one(root.id, "chart", uri=chart_uri)
      let plot = chart.bind(node => tree.one(node.id, "plotArea", uri=chart_uri))
      guard plot is Some(plot) else { raise original }
      let groups = tree.children
        .get(plot.id)
        .unwrap_or([])
        .filter(node => node.uri == chart_uri && node.name.has_suffix("Chart"))
      let cartesian = groups.length() >= 2 &&
        groups.all(node => {
          ["barChart", "areaChart", "lineChart"].contains(node.name)
        })
      let single_cartesian = groups is [{ name: "barChart" | "lineChart", .. }]
      guard cartesian ||
        single_cartesian ||
        groups.any(node => ["pieChart", "doughnutChart"].contains(node.name)) else {
        raise original
      }
      let mapping = theme.mapping.copy()
      if tree.one(root.id, "clrMapOvr", uri=chart_uri) is Some(node) {
        guard tree.children.get(node.id).unwrap_or([]).is_empty() &&
          node.attributes.all(a => {
            a.uri.is_empty() &&
            [
              "bg1", "tx1", "bg2", "tx2", "accent1", "accent2", "accent3", "accent4",
              "accent5", "accent6", "hlink", "folHlink",
            ].contains(a.name) &&
            theme.colors.contains(a.value)
          }) else {
          @failure.reject(
            "unsupported-chart", "Unsupported native chart color mapping",
          )
        }
        for attr in node.attributes {
          mapping[attr.name] = attr.value
        }
      }
      let theme = { ..theme, mapping, }
      let resolve = id => color_rgba(theme, { tree, node: tree.nodes[id], })
      if cartesian {
        @chart.read_combination(
          opc,
          part,
          parts,
          chart_theme_colors(theme),
          resolve,
        )
      } else if single_cartesian {
        @chart.read_native_cartesian_preview(
          opc,
          part,
          parts,
          chart_theme_colors(theme),
          resolve,
        ) catch {
          @failure.Failure(code="unsupported-chart", ..) => raise original
          error => raise error
        }
      } else {
        @chart.read_native_pie(opc, part, parts, resolve)
      }
    }
    error => raise error
  }
}

///|
fn chart_theme_colors(theme : Theme) -> Array[String] raise @failure.Failure {
  Array::makei(6, index => {
    let accent = "accent" + (index + 1).to_string()
    theme.colors
    .get(accent)
    .map(paint => color(theme, paint))
    .unwrap_or(@layout.chart_color(index))
  })
}

///|
fn Tree::namespace_uri(self : Tree, id : Int32, prefix : String) -> String? {
  for current = id; current >= 0; current = self.nodes[current].parent {
    if self.nodes[current].namespaces
      .iter()
      .find_first(binding => binding.0 == prefix)
      is Some((_, uri)) {
      return Some(uri)
    }
  }
  None
}

///|
fn Ref::chart_ex_alternate(
  self : Ref,
) -> (@xml.Node, @xml.Node)? raise @failure.Failure {
  guard self.node.uri == TransitionMarkupUri &&
    self.node.name == "AlternateContent" &&
    self.tree.children.get(self.node.id) is Some([choice, fallback]) &&
    choice.uri == TransitionMarkupUri &&
    choice.name == "Choice" &&
    fallback.uri == TransitionMarkupUri &&
    fallback.name == "Fallback" &&
    choice.attribute("Requires") is Some(requires) &&
    [
      Some("http://schemas.microsoft.com/office/drawing/2015/9/8/chartex"),
      Some("http://schemas.microsoft.com/office/drawing/2015/10/21/chartex"),
    ].contains(self.tree.namespace_uri(choice.id, requires)) &&
    self.tree.children.get(choice.id) is Some([chart]) &&
    self.tree.children.get(fallback.id) is Some([picture]) &&
    chart.uri == presentation_uri &&
    chart.name == "graphicFrame" &&
    picture.uri == presentation_uri &&
    picture.name == "pic" else {
    return None
  }
  let candidate : Ref = { tree: self.tree, node: chart, }
  guard candidate
    .child("graphic")
    .bind(g => g.child("graphicData"))
    .bind(data => data.child("chart", uri=@chart.ChartExUri))
    is Some(_) else {
    return None
  }
  let native = candidate
    .child("nvGraphicFramePr", uri=presentation_uri)
    .bind(properties => properties.child("cNvPr", uri=presentation_uri))
    .bind(identity => identity.node.attribute("id"))
  let fallback : Ref = { tree: self.tree, node: picture, }
  let image = fallback
    .child("nvPicPr", uri=presentation_uri)
    .bind(properties => properties.child("cNvPr", uri=presentation_uri))
    .bind(identity => identity.node.attribute("id"))
  guard native is Some(id) && image == Some(id) else { return None }
  Some((chart, picture))
}
