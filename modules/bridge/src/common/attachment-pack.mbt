///|
pub const MaxPackedAttachments : Int32 = 256

///|
pub const MaxPackedTotalBytes : Int32 = 67108864

///|
fn read_u32_le(bytes : Bytes, offset : Int32) -> Int32 raise @failure.Failure {
  guard offset >= 0 && offset + 4 <= bytes.length() else {
    @failure.reject(
      "invalid-attachment", "Truncated attachment envelope header",
    )
  }
  let b0 = bytes[offset].to_int()
  let b1 = bytes[offset + 1].to_int()
  let b2 = bytes[offset + 2].to_int()
  let b3 = bytes[offset + 3].to_int()
  let value = b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
  guard value >= 0 else {
    @failure.reject("invalid-attachment", "Attachment length overflow")
  }
  value
}

///|
/// Unpacks `[u32le count][u32le nameLen, utf8 name, u32le dataLen, bytes]...`.
pub fn unpack_named_attachments(
  bytes : Bytes,
  max_count~ : Int32 = MaxPackedAttachments,
  max_total_bytes~ : Int32 = MaxPackedTotalBytes,
) -> Map[String, Bytes] raise @failure.Failure {
  let result : Map[String, Bytes] = Map([])
  if bytes.is_empty() {
    return result
  }
  guard bytes.length() <= max_total_bytes else {
    @failure.reject("limit-exceeded", "Packed attachments exceed byte budget")
  }
  let count = read_u32_le(bytes, 0)
  guard count <= max_count else {
    @failure.reject("limit-exceeded", "Packed attachment count exceeds budget")
  }
  let mut cursor = 4
  for _ in 0..<count {
    let name_len = read_u32_le(bytes, cursor)
    cursor += 4
    guard name_len >= 1 &&
      name_len <= 256 &&
      cursor + name_len <= bytes.length() else {
      @failure.reject("invalid-attachment", "Invalid attachment name length")
    }
    let name_bytes = bytes[cursor:cursor + name_len].to_owned()
    cursor += name_len
    let name = @utf8.decode(name_bytes) catch {
      _ =>
        @failure.reject("invalid-attachment", "Invalid UTF-8 attachment name")
    }
    guard !result.contains(name) else {
      @failure.reject(
        "invalid-attachment",
        "Duplicate attachment name: " + name,
      )
    }
    let data_len = read_u32_le(bytes, cursor)
    cursor += 4
    guard data_len <= bytes.length() - cursor else {
      @failure.reject("invalid-attachment", "Truncated attachment payload")
    }
    result[name] = bytes[cursor:cursor + data_len].to_owned()
    cursor += data_len
  }
  guard cursor == bytes.length() else {
    @failure.reject(
      "invalid-attachment", "Trailing bytes in attachment envelope",
    )
  }
  result
}

///|
/// Unpacks `[u32le count][u32le dataLen, bytes]...`.
pub fn unpack_indexed_attachments(
  bytes : Bytes,
  max_count~ : Int32 = MaxPackedAttachments,
  max_total_bytes~ : Int32 = MaxPackedTotalBytes,
) -> Array[Bytes] raise @failure.Failure {
  let result : Array[Bytes] = []
  if bytes.is_empty() {
    return result
  }
  guard bytes.length() <= max_total_bytes else {
    @failure.reject("limit-exceeded", "Packed attachments exceed byte budget")
  }
  let count = read_u32_le(bytes, 0)
  guard count <= max_count else {
    @failure.reject("limit-exceeded", "Packed attachment count exceeds budget")
  }
  let mut cursor = 4
  for _ in 0..<count {
    let data_len = read_u32_le(bytes, cursor)
    cursor += 4
    guard data_len <= bytes.length() - cursor else {
      @failure.reject("invalid-attachment", "Truncated attachment payload")
    }
    result.push(bytes[cursor:cursor + data_len].to_owned())
    cursor += data_len
  }
  guard cursor == bytes.length() else {
    @failure.reject(
      "invalid-attachment", "Trailing bytes in attachment envelope",
    )
  }
  result
}
