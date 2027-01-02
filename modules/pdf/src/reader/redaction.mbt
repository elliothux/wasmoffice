///|
/// Independent kernel residue verifier for irreversible physical PDF redaction (`OP-PDF-004`).
///
/// Re-opens the freshly rewritten output PDF bytes independently, verifies single-revision
/// clean structure (`xref_sections_parsed == 1`, zero `/Prev`, zero `/ObjStm`), scans raw
/// bytes, every live object's strings/names, every decompressed stream (including split `TJ`
/// text extraction), and verifies scrubbed image byte signatures are completely absent.

///|
fn bytes_contains_subslice(haystack : Bytes, needle : Bytes) -> Bool {
  let n = needle.length()
  if n == 0 || n > haystack.length() {
    return false
  }
  let last = haystack.length() - n
  let first = needle[0]
  let mut i = 0
  while i <= last {
    if haystack[i] == first {
      let mut ok = true
      for j in 1..<n {
        if haystack[i + j] != needle[j] {
          ok = false
          break
        }
      }
      if ok {
        return true
      }
    }
    i += 1
  }
  false
}

///|
fn bytes_to_hex_string(b : Bytes, upper : Bool) -> Bytes {
  let hex_upper = b"0123456789ABCDEF"
  let hex_lower = b"0123456789abcdef"
  let table = if upper { hex_upper } else { hex_lower }
  let out : Array[Byte] = Array(capacity=b.length() * 2)
  for i in 0..<b.length() {
    let v = b[i].to_int()
    out.push(table[(v >> 4) & 0xF])
    out.push(table[v & 0xF])
  }
  Bytes::from_array(out[:])
}

///|
fn extract_stream_text_strings(decoded : Bytes) -> Array[Bytes] {
  // Concatenate consecutive string operands within TJ arrays / Tj / ' / " ops so
  // split text like `[(SEC)(RET)] TJ` cannot bypass residue verification.
  let out : Array[Bytes] = []
  let lex = Lexer::new(decoded, start=0, limit=decoded.length(), max_depth=64)
  let current_tj : Array[Byte] = []
  while lex.pos < lex.limit {
    lex.skip_ws_and_comments()
    if lex.pos >= lex.limit {
      break
    }
    let b = decoded[lex.pos]
    if b == b'(' {
      let s = lex.read_literal_string() catch { _ => break }
      out.push(s)
      for i in 0..<s.length() {
        current_tj.push(s[i])
      }
    } else if b == b'<' {
      if lex.pos + 1 < lex.limit && decoded[lex.pos + 1] == b'<' {
        lex.pos += 2
      } else {
        let s = lex.read_hex_string() catch { _ => break }
        out.push(s)
        for i in 0..<s.length() {
          current_tj.push(s[i])
        }
      }
    } else if b == b'[' {
      current_tj.clear()
      lex.pos += 1
    } else if b == b']' {
      if !current_tj.is_empty() {
        out.push(Bytes::from_array(current_tj[:]))
        current_tj.clear()
      }
      lex.pos += 1
    } else if b == b'/' {
      ignore(lex.read_name() catch { _ => break })
    } else if b == b'>' &&
      lex.pos + 1 < lex.limit &&
      decoded[lex.pos + 1] == b'>' {
      lex.pos += 2
    } else if b == b')' || b == b'>' || b == b'{' || b == b'}' {
      lex.pos += 1
    } else {
      let tok = lex.read_token()
      if tok.is_empty() {
        lex.pos += 1
      } else if tok == "BT" ||
        tok == "ET" ||
        tok == "Td" ||
        tok == "TD" ||
        tok == "Tm" ||
        tok == "T*" {
        if !current_tj.is_empty() {
          out.push(Bytes::from_array(current_tj[:]))
          current_tj.clear()
        }
      }
    }
  }
  if !current_tj.is_empty() {
    out.push(Bytes::from_array(current_tj[:]))
  }
  out
}

///|
fn build_secret_patterns(secrets : Array[String]) -> Array[(String, Bytes)] {
  let patterns : Array[(String, Bytes)] = []
  for secret in secrets {
    if secret.is_empty() {
      continue
    }
    let utf8 = @model.string_to_utf8_bytes(secret)
    let utf16 = @model.string_to_utf16be_bytes(secret)
    patterns.push((secret, utf8))
    if utf16.length() > 0 && utf16 != utf8 {
      patterns.push((secret, utf16))
    }
    patterns.push((secret, bytes_to_hex_string(utf8, true)))
    patterns.push((secret, bytes_to_hex_string(utf8, false)))
    if utf16 != utf8 {
      patterns.push((secret, bytes_to_hex_string(utf16, true)))
      patterns.push((secret, bytes_to_hex_string(utf16, false)))
    }
  }
  patterns
}

///|
fn check_bytes_for_secrets(
  haystack : Bytes,
  secrets : Array[String],
  patterns : Array[(String, Bytes)],
  location : String,
) -> Unit raise @model.PdfError {
  for pair in patterns {
    let (label, pat) = pair
    if bytes_contains_subslice(haystack, pat) {
      raise @model.RedactionResidueDetected(
        reason="secret marker '\{label}' found in \{location}",
      )
    }
  }
  let decoded_str = @model.pdf_bytes_to_string(haystack)
  for secret in secrets {
    if !secret.is_empty() && decoded_str.contains(secret) {
      raise @model.RedactionResidueDetected(
        reason="decoded secret marker '\{secret}' found in \{location}",
      )
    }
  }
}

///|
fn scan_pdf_value_for_secrets(
  val : @model.PdfValue,
  secrets : Array[String],
  patterns : Array[(String, Bytes)],
  location : String,
  depth : Int32,
) -> Unit raise @model.PdfError {
  if depth > 64 {
    return
  }
  match val {
    @model.Str(b) => check_bytes_for_secrets(b, secrets, patterns, location)
    @model.Name(n) =>
      for secret in secrets {
        if !secret.is_empty() && n.contains(secret) {
          raise @model.RedactionResidueDetected(
            reason="secret marker '\{secret}' found in name at \{location}",
          )
        }
      }
    @model.Array(items) =>
      for item in items {
        scan_pdf_value_for_secrets(item, secrets, patterns, location, depth + 1)
      }
    @model.Dict(entries) =>
      for pair in entries {
        let (k, v) = pair
        for secret in secrets {
          if !secret.is_empty() && k.contains(secret) {
            raise @model.RedactionResidueDetected(
              reason="secret marker '\{secret}' found in dict key at \{location}",
            )
          }
        }
        scan_pdf_value_for_secrets(v, secrets, patterns, location, depth + 1)
      }
    @model.Stream(dict~, ..) =>
      for pair in dict {
        let (k, v) = pair
        for secret in secrets {
          if !secret.is_empty() && k.contains(secret) {
            raise @model.RedactionResidueDetected(
              reason="secret marker '\{secret}' found in stream dict key at \{location}",
            )
          }
        }
        scan_pdf_value_for_secrets(v, secrets, patterns, location, depth + 1)
      }
    _ => ()
  }
}

///|
fn image_bytes_are_black(data : Bytes, is_cmyk : Bool) -> Bool {
  if data.is_empty() {
    return true
  }
  if is_cmyk {
    let mut i = 0
    while i + 3 < data.length() {
      if data[i] != 0 ||
        data[i + 1] != 0 ||
        data[i + 2] != 0 ||
        data[i + 3] != 0xFF {
        return false
      }
      i += 4
    }
    true
  } else {
    for i in 0..<data.length() {
      if data[i] != 0 {
        return false
      }
    }
    true
  }
}

///|
fn is_cmyk_colorspace(
  container : PdfContainer,
  dict : Array[(String, @model.PdfValue)],
  cancel : @base.CancellationToken,
) -> Bool {
  match @model.dict_entries_get(dict, "ColorSpace") {
    Some(cs_val) => {
      let cs = container.resolve_value(cs_val, cancel~) catch {
        _ => return false
      }
      match cs {
        @model.Name("DeviceCMYK") => true
        @model.Array(items) if !items.is_empty() =>
          items[0] is @model.Name("DeviceCMYK")
        _ => false
      }
    }
    None => false
  }
}

///|
/// Independently verify that `pdf_bytes` is a single-revision clean PDF with ZERO
/// surviving occurrences of any redacted text marker, ZERO prior revisions (`/Prev`),
/// ZERO `/ObjStm` streams, and ZERO surviving scrubbed image pixel signatures.
/// Fails closed on any parse error, decode error, or detected residue.
pub fn verify_redacted_pdf_bytes(
  pdf_bytes : Bytes,
  targets : Array[@model.RedactionTarget],
  scrubbed_image_signatures : Array[Bytes],
  limits~ : @model.PdfLimits = @model.PdfLimits::default(),
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> Unit raise @model.PdfError {
  try {
    @model.check_pdf_cancel(cancel)
    let secrets : Array[String] = []
    let full_image_targets : Array[(Int32, String)] = []
    for t in targets {
      match t {
        @model.TextMarker(secret_text~, ..) =>
          if !secret_text.is_empty() {
            secrets.push(secret_text)
          }
        @model.ImageRegion(page_index~, image_name~, rect~) =>
          if rect is None {
            let clean = if image_name.has_prefix("/") {
              image_name[1:].to_owned()
            } else {
              image_name
            }
            full_image_targets.push((page_index, clean))
          }
      }
    }
    let patterns = build_secret_patterns(secrets)
    // 1. Raw byte scan across the entire emitted PDF file.
    if !patterns.is_empty() {
      for pair in patterns {
        let (label, pat) = pair
        if bytes_contains_subslice(pdf_bytes, pat) {
          raise @model.RedactionResidueDetected(
            reason="raw output bytes still contain secret marker '\{label}'",
          )
        }
      }
    }
    for sig in scrubbed_image_signatures {
      if sig.length() >= 1 && bytes_contains_subslice(pdf_bytes, sig) {
        raise @model.RedactionResidueDetected(
          reason="raw output bytes still contain original image byte signature",
        )
      }
    }
    // 2. Independently re-open the rewritten PDF.
    let container = PdfContainer::open_bytes(pdf_bytes, limits~, cancel~) catch {
      err =>
        raise @model.RedactionResidueDetected(
          reason="rewritten PDF failed independent reopen: \{err.message()}",
        )
    }
    // 3. Verify exactly 1 xref section and zero /Prev or /XRefStm entries.
    if container.metrics().xref_sections_parsed != 1 {
      raise @model.RedactionResidueDetected(
        reason="expected exactly 1 xref section, got \{container.metrics().xref_sections_parsed}",
      )
    }
    if @model.dict_entries_get(container.xref.latest_trailer_dict, "Prev")
      is Some(_) {
      raise @model.RedactionResidueDetected(
        reason="rewritten PDF trailer still contains /Prev",
      )
    }
    if @model.dict_entries_get(container.xref.latest_trailer_dict, "XRefStm")
      is Some(_) {
      raise @model.RedactionResidueDetected(
        reason="rewritten PDF trailer still contains /XRefStm",
      )
    }
    // 4. Exhaustively scan every live object dictionary, string, name, and decompressed stream.
    let refs = container.all_live_obj_refs()
    for obj_ref in refs {
      @model.check_pdf_cancel(cancel)
      let val = container.resolve_object(obj_ref, cancel~) catch {
        err =>
          raise @model.RedactionResidueDetected(
            reason="failed to resolve object \{obj_ref.obj_num} during residue scan: \{err.message()}",
          )
      }
      if val.dict_get("Type") is Some(@model.Name("ObjStm")) {
        raise @model.RedactionResidueDetected(
          reason="rewritten PDF still contains /ObjStm object \{obj_ref.obj_num}",
        )
      }
      if val.dict_get("Prev") is Some(_) {
        raise @model.RedactionResidueDetected(
          reason="object \{obj_ref.obj_num} still contains /Prev",
        )
      }
      let loc = "obj \{obj_ref.obj_num} \{obj_ref.gen_num}"
      if !secrets.is_empty() {
        scan_pdf_value_for_secrets(val, secrets, patterns, loc, 0)
      }
      if val is @model.Stream(dict~, ..) {
        let is_image = @model.dict_entries_get(dict, "Subtype")
          is Some(@model.Name("Image"))
        let decoded = container.decode_stream(val, cancel~) catch {
          err =>
            // If an untouched non-redacted image uses an unsupported filter (e.g. JPXDecode),
            // verify its raw bytes directly so unrelated images do not block text redaction.
            if is_image &&
              full_image_targets.is_empty() &&
              scrubbed_image_signatures.is_empty() &&
              err is @model.UnsupportedFilter(..) {
              match val {
                @model.Stream(byte_start~, byte_len~, ..) =>
                  if byte_start >= 0 &&
                    byte_len >= 0 &&
                    byte_start + byte_len <= pdf_bytes.length() {
                    Bytes::from_iter(
                      pdf_bytes[byte_start:byte_start + byte_len].iter(),
                    )
                  } else {
                    raise @model.RedactionResidueDetected(
                      reason="out-of-bounds stream in \{loc}",
                    )
                  }
                _ =>
                  raise @model.RedactionResidueDetected(
                    reason="invalid stream in \{loc}",
                  )
              }
            } else {
              raise @model.RedactionResidueDetected(
                reason="failed to decode stream in \{loc}: \{err.message()}",
              )
            }
        }
        if !secrets.is_empty() {
          check_bytes_for_secrets(
            decoded,
            secrets,
            patterns,
            "decompressed stream \{loc}",
          )
          // Also scan extracted/joined PDF text-showing string sequences (catches split TJ).
          if !is_image {
            let joined = extract_stream_text_strings(decoded)
            for s in joined {
              check_bytes_for_secrets(
                s,
                secrets,
                patterns,
                "text sequence in \{loc}",
              )
            }
          }
        }
        for sig in scrubbed_image_signatures {
          if sig.length() >= 1 && bytes_contains_subslice(decoded, sig) {
            raise @model.RedactionResidueDetected(
              reason="decompressed stream \{loc} still contains original image byte signature",
            )
          }
        }
      }
    }
    // 5. Verify full-image redaction targets are completely black (or removed).
    let pages = container.pages()
    for pair in full_image_targets {
      let (page_idx, img_name) = pair
      if page_idx < 0 || page_idx >= pages.length() {
        continue
      }
      let page = pages[page_idx]
      let page_dict = container.resolve_object(page.obj_ref, cancel~) catch {
        err =>
          raise @model.RedactionResidueDetected(
            reason="failed to resolve page \{page_idx}: \{err.message()}",
          )
      }
      let mut res_opt : @model.PdfValue? = match
        page_dict.dict_get("Resources") {
        Some(rv) =>
          Some(container.resolve_value(rv, cancel~)) catch {
            _ => None
          }
        None =>
          match page.resources_ref {
            Some(rr) =>
              Some(container.resolve_object(rr, cancel~)) catch {
                _ => None
              }
            None => page.resources_dict
          }
      }
      if res_opt is None {
        let mut cur_parent = page_dict.dict_get("Parent")
        let mut hops = 0
        while cur_parent is Some(@model.Ref(pr)) && hops < 32 {
          hops += 1
          let pnode = container.resolve_object(pr, cancel~) catch { _ => break }
          if pnode.dict_get("Resources") is Some(rv) {
            res_opt = Some(container.resolve_value(rv, cancel~)) catch {
              _ => None
            }
            break
          }
          cur_parent = pnode.dict_get("Parent")
        }
      }
      guard res_opt is Some(res_dict) else { continue }
      guard res_dict.dict_get("XObject") is Some(xobj_val) else { continue }
      let xobj_dict = container.resolve_value(xobj_val, cancel~) catch {
        _ => continue
      }
      guard xobj_dict.dict_get(img_name) is Some(img_ref_val) else { continue }
      let img_obj = container.resolve_value(img_ref_val, cancel~) catch {
        err =>
          raise @model.RedactionResidueDetected(
            reason="failed to resolve redacted image /\{img_name}: \{err.message()}",
          )
      }
      guard img_obj is @model.Stream(dict~, ..) else { continue }
      let decoded = container.decode_stream(img_obj, cancel~) catch {
        err =>
          raise @model.RedactionResidueDetected(
            reason="failed to decode redacted image /\{img_name}: \{err.message()}",
          )
      }
      if !image_bytes_are_black(
          decoded,
          is_cmyk_colorspace(container, dict, cancel),
        ) {
        raise @model.RedactionResidueDetected(
          reason="redacted image /\{img_name} on page \{page_idx} still contains non-black pixel bytes",
        )
      }
    }
  } catch {
    @model.RedactionResidueDetected(..) as e => raise e
    @model.Cancelled(..) as e => raise e
    other =>
      raise @model.RedactionResidueDetected(
        reason="redaction verification failed closed: \{other.message()}",
      )
  }
}
