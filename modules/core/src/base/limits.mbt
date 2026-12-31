///|
/// Structured error raised when a byte input violates an explicit length bound.
#derive(Debug, Eq)
pub(all) suberror ByteLimitError {
  LengthExceeded(actual~ : Int, limit~ : Int)
  NegativeLimit(limit~ : Int)
}

///|
/// Verify that `input.length()` does not exceed `limit`.
///
/// Raises `NegativeLimit` when `limit < 0`, or `LengthExceeded` when
/// `input.length() > limit`.
pub fn check_byte_length(input : Bytes, limit : Int) -> Int raise ByteLimitError {
  if limit < 0 {
    raise NegativeLimit(limit~)
  }
  let actual = input.length()
  if actual > limit {
    raise LengthExceeded(actual~, limit~)
  }
  actual
}
