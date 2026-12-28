///|
test "pending_response emits ABI 20 pending envelope shape" {
  let raw = pending_response(7, @fonts.PostCommitView, 3, [
    {
      request_id: 11,
      operation_id: 7,
      source_key: "sk-1",
      file_id: "f-1",
      sfnt_key: Some("abc"),
      offset: None,
      length: None,
      stage: "face",
    },
  ])
  let parsed = @json.parse(raw)
  guard parsed
    is {
      "ok": false,
      "pending": {
        "operationId": 7,
        "commitPhase": "post-commit-view",
        "catalogEpoch": 3,
        "requests": [
          {
            "requestId": 11,
            "operationId": 7,
            "sourceKey": "sk-1",
            "fileId": "f-1",
            "stage": "face",
            ..
          },
        ],
        ..
      },
      ..
    } else {
    fail("Unexpected pending envelope: " + raw)
  }
}

///|
test "FontPullState preserves output on supply/cancel and never replays post-commit-view mutations" {
  let probe = @layout.TextProbe::new()
  defer probe.close()
  let pull = FontPullState::new()
  let output = OutputBytes::new()
  let slot = output.add(b"pending-bytes")

  // Queue a fake catalog request using a PreCommit capture.
  let pending_req : @fonts.FontResourceRequest = {
    request_id: 1,
    operation_id: 0,
    source_key: "sk",
    file_id: "f",
    sfnt_key: None,
    offset: None,
    length: None,
    stage: "face",
  }
  probe.pending_requests.push(pending_req)
  let raw_pending = pull.capture_pending(
    probe,
    { "operation": "editDocx" },
    abi_new_inputs(),
    committed=true,
    Some("{\"ok\":true,\"value\":{\"committed\":true}}"),
    () => output.clear(),
  )
  let parsed_pending = @json.parse(raw_pending)
  guard parsed_pending
    is {
      "ok": false,
      "pending": {
        "operationId": Number(op_num, ..),
        "commitPhase": "post-commit-view",
        "requests": [{ "requestId": Number(req_num, ..), .. }],
        ..
      },
      ..
    } else {
    fail("Expected post-commit-view pending envelope: " + raw_pending)
  }
  let op_id = op_num.to_int()
  let req_id = req_num.to_int()

  // supplyFontResource (unavailable) must NOT clear pending output slots.
  assert_true(preserves_output_on_font_control("supplyFontResource"))
  assert_true(preserves_output_on_font_control("cancelFontOperation"))
  ignore(
    pull.handle_control(
      probe,
      abi_new_inputs(),
      "supplyFontResource",
      {
        "operation": "supplyFontResource",
        "operationId": op_id,
        "requestId": req_id,
        "status": "unavailable",
        "reason": "transient-network",
      },
      () => (),
    ),
  )
  // Duplicate supply must fail.
  let mut dup_code = ""
  ignore(
    pull.handle_control(
      probe,
      abi_new_inputs(),
      "supplyFontResource",
      {
        "operation": "supplyFontResource",
        "operationId": op_id,
        "requestId": req_id,
        "status": "unavailable",
        "reason": "transient-network",
      },
      () => (),
    ),
  ) catch {
    @failure.Failure(code~, ..) => dup_code = code
  }
  assert_eq(dup_code, "pull-duplicate-supply")

  // Resuming post-commit-view must NOT invoke exec_pre_commit!
  let mut replayed = false
  let resumed = pull.resume_op(
    probe,
    { "operation": "resumeFontOperation", "operationId": op_id },
    () => output.clear(),
    (_req, _inputs) => {
      replayed = true
      ("{\"ok\":false}", false, false)
    },
    () => ("{\"ok\":true,\"value\":{\"view\":true}}", false),
  )
  assert_false(replayed)
  assert_eq(resumed, "{\"ok\":true,\"value\":{\"committed\":true}}")
  assert_eq(output.take(slot), Some(b"pending-bytes"))

  // cancelFontOperation must also preserve output slots.
  let slot2 = output.add(b"keep-on-cancel")
  probe.pending_requests.push(pending_req)
  let raw_cancel_pending = pull.capture_pending(
    probe,
    { "operation": "layout" },
    abi_new_inputs(),
    committed=false,
    None,
    () => (),
  )
  guard @json.parse(raw_cancel_pending)
    is {
      "ok": false,
      "pending": { "operationId": Number(op2_num, ..), .. },
      ..
    } else {
    fail("Expected second pending envelope")
  }
  ignore(
    pull.handle_control(
      probe,
      abi_new_inputs(),
      "cancelFontOperation",
      { "operation": "cancelFontOperation", "operationId": op2_num.to_int() },
      () => (),
    ),
  )
  assert_eq(output.take(slot2), Some(b"keep-on-cancel"))
}
