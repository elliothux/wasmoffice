///|
pub struct RangeInput {
  priv ranges : Map[(Int64, Int32), Bytes]
  priv mut retained : Int32
  priv mut peak : Int32
  priv mut needed : (Int64, Int32)?
}

///|
pub fn RangeInput::new() -> RangeInput {
  { ranges: Map([]), retained: 0, peak: 0, needed: None, }
}

///|
pub fn RangeInput::peak_bytes(self : RangeInput) -> Int32 {
  self.peak
}

///|
pub fn RangeInput::read(
  self : RangeInput,
  offset : Int64,
  length : Int32,
) -> BytesView raise @failure.Failure {
  if self.ranges.get((offset, length)) is Some(bytes) {
    return bytes[:]
  }
  if self.needed is None {
    self.needed = Some((offset, length))
  }
  self.require_ranges()
  @failure.reject(
    "truncated-source",
    "Source range is unavailable",
    offset=reported_offset(offset),
  )
}

///|
pub fn RangeInput::require_ranges(
  self : RangeInput,
) -> Unit raise @failure.Failure {
  if self.needed is Some((offset, length)) {
    // The host supplies this internal range before retrying the operation.
    @failure.reject(
      "source-range-required",
      "Source range required",
      part=range_part(offset, length),
      offset=reported_offset(offset),
    )
  }
}

///|
pub fn RangeInput::clear(self : RangeInput) -> Unit {
  self.ranges.clear()
  self.retained = 0
  self.needed = None
}

///|
pub fn RangeInput::supply(
  self : RangeInput,
  inputs : InputBytes,
  slot : RequestInt,
) -> Unit raise @failure.Failure {
  guard self.needed is Some((offset, length)) else {
    @failure.reject("invalid-operation", "No pending source range")
  }
  // A save verifies an entry and later copies it. The cap bounds resident
  // ranges; bytes already consumed can be read from the host again.
  while self.retained + length > 64 * 1024 * 1024 {
    let mut oldest : (Int64, Int32)? = None
    for key, _bytes in self.ranges {
      oldest = Some(key)
      break
    }
    guard oldest is Some(key) else { break }
    self.retained -= self.ranges[key].length()
    self.ranges.remove(key)
  }
  guard self.retained + length <= 64 * 1024 * 1024 else {
    @failure.reject(
      "limit-exceeded",
      "Source range budget exceeded",
      offset=reported_offset(offset),
    )
  }
  let bytes = inputs.read(slot, length)
  guard bytes.length() == length else {
    @failure.reject(
      "truncated-source",
      "Incomplete source range",
      offset=reported_offset(offset),
    )
  }
  self.ranges[(offset, length)] = bytes
  self.retained += length
  self.peak = self.peak.max(self.retained)
  self.needed = None
}

///|
fn reported_offset(offset : Int64) -> Int32 {
  if offset >= 0L && offset <= 2147483647L {
    offset.to_int()
  } else {
    -1
  }
}

///|
/// Offsets that fit in i32 keep the length-only part used by existing hosts.
fn range_part(offset : Int64, length : Int32) -> String {
  if offset >= 0L && offset <= 2147483647L {
    length.to_string()
  } else {
    "\{offset}:\{length}"
  }
}
