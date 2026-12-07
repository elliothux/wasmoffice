///|
priv struct PaintFragment {
  object : Object
  primitives : Array[@layout.PositionedPrimitive]
  texts : Array[TextGeometry]
  diagnostics : Array[String]
  units : Int32
}

///|
priv struct PaintReuse {
  previous : Map[String, PaintFragment]
  next : Map[String, PaintFragment]
  scene : @layout.SceneBlockCache?
  mut reused : Int32
}

///|
priv struct SlidePaintCache {
  slide : Slide
  main : Tree
  parts : Map[String, @xml.Document]
  media : Map[String, Bytes]
  probe : @layout.TextProbe
  font_key : String
  fragments : Map[String, PaintFragment]
  scene : @layout.SceneBlockCache
}

///|
fn Object::cacheable_paint(self : Object) -> Bool {
  // Text tied to field values and SmartArt may change without changing this shape's XML.
  self.source.node.name == "sp" &&
  self.parent.is_empty() &&
  self.diagram_font is None &&
  self.chart is None &&
  self.table is None &&
  self.image is None &&
  self.metafile is None &&
  self.paragraphs.all(paragraph => {
    paragraph.runs.all(run => {
      !run.has_date_source() &&
      !run.source.map(slide_number_field).unwrap_or(false)
    })
  })
}

///|
fn PaintFragment::matches(
  self : PaintFragment,
  object : Object,
  geometry : Geometry,
) -> Bool {
  let source = object.source
  let old = self.object.source
  object.cacheable_paint() &&
  source.tree.part == old.tree.part &&
  source.node.id == old.node.id &&
  object.diagnostic == self.object.diagnostic &&
  object.geometry_missing == self.object.geometry_missing &&
  !connector_frame_changed(self.object.geometry.unwrap(), geometry) &&
  (
    physical_equal(self.object, object) ||
    source.tree.document.source()[source.node.start:source.node.end] ==
    old.tree.document.source()[old.node.start:old.node.end]
  )
}

///|
fn paint_scope(
  tree : Tree,
) -> (String, ReadOnlyArray[(String, String)], ReadOnlyArray[(String, String)]) raise @failure.Failure {
  let root = tree.document.nodes()[0]
  let mapping = match tree.one(root.id, "clrMap", uri=presentation_uri) {
    Some(node) => Some(node)
    None => tree.one(root.id, "clrMapOvr", uri=presentation_uri)
  }
  let mapping = mapping.map(node => source_xml({ tree, node, })).unwrap_or("")
  (mapping, root.namespaces, shape_tree(tree).namespaces)
}

///|
fn Session::paint_reuse(
  self : Session,
  slide : Slide,
  probe : @layout.TextProbe,
  font_key : String,
) -> PaintReuse raise @failure.Failure {
  let retained = match self.paint_cache {
    Some(cache) if slide.tree.part == cache.slide.tree.part &&
      physical_equal(cache.main, self.main) &&
      physical_equal(cache.probe, probe) &&
      cache.font_key == font_key &&
      same_part_values(cache.parts, self.parts) &&
      same_part_values(cache.media, self.media) &&
      paint_scope(cache.slide.tree) == paint_scope(slide.tree) => Some(cache)
    _ => None
  }
  {
    previous: retained.map(cache => cache.fragments).unwrap_or(Map([])),
    next: Map([]),
    scene: retained.map(cache => cache.scene),
    reused: 0,
  }
}

///|
fn PaintReuse::encode(
  self : PaintReuse,
  regions : Array[@layout.DrawingRegion],
) -> (Bytes, @layout.SceneBlockCache) {
  let sources = Map([])
  for fragment in self.next.values() {
    if fragment.primitives.get(0) is Some(@layout.SceneBoundary(node)) {
      sources[node] = fragment.primitives
    }
  }
  @layout.flat_scene_blocks(regions, sources, previous?=self.scene)
}
