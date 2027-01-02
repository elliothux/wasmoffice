///|
/// Structural transformation applied to a formula AST on axis mutation.
pub(all) enum AxisTransform {
  InsertRows(at~ : Int32, count~ : Int32)
  DeleteRows(at~ : Int32, count~ : Int32)
  MoveRows(from~ : Int32, count~ : Int32, to~ : Int32)
  InsertCols(at~ : Int32, count~ : Int32)
  DeleteCols(at~ : Int32, count~ : Int32)
}

///|
fn map_moved_index(
  idx : Int32,
  from : Int32,
  count : Int32,
  to : Int32,
) -> Int32 {
  let hi = from + count - 1
  if idx >= from && idx <= hi {
    to + (idx - from)
  } else if to < from && idx >= to && idx < from {
    idx + count
  } else if to > from && idx > hi && idx <= to + count - 1 {
    idx - count
  } else {
    idx
  }
}

///|
fn transform_point_index(
  idx : Int32,
  t : AxisTransform,
  is_row : Bool,
) -> (Int32?, Bool) {
  match t {
    InsertRows(at~, count~) =>
      if is_row && idx >= at {
        let next = idx + count
        if next > @store.MAX_ROW {
          (None, true)
        } else {
          (Some(next), true)
        }
      } else {
        (Some(idx), false)
      }
    DeleteRows(at~, count~) =>
      if is_row {
        let hi = at + count - 1
        if idx >= at && idx <= hi {
          (None, true)
        } else if idx > hi {
          (Some(idx - count), true)
        } else {
          (Some(idx), false)
        }
      } else {
        (Some(idx), false)
      }
    MoveRows(from~, count~, to~) =>
      if is_row {
        let next = map_moved_index(idx, from, count, to)
        (Some(next), next != idx)
      } else {
        (Some(idx), false)
      }
    InsertCols(at~, count~) =>
      if !is_row && idx >= at {
        let next = idx + count
        if next > @store.MAX_COL {
          (None, true)
        } else {
          (Some(next), true)
        }
      } else {
        (Some(idx), false)
      }
    DeleteCols(at~, count~) =>
      if !is_row {
        let hi = at + count - 1
        if idx >= at && idx <= hi {
          (None, true)
        } else if idx > hi {
          (Some(idx - count), true)
        } else {
          (Some(idx), false)
        }
      } else {
        (Some(idx), false)
      }
  }
}

///|
fn transform_span(
  lo_in : Int32,
  hi_in : Int32,
  t : AxisTransform,
  is_row : Bool,
) -> ((Int32, Int32)?, Bool) {
  let lo = lo_in.min(hi_in)
  let hi = lo_in.max(hi_in)
  let max_bound = if is_row { @store.MAX_ROW } else { @store.MAX_COL }
  if lo == 1 && hi == max_bound {
    return (Some((lo, hi)), false)
  }
  match t {
    InsertRows(at~, count~) =>
      if is_row {
        if lo >= at {
          let nlo = lo + count
          let nhi = hi + count
          if nhi > max_bound {
            (None, true)
          } else {
            (Some((nlo, nhi)), true)
          }
        } else if hi >= at {
          let nhi = hi + count
          if nhi > max_bound {
            (None, true)
          } else {
            (Some((lo, nhi)), true)
          }
        } else {
          (Some((lo, hi)), false)
        }
      } else {
        (Some((lo, hi)), false)
      }
    InsertCols(at~, count~) =>
      if !is_row {
        if lo >= at {
          let nlo = lo + count
          let nhi = hi + count
          if nhi > max_bound {
            (None, true)
          } else {
            (Some((nlo, nhi)), true)
          }
        } else if hi >= at {
          let nhi = hi + count
          if nhi > max_bound {
            (None, true)
          } else {
            (Some((lo, nhi)), true)
          }
        } else {
          (Some((lo, hi)), false)
        }
      } else {
        (Some((lo, hi)), false)
      }
    DeleteRows(at~, count~) =>
      if is_row {
        let dhi = at + count - 1
        let nlo = if lo > dhi { lo - count } else if lo >= at { at } else { lo }
        let nhi = if hi > dhi {
          hi - count
        } else if hi >= at {
          at - 1
        } else {
          hi
        }
        if nlo > nhi {
          (None, true)
        } else {
          (Some((nlo, nhi)), nlo != lo || nhi != hi)
        }
      } else {
        (Some((lo, hi)), false)
      }
    DeleteCols(at~, count~) =>
      if !is_row {
        let dhi = at + count - 1
        let nlo = if lo > dhi { lo - count } else if lo >= at { at } else { lo }
        let nhi = if hi > dhi {
          hi - count
        } else if hi >= at {
          at - 1
        } else {
          hi
        }
        if nlo > nhi {
          (None, true)
        } else {
          (Some((nlo, nhi)), nlo != lo || nhi != hi)
        }
      } else {
        (Some((lo, hi)), false)
      }
    MoveRows(from~, count~, to~) =>
      if is_row {
        let nlo = map_moved_index(lo, from, count, to)
        let nhi = map_moved_index(hi, from, count, to)
        let changed = nlo != lo || nhi != hi
        (Some((nlo.min(nhi), nlo.max(nhi))), changed)
      } else {
        (Some((lo, hi)), false)
      }
  }
}

///|
/// Transform references targeting `target_sheet` under `axis_transform`.
/// Returns `(updated_expr, changed)`.
pub fn Expr::transform_axis(
  self : Expr,
  formula_sheet : String,
  target_sheet : String,
  t : AxisTransform,
) -> (Expr, Bool) {
  match self {
    EmptyArg
    | Number(_)
    | Text(_)
    | Bool(_)
    | Error(_)
    | StructuredRef(..)
    | NameRef(_) => (self, false)
    CellRef(sheet~, coord~) => {
      if !sheet_matches(sheet, formula_sheet, target_sheet) {
        return (self, false)
      }
      let (nr, rc) = transform_point_index(coord.row, t, true)
      let (nc, cc) = transform_point_index(coord.col, t, false)
      match (nr, nc) {
        (Some(row), Some(col)) =>
          if rc || cc {
            (
              CellRef(sheet~, coord=RefCoord::{
                row,
                col,
                abs_row: coord.abs_row,
                abs_col: coord.abs_col,
              }),
              true,
            )
          } else {
            (self, false)
          }
        _ => (Error("#REF!"), true)
      }
    }
    SpillRef(sheet~, anchor~) => {
      if !sheet_matches(sheet, formula_sheet, target_sheet) {
        return (self, false)
      }
      let (nr, rc) = transform_point_index(anchor.row, t, true)
      let (nc, cc) = transform_point_index(anchor.col, t, false)
      match (nr, nc) {
        (Some(row), Some(col)) =>
          if rc || cc {
            (
              SpillRef(sheet~, anchor=RefCoord::{
                row,
                col,
                abs_row: anchor.abs_row,
                abs_col: anchor.abs_col,
              }),
              true,
            )
          } else {
            (self, false)
          }
        _ => (Error("#REF!"), true)
      }
    }
    RangeRef(sheet~, start~, end~) => {
      if !sheet_matches(sheet, formula_sheet, target_sheet) {
        return (self, false)
      }
      let (rspan, rc) = transform_span(start.row, end.row, t, true)
      let (cspan, cc) = transform_span(start.col, end.col, t, false)
      match (rspan, cspan) {
        (Some((r1, r2)), Some((c1, c2))) =>
          if rc || cc {
            (
              RangeRef(
                sheet~,
                start=RefCoord::{
                  row: r1,
                  col: c1,
                  abs_row: start.abs_row,
                  abs_col: start.abs_col,
                },
                end=RefCoord::{
                  row: r2,
                  col: c2,
                  abs_row: end.abs_row,
                  abs_col: end.abs_col,
                },
              ),
              true,
            )
          } else {
            (self, false)
          }
        _ => (Error("#REF!"), true)
      }
    }
    RefUnion(items) => {
      let out : Array[Expr] = []
      let mut changed = false
      for item in items {
        let (ni, ic) = item.transform_axis(formula_sheet, target_sheet, t)
        out.push(ni)
        if ic {
          changed = true
        }
      }
      if changed {
        (RefUnion(out), true)
      } else {
        (self, false)
      }
    }
    Unary(op~, expr~) => {
      let (next, changed) = expr.transform_axis(formula_sheet, target_sheet, t)
      if changed {
        (Unary(op~, expr=next), true)
      } else {
        (self, false)
      }
    }
    Binary(op~, left~, right~) => {
      let (nl, lc) = left.transform_axis(formula_sheet, target_sheet, t)
      let (nr, rc) = right.transform_axis(formula_sheet, target_sheet, t)
      if lc || rc {
        (Binary(op~, left=nl, right=nr), true)
      } else {
        (self, false)
      }
    }
    Call(name~, args~) => {
      let out : Array[Expr] = []
      let mut changed = false
      for arg in args {
        let (na, ac) = arg.transform_axis(formula_sheet, target_sheet, t)
        out.push(na)
        if ac {
          changed = true
        }
      }
      if changed {
        (Call(name~, args=ReadOnlyArray::from_array(out)), true)
      } else {
        (self, false)
      }
    }
  }
}

///|
/// Rewrite explicit sheet references matching `old_name` to `new_name` (or `#REF!`
/// when `new_name` is `None`).
pub fn Expr::rewrite_sheet_ref(
  self : Expr,
  old_name : String,
  new_name : String?,
) -> (Expr, Bool) {
  match self {
    EmptyArg
    | Number(_)
    | Text(_)
    | Bool(_)
    | Error(_)
    | StructuredRef(..)
    | NameRef(_) => (self, false)
    CellRef(sheet=Some(s), coord~) if @store.eq_sheet_name(s, old_name) =>
      match new_name {
        Some(target) => (CellRef(sheet=Some(target), coord~), true)
        None => (Error("#REF!"), true)
      }
    CellRef(..) => (self, false)
    SpillRef(sheet=Some(s), anchor~) if @store.eq_sheet_name(s, old_name) =>
      match new_name {
        Some(target) => (SpillRef(sheet=Some(target), anchor~), true)
        None => (Error("#REF!"), true)
      }
    SpillRef(..) => (self, false)
    RangeRef(sheet=Some(s), start~, end~) if @store.eq_sheet_name(s, old_name) =>
      match new_name {
        Some(target) => (RangeRef(sheet=Some(target), start~, end~), true)
        None => (Error("#REF!"), true)
      }
    RangeRef(..) => (self, false)
    RefUnion(items) => {
      let out : Array[Expr] = []
      let mut changed = false
      for item in items {
        let (ni, ic) = item.rewrite_sheet_ref(old_name, new_name)
        out.push(ni)
        if ic {
          changed = true
        }
      }
      if changed {
        (RefUnion(out), true)
      } else {
        (self, false)
      }
    }
    Unary(op~, expr~) => {
      let (next, changed) = expr.rewrite_sheet_ref(old_name, new_name)
      if changed {
        (Unary(op~, expr=next), true)
      } else {
        (self, false)
      }
    }
    Binary(op~, left~, right~) => {
      let (nl, lc) = left.rewrite_sheet_ref(old_name, new_name)
      let (nr, rc) = right.rewrite_sheet_ref(old_name, new_name)
      if lc || rc {
        (Binary(op~, left=nl, right=nr), true)
      } else {
        (self, false)
      }
    }
    Call(name~, args~) => {
      let out : Array[Expr] = []
      let mut changed = false
      for arg in args {
        let (na, ac) = arg.rewrite_sheet_ref(old_name, new_name)
        out.push(na)
        if ac {
          changed = true
        }
      }
      if changed {
        (Call(name~, args=ReadOnlyArray::from_array(out)), true)
      } else {
        (self, false)
      }
    }
  }
}
