///|
/// Samples native drag geometry without leaving a candidate or changing history.
pub fn Session::preview_pointer_drag(
  self : Session,
  revision : Int32,
  layout_id : Int32,
  kind : String,
  dx : Double,
  dy : Double,
  handle : Int32,
  tolerance : Double,
  shift : Bool,
  center : Bool,
  probe : @layout.TextProbe,
  profile : Map[String, String],
  images : @layout.Images,
  save_scene? : (Bytes) -> Int32,
) -> Json raise @failure.Failure {
  guard kind is ("transform" | "adjustment" | "connector") else {
    @failure.reject("invalid-operation", "Unknown drag preview kind")
  }
  let view = self.current_view(layout_id)
  self.check_idle()
  let input_group = self.input_group
  let sequence = self.sequence
  defer {
    self.candidate = None
    self.view = Some(view)
    self.input_group = input_group
    self.sequence = sequence
  }
  let id = self.begin_gesture(revision, kind)
  if self.apply_drag(
      revision,
      id,
      dx,
      dy,
      handle,
      tolerance,
      shift,
      center,
      None,
    )
    is Some((lines, spacing, size)) {
    self.record_drag_snap(lines, spacing, size)
  }
  self.view = Some(view)
  let geometry = self.selection_geometry(layout_id)
  if kind != "transform" {
    guard self.preview_slide_drawing(
        self.current(),
        revision,
        probe,
        profile,
        images,
        save_scene?,
      )
      is Object(drawing) else {
      @failure.reject("invalid-operation", "Missing drag preview drawing")
    }
    drawing["geometry"] = geometry
    Json::object(drawing)
  } else {
    { "geometry": geometry }
  }
}
