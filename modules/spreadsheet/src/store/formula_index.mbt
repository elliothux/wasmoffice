///|
/// Persistent, structurally-shared reverse dependency index for formula cells
/// and derived artifacts (unloaded formulas, charts, pivot caches).
/// Supports O(1) point-cell lookups, 2D tile / stripe range bucketing,
/// conservative volatile/unresolved tracking, and sheet-rename updates.

///|
const RANGE_ROW_STRIPE : Int32 = 64

///|
const RANGE_COL_STRIPE : Int32 = 16

///|
const MAX_BUCKETS_PER_RANGE : Int32 = 16

///|
const SELF_SHEET_KEY : String = ""

///|
/// Mutable counters populated by reverse-index guard queries.
pub struct GuardLookupMetrics {
  mut checked_formulas : Int32
  mut index_candidates : Int32
}

///|
/// Construct zero-initialized `GuardLookupMetrics`.
pub fn GuardLookupMetrics::new() -> GuardLookupMetrics {
  GuardLookupMetrics::{ checked_formulas: 0, index_candidates: 0, }
}

///|
/// Reset counters to zero before a new guard query.
pub fn GuardLookupMetrics::reset(self : GuardLookupMetrics) -> Unit {
  self.checked_formulas = 0
  self.index_candidates = 0
}

///|
/// Add candidate and formula-check counts recorded by a guard lookup.
pub fn GuardLookupMetrics::record_hit(
  self : GuardLookupMetrics,
  candidates : Int32,
  checked : Int32,
) -> Unit {
  self.index_candidates += candidates
  self.checked_formulas += checked
}

///|
fn norm_sheet_key(name : String) -> String {
  name.to_lower()
}

///|
fn formula_ref_sheet_key(r : FormulaRef, self_sheet_key : String?) -> String {
  let explicit = match r {
    Cell(sheet~, ..) => sheet
    Range(sheet~, ..) => sheet
    Cols(sheet~, ..) => sheet
    Rows(sheet~, ..) => sheet
  }
  match explicit {
    Some(s) => norm_sheet_key(s)
    None =>
      match self_sheet_key {
        Some(k) => k
        None => SELF_SHEET_KEY
      }
  }
}

///|
#derive(Eq, Hash)
priv struct RectKey {
  r1 : Int32
  c1 : Int32
  r2 : Int32
  c2 : Int32
}

///|
fn RectKey::contains(self : RectKey, coord : CellCoord) -> Bool {
  coord.row >= self.r1 &&
  coord.row <= self.r2 &&
  coord.col >= self.c1 &&
  coord.col <= self.c2
}

///|
fn[K : Eq + Hash] map_set_insert(
  m : @immut_hashmap.HashMap[K, Bool],
  k : K,
) -> @immut_hashmap.HashMap[K, Bool] {
  if m.contains(k) {
    m
  } else {
    m.insert(k, true)
  }
}

///|
fn[K : Eq + Hash] map_set_remove(
  m : @immut_hashmap.HashMap[K, Bool],
  k : K,
) -> @immut_hashmap.HashMap[K, Bool] {
  if m.contains(k) {
    m.remove(k)
  } else {
    m
  }
}

///|
fn[BK : Eq + Hash, VK : Eq + Hash] bucket_insert(
  table : @immut_hashmap.HashMap[BK, @immut_hashmap.HashMap[VK, Bool]],
  bucket_key : BK,
  item : VK,
) -> @immut_hashmap.HashMap[BK, @immut_hashmap.HashMap[VK, Bool]] {
  let next_set = match table.get(bucket_key) {
    Some(set) => map_set_insert(set, item)
    None => @immut_hashmap.HashMap::singleton(item, true)
  }
  table.insert(bucket_key, next_set)
}

///|
fn[BK : Eq + Hash, VK : Eq + Hash] bucket_remove(
  table : @immut_hashmap.HashMap[BK, @immut_hashmap.HashMap[VK, Bool]],
  bucket_key : BK,
  item : VK,
) -> @immut_hashmap.HashMap[BK, @immut_hashmap.HashMap[VK, Bool]] {
  match table.get(bucket_key) {
    None => table
    Some(set) => {
      let next_set = map_set_remove(set, item)
      if next_set.length() == 0 {
        table.remove(bucket_key)
      } else {
        table.insert(bucket_key, next_set)
      }
    }
  }
}

///|
fn[K] first_key_of(m : @immut_hashmap.HashMap[K, Bool]) -> K? {
  m.keys().next()
}

///|
fn[K : Eq + Hash] union_sets(
  a : @immut_hashmap.HashMap[K, Bool],
  b : @immut_hashmap.HashMap[K, Bool],
) -> @immut_hashmap.HashMap[K, Bool] {
  let mut out = a
  b.each((k, _) => out = map_set_insert(out, k))
  out
}

///|
priv struct ReverseDepIndex[K] {
  point_deps : @immut_hashmap.HashMap[
    (String, CellCoord),
    @immut_hashmap.HashMap[K, Bool],
  ]
  shared_ranges : @immut_hashmap.HashMap[
    (String, RectKey),
    @immut_hashmap.HashMap[K, Bool],
  ]
  tile_ranges : @immut_hashmap.HashMap[
    (String, Int32, Int32),
    @immut_hashmap.HashMap[RectKey, Bool],
  ]
  row_stripe_ranges : @immut_hashmap.HashMap[
    (String, Int32),
    @immut_hashmap.HashMap[RectKey, Bool],
  ]
  col_stripe_ranges : @immut_hashmap.HashMap[
    (String, Int32),
    @immut_hashmap.HashMap[RectKey, Bool],
  ]
  wide_ranges : @immut_hashmap.HashMap[
    String,
    @immut_hashmap.HashMap[RectKey, Bool],
  ]
  conservative : @immut_hashmap.HashMap[K, Bool]
  by_target_sheet : @immut_hashmap.HashMap[
    String,
    @immut_hashmap.HashMap[K, Bool],
  ]
}

///|
fn[K] ReverseDepIndex::empty() -> ReverseDepIndex[K] {
  ReverseDepIndex::{
    point_deps: @immut_hashmap.HashMap::empty(),
    shared_ranges: @immut_hashmap.HashMap::empty(),
    tile_ranges: @immut_hashmap.HashMap::empty(),
    row_stripe_ranges: @immut_hashmap.HashMap::empty(),
    col_stripe_ranges: @immut_hashmap.HashMap::empty(),
    wide_ranges: @immut_hashmap.HashMap::empty(),
    conservative: @immut_hashmap.HashMap::empty(),
    by_target_sheet: @immut_hashmap.HashMap::empty(),
  }
}

///|
fn range_bucket_kind(
  r1 : Int32,
  c1 : Int32,
  r2 : Int32,
  c2 : Int32,
) -> (Int32, Int32, Int32, Int32, Int32) {
  let rs1 = (r1 - 1).max(0) / RANGE_ROW_STRIPE
  let rs2 = (r2 - 1).max(0) / RANGE_ROW_STRIPE
  let cs1 = (c1 - 1).max(0) / RANGE_COL_STRIPE
  let cs2 = (c2 - 1).max(0) / RANGE_COL_STRIPE
  let row_span = rs2 - rs1 + 1
  let col_span = cs2 - cs1 + 1
  let kind = if row_span <= MAX_BUCKETS_PER_RANGE &&
    col_span <= MAX_BUCKETS_PER_RANGE &&
    row_span * col_span <= MAX_BUCKETS_PER_RANGE {
    0
  } else if col_span <= MAX_BUCKETS_PER_RANGE {
    1
  } else if row_span <= MAX_BUCKETS_PER_RANGE {
    2
  } else {
    3
  }
  (kind, rs1, rs2, cs1, cs2)
}

///|
fn normalize_ref_bounds(r : FormulaRef) -> (Int32, Int32, Int32, Int32)? {
  match r {
    Cell(..) => None
    Range(start~, end~, ..) =>
      Some(
        (
          start.row.min(end.row),
          start.col.min(end.col),
          start.row.max(end.row),
          start.col.max(end.col),
        ),
      )
    Cols(start_col~, end_col~, ..) =>
      Some((1, start_col.min(end_col), MAX_ROW, start_col.max(end_col)))
    Rows(start_row~, end_row~, ..) =>
      Some((start_row.min(end_row), 1, start_row.max(end_row), MAX_COL))
  }
}

///|
fn[K : Eq + Hash] ReverseDepIndex::add_owner_refs(
  self : ReverseDepIndex[K],
  owner : K,
  refs : ReadOnlyArray[FormulaRef],
  is_conservative : Bool,
  self_sheet_key : String?,
  extra_target_sheet : String?,
) -> ReverseDepIndex[K] {
  let mut point_deps = self.point_deps
  let mut shared_ranges = self.shared_ranges
  let mut tile_ranges = self.tile_ranges
  let mut row_stripe_ranges = self.row_stripe_ranges
  let mut col_stripe_ranges = self.col_stripe_ranges
  let mut wide_ranges = self.wide_ranges
  let conservative = if is_conservative {
    map_set_insert(self.conservative, owner)
  } else {
    self.conservative
  }
  let mut by_target_sheet = match extra_target_sheet {
    Some(s) if !s.is_empty() =>
      bucket_insert(self.by_target_sheet, norm_sheet_key(s), owner)
    _ => self.by_target_sheet
  }
  for r in refs {
    let sheet_key = formula_ref_sheet_key(r, self_sheet_key)
    by_target_sheet = bucket_insert(by_target_sheet, sheet_key, owner)
    match r {
      Cell(coord~, ..) =>
        point_deps = bucket_insert(point_deps, (sheet_key, coord), owner)
      _ =>
        if normalize_ref_bounds(r) is Some((r1, c1, r2, c2)) {
          let rect = RectKey::{ r1, c1, r2, c2, }
          let sr_key = (sheet_key, rect)
          let was_empty = match shared_ranges.get(sr_key) {
            Some(owners) => owners.length() == 0
            None => true
          }
          shared_ranges = bucket_insert(shared_ranges, sr_key, owner)
          if was_empty {
            let (kind, rs1, rs2, cs1, cs2) = range_bucket_kind(r1, c1, r2, c2)
            match kind {
              0 =>
                for rs in rs1..<=rs2 {
                  for cs in cs1..<=cs2 {
                    tile_ranges = bucket_insert(
                      tile_ranges,
                      (sheet_key, rs, cs),
                      rect,
                    )
                  }
                }
              1 =>
                for cs in cs1..<=cs2 {
                  col_stripe_ranges = bucket_insert(
                    col_stripe_ranges,
                    (sheet_key, cs),
                    rect,
                  )
                }
              2 =>
                for rs in rs1..<=rs2 {
                  row_stripe_ranges = bucket_insert(
                    row_stripe_ranges,
                    (sheet_key, rs),
                    rect,
                  )
                }
              _ => wide_ranges = bucket_insert(wide_ranges, sheet_key, rect)
            }
          }
        }
    }
  }
  ReverseDepIndex::{
    point_deps,
    shared_ranges,
    tile_ranges,
    row_stripe_ranges,
    col_stripe_ranges,
    wide_ranges,
    conservative,
    by_target_sheet,
  }
}

///|
fn[K : Eq + Hash] ReverseDepIndex::remove_owner_refs(
  self : ReverseDepIndex[K],
  owner : K,
  refs : ReadOnlyArray[FormulaRef],
  is_conservative : Bool,
  self_sheet_key : String?,
  extra_target_sheet : String?,
) -> ReverseDepIndex[K] {
  let mut point_deps = self.point_deps
  let mut shared_ranges = self.shared_ranges
  let mut tile_ranges = self.tile_ranges
  let mut row_stripe_ranges = self.row_stripe_ranges
  let mut col_stripe_ranges = self.col_stripe_ranges
  let mut wide_ranges = self.wide_ranges
  let conservative = if is_conservative {
    map_set_remove(self.conservative, owner)
  } else {
    self.conservative
  }
  let mut by_target_sheet = match extra_target_sheet {
    Some(s) if !s.is_empty() =>
      bucket_remove(self.by_target_sheet, norm_sheet_key(s), owner)
    _ => self.by_target_sheet
  }
  for r in refs {
    let sheet_key = formula_ref_sheet_key(r, self_sheet_key)
    by_target_sheet = bucket_remove(by_target_sheet, sheet_key, owner)
    match r {
      Cell(coord~, ..) =>
        point_deps = bucket_remove(point_deps, (sheet_key, coord), owner)
      _ =>
        if normalize_ref_bounds(r) is Some((r1, c1, r2, c2)) {
          let rect = RectKey::{ r1, c1, r2, c2, }
          let sr_key = (sheet_key, rect)
          shared_ranges = bucket_remove(shared_ranges, sr_key, owner)
          if !shared_ranges.contains(sr_key) {
            let (kind, rs1, rs2, cs1, cs2) = range_bucket_kind(r1, c1, r2, c2)
            match kind {
              0 =>
                for rs in rs1..<=rs2 {
                  for cs in cs1..<=cs2 {
                    tile_ranges = bucket_remove(
                      tile_ranges,
                      (sheet_key, rs, cs),
                      rect,
                    )
                  }
                }
              1 =>
                for cs in cs1..<=cs2 {
                  col_stripe_ranges = bucket_remove(
                    col_stripe_ranges,
                    (sheet_key, cs),
                    rect,
                  )
                }
              2 =>
                for rs in rs1..<=rs2 {
                  row_stripe_ranges = bucket_remove(
                    row_stripe_ranges,
                    (sheet_key, rs),
                    rect,
                  )
                }
              _ => wide_ranges = bucket_remove(wide_ranges, sheet_key, rect)
            }
          }
        }
    }
  }
  ReverseDepIndex::{
    point_deps,
    shared_ranges,
    tile_ranges,
    row_stripe_ranges,
    col_stripe_ranges,
    wide_ranges,
    conservative,
    by_target_sheet,
  }
}

///|
fn[K] find_range_hit(
  sheet_key : String,
  bucket : @immut_hashmap.HashMap[RectKey, Bool]?,
  shared_ranges : @immut_hashmap.HashMap[
    (String, RectKey),
    @immut_hashmap.HashMap[K, Bool],
  ],
  coord : CellCoord,
  metrics : GuardLookupMetrics,
) -> K? {
  match bucket {
    None => None
    Some(set) => {
      let it = set.keys()
      while it.next() is Some(rect) {
        if rect.contains(coord) {
          match shared_ranges.get((sheet_key, rect)) {
            Some(owners) if owners.length() > 0 => {
              metrics.index_candidates += owners.length()
              metrics.checked_formulas += 1
              return first_key_of(owners)
            }
            _ => ()
          }
        }
      }
      None
    }
  }
}

///|
fn[K] ReverseDepIndex::find_for_key(
  self : ReverseDepIndex[K],
  sheet_key : String,
  coord : CellCoord,
  metrics : GuardLookupMetrics,
) -> K? {
  match self.point_deps.get((sheet_key, coord)) {
    Some(set) if set.length() > 0 => {
      metrics.index_candidates += set.length()
      metrics.checked_formulas += 1
      return first_key_of(set)
    }
    _ => ()
  }
  let rs = (coord.row - 1).max(0) / RANGE_ROW_STRIPE
  let cs = (coord.col - 1).max(0) / RANGE_COL_STRIPE
  if find_range_hit(
      sheet_key,
      self.tile_ranges.get((sheet_key, rs, cs)),
      self.shared_ranges,
      coord,
      metrics,
    )
    is Some(hit) {
    return Some(hit)
  }
  if find_range_hit(
      sheet_key,
      self.col_stripe_ranges.get((sheet_key, cs)),
      self.shared_ranges,
      coord,
      metrics,
    )
    is Some(hit) {
    return Some(hit)
  }
  if find_range_hit(
      sheet_key,
      self.row_stripe_ranges.get((sheet_key, rs)),
      self.shared_ranges,
      coord,
      metrics,
    )
    is Some(hit) {
    return Some(hit)
  }
  find_range_hit(
    sheet_key,
    self.wide_ranges.get(sheet_key),
    self.shared_ranges,
    coord,
    metrics,
  )
}

///|
fn[K] ReverseDepIndex::find_conservative(
  self : ReverseDepIndex[K],
  metrics : GuardLookupMetrics,
) -> K? {
  if self.conservative.length() > 0 {
    metrics.index_candidates += self.conservative.length()
    metrics.checked_formulas += 1
    first_key_of(self.conservative)
  } else {
    None
  }
}

///|
fn[K] ReverseDepIndex::find_sheet_hit(
  self : ReverseDepIndex[K],
  sheet_key : String,
  metrics : GuardLookupMetrics,
) -> K? {
  match self.by_target_sheet.get(sheet_key) {
    Some(set) if set.length() > 0 => {
      metrics.index_candidates += set.length()
      metrics.checked_formulas += 1
      return first_key_of(set)
    }
    _ => ()
  }
  self.find_conservative(metrics)
}

///|
fn[K : Eq + Hash] rekey_sheet_table(
  table : @immut_hashmap.HashMap[String, @immut_hashmap.HashMap[K, Bool]],
  old_key : String,
  new_key : String,
) -> @immut_hashmap.HashMap[String, @immut_hashmap.HashMap[K, Bool]] {
  match table.get(old_key) {
    None => table
    Some(set) => {
      let removed = table.remove(old_key)
      let merged = match removed.get(new_key) {
        Some(existing) => union_sets(existing, set)
        None => set
      }
      removed.insert(new_key, merged)
    }
  }
}

///|
fn[K : Eq + Hash] ReverseDepIndex::with_sheet_renamed(
  self : ReverseDepIndex[K],
  old_name : String,
  new_name : String,
) -> ReverseDepIndex[K] {
  let old_key = norm_sheet_key(old_name)
  let new_key = norm_sheet_key(new_name)
  if old_key == new_key || !self.by_target_sheet.contains(old_key) {
    return self
  }
  let mut point_deps = self.point_deps
  let point_moves : Array[
    ((String, CellCoord), @immut_hashmap.HashMap[K, Bool]),
  ] = []
  self.point_deps.each((k, set) => {
    if k.0 == old_key {
      point_moves.push((k, set))
    }
  })
  for mv in point_moves {
    point_deps = point_deps.remove(mv.0)
    let dst = (new_key, mv.0.1)
    let merged = match point_deps.get(dst) {
      Some(existing) => union_sets(existing, mv.1)
      None => mv.1
    }
    point_deps = point_deps.insert(dst, merged)
  }
  let mut shared_ranges = self.shared_ranges
  let shared_moves : Array[((String, RectKey), @immut_hashmap.HashMap[K, Bool])] = []
  self.shared_ranges.each((k, set) => {
    if k.0 == old_key {
      shared_moves.push((k, set))
    }
  })
  for mv in shared_moves {
    shared_ranges = shared_ranges.remove(mv.0)
    let dst = (new_key, mv.0.1)
    let merged = match shared_ranges.get(dst) {
      Some(existing) => union_sets(existing, mv.1)
      None => mv.1
    }
    shared_ranges = shared_ranges.insert(dst, merged)
  }
  let mut tile_ranges = self.tile_ranges
  let tile_moves : Array[
    ((String, Int32, Int32), @immut_hashmap.HashMap[RectKey, Bool]),
  ] = []
  self.tile_ranges.each((k, set) => {
    if k.0 == old_key {
      tile_moves.push((k, set))
    }
  })
  for mv in tile_moves {
    tile_ranges = tile_ranges.remove(mv.0)
    let dst = (new_key, mv.0.1, mv.0.2)
    let merged = match tile_ranges.get(dst) {
      Some(existing) => union_sets(existing, mv.1)
      None => mv.1
    }
    tile_ranges = tile_ranges.insert(dst, merged)
  }
  let mut row_stripe_ranges = self.row_stripe_ranges
  let row_moves : Array[
    ((String, Int32), @immut_hashmap.HashMap[RectKey, Bool]),
  ] = []
  self.row_stripe_ranges.each((k, set) => {
    if k.0 == old_key {
      row_moves.push((k, set))
    }
  })
  for mv in row_moves {
    row_stripe_ranges = row_stripe_ranges.remove(mv.0)
    let dst = (new_key, mv.0.1)
    let merged = match row_stripe_ranges.get(dst) {
      Some(existing) => union_sets(existing, mv.1)
      None => mv.1
    }
    row_stripe_ranges = row_stripe_ranges.insert(dst, merged)
  }
  let mut col_stripe_ranges = self.col_stripe_ranges
  let col_moves : Array[
    ((String, Int32), @immut_hashmap.HashMap[RectKey, Bool]),
  ] = []
  self.col_stripe_ranges.each((k, set) => {
    if k.0 == old_key {
      col_moves.push((k, set))
    }
  })
  for mv in col_moves {
    col_stripe_ranges = col_stripe_ranges.remove(mv.0)
    let dst = (new_key, mv.0.1)
    let merged = match col_stripe_ranges.get(dst) {
      Some(existing) => union_sets(existing, mv.1)
      None => mv.1
    }
    col_stripe_ranges = col_stripe_ranges.insert(dst, merged)
  }
  let wide_ranges = rekey_sheet_table(self.wide_ranges, old_key, new_key)
  let by_target_sheet = rekey_sheet_table(
    self.by_target_sheet,
    old_key,
    new_key,
  )
  ReverseDepIndex::{
    point_deps,
    shared_ranges,
    tile_ranges,
    row_stripe_ranges,
    col_stripe_ranges,
    wide_ranges,
    conservative: self.conservative,
    by_target_sheet,
  }
}

///|
/// Immutable persistent reverse dependency index for formulas owned by one `SheetState`.
/// Unqualified self-sheet references are keyed under sentinel `""`, so renaming the
/// owning sheet never invalidates its unqualified entries.
struct SheetFormulaIndex {
  all_formulas : @immut_hashmap.HashMap[CellCoord, Bool]
  rev : ReverseDepIndex[CellCoord]
}

///|
/// Return an empty `SheetFormulaIndex`.
pub fn SheetFormulaIndex::empty() -> SheetFormulaIndex {
  SheetFormulaIndex::{
    all_formulas: @immut_hashmap.HashMap::empty(),
    rev: ReverseDepIndex::empty(),
  }
}

///|
/// Build a `SheetFormulaIndex` from an array of `(formula_coord, formula_cell)` pairs.
pub fn SheetFormulaIndex::from_formulas(
  formulas : ReadOnlyArray[(CellCoord, FormulaCell)],
) -> SheetFormulaIndex {
  if formulas.is_empty() {
    return SheetFormulaIndex::empty()
  }
  let mut idx = SheetFormulaIndex::empty()
  for pair in formulas {
    idx = idx.replace_formula(pair.0, None, Some(pair.1))
  }
  idx
}

///|
/// Return whether this worksheet owns zero formulas.
pub fn SheetFormulaIndex::is_empty(self : SheetFormulaIndex) -> Bool {
  self.all_formulas.length() == 0
}

///|
/// Return the number of formulas indexed on this worksheet in O(1).
pub fn SheetFormulaIndex::formula_count(self : SheetFormulaIndex) -> Int32 {
  self.all_formulas.length()
}

///|
/// Return one formula coordinate on this worksheet, if any, in O(1).
pub fn SheetFormulaIndex::first_formula(self : SheetFormulaIndex) -> CellCoord? {
  first_key_of(self.all_formulas)
}

///|
/// Return whether any formula on this worksheet explicitly references `sheet_name`.
pub fn SheetFormulaIndex::references_sheet(
  self : SheetFormulaIndex,
  sheet_name : String,
) -> Bool {
  self.rev.by_target_sheet.contains(norm_sheet_key(sheet_name))
}

///|
/// Return all formula coordinates on this worksheet that explicitly reference `sheet_name`.
pub fn SheetFormulaIndex::owners_for_sheet(
  self : SheetFormulaIndex,
  sheet_name : String,
) -> Array[CellCoord] {
  let out : Array[CellCoord] = []
  if self.rev.by_target_sheet.get(norm_sheet_key(sheet_name)) is Some(set) {
    set.each((coord, _) => out.push(coord))
  }
  out
}

///|
/// Transactionally update reverse-dependency entries when `coord`'s formula changes.
pub fn SheetFormulaIndex::replace_formula(
  self : SheetFormulaIndex,
  coord : CellCoord,
  prev : FormulaCell?,
  next : FormulaCell?,
) -> SheetFormulaIndex {
  if prev is None && next is None {
    return self
  }
  let mut all_formulas = self.all_formulas
  let mut rev = self.rev
  if prev is Some(old_fc) {
    all_formulas = map_set_remove(all_formulas, coord)
    rev = rev.remove_owner_refs(
      coord,
      old_fc.refs,
      old_fc.conservative_volatile_or_unresolved,
      None,
      None,
    )
  }
  if next is Some(new_fc) {
    all_formulas = map_set_insert(all_formulas, coord)
    rev = rev.add_owner_refs(
      coord,
      new_fc.refs,
      new_fc.conservative_volatile_or_unresolved,
      None,
      None,
    )
  }
  SheetFormulaIndex::{ all_formulas, rev, }
}

///|
/// Find the first formula coordinate on `owner_sheet_name` that blocks editing `(target_sheet, coord)`.
pub fn SheetFormulaIndex::find_blocker(
  self : SheetFormulaIndex,
  owner_sheet_name~ : String,
  target_sheet~ : String,
  target_coord~ : CellCoord,
  metrics? : GuardLookupMetrics,
) -> CellCoord? {
  if self.all_formulas.length() == 0 {
    return None
  }
  let m = match metrics {
    Some(existing) => existing
    None => GuardLookupMetrics::new()
  }
  if eq_sheet_name(owner_sheet_name, target_sheet) {
    if self.rev.find_for_key(SELF_SHEET_KEY, target_coord, m) is Some(hit) {
      return Some(hit)
    }
  }
  if self.rev.find_for_key(norm_sheet_key(target_sheet), target_coord, m)
    is Some(hit) {
    return Some(hit)
  }
  self.rev.find_conservative(m)
}

///|
/// Find the first formula coordinate on this sheet that references `target_sheet`
/// (or is conservative/volatile/unresolved).
pub fn SheetFormulaIndex::find_sheet_blocker(
  self : SheetFormulaIndex,
  target_sheet : String,
  metrics? : GuardLookupMetrics,
) -> CellCoord? {
  if self.all_formulas.length() == 0 {
    return None
  }
  let m = match metrics {
    Some(existing) => existing
    None => GuardLookupMetrics::new()
  }
  self.rev.find_sheet_hit(norm_sheet_key(target_sheet), m)
}

///|
/// Return a copy of this index with explicit references to `old_name` re-keyed to `new_name`.
pub fn SheetFormulaIndex::with_sheet_renamed(
  self : SheetFormulaIndex,
  old_name : String,
  new_name : String,
) -> SheetFormulaIndex {
  let next_rev = self.rev.with_sheet_renamed(old_name, new_name)
  if physical_equal(next_rev, self.rev) {
    self
  } else {
    SheetFormulaIndex::{ all_formulas: self.all_formulas, rev: next_rev, }
  }
}

///|
/// Return a copy of this worksheet with its sheet name changed to `name`.
/// Unqualified self-sheet references remain valid under the sentinel key `""`.
pub fn SheetState::with_name(self : SheetState, name : String) -> SheetState {
  SheetState::{ ..self, name, }
}

///|
/// Update explicit cross-sheet formula references on this worksheet from `old_name`
/// to `new_name`, keeping `formula_index` and formula metadata synchronized.
pub fn SheetState::with_target_sheet_renamed(
  self : SheetState,
  old_name : String,
  new_name : String,
) -> SheetState {
  let cur_index = self.formula_index()
  if !cur_index.references_sheet(old_name) {
    return self
  }
  let owners = cur_index.owners_for_sheet(old_name)
  let next_index = cur_index.with_sheet_renamed(old_name, new_name)
  if self.structural_grid is Some(g) {
    let mut next_g = g
    for coord in owners {
      if next_g.get_cell(coord.row, coord.col) is Some(rec) &&
        rec.formula is Some(fc) {
        let next_fc = fc.with_renamed_sheet(old_name, new_name)
        let next_rec = CellRecord::{ ..rec, formula: Some(next_fc), }
        let (g2, _) = next_g.set_cell(coord.row, coord.col, next_rec)
        next_g = g2
      }
    }
    return SheetState::{
      ..self,
      local_formula_index: Some(next_index),
      structural_grid: Some(next_g),
    }
  }
  let mut next_edited = self.edited_cells
  let mut next_overrides = self.formula_overrides
  for coord in owners {
    if self.cell(coord) is Some(rec) && rec.formula is Some(fc) {
      let next_fc = fc.with_renamed_sheet(old_name, new_name)
      next_edited = next_edited.insert(coord, CellRecord::{
        ..rec,
        formula: Some(next_fc),
      })
      next_overrides = next_overrides.insert(coord, Some(next_fc))
    }
  }
  SheetState::{
    ..self,
    edited_cells: next_edited,
    formula_overrides: next_overrides,
    local_formula_index: Some(next_index),
  }
}

///|
/// Purely return a copy of this workbook state with worksheet `index` renamed to `new_name`,
/// updating reverse formula dependency indexes and derived dependencies transactionally.
pub fn WorkbookState::with_sheet_renamed(
  self : WorkbookState,
  index : Int32,
  new_name : String,
) -> WorkbookState raise @base.CoreError {
  guard index >= 0 && index < self.sheet_count else {
    raise @base.OutOfBounds(index~, len=self.sheet_count)
  }
  guard !new_name.trim().is_empty() else {
    raise @base.InvalidTarget(reason="worksheet name must not be empty")
  }
  let target = self.sheet_at(index)
  let old_name = target.name
  if old_name == new_name {
    return self
  }
  if !eq_sheet_name(old_name, new_name) {
    for i in 0..<self.sheet_count {
      if i != index &&
        self.sheet_map.get(i) is Some(other) &&
        eq_sheet_name(other.name, new_name) {
        raise @base.InvalidTarget(
          reason="worksheet name already exists: \{new_name}",
        )
      }
    }
  }
  let next_cache = self.source_cache.fork()
  let next_derived = self.derived_deps().with_sheet_renamed(old_name, new_name)
  if !physical_equal(next_derived, self.derived_deps()) {
    next_cache.derived_deps = Some(next_derived)
  }
  let mut next_map = @immut_hashmap.HashMap::empty()
  for i in 0..<self.sheet_count {
    if self.sheet_map.get(i) is Some(sheet) {
      let renamed_self = if i == index {
        sheet.with_name(new_name)
      } else {
        sheet
      }
      let updated = if renamed_self.is_loaded() {
        renamed_self.with_target_sheet_renamed(old_name, new_name)
      } else {
        renamed_self
      }
      next_map = next_map.insert(i, bind_sheet_to_cache(updated, next_cache, i))
    }
  }
  WorkbookState::{
    source_cache: next_cache,
    sheet_count: self.sheet_count,
    sheet_map: next_map,
    has_shared_strings_part: self.has_shared_strings_part,
    workbook_protected: self.workbook_protected,
    signed: self.signed,
  }
}

///|
fn build_derived_rev_index(
  entries : ReadOnlyArray[DerivedDependency],
) -> ReverseDepIndex[Int32] {
  let mut rev = ReverseDepIndex::empty()
  for i in 0..<entries.length() {
    let entry = entries[i]
    let self_key = norm_sheet_key(entry.source_sheet)
    rev = rev.add_owner_refs(
      i,
      entry.refs,
      entry.conservative_unresolved,
      Some(self_key),
      Some(entry.source_sheet),
    )
  }
  rev
}
