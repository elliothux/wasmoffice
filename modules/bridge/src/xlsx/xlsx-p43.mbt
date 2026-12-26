///|
fn xlsx_udf_result_value(
  input : @proto.XlsxUdfResultInput,
) -> @model.UdfResultValue raise @failure.Failure {
  match input.kind {
    "scalar" => {
      guard input.value is Some(raw) && input.rows is None else {
        @failure.reject(
          "invalid-operation", "Scalar UDF result requires value and omits rows",
        )
      }
      let decoded : CellValueRequest = @common.request(raw)
      @model.ScalarResult(decoded.value)
    }
    "matrix" => {
      guard input.rows is Some(raw_rows) && input.value is None else {
        @failure.reject(
          "invalid-operation", "Matrix UDF result requires rows and omits value",
        )
      }
      let rows : Array[Array[@model.Value]] = []
      for raw_row in raw_rows {
        let row : Array[@model.Value] = []
        for raw_cell in raw_row {
          let decoded : CellValueRequest = @common.request(raw_cell)
          row.push(decoded.value)
        }
        rows.push(row)
      }
      @model.MatrixResult(rows)
    }
    _ =>
      @failure.reject(
        "invalid-operation", "UDF result kind must be scalar or matrix",
      )
  }
}

///|
fn xlsx_udf_replay_entries(
  inputs : Array[@proto.XlsxUdfReplayInput]?,
) -> Array[@model.UdfReplayEntry]? raise @failure.Failure {
  guard inputs is Some(items) else { return None }
  let out : Array[@model.UdfReplayEntry] = []
  for item in items {
    out.push({
      callId: item.callId,
      cacheKey: item.cacheKey,
      result: xlsx_udf_result_value(item.result),
    })
  }
  Some(out)
}

///|
fn xlsx_udf_function_spec(
  input : @proto.XlsxUdfFunctionInput,
) -> @model.UdfFunctionSpec raise @failure.Failure {
  let params : Array[@model.UdfParamSpec] = []
  if input.params is Some(raw_params) {
    for p in raw_params {
      params.push({
        name: p.name,
        description: p.description.unwrap_or(""),
        optional: p.optional.unwrap_or(false),
        acceptRange: p.acceptRange.unwrap_or(false),
      })
    }
  }
  {
    format: input.format.unwrap_or("xlsx"),
    ns: input.ns,
    name: input.name,
    version: input.version,
    minArgs: input.minArgs.value,
    maxArgs: input.maxArgs.value,
    variadic: input.variadic.unwrap_or(false),
    acceptRanges: input.acceptRanges.unwrap_or(false),
    returnKind: @model.UdfReturnKind::parse(input.returnKind),
    is_volatile: input.is_volatile.unwrap_or(false),
    allowPersistentCache: input.allowPersistentCache.unwrap_or(false),
    hasImplementation: input.hasImplementation.unwrap_or(true),
    description: input.description.unwrap_or(""),
    params,
  }
}

///|
let p43_handlers : Map[
  String,
  (Context, @model.Session, Json) -> Json raise @failure.Failure,
] = {
  "registerXlsxFunctions": (_context, session, input) => {
    let command : @proto.RegisterXlsxFunctionsRequest = @common.request(input)
    let specs : Array[@model.UdfFunctionSpec] = []
    for fn_input in command.functions {
      specs.push(xlsx_udf_function_spec(fn_input))
    }
    session.register_functions(
      specs,
      revision=command.revision.map(v => v.value),
    )
  },
  "unregisterXlsxFunctions": (_context, session, input) => {
    let command : @proto.UnregisterXlsxFunctionsRequest = @common.request(input)
    session.unregister_functions(
      ns=command.ns,
      names=command.names,
      all=command.all.unwrap_or(false),
      revision=command.revision.map(v => v.value),
    )
  },
  "listXlsxFunctions": (_context, session, input) => {
    let command : @proto.ListXlsxFunctionsRequest = @common.request(input)
    session.list_functions(
      ns=command.ns,
      revision=command.revision.map(v => v.value),
    )
  },
  "setXlsxUdfCachePolicy": (_context, session, input) => {
    let command : @proto.SetXlsxUdfCachePolicyRequest = @common.request(input)
    let budgets : @model.UdfBudgets? = command.budgets.map(b => {
      let defaults = @model.UdfBudgets::default()
      {
        maxFunctions: b.maxFunctions
        .map(v => v.value)
        .unwrap_or(defaults.maxFunctions),
        maxCallsPerRound: b.maxCallsPerRound
        .map(v => v.value)
        .unwrap_or(defaults.maxCallsPerRound),
        maxInputCells: b.maxInputCells
        .map(v => v.value)
        .unwrap_or(defaults.maxInputCells),
        maxResultMatrixCells: b.maxResultMatrixCells
        .map(v => v.value)
        .unwrap_or(defaults.maxResultMatrixCells),
        maxPendingBytes: b.maxPendingBytes
        .map(v => v.value)
        .unwrap_or(defaults.maxPendingBytes),
      }
    })
    session.set_udf_cache_policy(
      allow_persistent_cache=command.allowPersistentCache,
      model_config_hash=command.modelConfigHash,
      permission_scope=command.permissionScope,
      budgets~,
      revision=command.revision.map(v => v.value),
    )
  },
  "resumeXlsxUdfCalculation": (_context, session, input) => {
    let command : @proto.ResumeXlsxUdfCalculationRequest = @common.request(
      input,
    )
    let results : Array[@model.UdfCallResultEntry] = []
    for item in command.results {
      results.push({
        callId: item.callId,
        result: xlsx_udf_result_value(item.result),
      })
    }
    session.resume_udf_calculation(
      command.revision.value,
      command.generation.value,
      results,
      session_id=command.sessionId,
      replay_udf_inputs=xlsx_udf_replay_entries(command.replayUdfInputs),
    )
  },
  "cancelXlsxUdfCalculation": (_context, session, input) => {
    let command : @proto.CancelXlsxUdfCalculationRequest = @common.request(
      input,
    )
    session.cancel_udf_calculation(
      command.revision.value,
      command.generation.value,
      session_id=command.sessionId,
    )
  },
}
