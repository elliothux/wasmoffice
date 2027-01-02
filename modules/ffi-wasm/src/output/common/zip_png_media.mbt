///|
/// Minimal bounded ZIP reader for extracting PNG media parts (`word/media/*.png`,
/// `xl/media/*.png`) in `output-{docx,xlsx}` without importing `wasmoffice/ooxml`.

///|
const MAX_MEDIA_PART_BYTES : Int32 = 67_108_864

///|
fn zip_u16_le(bytes : Bytes, offset : Int32) -> Int32 {
  bytes[offset].to_int() | (bytes[offset + 1].to_int() << 8)
}

///|
fn zip_u32_le(bytes : Bytes, offset : Int32) -> UInt32 {
  bytes[offset].to_uint() |
  (bytes[offset + 1].to_uint() << 8) |
  (bytes[offset + 2].to_uint() << 16) |
  (bytes[offset + 3].to_uint() << 24)
}

///|
fn ascii_bytes_to_string(bytes : Bytes, offset : Int32, len : Int32) -> String {
  let sb = StringBuilder(capacity=len)
  for i in 0..<len {
    let b = bytes[offset + i].to_int()
    sb.write_char(b.unsafe_to_char())
  }
  sb.to_string()
}

///|
fn find_eocd(bytes : Bytes) -> Int32? {
  let len = bytes.length()
  if len < 22 {
    return None
  }
  let min_pos = if len > 65557 { len - 65557 } else { 0 }
  let mut pos = len - 22
  while pos >= min_pos {
    if bytes[pos] == b'\x50' &&
      bytes[pos + 1] == b'\x4B' &&
      bytes[pos + 2] == b'\x05' &&
      bytes[pos + 3] == b'\x06' {
      return Some(pos)
    }
    pos -= 1
  }
  None
}

///|
/// Scans a ZIP container for entries starting with `prefix` and ending with `.png`,
/// decoding valid non-interlaced PNGs into `OutputImageAsset` entries.
pub fn extract_zip_png_media(
  bytes : Bytes,
  prefix : String,
  cancel : @base.CancellationToken,
) -> ReadOnlyArray[@print.OutputImageAsset] raise @base.CoreError {
  guard find_eocd(bytes) is Some(eocd) else { return [] }
  let cd_entries = zip_u16_le(bytes, eocd + 10)
  let cd_offset_u = zip_u32_le(bytes, eocd + 16)
  if cd_offset_u > 0x7FFF_FFFFU || cd_offset_u == 0xFFFF_FFFFU {
    return []
  }
  let mut pos = cd_offset_u.reinterpret_as_int().to_int64()
  let len64 = bytes.length().to_int64()
  let lower_prefix = prefix.to_lower()
  let out : Array[@print.OutputImageAsset] = []
  for _ in 0..<cd_entries {
    cancel.check()
    if pos + 46L > len64 {
      break
    }
    let p = pos.to_int()
    if zip_u32_le(bytes, p) != 0x0201_4B50U {
      break
    }
    let compression = zip_u16_le(bytes, p + 10)
    let comp_size_u = zip_u32_le(bytes, p + 20)
    let uncomp_size_u = zip_u32_le(bytes, p + 24)
    let name_len = zip_u16_le(bytes, p + 28)
    let extra_len = zip_u16_le(bytes, p + 30)
    let comment_len = zip_u16_le(bytes, p + 32)
    let local_off_u = zip_u32_le(bytes, p + 42)
    let name_start = pos + 46L
    let next_pos = name_start +
      name_len.to_int64() +
      extra_len.to_int64() +
      comment_len.to_int64()
    if next_pos > len64 {
      break
    }
    let name = ascii_bytes_to_string(bytes, name_start.to_int(), name_len)
    let lower = name.to_lower()
    pos = next_pos
    if !lower.has_prefix(lower_prefix) || !lower.has_suffix(".png") {
      continue
    }
    if comp_size_u == 0xFFFF_FFFFU ||
      uncomp_size_u == 0xFFFF_FFFFU ||
      local_off_u == 0xFFFF_FFFFU {
      continue
    }
    if uncomp_size_u > MAX_MEDIA_PART_BYTES.reinterpret_as_uint() ||
      comp_size_u > MAX_MEDIA_PART_BYTES.reinterpret_as_uint() {
      raise @base.UnsupportedConstruct(
        reason="media entry exceeds max size limit: \{name}",
      )
    }
    let lfh64 = local_off_u.to_int64()
    if lfh64 + 30L > len64 {
      continue
    }
    let lfh = lfh64.to_int()
    if zip_u32_le(bytes, lfh) != 0x0403_4B50U {
      continue
    }
    let l_name_len = zip_u16_le(bytes, lfh + 26)
    let l_extra_len = zip_u16_le(bytes, lfh + 28)
    let data_start64 = lfh64 +
      30L +
      l_name_len.to_int64() +
      l_extra_len.to_int64()
    let data_end64 = data_start64 + comp_size_u.to_int64()
    if data_end64 > len64 {
      raise @base.CorruptFormat(part=name, reason="truncated ZIP media entry")
    }
    let slice = bytes[data_start64.to_int():data_end64.to_int()]
    let data = if compression == 0 {
      slice.to_owned()
    } else if compression == 8 {
      let max_out = uncomp_size_u.reinterpret_as_int().max(1)
      @flate.inflate_exact(slice, max_output_bytes=max_out) catch {
        err =>
          raise @base.CorruptFormat(
            part=name,
            reason="ZIP deflate failed: \{err.to_string()}",
          )
      }
    } else {
      continue
    }
    if has_png_signature(data) {
      let asset = decode_png_rgba(
        data,
        media_asset_id(name),
        1UL,
        part_name=name,
      )
      out.push(asset)
    }
  }
  ReadOnlyArray::from_array(out)
}
