///|
struct Source {
  size : Int64
  read_at : (Int64, Int32) -> BytesView raise @failure.Failure
}

///|
fn Source::memory(bytes : Bytes) -> Source {
  {
    size: bytes.length().to_int64(),
    read_at: (offset, length) => {
      guard offset <= 2147483647L else {
        @failure.reject("malformed-package", "Truncated byte range")
      }
      span(bytes, offset.to_int(), length)
    },
  }
}

///|
fn Source::read(
  self : Source,
  offset : Int64,
  length : Int32,
) -> BytesView raise @failure.Failure {
  guard offset >= 0L &&
    length >= 0 &&
    offset <= self.size &&
    length.to_int64() <= self.size - offset else {
    @failure.reject(
      "malformed-package",
      "Truncated byte range",
      offset=fit_offset(offset),
    )
  }
  if length == 0 {
    return b""[:]
  }
  let bytes = (self.read_at)(offset, length)
  guard bytes.length() == length else {
    @failure.reject(
      "truncated-source",
      "Source returned an incomplete range",
      offset=fit_offset(offset),
    )
  }
  bytes
}

///|
fn Source::end_record(
  self : Source,
) -> (Int64, BytesView) raise @failure.Failure {
  guard self.size >= 22L else {
    @failure.reject("malformed-package", "Missing ZIP end record")
  }
  let last = self.size - 22L
  let end = self.read(last, 22)
  if u32(end, 0) == 0x06054b50U && u16(end, 20) == 0 {
    return (last, end)
  }
  let start = (last - 65535L).max(0L)
  let tail_length = (self.size - start).to_int()
  let tail = self.read(start, tail_length)
  let last_at = (last - start).to_int()
  for cursor = last_at - 1; cursor >= 0; cursor = cursor - 1 {
    if u32(tail, cursor) == 0x06054b50U &&
      u16(tail, cursor + 20) == tail.length() - cursor - 22 {
      return (start + cursor.to_int64(), tail[cursor:cursor + 22])
    }
  }
  @failure.reject("malformed-package", "Missing ZIP end record")
}
