///|
/// Round 2 XLSX formula engine additions:
/// - `FormulaCapability` classification and external/unresolved tracking (P0-03)
/// - Deduplicated dirty-queue helpers, structural bounds, and delta APIs (A-01)
/// - Dynamic-array spill footprint hydration and query APIs (P0-02)
/// - Real execution-path fault injection hooks for G07 verification (A-03)

///|
/// Classification of a formula's evaluability and static dependency safety.
#derive(Debug, Eq)
pub(all) enum FormulaCapability {
  Computable
  UnsupportedFunction(Array[String])
  UnresolvedDeps(String)
}

///|
/// Real execution-path fault injection hook used solely for G07 oracle testing.
#derive(Debug, Eq)
pub(all) enum CalcFaultInjection {
  None
  DropDepInvalidation(
    source_sheet~ : String,
    source_coord~ : @store.CellCoord,
    target_sheet~ : String,
    target_coord~ : @store.CellCoord,
  )
  SkipEvalCell(sheet~ : String, coord~ : @store.CellCoord)
  OmitFormulaFromGraph(sheet~ : String, coord~ : @store.CellCoord)
}

///|
priv struct StructuralDirtyBounds {
  mut min_row : Int32?
  mut min_col : Int32?
}

///|
fn StructuralDirtyBounds::clone(
  self : StructuralDirtyBounds,
) -> StructuralDirtyBounds {
  StructuralDirtyBounds::{ min_row: self.min_row, min_col: self.min_col, }
}

///|
fn clone_sheet_coord_set(
  src : Map[(String, @store.CellCoord), Bool],
) -> Map[(String, @store.CellCoord), Bool] {
  let out : Map[(String, @store.CellCoord), Bool] = Map([])
  src.each((k, v) => out[k] = v)
  out
}

///|
fn clone_sheet_coord_map(
  src : Map[Int32, Map[@store.CellCoord, Bool]],
) -> Map[Int32, Map[@store.CellCoord, Bool]] {
  let out : Map[Int32, Map[@store.CellCoord, Bool]] = Map([])
  src.each((sid, coords) => {
    let copy_coords : Map[@store.CellCoord, Bool] = Map([])
    coords.each((c, v) => copy_coords[c] = v)
    out[sid] = copy_coords
  })
  out
}

///|
fn clone_structural_dirty(
  src : Map[Int32, StructuralDirtyBounds],
) -> Map[Int32, StructuralDirtyBounds] {
  let out : Map[Int32, StructuralDirtyBounds] = Map([])
  src.each((sid, b) => out[sid] = b.clone())
  out
}

///|
fn is_supported_function(upper : String) -> Bool {
  match upper {
    "SUM"
    | "AVERAGE"
    | "COUNT"
    | "COUNTA"
    | "MIN"
    | "MAX"
    | "IF"
    | "IFERROR"
    | "ABS"
    | "ROUND"
    | "LEN"
    | "CONCAT"
    | "FORMULATEXT"
    | "SEQUENCE"
    | "DATE"
    | "SUBTOTAL" => true
    _ => false
  }
}

///|
fn is_dynamic_ref_function(upper : String) -> Bool {
  upper == "INDIRECT" || upper == "OFFSET"
}

///|
fn push_unique_string(arr : Array[String], value : String) -> Unit {
  for item in arr {
    if item == value {
      return
    }
  }
  arr.push(value)
}

///|
fn classify_ast(expr : Expr, unsupported : Array[String]) -> String? {
  match expr {
    EmptyArg
    | Number(_)
    | Text(_)
    | Bool(_)
    | Error(_)
    | CellRef(..)
    | RangeRef(..)
    | SpillRef(..) => None
    RefUnion(items) => {
      for item in items {
        match classify_ast(item, unsupported) {
          Some(reason) => return Some(reason)
          None => ()
        }
      }
      None
    }
    Unary(expr~, ..) => classify_ast(expr, unsupported)
    Binary(left~, right~, ..) => {
      match classify_ast(left, unsupported) {
        Some(reason) => return Some(reason)
        None => ()
      }
      classify_ast(right, unsupported)
    }
    Call(name~, args~) => {
      let upper = name.to_upper()
      if is_dynamic_ref_function(upper) {
        return Some("dynamic reference function: \{upper}")
      }
      if !is_supported_function(upper) {
        push_unique_string(unsupported, upper)
      }
      for arg in args {
        match classify_ast(arg, unsupported) {
          Some(reason) => return Some(reason)
          None => ()
        }
      }
      None
    }
  }
}

///|
/// Classify an Excel formula expression into `Computable`, `UnsupportedFunction`,
/// or `UnresolvedDeps`.
pub fn classify_formula(expr : String) -> FormulaCapability {
  let ast = match parse_formula(expr) {
    Ok(e) => e
    Err(msg) => return FormulaCapability::UnresolvedDeps(msg)
  }
  let unsupported : Array[String] = []
  match classify_ast(ast, unsupported) {
    Some(reason) => FormulaCapability::UnresolvedDeps(reason)
    None =>
      if unsupported.is_empty() {
        FormulaCapability::Computable
      } else {
        FormulaCapability::UnsupportedFunction(unsupported)
      }
  }
}

///|
fn push_unique_dep(
  wb : CalcWorkbook,
  deps : Array[FacetDep],
  target : DepTarget,
  facet : DepFacet,
) -> Unit {
  for d in deps {
    if d.target == target && d.facet == facet {
      return
    }
  }
  let rev = wb.get_facet_rev(target, facet)
  deps.push(FacetDep::{ target, facet, rev, })
}

///|
fn collect_static_deps(
  wb : CalcWorkbook,
  sheet_id : Int32,
  expr : Expr,
  dr : Int32,
  dc : Int32,
  deps : Array[FacetDep],
) -> Unit {
  match expr {
    EmptyArg | Number(_) | Text(_) | Bool(_) | Error(_) => ()
    CellRef(sheet~, coord~) => {
      let sid = match sheet {
        None => Some(sheet_id)
        Some(name) => wb.find_sheet_id(name)
      }
      match (sid, coord.resolve(dr, dc)) {
        (Some(target_sid), Some((row, col))) =>
          push_unique_dep(
            wb,
            deps,
            DepTarget::Cell(sheet_id=target_sid, row~, col~),
            DepFacet::Value,
          )
        _ => ()
      }
    }
    RangeRef(sheet~, start~, end~) => {
      let sid = match sheet {
        None => Some(sheet_id)
        Some(name) => wb.find_sheet_id(name)
      }
      match (sid, start.resolve(dr, dc), end.resolve(dr, dc)) {
        (Some(target_sid), Some(s), Some(e)) =>
          push_unique_dep(
            wb,
            deps,
            DepTarget::Range(
              sheet_id=target_sid,
              r1=s.0.min(e.0),
              c1=s.1.min(e.1),
              r2=s.0.max(e.0),
              c2=s.1.max(e.1),
            ),
            DepFacet::Value,
          )
        _ => ()
      }
    }
    SpillRef(sheet~, anchor~) => {
      let sid = match sheet {
        None => Some(sheet_id)
        Some(name) => wb.find_sheet_id(name)
      }
      match (sid, anchor.resolve(dr, dc)) {
        (Some(target_sid), Some((row, col))) => {
          let target = DepTarget::Cell(sheet_id=target_sid, row~, col~)
          push_unique_dep(wb, deps, target, DepFacet::SpillShape)
          push_unique_dep(wb, deps, target, DepFacet::SpillValues)
          push_unique_dep(wb, deps, target, DepFacet::Value)
        }
        _ => ()
      }
    }
    RefUnion(items) =>
      for item in items {
        collect_static_deps(wb, sheet_id, item, dr, dc, deps)
      }
    Unary(expr~, ..) => collect_static_deps(wb, sheet_id, expr, dr, dc, deps)
    Binary(left~, right~, ..) => {
      collect_static_deps(wb, sheet_id, left, dr, dc, deps)
      collect_static_deps(wb, sheet_id, right, dr, dc, deps)
    }
    Call(name~, args~) => {
      let upper = name.to_upper()
      if upper == "DATE" {
        push_unique_dep(wb, deps, DepTarget::Env, DepFacet::CalcEnv)
      } else if upper == "FORMULATEXT" && args.length() >= 1 {
        match args[0] {
          CellRef(sheet~, coord~) => {
            let sid = match sheet {
              None => Some(sheet_id)
              Some(sname) => wb.find_sheet_id(sname)
            }
            match (sid, coord.resolve(dr, dc)) {
              (Some(target_sid), Some((row, col))) =>
                push_unique_dep(
                  wb,
                  deps,
                  DepTarget::Cell(sheet_id=target_sid, row~, col~),
                  DepFacet::FormulaSource,
                )
              _ => ()
            }
          }
          _ => ()
        }
      } else if upper == "SUBTOTAL" && args.length() >= 2 {
        match args[1] {
          RangeRef(sheet~, ..) => {
            let sid = match sheet {
              None => Some(sheet_id)
              Some(sname) => wb.find_sheet_id(sname)
            }
            match sid {
              Some(target_sid) =>
                push_unique_dep(
                  wb,
                  deps,
                  DepTarget::SheetVisibility(sheet_id=target_sid),
                  DepFacet::Visibility,
                )
              None => ()
            }
          }
          _ => ()
        }
      }
      for arg in args {
        collect_static_deps(wb, sheet_id, arg, dr, dc, deps)
      }
    }
  }
}

///|
fn CalcWorkbook::extract_static_deps(
  self : CalcWorkbook,
  sheet_id : Int32,
  ast : Expr,
  dr : Int32,
  dc : Int32,
) -> Array[FacetDep] {
  let deps : Array[FacetDep] = []
  collect_static_deps(self, sheet_id, ast, dr, dc, deps)
  deps
}

///|
fn CalcWorkbook::sheet_name_of(self : CalcWorkbook, sheet_id : Int32) -> String {
  match self.sheet_entry_by_id(sheet_id) {
    Some(e) => e.name
    None => ""
  }
}

///|
fn CalcWorkbook::queue_item_of(
  self : CalcWorkbook,
  key : CellKey,
) -> (String, @store.CellCoord) {
  (self.sheet_name_of(key.sheet_id), make_coord(key.row, key.col))
}

///|
fn CalcWorkbook::mark_formula_dirty(
  self : CalcWorkbook,
  key : CellKey,
  entry : FormulaEntry,
) -> Unit {
  entry.dirty = true
  let item = self.queue_item_of(key)
  if !self.dirty_formula_set.contains(item) {
    self.dirty_formula_set[item] = true
    self.dirty_formula_queue.push(item)
  }
}

///|
fn CalcWorkbook::clear_formula_dirty(
  self : CalcWorkbook,
  key : CellKey,
  entry : FormulaEntry,
) -> Unit {
  entry.dirty = false
  self.dirty_formula_set.remove(self.queue_item_of(key))
}

///|
fn CalcWorkbook::track_sheet_formula(
  self : CalcWorkbook,
  key : CellKey,
) -> Unit {
  let canon = self.sheet_name_of(key.sheet_id).to_lower()
  let map = match self.sheet_formula_map.get(canon) {
    Some(m) => m
    None => {
      let created : Map[@store.CellCoord, Bool] = Map([])
      self.sheet_formula_map[canon] = created
      created
    }
  }
  map[make_coord(key.row, key.col)] = true
}

///|
fn CalcWorkbook::untrack_sheet_formula(
  self : CalcWorkbook,
  key : CellKey,
) -> Unit {
  let canon = self.sheet_name_of(key.sheet_id).to_lower()
  match self.sheet_formula_map.get(canon) {
    Some(m) => {
      m.remove(make_coord(key.row, key.col))
      if m.is_empty() {
        self.sheet_formula_map.remove(canon)
      }
    }
    None => ()
  }
}

///|
fn CalcWorkbook::record_cleared_spill(
  self : CalcWorkbook,
  key : CellKey,
) -> Unit {
  let map = match self.cleared_spills.get(key.sheet_id) {
    Some(m) => m
    None => {
      let created : Map[@store.CellCoord, Bool] = Map([])
      self.cleared_spills[key.sheet_id] = created
      created
    }
  }
  map[make_coord(key.row, key.col)] = true
}

///|
fn CalcWorkbook::unrecord_cleared_spill(
  self : CalcWorkbook,
  key : CellKey,
) -> Unit {
  match self.cleared_spills.get(key.sheet_id) {
    Some(m) => {
      m.remove(make_coord(key.row, key.col))
      if m.is_empty() {
        self.cleared_spills.remove(key.sheet_id)
      }
    }
    None => ()
  }
}

///|
fn CalcWorkbook::record_structural_dirty(
  self : CalcWorkbook,
  sheet_id : Int32,
  t : AxisTransform,
) -> Unit {
  let bounds = match self.structural_dirty.get(sheet_id) {
    Some(b) => b
    None => {
      let created = StructuralDirtyBounds::{ min_row: None, min_col: None, }
      self.structural_dirty[sheet_id] = created
      created
    }
  }
  match t {
    InsertRows(at~, ..) | DeleteRows(at~, ..) =>
      bounds.min_row = match bounds.min_row {
        Some(prev) => Some(prev.min(at))
        None => Some(at)
      }
    MoveRows(from~, to~, ..) => {
      let m = from.min(to)
      bounds.min_row = match bounds.min_row {
        Some(prev) => Some(prev.min(m))
        None => Some(m)
      }
    }
    InsertCols(at~, ..) | DeleteCols(at~, ..) =>
      bounds.min_col = match bounds.min_col {
        Some(prev) => Some(prev.min(at))
        None => Some(at)
      }
  }
}

///|
fn CalcWorkbook::is_dropped_dep_edge(
  self : CalcWorkbook,
  source_key : CellKey,
  target_key : CellKey,
) -> Bool {
  match self.fault_injection {
    DropDepInvalidation(
      source_sheet~,
      source_coord~,
      target_sheet~,
      target_coord~,
    ) =>
      if source_key.row != source_coord.row ||
        source_key.col != source_coord.col ||
        target_key.row != target_coord.row ||
        target_key.col != target_coord.col {
        false
      } else {
        let src_name = self.sheet_name_of(source_key.sheet_id)
        let dst_name = self.sheet_name_of(target_key.sheet_id)
        @store.eq_sheet_name(src_name, source_sheet) &&
        @store.eq_sheet_name(dst_name, target_sheet)
      }
    _ => false
  }
}

///|
fn CalcWorkbook::filter_dropped_dep_ids(
  self : CalcWorkbook,
  source_key : CellKey,
  ids : Array[Int32],
) -> Array[Int32] {
  match self.fault_injection {
    None => ids
    _ => {
      let out : Array[Int32] = []
      for nid in ids {
        match self.node_to_key.get(nid) {
          Some(dk) =>
            if !self.is_dropped_dep_edge(source_key, dk) {
              out.push(nid)
            }
          None => out.push(nid)
        }
      }
      out
    }
  }
}

///|
fn CalcWorkbook::is_skip_eval_fault(self : CalcWorkbook, key : CellKey) -> Bool {
  match self.fault_injection {
    SkipEvalCell(sheet~, coord~) =>
      key.row == coord.row &&
      key.col == coord.col &&
      @store.eq_sheet_name(self.sheet_name_of(key.sheet_id), sheet)
    _ => false
  }
}

///|
fn CalcWorkbook::is_omit_formula_fault(
  self : CalcWorkbook,
  sheet : String,
  coord : @store.CellCoord,
) -> Bool {
  match self.fault_injection {
    OmitFormulaFromGraph(sheet=target_sheet, coord=target_coord) =>
      coord == target_coord && @store.eq_sheet_name(sheet, target_sheet)
    _ => false
  }
}

///|
/// Configure a real execution-path fault injection hook for G07 verification.
pub fn CalcWorkbook::set_fault_injection(
  self : CalcWorkbook,
  fault : CalcFaultInjection,
) -> Unit {
  self.fault_injection = fault
}

///|
/// Return sorted active formula coordinates on `sheet_name` without scanning
/// `self.formulas`.
pub fn CalcWorkbook::sheet_formula_coords(
  self : CalcWorkbook,
  sheet_name : String,
) -> Array[@store.CellCoord] {
  let canon = sheet_name.to_lower()
  let out : Array[@store.CellCoord] = []
  match self.sheet_formula_map.get(canon) {
    Some(map) => map.each((c, _) => out.push(c))
    None => ()
  }
  out.sort()
  out
}

///|
/// Return whether `sheet_name` has unacknowledged structural mutations.
pub fn CalcWorkbook::has_structural_change(
  self : CalcWorkbook,
  sheet_name : String,
) -> Bool {
  let sid = match self.find_sheet_id(sheet_name) {
    Some(id) => id
    None => return false
  }
  self.structural_dirty.contains(sid)
}

///|
/// Return the smallest 1-based row affected by structural mutations on `sheet_name`.
pub fn CalcWorkbook::min_structural_row(
  self : CalcWorkbook,
  sheet_name : String,
) -> Int32? {
  let sid = match self.find_sheet_id(sheet_name) {
    Some(id) => id
    None => return None
  }
  match self.structural_dirty.get(sid) {
    Some(b) => b.min_row
    None => None
  }
}

///|
/// Return the smallest 1-based column affected by structural mutations on `sheet_name`.
pub fn CalcWorkbook::min_structural_col(
  self : CalcWorkbook,
  sheet_name : String,
) -> Int32? {
  let sid = match self.find_sheet_id(sheet_name) {
    Some(id) => id
    None => return None
  }
  match self.structural_dirty.get(sid) {
    Some(b) => b.min_col
    None => None
  }
}

///|
/// Clear recorded structural dirty bounds across all sheets.
pub fn CalcWorkbook::clear_structural_dirty(self : CalcWorkbook) -> Unit {
  self.structural_dirty.clear()
}

///|
/// Return coordinates evaluated during the most recent `recalculate()`.
pub fn CalcWorkbook::last_recalc_evaluated_coords(
  self : CalcWorkbook,
) -> Array[(String, @store.CellCoord)] {
  self.last_evaluated_coords.copy()
}

///|
/// Return the count of dirty-queue formulas touched during the most recent `recalculate()`.
pub fn CalcWorkbook::last_recalc_touched_formula_count(
  self : CalcWorkbook,
) -> Int32 {
  self.last_touched_formula_count
}

///|
/// Return the stored `FormulaCapability` for `(sheet, coord)` (`Computable` for non-formula cells).
pub fn CalcWorkbook::formula_capability(
  self : CalcWorkbook,
  sheet : String,
  coord : @store.CellCoord,
) -> FormulaCapability {
  let sid = match self.find_sheet_id(sheet) {
    Some(id) => id
    None => return FormulaCapability::Computable
  }
  match
    self.formulas.get(CellKey::{
      sheet_id: sid,
      row: coord.row,
      col: coord.col,
    }) {
    Some(entry) => entry.capability
    None => FormulaCapability::Computable
  }
}

///|
/// Return sorted coordinates on `sheet_name` whose unsupported formulas require external recalculation.
pub fn CalcWorkbook::needs_external_recalc_coords(
  self : CalcWorkbook,
  sheet_name : String,
) -> Array[@store.CellCoord] {
  let out : Array[@store.CellCoord] = []
  self.needs_external_recalc_set.each((pair, _) => {
    if @store.eq_sheet_name(pair.0, sheet_name) {
      out.push(pair.1)
    }
  })
  out.sort()
  out
}

///|
/// Return whether `(sheet, coord)` is flagged as needing external recalculation.
pub fn CalcWorkbook::is_needs_external_recalc(
  self : CalcWorkbook,
  sheet : String,
  coord : @store.CellCoord,
) -> Bool {
  let sid = match self.find_sheet_id(sheet) {
    Some(id) => id
    None => return false
  }
  match
    self.formulas.get(CellKey::{
      sheet_id: sid,
      row: coord.row,
      col: coord.col,
    }) {
    Some(entry) => entry.needs_external_recalc
    None => false
  }
}

///|
/// Return whether `sheet_name` contains any formula classified as `UnresolvedDeps`.
pub fn CalcWorkbook::has_unresolved_formulas(
  self : CalcWorkbook,
  sheet_name : String,
) -> Bool {
  let mut found = false
  self.unresolved_formula_set.each((pair, _) => {
    if @store.eq_sheet_name(pair.0, sheet_name) {
      found = true
    }
  })
  found
}

///|
/// Return sorted coordinates on `sheet_name` classified as `UnresolvedDeps`.
pub fn CalcWorkbook::unresolved_formula_coords(
  self : CalcWorkbook,
  sheet_name : String,
) -> Array[@store.CellCoord] {
  let out : Array[@store.CellCoord] = []
  self.unresolved_formula_set.each((pair, _) => {
    if @store.eq_sheet_name(pair.0, sheet_name) {
      out.push(pair.1)
    }
  })
  out.sort()
  out
}

///|
/// Register an initial hydrated dynamic-array spill footprint loaded from an `.xlsx`
/// `<f t="array" ref="...">` element so derived cells are recognized as owned by `anchor`.
pub fn CalcWorkbook::register_initial_spill_footprint(
  self : CalcWorkbook,
  sheet_name : String,
  anchor : @store.CellCoord,
  r1 : Int32,
  c1 : Int32,
  r2 : Int32,
  c2 : Int32,
) -> Unit {
  let sid = self.ensure_sheet(sheet_name)
  let lo_r = r1.min(r2)
  let hi_r = r1.max(r2)
  let lo_c = c1.min(c2)
  let hi_c = c1.max(c2)
  let anchor_key = CellKey::{ sheet_id: sid, row: anchor.row, col: anchor.col, }
  let values : Array[@store.CellValue] = []
  let footprint : Array[CellKey] = []
  for r in lo_r..<=hi_r {
    for c in lo_c..<=hi_c {
      values.push(self.raw_grid_value(sid, r, c))
      if r != anchor.row || c != anchor.col {
        let ck = CellKey::{ sheet_id: sid, row: r, col: c, }
        self.spill_owner[ck] = anchor_key
        footprint.push(ck)
      }
    }
  }
  self.spill_regions[anchor_key] = SpillRegion::{
    anchor: make_coord(lo_r, lo_c),
    rows: hi_r - lo_r + 1,
    cols: hi_c - lo_c + 1,
    values: ReadOnlyArray::from_array(values),
  }
  match self.formulas.get(anchor_key) {
    Some(entry) => entry.spill_footprint = footprint
    None => ()
  }
}

///|
/// Return the active non-error spill range `(r1, c1, r2, c2)` anchored at `anchor`,
/// or `None` if `anchor` is non-spilling or currently `#SPILL!`.
pub fn CalcWorkbook::spill_range_of(
  self : CalcWorkbook,
  sheet_name : String,
  anchor : @store.CellCoord,
) -> (Int32, Int32, Int32, Int32)? {
  let sid = match self.find_sheet_id(sheet_name) {
    Some(id) => id
    None => return None
  }
  match
    self.spill_regions.get(CellKey::{
      sheet_id: sid,
      row: anchor.row,
      col: anchor.col,
    }) {
    Some(reg) =>
      Some(
        (
          reg.anchor.row,
          reg.anchor.col,
          reg.anchor.row + reg.rows - 1,
          reg.anchor.col + reg.cols - 1,
        ),
      )
    None => None
  }
}

///|
/// Return whether `(sheet_name, coord)` is a derived spill cell owned by another formula anchor.
pub fn CalcWorkbook::is_spill_derived_cell(
  self : CalcWorkbook,
  sheet_name : String,
  coord : @store.CellCoord,
) -> Bool {
  let sid = match self.find_sheet_id(sheet_name) {
    Some(id) => id
    None => return false
  }
  self.spill_owner.contains(CellKey::{
    sheet_id: sid,
    row: coord.row,
    col: coord.col,
  })
}

///|
/// Return the spill anchor owning `(sheet_name, coord)`, if any.
pub fn CalcWorkbook::spill_owner_of(
  self : CalcWorkbook,
  sheet_name : String,
  coord : @store.CellCoord,
) -> @store.CellCoord? {
  let sid = match self.find_sheet_id(sheet_name) {
    Some(id) => id
    None => return None
  }
  match
    self.spill_owner.get(CellKey::{
      sheet_id: sid,
      row: coord.row,
      col: coord.col,
    }) {
    Some(owner) => Some(make_coord(owner.row, owner.col))
    None => None
  }
}

///|
/// Return sorted coordinates on `sheet_name` cleared when a spill region shrank or errored.
pub fn CalcWorkbook::cleared_spill_coords(
  self : CalcWorkbook,
  sheet_name : String,
) -> Array[@store.CellCoord] {
  let sid = match self.find_sheet_id(sheet_name) {
    Some(id) => id
    None => return []
  }
  let out : Array[@store.CellCoord] = []
  match self.cleared_spills.get(sid) {
    Some(map) => map.each((c, _) => out.push(c))
    None => ()
  }
  out.sort()
  out
}

///|
/// Lightweight incremental literal cell update (O(delta), never calls `snapshot()`).
pub fn CalcWorkbook::apply_value_delta(
  self : CalcWorkbook,
  sheet : String,
  coord : @store.CellCoord,
  val : @store.CellValue,
) -> Unit {
  self.set_value(sheet, coord, val)
}

///|
/// Lightweight incremental formula update or removal (O(delta), never calls `snapshot()`).
pub fn CalcWorkbook::apply_formula_delta(
  self : CalcWorkbook,
  sheet : String,
  coord : @store.CellCoord,
  formula_text : String?,
  value_if_cleared~ : @store.CellValue = @store.CellValue::Empty,
  initial_cached_value? : @store.CellValue,
  is_initial_from_file~ : Bool = false,
) -> Result[Unit, String] {
  match formula_text {
    Some(expr) =>
      self.set_formula(
        sheet,
        coord,
        expr,
        initial_cached_value?,
        is_initial_from_file~,
      )
    None => {
      self.set_value(sheet, coord, value_if_cleared)
      Ok(())
    }
  }
}

///|
/// Replace `sheet`'s backing `@store.SheetGrid` incrementally for the given
/// `changed_coords` without cloning or snapshotting the workbook.
pub fn CalcWorkbook::replace_sheet_grid_incremental(
  self : CalcWorkbook,
  sheet : String,
  next_grid : @store.SheetGrid,
  changed_coords : Array[@store.CellCoord],
) -> Unit {
  let sid = self.ensure_sheet(sheet)
  let entry = match self.sheet_entry_by_id(sid) {
    Some(e) => e
    None => return
  }
  let old_grid = entry.grid
  let old_rows = old_grid.row_axis.len()
  let old_cols = old_grid.col_axis.len()
  let old_row_gen = old_grid.row_axis.generation()
  let old_col_gen = old_grid.col_axis.generation()
  let old_srev = old_grid.structural_revision
  entry.grid = next_grid
  let new_row_gen = next_grid.row_axis.generation()
  let new_col_gen = next_grid.col_axis.generation()
  let axis_changed = old_row_gen != new_row_gen ||
    old_col_gen != new_col_gen ||
    old_srev != next_grid.structural_revision
  if old_row_gen != new_row_gen || old_col_gen != new_col_gen {
    self.aggregates_reg.on_axis_changed(sid, new_row_gen, new_col_gen)
  } else if old_srev != next_grid.structural_revision {
    self.aggregates_reg.advance_tail_append(
      sid,
      old_rows,
      old_cols,
      new_row_gen,
      new_col_gen,
      next_grid.structural_revision,
    )
  }
  let rev = self.next_rev()
  for coord in changed_coords {
    let key = CellKey::{ sheet_id: sid, row: coord.row, col: coord.col, }
    let old_val = match old_grid.get_cell(coord.row, coord.col) {
      Some(rec) => rec.value
      None => @store.CellValue::Empty
    }
    let new_val = match next_grid.get_cell(coord.row, coord.col) {
      Some(rec) => rec.value
      None => @store.CellValue::Empty
    }
    if !(new_val is Empty) {
      self.unrecord_cleared_spill(key)
    }
    if !self.formulas.contains(key) && !same_cell_value(old_val, new_val) {
      if self.spill_owner.contains(key) {
        self.spill_owner.remove(key)
      }
      if !axis_changed {
        match next_grid.col_axis.id_at(coord.col) {
          Some(col_id) =>
            ignore(
              self.aggregates_reg.on_cell_changed(
                sid,
                col_id,
                coord.row,
                coord.col,
                old_val,
                new_val,
              ),
            )
          None => ()
        }
      }
      self.notify_cell_facet(key, DepFacet::Value, rev)
    }
  }
  if self.env.mode == CalcMode::Automatic {
    ignore(self.recalculate())
  }
}
