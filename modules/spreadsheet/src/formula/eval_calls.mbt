///|

///|
fn EvalCtx::eval_count_arg(self : EvalCtx, arg : Expr) -> Result[Int32, String] {
  match arg {
    EmptyArg => Ok(0)
    RefUnion(items) => {
      let mut total = 0
      for item in items {
        match self.eval_count_arg(item) {
          Ok(n) => total += n
          Err(e) => return Err(e)
        }
      }
      Ok(total)
    }
    RangeRef(sheet~, start~, end~) => {
      let sid = match self.resolve_target_sheet(sheet) {
        Some(id) => id
        None => return Err("#REF!")
      }
      let (s, e) = match
        (start.resolve(self.dr, self.dc), end.resolve(self.dr, self.dc)) {
        (Some(a), Some(b)) => (a, b)
        _ => return Err("#REF!")
      }
      let lo_r = s.0.min(e.0)
      let hi_r = s.0.max(e.0)
      let lo_c = s.1.min(e.1)
      let hi_c = s.1.max(e.1)
      self.ensure_range_formulas_fresh(sid, lo_r, lo_c, hi_r, hi_c)
      self.record_dep(
        DepTarget::Range(sheet_id=sid, r1=lo_r, c1=lo_c, r2=hi_r, c2=hi_c),
        DepFacet::Value,
      )
      let grid = self.wb.sheet_entry_by_id(sid).unwrap().grid
      Ok(
        self.wb.aggregates_reg.subscribe_and_summary(
          sid, grid, lo_r, lo_c, hi_r, hi_c,
        ).numeric_count,
      )
    }
    SpillRef(sheet~, anchor~) => {
      let mut total = 0
      match self.eval_spill_ref(sheet, anchor) {
        Scalar(Number(_)) => total += 1
        Array(values~, ..) =>
          for v in values {
            if v is Number(_) {
              total += 1
            }
          }
        _ => ()
      }
      Ok(total)
    }
    StructuredRef(table~, specifier~, column~) =>
      match self.wb.resolve_structured_ref(table, specifier, column) {
        None => Err("#REF!")
        Some((sid, lo_r, lo_c, hi_r, hi_c)) => {
          self.ensure_range_formulas_fresh(sid, lo_r, lo_c, hi_r, hi_c)
          self.record_dep(
            DepTarget::Range(sheet_id=sid, r1=lo_r, c1=lo_c, r2=hi_r, c2=hi_c),
            DepFacet::Value,
          )
          let grid = self.wb.sheet_entry_by_id(sid).unwrap().grid
          Ok(
            self.wb.aggregates_reg.subscribe_and_summary(
              sid, grid, lo_r, lo_c, hi_r, hi_c,
            ).numeric_count,
          )
        }
      }
    NameRef(name) => self.eval_defined_name_count(name)
    _ => {
      let mut total = 0
      match self.eval_expr(arg) {
        Array(values~, ..) =>
          for v in values {
            if v is Number(_) {
              total += 1
            }
          }
        Scalar(v) =>
          match coerce_number(v) {
            Ok(_) => if !(v is Empty) { total += 1 }
            Err(_) => ()
          }
      }
      Ok(total)
    }
  }
}

///|
fn EvalCtx::eval_counta_arg(
  self : EvalCtx,
  arg : Expr,
) -> Result[Int32, String] {
  match arg {
    EmptyArg => Ok(0)
    RefUnion(items) => {
      let mut total = 0
      for item in items {
        match self.eval_counta_arg(item) {
          Ok(n) => total += n
          Err(e) => return Err(e)
        }
      }
      Ok(total)
    }
    RangeRef(sheet~, start~, end~) => {
      let sid = match self.resolve_target_sheet(sheet) {
        Some(id) => id
        None => return Err("#REF!")
      }
      let (s, e) = match
        (start.resolve(self.dr, self.dc), end.resolve(self.dr, self.dc)) {
        (Some(a), Some(b)) => (a, b)
        _ => return Err("#REF!")
      }
      let lo_r = s.0.min(e.0)
      let hi_r = s.0.max(e.0)
      let lo_c = s.1.min(e.1)
      let hi_c = s.1.max(e.1)
      self.ensure_range_formulas_fresh(sid, lo_r, lo_c, hi_r, hi_c)
      self.record_dep(
        DepTarget::Range(sheet_id=sid, r1=lo_r, c1=lo_c, r2=hi_r, c2=hi_c),
        DepFacet::Value,
      )
      let grid = self.wb.sheet_entry_by_id(sid).unwrap().grid
      Ok(
        self.wb.aggregates_reg.subscribe_and_summary(
          sid, grid, lo_r, lo_c, hi_r, hi_c,
        ).non_empty_count,
      )
    }
    SpillRef(sheet~, anchor~) => {
      let mut total = 0
      match self.eval_spill_ref(sheet, anchor) {
        Scalar(Empty) => ()
        Scalar(_) => total += 1
        Array(values~, ..) =>
          for v in values {
            if !(v is Empty) {
              total += 1
            }
          }
      }
      Ok(total)
    }
    StructuredRef(table~, specifier~, column~) =>
      match self.wb.resolve_structured_ref(table, specifier, column) {
        None => Err("#REF!")
        Some((sid, lo_r, lo_c, hi_r, hi_c)) => {
          self.ensure_range_formulas_fresh(sid, lo_r, lo_c, hi_r, hi_c)
          self.record_dep(
            DepTarget::Range(sheet_id=sid, r1=lo_r, c1=lo_c, r2=hi_r, c2=hi_c),
            DepFacet::Value,
          )
          let grid = self.wb.sheet_entry_by_id(sid).unwrap().grid
          Ok(
            self.wb.aggregates_reg.subscribe_and_summary(
              sid, grid, lo_r, lo_c, hi_r, hi_c,
            ).non_empty_count,
          )
        }
      }
    NameRef(name) => self.eval_defined_name_counta(name)
    _ => {
      let mut total = 0
      match self.eval_expr(arg) {
        Scalar(Empty) => ()
        Scalar(_) => total += 1
        Array(values~, ..) =>
          for v in values {
            if !(v is Empty) {
              total += 1
            }
          }
      }
      Ok(total)
    }
  }
}

///|
fn EvalCtx::eval_minmax_arg(
  self : EvalCtx,
  arg : Expr,
  is_min : Bool,
  found : Array[Bool],
  best : Array[Double],
) -> String? {
  match arg {
    EmptyArg => None
    RefUnion(items) => {
      for item in items {
        match self.eval_minmax_arg(item, is_min, found, best) {
          Some(err) => return Some(err)
          None => ()
        }
      }
      None
    }
    RangeRef(sheet~, start~, end~) => {
      let sid = match self.resolve_target_sheet(sheet) {
        Some(id) => id
        None => return Some("#REF!")
      }
      let (s, e) = match
        (start.resolve(self.dr, self.dc), end.resolve(self.dr, self.dc)) {
        (Some(a), Some(b)) => (a, b)
        _ => return Some("#REF!")
      }
      let lo_r = s.0.min(e.0)
      let hi_r = s.0.max(e.0)
      let lo_c = s.1.min(e.1)
      let hi_c = s.1.max(e.1)
      self.ensure_range_formulas_fresh(sid, lo_r, lo_c, hi_r, hi_c)
      self.record_dep(
        DepTarget::Range(sheet_id=sid, r1=lo_r, c1=lo_c, r2=hi_r, c2=hi_c),
        DepFacet::Value,
      )
      let grid = self.wb.sheet_entry_by_id(sid).unwrap().grid
      let mut first_err : String? = None
      @store.LiveSpanCursor::for_each_range(grid, lo_r, lo_c, hi_r, hi_c, cell => {
        if first_err is Some(_) {
          return
        }
        match cell.record.value {
          Error(err) => first_err = Some(err)
          Number(n) =>
            if !found[0] || (if is_min { n < best[0] } else { n > best[0] }) {
              found[0] = true
              best[0] = n
            }
          _ => ()
        }
      })
      first_err
    }
    NameRef(name) => self.eval_defined_name_minmax(name, is_min, found, best)
    SpillRef(..) | StructuredRef(..) =>
      match self.eval_expr(arg) {
        Scalar(Error(e)) => Some(e)
        Scalar(Number(n)) => {
          if !found[0] || (if is_min { n < best[0] } else { n > best[0] }) {
            found[0] = true
            best[0] = n
          }
          None
        }
        Scalar(_) => None
        Array(values~, ..) => {
          for v in values {
            match v {
              Error(e) => return Some(e)
              Number(n) =>
                if !found[0] || (if is_min { n < best[0] } else { n > best[0] }) {
                  found[0] = true
                  best[0] = n
                }
              _ => ()
            }
          }
          None
        }
      }
    _ =>
      match coerce_number(self.eval_expr(arg).as_scalar()) {
        Err(e) => Some(e)
        Ok(n) => {
          if !found[0] || (if is_min { n < best[0] } else { n > best[0] }) {
            found[0] = true
            best[0] = n
          }
          None
        }
      }
  }
}

///|
fn EvalCtx::eval_call(
  self : EvalCtx,
  name : String,
  args : ReadOnlyArray[Expr],
) -> EvalVal {
  match name {
    "SUM" => {
      let acc = Kulisch34::zero()
      let ne = [0]
      for arg in args {
        match self.eval_arg_aggregate(arg, acc, ne) {
          Some(e) => return Scalar(Error(e))
          None => ()
        }
      }
      Scalar(Number(acc.finalize()))
    }
    "AVERAGE" => {
      let acc = Kulisch34::zero()
      let ne = [0]
      for arg in args {
        match self.eval_arg_aggregate(arg, acc, ne) {
          Some(e) => return Scalar(Error(e))
          None => ()
        }
      }
      if acc.item_count() == 0 {
        Scalar(Error("#DIV/0!"))
      } else {
        Scalar(Number(acc.finalize() / acc.item_count().to_double()))
      }
    }
    "COUNT" => {
      let mut total = 0
      for arg in args {
        match self.eval_count_arg(arg) {
          Ok(n) => total += n
          Err(e) => return Scalar(Error(e))
        }
      }
      Scalar(Number(total.to_double()))
    }
    "COUNTA" => {
      let mut total = 0
      for arg in args {
        match self.eval_counta_arg(arg) {
          Ok(n) => total += n
          Err(e) => return Scalar(Error(e))
        }
      }
      Scalar(Number(total.to_double()))
    }
    "MIN" | "MAX" => {
      let is_min = name == "MIN"
      let found = [false]
      let best = [0.0]
      for arg in args {
        match self.eval_minmax_arg(arg, is_min, found, best) {
          Some(e) => return Scalar(Error(e))
          None => ()
        }
      }
      Scalar(Number(if found[0] { best[0] } else { 0.0 }))
    }
    "IF" => {
      if args.length() < 2 || args.length() > 3 {
        return Scalar(Error("#VALUE!"))
      }
      let cond_val = self.eval_expr(args[0]).as_scalar()
      match coerce_bool(cond_val) {
        Err(e) => Scalar(Error(e))
        Ok(cond) =>
          if cond {
            self.eval_expr(args[1])
          } else if args.length() == 3 {
            self.eval_expr(args[2])
          } else {
            Scalar(Bool(false))
          }
      }
    }
    "IFERROR" => {
      if args.length() != 2 {
        return Scalar(Error("#VALUE!"))
      }
      let v = self.eval_expr(args[0])
      match v {
        Scalar(Error(_)) => self.eval_expr(args[1])
        _ => v
      }
    }
    "ABS" => {
      if args.length() != 1 {
        return Scalar(Error("#VALUE!"))
      }
      match coerce_number(self.eval_expr(args[0]).as_scalar()) {
        Ok(n) => Scalar(Number(n.abs()))
        Err(e) => Scalar(Error(e))
      }
    }
    "ROUND" => {
      if args.length() != 2 {
        return Scalar(Error("#VALUE!"))
      }
      let num = match coerce_number(self.eval_expr(args[0]).as_scalar()) {
        Ok(n) => n
        Err(e) => return Scalar(Error(e))
      }
      let digits = match coerce_number(self.eval_expr(args[1]).as_scalar()) {
        Ok(n) => n.trunc().to_int()
        Err(e) => return Scalar(Error(e))
      }
      Scalar(Number(excel_round_half_away(num, digits)))
    }
    "LEN" => {
      if args.length() != 1 {
        return Scalar(Error("#VALUE!"))
      }
      match coerce_text(self.eval_expr(args[0]).as_scalar()) {
        Ok(s) => Scalar(Number(s.length().to_double()))
        Err(e) => Scalar(Error(e))
      }
    }
    "CONCAT" => {
      let out = StringBuilder()
      for arg in args {
        match self.eval_expr(arg) {
          Scalar(v) =>
            match coerce_text(v) {
              Ok(s) => out.write_string(s)
              Err(e) => return Scalar(Error(e))
            }
          Array(values~, ..) =>
            for v in values {
              match coerce_text(v) {
                Ok(s) => out.write_string(s)
                Err(e) => return Scalar(Error(e))
              }
            }
        }
      }
      Scalar(Text(out.to_string()))
    }
    "FORMULATEXT" => {
      if args.length() != 1 {
        return Scalar(Error("#VALUE!"))
      }
      match args[0] {
        CellRef(sheet~, coord~) => {
          let sid = match self.resolve_target_sheet(sheet) {
            Some(id) => id
            None => return Scalar(Error("#REF!"))
          }
          let (r, c) = match coord.resolve(self.dr, self.dc) {
            Some(pair) => pair
            None => return Scalar(Error("#REF!"))
          }
          self.record_dep(
            DepTarget::Cell(sheet_id=sid, row=r, col=c),
            DepFacet::FormulaSource,
          )
          match
            self.wb.formulas.get(CellKey::{ sheet_id: sid, row: r, col: c, }) {
            Some(entry) => Scalar(Text(self.wb.formula_text_of(entry)))
            None => Scalar(Error("#N/A"))
          }
        }
        _ => Scalar(Error("#VALUE!"))
      }
    }
    "SEQUENCE" => {
      if args.length() < 1 || args.length() > 4 {
        return Scalar(Error("#VALUE!"))
      }
      let rows_d = match coerce_number(self.eval_expr(args[0]).as_scalar()) {
        Ok(n) => n
        Err(e) => return Scalar(Error(e))
      }
      let cols_d = if args.length() >= 2 && !(args[1] is EmptyArg) {
        match coerce_number(self.eval_expr(args[1]).as_scalar()) {
          Ok(n) => n
          Err(e) => return Scalar(Error(e))
        }
      } else {
        1.0
      }
      let start = if args.length() >= 3 && !(args[2] is EmptyArg) {
        match coerce_number(self.eval_expr(args[2]).as_scalar()) {
          Ok(n) => n
          Err(e) => return Scalar(Error(e))
        }
      } else {
        1.0
      }
      let step = if args.length() >= 4 && !(args[3] is EmptyArg) {
        match coerce_number(self.eval_expr(args[3]).as_scalar()) {
          Ok(n) => n
          Err(e) => return Scalar(Error(e))
        }
      } else {
        1.0
      }
      if rows_d.is_nan() ||
        rows_d.is_inf() ||
        cols_d.is_nan() ||
        cols_d.is_inf() {
        return Scalar(Error("#NUM!"))
      }
      let rows_t = rows_d.trunc()
      let cols_t = cols_d.trunc()
      if rows_t < 1.0 || cols_t < 1.0 {
        return Scalar(Error("#CALC!"))
      }
      let budget = self.wb.dynamic_array_budget_val
      if rows_t > @store.MAX_ROW.to_double() ||
        cols_t > @store.MAX_COL.to_double() {
        let est_area = rows_t * cols_t
        let err = if est_area.is_inf() ||
          est_area > budget.max_cells_per_array.to_double() {
          @base.BudgetExceeded(
            kind="dynamic_array_cells",
            actual=if est_area.is_inf() || est_area > 2_147_483_647.0 {
              2_147_483_647
            } else {
              est_area.to_int()
            },
            limit=clamp_i64_to_i32(budget.max_cells_per_array),
          )
        } else if rows_t > @store.MAX_ROW.to_double() {
          @base.OutOfBounds(
            index=if rows_t > 2_147_483_647.0 {
              2_147_483_647
            } else {
              rows_t.to_int()
            },
            len=@store.MAX_ROW,
          )
        } else {
          @base.OutOfBounds(
            index=if cols_t > 2_147_483_647.0 {
              2_147_483_647
            } else {
              cols_t.to_int()
            },
            len=@store.MAX_COL,
          )
        }
        self.array_error = Some(err)
        self.wb.last_array_visited_coords_val = 0L
        self.wb.last_array_error_val = Some(err)
        return Scalar(Error("#NUM!"))
      }
      let rows = rows_t.to_int()
      let cols = cols_t.to_int()
      let (_, _, total) = checked_rect_area(1, 1, rows, cols) catch {
        err => {
          self.array_error = Some(err)
          self.wb.last_array_visited_coords_val = 0L
          self.wb.last_array_error_val = Some(err)
          return Scalar(Error("#NUM!"))
        }
      }
      let existing_total = self.wb.current_total_array_cells(
        excluding_anchor=self.current_anchor,
      )
      ignore(
        budget.check_area(total, existing_total~, cancel?=self.cancel) catch {
          err => {
            self.array_error = Some(err)
            self.wb.last_array_visited_coords_val = 0L
            self.wb.last_array_error_val = Some(err)
            return Scalar(Error("#NUM!"))
          }
        },
      )
      let vals : Array[@store.CellValue] = []
      let n = total.to_int()
      for i in 0..<n {
        match self.cancel {
          Some(tok) if (i & 4095) == 0 =>
            tok.check() catch {
              err => {
                self.array_error = Some(err)
                self.wb.last_array_visited_coords_val = 0L
                self.wb.last_array_error_val = Some(err)
                return Scalar(Error("#NUM!"))
              }
            }
          _ => ()
        }
        vals.push(Number(start + i.to_double() * step))
      }
      Array(rows~, cols~, values=ReadOnlyArray::from_array(vals))
    }
    "DATE" => {
      if args.length() != 3 {
        return Scalar(Error("#VALUE!"))
      }
      self.record_dep(DepTarget::Env, DepFacet::CalcEnv)
      let y = match coerce_number(self.eval_expr(args[0]).as_scalar()) {
        Ok(n) => n.trunc().to_int()
        Err(e) => return Scalar(Error(e))
      }
      let m = match coerce_number(self.eval_expr(args[1]).as_scalar()) {
        Ok(n) => n.trunc().to_int()
        Err(e) => return Scalar(Error(e))
      }
      let d = match coerce_number(self.eval_expr(args[2]).as_scalar()) {
        Ok(n) => n.trunc().to_int()
        Err(e) => return Scalar(Error(e))
      }
      match excel_date_serial(y, m, d, self.wb.env.date_system) {
        Ok(s) => Scalar(Number(s))
        Err(e) => Scalar(Error(e))
      }
    }
    "SUMIF" => self.eval_sumif(args)
    "SUBTOTAL" => {
      if args.length() != 2 {
        return Scalar(Error("#VALUE!"))
      }
      let fn_num = match coerce_number(self.eval_expr(args[0]).as_scalar()) {
        Ok(n) => n.trunc().to_int()
        Err(e) => return Scalar(Error(e))
      }
      match args[1] {
        RangeRef(sheet~, start~, end~) => {
          let sid = match self.resolve_target_sheet(sheet) {
            Some(id) => id
            None => return Scalar(Error("#REF!"))
          }
          let (s, e) = match
            (start.resolve(self.dr, self.dc), end.resolve(self.dr, self.dc)) {
            (Some(a), Some(b)) => (a, b)
            _ => return Scalar(Error("#REF!"))
          }
          let lo_r = s.0.min(e.0)
          let hi_r = s.0.max(e.0)
          let lo_c = s.1.min(e.1)
          let hi_c = s.1.max(e.1)
          self.ensure_range_formulas_fresh(sid, lo_r, lo_c, hi_r, hi_c)
          self.record_dep(
            DepTarget::Range(sheet_id=sid, r1=lo_r, c1=lo_c, r2=hi_r, c2=hi_c),
            DepFacet::Value,
          )
          self.record_dep(
            DepTarget::SheetVisibility(sheet_id=sid),
            DepFacet::Visibility,
          )
          let skip_hidden = fn_num >= 100
          let code = if skip_hidden { fn_num - 100 } else { fn_num }
          let acc = Kulisch34::zero()
          let mut non_empty = 0
          let mut first_err : String? = None
          let hidden = self.wb.hidden_rows.get(sid)
          let grid = self.wb.sheet_entry_by_id(sid).unwrap().grid
          @store.LiveSpanCursor::for_each_range(grid, lo_r, lo_c, hi_r, hi_c, cell => {
            if first_err is Some(_) {
              return
            }
            if skip_hidden {
              match hidden {
                Some(hmap) => if hmap.get(cell.row) == Some(true) { return }
                None => ()
              }
            }
            match cell.record.value {
              Empty => ()
              Number(num) => {
                acc.add(num)
                non_empty += 1
              }
              Text(_) | Bool(_) => non_empty += 1
              Error(err) => first_err = Some(err)
            }
          })
          match first_err {
            Some(err) => return Scalar(Error(err))
            None => ()
          }
          match code {
            9 => Scalar(Number(acc.finalize()))
            2 => Scalar(Number(acc.item_count().to_double()))
            3 => Scalar(Number(non_empty.to_double()))
            _ => Scalar(Error("#VALUE!"))
          }
        }
        _ => Scalar(Error("#VALUE!"))
      }
    }
    _ => Scalar(Error("#NAME?"))
  }
}
