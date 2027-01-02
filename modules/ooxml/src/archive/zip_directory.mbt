///|
/// EOCD, ZIP64 extra-field, and central-directory range helpers for `ZipArchive`.

///|
fn find_zip64_extra(
  data : BytesView,
  offset : Int32,
  length : Int32,
) -> BytesView? raise @base.CoreError {
  ignore(check_span(data, offset, length))
  let end = offset + length
  let mut found : BytesView? = None
  for cursor = offset; cursor < end; {
    guard end - cursor >= 4 else {
      raise @base.CorruptFormat(part="zip", reason="truncated ZIP extra field")
    }
    let id = read_u16_le(data, cursor)
    let field_len = read_u16_le(data, cursor + 2)
    guard field_len <= end - cursor - 4 else {
      raise @base.CorruptFormat(
        part="zip",
        reason="invalid ZIP extra field length",
      )
    }
    if id == ZIP64_EXTRA_ID {
      guard found is None else {
        raise @base.CorruptFormat(
          part="zip",
          reason="duplicate ZIP64 extra field",
        )
      }
      found = Some(data[cursor + 4:cursor + 4 + field_len])
    }
    continue cursor + 4 + field_len
  }
  found
}

///|
priv struct Zip64Sizes {
  compressed : Int32
  uncompressed : Int32
  local_offset : Int32
  is_zip64 : Bool
}

///|
fn resolve_zip64_sizes(
  compressed32 : UInt32,
  uncompressed32 : UInt32,
  offset32 : UInt32,
  extra : BytesView?,
  require_offset : Bool,
) -> Zip64Sizes raise @base.CoreError {
  let need_compressed = compressed32 == 0xffffffffU
  let need_uncompressed = uncompressed32 == 0xffffffffU
  let need_offset = require_offset && offset32 == 0xffffffffU
  let mut compressed = compressed32.to_uint64()
  let mut uncompressed = uncompressed32.to_uint64()
  let mut local_offset = offset32.to_uint64()
  let mut is_zip64 = false
  if need_compressed || need_uncompressed || need_offset {
    guard extra is Some(field) else {
      raise @base.CorruptFormat(
        part="zip",
        reason="missing required ZIP64 extra field",
      )
    }
    let mut at = 0
    if need_uncompressed {
      guard at + 8 <= field.length() else {
        raise @base.CorruptFormat(
          part="zip",
          reason="truncated ZIP64 uncompressed size",
        )
      }
      uncompressed = read_u64_le(field, at)
      at += 8
    }
    if need_compressed {
      guard at + 8 <= field.length() else {
        raise @base.CorruptFormat(
          part="zip",
          reason="truncated ZIP64 compressed size",
        )
      }
      compressed = read_u64_le(field, at)
      at += 8
    }
    if need_offset {
      guard at + 8 <= field.length() else {
        raise @base.CorruptFormat(
          part="zip",
          reason="truncated ZIP64 local header offset",
        )
      }
      local_offset = read_u64_le(field, at)
      at += 8
    }
    is_zip64 = true
  } else if extra is Some(field) && !field.is_empty() {
    guard field.length() == 16 else {
      raise @base.CorruptFormat(
        part="zip",
        reason="invalid local ZIP64 extra field size",
      )
    }
    let uncomp64 = read_u64_le(field, 0)
    let comp64 = read_u64_le(field, 8)
    let both_zero = uncomp64 == 0UL && comp64 == 0UL
    guard both_zero || (uncomp64 == uncompressed && comp64 == compressed) else {
      raise @base.CorruptFormat(
        part="zip",
        reason="local ZIP64 sizes conflict with ZIP32 fields",
      )
    }
    is_zip64 = true
  }
  Zip64Sizes::{
    compressed: u64_to_nonneg_int(compressed, "compressed_size"),
    uncompressed: u64_to_nonneg_int(uncompressed, "uncompressed_size"),
    local_offset: u64_to_nonneg_int(local_offset, "local_header_offset"),
    is_zip64,
  }
}

///|
priv struct EndDirectory {
  entry_count : Int32
  central_start : Int32
  central_size : Int32
  is_zip64 : Bool
}

///|
fn scan_tail_for_eocd(
  source : ByteSource,
  window_bytes : Int32,
  cancel : @base.CancellationToken,
) -> (Int32, Bytes, Bytes)? raise @base.CoreError {
  let size = source.length()
  let scan_start = (size - window_bytes).max(0)
  let tail_len = size - scan_start
  let tail = source.read(scan_start, tail_len)
  let last_rel = tail_len - 22
  for cursor = last_rel; cursor >= 0; cursor = cursor - 1 {
    if (cursor & 4095) == 0 {
      cancel.check()
    }
    if read_u32_le(tail, cursor) == SIG_EOCD {
      let comment_len = read_u16_le(tail, cursor + 20)
      if comment_len == tail_len - cursor - 22 {
        let eocd = tail[cursor:cursor + 22].to_owned()
        let comment = if comment_len == 0 {
          b""
        } else {
          tail[cursor + 22:cursor + 22 + comment_len].to_owned()
        }
        return Some((scan_start + cursor, eocd, comment))
      }
    }
  }
  None
}

///|
fn find_eocd(
  source : ByteSource,
  cancel : @base.CancellationToken,
) -> (Int32, Bytes, Bytes) raise @base.CoreError {
  cancel.check()
  let size = source.length()
  guard size >= 22 else {
    raise @base.CorruptFormat(
      part=source.source_id(),
      reason="truncated archive: smaller than EOCD",
    )
  }
  let last = size - 22
  let tail_min = source.read(last, 22)
  if read_u32_le(tail_min, 0) == SIG_EOCD && read_u16_le(tail_min, 20) == 0 {
    return (last, tail_min, b"")
  }
  // Probe the trailing 4 KiB first so archives with short comments avoid a 65 KiB read.
  if scan_tail_for_eocd(source, EOCD_PROBE_BYTES, cancel) is Some(found) {
    return found
  }
  if size > EOCD_PROBE_BYTES {
    if scan_tail_for_eocd(source, MAX_ZIP_COMMENT + 22, cancel) is Some(found) {
      return found
    }
  }
  raise @base.CorruptFormat(
    part=source.source_id(),
    reason="missing ZIP end of central directory",
  )
}

///|
fn read_directory_info(
  source : ByteSource,
  eocd_offset : Int32,
  eocd : Bytes,
) -> EndDirectory raise @base.CoreError {
  let disk = read_u16_le(eocd, 4)
  let disk_cd = read_u16_le(eocd, 6)
  let entries_here = read_u16_le(eocd, 8)
  let entries_total = read_u16_le(eocd, 10)
  let cd_size32 = read_u32_le(eocd, 12)
  let cd_offset32 = read_u32_le(eocd, 16)
  let sentinel = disk == 65535 ||
    disk_cd == 65535 ||
    entries_here == 65535 ||
    entries_total == 65535 ||
    cd_size32 == 0xffffffffU ||
    cd_offset32 == 0xffffffffU
  if !sentinel {
    guard disk == 0 && disk_cd == 0 && entries_here == entries_total else {
      raise @base.UnsupportedConstruct(
        reason="multi-disk ZIP archives are unsupported",
      )
    }
    let central_start = u64_to_nonneg_int(
      cd_offset32.to_uint64(),
      "central_dir_offset",
    )
    let central_size = u64_to_nonneg_int(
      cd_size32.to_uint64(),
      "central_dir_size",
    )
    if central_start <= eocd_offset &&
      central_size == eocd_offset - central_start {
      return EndDirectory::{
        entry_count: entries_total,
        central_start,
        central_size,
        is_zip64: false,
      }
    }
  }
  guard eocd_offset >= 20 else {
    raise @base.CorruptFormat(part="zip", reason="missing ZIP64 EOCD locator")
  }
  let locator = source.read(eocd_offset - 20, 20)
  guard read_u32_le(locator, 0) == SIG_ZIP64_LOCATOR else {
    raise @base.CorruptFormat(
      part="zip",
      reason="invalid ZIP64 EOCD locator signature",
    )
  }
  guard read_u32_le(locator, 4) == 0U && read_u32_le(locator, 16) == 1U else {
    raise @base.UnsupportedConstruct(
      reason="multi-disk ZIP64 archive is unsupported",
    )
  }
  let rec_offset = u64_to_nonneg_int(
    read_u64_le(locator, 8),
    "zip64_eocd_offset",
  )
  guard rec_offset >= 0 && rec_offset <= eocd_offset - 20 - 56 else {
    raise @base.CorruptFormat(part="zip", reason="invalid ZIP64 EOCD offset")
  }
  let rec = source.read(rec_offset, 56)
  guard read_u32_le(rec, 0) == SIG_ZIP64_EOCD else {
    raise @base.CorruptFormat(part="zip", reason="invalid ZIP64 EOCD signature")
  }
  let rec_size = read_u64_le(rec, 4)
  guard rec_size >= 44UL &&
    rec_size <= (eocd_offset - 20 - rec_offset - 12).to_uint64() else {
    raise @base.CorruptFormat(part="zip", reason="invalid ZIP64 EOCD size")
  }
  guard read_u32_le(rec, 16) == 0U && read_u32_le(rec, 20) == 0U else {
    raise @base.UnsupportedConstruct(
      reason="multi-disk ZIP64 EOCD is unsupported",
    )
  }
  let entries_here64 = read_u64_le(rec, 24)
  let entries_total64 = read_u64_le(rec, 32)
  guard entries_here64 == entries_total64 else {
    raise @base.CorruptFormat(part="zip", reason="ZIP64 entry count mismatch")
  }
  let central_size = u64_to_nonneg_int(
    read_u64_le(rec, 40),
    "zip64_central_dir_size",
  )
  let central_start = u64_to_nonneg_int(
    read_u64_le(rec, 48),
    "zip64_central_dir_offset",
  )
  guard central_start <= rec_offset &&
    central_size == rec_offset - central_start else {
    raise @base.CorruptFormat(
      part="zip",
      reason="invalid ZIP64 central directory range",
    )
  }
  EndDirectory::{
    entry_count: u64_to_nonneg_int(entries_total64, "zip64_entry_count"),
    central_start,
    central_size,
    is_zip64: true,
  }
}
