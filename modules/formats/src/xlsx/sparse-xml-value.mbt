///|
/// Extracts element text while skipping XML comments/PIs and unwrapping CDATA verbatim.
fn extract_element_text(bytes : BytesView) -> String raise @failure.Failure {
  let raw = bytes.to_owned()
  if find_from(raw, b"<", 0) is None {
    return unescape_xml(@utf8.decode_lossy(raw[:]))
  }
  let sb = StringBuilder()
  let mut cursor = 0
  while cursor < raw.length() {
    guard find_from(raw, b"<", cursor) is Some(lt) else {
      if cursor < raw.length() {
        sb.write_string(unescape_xml(@utf8.decode_lossy(raw[cursor:])))
      }
      break
    }
    if lt > cursor {
      sb.write_string(unescape_xml(@utf8.decode_lossy(raw[cursor:lt])))
    }
    guard complete_markup_end(raw, lt) is Some(end) else {
      sb.write_string(unescape_xml(@utf8.decode_lossy(raw[lt:])))
      break
    }
    if starts_with(raw, lt, b"<![CDATA[") && end >= lt + 12 {
      sb.write_string(@utf8.decode_lossy(raw[lt + 9:end - 3]))
    }
    cursor = end
  }
  sb.to_string()
}

///|
fn extract_inline_string(
  cb : Bytes,
  cell_prefix : String,
  sml_prefixes~ : Set[String] = Set([]),
) -> String raise @failure.Failure {
  let sb = StringBuilder()
  let mut total_len = 0
  guard tag_end(cb, 0) is Some(open_end) else { return "" }
  if open_end >= 2 && cb[open_end - 2] == b'/' {
    return ""
  }
  let is_scope = scope_sml_prefixes(
    cb,
    1,
    open_end,
    if sml_prefixes.is_empty() {
      Set([cell_prefix])
    } else {
      sml_prefixes
    },
  )
  let qname = tag_token(cb, 0)
  let close_start = closing_tag_start(cb, open_end, qname)
  for
    (cq, local_name, slice) in collect_cell_children(cb, open_end, close_start) {
    if !is_spreadsheet_child(cq, slice, cell_prefix, sml_prefixes=is_scope) {
      continue
    }
    if local_name == "t" {
      let tb = slice.to_owned()
      if tag_end(tb, 0) is Some(te) && !(te >= 2 && tb[te - 2] == b'/') {
        let tq = tag_token(tb, 0)
        let ce = closing_tag_start(tb, te, tq)
        if ce >= te {
          let part = extract_element_text(tb[te:ce])
          total_len += part.length()
          guard total_len <= MaxEncodedCellTextUnits else {
            @failure.reject("limit-exceeded", "Cell string exceeds budget")
          }
          sb.write_string(part)
        }
      }
    } else if local_name == "r" {
      let rb = slice.to_owned()
      if tag_end(rb, 0) is Some(ropen) && !(ropen >= 2 && rb[ropen - 2] == b'/') {
        let r_scope = scope_sml_prefixes(rb, 1, ropen, is_scope)
        let rq = tag_token(rb, 0)
        let rclose = closing_tag_start(rb, ropen, rq)
        for (rcq, rlocal, rslice) in collect_cell_children(rb, ropen, rclose) {
          if is_spreadsheet_child(
              rcq,
              rslice,
              cell_prefix,
              sml_prefixes=r_scope,
            ) &&
            rlocal == "t" {
            let tb = rslice.to_owned()
            if tag_end(tb, 0) is Some(te) && !(te >= 2 && tb[te - 2] == b'/') {
              let tq = tag_token(tb, 0)
              let ce = closing_tag_start(tb, te, tq)
              if ce >= te {
                let part = extract_element_text(tb[te:ce])
                total_len += part.length()
                guard total_len <= MaxEncodedCellTextUnits else {
                  @failure.reject(
                    "limit-exceeded", "Cell string exceeds budget",
                  )
                }
                sb.write_string(part)
              }
            }
          }
        }
      }
    }
  }
  let decoded = decode_text(sb.to_string())
  guard decoded.length() <= 32767 else {
    @failure.reject("limit-exceeded", "Cell string exceeds budget")
  }
  decoded
}

///|
fn parse_xml_cell_calc_value(
  raw_cell : Bytes,
  strings : Array[(String, Bool)],
  sml_prefixes~ : Set[String] = Set([]),
) -> (Value, Bool) raise @failure.Failure {
  guard tag_end(raw_cell, 0) is Some(open_end) else { return (Blank, true) }
  let self_closing = open_end >= 2 && raw_cell[open_end - 2] == b'/'
  if self_closing {
    return (Blank, true)
  }
  let mut kind = "n"
  for (name, val, _) in scan_tag_attributes(raw_cell, 1, open_end) {
    if name == "t" {
      kind = val
    }
  }
  let qname = tag_token(raw_cell, 0)
  let cell_prefix = match qname.find(":") {
    Some(i) => qname[:i + 1].to_owned()
    None => ""
  }
  let cell_scope = scope_sml_prefixes(
    raw_cell,
    1,
    open_end,
    if sml_prefixes.is_empty() {
      Set([cell_prefix])
    } else {
      sml_prefixes
    },
  )
  let close_start = closing_tag_start(raw_cell, open_end, qname)
  let children = collect_cell_children(raw_cell, open_end, close_start)
  let mut v_text : String? = None
  let mut is_text : String? = None
  for (child_qname, local_name, slice) in children {
    if !is_spreadsheet_child(
        child_qname,
        slice,
        cell_prefix,
        sml_prefixes=cell_scope,
      ) {
      continue
    }
    if local_name == "v" {
      let cb = slice.to_owned()
      if tag_end(cb, 0) is Some(te) && !(te >= 2 && cb[te - 2] == b'/') {
        let cq = tag_token(cb, 0)
        let ce = closing_tag_start(cb, te, cq)
        if ce >= te {
          v_text = Some(extract_element_text(cb[te:ce]))
        }
      }
    } else if local_name == "is" {
      is_text = Some(
        extract_inline_string(
          slice.to_owned(),
          cell_prefix,
          sml_prefixes=cell_scope,
        ),
      )
    }
  }
  let supported = ["n", "b", "e", "s", "inlineStr", "str"].contains(kind)
  let value = match kind {
    "n" => v_text.map(raw => Value::Number(number(raw))).unwrap_or(Blank)
    "b" =>
      match v_text {
        Some("1") => Boolean(true)
        Some("0") => Boolean(false)
        _ => @failure.reject("malformed-xlsx", "Invalid boolean cell")
      }
    "e" =>
      match v_text {
        Some(err) if [
            "#NULL!", "#DIV/0!", "#VALUE!", "#REF!", "#NAME?", "#NUM!", "#N/A", "#GETTING_DATA",
            "#SPILL!", "#CALC!",
          ].contains(err) => Error(err)
        _ => @failure.reject("malformed-xlsx", "Invalid cell error")
      }
    "s" =>
      match v_text {
        None | Some("") => Blank
        Some(idx_str) => {
          let idx = natural(idx_str, strings.length() - 1)
          Text(strings[idx].0)
        }
      }
    "inlineStr" => is_text.map(text => Text(text)).unwrap_or(Blank)
    "str" =>
      v_text
      .map(text => {
        guard text.length() <= MaxEncodedCellTextUnits else {
          @failure.reject("limit-exceeded", "Cell string exceeds budget")
        }
        let decoded = decode_text(text)
        guard decoded.length() <= 32767 else {
          @failure.reject("limit-exceeded", "Cell string exceeds budget")
        }
        Text(decoded)
      })
      .unwrap_or(Blank)
    _ => v_text.map(text => Text(text)).unwrap_or(Blank)
  }
  (value, supported)
}

///|
fn parse_xml_cell_value(
  raw_cell : Bytes,
  strings : Array[(String, Bool)],
  sml_prefixes~ : Set[String] = Set([]),
) -> Value raise @failure.Failure {
  parse_xml_cell_calc_value(raw_cell, strings, sml_prefixes~).0
}
