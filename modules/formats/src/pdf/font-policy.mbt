///|
fn font_word(bytes : Bytes, offset : Int32) -> UInt32 {
  (bytes[offset].to_int().reinterpret_as_uint() << 24) |
  (bytes[offset + 1].to_int().reinterpret_as_uint() << 16) |
  (bytes[offset + 2].to_int().reinterpret_as_uint() << 8) |
  bytes[offset + 3].to_int().reinterpret_as_uint()
}

///|
fn font_short(bytes : Bytes, offset : Int32) -> Int32 {
  bytes[offset].to_int() * 256 + bytes[offset + 1].to_int()
}

///|
fn font_put_short(output : Array[Byte], offset : Int32, value : Int32) -> Unit {
  output[offset] = (value >> 8).to_byte()
  output[offset + 1] = (value & 255).to_byte()
}

///|
fn font_put_word(output : Array[Byte], offset : Int32, value : UInt32) -> Unit {
  for i in 0..<4 {
    output[offset + i] = (value >> ((3 - i) * 8)).reinterpret_as_int().to_byte()
  }
}

///|
fn font_checksum(bytes : Bytes) -> UInt32 {
  let mut sum = 0U
  for offset = 0; offset < bytes.length(); offset = offset + 4 {
    let mut value = 0U
    for i in 0..<4 {
      value = (value << 8) |
        (if offset + i < bytes.length() {
          bytes[offset + i].to_int().reinterpret_as_uint()
        } else {
          0U
        })
    }
    sum += value
  }
  sum
}

///|
fn font_table(bytes : Bytes, tag : UInt32) -> Bytes? {
  if bytes.length() < 12 {
    return None
  }
  let count = font_short(bytes, 4)
  if count > 128 || 12 + count * 16 > bytes.length() {
    return None
  }
  for index in 0..<count {
    let entry = 12 + index * 16
    if font_word(bytes, entry) == tag {
      let offset = font_word(bytes, entry + 8).to_uint64()
      let length = font_word(bytes, entry + 12).to_uint64()
      if offset + length > bytes.length().to_uint64() {
        return None
      }
      return Some(
        bytes[offset.to_int():offset.to_int() + length.to_int()].to_owned(),
      )
    }
  }
  None
}

///|
pub(all) enum PdfFontExportMode {
  SubsetTrueType(face_index~ : Int32, read_only~ : Bool, is_cff2~ : Bool)
  FullSingleFaceTrueType(read_only~ : Bool)
  SubsetCff1(face_index~ : Int32, read_only~ : Bool)
  FullSingleFaceCff1(read_only~ : Bool)
  BitmapOnly(read_only~ : Bool)
}

///|
fn pdf_cff_top_dict_is_cid(cff : Bytes) -> Bool {
  // CFF header: major(1), minor(1), hdrSize(1), offSize(1), Name INDEX, Top DICT INDEX.
  guard cff.length() >= 8 else { return false }
  let hdr_size = cff[2].to_int()
  if hdr_size < 4 || hdr_size + 2 > cff.length() {
    return false
  }
  let skip_index = (start : Int32) => {
    if start + 2 > cff.length() {
      return None
    }
    let count = font_short(cff, start)
    if count == 0 {
      return Some(start + 2)
    }
    if start + 3 > cff.length() {
      return None
    }
    let off_size = cff[start + 2].to_int()
    if off_size < 1 || off_size > 4 {
      return None
    }
    let offsets_start = start + 3
    let last_offset_pos = offsets_start + count * off_size
    if last_offset_pos + off_size > cff.length() {
      return None
    }
    let mut last_off = 0
    for i in 0..<off_size {
      last_off = (last_off << 8) | cff[last_offset_pos + i].to_int()
    }
    let data_start = last_offset_pos + off_size - 1
    if last_off < 1 || data_start + last_off > cff.length() {
      return None
    }
    Some(data_start + last_off)
  }
  guard skip_index(hdr_size) is Some(top_idx) else { return false }
  if top_idx + 3 > cff.length() {
    return false
  }
  let count = font_short(cff, top_idx)
  guard count >= 1 else { return false }
  let off_size = cff[top_idx + 2].to_int()
  guard off_size >= 1 && off_size <= 4 else { return false }
  let offsets_start = top_idx + 3
  if offsets_start + 2 * off_size > cff.length() {
    return false
  }
  let read_off = (pos : Int32) => {
    let mut v = 0
    for i in 0..<off_size {
      v = (v << 8) | cff[pos + i].to_int()
    }
    v
  }
  let data_base = offsets_start + (count + 1) * off_size - 1
  let d0 = data_base + read_off(offsets_start)
  let d1 = data_base + read_off(offsets_start + off_size)
  guard d0 >= 0 && d1 >= d0 && d1 <= cff.length() else { return false }
  // Scan Top DICT bytes for two-byte ROS operator (0x0C 0x1E = 12 30).
  let mut p = d0
  while p < d1 {
    let b = cff[p].to_int()
    if b == 12 {
      if p + 1 < d1 && cff[p + 1].to_int() == 30 {
        return true
      }
      p += 2
    } else if b == 28 {
      p += 3
    } else if b == 29 {
      p += 5
    } else if b == 30 {
      p += 1
      while p < d1 {
        let nib = cff[p].to_int()
        p += 1
        if (nib & 0x0F) == 0x0F || ((nib >> 4) & 0x0F) == 0x0F {
          break
        }
      }
    } else if b >= 32 && b <= 246 {
      p += 1
    } else if b >= 247 && b <= 254 {
      p += 2
    } else {
      p += 1
    }
  }
  false
}

///|
fn face_table_bytes(
  source : Bytes,
  face_index : Int32,
  tag_str : String,
) -> Bytes? {
  let meta = @fonts.inspect_ttc_face(source[:], face_index) catch {
    _ => return None
  }
  for table in meta.tables {
    if table.tag == tag_str {
      let start = table.offset
      let end = start + table.length
      if start >= 0 && end >= start && end <= source.length() {
        return Some(source[start:end].to_owned())
      }
      return None
    }
  }
  None
}

///|
/// Determine legal PDF export mode from actual SFNT bytes, OS/2.fsType, license, host policy, and redaction mode.
pub fn pdf_font_export_mode(
  source : Bytes,
  face_index : Int32,
  clean_fonts~ : Bool = false,
  source_license? : @fonts.FontPermissions,
  host_policy? : @fonts.FontPermissions,
) -> Result[PdfFontExportMode, (String, String)] {
  let meta = @fonts.inspect_ttc_face(source[:], face_index) catch {
    _ =>
      return Err(
        (
          "unsupported-font-export", "Font directory cannot be parsed for PDF export",
        ),
      )
  }
  let is_collection = meta.kind is @fonts.Collection
  let (os2_perms, _) = @fonts.font_permissions_from_os2(
    meta.os2_version,
    meta.fs_type_raw,
    is_collection~,
  )
  let lic = source_license.unwrap_or(@fonts.FontPermissions::all_allowed())
  let host = host_policy.unwrap_or(@fonts.FontPermissions::all_allowed())
  let output_caps = @fonts.FontPermissions::all_allowed()
  let effective = @fonts.effective_permissions(
    os2_perms, lic, host, output_caps,
  )
  let has_bitmap = meta.color_kind is @fonts.Sbix ||
    meta.color_kind is @fonts.Cbdt
  let has_cff = meta.tables.iter().any(t => t.tag == "CFF ")
  let has_cff2 = meta.tables.iter().any(t => t.tag == "CFF2")
  let has_glyf = meta.tables.iter().any(t => t.tag == "glyf")
  if meta.os2_version is None || meta.fs_type_raw is None {
    return Err(
      (
        "unsupported-font-export", "Font is missing OS/2 table; PDF embedding denied",
      ),
    )
  }
  if clean_fonts {
    if !effective.redaction_rebuild {
      return Err(
        (
          "unsupported-font-export", "Font OS/2.fsType prohibits redaction rebuild",
        ),
      )
    }
    if has_bitmap && !has_glyf && !has_cff && !has_cff2 {
      return Err(
        (
          "unsupported-font-export", "Bitmap-only font cannot be rebuilt for redaction",
        ),
      )
    }
  }
  let bitmap_only_flag = (meta.fs_type_raw.unwrap_or(0) & 0x0200) != 0 &&
    meta.os2_version.unwrap_or(0) >= 2
  if bitmap_only_flag || (has_bitmap && !has_glyf && !has_cff && !has_cff2) {
    if !effective.embed_native_bitmap {
      return Err(
        (
          "unsupported-font-export", "Font OS/2.fsType prohibits bitmap embedding",
        ),
      )
    }
    if !has_bitmap {
      return Err(
        (
          "unsupported-font-export", "Bitmap-only fsType requires native bitmap strikes",
        ),
      )
    }
    return Ok(BitmapOnly(read_only=effective.read_only_annotation))
  }
  if effective.embed_subset {
    if has_cff && !has_cff2 {
      return Ok(
        SubsetCff1(face_index~, read_only=effective.read_only_annotation),
      )
    }
    if has_glyf || has_cff2 {
      return Ok(
        SubsetTrueType(
          face_index~,
          read_only=effective.read_only_annotation,
          is_cff2=has_cff2,
        ),
      )
    }
    return Err(
      (
        "unsupported-font-export", "Unsupported SFNT outline format for PDF export",
      ),
    )
  }
  if effective.embed_full_single_face && !is_collection {
    if has_cff && !has_cff2 {
      if face_table_bytes(source, face_index, "CFF ") is Some(cff_bytes) &&
        pdf_cff_top_dict_is_cid(cff_bytes) {
        return Ok(FullSingleFaceCff1(read_only=effective.read_only_annotation))
      }
      return Err(
        (
          "unsupported-font-export", "No-subsetting SID-keyed CFF1 cannot be embedded as CIDFontType0 without rewriting",
        ),
      )
    }
    if has_glyf {
      return Ok(
        FullSingleFaceTrueType(read_only=effective.read_only_annotation),
      )
    }
    return Err(
      (
        "unsupported-font-export", "No-subsetting font format is unsupported for full single-face PDF embed",
      ),
    )
  }
  Err(("unsupported-font-export", "Font OS/2.fsType prohibits PDF embedding"))
}

///|
/// The pinned subsetter deliberately omits OS/2. Retain only original embedding
/// policy, style and line metrics, without old Unicode/code-page ranges.
fn subset_font_policy(
  subset : Bytes,
  source : Bytes,
  face_index~ : Int32 = 0,
) -> Bytes raise @pdfcore.PdfError {
  let meta = @fonts.inspect_ttc_face(source[:], face_index) catch {
    _ => raise @pdfcore.HardError("Font embedding policy is unavailable")
  }
  let (perms, _) = @fonts.font_permissions_from_os2(
    meta.os2_version,
    meta.fs_type_raw,
    is_collection=false,
  )
  guard perms.embed_subset else {
    raise @pdfcore.HardError("Font embedding or subsetting is restricted")
  }
  guard face_table_bytes(source, face_index, "OS/2") is Some(policy) &&
    policy.length() >= 78 else {
    raise @pdfcore.HardError("Font embedding policy is unavailable")
  }
  let minimal = Bytes::makei(78, i => {
    if i >= 64 && i < 68 {
      255
    } else if i >= 58 && i < 62 {
      b"NONE"[i - 58]
    } else if (i >= 2 && i < 42) || (i >= 62 && i < 64) || i >= 68 {
      policy[i]
    } else {
      0
    }
  })
  guard subset.length() >= 12 && subset[0:4] == b"\x00\x01\x00\x00" else {
    raise @pdfcore.HardError("Font subset must be TrueType")
  }
  let count = font_short(subset, 4)
  guard count > 0 && count <= 128 && 12 + count * 16 <= subset.length() else {
    raise @pdfcore.HardError("Font subset directory is malformed")
  }
  let tables : Array[(UInt32, Bytes)] = [(0x4f532f32U, minimal)]
  for index in 0..<count {
    let entry = 12 + index * 16
    let tag = font_word(subset, entry)
    if tag == 0x4f532f32U {
      continue
    }
    guard font_table(subset, tag) is Some(data) else {
      raise @pdfcore.HardError("Font subset table is malformed")
    }
    let data = if tag == 0x68656164U {
      guard data.length() >= 12 else {
        raise @pdfcore.HardError("Font subset head is malformed")
      }
      Bytes::makei(data.length(), i => {
        if i >= 8 && i < 12 {
          0
        } else {
          data[i]
        }
      })
    } else {
      data
    }
    tables.push((tag, data))
  }
  font_construct(tables)
}

///|
fn font_construct(
  tables : Array[(UInt32, Bytes)],
) -> Bytes raise @pdfcore.PdfError {
  for index, (tag, data) in tables {
    if tag == 0x68656164U {
      guard data.length() >= 12 else {
        raise @pdfcore.HardError("Malformed font head")
      }
      tables[index] = (
        tag,
        Bytes::makei(data.length(), i => {
          if i >= 8 && i < 12 {
            0
          } else {
            data[i]
          }
        }),
      )
    }
  }
  tables.sort_by((a, b) => a.0.compare(b.0))
  let mut size = 12 + tables.length() * 16
  for (_, data) in tables {
    size += (data.length() + 3) / 4 * 4
  }
  guard size <= 33554432 else {
    raise @pdfcore.HardError("Font subset exceeds policy budget")
  }
  let output : Array[Byte] = Array::make(size, 0)
  output[1] = 1
  font_put_short(output, 4, tables.length())
  let mut power = 1
  let mut selector = 0
  while power * 2 <= tables.length() {
    power *= 2
    selector += 1
  }
  font_put_short(output, 6, power * 16)
  font_put_short(output, 8, selector)
  font_put_short(output, 10, tables.length() * 16 - power * 16)
  let mut offset = 12 + tables.length() * 16
  let mut head = -1
  for index, (tag, data) in tables {
    let entry = 12 + index * 16
    font_put_word(output, entry, tag)
    font_put_word(output, entry + 4, font_checksum(data))
    font_put_word(output, entry + 8, offset.reinterpret_as_uint())
    font_put_word(output, entry + 12, data.length().reinterpret_as_uint())
    for i in 0..<data.length() {
      output[offset + i] = data[i]
    }
    if tag == 0x68656164U {
      head = offset
    }
    offset += (data.length() + 3) / 4 * 4
  }
  guard head >= 0 else {
    raise @pdfcore.HardError("Font subset head is missing")
  }
  font_put_word(
    output,
    head + 8,
    0xb1b0afbaU - font_checksum(Bytes::from_array(output)),
  )
  Bytes::from_array(output)
}
