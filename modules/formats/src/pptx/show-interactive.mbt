///|
fn Session::trigger_show_interaction(
  self : Session,
  show : ShowState,
  x : Double,
  y : Double,
) -> ShowState? raise @failure.Failure {
  guard !show.interactive.is_empty() && !show.paused && show.effect is None else {
    return None
  }
  let slide = self.slides[show.index]
  let state = show.animation_state()
  for object in slide.objects.rev() {
    guard !object.hidden && object.kind != "group" && object.geometry is Some(_) else {
      continue
    }
    let pose = state.get(object.id).unwrap_or(ShowObject::initial())
    if pose.opacity <= 0 {
      continue
    }
    let (px, py) = pose.matrix(object).inverse().point(x, y)
    if !object_hit(object, px, py, 0) {
      continue
    }
    let starts = show.interactive_starts.copy()
    let mut consumed = false
    let mut ready = show.ready
    for index, sequence in show.interactive {
      if !sequence.targets.contains(object.id) {
        continue
      }
      consumed = true
      if starts.get(index) is Some(previous) &&
        (
          sequence.restart == "never" ||
          (
            sequence.restart == "whenNotActive" &&
            show.elapsed < previous + sequence.span
          )
        ) {
        continue
      }
      let start = show.elapsed + sequence.delay
      starts[index] = start
      ready = ready.max(start + sequence.span)
    }
    return if consumed {
      Some({ ..show, interactive_starts: starts, ready, })
    } else {
      None
    }
  }
  None
}
