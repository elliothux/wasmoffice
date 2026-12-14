///|
fn diagram_template(layout : Tree) -> String raise @failure.Failure {
  let id = layout
    .root("layoutDef", uri=diagram_uri)
    .attribute("uniqueId")
    .unwrap_or("")
  let office = "urn:microsoft.com/office/officeart/2005/8/layout/"
  guard id.has_prefix(office) else { return "" }
  let name = id[office.length():].split("#").next().unwrap_or("").to_owned()
  match name {
    "list1" | "vList3" | "vList5" | "bList2" => "list"
    "hList1" => "horizontal"
    "process1" | "hProcess6" | "hProcess7" | "hProcess9" => "process"
    "bProcess2" => "snake"
    "lProcess2" => "steps"
    "chevron2" => "chevron"
    "cycle1" | "cycle8" => "cycle"
    "hierarchy2" | "hierarchy4" | "orgChart1" => "hierarchy"
    "matrix1" => "matrix"
    "target2" | "target3" | "venn1" => "relationship"
    "pyramid1" | "pyramid2" => "pyramid"
    _ => ""
  }
}

///|
priv struct DiagramPlacement {
  node : DiagramNode
  parent : String
  x : Double
  y : Double
  width : Double
  height : Double
}

///|
fn diagram_forest(
  roots : Array[DiagramNode],
) -> Array[(DiagramNode, String, Int32)] {
  let result : Array[(DiagramNode, String, Int32)] = []
  fn visit(node : DiagramNode, parent : String, depth : Int32) -> Unit {
    result.push((node, parent, depth))
    for child in node.children {
      visit(child, node.key, depth + 1)
    }
  }
  for root in roots {
    visit(root, "", 0)
  }
  result
}

///|
fn diagram_tree_placements(
  roots : Array[DiagramNode],
) -> Array[DiagramPlacement] {
  let spans : Map[String, Double] = Map([])
  let forest = diagram_forest(roots)
  for i = forest.length() - 1; i >= 0; i = i - 1 {
    let (node, _, _) = forest[i]
    spans[node.key] = node.children
      .fold(init=0.0, (sum, child) => sum + spans[child.key])
      .max(1)
  }
  let depth = forest.fold(init=0, (max, item) => max.max(item.2))
  let row = 1.0 / (depth + 1).to_double()
  let width = 1.0 /
    roots.fold(init=0.0, (sum, root) => sum + spans[root.key]).max(1)
  let result : Array[DiagramPlacement] = []
  fn place(
    node : DiagramNode,
    parent : String,
    offset : Double,
    level : Int32,
  ) -> Unit {
    let span = spans[node.key] * width
    let x = offset + (span - width) / 2
    result.push({
      node,
      parent,
      x: x + width * 0.06,
      y: row * (level.to_double() + 0.08),
      width: width * 0.88,
      height: row * 0.72,
    })
    let mut left = offset
    for child in node.children {
      place(child, node.key, left, level + 1)
      left += spans[child.key] * width
    }
  }
  let mut left = 0.0
  for root in roots {
    place(root, "", left, 0)
    left += spans[root.key] * width
  }
  result
}

///|
fn diagram_template_placements(
  roots : Array[DiagramNode],
  kind : String,
  branches : Map[String, String],
) -> Array[DiagramPlacement] {
  if kind == "hierarchy" {
    return if branches.is_empty() {
      diagram_tree_placements(roots)
    } else {
      diagram_hanging_placements(roots, branches)
    }
  }
  let forest = diagram_forest(roots)
  let count = forest.length().to_double()
  forest.mapi((i, item) => {
    let index = i.to_double()
    let (x, y, width, height) : (Double, Double, Double, Double) = match kind {
      "cycle" => {
        let angle = index * 2 * @math.PI / count - @math.PI / 2
        let diameter = (1.5 / count).clamp(min=0.07, max=0.26)
        (
          (1.0 - diameter) * (1.0 + @math.cos(angle)) / 2,
          (1.0 - diameter) * (1.0 + @math.sin(angle)) / 2,
          diameter,
          diameter,
        )
      }
      "matrix" | "snake" => {
        let columns = count.sqrt().ceil().to_int()
        let rows = (count / columns.to_double()).ceil()
        let row = i / columns
        let column = if kind == "snake" && row % 2 != 0 {
          columns - i % columns - 1
        } else {
          i % columns
        }
        (
          (column.to_double() + 0.05) / columns.to_double(),
          (row.to_double() + 0.05) / rows,
          0.9 / columns.to_double(),
          0.9 / rows,
        )
      }
      "pyramid" => {
        let width = 0.18 + 0.82 * (index + 1) / count
        ((1.0 - width) / 2, (index + 0.04) / count, width, 0.92 / count)
      }
      "process" | "chevron" | "horizontal" | "steps" | "relationship" => {
        let top = if kind == "steps" {
          (count - index - 1) / count * 0.65
        } else {
          0.3
        }
        (
          (index + 0.04) / count,
          top,
          0.92 / count,
          if kind == "steps" {
            0.35
          } else {
            0.4
          },
        )
      }
      _ => {
        let indent = (item.2.to_double() * 0.07).min(0.4)
        (indent + 0.04, (index + 0.04) / count, 0.92 - indent, 0.92 / count)
      }
    }
    { node: item.0, parent: item.1, x, y, width, height, }
  })
}

///|
fn diagram_template_preset(kind : String, item : DiagramPlacement) -> String {
  match kind {
    "cycle" | "relationship" => "ellipse"
    "chevron" => "chevron"
    "pyramid" => if item.y < 0.05 { "triangle" } else { "trapezoid" }
    "hierarchy" => if item.node.kind == "asst" { "roundRect" } else { "rect" }
    "process" | "list" => "roundRect"
    _ => "rect"
  }
}

///|
fn diagram_template_style(
  styles : Tree,
  colors : Tree,
  root : Ref,
  node : DiagramNode,
) -> String {
  let match_label = root.tree.document
    .nodes()
    .iter()
    .find_first(item => {
      item.uri == diagram_uri &&
      item.name == "prSet" &&
      item.attribute("presAssocID") == Some(node.key) &&
      item
      .attribute("presStyleLbl")
      .map(label => label.has_prefix("node"))
      .unwrap_or(false)
    })
    .bind(item => item.attribute("presStyleLbl"))
  let candidates = [match_label.unwrap_or("node0"), "node0", "node1"]
  for label in candidates {
    let markup = Some(
      diagram_style_markup(
        diagram_named(styles, "styleLbl", label),
        diagram_named(colors, "styleLbl", label),
      ),
    ) catch {
      _ => None
    }
    if markup is Some(style) {
      return style
    }
  }
  // Some quick styles depend on nonflat effect matrices. Keep the source and use the slide theme.
  "<p:style><a:lnRef idx=\"0\"><a:schemeClr val=\"accent1\"/></a:lnRef><a:fillRef idx=\"0\"><a:schemeClr val=\"accent1\"/></a:fillRef><a:effectRef idx=\"0\"><a:schemeClr val=\"accent1\"/></a:effectRef><a:fontRef idx=\"minor\"><a:schemeClr val=\"lt1\"/></a:fontRef></p:style>"
}

///|
fn diagram_template_text(node : DiagramNode) -> String raise @failure.Failure {
  let body = node.source.child("t", uri=diagram_uri)
  let paragraphs = if body is Some(source) {
    source.tree
    .all(source.node.id, "p", uri=drawing_uri)
    .map(p => diagram_markup({ tree: source.tree, node: p, }))
    .join("")
  } else {
    ""
  }
  "<p:txBody><a:bodyPr anchor=\"ctr\" wrap=\"square\" lIns=\"0\" rIns=\"0\" tIns=\"0\" bIns=\"0\"/><a:lstStyle><a:lvl1pPr algn=\"ctr\"><a:defRPr sz=\"1600\"/></a:lvl1pPr></a:lstStyle>\{if paragraphs.is_empty() { "<a:p/>" } else { paragraphs }}</p:txBody>"
}
