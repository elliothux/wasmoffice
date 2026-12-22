///|
fn Session::sparse_eval_range_agg(
  self : Session,
  audit : SparseAudit,
  caller_key : (Int32, Address),
  arg_index : Int32,
  target_sheet : Int32,
  range : Range,
  acc : SparseAggAcc,
  overrides : Map[(Int32, Address), Value],
  work : FormulaWork,
  eval_formula : ((Int32, Address)) -> Value? raise @failure.Failure,
  call_id~ : Int32 = 0,
  restore_prereq~ : ((Int32, Address), Value, Int32) -> Unit raise @failure.Failure = fn(
    _,
    _,
    _,
  ) {
    ()
  },
  eval_log~ : Array[((Int32, Address), Value, Int32)]? = None,
) -> Unit raise @failure.Failure {
  let sheet = self.sheets[target_sheet]
  if !self.is_sparse_sheet(sheet.id) {
    let items : Array[(Address, Value)] = []
    for cell in sheet.cells.values() {
      work.spend()
      if range.contains(cell.address) {
        let key = (target_sheet, cell.address)
        let actual = match eval_formula(key) {
          Some(v) => v
          None => {
            guard cell.calculation_supported else {
              @failure.reject(
                "unsupported-formula",
                "Formula references an unsupported cell value: " +
                cell.address.name(),
              )
            }
            overrides.get(key).unwrap_or(cell.value)
          }
        }
        items.push((cell.address, actual))
      }
    }
    items.sort_by((a, b) => {
      if a.0.row == b.0.row {
        a.0.column.compare(b.0.column)
      } else {
        a.0.row.compare(b.0.row)
      }
    })
    for pair in items {
      ignore(acc.consume_range(pair.1, work))
    }
    return
  }
  guard self.row_blocks is Some(blocks) else { return }
  let cache_key : SparseAggCacheKey = {
    caller_sheet: caller_key.0,
    caller_row: caller_key.1.row,
    caller_col: caller_key.1.column,
    call_id,
    arg_index,
    target_sheet,
    top: range.top,
    left: range.left,
    bottom: range.bottom,
    right: range.right,
    func: acc.name,
  }
  if blocks.agg_cache.get(cache_key)
    is Some((cached_acc, own_work, cached_prereqs)) {
    work.spend(amount=own_work)
    for (pkey, pval, pwork) in cached_prereqs {
      restore_prereq(pkey, pval, pwork)
    }
    acc.copy_from(cached_acc)
    return
  }
  let mut setup_work = 0
  let state = match blocks.agg_scan {
    Some(existing) if existing.key == cache_key &&
      existing.window_version == blocks.window_version => {
      work.spend(amount=existing.work_units)
      for (pkey, pval, pwork) in existing.prereqs {
        restore_prereq(pkey, pval, pwork)
      }
      existing
    }
    _ => {
      let overlay_map : Map[(Int32, Int32), Value?] = Map([])
      for coord, edit in sheet.sparse_edits {
        work.spend()
        setup_work += 1
        let (row, col) = coord
        if row >= range.top &&
          row <= range.bottom &&
          col >= range.left &&
          col <= range.right {
          overlay_map[coord] = match edit {
            Cleared(..) => None
            Written(value~, ..) => Some(value)
          }
        }
      }
      for coord, cached in sheet.sparse_cache_edits {
        work.spend()
        setup_work += 1
        let (row, col) = coord
        if !sheet.sparse_edits.contains(coord) &&
          row >= range.top &&
          row <= range.bottom &&
          col >= range.left &&
          col <= range.right {
          overlay_map[coord] = Some(cached)
        }
      }
      for key, ov in overrides {
        work.spend()
        setup_work += 1
        if key.0 == target_sheet && range.contains(key.1) {
          overlay_map[(key.1.row, key.1.column)] = Some(ov)
        }
      }
      // Pre-evaluate formulas inside `range` so overlay merge stays strictly sorted.
      let prereqs : Array[((Int32, Address), Value, Int32)] = []
      for f in audit.formulas {
        work.spend()
        setup_work += 1
        if range.contains(f.address) {
          let fkey = (target_sheet, f.address)
          let before_rem = work.remaining
          let log_start = eval_log.map(l => l.length()).unwrap_or(0)
          if eval_formula(fkey) is Some(v) {
            match eval_log {
              Some(log) =>
                if log.length() == log_start {
                  setup_work += (before_rem - work.remaining).max(0)
                } else {
                  for i in log_start..<log.length() {
                    prereqs.push(log[i])
                  }
                }
              None =>
                prereqs.push((fkey, v, (before_rem - work.remaining).max(0)))
            }
            overlay_map[(f.address.row, f.address.column)] = Some(v)
          }
        }
      }
      let overlays : Array[((Int32, Int32), Value?)] = overlay_map.to_array()
      overlays.sort_by((a, b) => a.0.compare(b.0))
      let mut first_idx = -1
      let mut last_idx = -1
      for i, blk in blocks.blocks {
        if blk.last_row < range.top {
          continue
        }
        if blk.first_row > range.bottom {
          break
        }
        if first_idx < 0 {
          first_idx = i
        }
        last_idx = i
      }
      if first_idx < 0 {
        let local_acc = acc.clone()
        let mut local_work = setup_work
        for (_, oval) in overlays {
          work.spend()
          local_work += 1
          if oval is Some(v) {
            local_work += local_acc.consume_range(v, work)
          }
        }
        guard agg_cache_total_bytes(blocks.agg_cache) +
          128L +
          agg_prereqs_bytes(prereqs).to_int64() <=
          4194304L else {
          @failure.reject(
            "unsupported-formula", "Sparse aggregate cache budget exceeded",
          )
        }
        blocks.agg_cache[cache_key] = (local_acc.clone(), local_work, prereqs)
        acc.copy_from(local_acc)
        return
      }
      let start_offset = blocks.blocks[first_idx].start_offset
      let end_offset = blocks.blocks[last_idx].end_offset
      let stream = if blocks.is_stored {
        @archive.record_stream_io(recovery_hit=true)
        self.opc.open_entry_stream_at_offset(blocks.part, start_offset)
      } else if blocks.checkpoint_before(start_offset) is Some(point) {
        @archive.record_stream_io(recovery_hit=true)
        self.opc.open_entry_stream_at_point(blocks.part, point)
      } else {
        self.opc.open_entry_stream(blocks.part)
      }
      let prev_row = if first_idx > 0 {
        blocks.blocks[first_idx - 1].last_row
      } else {
        0
      }
      let fresh : SparseRangeAggState = {
        key: cache_key,
        window_version: blocks.window_version,
        stream,
        start_offset,
        end_offset,
        carry: b"",
        carry_at: 0,
        prev_row,
        sheet_depth: 0,
        overlays,
        overlay_idx: 0,
        acc: acc.clone(),
        work_units: setup_work,
        prereqs,
      }
      blocks.agg_scan = Some(fresh)
      fresh
    }
  }
  try {
    let mut stop = false
    while !stop {
      let chunk_start = state.stream.decoded_offset()
      let (chunk, done) = state.stream.pull()
      if chunk.length() > 0 {
        let chunk_cost = 1 + chunk.length() / 4096
        work.spend(amount=chunk_cost)
        state.work_units += chunk_cost
        if chunk_start < state.end_offset &&
          chunk_start + chunk.length().to_int64() > state.start_offset {
          let skip = if chunk_start < state.start_offset {
            (state.start_offset - chunk_start).to_int()
          } else {
            0
          }
          let take_end = (state.end_offset - chunk_start)
            .to_int()
            .min(chunk.length())
          if take_end > skip {
            let slice = if skip == 0 && take_end == chunk.length() {
              chunk
            } else {
              chunk[skip:take_end].to_owned()
            }
            if state.carry_at == 0 {
              state.carry = state.carry + slice
            } else if state.carry_at >= state.carry.length() {
              state.carry = slice
              state.carry_at = 0
            } else {
              state.carry = state.carry[state.carry_at:].to_owned() + slice
              state.carry_at = 0
            }
          }
        }
      }
      let mut cursor = state.carry_at
      while cursor < state.carry.length() {
        guard find_from(state.carry, b"<", cursor) is Some(lt) else {
          state.carry_at = state.carry.length()
          break
        }
        guard complete_markup_end(state.carry, lt) is Some(tag_close) else {
          state.carry_at = lt
          break
        }
        if starts_with(state.carry, lt, b"<!--") ||
          starts_with(state.carry, lt, b"<?") ||
          starts_with(state.carry, lt, b"<![CDATA[") {
          state.carry_at = tag_close
          cursor = tag_close
          continue
        }
        if starts_with(state.carry, lt, b"</") {
          if state.sheet_depth == 0 && is_sheet_data_end(state.carry, lt) {
            state.carry_at = tag_close
            stop = true
            break
          }
          if state.sheet_depth > 0 {
            state.sheet_depth -= 1
          }
          state.carry_at = tag_close
          cursor = tag_close
          continue
        }
        if state.sheet_depth == 0 &&
          is_row_start(state.carry, lt) &&
          (
            blocks.sml_prefixes.is_empty() ||
            is_sml_tag(state.carry, lt, tag_close, blocks.sml_prefixes)
          ) {
          guard row_element_end(state.carry, lt) is Some(re) else {
            state.carry_at = lt
            break
          }
          work.spend()
          state.work_units += 1
          let row_num = parse_row_number(state.carry, lt, state.prev_row)
          state.prev_row = row_num
          if row_num > range.bottom {
            state.carry_at = re
            stop = true
            break
          }
          if row_num >= range.top {
            let row_bytes = state.carry[lt:re].to_owned()
            let mut prev_col = 0
            if tag_end(row_bytes, 0) is Some(row_open_end) {
              let row_scope = scope_sml_prefixes(
                row_bytes,
                1,
                row_open_end,
                blocks.sml_prefixes,
              )
              let mut rc = row_open_end
              let mut depth = 0
              while rc < row_bytes.length() {
                guard find_from(row_bytes, b"<", rc) is Some(clt) else { break }
                guard complete_markup_end(row_bytes, clt) is Some(ctag_end) else {
                  break
                }
                if starts_with(row_bytes, clt, b"<!--") ||
                  starts_with(row_bytes, clt, b"<?") ||
                  starts_with(row_bytes, clt, b"<![CDATA[") {
                  rc = ctag_end
                  continue
                }
                if starts_with(row_bytes, clt, b"</") {
                  if depth == 0 {
                    break
                  }
                  depth -= 1
                  rc = ctag_end
                  continue
                }
                if depth == 0 && is_cell_start(row_bytes, clt) {
                  if !row_scope.is_empty() &&
                    !is_sml_tag(row_bytes, clt, ctag_end, row_scope) {
                    if !(ctag_end >= 2 && row_bytes[ctag_end - 2] == b'/') {
                      depth += 1
                    }
                    rc = ctag_end
                    continue
                  }
                  guard cell_element_end(row_bytes, clt) is Some(ce) else {
                    break
                  }
                  work.spend()
                  state.work_units += 1
                  let raw_cell = row_bytes[clt:ce].to_owned()
                  let col = parse_cell_column(raw_cell, prev_col)
                  prev_col = col
                  if col > range.right {
                    break
                  }
                  if col >= range.left {
                    state.flush_before(row_num, col, work)
                    if state.overlay_idx < state.overlays.length() &&
                      state.overlays[state.overlay_idx].0 == (row_num, col) {
                      let oval = state.overlays[state.overlay_idx].1
                      state.overlay_idx += 1
                      if oval is Some(v) {
                        state.work_units += state.acc.consume_range(v, work)
                      }
                    } else {
                      let (value, supported) = parse_xml_cell_calc_value(
                        raw_cell,
                        self.strings,
                        sml_prefixes=row_scope,
                      )
                      guard supported else {
                        @failure.reject(
                          "unsupported-formula", "Formula references an unsupported cell value",
                        )
                      }
                      state.work_units += state.acc.consume_range(value, work)
                    }
                  }
                  rc = ce
                  continue
                }
                if !(ctag_end >= 2 && row_bytes[ctag_end - 2] == b'/') {
                  depth += 1
                }
                rc = ctag_end
              }
            }
          }
          state.carry_at = re
          cursor = re
          continue
        }
        if !(tag_close >= 2 && state.carry[tag_close - 2] == b'/') {
          state.sheet_depth += 1
        }
        state.carry_at = tag_close
        cursor = tag_close
      }
      if done || state.stream.decoded_offset() >= state.end_offset {
        break
      }
    }
    state.flush_before(2147483647, 2147483647, work)
  } catch {
    @failure.Failure(code="source-range-required", ..) as err => {
      blocks.record_metrics()
      raise err
    }
    err => {
      blocks.agg_scan = None
      raise err
    }
  }
  blocks.agg_scan = None
  guard agg_cache_total_bytes(blocks.agg_cache) +
    128L +
    agg_prereqs_bytes(state.prereqs).to_int64() <=
    4194304L else {
    @failure.reject(
      "unsupported-formula", "Sparse aggregate cache budget exceeded",
    )
  }
  blocks.agg_cache[cache_key] = (
    state.acc.clone(),
    state.work_units,
    state.prereqs,
  )
  blocks.record_metrics()
  acc.copy_from(state.acc)
}

///|
priv struct SparseEvalCtx {
  session : Session
  audit : SparseAudit
  caller_key : (Int32, Address)
  overrides : Map[(Int32, Address), Value]
  work : FormulaWork
  eval_formula : ((Int32, Address)) -> Value? raise @failure.Failure
  restore_prereq : ((Int32, Address), Value, Int32) -> Unit raise @failure.Failure
  eval_log : Array[((Int32, Address), Value, Int32)]?
  point_work_spent : Array[Int32]
  mut call_counter : Int32
}

///|
fn sparse_eval_func(
  ctx : SparseEvalCtx,
  name : String,
  args : Array[Expression],
  depth : Int32,
) -> Value raise @failure.Failure {
  let sheet_index = ctx.caller_key.0
  match name {
    "SUM" | "AVERAGE" | "MIN" | "MAX" | "COUNT" | "COUNTA" | "PRODUCT" => {
      ctx.call_counter += 1
      let call_id = ctx.call_counter
      let acc = SparseAggAcc::new(name)
      for arg_idx, arg in args {
        match arg {
          Reference(sn, first, last) => {
            let target_sheet = referenced_sheet(
              ctx.session.sheets,
              sheet_index,
              sn,
            )
            match last {
              Some(last_ref) => {
                let range = first.range(last_ref)
                ctx.session.sparse_eval_range_agg(
                  ctx.audit,
                  ctx.caller_key,
                  arg_idx,
                  target_sheet,
                  range,
                  acc,
                  ctx.overrides,
                  ctx.work,
                  ctx.eval_formula,
                  call_id~,
                  restore_prereq=ctx.restore_prereq,
                  eval_log=ctx.eval_log,
                )
                if acc.err is Some(e) {
                  return e
                }
              }
              None => {
                let val = match
                  (ctx.eval_formula)((target_sheet, first.address)) {
                  Some(v) => v
                  None =>
                    ctx.session.sparse_read_point(
                      target_sheet,
                      first.address,
                      ctx.audit,
                      ctx.overrides,
                      ctx.work,
                      point_work_spent=Some(ctx.point_work_spent),
                    )
                }
                ignore(acc.consume_range(val, ctx.work))
              }
            }
          }
          _ =>
            ignore(
              acc.consume_scalar(
                sparse_eval_expr(ctx, arg, depth + 1),
                ctx.work,
              ),
            )
        }
      }
      acc.finish()
    }
    "IF" => {
      guard args.length() >= 2 && args.length() <= 3 else {
        @failure.reject("unsupported-formula", "Invalid IF arity")
      }
      let truthy = match
        logical_value(sparse_eval_expr(ctx, args[0], depth + 1)) {
        Boolean(b) => b
        Error(_) as err => return err
        _ => return Error("#VALUE!")
      }
      if truthy {
        sparse_eval_expr(ctx, args[1], depth + 1)
      } else if args.length() == 3 {
        sparse_eval_expr(ctx, args[2], depth + 1)
      } else {
        Boolean(false)
      }
    }
    "IFERROR" => {
      guard args.length() == 2 else {
        @failure.reject("unsupported-formula", "Invalid IFERROR arity")
      }
      let v = sparse_eval_expr(ctx, args[0], depth + 1)
      if v is Error(_) {
        sparse_eval_expr(ctx, args[1], depth + 1)
      } else {
        v
      }
    }
    "IFNA" => {
      guard args.length() == 2 else {
        @failure.reject("unsupported-formula", "Invalid IFNA arity")
      }
      let v = sparse_eval_expr(ctx, args[0], depth + 1)
      if v == Error("#N/A") {
        sparse_eval_expr(ctx, args[1], depth + 1)
      } else {
        v
      }
    }
    "ABS" =>
      if args.length() == 1 {
        match numeric_value(sparse_eval_expr(ctx, args[0], depth + 1)) {
          Number(n) => finite_result(n.abs())
          other => other
        }
      } else {
        @failure.reject("unsupported-formula", "Invalid ABS arity")
      }
    "INT" =>
      if args.length() == 1 {
        match numeric_value(sparse_eval_expr(ctx, args[0], depth + 1)) {
          Number(n) => finite_result(n.floor())
          other => other
        }
      } else {
        @failure.reject("unsupported-formula", "Invalid INT arity")
      }
    "ISBLANK" =>
      if args.length() == 1 {
        Boolean(sparse_eval_expr(ctx, args[0], depth + 1) == Blank)
      } else {
        @failure.reject("unsupported-formula", "Invalid ISBLANK arity")
      }
    "ISNUMBER" =>
      if args.length() == 1 {
        Boolean(sparse_eval_expr(ctx, args[0], depth + 1) is Number(_))
      } else {
        @failure.reject("unsupported-formula", "Invalid ISNUMBER arity")
      }
    "ISTEXT" =>
      if args.length() == 1 {
        Boolean(sparse_eval_expr(ctx, args[0], depth + 1) is Text(_))
      } else {
        @failure.reject("unsupported-formula", "Invalid ISTEXT arity")
      }
    _ =>
      @failure.reject(
        "unsupported-formula",
        "Sparse calculation does not support function: " + name,
      )
  }
}

///|
fn sparse_eval_expr(
  ctx : SparseEvalCtx,
  expr : Expression,
  depth : Int32,
) -> Value raise @failure.Failure {
  ctx.work.spend()
  guard depth <= 256 else {
    @failure.reject("limit-exceeded", "Formula dependency depth exceeded")
  }
  match expr {
    Constant(v) => v
    Reference(sheet_name, first, None) => {
      let target_sheet = referenced_sheet(
        ctx.session.sheets,
        ctx.caller_key.0,
        sheet_name,
      )
      match (ctx.eval_formula)((target_sheet, first.address)) {
        Some(v) => v
        None =>
          ctx.session.sparse_read_point(
            target_sheet,
            first.address,
            ctx.audit,
            ctx.overrides,
            ctx.work,
            point_work_spent=Some(ctx.point_work_spent),
          )
      }
    }
    Unary(op, arg) => {
      let v = sparse_eval_expr(ctx, arg, depth + 1)
      if v is Error(_) {
        return v
      }
      match numeric_value(v) {
        Number(n) =>
          match op {
            "+" => finite_result(n)
            "-" => finite_result(-n)
            "%" => finite_result(n / 100.0)
            _ =>
              @failure.reject(
                "unsupported-formula",
                "Unsupported unary op: " + op,
              )
          }
        other => other
      }
    }
    Binary(op, left, right) => {
      let lv = sparse_eval_expr(ctx, left, depth + 1)
      if lv is Error(_) {
        return lv
      }
      let rv = sparse_eval_expr(ctx, right, depth + 1)
      if rv is Error(_) {
        return rv
      }
      if op == "&" {
        let text = FormulaText::new()
        if !text.append(lv.display(), ctx.work) ||
          !text.append(rv.display(), ctx.work) {
          return Error("#VALUE!")
        }
        return Text(text.output.to_string())
      }
      if ["=", "<>", "<", "<=", ">", ">="].contains(op) {
        let cmp = comparable(lv, rv)
        return Boolean(
          match op {
            "=" => cmp == 0
            "<>" => cmp != 0
            "<" => cmp < 0
            "<=" => cmp <= 0
            ">" => cmp > 0
            _ => cmp >= 0
          },
        )
      }
      match (numeric_value(lv), numeric_value(rv)) {
        (Error(err), _) | (_, Error(err)) => Error(err)
        (Number(ln), Number(rn)) =>
          match op {
            "+" => finite_result(ln + rn)
            "-" => finite_result(ln - rn)
            "*" => finite_result(ln * rn)
            "/" =>
              if rn == 0.0 {
                Error("#DIV/0!")
              } else {
                finite_result(ln / rn)
              }
            "^" => formula_power(ln, rn)
            _ =>
              @failure.reject(
                "unsupported-formula",
                "Unsupported binary op: " + op,
              )
          }
        _ => Error("#VALUE!")
      }
    }
    Function(name, args) => sparse_eval_func(ctx, name, args, depth)
    _ =>
      @failure.reject(
        "unsupported-formula", "Sparse calculation does not support expression",
      )
  }
}

///|
fn Session::sparse_evaluate(
  self : Session,
  sheet_index : Int32,
  audit : SparseAudit,
  changed_coords : Array[(Int32, Int32)],
) -> Result[
  (Array[SparseCacheDelta], Map[Int32, Map[String, CellContent]]),
  String,
] raise @failure.Failure {
  let invalid = FormulaChanges::new(
    changed_coords.map(coord => {
      (
        sheet_index,
        { top: coord.0, bottom: coord.0, left: coord.1, right: coord.1, },
      )
    }),
  )
  let work = self.formula_work()
  if self.row_blocks is Some(blocks) &&
    blocks.part == self.sheets[sheet_index].id &&
    blocks.candidate_point_work > 0 {
    work.spend(amount=blocks.candidate_point_work)
  }
  // Collect all affected formulas across the sparse sheet and cross-sheet dependents.
  let formula_map : Map[(Int32, Address), SparseFormula] = Map([])
  for f in audit.formulas {
    formula_map[(sheet_index, f.address)] = f
  }
  for (sidx, f) in audit.cross_sheet_formulas {
    formula_map[(sidx, f.address)] = f
  }
  let affected : Set[(Int32, Address)] = Set([])
  let mut added = true
  while added {
    added = false
    for key, formula in formula_map {
      work.spend()
      if affected.contains(key) {
        continue
      }
      let hit = formula.dependencies.any(dep => {
        invalid.intersects(dep.sheet, dep.range, work)
      })
      if hit {
        affected.insert(key)
        invalid.add_cell(key.0, key.1.row, key.1.column)
        added = true
      }
    }
  }
  if affected.is_empty() {
    return Ok(([], Map([])))
  }
  let visited_deps : Set[(Int32, Address)] = Set([])
  let pending_deps : Array[(Int32, Address)] = []
  for key in affected {
    visited_deps.insert(key)
    pending_deps.push(key)
  }
  let seen_points : Set[(Int32, Int32)] = Set([])
  let wanted_points : Array[(Int32, Int32)] = []
  let mut dep_idx = 0
  while dep_idx < pending_deps.length() {
    let key = pending_deps[dep_idx]
    dep_idx += 1
    guard formula_map.get(key) is Some(formula) else { continue }
    for dep in formula.dependencies {
      work.spend()
      if dep.range.top == dep.range.bottom && dep.range.left == dep.range.right {
        let dep_addr : Address = { row: dep.range.top, column: dep.range.left, }
        let dep_key = (dep.sheet, dep_addr)
        if formula_map.contains(dep_key) {
          if !visited_deps.contains(dep_key) {
            visited_deps.insert(dep_key)
            pending_deps.push(dep_key)
          }
        } else if dep.sheet == sheet_index {
          let coord = (dep.range.top, dep.range.left)
          if !seen_points.contains(coord) {
            seen_points.insert(coord)
            wanted_points.push(coord)
          }
        }
      }
    }
  }
  self.prefetch_sparse_points(sheet_index, audit, wanted_points, work)
  let memo : Map[(Int32, Address), Value] = Map([])
  let prereq_memo : Map[(Int32, Address), Value] = Map([])
  let visiting : Set[(Int32, Address)] = Set([])
  let overrides : Map[(Int32, Address), Value] = Map([])
  let eval_log : Array[((Int32, Address), Value, Int32)] = []
  let point_work_spent : Array[Int32] = [0]
  fn eval_key(
    key : (Int32, Address),
    depth : Int32,
  ) -> Value? raise @failure.Failure {
    let entry_rem = work.remaining
    work.spend()
    guard depth <= 256 else {
      @failure.reject("limit-exceeded", "Formula dependency depth exceeded")
    }
    if memo.get(key) is Some(v) {
      return Some(v)
    }
    if prereq_memo.get(key) is Some(v) {
      return Some(v)
    }
    guard formula_map.get(key) is Some(formula) else { return None }
    guard !visiting.contains(key) else {
      @failure.reject("circular-reference", "Circular dependency detected")
    }
    visiting.insert(key)
    let log_start = eval_log.length()
    let pt_before = point_work_spent[0]
    let ctx : SparseEvalCtx = {
      session: self,
      audit,
      caller_key: key,
      overrides,
      work,
      eval_formula: k => eval_key(k, depth + 1),
      restore_prereq: (pkey, pval, pwork) => {
        if !memo.contains(pkey) && !prereq_memo.contains(pkey) {
          if pwork > 0 {
            work.spend(amount=pwork)
          }
          prereq_memo[pkey] = pval
          eval_log.push((pkey, pval, pwork))
          if affected.contains(pkey) {
            memo[pkey] = pval
            overrides[pkey] = pval
          }
        }
      },
      eval_log: Some(eval_log),
      point_work_spent,
      call_counter: 0,
    }
    let value = formula_result(sparse_eval_expr(ctx, formula.expression, depth))
    visiting.remove(key)
    let mut child_work = 0
    for i in log_start..<eval_log.length() {
      child_work += eval_log[i].2
    }
    let pt_delta = point_work_spent[0] - pt_before
    eval_log.push(
      (key, value, (entry_rem - work.remaining - child_work - pt_delta).max(0)),
    )
    prereq_memo[key] = value
    if affected.contains(key) {
      memo[key] = value
      overrides[key] = value
    }
    Some(value)
  }
  let result = try {
    for key in affected {
      ignore(eval_key(key, 0))
    }
    Ok(())
  } catch {
    @failure.Failure(
      code="unsupported-formula"
      | "circular-reference",
      message~,
      ..
    ) => Err(message)
    err => raise err
  }
  match result {
    Err(msg) => return Err(msg)
    Ok(_) => ()
  }
  let cache_deltas : Array[SparseCacheDelta] = []
  let other_updates : Map[Int32, Map[String, CellContent]] = Map([])
  for key, new_val in memo {
    let (sidx, addr) = key
    let sheet = self.sheets[sidx]
    let formula = formula_map[key]
    if sidx == sheet_index {
      let coord = (addr.row, addr.column)
      let before_cache = sheet.sparse_cache_edits.get(coord)
      cache_deltas.push({
        sheet_index: sidx,
        sheet_id: sheet.id,
        address: addr,
        before_cache,
        after_cache: Some(new_val),
      })
    } else {
      let target = other_updates.get_or_init(sidx, () => Map([]))
      target[addr.name()] = {
        value: new_val,
        formula: Some(formula.source),
        keep_shared: true,
      }
      cache_deltas.push({
        sheet_index: sidx,
        sheet_id: sheet.id,
        address: addr,
        before_cache: None,
        after_cache: None,
      })
    }
  }
  Ok((cache_deltas, other_updates))
}
