///|
let ole2_magic : Bytes = b"\xd0\xcf\x11\xe0\xa1\xb1\x1a\xe1"

///|
fn is_ole2(bytes : Bytes) -> Bool {
  bytes.length() >= 8 && bytes[:8] == ole2_magic
}

///|
fn is_zip_magic(bytes : Bytes) -> Bool {
  bytes.length() >= 4 &&
  bytes[0] == b'P' &&
  bytes[1] == b'K' &&
  (bytes[2] == b'\x03' || bytes[2] == b'\x05' || bytes[2] == b'\x07')
}

///|
fn le_u16(data : BytesView, off : Int32) -> Int32 {
  data[off].to_int() | (data[off + 1].to_int() << 8)
}

///|
fn le_i16(data : BytesView, off : Int32) -> Int32 {
  let v = le_u16(data, off)
  if (v & 0x8000) != 0 {
    v - 0x10000
  } else {
    v
  }
}

///|
fn le_u32(data : BytesView, off : Int32) -> UInt32 {
  data[off].to_uint() |
  (data[off + 1].to_uint() << 8) |
  (data[off + 2].to_uint() << 16) |
  (data[off + 3].to_uint() << 24)
}

///|
fn le_i32(data : BytesView, off : Int32) -> Int32 {
  le_u32(data, off).reinterpret_as_int()
}

///|
fn le_u64(data : BytesView, off : Int32) -> UInt64 {
  let lo = le_u32(data, off).to_uint64()
  let hi = le_u32(data, off + 4).to_uint64()
  lo | (hi << 32)
}

///|
fn le_f64(data : BytesView, off : Int32) -> Double {
  le_u64(data, off).reinterpret_as_double()
}

///|
fn decode_utf16le(
  data : BytesView,
  budget : @common.ImportBudget,
  part : String,
) -> String raise @failure.Failure {
  let units = data.length() / 2
  let out = StringBuilder()
  let mut i = 0
  while i < units {
    if (i & 255) == 0 {
      budget.charge_steps(1, part~)
    }
    let u = le_u16(data, i * 2)
    if u >= 0xD800 && u <= 0xDBFF && i + 1 < units {
      let lo = le_u16(data, (i + 1) * 2)
      if lo >= 0xDC00 && lo <= 0xDFFF {
        let cp = 0x10000 + ((u - 0xD800) << 10) + (lo - 0xDC00)
        out.write_char(cp.to_char().unwrap_or('\u{FFFD}'))
        i += 2
        continue
      }
      out.write_char('\u{FFFD}')
      i += 1
      continue
    }
    if u >= 0xDC00 && u <= 0xDFFF {
      out.write_char('\u{FFFD}')
      i += 1
      continue
    }
    out.write_char(u.to_char().unwrap_or('\u{FFFD}'))
    i += 1
  }
  out.to_string()
}

///|
fn decode_utf16le_trim_nul(
  data : BytesView,
  budget : @common.ImportBudget,
  part : String,
) -> String raise @failure.Failure {
  let s = decode_utf16le(data, budget, part)
  match s.find("\u{0000}") {
    Some(idx) => s[:idx].to_owned()
    None => s
  }
}

///|
fn decode_cp1252(data : BytesView) -> String {
  let (s, _) = @common.decode_charset(data.to_owned(), "windows-1252")
  s
}

///|
fn decode_cp1252_trim_nul(data : BytesView) -> String {
  let s = decode_cp1252(data)
  match s.find("\u{0000}") {
    Some(idx) => s[:idx].to_owned()
    None => s
  }
}

///|
fn open_ole2_unchecked(
  bytes : Bytes,
  budget : @common.ImportBudget,
  label : String,
) -> @archive.CompoundDocument raise @failure.Failure {
  guard bytes.length().to_int64() <= budget.file_bytes else {
    @failure.reject("limit-exceeded", "\{label} input exceeds file budget")
  }
  let doc = @archive.CompoundDocument::open(bytes, budget.to_archive_budget())
  if doc.find_ci("EncryptionInfo") is Some(_) ||
    doc.find_ci("EncryptedPackage") is Some(_) {
    @failure.reject(
      "encrypted-package",
      "\{label} document is encrypted and cannot be imported",
      part="EncryptionInfo",
    )
  }
  doc
}

///|
fn detect_ole2_macros(
  doc : @archive.CompoundDocument,
  collector : @common.ImportCollector,
  source_kind : String,
  target_part : String,
) -> Unit {
  for entry in doc.entries() {
    let lower = entry.path.to_lower()
    if lower == "macros" ||
      lower.has_prefix("macros/") ||
      lower == "_vba_project_cur" ||
      lower.has_prefix("_vba_project_cur/") ||
      lower == "vba" ||
      lower.has_prefix("vba/") ||
      lower.contains("/_vba_project_cur") ||
      lower.contains("/vba/") {
      collector.warn(
        "macro-detected",
        entry.path,
        "Detected VBA/macro storage in \{source_kind}; macros were not imported or executed",
      )
      collector.loss(
        "macro-not-executed",
        entry.path,
        target_part,
        "Macros are diagnostic-only and are never executed or copied into OOXML output",
      )
      return
    }
  }
}

///|
fn charge_ole2_read(
  doc : @archive.CompoundDocument,
  entry : @archive.CompoundEntry,
  budget : @common.ImportBudget,
) -> Bytes raise @failure.Failure {
  let sz = entry.size.to_int64()
  guard sz <= budget.entry_bytes else {
    @failure.reject(
      "limit-exceeded",
      "OLE2 stream exceeds entry budget",
      part=entry.path,
    )
  }
  budget.charge_inflate(sz, part=entry.path)
  doc.read_entry(entry)
}

///|
fn hex_byte_to_int(b : Int32) -> Int32 {
  if b >= '0'.to_int() && b <= '9'.to_int() {
    b - '0'.to_int()
  } else if b >= 'A'.to_int() && b <= 'F'.to_int() {
    b - 'A'.to_int() + 10
  } else if b >= 'a'.to_int() && b <= 'f'.to_int() {
    b - 'a'.to_int() + 10
  } else {
    -1
  }
}

///|
fn decode_hex_bytes(
  ascii : String,
  budget : @common.ImportBudget,
  part : String,
) -> Bytes raise @failure.Failure {
  let out : Array[Byte] = []
  let mut hi = -1
  let mut steps = 0
  for i = 0; i < ascii.length(); i = i + 1 {
    steps += 1
    if (steps & 1023) == 0 {
      budget.charge_steps(1, part~)
    }
    let ch = ascii[i].to_int()
    if ch == ' '.to_int() ||
      ch == '\t'.to_int() ||
      ch == '\r'.to_int() ||
      ch == '\n'.to_int() {
      continue
    }
    let nib = hex_byte_to_int(ch)
    if nib < 0 {
      continue
    }
    if hi < 0 {
      hi = nib
    } else {
      if out.length().to_int64() >= budget.entry_bytes {
        @failure.reject(
          "limit-exceeded",
          "Embedded hex payload exceeds entry budget",
          part~,
        )
      }
      out.push(((hi << 4) | nib).to_byte())
      hi = -1
    }
  }
  Bytes::from_array(out)
}

///|
fn strip_office_field_markers(raw : String) -> (String, Bool) {
  let out = StringBuilder()
  let mut depth = 0
  let mut in_result = false
  let mut saw_field = false
  let result_stack : Array[Bool] = []
  for ch in raw {
    let cp = ch.to_int()
    if cp == 0x0013 {
      saw_field = true
      result_stack.push(in_result)
      depth += 1
      in_result = false
    } else if cp == 0x0014 {
      if depth > 0 {
        in_result = true
      }
    } else if cp == 0x0015 {
      if depth > 0 {
        depth -= 1
        in_result = result_stack.pop().unwrap_or(false)
      }
    } else if depth == 0 || in_result {
      out.write_char(ch)
    }
  }
  (out.to_string(), saw_field)
}
