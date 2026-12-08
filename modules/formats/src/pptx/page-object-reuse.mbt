///|
fn Session::read_edited_page(
  self : Session,
  slide : Slide,
  changes : Array[@xml.SourceChange],
) -> (Slide, @xml.Edit) raise @failure.Failure {
  let (document, edit) = slide.tree.document.edit_source(
    changes,
    defer_source=true,
  )
  let tree = Tree::new(slide.tree.part, document)
  let coordinates = slide.tree.coordinate_changes(changes)
  if coordinates {
    tree.size_checked = slide.tree.size_checked
    if slide.tree.shape_references is Some([]) {
      tree.shape_references = slide.tree.shape_references
    }
  }
  let candidate = read_slide(
    self.opc,
    self.main,
    self.cache,
    tree,
    index=self.source_index(slide.tree.part),
    date_time=self.date_time,
    parts=self.parts,
    media=self.media,
    reuse=self.reusable_page_objects(slide, tree, changes, coordinates),
  )
  if coordinates &&
    slide.object_index is Some(index) &&
    physical_equal(index.objects, slide.objects) &&
    index.connectors.is_empty() &&
    candidate.objects.length() == slide.objects.length() {
    let same_order = for i, object in candidate.objects {
      if object.id != slide.objects[i].id || object.source.node.name == "cxnSp" {
        break false
      }
    } nobreak {
      true
    }
    if same_order {
      candidate.object_index = Some({ ..index, objects: candidate.objects, })
    }
  }
  (candidate, edit)
}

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
  coordinates : Bool,
) -> Map[Int32, Object] raise @failure.Failure {
  guard self.slides.any(current => physical_equal(slide, current)) &&
    (coordinates || paint_scope(slide.tree) == paint_scope(next)) else {
    return Map([])
  }
  let parent = shape_tree(slide.tree)
  let next_parent = shape_tree(next).id
  let edited = Set([])
  for change in changes {
    let node = slide.tree.nodes[change.node]
    let child = if coordinates {
      // The validated attribute belongs to the node itself.
      let mut owner = node
      while owner.parent >= 0 && owner.parent != parent.id {
        owner = slide.tree.nodes[owner.parent]
      }
      if owner.parent == parent.id && owner.name == "sp" {
        Some(owner)
      } else {
        None
      }
    } else {
      let start = node.start + change.offset
      let end = start + change.length
      slide.tree.children[parent.id]
      .iter()
      .find_first(child => {
        child.name == "sp" && child.start < start && end < child.end
      })
    }
    guard child is Some(child) else { return Map([]) }
    edited.insert(child.id)
  }
  let result : Map[Int32, Object] = Map([], capacity=slide.objects.length())
  for object in slide.objects {
    let node = object.source.node
    if object.cacheable_paint() &&
      object.source.tree.part == slide.tree.part &&
      node.parent == parent.id &&
      !edited.contains(node.id) &&
      next.nodes.get(node.id) is Some(current) &&
      current.parent == next_parent &&
      node.end - node.start == current.end - current.start &&
      (
        coordinates ||
        physical_equal(node, current) ||
        slide.tree.document.source_view(node.start, node.end) ==
        next.document.source_view(current.start, current.end)
      ) {
      result[node.id] = object
    }
  }
  result
}
