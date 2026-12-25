///|
fn xlsx_dep_sources(
  sheets : Array[Sheet],
  hidden_sheets : Set[Int32],
  hidden_rows : Map[Int32, Set[Int32]],
  hidden_cols : Map[Int32, Set[Int32]],
  taint : Map[(Int32, Int32, Int32), Array[String]],
  dep : Dependency,
) -> Array[String] {
  let out : Array[String] = []
  if hidden_sheets.contains(dep.sheet) {
    out.push("sheet:\{sheets[dep.sheet].name}")
    return out
  }
  if hidden_rows.get(dep.sheet) is Some(hr) {
    for r in hr {
      if r >= dep.range.top && r <= dep.range.bottom {
        let src = "\{sheets[dep.sheet].name}!row:\{r}"
        if !out.contains(src) && out.length() < 4 {
          out.push(src)
        }
      }
    }
  }
  if hidden_cols.get(dep.sheet) is Some(hc) {
    for c in hc {
      if c >= dep.range.left && c <= dep.range.right {
        let src = "\{sheets[dep.sheet].name}!col:\{c}"
        if !out.contains(src) && out.length() < 4 {
          out.push(src)
        }
      }
    }
  }
  for key, srcs in taint {
    if key.0 == dep.sheet &&
      key.1 >= dep.range.top &&
      key.1 <= dep.range.bottom &&
      key.2 >= dep.range.left &&
      key.2 <= dep.range.right {
      for s in srcs {
        if !out.contains(s) && out.length() < 8 {
          out.push(s)
        }
      }
    }
  }
  out
}

///|
/// Computes transitive hidden-cell taint closure across all loaded worksheets.
/// Returns a map from `(sheetIndex, row, col)` to sorted hidden source labels (e.g. `"Sheet1!A1"` or `"sheet:Hidden"`).
fn Session::hidden_taint_map(
  self : Session,
) -> Map[(Int32, Int32, Int32), Array[String]] {
  let taint : Map[(Int32, Int32, Int32), Array[String]] = Map([])
  let hidden_sheets : Set[Int32] = Set([])
  let hidden_rows : Map[Int32, Set[Int32]] = Map([])
  let hidden_cols : Map[Int32, Set[Int32]] = Map([])

  for s_idx, sheet in self.sheets {
    if sheet.state != "visible" {
      hidden_sheets.insert(s_idx)
    }
    let hr : Set[Int32] = Set([])
    for span in sheet.dimensions.rows.spans {
      if span.size <= 0.0 {
        let mut r = span.first
        let limit = span.last.min(span.first + 4096)
        while r <= limit {
          hr.insert(r)
          r += 1
        }
      }
    }
    if !hr.is_empty() {
      hidden_rows[s_idx] = hr
    }
    let hc : Set[Int32] = Set([])
    for span in sheet.dimensions.columns.spans {
      if span.size <= 0.0 {
        let mut c = span.first
        let limit = span.last.min(span.first + 256)
        while c <= limit {
          hc.insert(c)
          c += 1
        }
      }
    }
    if !hc.is_empty() {
      hidden_cols[s_idx] = hc
    }
  }

  for s_idx, sheet in self.sheets {
    if sheet.deferred {
      continue
    }
    for _, cell in sheet.cells.iter2() {
      let row = cell.address.row
      let col = cell.address.column
      let sheet_hid = hidden_sheets.contains(s_idx)
      let row_hid = hidden_rows
        .get(s_idx)
        .map(s => s.contains(row))
        .unwrap_or(false)
      let col_hid = hidden_cols
        .get(s_idx)
        .map(s => s.contains(col))
        .unwrap_or(false)
      if sheet_hid || row_hid || col_hid {
        let addr_name = cell.address.name() catch { _ => "R\{row}C\{col}" }
        let src = if sheet_hid {
          "sheet:\{sheet.name}"
        } else {
          "\{sheet.name}!\{addr_name}"
        }
        let list = taint.get_or_init((s_idx, row, col), () => [])
        if !list.contains(src) && list.length() < 8 {
          list.push(src)
        }
      }
    }
  }

  if self.calculation is Some(calc) {
    let mut iter = 0
    while iter < 16 {
      let mut changed = false
      for key, deps in calc.dependencies {
        let cell_key = (key.0, key.1.row, key.1.column)
        for dep in deps {
          let sources = xlsx_dep_sources(
            self.sheets,
            hidden_sheets,
            hidden_rows,
            hidden_cols,
            taint,
            dep,
          )
          if !sources.is_empty() {
            let existing = taint.get_or_init(cell_key, () => [])
            for s in sources {
              if !existing.contains(s) && existing.length() < 8 {
                existing.push(s)
                changed = true
              }
            }
          }
        }
      }
      if !changed {
        break
      }
      iter += 1
    }
  }

  for _, srcs in taint {
    srcs.sort()
  }
  taint
}

///|
fn Session::is_cell_hidden(
  self : Session,
  sheet_index : Int32,
  row : Int32,
  col : Int32,
) -> Bool {
  let sheet = self.sheets[sheet_index]
  if sheet.state != "visible" {
    return true
  }
  if sheet.dimensions.rows.size(row) <= 0.0 {
    return true
  }
  if sheet.dimensions.columns.size(col) <= 0.0 {
    return true
  }
  false
}

///|
fn xlsx_resolve_sheet_index(
  session : Session,
  selector : String,
) -> Int32 raise @failure.Failure {
  for sheet in session.sheets {
    if sheet.id == selector || sheet.name == selector {
      return session.sheet_index(sheet.id)
    }
  }
  @failure.reject("not-found", "Worksheet not found: \{selector}")
}

///|
fn xlsx_cell_style_sources(style : CellStyle, is_direct : Bool) -> Array[Json] {
  let src = if is_direct { "direct" } else { "default" }
  let out : Array[Json] = [
    { "property": Json("font"), "value": Json(style.font), "source": Json(src) },
    { "property": Json("size"), "value": Json(style.size), "source": Json(src) },
    {
      "property": Json("color"),
      "value": Json(style.color),
      "source": Json(src),
    },
    {
      "property": Json("numberFormat"),
      "value": Json(style.format),
      "source": Json(src),
    },
    { "property": Json("wrap"), "value": Json(style.wrap), "source": Json(src) },
  ]
  if !style.fill.is_empty() {
    out.push({
      "property": Json("fill"),
      "value": Json(style.fill),
      "source": Json(src),
    })
  }
  out
}

///|
fn xlsx_note_map_for_sheet(
  session : Session,
  sheet : Sheet,
) -> Map[String, Array[Json]] {
  let out : Map[String, Array[Json]] = Map([])
  let notes_opt = session.read_sheet_notes(sheet) catch { _ => None }
  if notes_opt is Some(notes) {
    for entry in notes.entries {
      let key = entry.address.name() catch { _ => continue }
      let list = out.get_or_init(key, () => [])
      list.push({
        "kind": Json("note"),
        "author": Json(entry.author),
        "text": Json(entry.text),
        "cell": Json(key),
      })
    }
  }
  out
}

///|
/// Returns a compact workbook outline without modifying selection or history.
pub fn Session::outline(
  self : Session,
  revision : Int32,
  max_entries~ : Int32 = 256,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  let cap = max_entries.max(1).min(512)
  let entries : Array[Json] = []
  let hidden_sheets : Array[String] = []
  let mut hidden_rows_total = 0
  let mut hidden_cols_total = 0
  for idx, sheet in self.sheets {
    if sheet.state != "visible" {
      hidden_sheets.push(sheet.name)
    }
    let mut hr = 0
    for span in sheet.dimensions.rows.spans {
      if span.size <= 0.0 {
        hr += span.last - span.first + 1
      }
    }
    let mut hc = 0
    for span in sheet.dimensions.columns.spans {
      if span.size <= 0.0 {
        hc += span.last - span.first + 1
      }
    }
    hidden_rows_total += hr
    hidden_cols_total += hc
    if entries.length() < cap {
      entries.push({
        "kind": Json("sheet"),
        "index": Json(idx),
        "id": Json(sheet.id),
        "name": Json(sheet.name),
        "state": Json(sheet.state),
        "hidden": Json(sheet.state != "visible"),
        "cellCount": Json(sheet.cells.length()),
        "mergeCount": Json(sheet.merges.length()),
        "hiddenRows": Json(hr),
        "hiddenCols": Json(hc),
        "protected": Json(sheet.locked),
      })
    }
  }
  {
    "format": Json("xlsx"),
    "revision": Json(self.revision),
    "contentRevision": Json(self.content_revision),
    "entries": Json::array(entries),
    "counts": {
      "sheets": Json(self.sheets.length()),
      "truncated": Json(entries.length() < self.sheets.length()),
    },
    "hiddenSummary": {
      "hiddenSheets": Json::array(hidden_sheets.map(Json::string)),
      "hiddenRowCount": Json(hidden_rows_total),
      "hiddenColumnCount": Json(hidden_cols_total),
    },
  }
}

///|
/// Reads a bounded, versioned cell scope with style provenance and transitive hidden-cell taint.
pub fn Session::read_scope(
  self : Session,
  revision : Int32,
  sheet_selector~ : String? = None,
  range_text~ : String? = None,
  use_selection~ : Bool = false,
  include_hidden~ : Bool = true,
  probe~ : @layout.TextProbe? = None,
  profile~ : Map[String, String] = Map([]),
  max_objects~ : Int32 = 128,
  max_bytes~ : Int32 = 262144,
  cursor~ : String? = None,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  if self.calculation is None {
    self.calculate_loaded() catch {
      _ => ()
    }
  }
  let obj_limit = max_objects.max(1).min(512)
  let byte_limit = max_bytes.max(256).min(1048576)
  let start_offset = match cursor {
    None | Some("") => 0
    Some(raw) => {
      let parsed = @string.parse_int(raw[:]) catch {
        _ => @failure.reject("invalid-operation", "Invalid scope cursor")
      }
      guard parsed >= 0 else {
        @failure.reject("invalid-operation", "Invalid scope cursor")
      }
      parsed
    }
  }
  let (s_idx, target_range) = if use_selection {
    let idx = self.sheet_index(self.selection.0)
    (idx, self.selection.1)
  } else {
    let s_id = match sheet_selector {
      Some(s) if !s.is_empty() => s
      _ => self.selection.0
    }
    let idx = xlsx_resolve_sheet_index(self, s_id)
    let r = match range_text {
      Some(rt) if !rt.is_empty() =>
        Range::parse(rt) catch {
          _ => @failure.reject("not-found", "Invalid cell range: \{rt}")
        }
      _ =>
        @failure.reject(
          "invalid-operation", "Explicit range or selection is required for readXlsxScope",
        )
    }
    (idx, r)
  }
  let sheet = self.sheets[s_idx]
  if sheet.deferred {
    self.load_deferred_sheet(s_idx)
  }
  let sheet = self.sheets[s_idx]
  let taint_map = self.hidden_taint_map()
  let note_map = xlsx_note_map_for_sheet(self, sheet)
  let sheet_media : Array[Json] = []
  let has_drawing = sheet.document.nodes().any(node => node.name == "drawing")
  if has_drawing {
    let dims = match probe {
      Some(p) =>
        Some(
          self.resolved_dimensions(sheet, p, profile) catch {
            _ => sheet.dimensions
          },
        )
      None => Some(sheet.dimensions)
    }
    if dims is Some(d) {
      let pics = self.sheet_pictures(sheet, d) catch { _ => [] }
      for pic in pics {
        sheet_media.push({
          "kind": Json("image"),
          "id": Json(pic.id),
          "name": Json(pic.name),
          "description": Json(pic.description),
          "anchor": Json(pic.anchor),
          "hidden": Json(!pic.visible || sheet.state != "visible"),
          "mediaKey": pic.media.map(Json::string).unwrap_or(Json::null()),
        })
      }
    }
  }
  let coords : Array[(Int32, Int32)] = []
  for _, cell in sheet.cells.iter2() {
    if target_range.contains(cell.address) {
      coords.push((cell.address.row, cell.address.column))
    }
  }
  // Include cells that only carry notes inside the target range.
  for a1, _ in note_map {
    let addr = Address::parse(a1) catch { _ => continue }
    if target_range.contains(addr) {
      let key = (addr.row, addr.column)
      if !coords.contains(key) {
        coords.push(key)
      }
    }
  }
  coords.sort_by((a, b) => {
    let r = a.0.compare(b.0)
    if r != 0 {
      r
    } else {
      a.1.compare(b.1)
    }
  })

  let items : Array[Json] = []
  let mut bytes_used = 0
  let mut next_cursor : Json = Json::null()
  let mut truncated = false
  let mut idx = start_offset
  while idx < coords.length() {
    let (row, col) = coords[idx]
    let addr = Address::{ row, column: col, }
    let a1 = addr.name()
    let hidden = self.is_cell_hidden(s_idx, row, col)
    if hidden && !include_hidden {
      idx += 1
      continue
    }
    let cell_opt = sheet.cells.get(a1)
    let style_id = sheet.style_at(addr)
    let style = self.styles[style_id]
    let raw_val = cell_opt.map(c => c.value).unwrap_or(Blank)
    let formula = cell_opt.bind(c => c.formula)
    let calc_val = self.calculation.bind(c => c.values.get((s_idx, addr)))
    let effective_val = calc_val.unwrap_or(raw_val)
    let tainted_sources = taint_map.get((s_idx, row, col)).unwrap_or([])
    let is_tainted = hidden || !tainted_sources.is_empty()
    let all_sources = if hidden && tainted_sources.is_empty() {
      ["\{sheet.name}!\{a1}"]
    } else {
      tainted_sources
    }
    let notes : Array[Json] = note_map.get(a1).unwrap_or([])
    let item : Json = {
      "objectId": Json("\{sheet.id}!\{a1}"),
      "kind": Json("cell"),
      "location": {
        "protocolVersion": Json(1),
        "format": Json("xlsx"),
        "revision": Json(self.revision),
        "sheetId": Json(sheet.id),
        "sheetName": Json(sheet.name),
        "range": Json(a1),
        "row": Json(row),
        "col": Json(col),
      },
      "unit": Json("cell"),
      "hidden": Json(hidden),
      "hiddenTainted": Json(is_tainted),
      "taintedSources": Json::array(all_sources.map(Json::string)),
      "effectiveStyles": Json::array(
        xlsx_cell_style_sources(style, style_id > 0),
      ),
      "content": {
        "a1": Json(a1),
        "formula": formula.map(Json::string).unwrap_or(Json::null()),
        "value": ToJson::to_json(effective_val),
        "cachedValue": ToJson::to_json(raw_val),
        "displayValue": Json(
          sheet.view.display(
            formula,
            effective_val,
            style.format,
            self.date1904,
            hidden=style.formula_hidden && sheet.locked,
          ),
        ),
        "error": match effective_val {
          Error(e) => Json(e)
          _ => Json::null()
        },
      },
      "notes": Json::array(notes),
      "media": if idx == start_offset && !sheet_media.is_empty() {
        Json::array(sheet_media)
      } else {
        Json::array([])
      },
    }
    let encoded_len = @utf8.encode(item.stringify()).length()
    if items.length() >= obj_limit ||
      (!items.is_empty() && bytes_used + encoded_len > byte_limit) {
      truncated = true
      next_cursor = Json(idx.to_string())
      break
    }
    items.push(item)
    bytes_used += encoded_len
    idx += 1
  }
  {
    "revision": Json(self.revision),
    "unit": Json("cell"),
    "items": Json::array(items),
    "nextCursor": next_cursor,
    "truncated": Json(truncated),
    "bytesUsed": Json(bytes_used),
  }
}
