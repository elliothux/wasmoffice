///|
test "check_byte_length accepts inputs within and at exact limit" {
  let sample = b"hello"
  assert_eq(@base.check_byte_length(sample, 5), 5)
  assert_eq(@base.check_byte_length(sample, 8), 5)
  assert_eq(@base.check_byte_length(b"", 0), 0)
}

///|
test "check_byte_length rejects over-limit and negative-limit inputs" {
  try @base.check_byte_length(b"abcdef", 5) catch {
    err => assert_eq(err, @base.LengthExceeded(actual=6, limit=5))
  } noraise {
    _ => fail("expected LengthExceeded")
  }
  try @base.check_byte_length(b"", -1) catch {
    err => assert_eq(err, @base.NegativeLimit(limit=-1))
  } noraise {
    _ => fail("expected NegativeLimit")
  }
}
