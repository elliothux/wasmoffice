///|
pub const MotionPathLength : Int32 = 8192

///|
priv struct MotionSample {
  x : Double
  y : Double
  distance : Double
}

///|
priv struct MotionPath {
  samples : Array[MotionSample]
}

///|
fn MotionSample::point(
  self : MotionSample,
  other : MotionSample,
  t : Double,
) -> (Double, Double) {
  (self.x + (other.x - self.x) * t, self.y + (other.y - self.y) * t)
}

///|
fn MotionPath::point(self : MotionPath, progress : Double) -> (Double, Double) {
  let first = self.samples[0]
  let last = self.samples.last().unwrap()
  if progress <= 0 {
    return (first.x, first.y)
  }
  if progress >= 1 {
    return (last.x, last.y)
  }
  let distance = progress * last.distance
  let mut left = 1
  let mut right = self.samples.length() - 1
  while left < right {
    let middle = left + (right - left) / 2
    if self.samples[middle].distance < distance {
      left = middle + 1
    } else {
      right = middle
    }
  }
  let end = self.samples[left]
  let start = self.samples[left - 1]
  let span = end.distance - start.distance
  start.point(
    end,
    if span == 0 {
      1
    } else {
      (distance - start.distance) / span
    },
  )
}

///|
fn MotionPath::push(
  self : MotionPath,
  x : Double,
  y : Double,
  subpath : Bool,
) -> Unit {
  let distance = match self.samples.last() {
    Some(last) =>
      if subpath {
        last.distance
      } else {
        let dx = last.x - x
        let dy = last.y - y
        last.distance + (dx * dx + dy * dy).sqrt()
      }
    None => 0
  }
  self.samples.push({ x, y, distance, })
}

///|
fn motion_space(c : UInt16) -> Bool {
  c == ' ' || c == '\t' || c == '\r' || c == '\n' || c == ','
}

///|
fn motion_digit(c : UInt16) -> Bool {
  c >= '0' && c <= '9'
}

///|
priv struct MotionCursor {
  mut index : Int32
}

///|
fn motion_number(
  source : String,
  cursor : MotionCursor,
) -> Double raise @failure.Failure {
  let length = source.length()
  while cursor.index < length && motion_space(source[cursor.index]) {
    cursor.index += 1
  }
  let start = cursor.index
  if cursor.index < length &&
    (source[cursor.index] == '-' || source[cursor.index] == '+') {
    cursor.index += 1
  }
  while cursor.index < length &&
        (motion_digit(source[cursor.index]) || source[cursor.index] == '.') {
    cursor.index += 1
  }
  if cursor.index + 1 < length &&
    (source[cursor.index] == 'e' || source[cursor.index] == 'E') &&
    (
      motion_digit(source[cursor.index + 1]) ||
      source[cursor.index + 1] == '-' ||
      source[cursor.index + 1] == '+'
    ) {
    cursor.index += 1
    if source[cursor.index] == '-' || source[cursor.index] == '+' {
      cursor.index += 1
    }
    while cursor.index < length && motion_digit(source[cursor.index]) {
      cursor.index += 1
    }
  }
  let value = @string.parse_double(source[start:cursor.index]) catch {
    _ => @failure.reject("malformed-pptx", "Invalid motion path coordinate")
  }
  guard value >= -100 && value <= 100 else {
    @failure.reject("limit-exceeded", "Motion path coordinate exceeds budget")
  }
  value
}

///|
fn parse_motion_path(
  source : String,
  width : Double,
  height : Double,
) -> MotionPath raise @failure.Failure {
  guard source.length() <= MotionPathLength else {
    @failure.reject("limit-exceeded", "Motion path exceeds 8192 code units")
  }
  let cursor : MotionCursor = { index: 0, }
  let path : MotionPath = { samples: [], }
  let mut x = 0.0
  let mut y = 0.0
  let mut start_x = 0.0
  let mut start_y = 0.0
  let mut commands = 0
  let mut ended = false
  while cursor.index < source.length() {
    let command = source[cursor.index]
    cursor.index += 1
    if motion_space(command) {
      continue
    }
    guard !ended && (commands > 0 || command == 'M' || command == 'm') else {
      @failure.reject(
        "malformed-pptx", "Motion path requires a leading move and final end",
      )
    }
    commands += 1
    guard commands <= 128 else {
      @failure.reject("limit-exceeded", "Motion path exceeds 128 commands")
    }
    let relative = command >= 'a' && command <= 'z'
    let dx = if relative { x } else { 0.0 }
    let dy = if relative { y } else { 0.0 }
    match command {
      'M' | 'm' | 'L' | 'l' => {
        x = dx + motion_number(source, cursor) * width
        y = dy + motion_number(source, cursor) * height
        let subpath = command == 'M' || command == 'm'
        if subpath {
          start_x = x
          start_y = y
        }
        path.push(x, y, subpath)
      }
      'C' | 'c' => {
        let a = dx + motion_number(source, cursor) * width
        let b = dy + motion_number(source, cursor) * height
        let c = dx + motion_number(source, cursor) * width
        let d = dy + motion_number(source, cursor) * height
        let end_x = dx + motion_number(source, cursor) * width
        let end_y = dy + motion_number(source, cursor) * height
        for i in 1..<=24 {
          let t = i.to_double() / 24
          let u = 1.0 - t
          path.push(
            u * u * u * x +
            3.0 * u * u * t * a +
            3.0 * u * t * t * c +
            t * t * t * end_x,
            u * u * u * y +
            3.0 * u * u * t * b +
            3.0 * u * t * t * d +
            t * t * t * end_y,
            false,
          )
        }
        x = end_x
        y = end_y
      }
      'Z' | 'z' => {
        x = start_x
        y = start_y
        path.push(x, y, false)
      }
      'E' | 'e' => ended = true
      _ => @failure.reject("malformed-pptx", "Unknown motion path command")
    }
    guard x.abs() <= width.max(1) * 100 && y.abs() <= height.max(1) * 100 else {
      @failure.reject("limit-exceeded", "Motion path extent exceeds budget")
    }
  }
  guard ended && path.samples.length() >= 2 else {
    @failure.reject("malformed-pptx", "Motion path is incomplete")
  }
  path
}
