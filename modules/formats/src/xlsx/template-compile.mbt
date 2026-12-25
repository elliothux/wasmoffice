///|
#derive(Eq, ToJson, Debug)
pub(all) struct XlsxAnchor {
  sheetId : String
  row : Int32
  col : Int32
  a1 : String
}

///|
pub extend XlsxAnchor with Eq::{equal, not_equal}

///|
pub extend XlsxAnchor with ToJson::{to_json}

///|
pub extend XlsxAnchor with Debug::{to_repr}

///|
#derive(ToJson, Debug)
pub(all) struct XlsxTemplateCell {
  anchor : XlsxAnchor
  source : String
  nodes : Array[@template.TemplateNode]
  isWholeCellValue : Bool
  wholePath : Array[String]
  wholeScopePath : String
  wholeFormat : @template.TemplateFormatSpec?
  wholeSpan : @template.TemplateSpan?
}

///|
pub extend XlsxTemplateCell with ToJson::{to_json}

///|
pub extend XlsxTemplateCell with Debug::{to_repr}

///|
#derive(ToJson, Debug)
pub(all) struct XlsxTemplateLoop {
  sheetId : String
  path : Array[String]
  scopePath : String
  openRow : Int32
  closeRow : Int32
  openAnchor : XlsxAnchor
  closeAnchor : XlsxAnchor
  bodyStartRow : Int32
  bodyEndRow : Int32
  depth : Int32
  children : Array[XlsxTemplateLoop]
  openSpan : @template.TemplateSpan
  closeSpan : @template.TemplateSpan
}

///|
pub extend XlsxTemplateLoop with ToJson::{to_json}

///|
pub extend XlsxTemplateLoop with Debug::{to_repr}

///|
#derive(ToJson, Debug)
pub(all) struct XlsxTemplateSheet {
  sheetId : String
  name : String
  locked : Bool
  cells : Array[XlsxTemplateCell]
  loops : Array[XlsxTemplateLoop]
  controlRows : Array[Int32]
}

///|
pub extend XlsxTemplateSheet with ToJson::{to_json}

///|
pub extend XlsxTemplateSheet with Debug::{to_repr}

///|
#derive(ToJson, Debug)
pub(all) struct XlsxTemplatePlan {
  sourceBytes : Bytes
  date1904 : Bool
  sheets : Array[XlsxTemplateSheet]
  schema : Array[@template.TemplateSchemaField]
  diagnostics : Array[@template.TemplateDiagnostic]
  missing : @template.MissingPolicy
  limits : @template.TemplateLimits
  bindings : Json?
  budgetFileBytes : Int64
  budgetEntryBytes : Int64
  budgetTotalBytes : Int64
  budgetRetainedBytes : Int32
  budgetEntries : Int32
  budgetXmlDepth : Int32
  budgetOutputBytes : Int64
}

///|
pub extend XlsxTemplatePlan with ToJson::{to_json}

///|
pub extend XlsxTemplatePlan with Debug::{to_repr}

///|
priv enum TmplControlKind {
  Open(Array[String], @template.TemplateSpan)
  Close(@template.TemplateSpan)
}

///|
priv struct TmplOpenLoop {
  sheetId : String
  path : Array[String]
  scopePath : String
  openRow : Int32
  openAnchor : XlsxAnchor
  depth : Int32
  openSpan : @template.TemplateSpan
  children : Array[XlsxTemplateLoop]
}

///|
priv struct TmplScannedControl {
  sheetIndex : Int32
  anchor : XlsxAnchor
  kind : TmplControlKind
}

///|
fn tmpl_anchor(
  sheet_id : String,
  row : Int32,
  col : Int32,
) -> XlsxAnchor raise @failure.Failure {
  { sheetId: sheet_id, row, col, a1: Address::{ row, column: col, }.name(), }
}

///|
fn[T] tmpl_reject_anchor(
  code : String,
  anchor : XlsxAnchor,
  message : String,
  offset~ : Int32 = 0,
) -> T raise @failure.Failure {
  @failure.reject(
    code,
    "\{message} (anchor=\{anchor.to_json().stringify()})",
    part="\{anchor.sheetId}!\{anchor.a1}",
    offset~,
  )
}

///|
fn tmpl_scope_join(base : String, rel : Array[String]) -> String {
  let r = rel.join(".")
  if base.is_empty() {
    r
  } else if r.is_empty() {
    base
  } else {
    "\{base}.\{r}"
  }
}

///|
fn tmpl_node_max_depth(nodes : Array[@template.TemplateNode]) -> Int32 {
  let mut max_d = 0
  for node in nodes {
    let d = match node {
      If(_, t, e, _) => 1 + tmpl_node_max_depth(t).max(tmpl_node_max_depth(e))
      Each(_, b, _) => 1 + tmpl_node_max_depth(b)
      _ => 0
    }
    if d > max_d {
      max_d = d
    }
  }
  max_d
}

///|
fn tmpl_classify_control(
  text : String,
  anchor : XlsxAnchor,
  limits : @template.TemplateLimits,
) -> TmplControlKind? raise @failure.Failure {
  if !@template.has_template_syntax(text) {
    return None
  }
  let tokens = @template.parse_tokens(text, limits~) catch {
    @failure.Failure(code~, message~, offset~, ..) =>
      tmpl_reject_anchor(code, anchor, message, offset~)
  }
  if !tokens.iter().any(t => t is EachOpen(_, _) || t is EachClose(_)) {
    return None
  }
  let balanced = try {
    ignore(@template.parse_template(text, limits~))
    true
  } catch {
    @failure.Failure(code="limit-exceeded", message~, offset~, ..) =>
      tmpl_reject_anchor("limit-exceeded", anchor, message, offset~)
    @failure.Failure(
      code="forbidden-path"
      | "forbidden-expression",
      message~,
      offset~,
      ..
    ) => tmpl_reject_anchor("forbidden-expression", anchor, message, offset~)
    _ => false
  }
  if balanced {
    return None
  }
  let sig = tokens.filter(t => {
    if t is Text(s, _) {
      !s.trim().is_empty()
    } else {
      true
    }
  })
  match sig {
    [EachOpen(path, span)] => Some(Open(path, span))
    [EachClose(span)] => Some(Close(span))
    _ =>
      tmpl_reject_anchor(
        "invalid-template", anchor, "Row loop directive must be standalone in its cell",
      )
  }
}

///|
fn tmpl_sorted_cells(sheet : Sheet) -> Array[Cell] {
  let cells = sheet.cells.values().to_array()
  cells.sort_by((a, b) => {
    if a.address.row == b.address.row {
      a.address.column.compare(b.address.column)
    } else {
      a.address.row.compare(b.address.row)
    }
  })
  cells
}

///|
fn tmpl_rows_cells(cells : Array[Cell]) -> Array[(Int32, Array[Cell])] {
  let out : Array[(Int32, Array[Cell])] = []
  for cell in cells {
    match out.last() {
      Some((r, list)) if r == cell.address.row => list.push(cell)
      _ => out.push((cell.address.row, [cell]))
    }
  }
  out
}

///|
fn tmpl_check_cell_writable(
  session : Session,
  sheet : Sheet,
  cell : Cell,
  anchor : XlsxAnchor,
) -> Unit raise @failure.Failure {
  if !session.read_only.is_empty() {
    tmpl_reject_anchor("protected-content", anchor, session.read_only)
  }
  if sheet.locked {
    if !sheet.protection_reason.is_empty() {
      tmpl_reject_anchor("protected-content", anchor, sheet.protection_reason)
    }
    if session.styles[cell.style].locked {
      tmpl_reject_anchor(
        "protected-content", anchor, "Template cell is on a protected worksheet and locked",
      )
    }
  }
  if !cell.read_only.is_empty() {
    tmpl_reject_anchor("protected-content", anchor, cell.read_only)
  }
}

///|
fn tmpl_has_external_ref(formula : String) -> Bool {
  let tokens = formula_tokens(formula) catch { _ => return false }
  for i = 0; i < tokens.length() - 1; i = i + 1 {
    if tokens[i] is Brackets(_) && tokens.get(i + 2) is Some(Operator("!")) {
      return true
    }
    if tokens.get(i + 1) is Some(Operator("!")) {
      if tokens[i] is Quoted(n, true) && n.contains("[") {
        return true
      }
      if span_tokens(tokens, i + 1) is Some((s, f, l)) &&
        s == i &&
        (f.contains("[") || l.contains("[")) {
        return true
      }
    }
    if tokens.get(i + 3) is Some(Operator("!")) &&
      span_tokens(tokens, i + 3) is Some((s, f, l)) &&
      s == i &&
      (f.contains("[") || l.contains("[")) {
      return true
    }
  }
  false
}

///|
fn tmpl_formula_touches_sheet_from_row(
  formula : String,
  owner_sheet : String,
  target_sheet : String,
  min_row : Int32,
) -> Bool {
  let spans : Array[(Int32, Int32)] = []
  let tokens = formula_tokens(formula, spans~) catch { _ => return false }
  let owner_l = owner_sheet.to_lower()
  let target_l = target_sheet.to_lower()
  let mut i = 0
  while i < tokens.length() - 1 {
    let mut name = owner_l
    if tokens.get(i + 1) is Some(Operator("!")) {
      match tokens[i] {
        Word(w) | Quoted(w, true) => name = w.to_lower()
        _ => ()
      }
      i += 2
    }
    if i >= tokens.length() - 1 {
      break
    }
    let first = if tokens[i] is Word(_) {
      axis_reference(formula[spans[i].0:spans[i].1].to_owned())
    } else {
      None
    }
    let last_i = if tokens.get(i + 1) is Some(Operator(":")) &&
      i + 2 < tokens.length() - 1 {
      i + 2
    } else {
      i
    }
    let last = if last_i == i {
      first
    } else if tokens[last_i] is Word(_) {
      axis_reference(formula[spans[last_i].0:spans[last_i].1].to_owned())
    } else {
      None
    }
    i = last_i + 1
    if name == target_l &&
      (first, last) is (Some(a), Some(b)) &&
      a.point().row.max(b.point().row) >= min_row {
      return true
    }
  }
  false
}

///|
fn tmpl_check_loop_merges(
  merges : Array[Range],
  lp : XlsxTemplateLoop,
) -> Unit raise @failure.Failure {
  let has_body = lp.bodyStartRow <= lp.bodyEndRow
  for m in merges {
    let cross = (m.top <= lp.openRow && m.bottom >= lp.openRow) ||
      (m.top <= lp.closeRow && m.bottom >= lp.closeRow) ||
      (
        has_body &&
        (
          (m.top < lp.bodyStartRow && m.bottom >= lp.bodyStartRow) ||
          (m.top <= lp.bodyEndRow && m.bottom > lp.bodyEndRow)
        )
      )
    if cross {
      tmpl_reject_anchor(
        "invalid-template",
        tmpl_anchor(lp.sheetId, m.top, m.left),
        "Merged range \{m.name()} crosses row loop boundary (\{lp.openRow}..\{lp.closeRow})",
      )
    }
  }
  for child in lp.children {
    tmpl_check_loop_merges(merges, child)
  }
}

///|
fn tmpl_row_loop_scope(
  loops : Array[XlsxTemplateLoop],
  row : Int32,
) -> (Int32, String) {
  let mut depth = 0
  let mut scope = ""
  let mut cur = loops
  while true {
    match
      cur
      .iter()
      .find_first(it => row >= it.bodyStartRow && row <= it.bodyEndRow) {
      Some(it) => {
        depth = it.depth
        scope = it.scopePath
        cur = it.children
      }
      None => break
    }
  }
  (depth, scope)
}

///|
fn tmpl_emit_loop_schema_tokens(
  loops : Array[XlsxTemplateLoop],
  cells : Array[XlsxTemplateCell],
  limits : @template.TemplateLimits,
  out : Array[@template.TemplateToken],
) -> Unit raise @failure.Failure {
  let mut ci = 0
  for lp in loops {
    while ci < cells.length() && cells[ci].anchor.row < lp.openRow {
      out.append(@template.parse_tokens(cells[ci].source, limits~))
      ci += 1
    }
    out.push(EachOpen(lp.path, lp.openSpan))
    let body : Array[XlsxTemplateCell] = []
    while ci < cells.length() && cells[ci].anchor.row <= lp.bodyEndRow {
      if cells[ci].anchor.row >= lp.bodyStartRow {
        body.push(cells[ci])
      }
      ci += 1
    }
    tmpl_emit_loop_schema_tokens(lp.children, body, limits, out)
    out.push(EachClose(lp.closeSpan))
    while ci < cells.length() && cells[ci].anchor.row <= lp.closeRow {
      ci += 1
    }
  }
  while ci < cells.length() {
    out.append(@template.parse_tokens(cells[ci].source, limits~))
    ci += 1
  }
}

///|
fn tmpl_digits_i64(
  text : String,
  start : Int32,
  count : Int32,
  anchor : XlsxAnchor,
  off : Int32,
) -> Int64 raise @failure.Failure {
  guard start + count <= text.length() else {
    tmpl_reject_anchor(
      "invalid-format",
      anchor,
      "Invalid ISO date '\{text}'",
      offset=off,
    )
  }
  let mut val = 0L
  for i = 0; i < count; i = i + 1 {
    let c = text[start + i].to_int()
    guard c >= 48 && c <= 57 else {
      tmpl_reject_anchor(
        "invalid-format",
        anchor,
        "Invalid ISO date '\{text}'",
        offset=off,
      )
    }
    val = val * 10L + (c - 48).to_int64()
  }
  val
}

///|
fn tmpl_iso_excel_serial(
  raw : String,
  tz_offset : Int32,
  date1904 : Bool,
  anchor : XlsxAnchor,
  span : @template.TemplateSpan,
) -> Double raise @failure.Failure {
  let text = raw.trim().to_owned()
  let len = text.length()
  let off = span.startUtf16
  guard len >= 10 && text[4] == 45 && text[7] == 45 else {
    tmpl_reject_anchor(
      "invalid-format",
      anchor,
      "Invalid ISO date '\{text}'",
      offset=off,
    )
  }
  let y = tmpl_digits_i64(text, 0, 4, anchor, off).to_int()
  let m = tmpl_digits_i64(text, 5, 2, anchor, off).to_int()
  let d = tmpl_digits_i64(text, 8, 2, anchor, off).to_int()
  guard y >= 1 &&
    y <= 9999 &&
    m >= 1 &&
    m <= 12 &&
    d >= 1 &&
    d <= calendar_months(y)[m - 1] else {
    tmpl_reject_anchor(
      "invalid-format",
      anchor,
      "Invalid calendar date '\{text}'",
      offset=off,
    )
  }
  let mut hh = 0L
  let mut mm = 0L
  let mut ss = 0L
  let mut tz_secs = 0L
  if len > 10 {
    let sep = text[10].to_int()
    guard (sep == 84 || sep == 116 || sep == 32) && len >= 16 && text[13] == 58 else {
      tmpl_reject_anchor(
        "invalid-format",
        anchor,
        "Invalid ISO datetime '\{text}'",
        offset=off,
      )
    }
    hh = tmpl_digits_i64(text, 11, 2, anchor, off)
    mm = tmpl_digits_i64(text, 14, 2, anchor, off)
    let mut pos = 16
    if pos < len && text[pos] == 58 {
      ss = tmpl_digits_i64(text, pos + 1, 2, anchor, off)
      pos += 3
    }
    guard hh <= 23L && mm <= 59L && ss <= 59L else {
      tmpl_reject_anchor(
        "invalid-format",
        anchor,
        "Invalid time component '\{text}'",
        offset=off,
      )
    }
    if pos < len && text[pos] == 46 {
      pos += 1
      let fs = pos
      while pos < len && text[pos] >= 48 && text[pos] <= 57 {
        pos += 1
      }
      guard pos > fs else {
        tmpl_reject_anchor(
          "invalid-format",
          anchor,
          "Invalid fraction",
          offset=off,
        )
      }
    }
    if pos < len {
      let tz = text[pos].to_int()
      if tz == 90 || tz == 122 {
        pos += 1
      } else if tz == 43 || tz == 45 {
        let sign = if tz == 43 { 1L } else { -1L }
        let oh = tmpl_digits_i64(text, pos + 1, 2, anchor, off)
        let tp = if pos + 3 < len && text[pos + 3] == 58 {
          pos + 4
        } else {
          pos + 3
        }
        let om = tmpl_digits_i64(text, tp, 2, anchor, off)
        guard oh <= 23L && om <= 59L else {
          tmpl_reject_anchor(
            "invalid-format",
            anchor,
            "Invalid timezone offset",
            offset=off,
          )
        }
        tz_secs = sign * (oh * 3600L + om * 60L)
        pos = tp + 2
      } else {
        tmpl_reject_anchor(
          "invalid-format",
          anchor,
          "Invalid timezone suffix",
          offset=off,
        )
      }
    }
    guard pos == len else {
      tmpl_reject_anchor(
        "invalid-format",
        anchor,
        "Trailing date chars",
        offset=off,
      )
    }
  }
  let unix_ord = calendar_ordinal(1970, 1, 1)
  let local_secs = (calendar_ordinal(y, m, d) - unix_ord) * 86400L +
    hh * 3600L +
    mm * 60L +
    ss -
    tz_secs +
    tz_offset.to_int64() * 60L
  let mut days = local_secs / 86400L
  let mut tod = local_secs % 86400L
  if tod < 0L {
    tod += 86400L
    days -= 1L
  }
  let (ly, lm, ld) = calendar_parts(days + unix_ord)
  date_serial(ly, lm, ld, date1904).to_double() + tod.to_double() / 86400.0
}

///|
fn tmpl_copy_attrs(
  source : String,
  node : @xml.Node,
  skip : Array[String],
) -> String {
  let out = StringBuilder()
  for attr in node.attributes {
    if attr.uri.is_empty() && skip.contains(attr.name) {
      continue
    }
    let mut end = attr.start - 1
    while end > node.start && source[end] != 61 {
      end -= 1
    }
    while end > node.start && [32, 9, 10, 13].contains(source[end - 1].to_int()) {
      end -= 1
    }
    let mut start = end
    while start > node.start &&
          ![32, 9, 10, 13, 60].contains(source[start - 1].to_int()) {
      start -= 1
    }
    out.write_char(' ')
    out.write_view(source[start:attr.end + 1])
  }
  out.to_string()
}

///|
fn tmpl_validate_sheet_loops(
  session : Session,
  sheet : Sheet,
  controls : Array[TmplScannedControl],
  limits : @template.TemplateLimits,
) -> (Array[XlsxTemplateLoop], Array[Int32]) raise @failure.Failure {
  let loops : Array[XlsxTemplateLoop] = []
  let control_rows : Array[Int32] = []
  let stack : Array[TmplOpenLoop] = []
  for ctrl in controls {
    control_rows.push(ctrl.anchor.row)
    match ctrl.kind {
      Open(path, open_span) => {
        let depth = stack.length() + 1
        guard depth <= limits.maxDepth else {
          tmpl_reject_anchor(
            "limit-exceeded",
            ctrl.anchor,
            "Row loop depth \{depth} exceeds limit \{limits.maxDepth}",
            offset=open_span.startUtf16,
          )
        }
        let base = stack.last().map(f => f.scopePath).unwrap_or("")
        stack.push({
          sheetId: sheet.id,
          path,
          scopePath: tmpl_scope_join(base, path),
          openRow: ctrl.anchor.row,
          openAnchor: ctrl.anchor,
          depth,
          openSpan: open_span,
          children: [],
        })
      }
      Close(close_span) => {
        let f = stack.pop().unwrap()
        let lp : XlsxTemplateLoop = {
          sheetId: f.sheetId,
          path: f.path,
          scopePath: f.scopePath,
          openRow: f.openRow,
          closeRow: ctrl.anchor.row,
          openAnchor: f.openAnchor,
          closeAnchor: ctrl.anchor,
          bodyStartRow: f.openRow + 1,
          bodyEndRow: ctrl.anchor.row - 1,
          depth: f.depth,
          children: f.children,
          openSpan: f.openSpan,
          closeSpan: close_span,
        }
        match stack.last() {
          Some(p) => p.children.push(lp)
          None => loops.push(lp)
        }
      }
    }
  }
  if !loops.is_empty() {
    if !session.read_only.is_empty() {
      tmpl_reject_anchor(
        "protected-content",
        loops[0].openAnchor,
        session.read_only,
      )
    }
    if sheet.locked {
      tmpl_reject_anchor(
        "protected-content",
        loops[0].openAnchor,
        "Row loops are rejected on protected worksheets",
      )
    }
    for lp in loops {
      tmpl_check_loop_merges(sheet.merges, lp)
    }
  }
  (loops, control_rows)
}

///|
fn tmpl_compile_from_session(
  session : Session,
  source_bytes : Bytes,
  missing : @template.MissingPolicy,
  limits : @template.TemplateLimits,
  bindings : Json?,
) -> XlsxTemplatePlan raise @failure.Failure {
  limits.validate()
  if bindings is Some(b) {
    guard b is Object(_) else {
      @failure.reject(
        "invalid-operation",
        "Template bindings must be a JSON object",
        part="bindings",
        offset=0,
      )
    }
  }
  let all_controls : Array[TmplScannedControl] = []
  let sheet_controls : Array[Array[TmplScannedControl]] = []
  let sheet_cells_sorted : Array[Array[Cell]] = []
  for sheet_idx, sheet in session.sheets {
    let controls : Array[TmplScannedControl] = []
    if sheet.is_chart() {
      sheet_controls.push(controls)
      sheet_cells_sorted.push([])
      continue
    }
    let sorted = tmpl_sorted_cells(sheet)
    sheet_cells_sorted.push(sorted)
    for row_entry in tmpl_rows_cells(sorted) {
      let mut found_ctrl : (XlsxAnchor, TmplControlKind, Cell)? = None
      let mut non_blank = 0
      for cell in row_entry.1 {
        if cell.formula is Some(_) {
          non_blank += 1
          continue
        }
        match cell.value {
          Text(text) => {
            let anchor = tmpl_anchor(
              sheet.id,
              cell.address.row,
              cell.address.column,
            )
            if !text.trim().is_empty() {
              non_blank += 1
            }
            if tmpl_classify_control(text, anchor, limits) is Some(kind) {
              guard found_ctrl is None else {
                tmpl_reject_anchor(
                  "invalid-template", anchor, "Multiple row loop directives on the same row",
                )
              }
              found_ctrl = Some((anchor, kind, cell))
            }
          }
          Blank => ()
          _ => non_blank += 1
        }
      }
      if found_ctrl is Some((anchor, kind, ctrl_cell)) {
        guard non_blank == 1 else {
          tmpl_reject_anchor(
            "invalid-template", anchor, "Row loop control row cannot contain other non-empty cells",
          )
        }
        tmpl_check_cell_writable(session, sheet, ctrl_cell, anchor)
        let scanned : TmplScannedControl = {
          sheetIndex: sheet_idx,
          anchor,
          kind,
        }
        controls.push(scanned)
        all_controls.push(scanned)
      }
    }
    sheet_controls.push(controls)
  }
  let cross_stack : Array[TmplScannedControl] = []
  for ctrl in all_controls {
    match ctrl.kind {
      Open(_, _) => cross_stack.push(ctrl)
      Close(_) =>
        match cross_stack.pop() {
          Some(open) =>
            if open.sheetIndex != ctrl.sheetIndex {
              tmpl_reject_anchor(
                "cross-sheet-control",
                open.anchor,
                "Cross-sheet control block opened on \{open.anchor.sheetId}!\{open.anchor.a1} and closed on \{ctrl.anchor.sheetId}!\{ctrl.anchor.a1}",
              )
            }
          None =>
            tmpl_reject_anchor(
              "invalid-template",
              ctrl.anchor,
              "Unmatched {{/each}} control directive",
            )
        }
    }
  }
  if cross_stack.last() is Some(open) {
    tmpl_reject_anchor(
      "invalid-template",
      open.anchor,
      "Unclosed {{#each}} control directive",
    )
  }
  let compiled_sheets : Array[XlsxTemplateSheet] = []
  let schema_tokens : Array[@template.TemplateToken] = []
  let loop_min_rows : Map[String, Int32] = Map([])
  for sheet_idx, sheet in session.sheets {
    if sheet.is_chart() {
      continue
    }
    let (loops, control_rows) = tmpl_validate_sheet_loops(
      session,
      sheet,
      sheet_controls[sheet_idx],
      limits,
    )
    let has_loops = !loops.is_empty()
    let min_shift_row = if has_loops { loops[0].openRow } else { 2147483647 }
    if has_loops {
      loop_min_rows[sheet.name.to_lower()] = min_shift_row
    }
    let tmpl_cells : Array[XlsxTemplateCell] = []
    for cell in sheet_cells_sorted[sheet_idx] {
      let row = cell.address.row
      let anchor = tmpl_anchor(sheet.id, row, cell.address.column)
      if has_loops {
        if cell.array_range() is Some(ar) && ar.bottom >= min_shift_row {
          tmpl_reject_anchor(
            "protected-content",
            anchor,
            "Array formula zone \{ar.name()} intersects shifted template rows",
          )
        }
        if cell.formula is Some(f) &&
          row >= min_shift_row &&
          tmpl_has_external_ref(f) {
          tmpl_reject_anchor(
            "unsupported-formula", anchor, "External workbook reference in shifted template formula is rejected",
          )
        }
      }
      if control_rows.contains(row) || cell.formula is Some(_) {
        continue
      }
      if cell.value is Text(text) && @template.has_template_syntax(text) {
        tmpl_check_cell_writable(session, sheet, cell, anchor)
        let nodes = @template.parse_template(text, limits~) catch {
          @failure.Failure(code~, message~, offset~, ..) =>
            tmpl_reject_anchor(code, anchor, message, offset~)
        }
        let (loop_depth, scope_base) = tmpl_row_loop_scope(loops, row)
        let total_depth = loop_depth + tmpl_node_max_depth(nodes)
        guard total_depth <= limits.maxDepth else {
          tmpl_reject_anchor(
            "limit-exceeded",
            anchor,
            "Template nesting depth \{total_depth} exceeds limit \{limits.maxDepth}",
          )
        }
        let (is_whole, wp, wsp, wfmt, wspan) = match nodes {
          [Interp(p, fmt, span)] =>
            (true, p, tmpl_scope_join(scope_base, p), fmt, Some(span))
          _ => (false, [], "", None, None)
        }
        tmpl_cells.push({
          anchor,
          source: text,
          nodes,
          isWholeCellValue: is_whole,
          wholePath: wp,
          wholeScopePath: wsp,
          wholeFormat: wfmt,
          wholeSpan: wspan,
        })
      }
    }
    if !tmpl_cells.is_empty() || has_loops {
      tmpl_emit_loop_schema_tokens(loops, tmpl_cells, limits, schema_tokens)
    }
    compiled_sheets.push({
      sheetId: sheet.id,
      name: sheet.name,
      locked: sheet.locked,
      cells: tmpl_cells,
      loops,
      controlRows: control_rows,
    })
  }
  if !loop_min_rows.is_empty() {
    for sheet_idx, sheet in session.sheets {
      if sheet.is_chart() {
        continue
      }
      for cell in sheet_cells_sorted[sheet_idx] {
        if cell.formula is Some(formula) && tmpl_has_external_ref(formula) {
          for target_name, min_row in loop_min_rows {
            if tmpl_formula_touches_sheet_from_row(
                formula,
                sheet.name,
                target_name,
                min_row,
              ) {
              tmpl_reject_anchor(
                "unsupported-formula",
                tmpl_anchor(sheet.id, cell.address.row, cell.address.column),
                "External workbook reference intersects shifted template rows",
              )
            }
          }
        }
      }
    }
  }
  {
    sourceBytes: source_bytes,
    date1904: session.date1904,
    sheets: compiled_sheets,
    schema: @template.extract_schema(schema_tokens),
    diagnostics: [],
    missing,
    limits,
    bindings,
    budgetFileBytes: session.budget.file_bytes,
    budgetEntryBytes: session.budget.entry_bytes,
    budgetTotalBytes: session.budget.total_bytes,
    budgetRetainedBytes: session.budget.retained_bytes,
    budgetEntries: session.budget.entries,
    budgetXmlDepth: session.budget.xml_depth,
    budgetOutputBytes: session.budget.output_bytes,
  }
}

///|
/// Compiles a read-only XLSX template snapshot into an immutable reusable plan.
pub fn Session::compile_template(
  self : Session,
  missing~ : @template.MissingPolicy = @template.MissingPolicy::Error,
  limits~ : @template.TemplateLimits = @template.TemplateLimits::default(),
  bindings? : Json,
) -> XlsxTemplatePlan raise @failure.Failure {
  self.check()
  let source_bytes = self.save()
  if self.sheets.iter().any(s => s.deferred) {
    let budget : @archive.Budget = {
      ..self.budget,
      file_bytes: self.budget.output_bytes,
      retained_bytes: @archive.fit_budget_i32(self.budget.output_bytes),
    }
    let temp = Session::open(source_bytes, budget)
    defer temp.close()
    tmpl_compile_from_session(temp, source_bytes, missing, limits, bindings)
  } else {
    tmpl_compile_from_session(self, source_bytes, missing, limits, bindings)
  }
}
