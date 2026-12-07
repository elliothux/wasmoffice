///|
fn Ref::rebase(self : Ref, tree : Tree) -> Ref {
  if self.tree.part == tree.part {
    { tree, node: tree.nodes[self.node.id], }
  } else {
    self
  }
}

///|
fn Object::rebase(self : Object, source : Ref) -> Object {
  let tree = source.tree
  fn format(pair : (Ref, Ref?)) -> (Ref, Ref?) {
    (pair.0.rebase(tree), pair.1.map(item => item.rebase(tree)))
  }
  {
    ..self,
    source,
    fill_source: self.fill_source.map(format),
    stroke_source: self.stroke_source.map(format),
    custom: self.custom.map(geometry => {
      ..geometry,
      source: geometry.source.rebase(tree),
    }),
    paragraphs: self.paragraphs.map(paragraph => {
      ..paragraph,
      source: paragraph.source.rebase(tree),
      runs: paragraph.runs.map(run => {
        ..run,
        source: run.source.map(item => item.rebase(tree)),
      }),
    }),
  }
}

///|
fn Session::reusable_page_objects(
  self : Session,
  slide : Slide,
  next : Tree,
  changes : Array[@xml.SourceChange],
) -> Map[Int32, Object] raise @failure.Failure {
  let result : Map[Int32, Object] = Map([])
  guard self.slides.any(current => physical_equal(slide, current)) &&
    paint_scope(slide.tree) == paint_scope(next) else {
    return result
  }
  let parent = shape_tree(slide.tree)
  let next_parent = shape_tree(next).id
  let edited = Set([])
  for change in changes {
    let node = slide.tree.nodes[change.node]
    let start = node.start + change.offset
    let end = start + change.length
    guard slide.tree.children[parent.id]
      .iter()
      .find_first(child => {
        child.name == "sp" && child.start < start && end < child.end
      })
      is Some(child) else {
      return result
    }
    edited.insert(child.id)
  }
  for object in slide.objects {
    let node = object.source.node
    if object.cacheable_paint() &&
      object.source.tree.part == slide.tree.part &&
      node.parent == parent.id &&
      !edited.contains(node.id) &&
      next.nodes.get(node.id) is Some(current) &&
      current.parent == next_parent &&
      node.end - node.start == current.end - current.start &&
      slide.tree.document.source()[node.start:node.end] ==
      next.document.source()[current.start:current.end] {
      result[node.id] = object
    }
  }
  result
}
