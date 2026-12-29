///|
/// C-12: Measure exact text selection bounding rectangles in slide logical points
/// using the same `paint_slide` + `text_selection_polygons` engine as `selectionPptx`,
/// without mutating active slide, selection, revision, or history.
pub fn Session::measure_text_range(
  self : Session,
  slide_1based : Int32,
  object_path : String,
  start_utf16 : Int32,
  end_utf16 : Int32,
  probe? : @layout.TextProbe,
) -> Array[Json] raise @failure.Failure {
  self.check()
  let slide_count = self.slides.length()
  guard slide_1based >= 1 && slide_1based <= slide_count else {
    @failure.reject(
      "invalid-slide",
      "Slide index \{slide_1based} outside 1..\{slide_count}",
    )
  }
  guard start_utf16 >= 0 && end_utf16 >= 0 && start_utf16 <= end_utf16 else {
    @failure.reject(
      "invalid-selection", "Text range requires 0 <= startUtf16 <= endUtf16",
    )
  }
  let target_part = self.slides[slide_1based - 1].tree.part
  let slide = self.source_slide(target_part)
  let paths = slide_object_paths(slide)
  let mut matched : Object? = None
  for obj in slide.objects {
    if paths.get(obj.id) == Some(object_path) {
      matched = Some(obj)
      break
    }
  }
  guard matched is Some(object) else {
    @failure.reject(
      "invalid-object",
      "Object path not found on slide \{slide_1based}: " + object_path,
      part=target_part,
    )
  }
  let text_len = object.text().length()
  guard end_utf16 <= text_len else {
    @failure.reject(
      "invalid-selection",
      "Text range endUtf16 \{end_utf16} exceeds object text length \{text_len}",
      part=target_part,
    )
  }
  if start_utf16 == end_utf16 {
    return []
  }
  let owns_probe = probe is None
  let effective_probe = match probe {
    Some(p) => p
    None => @layout.TextProbe::new()
  }
  defer (if owns_probe { effective_probe.close() })
  let (_, texts, _) = paint_slide(
    slide,
    self.width,
    self.height,
    effective_probe,
    self.tile_sizes(slide),
    missing_glyphs=true,
  )
  guard texts.iter().find_first(text => text.object == object.id)
    is Some(geometry) else {
    return []
  }
  let out : Array[Json] = []
  for poly in text_selection_polygons(geometry, start_utf16, end_utf16) {
    if poly.is_empty() {
      continue
    }
    let mut min_x = poly[0].0
    let mut max_x = poly[0].0
    let mut min_y = poly[0].1
    let mut max_y = poly[0].1
    for i in 1..<poly.length() {
      let (px, py) = poly[i]
      if px < min_x {
        min_x = px
      }
      if px > max_x {
        max_x = px
      }
      if py < min_y {
        min_y = py
      }
      if py > max_y {
        max_y = py
      }
    }
    out.push({
      "x": Json(min_x),
      "y": Json(min_y),
      "width": Json(max_x - min_x),
      "height": Json(max_y - min_y),
    })
  }
  out
}
