///|
fn sig_bytes_to_hex_lower(bytes : BytesView) -> String {
  let digits = "0123456789abcdef"
  let out = StringBuilder()
  for b in bytes {
    let v = b.to_int()
    out.write_char(digits[(v >> 4) & 15].to_char().unwrap())
    out.write_char(digits[v & 15].to_char().unwrap())
  }
  out.to_string()
}

///|
fn sig_bytes_to_hex_upper(bytes : BytesView) -> String {
  let digits = "0123456789ABCDEF"
  let out = StringBuilder()
  for b in bytes {
    let v = b.to_int()
    out.write_char(digits[(v >> 4) & 15].to_char().unwrap())
    out.write_char(digits[v & 15].to_char().unwrap())
  }
  out.to_string()
}

///|
fn sig_sha256_hex(bytes : Bytes) -> String {
  sig_bytes_to_hex_lower(Bytes::from_array(@crypto.sha256(bytes))[:])
}

///|
fn sig_sha256_bytes(bytes : Bytes) -> Bytes {
  Bytes::from_array(@crypto.sha256(bytes))
}

///|
fn sig_hex_nibble(b : Byte) -> Int32? {
  let v = b.to_int()
  if v >= 48 && v <= 57 {
    Some(v - 48)
  } else if v >= 65 && v <= 70 {
    Some(v - 55)
  } else if v >= 97 && v <= 102 {
    Some(v - 87)
  } else {
    None
  }
}

///|
fn sig_decode_hex_strict(view : BytesView) -> Bytes? {
  if view.length() % 2 != 0 {
    return None
  }
  let out : Array[Byte] = []
  for i = 0; i < view.length(); i = i + 2 {
    guard sig_hex_nibble(view[i]) is Some(hi) &&
      sig_hex_nibble(view[i + 1]) is Some(lo) else {
      return None
    }
    out.push(((hi << 4) | lo).to_byte())
  }
  Some(Bytes::from_array(out))
}

///|
fn sig_is_pdf_ws(b : Byte) -> Bool {
  let v = b.to_int()
  v == 0 || v == 9 || v == 10 || v == 12 || v == 13 || v == 32
}

///|
fn sig_name_string(obj : @syntax.PdfObject) -> String? {
  match obj {
    PdfNameObject(name) => {
      let raw_str = @utf8.decode_lossy(name.bytes())
      if raw_str.has_prefix("/") {
        Some(raw_str[1:].to_owned())
      } else {
        Some(raw_str)
      }
    }
    _ => None
  }
}

///|
fn sig_opt_text(obj : @syntax.PdfObject) -> String? {
  match obj {
    PdfString(_) => Some(pdf_text_string(obj)) catch { _ => None }
    _ => None
  }
}

///|
fn sig_permission_of_p(p : Int32) -> String {
  match p {
    1 => "no-changes"
    2 => "form-and-sign"
    3 => "annotate-form-and-sign"
    _ => "unknown"
  }
}

///|
fn sig_display_rect(
  document : @pdflite.PdfDocument,
  page : SourcePage,
  widget : @syntax.PdfObject,
) -> Array[Double]? {
  let rect_obj = get(document, widget, "Rect") catch { _ => return None }
  let (x, y, r, t) = rectangle(rect_obj) catch { _ => return None }
  let (a, b) = page.matrix.point(x, y)
  let (c, d) = page.matrix.point(r, t)
  Some([a.min(c), b.min(d), (c - a).abs(), (d - b).abs()])
}

///|
fn sig_parse_byte_range(obj : @syntax.PdfObject) -> (Array[Int32]?, String) {
  guard obj is PdfArray(items) && items.length() == 4 else {
    return (None, "Signature /ByteRange must be an array of 4 integers")
  }
  let values : Array[Int32] = []
  for item in items {
    match item {
      PdfInteger(v) if v >= 0 => values.push(v)
      PdfInteger(_) =>
        return (None, "Signature /ByteRange contains negative offset")
      _ => return (None, "Signature /ByteRange must contain integers only")
    }
  }
  let a = values[0]
  let b = values[1]
  let c = values[2]
  let d = values[3]
  if a != 0 {
    return (None, "Signature /ByteRange must start at offset 0")
  }
  if b <= 0 {
    return (None, "Signature /ByteRange first segment length must be positive")
  }
  if c.to_int64() <= a.to_int64() + b.to_int64() {
    return (None, "Signature /ByteRange gap is empty or overlapping")
  }
  if d <= 0 {
    return (None, "Signature /ByteRange second segment length must be positive")
  }
  (Some(values), "")
}

///|
fn sig_verify_raw_gap(
  read_slice : (Int32, Int32) -> BytesView raise @failure.Failure,
  file_size : Int32,
  range : Array[Int32],
  parsed_contents : Bytes?,
) -> (Bool, Int32, String) raise @failure.Failure {
  let a = range[0]
  let b = range[1]
  let c = range[2]
  let d = range[3]
  let gap_start = a + b
  let gap_len = c - gap_start
  if c.to_int64() + d.to_int64() > file_size.to_int64() {
    return (false, 0, "Signature /ByteRange extends past end of file")
  }
  if gap_len < 4 || gap_len > SigMaxMaterialBytes * 2 + 2 {
    return (
      false, 0, "Signature /Contents placeholder length is invalid or exceeds budget",
    )
  }
  let gap = read_slice(gap_start, gap_len)
  if gap[0] != b'<' || gap[gap.length() - 1] != b'>' {
    return (
      false, 0, "Signature /ByteRange excluded gap is not a <...> hex string",
    )
  }
  let hex_view = gap[1:gap.length() - 1]
  guard sig_decode_hex_strict(hex_view) is Some(raw_der) else {
    return (
      false, 0, "Signature /Contents hex span contains invalid or odd hex digits",
    )
  }
  let lookback_start = (gap_start - 128).max(0)
  let lookback_len = gap_start - lookback_start
  if lookback_len > 0 {
    let prefix = read_slice(lookback_start, lookback_len)
    let mut end = prefix.length()
    while end > 0 && sig_is_pdf_ws(prefix[end - 1]) {
      end -= 1
    }
    let key = b"/Contents"
    if end < key.length() || prefix[end - key.length():end] != key {
      return (
        false,
        raw_der.length(),
        "Signature /ByteRange gap does not immediately follow /Contents",
      )
    }
  }
  if parsed_contents is Some(expected) && expected != raw_der {
    return (
      false,
      raw_der.length(),
      "Signature /ByteRange excluded hex bytes do not match /Contents value",
    )
  }
  (true, raw_der.length(), "")
}

///|
fn sig_parse_references(
  document : @pdflite.PdfDocument,
  sig_dict : @syntax.PdfObject,
) -> (Bool, Int32?, Bool, String?) {
  let mut has_doc_mdp = false
  let mut doc_mdp_p : Int32? = None
  let mut has_field_mdp = false
  let mut field_mdp_action : String? = None
  let refs_obj = get(document, sig_dict, "Reference") catch {
    _ => return (false, None, false, None)
  }
  guard refs_obj is PdfArray(items) else { return (false, None, false, None) }
  let max_refs = items.length().min(64)
  for i in 0..<max_refs {
    let ref_dict = resolve(document, items[i]) catch { _ => continue }
    let method_name = sig_name_string(
      get(document, ref_dict, "TransformMethod") catch {
        _ => @syntax.PdfNull
      },
    )
    let params = get(document, ref_dict, "TransformParams") catch {
      _ => @syntax.PdfNull
    }
    if method_name == Some("DocMDP") {
      has_doc_mdp = true
      if params is PdfDictionary(_) {
        let p_obj = get(document, params, "P") catch { _ => @syntax.PdfNull }
        match p_obj {
          PdfInteger(p) => doc_mdp_p = Some(p)
          _ => ()
        }
      }
    } else if method_name == Some("FieldMDP") {
      has_field_mdp = true
      if params is PdfDictionary(_) {
        field_mdp_action = sig_name_string(
          get(document, params, "Action") catch {
            _ => @syntax.PdfNull
          },
        )
      }
    }
  }
  (has_doc_mdp, doc_mdp_p, has_field_mdp, field_mdp_action)
}

///|
fn PdfSession::sig_source_access(
  self : PdfSession,
) -> (Int32, (Int32, Int32) -> BytesView raise @failure.Failure, String, Bool) {
  if self.ranged is Some(source) {
    let size = source.reader.size
    let reader = source.reader
    (size, (offset, len) => reader.read(offset, len), "", false)
  } else {
    let bytes = self.original
    let digest = if bytes.is_empty() { "" } else { sig_sha256_hex(bytes) }
    (
      bytes.length(),
      (offset, len) => {
        guard offset >= 0 &&
          len >= 0 &&
          offset.to_int64() + len.to_int64() <= bytes.length().to_int64() else {
          @failure.reject("invalid-pdf", "Signature byte range leaves source")
        }
        bytes[offset:offset + len]
      },
      digest,
      true,
    )
  }
}
