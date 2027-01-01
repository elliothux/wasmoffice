///|
priv enum FormulaKind {
  Direct(raw~ : String, ast~ : Expr)
  Shared(group_id~ : Int32, dr~ : Int32, dc~ : Int32)
}

///|
priv struct FormulaEntry {
  node_id : Int32
  mut kind : FormulaKind
  mut cached_value : @store.CellValue
  mut read_deps : Array[FacetDep]
  mut changed_at : UInt64
  mut verified_at : UInt64
  mut dirty : Bool
  mut force_eval : Bool
  mut eval_count : Int32
  mut spill_footprint : Array[CellKey]
  mut capability : FormulaCapability
  mut preserve_external : Bool
  mut needs_external_recalc : Bool
}

///|
fn FormulaEntry::clone(self : FormulaEntry) -> FormulaEntry {
  FormulaEntry::{
    node_id: self.node_id,
    kind: self.kind,
    cached_value: self.cached_value,
    read_deps: self.read_deps.copy(),
    changed_at: self.changed_at,
    verified_at: self.verified_at,
    dirty: self.dirty,
    force_eval: self.force_eval,
    eval_count: self.eval_count,
    spill_footprint: self.spill_footprint.copy(),
    capability: self.capability,
    preserve_external: self.preserve_external,
    needs_external_recalc: self.needs_external_recalc,
  }
}

///|
priv struct ChartBindingState {
  mut binding : ChartSeriesBinding
  sheet_id : Int32
  mut cached_values : ReadOnlyArray[@store.CellValue]
  mut dirty : Bool
}

///|
fn ChartBindingState::clone(self : ChartBindingState) -> ChartBindingState {
  ChartBindingState::{
    binding: self.binding,
    sheet_id: self.sheet_id,
    cached_values: self.cached_values,
    dirty: self.dirty,
  }
}

///|
priv struct SheetEntry {
  id : Int32
  name : String
  mut grid : @store.SheetGrid
}

///|
fn make_coord(row : Int32, col : Int32) -> @store.CellCoord {
  @store.CellCoord::new(row~, col~) catch {
    @base.OutOfBounds(..) =>
      abort("cell coordinate out of bounds (\{row}, \{col})")
    _ => abort("invalid cell coordinate (\{row}, \{col})")
  }
}

///|
let next_calc_workbook_id : Ref[UInt64] = Ref(1UL)

///|
/// Immutable snapshot of a `CalcWorkbook` for undo/redo restoration.
struct CalcWorkbookSnapshot {
  next_sheet_id : Int32
  next_node_id : Int32
  next_group_id : Int32
  rev : UInt64
  env : CalcEnv
  sheets : Array[SheetEntry]
  formulas : Map[CellKey, FormulaEntry]
  node_to_key : Map[Int32, CellKey]
  shared_groups : Map[Int32, SharedFormulaGroup]
  shared_group_at : Map[CellKey, Int32]
  spill_regions : Map[CellKey, SpillRegion]
  spill_regions_by_sheet : Map[Int32, Map[CellKey, SpillRegion]]
  spill_row_buckets : Map[Int32, Map[Int32, Map[CellKey, SpillRegion]]]
  spill_tall_by_sheet : Map[Int32, Map[CellKey, SpillRegion]]
  total_spill_cells : Int64
  spill_owner : Map[CellKey, CellKey]
  hidden_rows : Map[Int32, Map[Int32, Bool]]
  hidden_cols : Map[Int32, Map[Int32, Bool]]
  value_rev : Map[CellKey, UInt64]
  formula_source_rev : Map[CellKey, UInt64]
  spill_shape_rev : Map[CellKey, UInt64]
  spill_values_rev : Map[CellKey, UInt64]
  ref_identity_rev : Map[CellKey, UInt64]
  visibility_rev : Map[Int32, UInt64]
  structure_rev : Map[Int32, UInt64]
  aggregates : AggregateRegistrySnapshot
  dep_index : HybridDepIndex
  chart_bindings : Array[ChartBindingState]
  dirty_chart_parts_set : Map[String, Int32]
  last_stats : CalcStats
  dirty_formula_queue : Array[(String, @store.CellCoord)]
  dirty_formula_set : Map[(String, @store.CellCoord), Bool]
  sheet_formula_map : Map[String, Map[@store.CellCoord, Bool]]
  cross_sheet_dependents : Map[String, Map[(String, @store.CellCoord), Bool]]
  formula_cross_sheets : Map[CellKey, Array[String]]
  invalidated_chart_series : Map[(String, Int32), Bool]
  structural_dirty : Map[Int32, StructuralDirtyBounds]
  needs_external_recalc_set : Map[(String, @store.CellCoord), Bool]
  unresolved_formula_set : Map[(String, @store.CellCoord), Bool]
  cleared_spills : Map[Int32, Map[@store.CellCoord, Bool]]
  last_evaluated_coords : Array[(String, @store.CellCoord)]
  last_touched_formula_count : Int32
  last_structural_visited_formulas : Int32
  last_structural_metrics : StructuralTransformMetrics
  dynamic_array_budget : DynamicArrayBudget
  last_array_visited_coords : Int64
  last_array_error : @base.CoreError?
}

///|
/// Multi-sheet reactive calculation workbook driven by 8-facet Salsa memoization,
/// `TieredAggregateRegistry` (`Kulisch34`), `HybridDepIndex`, shared formulas,
/// dynamic-array spills, and chart series bindings.
struct CalcWorkbook {
  workbook_id_val : UInt64
  mut next_sheet_id : Int32
  mut next_node_id : Int32
  mut next_group_id : Int32
  mut rev : UInt64
  mut read_epoch_val : UInt64
  mut env : CalcEnv
  mut sheets : Array[SheetEntry]
  mut formulas : Map[CellKey, FormulaEntry]
  mut node_to_key : Map[Int32, CellKey]
  mut shared_groups : Map[Int32, SharedFormulaGroup]
  mut shared_group_at : Map[CellKey, Int32]
  mut spill_regions : Map[CellKey, SpillRegion]
  mut spill_regions_by_sheet : Map[Int32, Map[CellKey, SpillRegion]]
  mut spill_row_buckets : Map[Int32, Map[Int32, Map[CellKey, SpillRegion]]]
  mut spill_tall_by_sheet : Map[Int32, Map[CellKey, SpillRegion]]
  mut total_spill_cells : Int64
  mut spill_owner : Map[CellKey, CellKey]
  mut hidden_rows : Map[Int32, Map[Int32, Bool]]
  mut hidden_cols : Map[Int32, Map[Int32, Bool]]
  mut value_rev : Map[CellKey, UInt64]
  mut formula_source_rev : Map[CellKey, UInt64]
  mut spill_shape_rev : Map[CellKey, UInt64]
  mut spill_values_rev : Map[CellKey, UInt64]
  mut ref_identity_rev : Map[CellKey, UInt64]
  mut visibility_rev : Map[Int32, UInt64]
  mut structure_rev : Map[Int32, UInt64]
  aggregates_reg : TieredAggregateRegistry
  mut dep_index : HybridDepIndex
  mut chart_bindings : Array[ChartBindingState]
  mut dirty_chart_parts_set : Map[String, Int32]
  mut last_stats_val : CalcStats
  mut dirty_formula_queue : Array[(String, @store.CellCoord)]
  mut dirty_formula_set : Map[(String, @store.CellCoord), Bool]
  mut sheet_formula_map : Map[String, Map[@store.CellCoord, Bool]]
  mut cross_sheet_dependents : Map[
    String,
    Map[(String, @store.CellCoord), Bool],
  ]
  mut formula_cross_sheets : Map[CellKey, Array[String]]
  mut invalidated_chart_series : Map[(String, Int32), Bool]
  mut structural_dirty : Map[Int32, StructuralDirtyBounds]
  mut needs_external_recalc_set : Map[(String, @store.CellCoord), Bool]
  mut unresolved_formula_set : Map[(String, @store.CellCoord), Bool]
  mut cleared_spills : Map[Int32, Map[@store.CellCoord, Bool]]
  mut last_evaluated_coords : Array[(String, @store.CellCoord)]
  mut last_touched_formula_count : Int32
  mut last_structural_visited_formulas_val : Int32
  mut last_structural_metrics_val : StructuralTransformMetrics
  mut dynamic_array_budget_val : DynamicArrayBudget
  mut last_array_visited_coords_val : Int64
  mut last_array_error_val : @base.CoreError?
}

///|
fn empty_stats() -> CalcStats {
  CalcStats::{
    evaluated_cells: 0,
    early_cutoffs: 0,
    touched_subscriptions: 0,
    aggregate_allocations: 0,
    spill_updates: 0,
    dirty_charts: 0,
  }
}

///|
/// Create a new empty `CalcWorkbook` in `Automatic` mode with `Date1900`.
pub fn CalcWorkbook::new(
  max_accumulators~ : Int32 = 4096,
  dynamic_array_budget~ : DynamicArrayBudget = DynamicArrayBudget::default(),
) -> CalcWorkbook {
  let workbook_id_val = next_calc_workbook_id.val
  next_calc_workbook_id.val = workbook_id_val + 1UL
  CalcWorkbook::{
    workbook_id_val,
    next_sheet_id: 1,
    next_node_id: 1,
    next_group_id: 1,
    rev: 1UL,
    read_epoch_val: 1UL,
    env: CalcEnv::{
      mode: CalcMode::Automatic,
      date_system: DateSystem::Date1900,
      env_revision: 1UL,
    },
    sheets: [],
    formulas: Map([]),
    node_to_key: Map([]),
    shared_groups: Map([]),
    shared_group_at: Map([]),
    spill_regions: Map([]),
    spill_regions_by_sheet: Map([]),
    spill_row_buckets: Map([]),
    spill_tall_by_sheet: Map([]),
    total_spill_cells: 0L,
    spill_owner: Map([]),
    hidden_rows: Map([]),
    hidden_cols: Map([]),
    value_rev: Map([]),
    formula_source_rev: Map([]),
    spill_shape_rev: Map([]),
    spill_values_rev: Map([]),
    ref_identity_rev: Map([]),
    visibility_rev: Map([]),
    structure_rev: Map([]),
    aggregates_reg: TieredAggregateRegistry::new(max_accumulators~),
    dep_index: HybridDepIndex::new(),
    chart_bindings: [],
    dirty_chart_parts_set: Map([]),
    last_stats_val: empty_stats(),
    dirty_formula_queue: [],
    dirty_formula_set: Map([]),
    sheet_formula_map: Map([]),
    cross_sheet_dependents: Map([]),
    formula_cross_sheets: Map([]),
    invalidated_chart_series: Map([]),
    structural_dirty: Map([]),
    needs_external_recalc_set: Map([]),
    unresolved_formula_set: Map([]),
    cleared_spills: Map([]),
    last_evaluated_coords: [],
    last_touched_formula_count: 0,
    last_structural_visited_formulas_val: 0,
    last_structural_metrics_val: empty_structural_transform_metrics(),
    dynamic_array_budget_val: dynamic_array_budget,
    last_array_visited_coords_val: 0L,
    last_array_error_val: None,
  }
}

///|
/// Add a worksheet (or return the existing `sheet_id` if its name already exists).
pub fn CalcWorkbook::add_sheet(
  self : CalcWorkbook,
  name : String,
  grid~ : @store.SheetGrid = @store.SheetGrid::empty(),
) -> Int32 {
  for entry in self.sheets {
    if @store.eq_sheet_name(entry.name, name) {
      return entry.id
    }
  }
  let id = self.next_sheet_id
  self.next_sheet_id += 1
  self.sheets.push(SheetEntry::{ id, name, grid, })
  self.visibility_rev[id] = 1UL
  self.structure_rev[id] = 1UL
  self.bump_read_epoch()
  id
}

///|
fn CalcWorkbook::find_sheet_id(self : CalcWorkbook, name : String) -> Int32? {
  for entry in self.sheets {
    if @store.eq_sheet_name(entry.name, name) {
      return Some(entry.id)
    }
  }
  None
}

///|
fn CalcWorkbook::sheet_entry_by_id(
  self : CalcWorkbook,
  sheet_id : Int32,
) -> SheetEntry? {
  for entry in self.sheets {
    if entry.id == sheet_id {
      return Some(entry)
    }
  }
  None
}

///|
/// Return the current `@store.SheetGrid` snapshot for `sheet`.
pub fn CalcWorkbook::sheet_grid(
  self : CalcWorkbook,
  sheet : String,
) -> @store.SheetGrid? {
  match self.find_sheet_id(sheet) {
    Some(id) => self.sheet_entry_by_id(id).map(e => e.grid)
    None => None
  }
}

///|
/// Return the underlying `TieredAggregateRegistry` for inspection or eviction tests.
pub fn CalcWorkbook::aggregates(self : CalcWorkbook) -> TieredAggregateRegistry {
  self.aggregates_reg
}

///|
/// Return the unique monotonic identifier assigned to this `CalcWorkbook`.
pub fn CalcWorkbook::workbook_id(self : CalcWorkbook) -> UInt64 {
  self.workbook_id_val
}

///|
/// Return the active `CalcEnv`.
pub fn CalcWorkbook::calc_env(self : CalcWorkbook) -> CalcEnv {
  self.env
}

///|
/// Return telemetry from the most recent `recalculate()`.
pub fn CalcWorkbook::last_stats(self : CalcWorkbook) -> CalcStats {
  self.last_stats_val
}

///|
/// Return how many times `coord`'s formula AST has been evaluated.
pub fn CalcWorkbook::cell_evaluated_count(
  self : CalcWorkbook,
  sheet : String,
  coord : @store.CellCoord,
) -> Int32 {
  let sid = match self.find_sheet_id(sheet) {
    Some(id) => id
    None => return 0
  }
  match
    self.formulas.get(CellKey::{
      sheet_id: sid,
      row: coord.row,
      col: coord.col,
    }) {
    Some(entry) => entry.eval_count
    None => 0
  }
}

///|
/// Return the active `SpillRegion` anchored at `anchor`, if any.
pub fn CalcWorkbook::get_spill_region(
  self : CalcWorkbook,
  sheet : String,
  anchor : @store.CellCoord,
) -> SpillRegion? {
  let sid = match self.find_sheet_id(sheet) {
    Some(id) => id
    None => return None
  }
  self.spill_regions.get(CellKey::{
    sheet_id: sid,
    row: anchor.row,
    col: anchor.col,
  })
}

///|
/// Return the shared-formula group metadata owning `coord`, if any.
pub fn CalcWorkbook::shared_group_at(
  self : CalcWorkbook,
  sheet : String,
  coord : @store.CellCoord,
) -> SharedFormulaGroup? {
  let sid = match self.find_sheet_id(sheet) {
    Some(id) => id
    None => return None
  }
  match
    self.shared_group_at.get(CellKey::{
      sheet_id: sid,
      row: coord.row,
      col: coord.col,
    }) {
    Some(gid) => self.shared_groups.get(gid)
    None => None
  }
}

///|
fn CalcWorkbook::next_rev(self : CalcWorkbook) -> UInt64 {
  self.rev += 1UL
  self.bump_read_epoch()
  self.rev
}

///|
fn CalcWorkbook::get_facet_rev(
  self : CalcWorkbook,
  target : DepTarget,
  facet : DepFacet,
) -> UInt64 {
  match target {
    Cell(sheet_id~, row~, col~) => {
      let ck = CellKey::{ sheet_id, row, col, }
      let map = match facet {
        Value => self.value_rev
        FormulaSource => self.formula_source_rev
        SpillShape => self.spill_shape_rev
        SpillValues => self.spill_values_rev
        ReferenceIdentity => self.ref_identity_rev
        _ => return 0UL
      }
      match map.get(ck) {
        Some(r) => r
        None => 0UL
      }
    }
    Range(..) => 0UL
    SheetVisibility(sheet_id~) =>
      match self.visibility_rev.get(sheet_id) {
        Some(r) => r
        None => 0UL
      }
    SheetStructure(sheet_id~) =>
      match self.structure_rev.get(sheet_id) {
        Some(r) => r
        None => 0UL
      }
    Env => self.env.env_revision
  }
}

///|
fn CalcWorkbook::bump_cell_facet(
  self : CalcWorkbook,
  key : CellKey,
  facet : DepFacet,
  rev : UInt64,
) -> Unit {
  match facet {
    Value => self.value_rev[key] = rev
    FormulaSource => self.formula_source_rev[key] = rev
    SpillShape => self.spill_shape_rev[key] = rev
    SpillValues => self.spill_values_rev[key] = rev
    ReferenceIdentity => self.ref_identity_rev[key] = rev
    _ => ()
  }
}

///|
fn same_cell_value(a : @store.CellValue, b : @store.CellValue) -> Bool {
  match (a, b) {
    (Empty, Empty) => true
    (Number(x), Number(y)) =>
      if x.is_nan() && y.is_nan() {
        true
      } else {
        x.reinterpret_as_uint64() == y.reinterpret_as_uint64()
      }
    (Text(x), Text(y)) => x == y
    (Bool(x), Bool(y)) => x == y
    (Error(x), Error(y)) => x == y
    _ => false
  }
}

///|
fn CalcWorkbook::formula_text_of(
  self : CalcWorkbook,
  entry : FormulaEntry,
) -> String {
  match entry.kind {
    Direct(raw~, ..) => raw
    Shared(group_id~, dr~, dc~) =>
      match self.shared_groups.get(group_id) {
        Some(g) => g.template.ast.to_formula_string(dr~, dc~)
        None => "#REF!"
      }
  }
}

///|
fn CalcWorkbook::formula_ast_of(
  self : CalcWorkbook,
  entry : FormulaEntry,
) -> (Expr, Int32, Int32) {
  match entry.kind {
    Direct(ast~, ..) => (ast, 0, 0)
    Shared(group_id~, dr~, dc~) =>
      match self.shared_groups.get(group_id) {
        Some(g) => (g.template.ast, dr, dc)
        None => (Expr::Error("#REF!"), 0, 0)
      }
  }
}

///|
/// Return the formula text at `coord`, or `None` if `coord` is not a formula cell.
pub fn CalcWorkbook::get_formula_text(
  self : CalcWorkbook,
  sheet : String,
  coord : @store.CellCoord,
) -> String? {
  let sid = match self.find_sheet_id(sheet) {
    Some(id) => id
    None => return None
  }
  match
    self.formulas.get(CellKey::{
      sheet_id: sid,
      row: coord.row,
      col: coord.col,
    }) {
    Some(entry) => Some(self.formula_text_of(entry))
    None => None
  }
}

///|
fn CalcWorkbook::raw_grid_value(
  self : CalcWorkbook,
  sheet_id : Int32,
  row : Int32,
  col : Int32,
) -> @store.CellValue {
  match self.sheet_entry_by_id(sheet_id) {
    Some(entry) =>
      match entry.grid.get_cell(row, col) {
        Some(rec) => rec.value
        None => @store.CellValue::Empty
      }
    None => @store.CellValue::Empty
  }
}

///|
/// Read the current cached value at `(sheet, coord)`.
pub fn CalcWorkbook::get_value(
  self : CalcWorkbook,
  sheet : String,
  coord : @store.CellCoord,
) -> @store.CellValue {
  let sid = match self.find_sheet_id(sheet) {
    Some(id) => id
    None => return @store.CellValue::Empty
  }
  let key = CellKey::{ sheet_id: sid, row: coord.row, col: coord.col, }
  match self.formulas.get(key) {
    Some(entry) => entry.cached_value
    None => self.raw_grid_value(sid, coord.row, coord.col)
  }
}

///|
fn CalcWorkbook::write_grid_cell(
  self : CalcWorkbook,
  sheet_id : Int32,
  row : Int32,
  col : Int32,
  val : @store.CellValue,
  record_touched~ : Bool = true,
) -> Int32 {
  let entry = match self.sheet_entry_by_id(sheet_id) {
    Some(e) => e
    None => return -1
  }
  let old_rows = entry.grid.row_axis.len()
  let old_cols = entry.grid.col_axis.len()
  let old_row_gen = entry.grid.row_axis.generation()
  let old_col_gen = entry.grid.col_axis.generation()
  let old_srev = entry.grid.structural_revision
  let old_val = match entry.grid.get_cell(row, col) {
    Some(rec) => rec.value
    None => @store.CellValue::Empty
  }
  match val {
    Empty => entry.grid = entry.grid.clear_cell(row, col)
    _ => {
      let rec = @store.CellRecord::new(coord=make_coord(row, col), value=val)
      let (next_grid, _) = entry.grid.set_cell(row, col, rec)
      entry.grid = next_grid
    }
  }
  let new_row_gen = entry.grid.row_axis.generation()
  let new_col_gen = entry.grid.col_axis.generation()
  if old_row_gen != new_row_gen || old_col_gen != new_col_gen {
    self.aggregates_reg.advance_tail_append(
      sheet_id,
      old_rows,
      old_cols,
      new_row_gen,
      new_col_gen,
      entry.grid.structural_revision,
    )
    0
  } else if old_srev == entry.grid.structural_revision {
    match entry.grid.col_axis.id_at(col) {
      Some(col_id) =>
        self.aggregates_reg.on_cell_changed(
          sheet_id,
          col_id,
          row,
          col,
          old_val,
          val,
          record_touched~,
        )
      None => 0
    }
  } else {
    0
  }
}

///|
fn CalcWorkbook::mark_charts_dirty_for_cell(
  self : CalcWorkbook,
  sheet_id : Int32,
  row : Int32,
  col : Int32,
) -> Unit {
  for cb in self.chart_bindings {
    if cb.sheet_id == sheet_id &&
      row >= cb.binding.range_r1 &&
      row <= cb.binding.range_r2 &&
      col >= cb.binding.range_c1 &&
      col <= cb.binding.range_c2 {
      self.set_chart_binding_dirty(cb, true)
    }
  }
}

///|
/// Breadth-first propagation marking downstream formulas and chart bindings dirty.
/// Only traverses `Value` edges after the first hop so `FormulaSource` listeners
/// are not falsely invalidated when an upstream value changes.
fn CalcWorkbook::propagate_dirty_from(
  self : CalcWorkbook,
  seed_nodes : Array[Int32],
) -> Unit {
  let queue : Array[Int32] = []
  let seen : Map[Int32, Bool] = Map([])
  for nid in seed_nodes {
    if !seen.contains(nid) {
      seen[nid] = true
      queue.push(nid)
    }
  }
  let mut head = 0
  while head < queue.length() {
    let nid = queue[head]
    head += 1
    let key = match self.node_to_key.get(nid) {
      Some(k) => k
      None => continue
    }
    match self.formulas.get(key) {
      Some(entry) => {
        self.mark_formula_dirty(key, entry)
        self.mark_charts_dirty_for_cell(key.sheet_id, key.row, key.col)
      }
      None => continue
    }
    for
      dep_id in self.dep_index.query_cell(
        key.sheet_id,
        key.row,
        key.col,
        DepFacet::Value,
      ) {
      if !seen.contains(dep_id) {
        seen[dep_id] = true
        queue.push(dep_id)
      }
    }
  }
}

///|
fn CalcWorkbook::notify_cell_facet(
  self : CalcWorkbook,
  key : CellKey,
  facet : DepFacet,
  rev : UInt64,
  force_direct~ : Bool = true,
) -> Unit {
  self.bump_cell_facet(key, facet, rev)
  if facet == DepFacet::Value {
    self.mark_charts_dirty_for_cell(key.sheet_id, key.row, key.col)
  }
  let direct = self.dep_index.query_cell(key.sheet_id, key.row, key.col, facet)
  if force_direct {
    for nid in direct {
      match self.node_to_key.get(nid) {
        Some(dk) =>
          match self.formulas.get(dk) {
            Some(fe) => fe.force_eval = true
            None => ()
          }
        None => ()
      }
    }
  }
  self.propagate_dirty_from(direct)
}

///|
fn CalcWorkbook::mark_downstream_maybe_dirty(
  self : CalcWorkbook,
  key : CellKey,
) -> Unit {
  let seeds : Array[Int32] = []
  for facet in [DepFacet::Value, DepFacet::SpillShape, DepFacet::SpillValues] {
    for nid in self.dep_index.query_cell(key.sheet_id, key.row, key.col, facet) {
      push_unique_int(seeds, nid)
    }
  }
  self.propagate_dirty_from(seeds)
}

///|
/// Register a chart series binding so edits mark affected chart parts dirty.
pub fn CalcWorkbook::register_chart_series(
  self : CalcWorkbook,
  binding : ChartSeriesBinding,
) -> Unit {
  let sid = match self.find_sheet_id(binding.sheet_name) {
    Some(id) => id
    None => self.add_sheet(binding.sheet_name)
  }
  let norm = ChartSeriesBinding::{
    chart_part: binding.chart_part,
    series_index: binding.series_index,
    sheet_name: binding.sheet_name,
    range_r1: binding.range_r1.min(binding.range_r2),
    range_c1: binding.range_c1.min(binding.range_c2),
    range_r2: binding.range_r1.max(binding.range_r2),
    range_c2: binding.range_c1.max(binding.range_c2),
  }
  let vals = self.read_chart_values(sid, norm)
  for cb in self.chart_bindings {
    if cb.binding.chart_part == norm.chart_part &&
      cb.binding.series_index == norm.series_index {
      if cb.sheet_id == sid {
        cb.binding = norm
      }
      self.invalidated_chart_series.remove((norm.chart_part, norm.series_index))
      cb.cached_values = vals
      self.set_chart_binding_dirty(cb, false)
      self.bump_read_epoch()
      return
    }
  }
  self.chart_bindings.push(ChartBindingState::{
    binding: norm,
    sheet_id: sid,
    cached_values: vals,
    dirty: false,
  })
  self.bump_read_epoch()
}

///|
fn CalcWorkbook::read_chart_values(
  self : CalcWorkbook,
  sheet_id : Int32,
  b : ChartSeriesBinding,
) -> ReadOnlyArray[@store.CellValue] {
  let out : Array[@store.CellValue] = []
  for r in b.range_r1..<=b.range_r2 {
    for c in b.range_c1..<=b.range_c2 {
      let key = CellKey::{ sheet_id, row: r, col: c, }
      let v = match self.formulas.get(key) {
        Some(entry) => entry.cached_value
        None => self.raw_grid_value(sheet_id, r, c)
      }
      out.push(v)
    }
  }
  ReadOnlyArray::from_array(out)
}

///|
/// Return the cached series points for `(chart_part, series_index)`.
/// In `Manual` mode, returns the pre-edit cache until `recalculate()` runs.
pub fn CalcWorkbook::evaluate_chart_series(
  self : CalcWorkbook,
  chart_part : String,
  series_index : Int32,
) -> ReadOnlyArray[@store.CellValue] {
  for cb in self.chart_bindings {
    if cb.binding.chart_part == chart_part &&
      cb.binding.series_index == series_index {
      return cb.cached_values
    }
  }
  ReadOnlyArray::from_array([])
}

///|
/// Capture a deep snapshot of the entire workbook state for undo/redo.
pub fn CalcWorkbook::snapshot(self : CalcWorkbook) -> CalcWorkbookSnapshot {
  let sheets : Array[SheetEntry] = []
  for s in self.sheets {
    sheets.push(SheetEntry::{ id: s.id, name: s.name, grid: s.grid, })
  }
  let formulas : Map[CellKey, FormulaEntry] = Map([])
  self.formulas.each((k, v) => formulas[k] = v.clone())
  let node_to_key : Map[Int32, CellKey] = Map([])
  self.node_to_key.each((k, v) => node_to_key[k] = v)
  let shared_groups : Map[Int32, SharedFormulaGroup] = Map([])
  self.shared_groups.each((k, v) => shared_groups[k] = clone_shared_group(v))
  let shared_group_at : Map[CellKey, Int32] = Map([])
  self.shared_group_at.each((k, v) => shared_group_at[k] = v)
  let spill_regions : Map[CellKey, SpillRegion] = Map([])
  self.spill_regions.each((k, v) => spill_regions[k] = v)
  let spill_regions_by_sheet = clone_spill_regions_by_sheet(
    self.spill_regions_by_sheet,
  )
  let spill_row_buckets = clone_spill_row_buckets(self.spill_row_buckets)
  let spill_tall_by_sheet = clone_spill_regions_by_sheet(
    self.spill_tall_by_sheet,
  )
  let spill_owner : Map[CellKey, CellKey] = Map([])
  self.spill_owner.each((k, v) => spill_owner[k] = v)
  let chart_bindings : Array[ChartBindingState] = []
  for cb in self.chart_bindings {
    chart_bindings.push(cb.clone())
  }
  CalcWorkbookSnapshot::{
    next_sheet_id: self.next_sheet_id,
    next_node_id: self.next_node_id,
    next_group_id: self.next_group_id,
    rev: self.rev,
    env: self.env,
    sheets,
    formulas,
    node_to_key,
    shared_groups,
    shared_group_at,
    spill_regions,
    spill_regions_by_sheet,
    spill_row_buckets,
    spill_tall_by_sheet,
    total_spill_cells: self.total_spill_cells,
    spill_owner,
    hidden_rows: clone_hidden_map(self.hidden_rows),
    hidden_cols: clone_hidden_map(self.hidden_cols),
    value_rev: clone_rev_map(self.value_rev),
    formula_source_rev: clone_rev_map(self.formula_source_rev),
    spill_shape_rev: clone_rev_map(self.spill_shape_rev),
    spill_values_rev: clone_rev_map(self.spill_values_rev),
    ref_identity_rev: clone_rev_map(self.ref_identity_rev),
    visibility_rev: clone_sheet_rev_map(self.visibility_rev),
    structure_rev: clone_sheet_rev_map(self.structure_rev),
    aggregates: self.aggregates_reg.snapshot(),
    dep_index: self.dep_index.clone(),
    chart_bindings,
    dirty_chart_parts_set: clone_dirty_chart_parts_set(
      self.dirty_chart_parts_set,
    ),
    last_stats: self.last_stats_val,
    dirty_formula_queue: self.dirty_formula_queue.copy(),
    dirty_formula_set: clone_sheet_coord_set(self.dirty_formula_set),
    sheet_formula_map: clone_string_coord_map(self.sheet_formula_map),
    cross_sheet_dependents: clone_cross_sheet_dependents(
      self.cross_sheet_dependents,
    ),
    formula_cross_sheets: clone_formula_cross_sheets(self.formula_cross_sheets),
    invalidated_chart_series: clone_chart_invalidated_map(
      self.invalidated_chart_series,
    ),
    structural_dirty: clone_structural_dirty(self.structural_dirty),
    needs_external_recalc_set: clone_sheet_coord_set(
      self.needs_external_recalc_set,
    ),
    unresolved_formula_set: clone_sheet_coord_set(self.unresolved_formula_set),
    cleared_spills: clone_sheet_coord_map(self.cleared_spills),
    last_evaluated_coords: self.last_evaluated_coords.copy(),
    last_touched_formula_count: self.last_touched_formula_count,
    last_structural_visited_formulas: self.last_structural_visited_formulas_val,
    last_structural_metrics: self.last_structural_metrics_val,
    dynamic_array_budget: self.dynamic_array_budget_val,
    last_array_visited_coords: self.last_array_visited_coords_val,
    last_array_error: self.last_array_error_val,
  }
}

///|
/// Restore the workbook state and aggregate subscriptions from `snap`.
pub fn CalcWorkbook::restore(
  self : CalcWorkbook,
  snap : CalcWorkbookSnapshot,
) -> Unit {
  self.next_sheet_id = snap.next_sheet_id
  self.next_node_id = snap.next_node_id
  self.next_group_id = snap.next_group_id
  self.rev = snap.rev
  self.env = snap.env
  let sheets : Array[SheetEntry] = []
  for s in snap.sheets {
    sheets.push(SheetEntry::{ id: s.id, name: s.name, grid: s.grid, })
  }
  self.sheets = sheets
  let formulas : Map[CellKey, FormulaEntry] = Map([])
  snap.formulas.each((k, v) => formulas[k] = v.clone())
  self.formulas = formulas
  let node_to_key : Map[Int32, CellKey] = Map([])
  snap.node_to_key.each((k, v) => node_to_key[k] = v)
  self.node_to_key = node_to_key
  let shared_groups : Map[Int32, SharedFormulaGroup] = Map([])
  snap.shared_groups.each((k, v) => shared_groups[k] = clone_shared_group(v))
  self.shared_groups = shared_groups
  let shared_group_at : Map[CellKey, Int32] = Map([])
  snap.shared_group_at.each((k, v) => shared_group_at[k] = v)
  self.shared_group_at = shared_group_at
  let spill_regions : Map[CellKey, SpillRegion] = Map([])
  snap.spill_regions.each((k, v) => spill_regions[k] = v)
  self.spill_regions = spill_regions
  self.spill_regions_by_sheet = clone_spill_regions_by_sheet(
    snap.spill_regions_by_sheet,
  )
  self.spill_row_buckets = clone_spill_row_buckets(snap.spill_row_buckets)
  self.spill_tall_by_sheet = clone_spill_regions_by_sheet(
    snap.spill_tall_by_sheet,
  )
  self.total_spill_cells = snap.total_spill_cells
  let spill_owner : Map[CellKey, CellKey] = Map([])
  snap.spill_owner.each((k, v) => spill_owner[k] = v)
  self.spill_owner = spill_owner
  self.hidden_rows = clone_hidden_map(snap.hidden_rows)
  self.hidden_cols = clone_hidden_map(snap.hidden_cols)
  self.value_rev = clone_rev_map(snap.value_rev)
  self.formula_source_rev = clone_rev_map(snap.formula_source_rev)
  self.spill_shape_rev = clone_rev_map(snap.spill_shape_rev)
  self.spill_values_rev = clone_rev_map(snap.spill_values_rev)
  self.ref_identity_rev = clone_rev_map(snap.ref_identity_rev)
  self.visibility_rev = clone_sheet_rev_map(snap.visibility_rev)
  self.structure_rev = clone_sheet_rev_map(snap.structure_rev)
  self.aggregates_reg.restore(snap.aggregates)
  self.dep_index = snap.dep_index.clone()
  let chart_bindings : Array[ChartBindingState] = []
  for cb in snap.chart_bindings {
    chart_bindings.push(cb.clone())
  }
  self.chart_bindings = chart_bindings
  self.dirty_chart_parts_set = clone_dirty_chart_parts_set(
    snap.dirty_chart_parts_set,
  )
  self.last_stats_val = snap.last_stats
  self.dirty_formula_queue = snap.dirty_formula_queue.copy()
  self.dirty_formula_set = clone_sheet_coord_set(snap.dirty_formula_set)
  self.sheet_formula_map = clone_string_coord_map(snap.sheet_formula_map)
  self.cross_sheet_dependents = clone_cross_sheet_dependents(
    snap.cross_sheet_dependents,
  )
  self.formula_cross_sheets = clone_formula_cross_sheets(
    snap.formula_cross_sheets,
  )
  self.invalidated_chart_series = clone_chart_invalidated_map(
    snap.invalidated_chart_series,
  )
  self.structural_dirty = clone_structural_dirty(snap.structural_dirty)
  self.needs_external_recalc_set = clone_sheet_coord_set(
    snap.needs_external_recalc_set,
  )
  self.unresolved_formula_set = clone_sheet_coord_set(
    snap.unresolved_formula_set,
  )
  self.cleared_spills = clone_sheet_coord_map(snap.cleared_spills)
  self.last_evaluated_coords = snap.last_evaluated_coords.copy()
  self.last_touched_formula_count = snap.last_touched_formula_count
  self.last_structural_visited_formulas_val = snap.last_structural_visited_formulas
  self.last_structural_metrics_val = snap.last_structural_metrics
  self.dynamic_array_budget_val = snap.dynamic_array_budget
  self.last_array_visited_coords_val = snap.last_array_visited_coords
  self.last_array_error_val = snap.last_array_error
  self.bump_read_epoch()
}
