///|
/// Immutable persistent workbook, worksheet, cell, and shared-string store types.

///|
/// Typed logical value of a worksheet cell.
#derive(Debug, Eq)
pub(all) enum CellValue {
  Empty
  Number(Double)
  Text(String)
  Bool(Bool)
  Error(String)
}

///|
/// Immutable cell record stored inside a persistent worksheet HAMT.
#derive(Debug, Eq)
pub struct CellRecord {
  coord : CellCoord
  value : CellValue
  raw_number_text : String?
  formula : FormulaCell?
  style_index : Int32?
  shared_string_index : Int32?
  locked : Bool
  dirty : Bool
}

///|
/// Construct an immutable `CellRecord`.
pub fn CellRecord::new(
  coord~ : CellCoord,
  value~ : CellValue,
  raw_number_text~ : String? = None,
  formula~ : FormulaCell? = None,
  style_index~ : Int32? = None,
  shared_string_index~ : Int32? = None,
  locked~ : Bool = true,
  dirty~ : Bool = false,
) -> CellRecord {
  CellRecord::{
    coord,
    value,
    raw_number_text,
    formula,
    style_index,
    shared_string_index,
    locked,
    dirty,
  }
}

///|
/// Immutable shared-string entry preserving original `<si>...</si>` XML when loaded from disk.
#derive(Debug, Eq)
pub struct SharedStringEntry {
  text : String
  raw_si_xml : String?
}

///|
/// Construct a newly appended shared-string entry (with no original raw XML slice).
pub fn SharedStringEntry::fresh(text : String) -> SharedStringEntry {
  SharedStringEntry::{ text, raw_si_xml: None, }
}

///|
/// Construct a shared-string entry loaded from `xl/sharedStrings.xml`.
pub fn SharedStringEntry::from_xml(
  text~ : String,
  raw_si_xml~ : String,
) -> SharedStringEntry {
  SharedStringEntry::{ text, raw_si_xml: Some(raw_si_xml), }
}

///|
/// Immutable baseline snapshot of one lazily loaded worksheet.
/// Stored once in `WorkbookSourceCache` and never overwritten by user edits.
pub struct LoadedSheetBaseline {
  is_protected : Bool
  cells : @immut_hashmap.HashMap[CellCoord, CellRecord]
  formulas : ReadOnlyArray[(CellCoord, FormulaCell)]
  merge_ranges : ReadOnlyArray[MergeRange]
  priv formula_index : SheetFormulaIndex
  priv cell_count : Int32
  priv mut range_index : SparseBaselineIndex?
}

///|
/// Compare loaded sheet baselines by semantic fields only.
pub impl Eq for LoadedSheetBaseline with fn equal(self, other) {
  self.is_protected == other.is_protected &&
  self.cells == other.cells &&
  self.formulas == other.formulas &&
  self.merge_ranges == other.merge_ranges
}

///|
/// Construct a `LoadedSheetBaseline` from parsed cells, protection flag, formula index, and merge ranges.
pub fn LoadedSheetBaseline::new(
  cells : @immut_hashmap.HashMap[CellCoord, CellRecord],
  is_protected~ : Bool,
  formulas? : ReadOnlyArray[(CellCoord, FormulaCell)],
  merge_ranges~ : ReadOnlyArray[MergeRange] = ReadOnlyArray::from_array([]),
) -> LoadedSheetBaseline {
  let resolved_formulas = match formulas {
    Some(f) => f
    None => {
      let arr : Array[(CellCoord, FormulaCell)] = []
      cells.each((coord, rec) => {
        if rec.formula is Some(fc) {
          arr.push((coord, fc))
        }
      })
      ReadOnlyArray::from_array(arr)
    }
  }
  LoadedSheetBaseline::{
    is_protected,
    cells,
    formulas: resolved_formulas,
    merge_ranges,
    formula_index: SheetFormulaIndex::from_formulas(resolved_formulas),
    cell_count: cells.length(),
    range_index: None,
  }
}

///|
/// Monotonic lazy-loaded workbook cache shared by reference across snapshots
/// belonging to one session so hydration runs in O(1) without rewriting history.
priv struct WorkbookSourceCache {
  loaded_sheets : Map[Int32, LoadedSheetBaseline]
  mut base_shared_strings : ReadOnlyArray[SharedStringEntry]?
  mut derived_deps : DerivedDependencyIndex?
}

///|
fn WorkbookSourceCache::empty() -> WorkbookSourceCache {
  WorkbookSourceCache::{
    loaded_sheets: Map([]),
    base_shared_strings: None,
    derived_deps: None,
  }
}

///|
fn WorkbookSourceCache::fork(self : WorkbookSourceCache) -> WorkbookSourceCache {
  let copied_sheets : Map[Int32, LoadedSheetBaseline] = Map([])
  for k, v in self.loaded_sheets {
    copied_sheets[k] = v
  }
  WorkbookSourceCache::{
    loaded_sheets: copied_sheets,
    base_shared_strings: self.base_shared_strings,
    derived_deps: self.derived_deps,
  }
}

///|
fn WorkbookSourceCache::set_loaded_sheet_if_absent(
  self : WorkbookSourceCache,
  index : Int32,
  baseline : LoadedSheetBaseline,
) -> Unit {
  if !self.loaded_sheets.contains(index) {
    self.loaded_sheets[index] = baseline
  }
}

///|
fn WorkbookSourceCache::set_base_shared_strings_if_absent(
  self : WorkbookSourceCache,
  entries : ReadOnlyArray[SharedStringEntry],
) -> Unit {
  if self.base_shared_strings is None {
    self.base_shared_strings = Some(entries)
  }
}

///|
fn WorkbookSourceCache::set_derived_deps_if_absent(
  self : WorkbookSourceCache,
  deps : DerivedDependencyIndex,
) -> Unit {
  if self.derived_deps is None {
    self.derived_deps = Some(deps)
  }
}

///|
/// Pure coordinate record of one structural row/column edit on a worksheet.
#derive(Debug, Eq)
pub(all) enum SheetAxisOp {
  InsertRows(at~ : Int32, count~ : Int32)
  DeleteRows(at~ : Int32, count~ : Int32)
  MoveRows(from~ : Int32, count~ : Int32, to~ : Int32)
  InsertCols(at~ : Int32, count~ : Int32)
  DeleteCols(at~ : Int32, count~ : Int32)
  MoveCols(from~ : Int32, count~ : Int32, to~ : Int32)
}

///|
/// Reference-boxed `SheetGrid` permitting semantically invariant physical compaction.
priv struct GridBox {
  mut grid : SheetGrid
}

///|
/// Immutable worksheet snapshot overlaying persistent HAMT edit deltas on top of
/// an immutable `LoadedSheetBaseline` (standalone or shared via `WorkbookSourceCache`).
pub struct SheetState {
  id : @base.NodeId
  sheet_id : Int32
  name : String
  part_path : String
  priv local_baseline : LoadedSheetBaseline?
  priv source_cache : WorkbookSourceCache?
  priv cache_index : Int32
  priv locally_loaded : Bool
  edited_cells : @immut_hashmap.HashMap[CellCoord, CellRecord]
  priv edited_cell_count : Int32
  priv formula_overrides : @immut_hashmap.HashMap[CellCoord, FormulaCell?]
  dirty_coords : @immut_hashmap.HashMap[CellCoord, Bool]
  dirty : Bool
  priv local_formula_index : SheetFormulaIndex?
  priv structural_grid : GridBox?
  priv min_struct_row : Int32?
  priv min_struct_col : Int32?
  priv axis_op_log : SheetAxisOpLog
}

///|
fn bind_sheet_to_cache(
  sheet : SheetState,
  cache : WorkbookSourceCache,
  index : Int32,
) -> SheetState {
  SheetState::{
    id: sheet.id,
    sheet_id: sheet.sheet_id,
    name: sheet.name,
    part_path: sheet.part_path,
    local_baseline: sheet.local_baseline,
    source_cache: Some(cache),
    cache_index: index,
    locally_loaded: sheet.locally_loaded,
    edited_cells: sheet.edited_cells,
    edited_cell_count: sheet.edited_cell_count,
    formula_overrides: sheet.formula_overrides,
    dirty_coords: sheet.dirty_coords,
    dirty: sheet.dirty,
    local_formula_index: sheet.local_formula_index,
    structural_grid: sheet.structural_grid,
    min_struct_row: sheet.min_struct_row,
    min_struct_col: sheet.min_struct_col,
    axis_op_log: sheet.axis_op_log,
  }
}

///|
/// Construct an unloaded worksheet header entry.
pub fn SheetState::unloaded(
  id~ : @base.NodeId,
  sheet_id~ : Int32,
  name~ : String,
  part_path~ : String,
) -> SheetState {
  SheetState::{
    id,
    sheet_id,
    name,
    part_path,
    local_baseline: None,
    source_cache: None,
    cache_index: -1,
    locally_loaded: false,
    edited_cells: @immut_hashmap.HashMap::empty(),
    edited_cell_count: 0,
    formula_overrides: @immut_hashmap.HashMap::empty(),
    dirty_coords: @immut_hashmap.HashMap::empty(),
    dirty: false,
    local_formula_index: None,
    structural_grid: None,
    min_struct_row: None,
    min_struct_col: None,
    axis_op_log: SheetAxisOpLog::empty(),
  }
}

///|
/// Return the persistent reverse formula dependency index for this worksheet.
pub fn SheetState::formula_index(self : SheetState) -> SheetFormulaIndex {
  match self.local_formula_index {
    Some(idx) => idx
    None =>
      match self.baseline() {
        Some(b) => b.formula_index
        None => SheetFormulaIndex::empty()
      }
  }
}

///|
/// Return the immutable baseline backing this worksheet, if loaded.
pub fn SheetState::baseline(self : SheetState) -> LoadedSheetBaseline? {
  match self.local_baseline {
    Some(b) => Some(b)
    None =>
      match self.source_cache {
        Some(cache) => cache.loaded_sheets.get(self.cache_index)
        None => None
      }
  }
}

///|
/// Return whether this worksheet has been loaded (either standalone or via shared cache).
pub fn SheetState::is_loaded(self : SheetState) -> Bool {
  self.locally_loaded || self.baseline() is Some(_)
}

///|
/// Return whether this worksheet carries `<sheetProtection sheet="1"/>`.
pub fn SheetState::is_protected(self : SheetState) -> Bool {
  match self.baseline() {
    Some(b) => b.is_protected
    None => false
  }
}

///|
/// Return normalized merged cell ranges on this worksheet.
pub fn SheetState::merge_ranges(self : SheetState) -> ReadOnlyArray[MergeRange] {
  match self.structural_grid {
    Some(g) => g.grid.merge_ranges
    None =>
      match self.baseline() {
        Some(b) => b.merge_ranges
        None => ReadOnlyArray::from_array([])
      }
  }
}

///|
/// Return all formulas on this worksheet, combining baseline formulas with edit overrides.
pub fn SheetState::formulas(
  self : SheetState,
) -> ReadOnlyArray[(CellCoord, FormulaCell)] {
  if self.structural_grid is Some(g) {
    let arr : Array[(CellCoord, FormulaCell)] = []
    LiveSpanCursor::for_each_range(g.grid, 1, 1, MAX_ROW, MAX_COL, cell => {
      if cell.record.formula is Some(fc) {
        arr.push((cell.record.coord, fc))
      }
    })
    return ReadOnlyArray::from_array(arr)
  }
  let base_formulas = match self.baseline() {
    Some(b) => b.formulas
    None => ReadOnlyArray::from_array([])
  }
  if self.formula_overrides.is_empty() {
    return base_formulas
  }
  let arr : Array[(CellCoord, FormulaCell)] = []
  for pair in base_formulas {
    if !self.formula_overrides.contains(pair.0) {
      arr.push(pair)
    }
  }
  self.formula_overrides.each((coord, opt_fc) => {
    if opt_fc is Some(fc) {
      arr.push((coord, fc))
    }
  })
  ReadOnlyArray::from_array(arr)
}

///|
/// Return the cell record at `coord`, checking persistent edit overlays before the shared baseline.
pub fn SheetState::cell(self : SheetState, coord : CellCoord) -> CellRecord? {
  if self.structural_grid is Some(g) {
    return g.grid.get_cell(coord.row, coord.col)
  }
  match self.edited_cells.get(coord) {
    Some(rec) => Some(rec)
    None =>
      match self.baseline() {
        Some(b) => b.cells.get(coord)
        None => None
      }
  }
}

///|
/// Iterate every effective cell on this worksheet (edit overlays supersede baseline records).
pub fn SheetState::each_cell(
  self : SheetState,
  f : (CellCoord, CellRecord) -> Unit,
) -> Unit {
  if self.structural_grid is Some(g) {
    LiveSpanCursor::for_each_range(g.grid, 1, 1, MAX_ROW, MAX_COL, cell => {
      f(cell.record.coord, cell.record)
    })
    return
  }
  match self.baseline() {
    None => self.edited_cells.each(f)
    Some(b) => {
      b.cells.each((coord, rec) => {
        if !self.edited_cells.contains(coord) {
          f(coord, rec)
        }
      })
      self.edited_cells.each(f)
    }
  }
}

///|
/// Materialize the merged immutable map of baseline cells overlaid by edits.
pub fn SheetState::effective_cells(
  self : SheetState,
) -> @immut_hashmap.HashMap[CellCoord, CellRecord] {
  if self.structural_grid is Some(g) {
    let mut out = @immut_hashmap.HashMap::empty()
    LiveSpanCursor::for_each_range(g.grid, 1, 1, MAX_ROW, MAX_COL, cell => {
      out = out.insert(cell.record.coord, cell.record)
    })
    return out
  }
  match self.baseline() {
    None => self.edited_cells
    Some(b) =>
      if self.edited_cells.is_empty() {
        b.cells
      } else {
        let mut out = b.cells
        self.edited_cells.each((coord, rec) => out = out.insert(coord, rec))
        out
      }
  }
}

///|
/// Return the logical value at `coord`, defaulting to `Empty`.
pub fn SheetState::cell_value(
  self : SheetState,
  coord : CellCoord,
) -> CellValue {
  match self.cell(coord) {
    Some(rec) => rec.value
    None => CellValue::Empty
  }
}

///|
/// Return the first merged range containing `coord` as a non-master cell, if any.
pub fn SheetState::find_non_master_merge(
  self : SheetState,
  coord : CellCoord,
) -> MergeRange? {
  for mr in self.merge_ranges() {
    if mr.contains_non_master(coord) {
      return Some(mr)
    }
  }
  None
}

///|
/// Extract an immutable `LoadedSheetBaseline` from this worksheet snapshot, if loaded.
pub fn SheetState::to_baseline(self : SheetState) -> LoadedSheetBaseline? {
  match self.baseline() {
    Some(b) =>
      if self.edited_cells.is_empty() {
        Some(b)
      } else {
        Some(
          LoadedSheetBaseline::new(
            self.effective_cells(),
            is_protected=b.is_protected,
            formulas=self.formulas(),
            merge_ranges=b.merge_ranges,
          ),
        )
      }
    None =>
      if self.locally_loaded {
        Some(
          LoadedSheetBaseline::new(
            self.edited_cells,
            is_protected=false,
            formulas=self.formulas(),
            merge_ranges=ReadOnlyArray::from_array([]),
          ),
        )
      } else {
        None
      }
  }
}

///|
/// Return a new `SheetState` with `record` inserted or replaced in the persistent edit overlay.
pub fn SheetState::with_cell(
  self : SheetState,
  record : CellRecord,
  dirty~ : Bool,
) -> SheetState {
  let prev_formula = match self.cell(record.coord) {
    Some(r) => r.formula
    None => None
  }
  let formula_changed = prev_formula is Some(_) || record.formula is Some(_)
  let next_formula_index = if !formula_changed {
    self.local_formula_index
  } else {
    Some(
      self
      .formula_index()
      .replace_formula(record.coord, prev_formula, record.formula),
    )
  }
  if self.structural_grid is Some(g) {
    let (next_g, _) = g.grid.set_cell(
      record.coord.row,
      record.coord.col,
      record,
    )
    let next_dirty_coords = if record.dirty {
      self.dirty_coords.insert(record.coord, true)
    } else if self.dirty_coords.contains(record.coord) {
      self.dirty_coords.remove(record.coord)
    } else {
      self.dirty_coords
    }
    return SheetState::{
      id: self.id,
      sheet_id: self.sheet_id,
      name: self.name,
      part_path: self.part_path,
      local_baseline: self.local_baseline,
      source_cache: self.source_cache,
      cache_index: self.cache_index,
      locally_loaded: true,
      edited_cells: self.edited_cells,
      edited_cell_count: self.edited_cell_count,
      formula_overrides: self.formula_overrides,
      dirty_coords: next_dirty_coords,
      dirty,
      local_formula_index: next_formula_index,
      structural_grid: Some(GridBox::{ grid: next_g, }),
      min_struct_row: self.min_struct_row,
      min_struct_col: self.min_struct_col,
      axis_op_log: self.axis_op_log,
    }
  }
  let next_formula_overrides = if !formula_changed {
    self.formula_overrides
  } else {
    self.formula_overrides.insert(record.coord, record.formula)
  }
  let next_dirty_coords = if record.dirty {
    self.dirty_coords.insert(record.coord, true)
  } else if self.dirty_coords.contains(record.coord) {
    self.dirty_coords.remove(record.coord)
  } else {
    self.dirty_coords
  }
  let next_edited_count = if self.edited_cells.contains(record.coord) {
    self.edited_cell_count
  } else {
    self.edited_cell_count + 1
  }
  SheetState::{
    id: self.id,
    sheet_id: self.sheet_id,
    name: self.name,
    part_path: self.part_path,
    local_baseline: self.local_baseline,
    source_cache: self.source_cache,
    cache_index: self.cache_index,
    locally_loaded: true,
    edited_cells: self.edited_cells.insert(record.coord, record),
    edited_cell_count: next_edited_count,
    formula_overrides: next_formula_overrides,
    dirty_coords: next_dirty_coords,
    dirty,
    local_formula_index: next_formula_index,
    structural_grid: None,
    min_struct_row: None,
    min_struct_col: None,
    axis_op_log: SheetAxisOpLog::empty(),
  }
}

///|
/// Return a loaded standalone copy of this sheet carrying an immutable `LoadedSheetBaseline`.
pub fn SheetState::with_loaded(
  self : SheetState,
  cells : @immut_hashmap.HashMap[CellCoord, CellRecord],
  is_protected~ : Bool,
  formulas? : ReadOnlyArray[(CellCoord, FormulaCell)],
  merge_ranges~ : ReadOnlyArray[MergeRange] = ReadOnlyArray::from_array([]),
) -> SheetState {
  let baseline = LoadedSheetBaseline::new(
    cells,
    is_protected~,
    formulas?,
    merge_ranges~,
  )
  SheetState::{
    id: self.id,
    sheet_id: self.sheet_id,
    name: self.name,
    part_path: self.part_path,
    local_baseline: Some(baseline),
    source_cache: None,
    cache_index: -1,
    locally_loaded: true,
    edited_cells: @immut_hashmap.HashMap::empty(),
    edited_cell_count: 0,
    formula_overrides: @immut_hashmap.HashMap::empty(),
    dirty_coords: @immut_hashmap.HashMap::empty(),
    dirty: false,
    local_formula_index: None,
    structural_grid: None,
    min_struct_row: None,
    min_struct_col: None,
    axis_op_log: SheetAxisOpLog::empty(),
  }
}

///|
/// Compare worksheet semantic state without relying on cache pointer identity.
pub impl Eq for SheetState with fn equal(self, other) {
  let base_eq = self.id == other.id &&
    self.sheet_id == other.sheet_id &&
    self.name == other.name &&
    self.part_path == other.part_path &&
    self.is_loaded() == other.is_loaded() &&
    self.is_protected() == other.is_protected() &&
    self.dirty_coords == other.dirty_coords &&
    self.dirty == other.dirty &&
    self.min_struct_row == other.min_struct_row &&
    self.min_struct_col == other.min_struct_col &&
    self.axis_op_log == other.axis_op_log
  if !base_eq {
    return false
  }
  match (self.structural_grid, other.structural_grid) {
    (None, None) =>
      self.baseline() == other.baseline() &&
      self.edited_cells == other.edited_cells &&
      self.formula_overrides == other.formula_overrides
    (Some(g1), Some(g2)) =>
      g1.grid.row_axis.len() == g2.grid.row_axis.len() &&
      g1.grid.col_axis.len() == g2.grid.col_axis.len() &&
      g1.grid.merge_ranges == g2.grid.merge_ranges &&
      g1.grid.export_rows() == g2.grid.export_rows()
    _ => false
  }
}

///|
/// Immutable workbook snapshot sharing an internal monotonic `WorkbookSourceCache`
/// across undo/redo history entries while isolating per-snapshot sheet overlays.
pub struct WorkbookState {
  priv source_cache : WorkbookSourceCache
  sheet_count : Int32
  sheet_map : @immut_hashmap.HashMap[Int32, SheetState]
  has_shared_strings_part : Bool
  workbook_protected : Bool
  signed : Bool
  priv sheet_ref_log : ReadOnlyArray[SheetRefEvent]
}

///|
fn bind_sheet_map_to_cache(
  sheet_count : Int32,
  sheet_map : @immut_hashmap.HashMap[Int32, SheetState],
  cache : WorkbookSourceCache,
) -> @immut_hashmap.HashMap[Int32, SheetState] {
  let mut out = @immut_hashmap.HashMap::empty()
  for i in 0..<sheet_count {
    if sheet_map.get(i) is Some(sheet) {
      out = out.insert(i, bind_sheet_to_cache(sheet, cache, i))
    }
  }
  out
}

///|
/// Construct a `WorkbookState` storing worksheets in a persistent HAMT keyed by index.
pub fn WorkbookState::new(
  sheets~ : ReadOnlyArray[SheetState],
  shared_strings~ : ReadOnlyArray[SharedStringEntry] = ReadOnlyArray::from_array([],
  ),
  has_shared_strings_part~ : Bool = false,
  workbook_protected~ : Bool = false,
  signed~ : Bool = false,
  derived_deps~ : DerivedDependencyIndex = DerivedDependencyIndex::empty(),
) -> WorkbookState {
  let cache = WorkbookSourceCache::empty()
  if !shared_strings.is_empty() {
    cache.base_shared_strings = Some(shared_strings)
  }
  if !derived_deps.is_empty() {
    cache.derived_deps = Some(derived_deps)
  }
  let mut sheet_map = @immut_hashmap.HashMap::empty()
  for i in 0..<sheets.length() {
    sheet_map = sheet_map.insert(i, bind_sheet_to_cache(sheets[i], cache, i))
  }
  WorkbookState::{
    source_cache: cache,
    sheet_count: sheets.length(),
    sheet_map,
    has_shared_strings_part,
    workbook_protected,
    signed,
    sheet_ref_log: ReadOnlyArray::from_array([]),
  }
}

///|
/// Return a copy of this workbook state backed by an independent forked `WorkbookSourceCache`.
/// Used once when starting a `WorkbookSession` so separate sessions never share lazy hydration state.
pub fn WorkbookState::fork_source_cache(self : WorkbookState) -> WorkbookState {
  let next_cache = self.source_cache.fork()
  WorkbookState::{
    source_cache: next_cache,
    sheet_count: self.sheet_count,
    sheet_map: bind_sheet_map_to_cache(
      self.sheet_count,
      self.sheet_map,
      next_cache,
    ),
    has_shared_strings_part: self.has_shared_strings_part,
    workbook_protected: self.workbook_protected,
    signed: self.signed,
    sheet_ref_log: self.sheet_ref_log,
  }
}

///|
/// Compare workbook semantic state without relying on cache pointer identity.
pub impl Eq for WorkbookState with fn equal(self, other) {
  self.sheet_count == other.sheet_count &&
  self.sheet_map == other.sheet_map &&
  self.source_cache.base_shared_strings ==
  other.source_cache.base_shared_strings &&
  self.has_shared_strings_part == other.has_shared_strings_part &&
  self.workbook_protected == other.workbook_protected &&
  self.signed == other.signed &&
  self.derived_deps() == other.derived_deps()
}

///|
/// Return the number of loaded base shared-string entries in the shared cache.
pub fn WorkbookState::base_shared_string_count(self : WorkbookState) -> Int32 {
  match self.source_cache.base_shared_strings {
    Some(entries) => entries.length()
    None => 0
  }
}

///|
/// Return the total number of loaded base shared-string entries visible on this snapshot.
pub fn WorkbookState::shared_string_count(self : WorkbookState) -> Int32 {
  self.base_shared_string_count()
}

///|
/// Resolve a base shared-string entry by index.
pub fn WorkbookState::shared_string_at(
  self : WorkbookState,
  index : Int32,
) -> SharedStringEntry? {
  if index < 0 {
    return None
  }
  match self.source_cache.base_shared_strings {
    Some(entries) =>
      if index < entries.length() {
        Some(entries[index])
      } else {
        None
      }
    None => None
  }
}

///|
/// Return the hydrated `DerivedDependencyIndex`, or empty if not yet hydrated.
pub fn WorkbookState::derived_deps(
  self : WorkbookState,
) -> DerivedDependencyIndex {
  match self.source_cache.derived_deps {
    Some(deps) => deps
    None => DerivedDependencyIndex::empty()
  }
}

///|
/// Return the number of worksheets in workbook order.
pub fn WorkbookState::sheet_count(self : WorkbookState) -> Int32 {
  self.sheet_count
}

///|
/// Return the worksheet snapshot at `index`.
pub fn WorkbookState::sheet_at(
  self : WorkbookState,
  index : Int32,
) -> SheetState raise @base.CoreError {
  guard index >= 0 && index < self.sheet_count else {
    raise @base.OutOfBounds(index~, len=self.sheet_count)
  }
  match self.sheet_map.get(index) {
    Some(sheet) => sheet
    None => raise @base.OutOfBounds(index~, len=self.sheet_count)
  }
}

///|
/// Iterate worksheets in workbook order.
pub fn WorkbookState::each_sheet(
  self : WorkbookState,
  f : (Int32, SheetState) -> Unit,
) -> Unit {
  for i in 0..<self.sheet_count {
    if self.sheet_map.get(i) is Some(sheet) {
      f(i, sheet)
    }
  }
}

///|
/// Materialize worksheets in workbook order.
pub fn WorkbookState::sheets_array(
  self : WorkbookState,
) -> ReadOnlyArray[SheetState] {
  let out : Array[SheetState] = Array(capacity=self.sheet_count)
  self.each_sheet((_, sheet) => out.push(sheet))
  ReadOnlyArray::from_array(out)
}

///|
/// Return worksheet names in workbook order.
pub fn WorkbookState::sheet_names(self : WorkbookState) -> Array[String] {
  let names : Array[String] = Array(capacity=self.sheet_count)
  self.each_sheet((_, sheet) => names.push(sheet.name))
  names
}

///|
/// Find a worksheet index and snapshot by case-insensitive sheet name.
pub fn WorkbookState::find_sheet(
  self : WorkbookState,
  name : String,
) -> (Int32, SheetState)? {
  for i in 0..<self.sheet_count {
    if self.sheet_map.get(i) is Some(sheet) && eq_sheet_name(sheet.name, name) {
      return Some((i, sheet))
    }
  }
  None
}

///|
/// Return whether any worksheet has dirty edits.
pub fn WorkbookState::has_dirty_sheets(self : WorkbookState) -> Bool {
  for i in 0..<self.sheet_count {
    if self.sheet_map.get(i) is Some(sheet) && sheet.dirty {
      return true
    }
  }
  false
}

///|
/// Return a new `WorkbookState` replacing the worksheet at `index` in O(log S), reusing the shared cache.
pub fn WorkbookState::with_sheet_at(
  self : WorkbookState,
  index : Int32,
  sheet : SheetState,
) -> WorkbookState raise @base.CoreError {
  guard index >= 0 && index < self.sheet_count else {
    raise @base.OutOfBounds(index~, len=self.sheet_count)
  }
  WorkbookState::{
    source_cache: self.source_cache,
    sheet_count: self.sheet_count,
    sheet_map: self.sheet_map.insert(
      index,
      bind_sheet_to_cache(sheet, self.source_cache, index),
    ),
    has_shared_strings_part: self.has_shared_strings_part,
    workbook_protected: self.workbook_protected,
    signed: self.signed,
    sheet_ref_log: self.sheet_ref_log,
  }
}

///|
/// Purely return a copy of this workbook state with loaded base shared strings in a forked cache.
pub fn WorkbookState::with_loaded_shared_strings(
  self : WorkbookState,
  entries : ReadOnlyArray[SharedStringEntry],
) -> WorkbookState {
  let next_cache = self.source_cache.fork()
  next_cache.base_shared_strings = Some(entries)
  WorkbookState::{
    source_cache: next_cache,
    sheet_count: self.sheet_count,
    sheet_map: bind_sheet_map_to_cache(
      self.sheet_count,
      self.sheet_map,
      next_cache,
    ),
    has_shared_strings_part: true,
    workbook_protected: self.workbook_protected,
    signed: self.signed,
    sheet_ref_log: self.sheet_ref_log,
  }
}

///|
/// Purely return a copy of this workbook state carrying `derived_deps` in a forked cache.
pub fn WorkbookState::with_derived_deps(
  self : WorkbookState,
  derived_deps : DerivedDependencyIndex,
) -> WorkbookState {
  let next_cache = self.source_cache.fork()
  next_cache.derived_deps = Some(derived_deps)
  WorkbookState::{
    source_cache: next_cache,
    sheet_count: self.sheet_count,
    sheet_map: bind_sheet_map_to_cache(
      self.sheet_count,
      self.sheet_map,
      next_cache,
    ),
    has_shared_strings_part: self.has_shared_strings_part,
    workbook_protected: self.workbook_protected,
    signed: self.signed,
    sheet_ref_log: self.sheet_ref_log,
  }
}

///|
/// Lazily populate an unloaded worksheet's immutable baseline in the shared monotonic cache in O(1).
pub fn WorkbookState::hydrate_sheet_baseline(
  self : WorkbookState,
  sheet_index : Int32,
  baseline : LoadedSheetBaseline,
) -> Unit raise @base.CoreError {
  guard sheet_index >= 0 && sheet_index < self.sheet_count else {
    raise @base.OutOfBounds(index=sheet_index, len=self.sheet_count)
  }
  self.source_cache.set_loaded_sheet_if_absent(sheet_index, baseline)
}

///|
/// Lazily populate base shared strings in the shared monotonic cache in O(1).
pub fn WorkbookState::hydrate_base_shared_strings(
  self : WorkbookState,
  entries : ReadOnlyArray[SharedStringEntry],
) -> Unit {
  self.source_cache.set_base_shared_strings_if_absent(entries)
}

///|
/// Lazily populate derived dependencies in the shared monotonic cache in O(1).
pub fn WorkbookState::hydrate_derived_deps(
  self : WorkbookState,
  deps : DerivedDependencyIndex,
) -> Unit {
  self.source_cache.set_derived_deps_if_absent(deps)
}
