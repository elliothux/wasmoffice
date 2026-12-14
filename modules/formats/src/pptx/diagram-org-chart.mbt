///|
fn diagram_org_chart_branches(
  layout : Tree,
  model : Ref,
) -> Map[String, String] raise @failure.Failure {
  let root = layout.root("layoutDef", uri=diagram_uri)
  let id = root.attribute("uniqueId").unwrap_or("")
  let branches : Map[String, String] = Map([])
  if !id.has_prefix(
      "urn:microsoft.com/office/officeart/2005/8/layout/orgChart1",
    ) {
    return branches
  }
  let layout_node = layout.one(root.id, "layoutNode", uri=diagram_uri)
  let direction = layout_node
    .bind(node => layout.one(node.id, "varLst", uri=diagram_uri))
    .bind(node => layout.one(node.id, "dir", uri=diagram_uri))
    .bind(node => node.attribute("val"))
    .unwrap_or("norm")
  let points = model.diagram_child("ptLst")
  for point in custom_geometry_children(points) {
    guard point.node.attribute("type") == Some("pres") &&
      point.child("prSet", uri=diagram_uri) is Some(props) &&
      props.node.attribute("presAssocID") is Some(content) &&
      props
      .child("presLayoutVars", uri=diagram_uri)
      .bind(vars => vars.child("hierBranch", uri=diagram_uri))
      .bind(item => item.node.attribute("val"))
      is Some(value) else {
      continue
    }
    let branch = match value {
      "l" | "r" => value
      "hang" if direction == "rev" => "hangReverse"
      "hang" => value
      "init" | "std" => continue
      _ =>
        @failure.reject(
          "unsupported-style", "Unknown SmartArt hierarchy branch",
        )
    }
    guard branches.get(content).map(item => item == branch).unwrap_or(true) else {
      @failure.reject(
        "unsupported-style", "Conflicting SmartArt hierarchy branches",
      )
    }
    branches[content] = branch
  }
  branches
}

///|
priv struct DiagramBranchBox {
  node : DiagramNode
  parent : String
  x : Double
  y : Double
}

///|
fn diagram_hanging_placements(
  roots : Array[DiagramNode],
  branches : Map[String, String],
) -> Array[DiagramPlacement] {
  let forest = diagram_forest(roots)
  let widths : Map[String, Double] = Map([])
  for i = forest.length() - 1; i >= 0; i = i - 1 {
    let (node, _, _) = forest[i]
    let width = if branches.contains(node.key) && !node.children.is_empty() {
      let lane = node.children.fold(init=1.0, (max, child) => {
        max.max(widths[child.key])
      })
      let assistants = node.children.fold(init=0.0, (sum, child) => {
        sum + (if child.kind == "asst" { widths[child.key] } else { 0.0 })
      })
      (lane * 2 + 1).max(assistants)
    } else {
      node.children
      .fold(init=0.0, (sum, child) => sum + widths[child.key])
      .max(1)
    }
    widths[node.key] = width
  }
  let boxes : Array[DiagramBranchBox] = []
  fn place(
    node : DiagramNode,
    parent : String,
    x : Double,
    y : Double,
  ) -> Double {
    let center = x + widths[node.key] / 2
    boxes.push({ node, parent, x: center - 0.5, y, })
    if branches.get(node.key) is Some(branch) {
      let mut row = y + 1
      let assistants = node.children.filter(child => child.kind == "asst")
      if !assistants.is_empty() {
        let span = assistants.fold(init=0.0, (sum, child) => {
          sum + widths[child.key]
        })
        let mut left = center - span / 2
        let mut bottom = row
        for child in assistants {
          bottom = bottom.max(place(child, node.key, left, row))
          left += widths[child.key]
        }
        row = bottom
      }
      let reports = node.children.filter(child => child.kind != "asst")
      let paired = branch == "hang" || branch == "hangReverse"
      let mut bottom = row
      for i, child in reports {
        let left = branch == "l" ||
          (branch == "hang" && i % 2 == 0) ||
          (branch == "hangReverse" && i % 2 != 0)
        let start = if left {
          center - 0.5 - widths[child.key]
        } else {
          center + 0.5
        }
        bottom = bottom.max(place(child, node.key, start, row))
        if !paired || i % 2 == 1 {
          row = bottom
        }
      }
      bottom
    } else {
      let mut left = x
      let mut bottom = y + 1
      for child in node.children {
        bottom = bottom.max(place(child, node.key, left, y + 1))
        left += widths[child.key]
      }
      bottom
    }
  }
  let mut width = 0.0
  let mut height = 1.0
  for root in roots {
    height = height.max(place(root, "", width, 0))
    width += widths[root.key]
  }
  boxes.map(box => {
    node: box.node,
    parent: box.parent,
    x: (box.x + 0.06) / width,
    y: (box.y + 0.08) / height,
    width: 0.88 / width,
    height: 0.72 / height,
  })
}
