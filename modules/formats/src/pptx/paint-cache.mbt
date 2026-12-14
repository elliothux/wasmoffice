///|
priv struct PaintFragment {
  object : Object
  primitives : Array[@layout.PositionedPrimitive]
  texts : Array[TextGeometry]
  diagnostics : Array[String]
  approximations : Array[String]
  units : Int32
  effect_units : Int32
}

///|
priv struct PaintReuse {
  previous : Array[PaintFragment?]
  mut next : Array[PaintFragment?]
  sources : Array[Array[@layout.PositionedPrimitive]]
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
  fragments : Array[PaintFragment?]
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
      !run.source.map(slide_number_field).unwrap_or(false) &&
      !(run.paint.bind(paint => paint.fill) is Some(Picture(_, _, _, _, _)))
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
  object.adjustments == self.object.adjustments &&
  !managed_adjustments_changed(self.object, object) &&
  !connector_frame_changed(self.object.geometry.unwrap(), geometry) &&
  (
    physical_equal(self.object, object) ||
    source.tree.document.source_view(source.node.start, source.node.end) ==
    old.tree.document.source_view(old.node.start, old.node.end)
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
fn same_paint_parts(
  previous : Map[String, @xml.Document],
  current : Map[String, @xml.Document],
) -> Bool {
  fn diagram_paint_part(part : String, document : @xml.Document) -> Bool {
    let root = document.nodes()[0]
    part.has_prefix("ppt/diagrams/") &&
    (
      (root.name == "dataModel" && root.uri == diagram_uri) ||
      (root.name == "drawing" && root.uri == diagram_drawing_uri)
    )
  }
  fn compatible(
    before : Map[String, @xml.Document],
    after : Map[String, @xml.Document],
  ) -> Bool {
    before
    .iter()
    .all(pair => {
      match after.get(pair.0) {
        Some(document) =>
          physical_equal(document, pair.1) ||
          (
            diagram_paint_part(pair.0, pair.1) &&
            diagram_paint_part(pair.0, document)
          )
        None => diagram_paint_part(pair.0, pair.1)
      }
    })
  }
  compatible(previous, current) && compatible(current, previous)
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
      same_paint_parts(cache.parts, self.parts) &&
      same_part_values(cache.media, self.media) &&
      paint_scope(cache.slide.tree) == paint_scope(slide.tree) => Some(cache)
    _ => None
  }
  {
    previous: retained.map(cache => cache.fragments).unwrap_or([]),
    next: [],
    sources: Array(capacity=slide.objects.length()),
    scene: retained.map(cache => cache.scene),
    reused: 0,
  }
}

///|
fn PaintReuse::encode(
  self : PaintReuse,
  regions : Array[@layout.DrawingRegion],
) -> (Bytes, @layout.SceneBlockCache) {
  @layout.flat_scene_blocks(regions, self.sources, previous?=self.scene)
}
