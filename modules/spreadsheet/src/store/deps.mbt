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
#derive(Debug, Eq)
pub struct DerivedDependencyIndex {
  entries : ReadOnlyArray[DerivedDependency]
}

///|
/// Return an empty `DerivedDependencyIndex`.
pub fn DerivedDependencyIndex::empty() -> DerivedDependencyIndex {
  DerivedDependencyIndex::{ entries: ReadOnlyArray::from_array([]), }
}

///|
/// Construct a `DerivedDependencyIndex` from an array of entries.
pub fn DerivedDependencyIndex::from_array(
  entries : Array[DerivedDependency],
) -> DerivedDependencyIndex {
  DerivedDependencyIndex::{ entries: ReadOnlyArray::from_array(entries), }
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
  DerivedDependencyIndex::{ entries: ReadOnlyArray::from_array(out), }
}

///|
/// Return the first derived dependency blocking edits to `(target_sheet, target_coord)`, if any.
pub fn DerivedDependencyIndex::find_blocker(
  self : DerivedDependencyIndex,
  target_sheet~ : String,
  target_coord~ : CellCoord,
) -> DerivedDepKind? {
  for entry in self.entries {
    if entry.matches(target_sheet~, target_coord~) {
      return Some(entry.kind)
    }
  }
  None
}
