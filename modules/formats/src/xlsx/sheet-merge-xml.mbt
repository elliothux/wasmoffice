///|
/// Returns the end offset (exclusive) of the markup construct starting with `<` at `at`,
/// or `None` when the buffer ends before the start tag / comment / PI / CDATA closes.
fn complete_markup_end(data : Bytes, at : Int32) -> Int32? {
  let len = data.length()
  if at < 0 || at >= len || data[at] != b'<' {
    return None
  }
  if at + 1 >= len {
    return None
  }
  let next = data[at + 1]
  if next == b'!' {
    if at + 2 >= len {
      return None
    }
    let third = data[at + 2]
    if third == b'-' {
      if at + 3 >= len {
        return None
      }
      if data[at + 3] == b'-' {
        return find_from(data, b"-->", at + 4).map(end => end + 3)
      }
    }
    if third == b'[' {
      let cdata_open = b"<![CDATA["
      let avail = len - at
      if avail < cdata_open.length() {
        let mut prefix_ok = true
        for i in 0..<avail {
          if data[at + i] != cdata_open[i] {
            prefix_ok = false
            break
          }
        }
        if prefix_ok {
          return None
        }
      } else if starts_with(data, at, cdata_open) {
        return find_from(data, b"]]>", at + 9).map(end => end + 3)
      }
    }
    return tag_end(data, at)
  }
  if next == b'?' {
    return find_from(data, b"?>", at + 2).map(end => end + 2)
  }
  tag_end(data, at)
}

///|
fn format_new_cell(
  edit : MergedWriteCell,
  prefix : String,
) -> String raise @failure.Failure {
  let (value, style) = match edit.kind {
    ReplaceValue(v, s) => (v, s)
    UpdateFormulaCache(v) => (v, None)
  }
  let (kind_attr, body) = value_xml(prefix, value)
  let style_attr = match style {
    Some(s) => " s=\"\{s}\""
    None => ""
  }
  "<\{prefix}c r=\"\{edit.address}\"\{style_attr}\{kind_attr}>\{body}</\{prefix}c>"
}

///|
fn is_xml_space(b : Byte) -> Bool {
  b == b' ' || b == b'\t' || b == b'\n' || b == b'\r'
}

///|
fn is_open_name_end(data : Bytes, at : Int32) -> Bool {
  if at >= data.length() {
    return false
  }
  let b = data[at]
  b == b'>' || b == b'/' || is_xml_space(b)
}

///|
fn is_plain_cell(data : Bytes, at : Int32) -> Bool {
  starts_with(data, at, b"<c") && is_open_name_end(data, at + 2)
}

///|
fn is_cell_start(data : Bytes, at : Int32) -> Bool {
  if is_plain_cell(data, at) {
    return true
  }
  if !starts_with(data, at, b"<") ||
    starts_with(data, at, b"</") ||
    starts_with(data, at, b"<!") ||
    starts_with(data, at, b"<?") {
    return false
  }
  let token = tag_token(data, at)
  token.has_suffix(":c") && !token.has_prefix("/")
}

///|
fn cell_element_end(data : Bytes, at : Int32) -> Int32? {
  guard tag_end(data, at) is Some(start_end) else { return None }
  if start_end >= 2 && data[start_end - 2] == b'/' {
    return Some(start_end)
  }
  let token = if is_plain_cell(data, at) { "c" } else { tag_token(data, at) }
  let open_prefix = @utf8.encode("<" + token)
  let close_prefix = @utf8.encode("</" + token)
  let mut depth = 0
  let mut cursor = start_end
  while cursor < data.length() {
    guard find_from(data, b"<", cursor) is Some(lt) else { return None }
    guard complete_markup_end(data, lt) is Some(end) else { return None }
    if starts_with(data, lt, b"<!--") ||
      starts_with(data, lt, b"<?") ||
      starts_with(data, lt, b"<![CDATA[") {
      cursor = end
      continue
    }
    if starts_with(data, lt, close_prefix) &&
      is_close_name_end(data, lt + close_prefix.length(), end) {
      if depth == 0 {
        return Some(end)
      }
      depth -= 1
      cursor = end
      continue
    }
    if starts_with(data, lt, open_prefix) &&
      is_open_name_end(data, lt + open_prefix.length()) &&
      !(end >= 2 && data[end - 2] == b'/') {
      depth += 1
    }
    cursor = end
  }
  None
}

///|
fn is_close_name_end(data : Bytes, at : Int32, end : Int32) -> Bool {
  if at >= end {
    return false
  }
  let b = data[at]
  b == b'>' || is_xml_space(b)
}

///|
fn scan_raw_tag_attributes(
  data : Bytes,
  start : Int32,
  end : Int32,
) -> Array[(String, String, BytesView)] {
  let attrs : Array[(String, String, BytesView)] = []
  let mut cursor = start
  while cursor < end &&
        !is_xml_space(data[cursor]) &&
        data[cursor] != b'>' &&
        data[cursor] != b'/' {
    cursor += 1
  }
  while cursor < end {
    while cursor < end && is_xml_space(data[cursor]) {
      cursor += 1
    }
    if cursor >= end || data[cursor] == b'>' || data[cursor] == b'/' {
      break
    }
    let attr_start = cursor
    while cursor < end &&
          data[cursor] != b'=' &&
          !is_xml_space(data[cursor]) &&
          data[cursor] != b'>' &&
          data[cursor] != b'/' {
      cursor += 1
    }
    let name_end = cursor
    while cursor < end && is_xml_space(data[cursor]) {
      cursor += 1
    }
    if cursor >= end || data[cursor] != b'=' {
      break
    }
    cursor += 1
    while cursor < end && is_xml_space(data[cursor]) {
      cursor += 1
    }
    if cursor >= end {
      break
    }
    let quote = data[cursor]
    if quote != b'"' && quote != b'\'' {
      break
    }
    cursor += 1
    let val_start = cursor
    while cursor < end && data[cursor] != quote {
      cursor += 1
    }
    let val_end = cursor
    if cursor < end {
      cursor += 1
    }
    let name = @utf8.decode_lossy(data[attr_start:name_end])
    let val = @utf8.decode_lossy(data[val_start:val_end])
    attrs.push((name, val, data[attr_start:cursor]))
  }
  attrs
}

///|
fn scan_tag_attributes(
  data : Bytes,
  start : Int32,
  end : Int32,
) -> Array[(String, String, BytesView)] raise @failure.Failure {
  let raw = scan_raw_tag_attributes(data, start, end)
  let out : Array[(String, String, BytesView)] = []
  for (name, val, raw_attr) in raw {
    let decoded = if val.contains("&") { unescape_xml(val) } else { val }
    out.push((name, decoded, raw_attr))
  }
  out
}

///|
fn parse_cell_column(
  cell : Bytes,
  prev_col : Int32,
) -> Int32 raise @failure.Failure {
  guard tag_end(cell, 0) is Some(start_end) else { return prev_col + 1 }
  for (name, val, _) in scan_tag_attributes(cell, 1, start_end) {
    if name == "r" {
      return Address::parse(val).column
    }
  }
  prev_col + 1
}

///|
fn local_xml_name(qualified : String) -> String {
  match qualified.find(":") {
    Some(i) => qualified[i + 1:].to_owned()
    None => qualified
  }
}

///|
fn scope_sml_prefixes(
  data : Bytes,
  start : Int32,
  end : Int32,
  parent : Set[String],
) -> Set[String] raise @failure.Failure {
  guard find_from_until(data, b"xmlns", start, end) is Some(_) else {
    return parent
  }
  let next : Set[String] = Set([])
  for p in parent {
    next.insert(p)
  }
  for (name, val, _) in scan_raw_tag_attributes(data, start, end) {
    let key : String? = if name == "xmlns" {
      Some("")
    } else if name.has_prefix("xmlns:") && name.length() > 6 {
      Some(name[6:].to_owned() + ":")
    } else {
      None
    }
    if key is Some(prefix) {
      let decoded = if val.contains("&") { unescape_xml(val) } else { val }
      if decoded == spreadsheet_uri || decoded == strict_spreadsheet_uri {
        next.insert(prefix)
      } else {
        next.remove(prefix)
      }
    }
  }
  next
}

///|
fn resolve_row_cell_prefix(
  row_scope : Set[String],
  row_tag : String,
  default_prefix : String,
) -> String {
  if row_scope.is_empty() || row_scope.contains(default_prefix) {
    return default_prefix
  }
  if tag_prefix_of(row_tag) is Some(rp) && row_scope.contains(rp) {
    return rp
  }
  if row_scope.contains("") {
    return ""
  }
  for p in row_scope {
    return p
  }
  default_prefix
}

///|
fn tag_prefix_of(qname : String) -> String? {
  match qname.find(":") {
    Some(i) => {
      let rest = qname[i + 1:].to_owned()
      if rest.contains(":") {
        None
      } else {
        Some(qname[:i + 1].to_owned())
      }
    }
    None => Some("")
  }
}

///|
fn is_sml_tag(
  data : Bytes,
  lt : Int32,
  end : Int32,
  parent : Set[String],
) -> Bool raise @failure.Failure {
  let qname = tag_token(data, lt)
  guard tag_prefix_of(qname) is Some(prefix) else { return false }
  let scope = scope_sml_prefixes(data, lt + 1, end, parent)
  if scope.is_empty() && parent.is_empty() {
    guard find_from_until(data, b"xmlns", lt + 1, end) is Some(_) else {
      return true
    }
    return false
  }
  scope.contains(prefix)
}

///|
fn is_spreadsheet_child(
  qname : String,
  slice : BytesView,
  cell_prefix : String,
  sml_prefixes~ : Set[String] = Set([]),
) -> Bool raise @failure.Failure {
  if qname.has_prefix("#") {
    return false
  }
  guard tag_prefix_of(qname) is Some(child_prefix) else { return false }
  let effective_parent = if sml_prefixes.is_empty() {
    Set([cell_prefix])
  } else {
    sml_prefixes
  }
  let cb = slice.to_owned()
  if tag_end(cb, 0) is Some(te) {
    let scope = scope_sml_prefixes(cb, 1, te, effective_parent)
    return scope.contains(child_prefix)
  }
  effective_parent.contains(child_prefix)
}

///|
fn collect_cell_child_spans(
  cell : Bytes,
  open_end : Int32,
  close_start : Int32,
) -> Array[(String, String, Int32, Int32)] {
  let children : Array[(String, String, Int32, Int32)] = []
  let mut cursor = open_end
  while cursor < close_start {
    guard find_from(cell, b"<", cursor) is Some(lt) && lt < close_start else {
      break
    }
    if starts_with(cell, lt, b"<!--") {
      match find_from(cell, b"-->", lt + 4) {
        Some(end) => {
          children.push(("#comment", "#comment", lt, end + 3))
          cursor = end + 3
        }
        None => break
      }
      continue
    }
    if starts_with(cell, lt, b"<?") {
      match find_from(cell, b"?>", lt + 2) {
        Some(end) => {
          children.push(("#pi", "#pi", lt, end + 2))
          cursor = end + 2
        }
        None => break
      }
      continue
    }
    if starts_with(cell, lt, b"<![CDATA[") {
      match find_from(cell, b"]]>", lt + 9) {
        Some(end) => {
          children.push(("#cdata", "#cdata", lt, end + 3))
          cursor = end + 3
        }
        None => break
      }
      continue
    }
    guard tag_end(cell, lt) is Some(te) && te <= close_start else { break }
    let qname = tag_token(cell, lt)
    let is_empty = te >= 2 && cell[te - 2] == b'/'
    if is_empty {
      children.push((qname, local_xml_name(qname), lt, te))
      cursor = te
      continue
    }
    let close_prefix = @utf8.encode("</" + qname)
    let open_prefix = @utf8.encode("<" + qname)
    let mut depth = 1
    let mut scan = te
    let mut elem_end = close_start
    while scan < close_start && depth > 0 {
      guard find_from(cell, b"<", scan) is Some(next_lt) &&
        next_lt < close_start else {
        break
      }
      guard complete_markup_end(cell, next_lt) is Some(nte) &&
        nte <= close_start else {
        break
      }
      if starts_with(cell, next_lt, b"<!--") ||
        starts_with(cell, next_lt, b"<?") ||
        starts_with(cell, next_lt, b"<![CDATA[") {
        scan = nte
        continue
      }
      if starts_with(cell, next_lt, close_prefix) &&
        is_close_name_end(cell, next_lt + close_prefix.length(), nte) {
        depth -= 1
        if depth == 0 {
          elem_end = nte
          break
        }
        scan = nte
      } else if starts_with(cell, next_lt, open_prefix) &&
        is_open_name_end(cell, next_lt + open_prefix.length()) {
        if !(nte >= 2 && cell[nte - 2] == b'/') {
          depth += 1
        }
        scan = nte
      } else {
        scan = next_lt + 1
      }
    }
    children.push((qname, local_xml_name(qname), lt, elem_end))
    cursor = elem_end
  }
  children
}

///|
fn collect_cell_children(
  cell : Bytes,
  open_end : Int32,
  close_start : Int32,
) -> Array[(String, String, BytesView)] {
  collect_cell_child_spans(cell, open_end, close_start).map(entry => {
    (entry.0, entry.1, cell[entry.2:entry.3])
  })
}

///|
fn closing_tag_start_at(
  raw : Bytes,
  start_end : Int32,
  cell_end : Int32,
  qname : String,
) -> Int32 {
  let close_prefix = @utf8.encode("</" + qname)
  let mut i = cell_end - close_prefix.length()
  while i >= start_end {
    if starts_with(raw, i, close_prefix) &&
      complete_markup_end(raw, i) is Some(end) &&
      end == cell_end &&
      is_close_name_end(raw, i + close_prefix.length(), end) {
      return i
    }
    i -= 1
  }
  cell_end
}

///|
fn closing_tag_start(raw : Bytes, start_end : Int32, qname : String) -> Int32 {
  closing_tag_start_at(raw, start_end, raw.length(), qname)
}

///|
priv enum CellStreamPart {
  Literal(Bytes)
  CarrySpan(Int32, Int32)
}

///|
fn build_cell_stream_parts(
  data : Bytes,
  cell_start : Int32,
  cell_end : Int32,
  edit : MergedWriteCell,
  prefix : String,
  sml_prefixes~ : Set[String] = Set([]),
) -> Array[CellStreamPart] raise @failure.Failure {
  guard tag_end(data, cell_start) is Some(start_end) && start_end <= cell_end else {
    return [CarrySpan(cell_start, cell_end)]
  }
  let qname = tag_token(data, cell_start)
  let cell_prefix = match qname.find(":") {
    Some(i) => qname[:i + 1].to_owned()
    None => if qname == "c" { "" } else { prefix }
  }
  let cell_scope = scope_sml_prefixes(
    data,
    cell_start + 1,
    start_end,
    if sml_prefixes.is_empty() {
      Set([cell_prefix])
    } else {
      sml_prefixes
    },
  )
  let self_closing = start_end >= cell_start + 2 && data[start_end - 2] == b'/'
  let close_start = if self_closing {
    start_end
  } else {
    closing_tag_start_at(data, start_end, cell_end, qname)
  }
  let attrs = scan_tag_attributes(data, cell_start + 1, start_end)
  let open_sb = StringBuilder()
  open_sb.write_string("<")
  open_sb.write_string(qname)
  open_sb.write_string(" r=\"")
  open_sb.write_string(edit.address)
  open_sb.write_string("\"")
  let replace_style = match edit.kind {
    ReplaceValue(_, s) => s
    UpdateFormulaCache(_) => None
  }
  if replace_style is Some(s) {
    open_sb.write_string(" s=\"")
    open_sb.write_string(s.to_string())
    open_sb.write_string("\"")
  }
  for (name, _, raw_attr) in attrs {
    if name == "r" || name == "t" || (replace_style is Some(_) && name == "s") {
      continue
    }
    open_sb.write_string(" ")
    open_sb.write_string(@utf8.decode_lossy(raw_attr))
  }
  let children = if self_closing {
    []
  } else {
    collect_cell_child_spans(data, start_end, close_start)
  }
  let parts : Array[CellStreamPart] = []
  match edit.kind {
    ReplaceValue(value, _) => {
      let (kind_attr, body) = value_xml(cell_prefix, value)
      open_sb.write_string(kind_attr)
      open_sb.write_string(">")
      open_sb.write_string(body)
      parts.push(Literal(@utf8.encode(open_sb.to_string())))
      for (child_qname, local_name, cs, ce) in children {
        let is_sml = is_spreadsheet_child(
          child_qname,
          data[cs:ce],
          cell_prefix,
          sml_prefixes=cell_scope,
        )
        if !is_sml ||
          (local_name != "v" && local_name != "f" && local_name != "is") {
          parts.push(CarrySpan(cs, ce))
        }
      }
    }
    UpdateFormulaCache(value) => {
      let (kind_attr, cached_xml) = match value {
        Blank => ("", "")
        Number(v) => ("", "<\{cell_prefix}v>\{v}</\{cell_prefix}v>")
        Boolean(v) =>
          (
            " t=\"b\"",
            "<\{cell_prefix}v>\{if v { 1 } else { 0 }}</\{cell_prefix}v>",
          )
        Text(text) =>
          (
            " t=\"str\"",
            "<\{cell_prefix}v>\{encode_text(text)}</\{cell_prefix}v>",
          )
        Error(err) =>
          (
            " t=\"e\"",
            "<\{cell_prefix}v>\{@xml.escape_text(err)}</\{cell_prefix}v>",
          )
      }
      open_sb.write_string(kind_attr)
      open_sb.write_string(">")
      parts.push(Literal(@utf8.encode(open_sb.to_string())))
      let cached_bytes = @utf8.encode(cached_xml)
      let mut emitted_v = false
      for (child_qname, local_name, cs, ce) in children {
        let is_sml = is_spreadsheet_child(
          child_qname,
          data[cs:ce],
          cell_prefix,
          sml_prefixes=cell_scope,
        )
        if is_sml && local_name == "f" {
          parts.push(CarrySpan(cs, ce))
          if cached_bytes.length() > 0 && !emitted_v {
            parts.push(Literal(cached_bytes))
            emitted_v = true
          }
        } else if !is_sml || (local_name != "v" && local_name != "is") {
          parts.push(CarrySpan(cs, ce))
        }
      }
      if !emitted_v && cached_bytes.length() > 0 {
        parts.push(Literal(cached_bytes))
      }
    }
  }
  parts.push(Literal(@utf8.encode("</" + qname + ">")))
  parts
}

///|
fn rewritten_cell_length(
  data : Bytes,
  cell_start : Int32,
  cell_end : Int32,
  edit : MergedWriteCell,
  prefix : String,
  sml_prefixes~ : Set[String] = Set([]),
) -> Int64 raise @failure.Failure {
  let mut total = 0L
  for
    part in build_cell_stream_parts(
      data,
      cell_start,
      cell_end,
      edit,
      prefix,
      sml_prefixes~,
    ) {
    match part {
      Literal(b) => total += b.length().to_int64()
      CarrySpan(s, e) => total += (e - s).to_int64()
    }
  }
  total
}

///|
fn build_dimension_stream_parts(
  data : Bytes,
  dim_start : Int32,
  dim_end : Int32,
  bounds : Range,
) -> Array[CellStreamPart] raise @failure.Failure {
  let mut cursor = dim_start + 1
  while cursor < dim_end &&
        !is_xml_space(data[cursor]) &&
        data[cursor] != b'>' &&
        data[cursor] != b'/' {
    cursor += 1
  }
  let name_end = cursor
  while cursor < dim_end {
    while cursor < dim_end && is_xml_space(data[cursor]) {
      cursor += 1
    }
    if cursor >= dim_end || data[cursor] == b'>' || data[cursor] == b'/' {
      break
    }
    let attr_start = cursor
    while cursor < dim_end &&
          data[cursor] != b'=' &&
          !is_xml_space(data[cursor]) &&
          data[cursor] != b'>' &&
          data[cursor] != b'/' {
      cursor += 1
    }
    let an_end = cursor
    while cursor < dim_end && is_xml_space(data[cursor]) {
      cursor += 1
    }
    if cursor >= dim_end || data[cursor] != b'=' {
      break
    }
    cursor += 1
    while cursor < dim_end && is_xml_space(data[cursor]) {
      cursor += 1
    }
    if cursor >= dim_end {
      break
    }
    let quote = data[cursor]
    if quote != b'"' && quote != b'\'' {
      break
    }
    cursor += 1
    let val_start = cursor
    while cursor < dim_end && data[cursor] != quote {
      cursor += 1
    }
    let val_end = cursor
    if cursor < dim_end {
      cursor += 1
    }
    let attr_end = cursor
    if an_end - attr_start == 3 &&
      data[attr_start] == b'r' &&
      data[attr_start + 1] == b'e' &&
      data[attr_start + 2] == b'f' {
      let existing = Range::parse(
        unescape_xml(@utf8.decode_lossy(data[val_start:val_end])),
      )
      let merged : Range = {
        top: existing.top.min(bounds.top),
        left: existing.left.min(bounds.left),
        bottom: existing.bottom.max(bounds.bottom),
        right: existing.right.max(bounds.right),
      }
      let parts : Array[CellStreamPart] = []
      if attr_start > dim_start {
        parts.push(CarrySpan(dim_start, attr_start))
      }
      parts.push(Literal(@utf8.encode("ref=\"\{merged.name()}\"")))
      if dim_end > attr_end {
        parts.push(CarrySpan(attr_end, dim_end))
      }
      return parts
    }
  }
  [
    CarrySpan(dim_start, name_end),
    Literal(@utf8.encode(" ref=\"\{bounds.name()}\"")),
    CarrySpan(name_end, dim_end),
  ]
}
