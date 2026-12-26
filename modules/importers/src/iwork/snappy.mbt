///|
/// Decodes one bounded raw Snappy block payload against `budget`.
/// Enforces strict varint length, copy-offset bounds, and cumulative inflate limits.
fn snappy_decompress(
  src : BytesView,
  budget : @common.ImportBudget,
  part : String,
) -> Bytes raise @failure.Failure {
  let len = src.length()
  guard len > 0 else {
    @failure.reject("malformed-package", "Empty Snappy block", part~)
  }
  let mut pos = 0
  let mut expected_u64 = 0UL
  let mut shift = 0
  let mut got_len = false
  for _ in 0..<5 {
    guard pos < len else {
      @failure.reject(
        "malformed-package",
        "Truncated Snappy uncompressed length varint",
        part~,
      )
    }
    let b = src[pos].to_uint64()
    pos += 1
    if shift == 28 && b > 0x0FUL {
      @failure.reject(
        "malformed-package",
        "Overflowing Snappy uncompressed length varint",
        part~,
      )
    }
    expected_u64 = expected_u64 | ((b & 0x7FUL) << shift)
    if (b & 0x80UL) == 0UL {
      got_len = true
      break
    }
    shift += 7
  }
  guard got_len else {
    @failure.reject("malformed-package", "Invalid Snappy varint length", part~)
  }
  let rem = budget.remaining_inflate().min(budget.entry_bytes)
  guard expected_u64 <= 2_147_483_647UL &&
    expected_u64.reinterpret_as_int64() <= rem else {
    @failure.reject(
      "limit-exceeded",
      "Snappy block uncompressed length exceeds inflate budget",
      part~,
    )
  }
  let expected = expected_u64.to_int()
  let out : Array[Byte] = Array(capacity=expected)
  while pos < len {
    budget.charge_steps(1, part~)
    let tag = src[pos].to_int()
    pos += 1
    let kind = tag & 0x03
    if kind == 0 {
      // Literal
      let tag_len = (tag >> 2) & 0x3F
      let lit_len = if tag_len < 60 {
        tag_len + 1
      } else {
        let extra = tag_len - 59
        guard pos + extra <= len else {
          @failure.reject(
            "malformed-package",
            "Truncated Snappy literal length",
            part~,
          )
        }
        let mut v = 0
        for k = 0; k < extra; k = k + 1 {
          v = v | (src[pos + k].to_int() << (k * 8))
        }
        pos += extra
        v + 1
      }
      guard lit_len > 0 &&
        pos + lit_len <= len &&
        out.length() + lit_len <= expected else {
        @failure.reject(
          "malformed-package",
          "Snappy literal exceeds input or output bounds",
          part~,
        )
      }
      for k = 0; k < lit_len; k = k + 1 {
        out.push(src[pos + k])
      }
      pos += lit_len
    } else if kind == 1 {
      // Copy with 1-byte offset
      guard pos < len else {
        @failure.reject(
          "malformed-package",
          "Truncated Snappy 1-byte copy offset",
          part~,
        )
      }
      let copy_len = ((tag >> 2) & 0x07) + 4
      let offset = (((tag >> 5) & 0x07) << 8) | src[pos].to_int()
      pos += 1
      guard offset > 0 &&
        offset <= out.length() &&
        out.length() + copy_len <= expected else {
        @failure.reject(
          "malformed-package",
          "Invalid Snappy 1-byte copy offset or length",
          part~,
        )
      }
      for _ in 0..<copy_len {
        out.push(out[out.length() - offset])
      }
    } else if kind == 2 {
      // Copy with 2-byte offset
      guard pos + 2 <= len else {
        @failure.reject(
          "malformed-package",
          "Truncated Snappy 2-byte copy offset",
          part~,
        )
      }
      let copy_len = ((tag >> 2) & 0x3F) + 1
      let offset = src[pos].to_int() | (src[pos + 1].to_int() << 8)
      pos += 2
      guard offset > 0 &&
        offset <= out.length() &&
        out.length() + copy_len <= expected else {
        @failure.reject(
          "malformed-package",
          "Invalid Snappy 2-byte copy offset or length",
          part~,
        )
      }
      for _ in 0..<copy_len {
        out.push(out[out.length() - offset])
      }
    } else {
      // Copy with 4-byte offset
      guard pos + 4 <= len else {
        @failure.reject(
          "malformed-package",
          "Truncated Snappy 4-byte copy offset",
          part~,
        )
      }
      let copy_len = ((tag >> 2) & 0x3F) + 1
      let offset_u = src[pos].to_uint() |
        (src[pos + 1].to_uint() << 8) |
        (src[pos + 2].to_uint() << 16) |
        (src[pos + 3].to_uint() << 24)
      pos += 4
      guard offset_u > 0U &&
        offset_u <= out.length().reinterpret_as_uint() &&
        out.length() + copy_len <= expected else {
        @failure.reject(
          "malformed-package",
          "Invalid Snappy 4-byte copy offset or length",
          part~,
        )
      }
      let offset = offset_u.reinterpret_as_int()
      for _ in 0..<copy_len {
        out.push(out[out.length() - offset])
      }
    }
  }
  guard out.length() == expected else {
    @failure.reject(
      "malformed-package",
      "Snappy decoded length did not match declared size",
      part~,
    )
  }
  budget.charge_inflate(out.length().to_int64(), part~)
  Bytes::from_array(out)
}
