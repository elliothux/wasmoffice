///|
fn u64(data : BytesView, offset : Int32) -> Int64 raise @failure.Failure {
  let bytes = span(data, offset, 8)
  let mut value = 0L
  for i in 0..<8 {
    value = value | (bytes[i].to_int64() << (i * 8))
  }
  guard value >= 0L else {
    @failure.reject(
      "unsupported-package", "ZIP64 value exceeds signed 64-bit range",
    )
  }
  value
}

///|
fn put64(out : FixedArray[Byte], offset : Int32, value : Int64) -> Unit {
  for i in 0..<8 {
    out[offset + i] = ((value >> (i * 8)) & 0xffL).to_int().to_byte()
  }
}

///|
fn fit_offset(value : Int64) -> Int32 {
  if value >= 0L && value <= 2147483647L {
    value.to_int()
  } else {
    -1
  }
}

///|
/// Returns the entry budget clamped to a signed 32-bit parser cap.
pub fn Budget::entry_limit(self : Budget, cap : Int32) -> Int32 {
  fit_budget_i32(self.entry_bytes.min(cap.to_int64()))
}

///|
/// Fits a byte budget into the signed 32-bit limit used by in-memory parsers.
pub fn fit_budget_i32(value : Int64) -> Int32 {
  if value > 2147483647L {
    2147483647
  } else if value < 0L {
    0
  } else {
    value.to_int()
  }
}

///|
priv struct Zip64Values {
  compressed : Int64
  decoded : Int64
  offset : Int64
}

///|
/// Resolves ZIP32 fields. A 0xffffffff field is read from the ZIP64 extra in
/// the APPNOTE order: uncompressed size, compressed size, then local offset.
fn zip64_values(
  compressed32 : UInt32,
  decoded32 : UInt32,
  offset32 : UInt32,
  extra : BytesView?,
  base : Int64,
) -> Zip64Values raise @failure.Failure {
  let compressed_wide = compressed32 == 0xffffffffU
  let decoded_wide = decoded32 == 0xffffffffU
  let offset_wide = offset32 == 0xffffffffU
  let mut compressed = compressed32.to_int64()
  let mut decoded = decoded32.to_int64()
  let mut header_offset = offset32.to_int64()
  if compressed_wide || decoded_wide || offset_wide {
    guard extra is Some(data) else {
      @failure.reject(
        "malformed-package",
        "Missing ZIP64 sizes",
        offset=fit_offset(base),
      )
    }
    let mut at = 0
    if decoded_wide {
      guard at + 8 <= data.length() else {
        @failure.reject(
          "malformed-package",
          "Truncated ZIP64 extra field",
          offset=fit_offset(base),
        )
      }
      decoded = u64(data, at)
      at += 8
    }
    if compressed_wide {
      guard at + 8 <= data.length() else {
        @failure.reject(
          "malformed-package",
          "Truncated ZIP64 extra field",
          offset=fit_offset(base),
        )
      }
      compressed = u64(data, at)
      at += 8
    }
    if offset_wide {
      guard at + 8 <= data.length() else {
        @failure.reject(
          "malformed-package",
          "Truncated ZIP64 extra field",
          offset=fit_offset(base),
        )
      }
      header_offset = u64(data, at)
    }
  } else if extra is Some(data) && !data.is_empty() {
    guard data.length() == 16 else {
      @failure.reject(
        "malformed-package",
        "Local ZIP64 sizes differ from the directory",
        offset=fit_offset(base),
      )
    }
    let decoded64 = u64(data, 0)
    let compressed64 = u64(data, 8)
    let zeros = decoded64 == 0L && compressed64 == 0L
    guard zeros || (decoded64 == decoded && compressed64 == compressed) else {
      @failure.reject(
        "malformed-package",
        "Local ZIP64 sizes differ from the directory",
        offset=fit_offset(base),
      )
    }
  }
  { compressed, decoded, offset: header_offset, }
}

///|
priv struct ZipDirectory {
  count : Int64
  central_start : Int64
  central_size : Int64
}

///|
fn Source::zip_directory(
  self : Source,
  end : Int64,
  end_record : BytesView,
) -> ZipDirectory raise @failure.Failure {
  let disk = u16(end_record, 4)
  let disk_central = u16(end_record, 6)
  let entries_here = u16(end_record, 8)
  let entries_total = u16(end_record, 10)
  let central_size32 = u32(end_record, 12)
  let central_start32 = u32(end_record, 16)
  let zip64 = disk == 65535 ||
    disk_central == 65535 ||
    entries_here == 65535 ||
    entries_total == 65535 ||
    central_size32 == 0xffffffffU ||
    central_start32 == 0xffffffffU
  if !zip64 {
    guard disk == 0 && disk_central == 0 && entries_here == entries_total else {
      @failure.reject(
        "unsupported-package",
        "Multi-disk ZIP is unsupported",
        offset=fit_offset(end),
      )
    }
    let central_start = central_start32.to_int64()
    let central_size = central_size32.to_int64()
    if central_start <= end && central_size == end - central_start {
      return { count: entries_total.to_int64(), central_start, central_size, }
    }
    // A writer can add ZIP64 end records for one entry over 2^31-1 bytes
    // and still store the real directory offset in the classic end record.
  }
  guard end >= 20L else {
    @failure.reject("malformed-package", "Missing ZIP64 locator")
  }
  let locator = self.read(end - 20L, 20)
  guard u32(locator, 0) == 0x07064b50U else {
    @failure.reject(
      "malformed-package",
      "Missing ZIP64 locator",
      offset=fit_offset(end - 20L),
    )
  }
  guard u32(locator, 4) == 0U && u32(locator, 16) == 1U else {
    @failure.reject(
      "unsupported-package",
      "Multi-disk ZIP is unsupported",
      offset=fit_offset(end - 20L),
    )
  }
  let record_at = u64(locator, 8)
  let record = self.read(record_at, 56)
  guard u32(record, 0) == 0x06064b50U &&
    u32(record, 16) == 0U &&
    u32(record, 20) == 0U else {
    @failure.reject(
      "malformed-package",
      "Invalid ZIP64 end record",
      offset=fit_offset(record_at),
    )
  }
  let central_start = u64(record, 48)
  let central_size = u64(record, 40)
  guard central_start + central_size == record_at else {
    @failure.reject("malformed-package", "Invalid central directory range")
  }
  { count: u64(record, 32), central_start, central_size, }
}
