///|
/// Resize in the object's visual axes. The opposite edge or corner stays fixed
/// on screen, including when the sheet's logical X axis runs right to left.
fn SheetObject::resize_from_handle(
  self : SheetObject,
  handle : Int32,
  dx : Double,
  dy : Double,
  rtl : Bool,
) -> @layout.Border raise @failure.Failure {
  let rect = self.rect
  guard self.shape is Some(_) || (rect.width > 0 && rect.height > 0) else {
    @failure.reject(
      "invalid-operation", "Expand collapsed object anchors before resizing",
    )
  }
  let (hx, hy) : (Double, Double) = match handle {
    1 => (-1, -1)
    2 => (1, -1)
    3 => (1, 1)
    4 => (-1, 1)
    5 => (0, -1)
    6 => (1, 0)
    7 => (0, 1)
    8 => (-1, 0)
    _ => @failure.reject("invalid-operation", "Unknown worksheet resize handle")
  }
  let (cos, sin) = match self.rotation_transform(rect) {
    None => (1.0, 0.0)
    Some(matrix) => (matrix.a, matrix.b)
  }
  let dw = hx * (cos * dx + sin * dy)
  let dh = hy * (cos * dy - sin * dx)
  let lock_aspect = (handle <= 4 && self.media is Some(_)) ||
    self.locks.any(node => flag(node, "noChangeAspect"))
  let (width, height) = if lock_aspect {
    guard rect.width > 0 && rect.height > 0 else {
      @failure.reject(
        "protected-content", "Collapsed shape aspect ratio is locked",
      )
    }
    let sx = dw / rect.width
    let sy = dh / rect.height
    let scale = 1.0 +
      (if hy == 0 || (hx != 0 && sx.abs() > sy.abs()) { sx } else { sy })
    let scale = scale
      .max((0.1 / rect.width).max(0.1 / rect.height))
      .min((14400.0 / rect.width).min(14400.0 / rect.height))
    (rect.width * scale, rect.height * scale)
  } else {
    let minimum = if self.kind() == "line" { 0.0 } else { 0.1 }
    (
      if hx == 0 {
        rect.width
      } else {
        (rect.width + dw).clamp(min=minimum, max=14400)
      },
      if hy == 0 {
        rect.height
      } else {
        (rect.height + dh).clamp(min=minimum, max=14400)
      },
    )
  }
  let local_x = hx * (width - rect.width) / 2
  let local_y = hy * (height - rect.height) / 2
  let shift_x = cos * local_x - sin * local_y
  {
    x: rect.x +
    (if rtl { -shift_x } else { shift_x }) +
    (rect.width - width) / 2,
    y: rect.y + sin * local_x + cos * local_y + (rect.height - height) / 2,
    width,
    height,
  }
}

///|
fn SheetObject::can_move(self : SheetObject) -> Bool {
  try !self.locks.any(node => flag(node, "noMove")) catch {
    @failure.Failure(..) => false
  }
}

///|
fn SheetObject::can_resize(self : SheetObject) -> Bool {
  try !self.locks.any(node => flag(node, "noResize")) catch {
    @failure.Failure(..) => false
  }
}

///|
fn SheetObject::write_motion_capabilities(
  self : SheetObject,
  fields : Map[String, Json],
) -> Unit {
  if !self.can_move() {
    fields["canMove"] = Json(false)
  }
  if !self.can_resize() {
    fields["canResize"] = Json(false)
  }
}
