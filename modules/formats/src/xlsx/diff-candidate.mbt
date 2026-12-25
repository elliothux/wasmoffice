///|
const DefaultDiffMaxCells : Int32 = 50000

///|
const DefaultDiffMaxDiffs : Int32 = 2000

///|
const MaxDiffCellsCeiling : Int32 = 2000000

///|
const MaxDiffItemsCeiling : Int32 = 100000

///|
const MaxDiffPageLimit : Int32 = 500

///|
const MaxGeometryTableRows : Int32 = 512

///|
const MaxGeometryTableCols : Int32 = 256

///|
const MaxGeometryMerges : Int32 = 1024

///|
#derive(Eq, ToJson, Debug)
pub(all) struct XlsxDiffBudget {
  max_cells : Int32
  max_diffs : Int32
}

///|
pub extend XlsxDiffBudget with Eq::{equal, not_equal}

///|
pub extend XlsxDiffBudget with ToJson::{to_json}

///|
pub extend XlsxDiffBudget with Debug::{to_repr}

///|
pub fn XlsxDiffBudget::default() -> XlsxDiffBudget {
  { max_cells: DefaultDiffMaxCells, max_diffs: DefaultDiffMaxDiffs, }
}

///|
pub fn XlsxDiffBudget::new(
  max_cells~ : Int32 = DefaultDiffMaxCells,
  max_diffs~ : Int32 = DefaultDiffMaxDiffs,
) -> XlsxDiffBudget raise @failure.Failure {
  guard max_cells >= 1 && max_cells <= MaxDiffCellsCeiling else {
    @failure.reject(
      "invalid-operation",
      "maxCells must be between 1 and \{MaxDiffCellsCeiling}",
      part="maxCells",
    )
  }
  guard max_diffs >= 1 && max_diffs <= MaxDiffItemsCeiling else {
    @failure.reject(
      "invalid-operation",
      "maxDiffs must be between 1 and \{MaxDiffItemsCeiling}",
      part="maxDiffs",
    )
  }
  { max_cells, max_diffs, }
}

///|
#derive(ToJson, Debug)
pub(all) struct XlsxDiffItem {
  id : String
  kind : String
  summary : String
  leftAnchor : Json?
  rightAnchor : Json?
  locatable : Bool
  recalcImpact : Bool
  details : Json?
}

///|
pub extend XlsxDiffItem with ToJson::{to_json}

///|
pub extend XlsxDiffItem with Debug::{to_repr}

///|
pub struct XlsxDiffSession {
  left_revision : Int32
  right_revision : Int32
  truncated : Bool
  unrefined_ranges : Array[Json]
  items : Array[XlsxDiffItem]
  mut closed : Bool
}

///|
pub fn XlsxDiffSession::total(self : XlsxDiffSession) -> Int32 {
  self.items.length()
}

///|
pub fn XlsxDiffSession::is_truncated(self : XlsxDiffSession) -> Bool {
  self.truncated
}

///|
pub fn XlsxDiffSession::unrefined_ranges(self : XlsxDiffSession) -> Array[Json] {
  self.unrefined_ranges.copy()
}

///|
pub fn XlsxDiffSession::summary_json(
  self : XlsxDiffSession,
  diff_id~ : String = "",
) -> Json raise @failure.Failure {
  guard !self.closed else {
    @failure.reject("closed-session", "XLSX diff session is closed")
  }
  {
    "diffId": Json(diff_id),
    "total": Json(self.items.length()),
    "truncated": Json(self.truncated),
    "unrefinedRanges": Json::array(self.unrefined_ranges),
    "leftRevision": Json(self.left_revision),
    "rightRevision": Json(self.right_revision),
  }
}

///|
pub fn XlsxDiffSession::items_slice(
  self : XlsxDiffSession,
  offset : Int32,
  limit : Int32,
) -> Array[XlsxDiffItem] raise @failure.Failure {
  guard !self.closed else {
    @failure.reject("closed-session", "XLSX diff session is closed")
  }
  guard offset >= 0 else {
    @failure.reject("invalid-operation", "Diff page offset must be >= 0")
  }
  guard limit >= 1 && limit <= MaxDiffPageLimit else {
    @failure.reject(
      "invalid-operation",
      "Diff page limit must be between 1 and \{MaxDiffPageLimit}",
    )
  }
  let total = self.items.length()
  if offset >= total {
    return []
  }
  let end = (offset + limit).min(total)
  self.items[offset:end].to_owned()
}

///|
pub fn XlsxDiffSession::page(
  self : XlsxDiffSession,
  offset : Int32,
  limit : Int32,
  diff_id~ : String = "",
) -> Json raise @failure.Failure {
  let slice = self.items_slice(offset, limit)
  {
    "diffId": Json(diff_id),
    "total": Json(self.items.length()),
    "offset": Json(offset),
    "limit": Json(limit),
    "truncated": Json(self.truncated),
    "unrefinedRanges": Json::array(self.unrefined_ranges),
    "leftRevision": Json(self.left_revision),
    "rightRevision": Json(self.right_revision),
    "items": Json::array(slice.map(item => item.to_json())),
  }
}

///|
pub fn XlsxDiffSession::close(self : XlsxDiffSession) -> Unit {
  self.closed = true
  self.items.clear()
  self.unrefined_ranges.clear()
}

///|
/// Returns the active archive budget configured for this session.
pub fn Session::archive_budget(self : Session) -> @archive.Budget {
  self.budget
}

///|
fn xlsx_diff_norm_formula(formula : String?) -> String? {
  formula.map(raw => {
    let trimmed = raw.trim().to_owned()
    let body = trimmed.strip_prefix("=").unwrap_or(trimmed).to_owned()
    body.trim().to_owned()
  })
}

///|
fn xlsx_diff_format_formula(formula : String?) -> Json {
  match formula {
    Some(f) => Json("=" + f)
    None => Json::null()
  }
}

///|
fn xlsx_diff_cell_anchor(
  sheet_name : String,
  row : Int32,
  col : Int32,
) -> Json raise @failure.Failure {
  let ref_name = Address::{ row, column: col, }.name()
  {
    "sheet": Json(sheet_name),
    "row": Json(row),
    "col": Json(col),
    "ref": Json(ref_name),
  }
}

///|
fn xlsx_diff_sheet_anchor(sheet_name : String) -> Json {
  {
    "sheet": Json(sheet_name),
    "row": Json(1),
    "col": Json(1),
    "ref": Json("A1"),
  }
}

///|
fn xlsx_diff_unrefined_sheet(sheet_name : String, reason : String) -> Json {
  { "sheet": Json(sheet_name), "reason": Json(reason) }
}

///|
fn xlsx_diff_unrefined_range(
  sheet_name : String,
  from_row : Int32,
  from_col : Int32,
  to_row : Int32,
  to_col : Int32,
  reason : String,
) -> Json raise @failure.Failure {
  let from_ref = Address::{ row: from_row, column: from_col, }.name()
  let to_ref = Address::{ row: to_row, column: to_col, }.name()
  let ref_str = if from_row == to_row && from_col == to_col {
    from_ref
  } else {
    from_ref + ":" + to_ref
  }
  {
    "sheet": Json(sheet_name),
    "fromRow": Json(from_row),
    "fromCol": Json(from_col),
    "toRow": Json(to_row),
    "toCol": Json(to_col),
    "ref": Json(ref_str),
    "reason": Json(reason),
  }
}

///|
fn xlsx_diff_style_at(
  session : Session,
  sheet : Sheet,
  address : Address,
) -> CellStyle raise @failure.Failure {
  let idx = sheet.style_at(address)
  if idx >= 0 && idx < session.styles.length() {
    session.styles[idx]
  } else {
    default_style()
  }
}

///|
fn xlsx_diff_style_changes(a : CellStyle, b : CellStyle) -> Array[String] {
  let fields : Array[String] = []
  if a.format != b.format {
    fields.push("numberFormat")
  }
  if a.font != b.font {
    fields.push("font")
  }
  if a.size != b.size {
    fields.push("fontSize")
  }
  if a.color != b.color {
    fields.push("color")
  }
  if a.underline != b.underline {
    fields.push("underline")
  }
  if a.strike != b.strike {
    fields.push("strike")
  }
  if a.script != b.script {
    fields.push("script")
  }
  if a.fill != b.fill {
    fields.push("fill")
  }
  if a.borders != b.borders {
    fields.push("borders")
  }
  if a.horizontal != b.horizontal {
    fields.push("horizontal")
  }
  if a.vertical != b.vertical {
    fields.push("vertical")
  }
  if a.wrap != b.wrap {
    fields.push("wrap")
  }
  if a.shrink != b.shrink {
    fields.push("shrink")
  }
  if a.indent != b.indent {
    fields.push("indent")
  }
  if a.rotation != b.rotation {
    fields.push("rotation")
  }
  if a.formula_hidden != b.formula_hidden {
    fields.push("formulaHidden")
  }
  if a.locked != b.locked {
    fields.push("locked")
  }
  fields
}

///|
fn xlsx_diff_effective_cell(
  session : Session,
  sheet_index : Int32,
  sheet : Sheet,
  address : Address,
) -> (Bool, Value, String?) raise @failure.Failure {
  let cell_opt = sheet.effective_cell(address)
  match cell_opt {
    None => (false, Blank, None)
    Some(cell) => {
      let calculated = match
        session.calculation.bind(calc => calc.values.get((sheet_index, address))) {
        Some(v) => Some(v)
        None => sheet.sparse_cache_edits.get((address.row, address.column))
      }
      let value = calculated.unwrap_or(cell.value)
      let formula = xlsx_diff_norm_formula(cell.formula)
      (true, value, formula)
    }
  }
}

///|
fn xlsx_diff_collect_coords(
  left : Sheet,
  right : Sheet,
) -> Array[(Int32, Int32)] {
  let coords : Set[(Int32, Int32)] = Set([])
  for cell in left.cells.values() {
    coords.insert((cell.address.row, cell.address.column))
  }
  for coord, _ in left.sparse_edits {
    coords.insert(coord)
  }
  for coord, _ in left.sparse_cache_edits {
    coords.insert(coord)
  }
  for cell in right.cells.values() {
    coords.insert((cell.address.row, cell.address.column))
  }
  for coord, _ in right.sparse_edits {
    coords.insert(coord)
  }
  for coord, _ in right.sparse_cache_edits {
    coords.insert(coord)
  }
  let sorted = coords.to_array()
  sorted.sort_by((a, b) => {
    if a.0 == b.0 {
      a.1.compare(b.1)
    } else {
      a.0.compare(b.0)
    }
  })
  sorted
}

///|
fn xlsx_diff_needs_snapshot(session : Session) -> Bool {
  session.row_blocks is Some(_) || session.sheets.iter().any(s => s.deferred)
}

///|
fn xlsx_diff_open_snapshot(session : Session) -> Session raise @failure.Failure {
  let bytes = session.save()
  let budget : @archive.Budget = {
    ..session.budget,
    file_bytes: session.budget.output_bytes,
    retained_bytes: @archive.fit_budget_i32(session.budget.output_bytes),
  }
  Session::open(bytes, budget)
}

///|
fn xlsx_diff_run(
  left : Session,
  right : Session,
  left_revision : Int32,
  right_revision : Int32,
  diff_budget : XlsxDiffBudget,
) -> XlsxDiffSession raise @failure.Failure {
  let items : Array[XlsxDiffItem] = []
  let unrefined : Array[Json] = []
  let mut cells_checked : Int32 = 0
  let mut truncated = false
  let mut trunc_reason = ""
  let next_id : Ref[Int32] = { val: 1, }
  fn push_item(
    kind : String,
    summary : String,
    left_anchor : Json?,
    right_anchor : Json?,
    locatable : Bool,
    recalc_impact : Bool,
    details : Json?,
  ) -> Bool {
    if items.length() >= diff_budget.max_diffs {
      truncated = true
      trunc_reason = "max-diffs"
      return false
    }
    let id = "diff-" + next_id.val.to_string()
    next_id.val += 1
    items.push({
      id,
      kind,
      summary,
      leftAnchor: left_anchor,
      rightAnchor: right_anchor,
      locatable,
      recalcImpact: recalc_impact,
      details,
    })
    true
  }
  let left_by_name : Map[String, (Int32, Sheet)] = Map([])
  for i, sheet in left.sheets {
    left_by_name[sheet.name] = (i, sheet)
  }
  let right_by_name : Map[String, (Int32, Sheet)] = Map([])
  for i, sheet in right.sheets {
    right_by_name[sheet.name] = (i, sheet)
  }
  let mut left_idx_stopped = left.sheets.length()
  for li, left_sheet in left.sheets {
    if truncated {
      left_idx_stopped = li
      break
    }
    match right_by_name.get(left_sheet.name) {
      None => {
        let anchor = xlsx_diff_sheet_anchor(left_sheet.name)
        if !push_item(
            "sheet-delete",
            "Removed sheet '\{left_sheet.name}'",
            Some(anchor),
            None,
            true,
            false,
            Some({ "sheet": Json(left_sheet.name) }),
          ) {
          left_idx_stopped = li
          break
        }
      }
      Some((ri, right_sheet)) => {
        let left_chart = left_sheet.is_chart()
        let right_chart = right_sheet.is_chart()
        if left_chart != right_chart {
          let anchor = xlsx_diff_sheet_anchor(left_sheet.name)
          if !push_item(
              "sheet-kind",
              "Sheet kind changed for '\{left_sheet.name}'",
              Some(anchor),
              Some(anchor),
              true,
              false,
              Some({
                "leftKind": Json(
                  if left_chart {
                    "chartsheet"
                  } else {
                    "worksheet"
                  },
                ),
                "rightKind": Json(
                  if right_chart {
                    "chartsheet"
                  } else {
                    "worksheet"
                  },
                ),
              }),
            ) {
            left_idx_stopped = li
            break
          }
          continue
        }
        if left_chart {
          continue
        }
        for
          axis_item in xlsx_diff_axis_items(
            left_sheet.name,
            left_sheet,
            right_sheet,
          ) {
          let (label, _axis_kind, anchor, details) = axis_item
          if !push_item(
              "format",
              label,
              Some(anchor),
              Some(anchor),
              true,
              false,
              Some(details),
            ) {
            unrefined.push(
              xlsx_diff_unrefined_sheet(left_sheet.name, trunc_reason),
            )
            left_idx_stopped = li + 1
            break
          }
        }
        if truncated {
          break
        }
        let coords = xlsx_diff_collect_coords(left_sheet, right_sheet)
        let last = coords.last().unwrap_or((1, 1))
        fn record_rest(coord : (Int32, Int32)) -> Unit raise @failure.Failure {
          unrefined.push(
            xlsx_diff_unrefined_range(
              left_sheet.name,
              coord.0,
              coord.1,
              last.0,
              last.1,
              trunc_reason,
            ),
          )
        }
        for coord in coords {
          if truncated || cells_checked >= diff_budget.max_cells {
            if !truncated {
              truncated = true
              trunc_reason = "max-cells"
            }
            record_rest(coord)
            left_idx_stopped = li + 1
            break
          }
          cells_checked += 1
          let addr : Address = { row: coord.0, column: coord.1, }
          let (l_present, l_val, l_formula) = xlsx_diff_effective_cell(
            left, li, left_sheet, addr,
          )
          let (r_present, r_val, r_formula) = xlsx_diff_effective_cell(
            right, ri, right_sheet, addr,
          )
          let l_style = xlsx_diff_style_at(left, left_sheet, addr)
          let r_style = xlsx_diff_style_at(right, right_sheet, addr)
          let style_fields = xlsx_diff_style_changes(l_style, r_style)
          let formula_changed = l_formula != r_formula
          let value_changed = l_val != r_val
          if !formula_changed && !value_changed && style_fields.is_empty() {
            continue
          }
          let anchor = xlsx_diff_cell_anchor(left_sheet.name, coord.0, coord.1)
          let ref_name = addr.name()
          let l_anchor : Json? = if l_present { Some(anchor) } else { None }
          let r_anchor : Json? = if r_present { Some(anchor) } else { None }
          let mut pushed = true
          if formula_changed {
            pushed = push_item(
              "formula",
              "Formula changed at \{left_sheet.name}!\{ref_name}",
              l_anchor,
              r_anchor,
              true,
              false,
              Some({
                "leftFormula": xlsx_diff_format_formula(l_formula),
                "rightFormula": xlsx_diff_format_formula(r_formula),
                "leftValue": l_val.to_json(),
                "rightValue": r_val.to_json(),
                "valueChanged": Json(value_changed),
              }),
            )
          } else if value_changed {
            let recalc = l_formula is Some(_)
            let label = if recalc { "Recalculated value" } else { "Value" }
            pushed = push_item(
              "value",
              "\{label} changed at \{left_sheet.name}!\{ref_name}",
              l_anchor,
              r_anchor,
              true,
              recalc,
              Some({
                "leftValue": l_val.to_json(),
                "rightValue": r_val.to_json(),
                "formula": xlsx_diff_format_formula(l_formula),
              }),
            )
          }
          if pushed && !style_fields.is_empty() {
            pushed = push_item(
              "format",
              "Format changed at \{left_sheet.name}!\{ref_name}",
              l_anchor,
              r_anchor,
              true,
              false,
              Some({
                "leftFormat": Json(l_style.format),
                "rightFormat": Json(r_style.format),
                "changedFields": Json::array(style_fields.map(Json::string)),
              }),
            )
          }
          if !pushed {
            record_rest(coord)
            left_idx_stopped = li + 1
            break
          }
        }
        if truncated {
          break
        }
      }
    }
  }
  if truncated {
    for j in left_idx_stopped..<left.sheets.length() {
      unrefined.push(
        xlsx_diff_unrefined_sheet(left.sheets[j].name, trunc_reason),
      )
    }
    for right_sheet in right.sheets {
      if !left_by_name.contains(right_sheet.name) {
        unrefined.push(
          xlsx_diff_unrefined_sheet(right_sheet.name, trunc_reason),
        )
      }
    }
  } else {
    let mut right_stopped = right.sheets.length()
    for ri, right_sheet in right.sheets {
      if !left_by_name.contains(right_sheet.name) {
        let anchor = xlsx_diff_sheet_anchor(right_sheet.name)
        if !push_item(
            "sheet-insert",
            "Added sheet '\{right_sheet.name}'",
            None,
            Some(anchor),
            true,
            false,
            Some({ "sheet": Json(right_sheet.name) }),
          ) {
          right_stopped = ri
          break
        }
      }
    }
    if truncated {
      for j in right_stopped..<right.sheets.length() {
        let rs = right.sheets[j]
        if !left_by_name.contains(rs.name) {
          unrefined.push(xlsx_diff_unrefined_sheet(rs.name, trunc_reason))
        }
      }
    }
  }
  {
    left_revision,
    right_revision,
    truncated,
    unrefined_ranges: unrefined,
    items,
    closed: false,
  }
}

///|
/// Compares two live XLSX sessions without mutating either session.
pub fn compare_xlsx_session(
  left : Session,
  right : Session,
  diff_budget~ : XlsxDiffBudget = XlsxDiffBudget::default(),
  right_revision? : Int32,
) -> XlsxDiffSession raise @failure.Failure {
  left.check()
  right.check()
  let validated = XlsxDiffBudget::new(
    max_cells=diff_budget.max_cells,
    max_diffs=diff_budget.max_diffs,
  )
  let l_rev = left.revision
  let r_rev = right_revision.unwrap_or(right.revision)
  let left_snap = if xlsx_diff_needs_snapshot(left) {
    Some(xlsx_diff_open_snapshot(left))
  } else {
    None
  }
  defer (match left_snap {
    Some(s) => s.close()
    None => ()
  })
  let right_snap = if xlsx_diff_needs_snapshot(right) {
    Some(xlsx_diff_open_snapshot(right))
  } else {
    None
  }
  defer (match right_snap {
    Some(s) => s.close()
    None => ()
  })
  let l_eff = left_snap.unwrap_or(left)
  let r_eff = right_snap.unwrap_or(right)
  xlsx_diff_run(l_eff, r_eff, l_rev, r_rev, validated)
}

///|
/// Compares a live XLSX session against candidate XLSX package bytes without mutating `self`.
pub fn Session::compare_xlsx(
  self : Session,
  right_bytes : Bytes,
  budget : @archive.Budget,
  diff_budget~ : XlsxDiffBudget = XlsxDiffBudget::default(),
  right_revision? : Int32,
) -> XlsxDiffSession raise @failure.Failure {
  self.check()
  let right = Session::open(right_bytes, budget)
  defer right.close()
  compare_xlsx_session(self, right, diff_budget~, right_revision?)
}

///|
fn xlsx_geom_object_kind(obj : SheetObject) -> String {
  if obj.chart is Some(_) {
    "chart"
  } else if obj.slicer is Some(_) {
    "slicer"
  } else if obj.timeline is Some(_) {
    "timeline"
  } else if obj.shape is Some(_) {
    "shape"
  } else if obj.media is Some(_) {
    "image"
  } else {
    "object"
  }
}

///|
fn xlsx_geom_merged_json(
  dims : Dimensions,
  merge : Range,
  base_row~ : Int32 = 1,
  base_col~ : Int32 = 1,
) -> Json {
  let x = dims.columns.position(merge.left)
  let y = dims.rows.position(merge.top)
  let width = (dims.columns.position(merge.right + 1) - x).max(0.0)
  let height = (dims.rows.position(merge.bottom + 1) - y).max(0.0)
  {
    "row": Json((merge.top - base_row).max(0)),
    "col": Json((merge.left - base_col).max(0)),
    "rowSpan": Json(merge.bottom - merge.top + 1),
    "colSpan": Json(merge.right - merge.left + 1),
    "bounds": {
      "x": Json(x),
      "y": Json(y),
      "width": Json(width),
      "height": Json(height),
    },
  }
}

///|
/// Builds a `PageGeometryIndex`-compatible JSON payload for the active worksheet or print page.
pub fn Session::page_geometry_index(
  self : Session,
  revision : Int32,
  layout_id~ : Int32 = 0,
  sheet_id? : String,
  page~ : Int32 = 0,
  print_doc? : @layout.PositionedDocument,
) -> Json raise @failure.Failure {
  self.check_revision(revision, complete=false)
  guard page >= 0 else {
    @failure.reject("invalid-operation", "Geometry page index must be >= 0")
  }
  let target_id = sheet_id.unwrap_or(self.selection.0)
  let sheet_idx = self.sheet_index_loaded(target_id)
  let sheet = self.sheets[sheet_idx]
  let cached_grid : Grid? = match self.grid {
    Some(grid) if grid.revision == self.revision && grid.sheet == sheet.id =>
      Some(grid)
    _ => None
  }
  let dims = match cached_grid {
    Some(grid) => grid.dimensions
    None => sheet.dimensions.resolved(8.0, sheet.view.formulas)
  }
  let used = sheet.used()
  let used_width = dims.columns.position(used.right + 1).max(1.0)
  let used_height = dims.rows.position(used.bottom + 1).max(1.0)
  let (page_width, page_height, resolved_layout_id) = match print_doc {
    Some(doc) => {
      guard page < doc.pages.length() else {
        @failure.reject(
          "invalid-operation",
          "Geometry page index \{page} out of range (pages=\{doc.pages.length()})",
        )
      }
      let p = doc.pages[page]
      (p.width, p.height, layout_id)
    }
    None =>
      match cached_grid {
        Some(grid) =>
          (
            grid.width,
            grid.height,
            if layout_id > 0 {
              layout_id
            } else {
              grid.id
            },
          )
        None => (used_width, used_height, layout_id)
      }
  }
  let objects_json : Array[Json] = []
  let tables_json : Array[Json] = []
  if !sheet.is_chart() {
    let objects = match cached_grid {
      Some(grid) => grid.objects
      None => self.sheet_objects(sheet, dims)
    }
    for idx, obj in objects {
      let transform = if obj.rotation != 0 {
        let angle = obj.rotation.to_double() * @math.PI / (60000.0 * 180.0)
        let cos = @math.cos(angle)
        let sin = @math.sin(angle)
        let cx = obj.rect.x + obj.rect.width / 2.0
        let cy = obj.rect.y + obj.rect.height / 2.0
        Json::array([
          Json(cos),
          Json(sin),
          Json(-sin),
          Json(cos),
          Json(cx - cos * cx + sin * cy),
          Json(cy - sin * cx - cos * cy),
        ])
      } else {
        Json::array([
          Json(1.0),
          Json(0.0),
          Json(0.0),
          Json(1.0),
          Json(0.0),
          Json(0.0),
        ])
      }
      objects_json.push({
        "id": Json(obj.id),
        "kind": Json(xlsx_geom_object_kind(obj)),
        "x": Json(obj.rect.x),
        "y": Json(obj.rect.y),
        "width": Json(obj.rect.width),
        "height": Json(obj.rect.height),
        "transform": transform,
        "zIndex": Json(idx),
        "readOnly": Json(!obj.pointer_selectable),
      })
    }
    let defs = self
      .table_definitions(self.sheets, self.workbook, self.parts)
      .filter(t => t.sheet == sheet.id)
    let covered_merges : Set[Int32] = Set([])
    for table in defs {
      let x = dims.columns.position(table.range.left)
      let y = dims.rows.position(table.range.top)
      let width = (dims.columns.position(table.range.right + 1) - x).max(0.0)
      let height = (dims.rows.position(table.range.bottom + 1) - y).max(0.0)
      let row_bounds : Array[Json] = []
      let row_end = table.range.bottom.min(
        table.range.top + MaxGeometryTableRows - 1,
      )
      for r = table.range.top; r <= row_end + 1; r = r + 1 {
        row_bounds.push(Json(dims.rows.position(r)))
      }
      let col_bounds : Array[Json] = []
      let col_end = table.range.right.min(
        table.range.left + MaxGeometryTableCols - 1,
      )
      for c = table.range.left; c <= col_end + 1; c = c + 1 {
        col_bounds.push(Json(dims.columns.position(c)))
      }
      let table_merges : Array[Json] = []
      for mi, merge in sheet.merges {
        if merge.intersects(table.range) {
          covered_merges.insert(mi)
          if table_merges.length() < MaxGeometryMerges {
            table_merges.push(
              xlsx_geom_merged_json(
                dims,
                merge,
                base_row=table.range.top,
                base_col=table.range.left,
              ),
            )
          }
        }
      }
      let table_id = if table.name.is_empty() {
        "table-\{table.id}"
      } else {
        table.name
      }
      tables_json.push({
        "id": Json(table_id),
        "x": Json(x),
        "y": Json(y),
        "width": Json(width),
        "height": Json(height),
        "rowBounds": Json::array(row_bounds),
        "colBounds": Json::array(col_bounds),
        "mergedCells": Json::array(table_merges),
      })
    }
    let loose_merges : Array[Json] = []
    for mi, merge in sheet.merges {
      if !covered_merges.contains(mi) &&
        loose_merges.length() < MaxGeometryMerges {
        loose_merges.push(xlsx_geom_merged_json(dims, merge))
      }
    }
    if !loose_merges.is_empty() {
      tables_json.push({
        "id": Json(sheet.id),
        "x": Json(0.0),
        "y": Json(0.0),
        "width": Json(used_width),
        "height": Json(used_height),
        "rowBounds": Json::array([]),
        "colBounds": Json::array([]),
        "mergedCells": Json::array(loose_merges),
      })
    }
  }
  {
    "revision": Json(self.revision),
    "layoutId": Json(resolved_layout_id),
    "page": Json(page),
    "width": Json(page_width),
    "height": Json(page_height),
    "objects": Json::array(objects_json),
    "lines": Json::array([]),
    "tables": Json::array(tables_json),
  }
}
