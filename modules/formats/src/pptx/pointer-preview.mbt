///|
pub fn Session::commit_pointer_drag(
  self : Session,
  revision : Int32,
  kind : String,
  dx : Double,
  dy : Double,
  handle : Int32,
  tolerance : Double,
  shift : Bool,
  center : Bool,
  start : (Double, Double)?,
  probe : @layout.TextProbe,
  profile : Map[String, String],
) -> Json raise @failure.Failure {
  guard kind is ("transform" | "connector" | "adjustment") else {
    @failure.reject("invalid-operation", "Unknown drag gesture kind")
  }
  let view = self.view
  let input_group = self.input_group
  let sequence = self.sequence
  let id = self.begin_gesture(revision, kind)
  errdefer {
    self.candidate = None
    self.view = view
    self.input_group = input_group
    self.sequence = sequence
  }
  if self.apply_drag(
      revision, id, dx, dy, handle, tolerance, shift, center, start,
    )
    is Some((lines, spacing, size)) {
    self.record_drag_snap(lines, spacing, size)
  }
  self.finish(revision, id, probe, profile)
}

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
  start? : (Double, Double),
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
      revision, id, dx, dy, handle, tolerance, shift, center, start,
    )
    is Some((lines, spacing, size)) {
    self.record_drag_snap(lines, spacing, size)
  }
  self.view = Some(view)
  let geometry = self.selection_geometry(layout_id)
  let slide = self.current()
  let group_rotation = kind == "transform" &&
    handle == 9 &&
    start is Some(_) &&
    self.selection.objects.length() == 1 &&
    slide.object(self.selection.object).kind == "group"
  if kind != "transform" || group_rotation {
    guard self.preview_slide_drawing(
        slide,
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
