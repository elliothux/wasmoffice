///|
/// 8-Facet Salsa hybrid dependency graph, `HybridDepIndex`, chart series bindings,
/// and multi-sheet `CalcWorkbook` state management.

///|
/// Eight independent dependency facets tracked per cell, range, sheet, or workbook.
#derive(Debug, Eq, Compare, Hash)
pub(all) enum DepFacet {
  Value
  FormulaSource
  SpillShape
  SpillValues
  ReferenceIdentity
  Visibility
  Structure
  CalcEnv
}

///|
/// Workbook calculation scheduling mode.
#derive(Debug, Eq)
pub(all) enum CalcMode {
  Automatic
  Manual
}

///|
/// Excel serial date epoch system.
#derive(Debug, Eq)
pub(all) enum DateSystem {
  Date1900
  Date1904
}

///|
/// Calculation environment settings participating in the `CalcEnv` facet.
#derive(Debug, Eq)
pub struct CalcEnv {
  mode : CalcMode
  date_system : DateSystem
  env_revision : UInt64
}

///|
/// Binding connecting a chart series part to a worksheet range.
#derive(Debug, Eq)
pub(all) struct ChartSeriesBinding {
  chart_part : String
  series_index : Int32
  sheet_name : String
  range_r1 : Int32
  range_c1 : Int32
  range_r2 : Int32
  range_c2 : Int32
}

///|
/// Published dynamic-array spill region anchored at `anchor`.
#derive(Debug, Eq)
pub struct SpillRegion {
  anchor : @store.CellCoord
  rows : Int32
  cols : Int32
  values : ReadOnlyArray[@store.CellValue]
}

///|
/// Telemetry counters returned by `CalcWorkbook::recalculate`.
#derive(Debug, Eq)
pub struct CalcStats {
  evaluated_cells : Int32
  early_cutoffs : Int32
  touched_subscriptions : Int32
  aggregate_allocations : Int32
  spill_updates : Int32
  dirty_charts : Int32
}

///|
/// Internal normalized key for a cell on a numeric `sheet_id`.
#derive(Debug, Eq, Compare, Hash)
pub struct CellKey {
  sheet_id : Int32
  row : Int32
  col : Int32
}

///|
/// Dependency target addressed by a recorded `FacetDep`.
#derive(Debug, Eq, Compare, Hash)
pub(all) enum DepTarget {
  Cell(sheet_id~ : Int32, row~ : Int32, col~ : Int32)
  Range(sheet_id~ : Int32, r1~ : Int32, c1~ : Int32, r2~ : Int32, c2~ : Int32)
  SheetVisibility(sheet_id~ : Int32)
  SheetStructure(sheet_id~ : Int32)
  Env
}

///|
/// Recorded facet observation captured when evaluating a formula node.
#derive(Debug, Eq, Compare, Hash)
pub struct FacetDep {
  target : DepTarget
  facet : DepFacet
  rev : UInt64
}

///|
priv struct IntervalEntry {
  r1 : Int32
  r2 : Int32
  node_id : Int32
}

///|
priv struct IntervalColumn {
  entries : Array[IntervalEntry]
  prefix_max_end : Array[Int32]
  mut sorted : Bool
}

///|
fn IntervalColumn::new() -> IntervalColumn {
  IntervalColumn::{ entries: [], prefix_max_end: [], sorted: true, }
}

///|
fn IntervalColumn::clone(self : IntervalColumn) -> IntervalColumn {
  IntervalColumn::{
    entries: self.entries.copy(),
    prefix_max_end: self.prefix_max_end.copy(),
    sorted: self.sorted,
  }
}

///|
fn IntervalColumn::ensure_sorted(self : IntervalColumn) -> Unit {
  if self.sorted {
    return
  }
  self.entries.sort_by((a, b) => {
    let c = a.r1.compare(b.r1)
    if c != 0 {
      c
    } else {
      a.r2.compare(b.r2)
    }
  })
  self.prefix_max_end.clear()
  let mut max_end = 0
  for i in 0..<self.entries.length() {
    let e = self.entries[i]
    if i == 0 || e.r2 > max_end {
      max_end = e.r2
    }
    self.prefix_max_end.push(max_end)
  }
  self.sorted = true
}

///|
/// Sorted 1D interval index per `(sheet_id, col)` with prefix-max early exit.
priv struct AxisIntervalIndex {
  cols : Map[(Int32, Int32), IntervalColumn]
  node_cols : Map[Int32, Array[(Int32, Int32)]]
}

///|
fn AxisIntervalIndex::new() -> AxisIntervalIndex {
  AxisIntervalIndex::{ cols: Map([]), node_cols: Map([]), }
}

///|
fn AxisIntervalIndex::clone(self : AxisIntervalIndex) -> AxisIntervalIndex {
  let cols : Map[(Int32, Int32), IntervalColumn] = Map([])
  self.cols.each((k, v) => cols[k] = v.clone())
  let node_cols : Map[Int32, Array[(Int32, Int32)]] = Map([])
  self.node_cols.each((k, v) => node_cols[k] = v.copy())
  AxisIntervalIndex::{ cols, node_cols, }
}

///|
fn AxisIntervalIndex::insert(
  self : AxisIntervalIndex,
  key : AggregateRangeKey,
  node_id : Int32,
) -> Unit {
  let owned = match self.node_cols.get(node_id) {
    Some(list) => list
    None => {
      let created : Array[(Int32, Int32)] = []
      self.node_cols[node_id] = created
      created
    }
  }
  for c in key.c1..<=key.c2 {
    let ck = (key.sheet_id, c)
    let col = match self.cols.get(ck) {
      Some(existing) => existing
      None => {
        let created = IntervalColumn::new()
        self.cols[ck] = created
        created
      }
    }
    col.entries.push(IntervalEntry::{ r1: key.r1, r2: key.r2, node_id, })
    col.sorted = false
    owned.push(ck)
  }
}

///|
fn AxisIntervalIndex::remove_node(
  self : AxisIntervalIndex,
  node_id : Int32,
) -> Unit {
  let owned = match self.node_cols.get(node_id) {
    Some(list) => list
    None => return
  }
  for ck in owned {
    match self.cols.get(ck) {
      None => ()
      Some(col) => {
        let mut i = 0
        while i < col.entries.length() {
          if col.entries[i].node_id == node_id {
            ignore(col.entries.remove(i))
            col.sorted = false
          } else {
            i += 1
          }
        }
        if col.entries.is_empty() {
          self.cols.remove(ck)
        }
      }
    }
  }
  self.node_cols.remove(node_id)
}

///|
fn AxisIntervalIndex::query(
  self : AxisIntervalIndex,
  sheet_id : Int32,
  col : Int32,
  row : Int32,
  out : Array[Int32],
) -> Unit {
  let ic = match self.cols.get((sheet_id, col)) {
    Some(c) => c
    None => return
  }
  if ic.entries.is_empty() {
    return
  }
  ic.ensure_sorted()
  let mut lo = 0
  let mut hi = ic.entries.length()
  while lo < hi {
    let mid = lo + (hi - lo) / 2
    if ic.entries[mid].r1 <= row {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  let mut i = lo - 1
  while i >= 0 {
    if ic.prefix_max_end[i] < row {
      break
    }
    let e = ic.entries[i]
    if e.r2 >= row {
      push_unique_int(out, e.node_id)
    }
    i -= 1
  }
}

///|
const WIDE_RANGE_THRESHOLD : Int32 = 16

///|
const WIDE_COL_SPAN_THRESHOLD : Int32 = 64

///|
/// Hybrid reverse dependency index combining `SharedRangeBucketIndex` for wide or
/// shared range references with sorted `AxisIntervalIndex` for narrow windows.
struct HybridDepIndex {
  shared_buckets : SharedRangeBucketIndex
  col_shared_ranges : Map[(Int32, Int32), Array[AggregateRangeKey]]
  wide_col_ranges : Map[Int32, Array[AggregateRangeKey]]
  wide_col_members : Map[AggregateRangeKey, Array[Int32]]
  range_ref_counts : Map[AggregateRangeKey, Int32]
  interval_index : AxisIntervalIndex
  point_deps : Map[(CellKey, DepFacet), Array[Int32]]
  sheet_vis_deps : Map[Int32, Array[Int32]]
  sheet_struct_deps : Map[Int32, Array[Int32]]
  env_deps : Array[Int32]
  node_points : Map[Int32, Array[(CellKey, DepFacet)]]
  node_shared_keys : Map[Int32, Array[AggregateRangeKey]]
  node_vis_sheets : Map[Int32, Array[Int32]]
  node_struct_sheets : Map[Int32, Array[Int32]]
  node_has_env : Map[Int32, Bool]
}

///|
/// Construct an empty `HybridDepIndex`.
pub fn HybridDepIndex::new() -> HybridDepIndex {
  HybridDepIndex::{
    shared_buckets: SharedRangeBucketIndex::new(),
    col_shared_ranges: Map([]),
    wide_col_ranges: Map([]),
    wide_col_members: Map([]),
    range_ref_counts: Map([]),
    interval_index: AxisIntervalIndex::new(),
    point_deps: Map([]),
    sheet_vis_deps: Map([]),
    sheet_struct_deps: Map([]),
    env_deps: [],
    node_points: Map([]),
    node_shared_keys: Map([]),
    node_vis_sheets: Map([]),
    node_struct_sheets: Map([]),
    node_has_env: Map([]),
  }
}

///|
fn HybridDepIndex::clone(self : HybridDepIndex) -> HybridDepIndex {
  let col_shared_ranges : Map[(Int32, Int32), Array[AggregateRangeKey]] = Map([])
  self.col_shared_ranges.each((k, v) => col_shared_ranges[k] = v.copy())
  let wide_col_ranges : Map[Int32, Array[AggregateRangeKey]] = Map([])
  self.wide_col_ranges.each((k, v) => wide_col_ranges[k] = v.copy())
  let wide_col_members : Map[AggregateRangeKey, Array[Int32]] = Map([])
  self.wide_col_members.each((k, v) => wide_col_members[k] = v.copy())
  let range_ref_counts : Map[AggregateRangeKey, Int32] = Map([])
  self.range_ref_counts.each((k, v) => range_ref_counts[k] = v)
  let point_deps : Map[(CellKey, DepFacet), Array[Int32]] = Map([])
  self.point_deps.each((k, v) => point_deps[k] = v.copy())
  let sheet_vis_deps : Map[Int32, Array[Int32]] = Map([])
  self.sheet_vis_deps.each((k, v) => sheet_vis_deps[k] = v.copy())
  let sheet_struct_deps : Map[Int32, Array[Int32]] = Map([])
  self.sheet_struct_deps.each((k, v) => sheet_struct_deps[k] = v.copy())
  let node_points : Map[Int32, Array[(CellKey, DepFacet)]] = Map([])
  self.node_points.each((k, v) => node_points[k] = v.copy())
  let node_shared_keys : Map[Int32, Array[AggregateRangeKey]] = Map([])
  self.node_shared_keys.each((k, v) => node_shared_keys[k] = v.copy())
  let node_vis_sheets : Map[Int32, Array[Int32]] = Map([])
  self.node_vis_sheets.each((k, v) => node_vis_sheets[k] = v.copy())
  let node_struct_sheets : Map[Int32, Array[Int32]] = Map([])
  self.node_struct_sheets.each((k, v) => node_struct_sheets[k] = v.copy())
  let node_has_env : Map[Int32, Bool] = Map([])
  self.node_has_env.each((k, v) => node_has_env[k] = v)
  HybridDepIndex::{
    shared_buckets: self.shared_buckets.clone(),
    col_shared_ranges,
    wide_col_ranges,
    wide_col_members,
    range_ref_counts,
    interval_index: self.interval_index.clone(),
    point_deps,
    sheet_vis_deps,
    sheet_struct_deps,
    env_deps: self.env_deps.copy(),
    node_points,
    node_shared_keys,
    node_vis_sheets,
    node_struct_sheets,
    node_has_env,
  }
}

///|
fn remove_range_key(
  arr : Array[AggregateRangeKey],
  target : AggregateRangeKey,
) -> Unit {
  let mut i = 0
  while i < arr.length() {
    if arr[i] == target {
      ignore(arr.remove(i))
      return
    }
    i += 1
  }
}

///|
fn HybridDepIndex::clear_node(self : HybridDepIndex, node_id : Int32) -> Unit {
  match self.node_points.get(node_id) {
    None => ()
    Some(pts) => {
      for pk in pts {
        match self.point_deps.get(pk) {
          Some(list) => {
            remove_int_value(list, node_id)
            if list.is_empty() {
              self.point_deps.remove(pk)
            }
          }
          None => ()
        }
      }
      self.node_points.remove(node_id)
    }
  }
  self.interval_index.remove_node(node_id)
  self.shared_buckets.remove_node(node_id)
  match self.node_shared_keys.get(node_id) {
    None => ()
    Some(keys) => {
      for rk in keys {
        if rk.c2 - rk.c1 + 1 > WIDE_COL_SPAN_THRESHOLD {
          match self.wide_col_members.get(rk) {
            Some(members) => {
              remove_int_value(members, node_id)
              if members.is_empty() {
                self.wide_col_members.remove(rk)
              }
            }
            None => ()
          }
        }
        let next_cnt = match self.range_ref_counts.get(rk) {
          Some(c) => c - 1
          None => 0
        }
        if next_cnt <= 0 {
          self.range_ref_counts.remove(rk)
          if rk.c2 - rk.c1 + 1 > WIDE_COL_SPAN_THRESHOLD {
            self.wide_col_members.remove(rk)
            match self.wide_col_ranges.get(rk.sheet_id) {
              Some(rs) => {
                remove_range_key(rs, rk)
                if rs.is_empty() {
                  self.wide_col_ranges.remove(rk.sheet_id)
                }
              }
              None => ()
            }
          } else {
            for c in rk.c1..<=rk.c2 {
              let ck = (rk.sheet_id, c)
              match self.col_shared_ranges.get(ck) {
                Some(rs) => {
                  remove_range_key(rs, rk)
                  if rs.is_empty() {
                    self.col_shared_ranges.remove(ck)
                  }
                }
                None => ()
              }
            }
          }
        } else {
          self.range_ref_counts[rk] = next_cnt
        }
      }
      self.node_shared_keys.remove(node_id)
    }
  }
  match self.node_vis_sheets.get(node_id) {
    None => ()
    Some(sheets) => {
      for sid in sheets {
        match self.sheet_vis_deps.get(sid) {
          Some(list) => {
            remove_int_value(list, node_id)
            if list.is_empty() {
              self.sheet_vis_deps.remove(sid)
            }
          }
          None => ()
        }
      }
      self.node_vis_sheets.remove(node_id)
    }
  }
  match self.node_struct_sheets.get(node_id) {
    None => ()
    Some(sheets) => {
      for sid in sheets {
        match self.sheet_struct_deps.get(sid) {
          Some(list) => {
            remove_int_value(list, node_id)
            if list.is_empty() {
              self.sheet_struct_deps.remove(sid)
            }
          }
          None => ()
        }
      }
      self.node_struct_sheets.remove(node_id)
    }
  }
  if self.node_has_env.contains(node_id) {
    remove_int_value(self.env_deps, node_id)
    self.node_has_env.remove(node_id)
  }
}

///|
fn is_wide_range(key : AggregateRangeKey) -> Bool {
  let rows = (key.r2 - key.r1 + 1).to_int64()
  let cols = (key.c2 - key.c1 + 1).to_int64()
  rows * cols >= WIDE_RANGE_THRESHOLD.to_int64()
}

///|
fn HybridDepIndex::replace_node_deps(
  self : HybridDepIndex,
  node_id : Int32,
  deps : Array[FacetDep],
) -> Unit {
  self.clear_node(node_id)
  let pts : Array[(CellKey, DepFacet)] = []
  let shared_keys : Array[AggregateRangeKey] = []
  let vis_sheets : Array[Int32] = []
  let struct_sheets : Array[Int32] = []
  let mut has_env = false
  for dep in deps {
    match dep.target {
      Cell(sheet_id~, row~, col~) => {
        let pk = (CellKey::{ sheet_id, row, col, }, dep.facet)
        let list = match self.point_deps.get(pk) {
          Some(existing) => existing
          None => {
            let created : Array[Int32] = []
            self.point_deps[pk] = created
            created
          }
        }
        push_unique_int(list, node_id)
        pts.push(pk)
      }
      Range(sheet_id~, r1~, c1~, r2~, c2~) => {
        let rk = AggregateRangeKey::new(sheet_id, r1, c1, r2, c2)
        let prev_cnt = match self.range_ref_counts.get(rk) {
          Some(c) => c
          None => 0
        }
        if rk.c2 - rk.c1 + 1 > WIDE_COL_SPAN_THRESHOLD {
          self.range_ref_counts[rk] = prev_cnt + 1
          let members = match self.wide_col_members.get(rk) {
            Some(existing) => existing
            None => {
              let created : Array[Int32] = []
              self.wide_col_members[rk] = created
              created
            }
          }
          push_unique_int(members, node_id)
          push_unique_range_key(shared_keys, rk)
          let rs = match self.wide_col_ranges.get(rk.sheet_id) {
            Some(existing) => existing
            None => {
              let created : Array[AggregateRangeKey] = []
              self.wide_col_ranges[rk.sheet_id] = created
              created
            }
          }
          push_unique_range_key(rs, rk)
        } else if is_wide_range(rk) || prev_cnt >= 1 {
          self.range_ref_counts[rk] = prev_cnt + 1
          self.shared_buckets.insert_range(rk, node_id)
          push_unique_range_key(shared_keys, rk)
          for c in rk.c1..<=rk.c2 {
            let ck = (rk.sheet_id, c)
            let rs = match self.col_shared_ranges.get(ck) {
              Some(existing) => existing
              None => {
                let created : Array[AggregateRangeKey] = []
                self.col_shared_ranges[ck] = created
                created
              }
            }
            push_unique_range_key(rs, rk)
          }
        } else {
          self.range_ref_counts[rk] = 1
          self.interval_index.insert(rk, node_id)
          push_unique_range_key(shared_keys, rk)
        }
      }
      SheetVisibility(sheet_id~) => {
        let list = match self.sheet_vis_deps.get(sheet_id) {
          Some(existing) => existing
          None => {
            let created : Array[Int32] = []
            self.sheet_vis_deps[sheet_id] = created
            created
          }
        }
        push_unique_int(list, node_id)
        push_unique_int(vis_sheets, sheet_id)
      }
      SheetStructure(sheet_id~) => {
        let list = match self.sheet_struct_deps.get(sheet_id) {
          Some(existing) => existing
          None => {
            let created : Array[Int32] = []
            self.sheet_struct_deps[sheet_id] = created
            created
          }
        }
        push_unique_int(list, node_id)
        push_unique_int(struct_sheets, sheet_id)
      }
      Env =>
        if !has_env {
          has_env = true
          push_unique_int(self.env_deps, node_id)
        }
    }
  }
  if !pts.is_empty() {
    self.node_points[node_id] = pts
  }
  if !shared_keys.is_empty() {
    self.node_shared_keys[node_id] = shared_keys
  }
  if !vis_sheets.is_empty() {
    self.node_vis_sheets[node_id] = vis_sheets
  }
  if !struct_sheets.is_empty() {
    self.node_struct_sheets[node_id] = struct_sheets
  }
  if has_env {
    self.node_has_env[node_id] = true
  }
}

///|
/// Query formula node IDs affected by a facet change on `(sheet_id, row, col)`.
fn HybridDepIndex::query_cell(
  self : HybridDepIndex,
  sheet_id : Int32,
  row : Int32,
  col : Int32,
  facet : DepFacet,
) -> Array[Int32] {
  let out : Array[Int32] = []
  match self.point_deps.get((CellKey::{ sheet_id, row, col, }, facet)) {
    Some(list) =>
      for id in list {
        push_unique_int(out, id)
      }
    None => ()
  }
  if facet == DepFacet::Value || facet == DepFacet::ReferenceIdentity {
    self.interval_index.query(sheet_id, col, row, out)
    match self.col_shared_ranges.get((sheet_id, col)) {
      None => ()
      Some(ranges) =>
        for rk in ranges {
          if rk.contains(row, col) {
            for id in self.shared_buckets.group_members(rk) {
              push_unique_int(out, id)
            }
          }
        }
    }
    match self.wide_col_ranges.get(sheet_id) {
      None => ()
      Some(ranges) =>
        for rk in ranges {
          if rk.contains(row, col) {
            match self.wide_col_members.get(rk) {
              Some(members) =>
                for id in members {
                  push_unique_int(out, id)
                }
              None => ()
            }
          }
        }
    }
  }
  out
}
