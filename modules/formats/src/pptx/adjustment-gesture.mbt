///|
priv struct AdjustmentHandle {
  name : String
  value : Double
  maximum : Double
  x : Double
  y : Double
  dx : Double
  dy : Double
}

///|
fn Object::adjustment_handles(self : Object) -> Array[AdjustmentHandle] {
  guard self.geometry is Some(g) && g.width > 0 && g.height > 0 else {
    return []
  }
  let w = g.width
  let h = g.height
  let side = w.min(h)
  if self.preset == "curvedRightArrow" {
    let guides = curved_right_arrow_guides(w, h, self.adjustments)
    return self
      .adjustment_values()
      .mapi((i, item) => {
        let (name, value, maximum) = item
        let (x, y) = guides.handles[i]
        let (dx, dy) = if i == 2 { (-side, 0.0) } else { (0.0, 1.0) }
        { name, value, maximum, x, y, dx, dy, }
      })
  }
  if math_symbol_shape(self.preset) {
    let guides = math_symbol_guides(self.preset, w, h, self.adjustments)
    return self
      .adjustment_values()
      .map(item => {
        let (name, value, maximum) = item
        let (x, y, dy) = match (self.preset, name) {
          ("mathPlus", _) => (0.0, guides.y2, -side / 2)
          (_, "adj1") => (0.0, guides.y1, -h)
          _ => (w, guides.y2, -h / 2)
        }
        { name, value, maximum, x, y, dx: 0, dy, }
      })
  }
  let (_, _, branch_head) = branched_arrow_adjustments(self.adjustments)
  let (elbow_shaft, elbow_head, _) = elbow_arrow_adjustments(
    self.preset,
    self.adjustments,
  )
  let elbow_left = w - side * (elbow_head + elbow_shaft / 2)
  let head = (side * self.adjustments.1)
    .max(0)
    .min((if vertical_arrow_shape(self.preset) { h } else { w }) / 2)
  self
  .adjustment_values()
  .map(item => {
    // ONLYOFFICE preset XY handles vary one guide linearly on its declared local axis.
    let (x, y, dx, dy) = match (self.preset, item.0) {
      ("donut", "adj") => (0.0, h / 2, side, 0.0)
      ("bentConnector3" | "curvedConnector3", "adj1") => (0.0, h / 2, w, 0.0)
      (
        "bentConnector4"
        | "bentConnector5"
        | "curvedConnector4"
        | "curvedConnector5",
        "adj1",
      ) => (0.0, h * self.adjustments.1 / 2, w, 0.0)
      ("bentConnector4" | "curvedConnector4", "adj2") =>
        (w * (1 + self.adjustments.0) / 2, 0.0, 0.0, h)
      ("bentConnector5" | "curvedConnector5", "adj2") =>
        (w * (self.adjustments.0 + self.adjustments.2) / 2, 0.0, 0.0, h)
      ("bentConnector5" | "curvedConnector5", "adj3") =>
        (0.0, h * (1 + self.adjustments.1) / 2, w, 0.0)
      ("rightArrow", "adj1") => (0.0, h / 2, 0.0, -h / 2)
      ("notchedRightArrow", "adj1") => (w, h / 2, 0.0, -h / 2)
      ("leftArrow", "adj1") => (w, h / 2, 0.0, -h / 2)
      ("upArrow", "adj1") => (w / 2, h, -w / 2, 0.0)
      ("downArrow", "adj1") => (w / 2, 0.0, -w / 2, 0.0)
      ("leftRightArrow", "adj1") => (w - head, h / 2, 0.0, -h / 2)
      ("upDownArrow", "adj1") => (w / 2, h - head, -w / 2, 0.0)
      ("rightArrow" | "notchedRightArrow", "adj2") => (w, 0.0, -side, 0.0)
      ("leftArrow", "adj2") => (0.0, 0.0, side, 0.0)
      ("upArrow", "adj2") => (0.0, 0.0, 0.0, side)
      ("downArrow", "adj2") => (0.0, h, 0.0, -side)
      ("leftRightArrow", "adj2") => (0.0, 0.0, side, 0.0)
      ("upDownArrow", "adj2") => (0.0, 0.0, 0.0, side)
      ("quadArrow" | "leftRightUpArrow", "adj1") =>
        (w / 2, side * branch_head, -side / 2, 0.0)
      ("quadArrow" | "leftRightUpArrow", "adj2") => (w / 2, 0.0, -side, 0.0)
      ("quadArrow" | "leftRightUpArrow", "adj3") => (w, 0.0, 0.0, side)
      ("leftUpArrow", "adj1") =>
        (elbow_left, h - side * elbow_head, 0.0, -side / 2)
      ("leftUpArrow" | "bentUpArrow", "adj2") => (w, 0.0, -2 * side, 0.0)
      ("leftUpArrow" | "bentUpArrow", "adj3") => (elbow_left, 0.0, 0.0, side)
      ("bentUpArrow", "adj1") => (0.0, h, 0.0, -side)
      (
        "snip1Rect"
        | "snip2SameRect"
        | "round1Rect"
        | "round2SameRect",
        "adj"
        | "adj1",
      ) => (w, 0.0, -side, 0.0)
      ("snip2DiagRect" | "round2DiagRect" | "snipRoundRect", "adj1") =>
        (0.0, 0.0, side, 0.0)
      ("snip2DiagRect" | "round2DiagRect" | "snipRoundRect", "adj2") =>
        (w, 0.0, -side, 0.0)
      ("snip2SameRect" | "round2SameRect", "adj2") => (0.0, h, side, 0.0)
      ("triangle", _) => (0.0, 0.0, w, 0.0)
      ("chevron" | "homePlate", _) => (w, 0.0, -side, 0.0)
      ("star5", _) => (w / 2, h / 2 * 1.10557, 0.0, -h * 1.10557)
      ("star7", _) => (w / 2, h / 2 * 1.05210, 0.0, -h * 1.05210)
      (
        "star4"
        | "star6"
        | "star8"
        | "star10"
        | "star12"
        | "star16"
        | "star24"
        | "star32",
        _,
      ) => (w / 2, h / 2, 0.0, -h)
      _ => (0.0, 0.0, side, 0.0)
    }
    {
      name: item.0,
      value: item.1,
      maximum: item.2,
      x: x + dx * item.1,
      y: y + dy * item.1,
      dx,
      dy,
    }
  })
}

///|
fn Session::adjustment_object(self : Session) -> Object raise @failure.Failure {
  guard self.selection.mode == "object" && self.selection.objects.length() == 1 else {
    @failure.reject(
      "invalid-operation", "Select one shape before dragging an adjustment",
    )
  }
  let object = self
    .source_slide(self.selection.slide)
    .object(self.selection.object)
  let reason = self.adjustment_reason(object)
  guard reason.is_empty() else { @failure.reject("protected-content", reason) }
  object
}

///|
fn Session::drag_adjustment(
  self : Session,
  candidate : Candidate,
  dx : Double,
  dy : Double,
  handle : Int32,
) -> Unit raise @failure.Failure {
  let object = self.adjustment_object()
  let geometry = object.geometry.unwrap()
  let inverse = geometry.matrix.inverse()
  let (x, y) = (
    inverse.a * dx + inverse.c * dy,
    inverse.b * dx + inverse.d * dy,
  )
  if object.custom is Some(custom) {
    let original = self.source_slide(self.selection.slide)
    let adjusted = custom.move_handle(geometry, handle - 1, (x, y))
    let objects = original.objects.copy()
    let index = objects.search_by(item => item.id == object.id).unwrap()
    objects[index] = { ..object, custom: Some(adjusted), }
    let slide = { ..original, objects, }.connector_bounds(original)
    self.candidate = Some({ ..candidate, slide, })
    self.view = None
    return
  }
  let handles = object.adjustment_handles()
  guard handle >= 1 && handle <= handles.length() else {
    @failure.reject("invalid-transform", "Select a shape adjustment handle")
  }
  let knob = handles[handle - 1]
  let axis = knob.dx * knob.dx + knob.dy * knob.dy
  let delta = if object.preset == "curvedRightArrow" && handle < 3 {
    object.curved_arrow_guide_delta(handle - 1, knob, y)
  } else if object.preset == "mathEqual" && handle == 1 && y != 0 {
    math_equal_thickness_at(
      geometry.height,
      object.adjustments.1,
      knob.value,
      knob.y + y,
    ) -
    knob.value
  } else {
    (knob.dx * x + knob.dy * y) / axis
  }
  let original = self.source_slide(self.selection.slide)
  let slide = if delta == 0 {
    original
  } else {
    let value = (knob.value + delta).max(0).min(knob.maximum)
    check_adjustment_value(value)
    let units = adjustment_units(value)
    let rounded = units.to_double() / 100000
    let (first, second, third) = object.adjustments
    let adjustments = match knob.name {
      "adj2" => (first, rounded, third)
      "adj3" => (first, second, rounded)
      _ => (rounded, second, third)
    }
    // An implicit guide can have a different effective value after coupling.
    if adjustments == object.adjustments ||
      (
        units == adjustment_units(knob.value) &&
        (
          math_symbol_shape(object.preset) ||
          object.adjustment_source(knob.name).2 is None
        )
      ) {
      original
    } else {
      let objects = original.objects.copy()
      let index = objects.search_by(item => item.id == object.id).unwrap()
      objects[index] = {
        ..object,
        adjustments,
        polyline: preset_polyline(object.preset, adjustments),
      }
      // Preset guides leave native transforms and group frames unchanged.
      let preview = { ..original, objects, }
      preview.connector_bounds(original)
    }
  }
  self.candidate = Some({ ..candidate, slide, })
  self.view = None
}

///|
fn Session::finish_adjustment(
  self : Session,
  candidate : Candidate,
  probe : @layout.TextProbe,
  profile : Map[String, String],
) -> (Slide, @xml.Edit)? raise @failure.Failure {
  let original = self.source_slide(self.selection.slide)
  let initial = original.object(self.selection.object)
  let changed = candidate.slide.object(self.selection.object)
  if initial.custom is Some(before) && changed.custom is Some(after) {
    let changes = initial.managed_adjustment_changes(before, after)
    return if changes.is_empty() {
      None
    } else {
      Some(
        self.prepare_fitted(
          original,
          changes,
          self.selection.objects,
          probe,
          profile,
        ),
      )
    }
  }
  guard initial.adjustments != changed.adjustments else { return None }
  let base = { ..self, candidate: None, }
  let changes : Array[@xml.SourceChange] = []
  let raw = fn(object : Object, name : String) {
    match name {
      "adj2" => object.adjustments.1
      "adj3" => object.adjustments.2
      _ => object.adjustments.0
    }
  }
  for (name, _, maximum) in initial.adjustment_values() {
    // Coupled guide limits change effective values without changing their source guides.
    if raw(initial, name) != raw(changed, name) {
      // Validate against the original limit before the source rounds to guide units.
      changes.append(
        base.adjust_shape(name, Some(raw(changed, name).min(maximum))),
      )
    }
  }
  if changes.is_empty() {
    None
  } else {
    Some(
      self.prepare_fitted(
        original,
        changes,
        self.selection.objects,
        probe,
        profile,
      ),
    )
  }
}

///|
fn Session::adjustment_geometry(
  self : Session,
) -> Array[Json] raise @failure.Failure {
  guard self.selection.mode == "object" && self.selection.objects.length() == 1 else {
    return []
  }
  let object = self.current().object(self.selection.object)
  guard self.adjustment_reason(object).is_empty() else { return [] }
  let matrix = object.geometry.unwrap().matrix
  if object.custom is Some(_) {
    return object
      .managed_adjustment_handles()
      .mapi((i, handle) => {
        let (x, y) = matrix.point(handle.x, handle.y)
        { "name": "guide-\{i + 1}", "x": x, "y": y }
      })
  }
  object
  .adjustment_handles()
  .map(handle => {
    let (x, y) = matrix.point(handle.x, handle.y)
    { "name": handle.name, "x": x, "y": y }
  })
}

///|
fn Object::curved_arrow_guide_delta(
  self : Object,
  index : Int32,
  knob : AdjustmentHandle,
  dy : Double,
) -> Double {
  guard dy != 0 && knob.maximum > 0 else { return 0 }
  let g = self.geometry.unwrap()
  let (shaft, width, head) = self.adjustments
  let ordinate = fn(value : Double) {
    let guides = if index == 0 {
      (value, width, head)
    } else {
      (shaft, value, head)
    }
    curved_right_arrow_guides(g.width, g.height, guides).handles[index].1
  }
  let mut low = 0.0
  let mut high = knob.maximum
  if index == 0 {
    // The shaft knob reverses direction when the head length reaches its native limit.
    // Stay on its original branch to keep the guide continuous under the pointer.
    let side = g.width.min(g.height)
    let cos = (head * side / g.width).clamp(min=0, max=1)
    let sin = ((1.0 - cos) * (1.0 + cos)).sqrt()
    let turn = ((2.0 * g.height / side - knob.maximum) * sin / (2.0 + sin)).clamp(
      min=0,
      max=knob.maximum,
    )
    if knob.value < turn || turn == knob.maximum {
      high = turn
    } else {
      low = turn
    }
  }
  let from = ordinate(low)
  let to = ordinate(high)
  guard from != to else { return 0 }
  let target = knob.y + dy
  let fraction = ((target - from) / (to - from)).clamp(min=0, max=1)
  let estimate = low + fraction * (high - low)
  // Each unclamped segment is affine. A width drag can cross a coupled guide limit.
  if index == 0 ||
    fraction == 0 ||
    fraction == 1 ||
    (ordinate(estimate) - target).abs() < 0.000001 {
    return estimate - knob.value
  }
  while high - low > 0.000005 {
    let mid = (low + high) / 2
    if (ordinate(mid) < target) == (from < to) {
      low = mid
    } else {
      high = mid
    }
  }
  (low + high) / 2 - knob.value
}
