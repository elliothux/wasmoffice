///|
pub fn Session::layout(
  self : Session,
  probe : @layout.TextProbe,
  profile : Map[String, String],
  images : @layout.Images,
) -> (Json, Bytes) raise @failure.Failure {
  let slide = self.current()
  let fonts = probe.font_info()
  let font_key = Json::array([Json(profile), Json(fonts)]).stringify()
  let key = Json::array([
    Json(self.revision),
    Json(slide.tree.part),
    Json(font_key),
  ]).stringify()
  if self.view is Some(view) && view.key == key {
    return (view.result, view.scene)
  }
  let cache = self.paint_reuse(slide, probe, font_key)
  let render_approximations = Set([])
  let (page, texts, diagnostics) = paint_slide(
    slide,
    self.width,
    self.height,
    probe,
    profile,
    self.view_tile_sizes(slide),
    cache=Some(cache),
    missing_glyphs=true,
    render_approximations~,
  )
  let document : @layout.PositionedDocument = {
    links: [],
    pages: [page],
    fonts,
  }
  let resources : Array[String] = []
  for key in slide.image_keys(visible_only=true) {
    if !resources.contains(images.get(key).identity) {
      resources.push(images.get(key).identity)
    }
  }
  guard self.sequence < 2147483647 else {
    @failure.reject("limit-exceeded", "Layout identity exhausted")
  }
  let regions = document.drawing(images, glyph_raster=FractionalGlyphs, probe~)
  @layout.append_bitmap_glyph_images(resources, regions)
  self.sequence += 1
  let result : Json = {
    "id": self.sequence,
    "revision": self.revision,
    "slide": slide.tree.part,
    "outlines": probe.drawing_outlines(regions),
    "images": resources,
    "diagnostics": diagnostics,
    "approximations": diagnostics.filter(message => {
      slide.approximations.contains(message) ||
      render_approximations.contains(message)
    }),
    "reusedObjects": cache.reused,
  }
  let (scene, blocks) = cache.encode(regions)
  self.paint_cache = Some({
    slide,
    main: self.main,
    parts: self.parts,
    media: self.media,
    probe,
    font_key,
    fragments: cache.next,
    scene: blocks,
  })
  self.view = Some({
    id: self.sequence,
    key,
    revision: self.revision,
    slide: slide.tree.part,
    texts,
    result,
    scene,
  })
  (result, scene)
}
