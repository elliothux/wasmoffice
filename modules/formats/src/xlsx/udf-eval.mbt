///|
priv struct UdfCellCallRecord {
  qualified_upper : String
  version : String
  is_volatile : Bool
  allow_persistent_cache : Bool
  cache_key : String
  deps_hash : String
}

///|
priv struct UdfEvalContext {
  registry : UdfRegistry
  policy : UdfCachePolicy
  session_id : String
  revision : Int32
  generation : Int32
  replay_active : Bool
  replay_by_call_id : Map[String, UdfResultValue]
  replay_by_cache_key : Map[String, UdfResultValue]
  value_cache : Map[String, UdfValueCacheEntry]
  resolved_calls : Map[String, (FormulaValue, UdfCellCallRecord)]
  round_calls : Array[UdfPendingCall]
  round_call_ids : Set[String]
  mut round_input_cells : Int32
  mut round_pending_bytes : Int64
  pending_cells : Set[(Int32, Address)]
  mut current_cell : (Int32, Address)
  mut current_dependencies : Array[Dependency]
  mut current_call_index : Int32
  mut current_deferred : Bool
  cell_records : Map[(Int32, Address), Array[UdfCellCallRecord]]
}

///|
priv struct PendingUdfCalculation {
  session_id : String
  revision : Int32
  generation : Int32
  round : Int32
  registry_epoch : Int32
  policy_epoch : Int32
  sheets : Array[Sheet]
  workbook : @xml.Document
  parts : Map[String, @xml.Document]
  created_parts : Map[String, @xml.Document]
  styles : Array[CellStyle]
  base_edits : Array[(String, @xml.Edit)]
  changed : Array[(Int32, Range)]
  selection : (String, Range)
  targets : Map[Int32, Array[String]]
  accept_warnings : Bool
  validate_values : Bool
  fit_default_columns : (Int32, Array[String])?
  preserve_selection : Bool
  cell_changes : Array[(Int32, Range)]?
  recalculate : Bool
  force : Bool
  reuse_graph : Bool
  calendar_date : (Int32, Int32, Int32)?
  calendar_time : Double
  replay_active : Bool
  replay_by_call_id : Map[String, UdfResultValue]
  replay_by_cache_key : Map[String, UdfResultValue]
  resolved_calls : Map[String, (FormulaValue, UdfCellCallRecord)]
  mut expected_calls : Map[String, UdfPendingCall]
}

///|
fn UdfEvalContext::new(
  session : Session,
  revision : Int32,
  generation : Int32,
  replay_active : Bool,
  replay_by_call_id : Map[String, UdfResultValue],
  replay_by_cache_key : Map[String, UdfResultValue],
  resolved_calls : Map[String, (FormulaValue, UdfCellCallRecord)],
) -> UdfEvalContext {
  {
    registry: session.udf.registry,
    policy: session.udf.policy,
    session_id: session.udf.session_id,
    revision,
    generation,
    replay_active,
    replay_by_call_id,
    replay_by_cache_key,
    value_cache: session.udf.value_cache,
    resolved_calls,
    round_calls: [],
    round_call_ids: Set([]),
    round_input_cells: 0,
    round_pending_bytes: 0L,
    pending_cells: Set([]),
    current_cell: (-1, { row: 1, column: 1, }),
    current_dependencies: [],
    current_call_index: 0,
    current_deferred: false,
    cell_records: Map([]),
  }
}

///|
fn UdfEvalContext::begin_cell(
  self : UdfEvalContext,
  key : (Int32, Address),
  dependencies : Array[Dependency],
) -> Unit {
  self.current_cell = key
  self.current_dependencies = dependencies
  self.current_call_index = 0
  self.current_deferred = false
  self.cell_records.remove(key)
}

///|
fn UdfEvalContext::record_cell_call(
  self : UdfEvalContext,
  key : (Int32, Address),
  record : UdfCellCallRecord,
) -> Unit {
  match self.cell_records.get(key) {
    Some(items) => items.push(record)
    None => self.cell_records[key] = [record]
  }
}

///|
fn UdfEvalContext::has_pending_dependency(
  self : UdfEvalContext,
  dependencies : Array[Dependency],
) -> Bool {
  if self.pending_cells.is_empty() {
    return false
  }
  for dep in dependencies {
    for pending in self.pending_cells {
      if pending.0 == dep.sheet && dep.range.contains(pending.1) {
        return true
      }
    }
  }
  false
}

///|
fn UdfEvalContext::is_deferred(work : FormulaWork) -> Bool {
  match work.names.scratch.udf_eval {
    Some(ctx) => ctx.current_deferred
    None => false
  }
}

///|
fn Expression::evaluate_udf_call(
  spec : UdfFunctionSpec,
  args : Array[Expression],
  context : FormulaContext,
  depth : Int32,
) -> FormulaValue raise @failure.Failure {
  let { sheets, sheet, values, work, } = context
  guard work.names.scratch.udf_eval is Some(eval) else {
    return Scalar(Error("#NAME?"))
  }
  if eval.current_deferred {
    return Scalar(Blank)
  }
  guard spec.arity_valid(args.length()) else { return Scalar(Error("#VALUE!")) }
  let budgets = eval.policy.budgets
  let evaluated_args : Array[UdfArg] = []
  let mut input_cells = 0
  for arg in args {
    let is_multi_ref = arg is Reference(_, first, Some(last)) &&
      first.address != last.address
    if is_multi_ref && !spec.acceptRanges {
      return Scalar(Error("#VALUE!"))
    }
    let val = arg.evaluate_value(context, depth + 1)
    if eval.current_deferred {
      return Scalar(Blank)
    }
    match val {
      Matrix(array) => {
        if !spec.acceptRanges {
          return Scalar(Error("#VALUE!"))
        }
        let count = array.cells.length()
        guard count <= budgets.maxInputCells - input_cells else {
          @failure.reject(
            "limit-exceeded", "UDF call exceeds maxInputCells budget",
          )
        }
        input_cells += count
        evaluated_args.push(MatrixArg(array.rows, array.columns, array.cells))
      }
      other => {
        let cell_val = other.cell()
        guard input_cells < budgets.maxInputCells else {
          @failure.reject(
            "limit-exceeded", "UDF call exceeds maxInputCells budget",
          )
        }
        input_cells += 1
        evaluated_args.push(ScalarArg(cell_val))
      }
    }
  }
  let call_index = eval.current_call_index
  eval.current_call_index += 1
  let origin_cell = eval.current_cell.1.name()
  let sheet_id = sheets[eval.current_cell.0].id
  let deps_hash = udf_deps_hash(sheets, values, eval.current_dependencies, work)
  let qualified = spec.qualified_upper()
  let cache_key = udf_cache_key(
    qualified,
    spec.version,
    evaluated_args,
    deps_hash,
    eval.policy,
  )
  let call_id = udf_call_id(
    eval.session_id,
    eval.revision,
    eval.generation,
    sheet_id,
    origin_cell,
    call_index,
    qualified,
    spec.version,
  )
  if eval.resolved_calls.get(call_id) is Some((resolved, record)) {
    eval.record_cell_call(eval.current_cell, record)
    return resolved
  }
  // Replay inputs resolve deterministically without ever scheduling external calls.
  let replay_hit = match eval.replay_by_call_id.get(call_id) {
    Some(r) => Some(r)
    None => eval.replay_by_cache_key.get(cache_key)
  }
  if replay_hit is Some(replayed) {
    ignore(udf_validate_result(replayed, budgets, return_kind=spec.returnKind))
    let value = udf_result_to_formula_value(replayed)
    let record : UdfCellCallRecord = {
      qualified_upper: qualified,
      version: spec.version,
      is_volatile: spec.is_volatile,
      allow_persistent_cache: spec.allowPersistentCache,
      cache_key,
      deps_hash,
    }
    eval.resolved_calls[call_id] = (value, record)
    eval.record_cell_call(eval.current_cell, record)
    return value
  }
  if !spec.is_volatile &&
    eval.value_cache.get(cache_key) is Some(cached) &&
    cached.qualified_upper == qualified &&
    cached.version == spec.version &&
    cached.deps_hash == deps_hash &&
    cached.model_config_hash == eval.policy.modelConfigHash &&
    cached.permission_scope == eval.policy.permissionScope {
    let record : UdfCellCallRecord = {
      qualified_upper: qualified,
      version: spec.version,
      is_volatile: spec.is_volatile,
      allow_persistent_cache: spec.allowPersistentCache,
      cache_key,
      deps_hash,
    }
    eval.resolved_calls[call_id] = (cached.result, record)
    eval.record_cell_call(eval.current_cell, record)
    return cached.result
  }
  if eval.replay_active {
    @failure.reject(
      "invalid-operation",
      "Missing UDF replay input for call " +
      call_id +
      "; external evaluation is disabled during replay",
    )
  }
  let _ = sheet
  if !eval.round_call_ids.contains(call_id) {
    guard eval.round_calls.length() < budgets.maxCallsPerRound else {
      @failure.reject(
        "limit-exceeded", "UDF round exceeds maxCallsPerRound budget",
      )
    }
    guard eval.round_input_cells + input_cells <= budgets.maxInputCells else {
      @failure.reject(
        "limit-exceeded", "UDF round exceeds maxInputCells budget",
      )
    }
    let pending_call : UdfPendingCall = {
      call_id,
      ns: spec.ns,
      name: spec.name,
      qualified_upper: qualified,
      version: spec.version,
      origin_cell,
      sheet_id,
      args: evaluated_args,
      is_volatile: spec.is_volatile,
      allow_persistent_cache: spec.allowPersistentCache,
      return_kind: spec.returnKind,
      cache_key,
      deps_hash,
    }
    let byte_size = udf_pending_call_bytes(pending_call)
    let next_bytes = eval.round_pending_bytes + byte_size.to_int64()
    guard next_bytes <= budgets.maxPendingBytes.to_int64() else {
      @failure.reject(
        "limit-exceeded", "UDF pending calls exceed maxPendingBytes budget",
      )
    }
    eval.round_input_cells += input_cells
    eval.round_pending_bytes = next_bytes
    eval.round_call_ids.insert(call_id)
    eval.round_calls.push(pending_call)
  }
  eval.current_deferred = true
  Scalar(Blank)
}

///|
fn Session::udf_record_completed_caches(
  self : Session,
  sheets : Array[Sheet],
  calculation : Calculation,
  eval : UdfEvalContext,
) -> Unit raise @failure.Failure {
  for (sheet_idx, address), records in eval.cell_records {
    let sheet = sheets[sheet_idx]
    let formula_source = sheet.cells
      .get(address.name())
      .bind(c => c.formula)
      .unwrap_or("")
    let mut any_volatile = false
    let mut all_persist = true
    let funcs : Array[(String, String, Bool, Bool)] = []
    let mut deps_hash = ""
    for record in records {
      if record.is_volatile {
        any_volatile = true
      }
      if !record.allow_persistent_cache {
        all_persist = false
      }
      deps_hash = record.deps_hash
      let tuple = (
        record.qualified_upper,
        record.version,
        record.is_volatile,
        record.allow_persistent_cache,
      )
      if !funcs.contains(tuple) {
        funcs.push(tuple)
      }
    }
    let top_value = calculation.values
      .get((sheet_idx, address))
      .unwrap_or(Blank)
    self.udf.cell_cache[(sheet.id, address)] = {
      formula_source,
      deps_hash,
      model_config_hash: self.udf.policy.modelConfigHash,
      permission_scope: self.udf.policy.permissionScope,
      functions: funcs,
      is_volatile: any_volatile,
      allow_persistent_cache: all_persist,
      top_value,
      uncalculated: false,
    }
  }
  for _, (value, record) in eval.resolved_calls {
    // Only cache non-volatile results by content hash after commit succeeds.
    if !record.is_volatile {
      self.udf.value_cache[record.cache_key] = {
        qualified_upper: record.qualified_upper,
        version: record.version,
        deps_hash: record.deps_hash,
        model_config_hash: self.udf.policy.modelConfigHash,
        permission_scope: self.udf.policy.permissionScope,
        result: value,
      }
    }
  }
}

///|
fn udf_required_json(pending : PendingUdfCalculation) -> Json {
  let keys = pending.expected_calls.keys().to_array()
  keys.sort()
  let calls : Array[Json] = []
  for key in keys {
    calls.push(pending.expected_calls[key].to_wire_json())
  }
  {
    "status": "udf-required",
    "sessionId": pending.session_id,
    "revision": pending.revision,
    "generation": pending.generation,
    "round": pending.round,
    "calls": Json::array(calls),
  }
}

///|
fn Session::udf_run_calculation(
  self : Session,
  pending : PendingUdfCalculation,
) -> (Calculation?, UdfEvalContext) raise @failure.Failure {
  let eval = UdfEvalContext::new(
    self,
    pending.revision,
    pending.generation,
    pending.replay_active,
    pending.replay_by_call_id,
    pending.replay_by_cache_key,
    pending.resolved_calls,
  )
  let saved_date = self.calendar_date
  let saved_time = self.calendar_time
  self.calendar_date = pending.calendar_date
  self.calendar_time = pending.calendar_time
  defer {
    self.calendar_date = saved_date
    self.calendar_time = saved_time
  }
  let calculation = self.calculate(
    pending.sheets,
    self.calculation,
    pending.changed,
    pending.workbook,
    parts=pending.parts,
    force=pending.force,
    reuse_graph=pending.reuse_graph,
    udf_eval=Some(eval),
  )
  if !eval.round_calls.is_empty() {
    let expected : Map[String, UdfPendingCall] = Map([])
    for call in eval.round_calls {
      expected[call.call_id] = call
    }
    pending.expected_calls = expected
    (None, eval)
  } else {
    (Some(calculation), eval)
  }
}

///|
fn Session::udf_execute_or_suspend(
  self : Session,
  pending : PendingUdfCalculation,
  return_status_ok~ : Bool = false,
) -> Json raise @failure.Failure {
  let (result, eval) = self.udf_run_calculation(pending)
  guard result is Some(calculation) else {
    let suspended = if return_status_ok {
      { ..pending, round: pending.round + 1, }
    } else {
      pending
    }
    self.udf.pending = Some(suspended)
    return udf_required_json(suspended)
  }
  // All rounds finished: validate, compute cache edits, record caches, and commit atomically.
  let sheets = pending.sheets.copy()
  let saved_date = self.calendar_date
  let saved_time = self.calendar_time
  self.calendar_date = pending.calendar_date
  self.calendar_time = pending.calendar_time
  defer {
    self.calendar_date = saved_date
    self.calendar_time = saved_time
  }
  if pending.validate_values {
    self.validate_inputs(
      sheets,
      calculation,
      pending.targets,
      pending.accept_warnings,
    )
  }
  let edits = pending.base_edits.copy()
  edits.append(
    self.cache_edits(sheets, calculation, style_count=pending.styles.length()),
  )
  self.commit(
    sheets,
    pending.workbook,
    calculation,
    edits,
    pending.selection,
    parts=pending.parts,
    created_parts=pending.created_parts,
    fit_default_columns=pending.fit_default_columns,
    preserve_selection=pending.preserve_selection,
    recalculate=pending.recalculate,
    cell_changes=pending.cell_changes,
  )
  self.udf_record_completed_caches(sheets, calculation, eval)
  self.udf.pending = None
  let query = self.query()
  if return_status_ok {
    {
      "status": "ok",
      "sessionId": pending.session_id,
      "revision": self.revision,
      "generation": pending.generation,
      "round": pending.round,
      "query": query,
    }
  } else {
    query
  }
}

///|
/// Resume a suspended UDF calculation after validating session, revision, generation, and full result set.
pub fn Session::resume_udf_calculation(
  self : Session,
  revision : Int32,
  generation : Int32,
  results : Array[UdfCallResultEntry],
  session_id~ : String? = None,
  replay_udf_inputs~ : Array[UdfReplayEntry]? = None,
) -> Json raise @failure.Failure {
  self.check()
  guard self.udf.pending is Some(pending) else {
    @failure.reject("invalid-operation", "No suspended UDF calculation")
  }
  if session_id is Some(id) {
    guard id == pending.session_id else {
      @failure.reject("revision-conflict", "UDF calculation session mismatch")
    }
  }
  guard revision == pending.revision && revision == self.revision else {
    @failure.reject("revision-conflict", "UDF calculation revision is stale")
  }
  guard generation == pending.generation else {
    @failure.reject("revision-conflict", "UDF calculation generation is stale")
  }
  guard self.udf.registry_epoch == pending.registry_epoch &&
    self.udf.policy_epoch == pending.policy_epoch else {
    @failure.reject(
      "revision-conflict", "UDF registry or cache policy changed while suspended",
    )
  }
  let budgets = self.udf.policy.budgets
  guard results.length() <= budgets.maxCallsPerRound else {
    @failure.reject(
      "limit-exceeded", "UDF resume batch exceeds maxCallsPerRound budget",
    )
  }
  let seen : Set[String] = Set([])
  let validated : Array[(UdfPendingCall, FormulaValue, UdfCellCallRecord)] = []
  let mut total_bytes = 0L
  for item in results {
    guard !seen.contains(item.callId) else {
      @failure.reject(
        "invalid-operation",
        "Duplicate UDF callId in resume batch: " + item.callId,
      )
    }
    guard pending.expected_calls.get(item.callId) is Some(expected) else {
      @failure.reject(
        "invalid-operation",
        "Unknown UDF callId in resume batch: " + item.callId,
      )
    }
    let (_, bytes) = udf_validate_result(
      item.result,
      budgets,
      return_kind=expected.return_kind,
    )
    total_bytes += bytes
    guard total_bytes <= budgets.maxPendingBytes.to_int64() else {
      @failure.reject(
        "limit-exceeded", "UDF resume results exceed maxPendingBytes budget",
      )
    }
    seen.insert(item.callId)
    let value = udf_result_to_formula_value(item.result)
    let record : UdfCellCallRecord = {
      qualified_upper: expected.qualified_upper,
      version: expected.version,
      is_volatile: expected.is_volatile,
      allow_persistent_cache: expected.allow_persistent_cache,
      cache_key: expected.cache_key,
      deps_hash: expected.deps_hash,
    }
    validated.push((expected, value, record))
  }
  for call_id in pending.expected_calls.keys() {
    guard seen.contains(call_id) else {
      @failure.reject(
        "invalid-operation",
        "Missing UDF result for callId: " + call_id,
      )
    }
  }
  guard pending.round < UdfMaxRounds else {
    @failure.reject(
      "limit-exceeded", "UDF calculation exceeded maximum topological rounds",
    )
  }
  let (has_extra_replay, extra_by_call, extra_by_key) = udf_build_replay_maps(
    replay_udf_inputs, budgets,
  )
  let next_resolved = pending.resolved_calls.copy()
  for (expected, value, record) in validated {
    next_resolved[expected.call_id] = (value, record)
  }
  let merged_by_call = pending.replay_by_call_id.copy()
  let merged_by_key = pending.replay_by_cache_key.copy()
  for k, v in extra_by_call {
    merged_by_call[k] = v
  }
  for k, v in extra_by_key {
    merged_by_key[k] = v
  }
  let next_pending : PendingUdfCalculation = {
    ..pending,
    round: pending.round,
    replay_active: pending.replay_active || has_extra_replay,
    replay_by_call_id: merged_by_call,
    replay_by_cache_key: merged_by_key,
    resolved_calls: next_resolved,
    expected_calls: Map([]),
    sheets: pending.sheets.copy(),
  }
  self.udf_execute_or_suspend(next_pending, return_status_ok=true)
}

///|
/// Discard a suspended UDF calculation cleanly without mutating committed cells or undo history.
pub fn Session::cancel_udf_calculation(
  self : Session,
  revision : Int32,
  generation : Int32,
  session_id~ : String? = None,
) -> Json raise @failure.Failure {
  self.check()
  guard self.udf.pending is Some(pending) else {
    @failure.reject("invalid-operation", "No suspended UDF calculation")
  }
  if session_id is Some(id) {
    guard id == pending.session_id else {
      @failure.reject("revision-conflict", "UDF calculation session mismatch")
    }
  }
  guard revision == pending.revision && revision == self.revision else {
    @failure.reject("revision-conflict", "UDF calculation revision is stale")
  }
  guard generation == pending.generation else {
    @failure.reject("revision-conflict", "UDF calculation generation is stale")
  }
  self.udf.pending = None
  { "cancelled": true, "revision": self.revision, "generation": generation }
}
