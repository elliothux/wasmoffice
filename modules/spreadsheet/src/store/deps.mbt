///|
/// Immutable merge ranges and derived dependency index for formulas, charts, and pivot caches.

///|
/// Normalized rectangular merge range (`start` top-left, `end` bottom-right).
#derive(Debug, Eq)
pub struct MergeRange {
  start : CellCoord
  end : CellCoord
}

///|
/// Construct a normalized `MergeRange` so `start` is top-left and `end` is bottom-right.
pub fn MergeRange::new(a : CellCoord, b : CellCoord) -> MergeRange {
  MergeRange::{
    start: CellCoord::{ row: a.row.min(b.row), col: a.col.min(b.col), },
    end: CellCoord::{ row: a.row.max(b.row), col: a.col.max(b.col), },
  }
}

///|
/// Return whether `coord` falls inside this merged range and is not its top-left master cell.
pub fn MergeRange::contains_non_master(
  self : MergeRange,
  coord : CellCoord,
) -> Bool {
  coord.row >= self.start.row &&
  coord.row <= self.end.row &&
  coord.col >= self.start.col &&
  coord.col <= self.end.col &&
  coord != self.start
}

///|
/// Format this merged range as canonical uppercase A1 notation (e.g. `A1:B2`).
pub fn MergeRange::to_ref(self : MergeRange) -> String {
  if self.start == self.end {
    self.start.to_a1()
  } else {
    "\{self.start.to_a1()}:\{self.end.to_a1()}"
  }
}

///|
/// Kind of derived artifact whose cached value or display depends on workbook cells.
#derive(Debug, Eq)
pub(all) enum DerivedDepKind {
  Formula(sheet~ : String, coord~ : CellCoord)
  Chart(part~ : String, formula~ : String)
  ExternalOrOpaqueDerived(part~ : String, detail~ : String)
}

///|
/// Immutable dependency entry for an unloaded-sheet formula, chart reference, or pivot cache.
#derive(Debug, Eq)
pub struct DerivedDependency {
  kind : DerivedDepKind
  source_sheet : String
  refs : ReadOnlyArray[FormulaRef]
  conservative_unresolved : Bool
}

///|
/// Construct an immutable `DerivedDependency`.
pub fn DerivedDependency::new(
  kind~ : DerivedDepKind,
  source_sheet~ : String,
  refs~ : ReadOnlyArray[FormulaRef],
  conservative_unresolved~ : Bool,
) -> DerivedDependency {
  DerivedDependency::{ kind, source_sheet, refs, conservative_unresolved, }
}

///|
/// Return whether editing `(target_sheet, target_coord)` may invalidate this derived dependency.
pub fn DerivedDependency::matches(
  self : DerivedDependency,
  target_sheet~ : String,
  target_coord~ : CellCoord,
) -> Bool {
  if self.conservative_unresolved {
    return true
  }
  for r in self.refs {
    if r.matches(
        formula_sheet=self.source_sheet,
        target_sheet~,
        target=target_coord,
      ) {
      return true
    }
  }
  false
}

///|
/// Immutable derived dependency index stored on `WorkbookState`.
pub struct DerivedDependencyIndex {
  entries : ReadOnlyArray[DerivedDependency]
  priv rev : ReverseDepIndex[Int32]
}

///|
/// Compare derived dependency indexes by their semantic entries.
pub impl Eq for DerivedDependencyIndex with fn equal(self, other) {
  self.entries == other.entries
}

///|
/// Implement `Debug` for `DerivedDependencyIndex` over its entries.
pub impl @debug.Debug for DerivedDependencyIndex with fn to_repr(self) {
  @debug.Repr::record(Map([("entries", Repr(self.entries))]))
}

///|
/// Return an empty `DerivedDependencyIndex`.
pub fn DerivedDependencyIndex::empty() -> DerivedDependencyIndex {
  DerivedDependencyIndex::{
    entries: ReadOnlyArray::from_array([]),
    rev: ReverseDepIndex::empty(),
  }
}

///|
/// Construct a `DerivedDependencyIndex` from an array of entries.
pub fn DerivedDependencyIndex::from_array(
  entries : Array[DerivedDependency],
) -> DerivedDependencyIndex {
  let ro = ReadOnlyArray::from_array(entries)
  DerivedDependencyIndex::{ entries: ro, rev: build_derived_rev_index(ro), }
}

///|
/// Return whether this index has no entries.
pub fn DerivedDependencyIndex::is_empty(self : DerivedDependencyIndex) -> Bool {
  self.entries.is_empty()
}

///|
/// Return the number of entries in this index.
pub fn DerivedDependencyIndex::length(self : DerivedDependencyIndex) -> Int32 {
  self.entries.length()
}

///|
/// Merge two immutable `DerivedDependencyIndex` values without mutating either.
pub fn DerivedDependencyIndex::merge(
  self : DerivedDependencyIndex,
  other : DerivedDependencyIndex,
) -> DerivedDependencyIndex {
  if self.entries.is_empty() {
    return other
  }
  if other.entries.is_empty() {
    return self
  }
  let out : Array[DerivedDependency] = Array(
    capacity=self.entries.length() + other.entries.length(),
  )
  for entry in self.entries {
    out.push(entry)
  }
  for entry in other.entries {
    out.push(entry)
  }
  let ro = ReadOnlyArray::from_array(out)
  DerivedDependencyIndex::{ entries: ro, rev: build_derived_rev_index(ro), }
}

///|
/// Return a copy of this derived dependency index with references to `old_name`
/// updated to `new_name`.
pub fn DerivedDependencyIndex::with_sheet_renamed(
  self : DerivedDependencyIndex,
  old_name : String,
  new_name : String,
) -> DerivedDependencyIndex {
  if self.entries.is_empty() {
    return self
  }
  let old_key = norm_sheet_key(old_name)
  let new_key = norm_sheet_key(new_name)
  if old_key == new_key || !self.rev.by_target_sheet.contains(old_key) {
    return self
  }
  let out : Array[DerivedDependency] = Array(capacity=self.entries.length())
  for entry in self.entries {
    let next_source = if eq_sheet_name(entry.source_sheet, old_name) {
      new_name
    } else {
      entry.source_sheet
    }
    let next_kind = match entry.kind {
      Formula(sheet~, coord~) if eq_sheet_name(sheet, old_name) =>
        Formula(sheet=new_name, coord~)
      other => other
    }
    let next_refs : Array[FormulaRef] = Array(capacity=entry.refs.length())
    for r in entry.refs {
      next_refs.push(r.with_renamed_sheet(old_name, new_name))
    }
    out.push(DerivedDependency::{
      kind: next_kind,
      source_sheet: next_source,
      refs: ReadOnlyArray::from_array(next_refs),
      conservative_unresolved: entry.conservative_unresolved,
    })
  }
  let ro = ReadOnlyArray::from_array(out)
  DerivedDependencyIndex::{ entries: ro, rev: build_derived_rev_index(ro), }
}

///|
/// Return the first derived dependency blocking edits to `(target_sheet, target_coord)`, if any.
pub fn DerivedDependencyIndex::find_blocker(
  self : DerivedDependencyIndex,
  target_sheet~ : String,
  target_coord~ : CellCoord,
  metrics? : GuardLookupMetrics,
) -> DerivedDepKind? {
  if self.entries.is_empty() {
    return None
  }
  let m = match metrics {
    Some(existing) => existing
    None => GuardLookupMetrics::new()
  }
  let key = norm_sheet_key(target_sheet)
  if self.rev.find_for_key(key, target_coord, m) is Some(idx) {
    return Some(self.entries[idx].kind)
  }
  match self.rev.find_conservative(m) {
    Some(idx) => Some(self.entries[idx].kind)
    None => None
  }
}

///|
/// Return the first derived dependency affected by structural edits on `target_sheet`.
pub fn DerivedDependencyIndex::find_sheet_blocker(
  self : DerivedDependencyIndex,
  target_sheet : String,
  metrics? : GuardLookupMetrics,
) -> DerivedDepKind? {
  if self.entries.is_empty() {
    return None
  }
  let m = match metrics {
    Some(existing) => existing
    None => GuardLookupMetrics::new()
  }
  match self.rev.find_sheet_hit(norm_sheet_key(target_sheet), m) {
    Some(idx) => Some(self.entries[idx].kind)
    None => None
  }
}
