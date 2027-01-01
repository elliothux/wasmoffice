///|
let max_ttc_faces : Int32 = 4096

///|
let max_sfnt_tables : Int32 = 512

///|
let max_fvar_axes : Int32 = 64

///|
let max_name_records : Int32 = 4096

///|
let max_collected_names : Int32 = 64

///|
let max_name_bytes : Int32 = 1024

///|
#derive(Eq, Debug)
pub(all) enum SfntKind {
  TrueType
  Cff
  Collection
}

///|
#derive(Eq, Debug)
pub(all) struct SfntTableEntry {
  tag : String
  offset : Int32
  length : Int32
}

///|
#derive(Eq, Debug)
pub(all) struct FvarAxis {
  tag : String
  min : Double
  default_value : Double
  max : Double
}

///|
#derive(Eq, Debug)
pub(all) struct NameEntry {
  platform_id : Int32
  encoding_id : Int32
  language_id : Int32
  name_id : Int32
  value : String
}

///|
#derive(Eq, Debug)
pub(all) struct SfntFaceMeta {
  kind : SfntKind
  face_count : Int32
  face_index : Int32
  dir_offset : Int32
  tables : Array[SfntTableEntry]
  upem : Int32?
  os2_version : Int32?
  fs_type_raw : Int32?
  weight_class : Int32?
  width_class : Int32?
  fs_selection : Int32?
  is_variable : Bool
  axes : Array[FvarAxis]
  color_kind : ColorKind
  has_morx : Bool
  is_cff : Bool
  family_names : Array[String]
  subfamily_names : Array[String]
  names : Array[NameEntry]
}

///|
fn sfnt_err(
  code : String,
  message : String,
  part? : String,
  offset? : Int32,
) -> @base.CoreError {
  let detail = match (part, offset) {
    (Some(p), Some(o)) => "\{code}: \{message} (part=\{p}, offset=\{o})"
    (Some(p), None) => "\{code}: \{message} (part=\{p})"
    (None, Some(o)) => "\{code}: \{message} (offset=\{o})"
    (None, None) => "\{code}: \{message}"
  }
  @base.InvalidTarget(reason=detail)
}

///|
fn check_range(
  len : Int32,
  offset : Int32,
  size : Int32,
  part : String,
) -> Unit raise @base.CoreError {
  if offset < 0 ||
    size < 0 ||
    offset.to_int64() + size.to_int64() > len.to_int64() {
    raise sfnt_err("sfnt-truncated", "Truncated SFNT table", part~, offset~)
  }
}

///|
fn read_u16_be(
  bytes : BytesView,
  offset : Int32,
  part : String,
) -> Int32 raise @base.CoreError {
  check_range(bytes.length(), offset, 2, part)
  (bytes[offset].to_int() << 8) | bytes[offset + 1].to_int()
}

///|
fn read_u32_be(
  bytes : BytesView,
  offset : Int32,
  part : String,
) -> UInt32 raise @base.CoreError {
  check_range(bytes.length(), offset, 4, part)
  (bytes[offset].to_uint() << 24) |
  (bytes[offset + 1].to_uint() << 16) |
  (bytes[offset + 2].to_uint() << 8) |
  bytes[offset + 3].to_uint()
}

///|
fn read_u32_be_checked(
  bytes : BytesView,
  offset : Int32,
  part : String,
) -> Int32 raise @base.CoreError {
  let u = read_u32_be(bytes, offset, part)
  if u > 0x7FFF_FFFFU {
    raise sfnt_err(
      "sfnt-invalid-offset",
      "Offset exceeds Int32",
      part~,
      offset~,
    )
  }
  u.reinterpret_as_int()
}

///|
fn read_i32_be(
  bytes : BytesView,
  offset : Int32,
  part : String,
) -> Int32 raise @base.CoreError {
  read_u32_be(bytes, offset, part).reinterpret_as_int()
}

///|
fn read_tag(
  bytes : BytesView,
  offset : Int32,
  part : String,
) -> String raise @base.CoreError {
  check_range(bytes.length(), offset, 4, part)
  let sb = StringBuilder(capacity=4)
  for i in 0..<4 {
    let b = bytes[offset + i].to_int()
    sb.write_char(b.unsafe_to_char())
  }
  sb.to_string()
}

///|
fn decode_utf16_be(bytes : BytesView) -> String {
  let sb = StringBuilder(capacity=bytes.length() / 2)
  let len = bytes.length()
  let mut i = 0
  while i + 1 < len {
    let u = (bytes[i].to_int() << 8) | bytes[i + 1].to_int()
    i += 2
    if u >= 0xD800 && u <= 0xDBFF && i + 1 < len {
      let low = (bytes[i].to_int() << 8) | bytes[i + 1].to_int()
      if low >= 0xDC00 && low <= 0xDFFF {
        i += 2
        let cp = 0x10000 + ((u - 0xD800) << 10) + (low - 0xDC00)
        sb.write_char(cp.unsafe_to_char())
        continue
      }
    }
    if u >= 0xD800 && u <= 0xDFFF {
      sb.write_char('\u{FFFD}')
    } else {
      sb.write_char(u.unsafe_to_char())
    }
  }
  sb.to_string()
}

///|
fn decode_mac_roman_basic(bytes : BytesView) -> String {
  let sb = StringBuilder(capacity=bytes.length())
  for i in 0..<bytes.length() {
    let b = bytes[i].to_int()
    sb.write_char(b.unsafe_to_char())
  }
  sb.to_string()
}

///|
fn push_unique(target : Array[String], value : String) -> Unit {
  if !value.is_empty() && !target.contains(value) {
    target.push(value)
  }
}

///|
fn parse_name_table(
  bytes : BytesView,
  table : SfntTableEntry,
) -> (Array[NameEntry], Array[String], Array[String]) raise @base.CoreError {
  let names : Array[NameEntry] = []
  let typographic_families : Array[String] = []
  let basic_families : Array[String] = []
  let typographic_subfamilies : Array[String] = []
  let basic_subfamilies : Array[String] = []
  if table.length < 6 {
    return (names, basic_families, basic_subfamilies)
  }
  let base = table.offset
  let count = read_u16_be(bytes, base + 2, "name")
  if count > max_name_records {
    raise sfnt_err("sfnt-invalid-name", "Too many name records", part="name")
  }
  let string_offset = read_u16_be(bytes, base + 4, "name")
  if string_offset > table.length {
    raise sfnt_err(
      "sfnt-invalid-name",
      "name stringOffset out of range",
      part="name",
    )
  }
  let storage_start = base.to_int64() + string_offset.to_int64()
  let table_end = base.to_int64() + table.length.to_int64()
  for i in 0..<count {
    if names.length() >= max_collected_names {
      break
    }
    let rec = base + 6 + i * 12
    if rec.to_int64() + 12L > table_end {
      break
    }
    let platform_id = read_u16_be(bytes, rec, "name")
    let encoding_id = read_u16_be(bytes, rec + 2, "name")
    let language_id = read_u16_be(bytes, rec + 4, "name")
    let name_id = read_u16_be(bytes, rec + 6, "name")
    let str_len = read_u16_be(bytes, rec + 8, "name")
    let str_off = read_u16_be(bytes, rec + 10, "name")
    if name_id != 1 && name_id != 2 && name_id != 16 && name_id != 17 {
      continue
    }
    if str_len == 0 || str_len > max_name_bytes {
      continue
    }
    let abs_start = storage_start + str_off.to_int64()
    let abs_end = abs_start + str_len.to_int64()
    if abs_start < 0L || abs_end > table_end {
      continue
    }
    let slice = bytes[abs_start.to_int():abs_end.to_int()]
    let decoded = if platform_id == 3 && (encoding_id == 1 || encoding_id == 10) {
      decode_utf16_be(slice)
    } else if platform_id == 1 && encoding_id == 0 {
      decode_mac_roman_basic(slice)
    } else {
      continue
    }
    if decoded.is_empty() {
      continue
    }
    names.push({
      platform_id,
      encoding_id,
      language_id,
      name_id,
      value: decoded,
    })
    if name_id == 16 {
      push_unique(typographic_families, decoded)
    } else if name_id == 1 {
      push_unique(basic_families, decoded)
    } else if name_id == 17 {
      push_unique(typographic_subfamilies, decoded)
    } else if name_id == 2 {
      push_unique(basic_subfamilies, decoded)
    }
  }
  let family_names : Array[String] = []
  for s in typographic_families {
    push_unique(family_names, s)
  }
  for s in basic_families {
    push_unique(family_names, s)
  }
  let subfamily_names : Array[String] = []
  for s in typographic_subfamilies {
    push_unique(subfamily_names, s)
  }
  for s in basic_subfamilies {
    push_unique(subfamily_names, s)
  }
  (names, family_names, subfamily_names)
}

///|
fn parse_fvar_table(
  bytes : BytesView,
  table : SfntTableEntry,
) -> Array[FvarAxis] raise @base.CoreError {
  let axes : Array[FvarAxis] = []
  if table.length < 16 {
    return axes
  }
  let base = table.offset
  let major = read_u16_be(bytes, base, "fvar")
  let minor = read_u16_be(bytes, base + 2, "fvar")
  if major != 1 || minor != 0 {
    return axes
  }
  let axes_offset = read_u16_be(bytes, base + 4, "fvar")
  let axis_count = read_u16_be(bytes, base + 8, "fvar")
  let axis_size = read_u16_be(bytes, base + 10, "fvar")
  if axis_count > max_fvar_axes {
    raise sfnt_err("sfnt-invalid-fvar", "Too many fvar axes", part="fvar")
  }
  if axis_size < 20 {
    return axes
  }
  let table_end = base.to_int64() + table.length.to_int64()
  for i in 0..<axis_count {
    let off = base.to_int64() +
      axes_offset.to_int64() +
      i.to_int64() * axis_size.to_int64()
    if off < base.to_int64() || off + 20L > table_end {
      raise sfnt_err(
        "sfnt-truncated",
        "Truncated fvar axis record",
        part="fvar",
      )
    }
    let pos = off.to_int()
    let tag = read_tag(bytes, pos, "fvar")
    let min = read_i32_be(bytes, pos + 4, "fvar").to_double() / 65536.0
    let default_value = read_i32_be(bytes, pos + 8, "fvar").to_double() /
      65536.0
    let max = read_i32_be(bytes, pos + 12, "fvar").to_double() / 65536.0
    axes.push({ tag, min, default_value, max, })
  }
  axes
}

///|
fn is_valid_sfnt_scaler(scaler : UInt32) -> Bool {
  scaler == 0x0001_0000U || scaler == 0x7472_7565U || scaler == 0x4F54_544FU
}

///|
pub fn inspect_sfnt_bytes(
  bytes : BytesView,
) -> SfntFaceMeta raise @base.CoreError {
  inspect_ttc_face(bytes, 0)
}

///|
pub fn inspect_ttc_face(
  bytes : BytesView,
  face_index : Int32,
) -> SfntFaceMeta raise @base.CoreError {
  if bytes.length() < 12 {
    raise sfnt_err("sfnt-truncated", "Font header shorter than 12 bytes")
  }
  let magic = read_u32_be(bytes, 0, "header")
  let mut kind = TrueType
  let mut face_count = 1
  let mut dir_offset = 0
  if magic == 0x7474_6366U {
    kind = Collection
    let major = read_u16_be(bytes, 4, "ttcf")
    if major != 1 && major != 2 {
      raise sfnt_err(
        "sfnt-invalid-ttc",
        "Unsupported TTC major version: \{major}",
      )
    }
    face_count = read_u32_be_checked(bytes, 8, "ttcf")
    if face_count <= 0 || face_count > max_ttc_faces {
      raise sfnt_err(
        "sfnt-invalid-ttc",
        "Invalid TTC face count: \{face_count}",
      )
    }
    if face_index < 0 || face_index >= face_count {
      raise sfnt_err(
        "sfnt-invalid-face-index",
        "TTC face index out of range: \{face_index}",
      )
    }
    let off_pos = 12L + face_index.to_int64() * 4L
    if off_pos + 4L > bytes.length().to_int64() {
      raise sfnt_err(
        "sfnt-truncated",
        "Truncated TTC offset table",
        part="ttcf",
      )
    }
    dir_offset = read_u32_be_checked(bytes, off_pos.to_int(), "ttcf")
  } else if magic == 0x4F54_544FU {
    kind = Cff
    if face_index != 0 {
      raise sfnt_err(
        "sfnt-invalid-face-index", "Single font face index must be 0",
      )
    }
  } else if magic == 0x0001_0000U || magic == 0x7472_7565U {
    kind = TrueType
    if face_index != 0 {
      raise sfnt_err(
        "sfnt-invalid-face-index", "Single font face index must be 0",
      )
    }
  } else {
    raise sfnt_err("sfnt-invalid-magic", "Unrecognized SFNT/TTC magic header")
  }
  let scaler = read_u32_be(bytes, dir_offset, "sfnt")
  if !is_valid_sfnt_scaler(scaler) {
    raise sfnt_err("sfnt-invalid-magic", "Invalid face scaler tag")
  }
  let num_tables = read_u16_be(bytes, dir_offset + 4, "sfnt")
  if num_tables > max_sfnt_tables {
    raise sfnt_err("sfnt-invalid-tables", "Too many SFNT tables: \{num_tables}")
  }
  let records_start = dir_offset.to_int64() + 12L
  let records_end = records_start + num_tables.to_int64() * 16L
  if records_end > bytes.length().to_int64() {
    raise sfnt_err("sfnt-truncated", "Truncated SFNT table directory")
  }
  let tables : Array[SfntTableEntry] = []
  let by_tag : Map[String, SfntTableEntry] = Map([])
  for i in 0..<num_tables {
    let rec = (records_start + i.to_int64() * 16L).to_int()
    let tag = read_tag(bytes, rec, "sfnt")
    // Table offsets are ALWAYS measured from byte 0 of the file, even inside TTC/OTC.
    let offset = read_u32_be_checked(bytes, rec + 8, tag)
    let length = read_u32_be_checked(bytes, rec + 12, tag)
    check_range(bytes.length(), offset, length, tag)
    let entry : SfntTableEntry = { tag, offset, length, }
    tables.push(entry)
    by_tag[tag] = entry
  }
  let upem = match by_tag.get("head") {
    Some(t) if t.length >= 54 => Some(read_u16_be(bytes, t.offset + 18, "head"))
    _ => None
  }
  let mut os2_version : Int32? = None
  let mut fs_type_raw : Int32? = None
  let mut weight_class : Int32? = None
  let mut width_class : Int32? = None
  let mut fs_selection : Int32? = None
  if by_tag.get("OS/2") is Some(t) && t.length >= 10 {
    os2_version = Some(read_u16_be(bytes, t.offset, "OS/2"))
    weight_class = Some(read_u16_be(bytes, t.offset + 4, "OS/2"))
    width_class = Some(read_u16_be(bytes, t.offset + 6, "OS/2"))
    fs_type_raw = Some(read_u16_be(bytes, t.offset + 8, "OS/2"))
    if t.length >= 64 {
      fs_selection = Some(read_u16_be(bytes, t.offset + 62, "OS/2"))
    }
  }
  let axes = match by_tag.get("fvar") {
    Some(t) => parse_fvar_table(bytes, t)
    None => []
  }
  let color_kind = match by_tag.get("COLR") {
    Some(t) if t.length >= 2 => {
      let ver = read_u16_be(bytes, t.offset, "COLR")
      if ver == 0 {
        ColrV0
      } else {
        ColrV1
      }
    }
    _ =>
      if by_tag.contains("sbix") {
        Sbix
      } else if by_tag.contains("CBDT") && by_tag.contains("CBLC") {
        Cbdt
      } else {
        None
      }
  }
  let has_morx = by_tag.contains("morx")
  let is_cff = scaler == 0x4F54_544FU ||
    by_tag.contains("CFF ") ||
    by_tag.contains("CFF2")
  let (names, family_names, subfamily_names) = match by_tag.get("name") {
    Some(t) => parse_name_table(bytes, t)
    None => ([], [], [])
  }
  {
    kind,
    face_count,
    face_index,
    dir_offset,
    tables,
    upem,
    os2_version,
    fs_type_raw,
    weight_class,
    width_class,
    fs_selection,
    is_variable: !axes.is_empty(),
    axes,
    color_kind,
    has_morx,
    is_cff,
    family_names,
    subfamily_names,
    names,
  }
}
