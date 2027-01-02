///|
/// Bounded SFNT `cmap` reverse lookup (`OpenType GID -> Unicode String`) for
/// accurate `/ToUnicode` extraction across real TrueType/OpenType fonts.

///|
fn cmap_check(
  len : Int32,
  offset : Int32,
  size : Int32,
) -> Unit raise @base.CoreError {
  if offset < 0 ||
    size < 0 ||
    offset.to_int64() + size.to_int64() > len.to_int64() {
    raise @base.CorruptFormat(
      part="cmap",
      reason="truncated SFNT cmap table at offset \{offset}",
    )
  }
}

///|
fn cmap_u16(bytes : BytesView, offset : Int32) -> Int32 raise @base.CoreError {
  cmap_check(bytes.length(), offset, 2)
  (bytes[offset].to_int() << 8) | bytes[offset + 1].to_int()
}

///|
fn cmap_i16(bytes : BytesView, offset : Int32) -> Int32 raise @base.CoreError {
  let raw = cmap_u16(bytes, offset)
  if raw >= 0x8000 {
    raw - 0x10000
  } else {
    raw
  }
}

///|
fn cmap_u32(bytes : BytesView, offset : Int32) -> UInt32 raise @base.CoreError {
  cmap_check(bytes.length(), offset, 4)
  (bytes[offset].to_uint() << 24) |
  (bytes[offset + 1].to_uint() << 16) |
  (bytes[offset + 2].to_uint() << 8) |
  bytes[offset + 3].to_uint()
}

///|
fn cmap_u32_checked(
  bytes : BytesView,
  offset : Int32,
) -> Int32 raise @base.CoreError {
  let u = cmap_u32(bytes, offset)
  if u > 0x7FFF_FFFFU {
    raise @base.CorruptFormat(part="cmap", reason="cmap offset exceeds Int32")
  }
  u.reinterpret_as_int()
}

///|
fn is_compat_or_radical_cp(cp : UInt32) -> Bool {
  cp == 0x00A0U ||
  (cp >= 0x2100U && cp <= 0x214FU) ||
  (cp >= 0x2E80U && cp <= 0x2FDFU) ||
  (cp >= 0xF900U && cp <= 0xFAFFU) ||
  (cp >= 0xFE00U && cp <= 0xFFEFU) ||
  (cp >= 0x2F800U && cp <= 0x2FA1FU)
}

///|
fn first_codepoint(s : String) -> UInt32 {
  for ch in s {
    return ch.to_int().reinterpret_as_uint()
  }
  0U
}

///|
fn record_reverse_gid(
  out : Map[UInt32, String],
  gid : UInt32,
  cp : UInt32,
) -> Unit {
  if gid == 0U || cp > 0x10FFFFU || (cp >= 0xD800U && cp <= 0xDFFFU) {
    return
  }
  match out.get(gid) {
    Some(existing) =>
      if !(is_compat_or_radical_cp(first_codepoint(existing)) &&
        !is_compat_or_radical_cp(cp)) {
        return
      }
    None => ()
  }
  let sb = StringBuilder()
  sb.write_char(cp.reinterpret_as_int().unsafe_to_char())
  out[gid] = sb.to_string()
}

///|
fn read_reverse_cmap_fmt4(
  bytes : BytesView,
  sub_off : Int32,
  table_end : Int64,
  out : Map[UInt32, String],
) -> Unit raise @base.CoreError {
  if sub_off.to_int64() + 14L > table_end {
    return
  }
  let length = cmap_u16(bytes, sub_off + 2)
  let sub_end = sub_off.to_int64() + length.to_int64()
  let bound = if sub_end < table_end { sub_end } else { table_end }
  let seg_count_x2 = cmap_u16(bytes, sub_off + 6)
  if seg_count_x2 <= 0 || seg_count_x2 % 2 != 0 {
    return
  }
  let seg_count = seg_count_x2 / 2
  let end_codes_off = sub_off + 14
  let start_codes_off = end_codes_off + seg_count_x2 + 2
  let id_delta_off = start_codes_off + seg_count_x2
  let id_range_off = id_delta_off + seg_count_x2
  if id_range_off.to_int64() + seg_count_x2.to_int64() > bound {
    return
  }
  for s in 0..<seg_count {
    let end_cp = cmap_u16(bytes, end_codes_off + s * 2)
    let start_cp = cmap_u16(bytes, start_codes_off + s * 2)
    if start_cp > end_cp || start_cp == 0xFFFF {
      continue
    }
    let delta = cmap_i16(bytes, id_delta_off + s * 2)
    let ro_pos = id_range_off + s * 2
    let range_offset = cmap_u16(bytes, ro_pos)
    for cp in start_cp..<=end_cp {
      let gid_int = if range_offset == 0 {
        (cp + delta) & 0xFFFF
      } else {
        let g_pos = ro_pos.to_int64() +
          range_offset.to_int64() +
          (cp - start_cp).to_int64() * 2L
        if g_pos < 0L || g_pos + 2L > bound {
          continue
        }
        let raw_gid = cmap_u16(bytes, g_pos.to_int())
        if raw_gid == 0 {
          0
        } else {
          (raw_gid + delta) & 0xFFFF
        }
      }
      if gid_int != 0 {
        record_reverse_gid(
          out,
          gid_int.reinterpret_as_uint(),
          cp.reinterpret_as_uint(),
        )
      }
    }
  }
}

///|
fn read_reverse_cmap_fmt12(
  bytes : BytesView,
  sub_off : Int32,
  table_end : Int64,
  out : Map[UInt32, String],
) -> Unit raise @base.CoreError {
  if sub_off.to_int64() + 16L > table_end {
    return
  }
  let num_groups = cmap_u32_checked(bytes, sub_off + 12)
  let count = if num_groups < 65536 { num_groups } else { 65536 }
  for i in 0..<count {
    let g_off = sub_off.to_int64() + 16L + i.to_int64() * 12L
    if g_off + 12L > table_end {
      break
    }
    let start_cp = cmap_u32(bytes, g_off.to_int())
    let end_cp = cmap_u32(bytes, g_off.to_int() + 4)
    let start_gid = cmap_u32(bytes, g_off.to_int() + 8)
    if end_cp < start_cp || end_cp - start_cp > 65535U {
      continue
    }
    let mut cp = start_cp
    let mut gid = start_gid
    for ;; {
      if gid != 0U {
        record_reverse_gid(out, gid, cp)
      }
      if cp == end_cp {
        break
      }
      cp += 1U
      gid += 1U
    }
  }
}

///|
/// Extracts a reverse `gid -> Unicode String` map from the SFNT `cmap` table
/// (preferring format 12 over format 4 and keeping the lowest codepoint per GID).
pub fn extract_sfnt_gid_to_unicode(
  bytes : BytesView,
  meta : @fonts.SfntFaceMeta,
) -> Map[UInt32, String] raise @base.CoreError {
  let out : Map[UInt32, String] = Map([])
  let mut cmap_opt : @fonts.SfntTableEntry? = None
  for t in meta.tables {
    if t.tag == "cmap" {
      cmap_opt = Some(t)
      break
    }
  }
  guard cmap_opt is Some(cmap) && cmap.length >= 4 else { return out }
  let num_tables = cmap_u16(bytes, cmap.offset + 2)
  let table_end = cmap.offset.to_int64() + cmap.length.to_int64()
  let mut fmt12_off : Int32? = None
  let mut fmt4_off : Int32? = None
  for i in 0..<num_tables {
    let rec = cmap.offset.to_int64() + 4L + i.to_int64() * 8L
    if rec + 8L > table_end {
      break
    }
    let platform_id = cmap_u16(bytes, rec.to_int())
    let encoding_id = cmap_u16(bytes, rec.to_int() + 2)
    let rel_off = cmap_u32_checked(bytes, rec.to_int() + 4)
    let sub_off = cmap.offset.to_int64() + rel_off.to_int64()
    if sub_off < cmap.offset.to_int64() || sub_off + 2L > table_end {
      continue
    }
    let fmt = cmap_u16(bytes, sub_off.to_int())
    let is_unicode = (
        platform_id == 3 && (encoding_id == 1 || encoding_id == 10)
      ) ||
      (platform_id == 0 && (encoding_id == 3 || encoding_id == 4))
    if !is_unicode {
      continue
    }
    if fmt == 12 && fmt12_off is None {
      fmt12_off = Some(sub_off.to_int())
    } else if fmt == 4 && fmt4_off is None {
      fmt4_off = Some(sub_off.to_int())
    }
  }
  match fmt12_off {
    Some(off) => read_reverse_cmap_fmt12(bytes, off, table_end, out)
    None =>
      match fmt4_off {
        Some(off) => read_reverse_cmap_fmt4(bytes, off, table_end, out)
        None => ()
      }
  }
  out
}
