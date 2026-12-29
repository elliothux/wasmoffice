///|
/// Return true when a serialized bridge error represents a retryable host
/// suspension (`source-range-required` or `pdf-work-pending`) rather than a
/// terminal operation result.
pub fn is_retryable_host_suspension(wire : String) -> Bool {
  let json = @json.parse(wire) catch { _ => return false }
  match json {
    { "ok": false, "error": { "code": String(code), .. }, .. } =>
      code == "source-range-required" || code == "pdf-work-pending"
    _ => false
  }
}

///|
/// Shared P55 font control handler and Pull transaction state machine.
pub fn is_font_control_op(operation : String) -> Bool {
  operation == "setFontCatalog" ||
  operation == "setFontPolicy" ||
  operation == "getFontSnapshot" ||
  operation == "supplyFontResource" ||
  operation == "resumeFontOperation" ||
  operation == "cancelFontOperation"
}

///|
/// Control operations that must not clear pending output slots on entry.
pub fn preserves_output_on_font_control(operation : String) -> Bool {
  operation == "setFontCatalog" ||
  operation == "setFontPolicy" ||
  operation == "getFontSnapshot" ||
  operation == "supplyFontResource" ||
  operation == "cancelFontOperation"
}

///|
fn clone_inputs(inputs : InputBytes) -> InputBytes {
  let copied = abi_new_inputs()
  for part in inputs.parts {
    copied.parts.push(part)
  }
  copied.length = inputs.length
  copied
}

///|
fn clear_inputs(inputs : InputBytes) -> Unit {
  inputs.parts.clear()
  inputs.length = 0
}

///|
fn specs_from_requests(
  requests : Array[@fonts.FontResourceRequest],
) -> Array[@fonts.ResourceSpec] {
  requests.map(req => {
    source_key: req.source_key,
    file_id: req.file_id,
    sfnt_key: req.sfnt_key,
    offset: req.offset,
    length: req.length,
    stage: req.stage,
  })
}

///|
fn spec_map_from_requests(
  requests : Array[@fonts.FontResourceRequest],
) -> Map[Int32, @fonts.ResourceSpec] {
  let out : Map[Int32, @fonts.ResourceSpec] = Map([])
  for req in requests {
    out[req.request_id] = {
      source_key: req.source_key,
      file_id: req.file_id,
      sfnt_key: req.sfnt_key,
      offset: req.offset,
      length: req.length,
      stage: req.stage,
    }
  }
  out
}

///|
priv struct PendingFontOperation {
  operation_id : Int32
  request : Json
  mut commit_phase : @fonts.CommitPhase
  mut committed_response : String?
  mut request_specs : Map[Int32, @fonts.ResourceSpec]
  inputs : InputBytes
}

///|
/// Per-context Pull transaction state keeping at most one suspended operation.
struct FontPullState {
  mut pending : PendingFontOperation?
}

///|
pub fn FontPullState::new() -> FontPullState {
  { pending: None, }
}

///|
pub fn FontPullState::clear_pending(
  self : FontPullState,
  probe : @layout.TextProbe,
) -> Unit {
  if self.pending is Some(op) {
    probe.pull.cancel(op.operation_id, registry=Some(probe.registry))
    clear_inputs(op.inputs)
    self.pending = None
  }
}

///|
pub fn FontPullState::close(
  self : FontPullState,
  probe : @layout.TextProbe,
) -> Unit {
  self.clear_pending(probe)
  probe.clear_pending_requests()
}

///|
/// Execute non-resume font control operations without clearing pending output slots.
pub fn FontPullState::handle_control(
  self : FontPullState,
  probe : @layout.TextProbe,
  inputs : InputBytes,
  operation : String,
  input : Json,
  on_font_changed : () -> Unit,
) -> Json raise @failure.Failure {
  match operation {
    "setFontCatalog" => {
      let req : SetFontCatalogRequest = request(input)
      let (source_key, catalog_epoch, file_count, face_count) = probe.register_manifest(
        req.sourceKey,
        req.kind,
        req.trust,
        req.manifestJson,
      )
      on_font_changed()
      {
        "sourceKey": source_key,
        "catalogEpoch": catalog_epoch,
        "fileCount": file_count,
        "faceCount": face_count,
      }
    }
    "setFontPolicy" => {
      let _ : SetFontPolicyRequest = request(input)
      probe.set_policy(input.stringify())
      on_font_changed()
      probe.font_snapshot_json()
    }
    "getFontSnapshot" => probe.font_snapshot_json()
    "supplyFontResource" => {
      let req : SupplyFontResourceRequest = request(input)
      let op_id = req.operationId.value
      let req_id = req.requestId.value
      guard self.pending is Some(op) && op.operation_id == op_id else {
        @failure.reject("pull-op-closed", "Pull operation is not active")
      }
      guard op.request_specs.get(req_id) is Some(spec) else {
        if !probe.pull.has_pending_request(op_id, req_id) {
          @failure.reject(
            "pull-duplicate-supply", "Request ID is not pending or was already consumed",
          )
        }
        @failure.reject("pull-unknown-request", "Request ID is not pending")
      }
      let payload : Bytes? = match req.bytes {
        Some(slot) =>
          Some(inputs.read(slot.slot, probe.budget.max_single_file_bytes))
        None => None
      }
      let reason = req.reason.unwrap_or("")
      match
        probe.supply_font_resource(
          op_id,
          req_id,
          spec.source_key,
          spec.file_id,
          req.status,
          bytes=payload,
          reason~,
        ) {
        Ok(_) => {
          op.request_specs.remove(req_id)
          if req.status == "supplied" {
            on_font_changed()
          }
          {
            "acknowledged": true,
            "operationId": op_id,
            "requestId": req_id,
            "pendingRequests": probe.pull.pending_count(op_id),
          }
        }
        Err((code, message)) => @failure.reject(code, message)
      }
    }
    "cancelFontOperation" => {
      let req : FontOperationRequest = request(input)
      let op_id = req.operationId.value
      probe.cancel_font_operation(op_id)
      if self.pending is Some(op) && op.operation_id == op_id {
        clear_inputs(op.inputs)
        self.pending = None
      }
      { "cancelled": true, "operationId": op_id }
    }
    _ => @failure.reject("invalid-operation", "Unknown font control operation")
  }
}

///|
/// Capture pending font resource requests emitted by a business operation.
pub fn FontPullState::capture_pending(
  self : FontPullState,
  probe : @layout.TextProbe,
  request_json : Json,
  inputs : InputBytes,
  committed~ : Bool,
  committed_response : String?,
  clear_output : () -> Unit,
) -> String {
  let raw_requests = probe.take_pending_requests()
  if raw_requests.is_empty() {
    return committed_response.unwrap_or("{\"ok\":true,\"value\":null}")
  }
  self.clear_pending(probe)
  let commit_phase : @fonts.CommitPhase = if committed {
    PostCommitView
  } else {
    PreCommit
  }
  let specs = specs_from_requests(raw_requests)
  let (_, state) = probe.pull.begin(
    probe.session_generation(),
    probe.catalog_epoch(),
    commit_phase,
    specs,
  )
  match state {
    Complete => committed_response.unwrap_or("{\"ok\":true,\"value\":null}")
    Error(code~, message~) => {
      if !committed {
        clear_output()
      }
      response(() => @failure.reject(code, message))
    }
    Pending(operation_id~, commit_phase~, requests~) => {
      if !committed {
        clear_output()
      }
      self.pending = Some({
        operation_id,
        request: request_json,
        commit_phase,
        committed_response,
        request_specs: spec_map_from_requests(requests),
        inputs: clone_inputs(inputs),
      })
      pending_response(
        operation_id,
        commit_phase,
        probe.catalog_epoch(),
        requests,
      )
    }
  }
}

///|
/// Resume a suspended Pull operation without re-executing committed mutations.
pub fn FontPullState::resume_op(
  self : FontPullState,
  probe : @layout.TextProbe,
  input : Json,
  clear_output : () -> Unit,
  exec_pre_commit : (Json, InputBytes) -> (String, Bool, Bool),
  exec_post_commit_view : () -> (String, Bool),
) -> String {
  let req : FontOperationRequest = request(input) catch {
    @failure.Failure(..) as error => return response(() => raise error)
  }
  let op_id = req.operationId.value
  guard self.pending is Some(op) && op.operation_id == op_id else {
    return response(() => {
      @failure.reject("pull-op-closed", "Pull operation is not active")
    })
  }
  if !op.request_specs.is_empty() || probe.pull.pending_count(op_id) > 0 {
    return response(() => {
      @failure.reject(
        "pull-pending-outstanding", "Cannot resume while font resource requests remain pending",
      )
    })
  }
  match op.commit_phase {
    PostCommitView => {
      if op.committed_response is Some(saved) {
        probe.pull.complete(op_id, registry=Some(probe.registry))
        clear_inputs(op.inputs)
        self.pending = None
        return saved
      }
      clear_output()
      probe.clear_pending_requests()
      let (wire, is_error) = exec_post_commit_view()
      let raw_next = probe.take_pending_requests()
      if !raw_next.is_empty() {
        let state = probe.pull.advance(
          op_id,
          specs_from_requests(raw_next),
          registry=Some(probe.registry),
        )
        return match state {
          Pending(operation_id~, commit_phase~, requests~) => {
            op.request_specs = spec_map_from_requests(requests)
            if !is_error {
              op.committed_response = Some(wire)
            }
            pending_response(
              operation_id,
              commit_phase,
              probe.catalog_epoch(),
              requests,
            )
          }
          Error(code~, message~) => {
            clear_inputs(op.inputs)
            self.pending = None
            response(() => @failure.reject(code, message))
          }
          Complete => {
            clear_inputs(op.inputs)
            self.pending = None
            wire
          }
        }
      }
      if is_retryable_host_suspension(wire) {
        return wire
      }
      probe.pull.complete(op_id, registry=Some(probe.registry))
      clear_inputs(op.inputs)
      self.pending = None
      wire
    }
    PreCommit => {
      clear_output()
      probe.clear_pending_requests()
      let (wire, committed, missing_font_err) = exec_pre_commit(
        op.request,
        op.inputs,
      )
      let raw_next = probe.take_pending_requests()
      if !raw_next.is_empty() {
        let state = probe.pull.advance(
          op_id,
          specs_from_requests(raw_next),
          registry=Some(probe.registry),
        )
        return match state {
          Pending(operation_id~, commit_phase~, requests~) => {
            ignore(commit_phase)
            let next_phase : @fonts.CommitPhase = if committed {
              PostCommitView
            } else {
              PreCommit
            }
            op.commit_phase = next_phase
            op.request_specs = spec_map_from_requests(requests)
            op.committed_response = if committed && !missing_font_err {
              Some(wire)
            } else {
              None
            }
            if !committed {
              clear_output()
            }
            pending_response(
              operation_id,
              next_phase,
              probe.catalog_epoch(),
              requests,
            )
          }
          Error(code~, message~) => {
            clear_inputs(op.inputs)
            self.pending = None
            if !committed {
              clear_output()
            }
            response(() => @failure.reject(code, message))
          }
          Complete => {
            clear_inputs(op.inputs)
            self.pending = None
            wire
          }
        }
      }
      if is_retryable_host_suspension(wire) {
        return wire
      }
      probe.pull.complete(op_id, registry=Some(probe.registry))
      clear_inputs(op.inputs)
      self.pending = None
      wire
    }
  }
}
