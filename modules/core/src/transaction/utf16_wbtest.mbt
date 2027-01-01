///|
/// UTF-16 well-formedness and surrogate-pair boundary checks.
///
/// Boundary checks run in `O(1)`; full text validation runs in `O(|s|)`.

///|
/// Return whether `cu` is a UTF-16 high surrogate (`0xD800..=0xDBFF`).
fn is_high_surrogate(cu : Int32) -> Bool {
  cu >= 0xD800 && cu <= 0xDBFF
}

///|
/// Return whether `cu` is a UTF-16 low surrogate (`0xDC00..=0xDFFF`).
fn is_low_surrogate(cu : Int32) -> Bool {
  cu >= 0xDC00 && cu <= 0xDFFF
}

///|
/// Return whether `s` contains only valid UTF-16 code-unit sequences (no lone surrogates).
fn is_valid_utf16_text(s : String) -> Bool {
  let len = s.length()
  let mut i = 0
  while i < len {
    let cu = s.code_unit_at(i).to_int()
    if is_high_surrogate(cu) {
      if i + 1 >= len {
        return false
      }
      let next = s.code_unit_at(i + 1).to_int()
      if !is_low_surrogate(next) {
        return false
      }
      i += 2
    } else if is_low_surrogate(cu) {
      return false
    } else {
      i += 1
    }
  }
  true
}

///|
/// Raise `InvalidTarget` if `s` contains any lone UTF-16 surrogate in `O(|s|)`.
fn validate_utf16_text(s : String) -> Unit raise @base.CoreError {
  if !is_valid_utf16_text(s) {
    raise @base.InvalidTarget(reason="invalid UTF-16 surrogate sequence")
  }
}

///|
/// Return whether `offset` lies on a valid UTF-16 code-point boundary in `O(1)`.
fn is_utf16_boundary(s : String, offset : Int32) -> Bool {
  let len = s.length()
  if offset < 0 || offset > len {
    return false
  }
  if offset == 0 || offset == len {
    return true
  }
  !(is_high_surrogate(s.code_unit_at(offset - 1).to_int()) &&
  is_low_surrogate(s.code_unit_at(offset).to_int()))
}

///|
/// Raise `InvalidTarget` if `offset` splits a UTF-16 surrogate pair in `O(1)`.
fn require_utf16_boundary(
  s : String,
  offset : Int32,
  context~ : String,
) -> Unit raise @base.CoreError {
  if !is_utf16_boundary(s, offset) {
    raise @base.InvalidTarget(
      reason="\{context} offset \{offset} splits a UTF-16 surrogate pair",
    )
  }
}

///|
/// Raise `InvalidAnchor` if `offset` splits a UTF-16 surrogate pair in `O(1)`.
fn require_anchor_utf16_boundary(
  s : String,
  offset : Int32,
  node_id~ : @base.NodeId,
) -> Unit raise @base.CoreError {
  if !is_utf16_boundary(s, offset) {
    raise @base.InvalidAnchor(
      reason="anchor offset \{offset} splits a UTF-16 surrogate pair",
      node=node_id,
    )
  }
}
