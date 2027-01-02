///|
/// White-box wire dispatcher tests for P0-01, P0-02, and P0-04 on `PdfSlot`.

///|
fn wire_minimal_redaction_pdf() -> Bytes {
  let content = "BT /F1 12 Tf 72 720 Td (KEEP_WIRE) Tj 0 -20 Td (SECRET_WIRE) Tj ET"
  let objs : Array[(Int32, String)] = [
    (1, "<< /Type /Catalog /Pages 2 0 R >>"),
    (
      2, "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 612 792] /Resources << /Font << /F1 << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >> >> >> >>",
    ),
    (3, "<< /Type /Page /Parent 2 0 R /Contents 4 0 R >>"),
    (4, "<< /Length \{content.length()} >>\nstream\n\{content}\nendstream"),
  ]
  let buf : Array[Byte] = []
  let push_s = (s : String) => {
    for i in 0..<s.length() {
      buf.push(s.code_unit_at(i).to_int().to_byte())
    }
  }
  push_s("%PDF-1.7\n")
  let offsets : Array[Int32] = []
  for pair in objs {
    offsets.push(buf.length())
    push_s("\{pair.0} 0 obj\n\{pair.1}\nendobj\n")
  }
  let xref_off = buf.length()
  push_s("xref\n0 \{objs.length() + 1}\n0000000000 65535 f \n")
  for off in offsets {
    let s = off.to_string()
    let pad = "0".repeat(10 - s.length())
    push_s("\{pad}\{s} 00000 n \n")
  }
  push_s(
    "trailer\n<< /Size \{objs.length() + 1} /Root 1 0 R >>\nstartxref\n\{xref_off}\n%%EOF\n",
  )
  Bytes::from_array(buf[:])
}

///|
fn dispatch_json(
  slot : PdfSlot,
  raw : String,
  inputs : @common.InputList,
  cancels : @common.CancelRegistry,
) -> Map[String, Json] {
  let (cmd, obj) = match @common.parse_command_request(raw) {
    Ok(pair) => pair
    Err(msg) => abort("invalid test request: \{msg}")
  }
  let resp = slot.dispatch(cmd, obj, inputs, cancels)
  let parsed = @json.parse(resp) catch {
    e => abort("invalid response json: \{e}")
  }
  guard parsed is Object(m) else { abort("response root not object") }
  m
}

///|
fn expect_ok_obj(resp : Map[String, Json]) -> Map[String, Json] {
  guard resp.get("ok") is Some(True) else {
    abort("expected ok: \{Json::object(resp).stringify()}")
  }
  guard resp.get("value") is Some(Object(v)) else {
    abort("expected object value")
  }
  v
}

///|
fn expect_err_code(resp : Map[String, Json]) -> String {
  guard resp.get("ok") is Some(False) else {
    abort("expected err: \{Json::object(resp).stringify()}")
  }
  guard resp.get("error") is Some(Object(e)) else {
    abort("expected error object")
  }
  guard e.get("code") is Some(String(c)) else { abort("expected error code") }
  c
}

///|
test "P0-01/P0-02/P0-04 wire: guards, cancel_pending_redaction, sourceVersion sync, and pending_meta purge" {
  let slot = PdfSlot::new()
  let cancels = @common.CancelRegistry::new()
  let open_inputs = @common.InputList::new()
  open_inputs.push(wire_minimal_redaction_pdf())
  let empty_inputs = @common.InputList::new()

  let opened = expect_ok_obj(
    dispatch_json(
      slot, "{\"command\":\"open\",\"bytesSlot\":0,\"sourceId\":\"w.pdf\",\"sourceVersion\":\"42\"}",
      open_inputs, cancels,
    ),
  )
  assert_eq(opened.get("sourceVersion"), Some(Json::string("42")))

  let meta0 = expect_ok_obj(
    dispatch_json(
      slot, "{\"command\":\"page_meta\",\"pageIndex\":0}", empty_inputs, cancels,
    ),
  )
  guard meta0.get("pageId") is Some(String(page_id)) else {
    fail("missing pageId")
  }

  // Rotate + begin primary save -> receiptId=1 stored in pending_meta.
  ignore(
    expect_ok_obj(
      dispatch_json(
        slot,
        "{\"command\":\"rotate_page\",\"pageId\":\"\{page_id}\",\"degrees\":90}",
        empty_inputs,
        cancels,
      ),
    ),
  )
  let save1 = expect_ok_obj(
    dispatch_json(
      slot, "{\"command\":\"save\",\"target\":\"primary\",\"trackReceipt\":true}",
      empty_inputs, cancels,
    ),
  )
  assert_eq(save1.get("receiptId"), Some(Json::string("1")))
  assert_true(slot.pending_meta.contains(1UL))

  // P0-04 wire guards on apply_redactions.
  let target_json = "[{\"kind\":\"textMarker\",\"pageIndex\":0,\"secretText\":\"SECRET_WIRE\"}]"
  assert_eq(
    expect_err_code(
      dispatch_json(
        slot,
        "{\"command\":\"apply_redactions\",\"targets\":\{target_json},\"expectedSourceVersion\":\"41\"}",
        empty_inputs,
        cancels,
      ),
    ),
    "VersionMismatch",
  )
  assert_eq(
    expect_err_code(
      dispatch_json(
        slot,
        "{\"command\":\"apply_redactions\",\"targets\":\{target_json},\"budget\":{\"maxOps\":0}}",
        empty_inputs,
        cancels,
      ),
    ),
    "ResourceLimit",
  )
  assert_eq(
    expect_err_code(
      dispatch_json(
        slot,
        "{\"command\":\"apply_redactions\",\"targets\":\{target_json},\"permissions\":[\"Read\",\"EditStructure\"]}",
        empty_inputs,
        cancels,
      ),
    ),
    "PermissionDenied",
  )
  assert_eq(
    expect_err_code(
      dispatch_json(
        slot,
        "{\"command\":\"apply_redactions\",\"targets\":\{target_json},\"permissions\":[\"Read\",\"EditContent\"]}",
        empty_inputs,
        cancels,
      ),
    ),
    "PermissionDenied",
  )
  let cancel_id = cancels.create()
  ignore(cancels.trigger(cancel_id, "user-cancel"))
  assert_eq(
    expect_err_code(
      dispatch_json(
        slot,
        "{\"command\":\"apply_redactions\",\"targets\":\{target_json},\"cancelId\":\{cancel_id}}",
        empty_inputs,
        cancels,
      ),
    ),
    "Cancelled",
  )
  ignore(cancels.free(cancel_id))

  // Apply redaction -> rotate blocked -> cancel_pending_redaction unfreezes.
  let r1 = expect_ok_obj(
    dispatch_json(
      slot,
      "{\"command\":\"apply_redactions\",\"targets\":\{target_json},\"expectedSourceVersion\":\"42\"}",
      empty_inputs,
      cancels,
    ),
  )
  guard r1.get("redactionId") is Some(String(rid1)) else {
    fail("missing redactionId")
  }
  assert_eq(
    expect_err_code(
      dispatch_json(
        slot,
        "{\"command\":\"rotate_page\",\"pageId\":\"\{page_id}\",\"degrees\":180}",
        empty_inputs,
        cancels,
      ),
    ),
    "InvalidTarget",
  )
  let cancelled = expect_ok_obj(
    dispatch_json(
      slot,
      "{\"command\":\"cancel_pending_redaction\",\"redactionId\":\"\{rid1}\"}",
      empty_inputs,
      cancels,
    ),
  )
  assert_eq(cancelled.get("cancelled"), Some(Json::boolean(true)))
  assert_eq(cancelled.get("pendingRedactionId"), Some(Json::null()))

  // Re-apply redactions and confirm replacement -> sourceVersion=43, savedVersion=null, pending_meta purged!
  let r2 = expect_ok_obj(
    dispatch_json(
      slot,
      "{\"command\":\"apply_redactions\",\"targets\":\{target_json},\"expectedSourceVersion\":\"42\"}",
      empty_inputs,
      cancels,
    ),
  )
  guard r2.get("redactionId") is Some(String(rid2)) else {
    fail("missing redactionId")
  }
  let confirmed = expect_ok_obj(
    dispatch_json(
      slot,
      "{\"command\":\"confirm_redaction_replacement\",\"redactionId\":\"\{rid2}\",\"hostReplacementOk\":true,\"hostCleanupOk\":true}",
      empty_inputs,
      cancels,
    ),
  )
  assert_eq(confirmed.get("sourceVersion"), Some(Json::string("43")))
  assert_eq(confirmed.get("savedVersion"), Some(Json::null()))
  assert_eq(confirmed.get("isDirty"), Some(Json::boolean(false)))
  assert_eq(confirmed.get("canUndo"), Some(Json::boolean(false)))
  assert_eq(confirmed.get("canRedo"), Some(Json::boolean(false)))
  assert_eq(confirmed.get("pendingRedactionId"), Some(Json::null()))
  assert_true(slot.pending_meta.is_empty())

  // Post-replacement rotate with 42 fails, 43 succeeds; save gets receiptId=2; old receipt 1 is Ignored!
  let meta_after = expect_ok_obj(
    dispatch_json(
      slot, "{\"command\":\"page_meta\",\"pageIndex\":0}", empty_inputs, cancels,
    ),
  )
  guard meta_after.get("pageId") is Some(String(page_id_after)) else {
    fail("missing pageId after replacement")
  }
  assert_eq(
    expect_err_code(
      dispatch_json(
        slot,
        "{\"command\":\"rotate_page\",\"pageId\":\"\{page_id_after}\",\"degrees\":180,\"expectedSourceVersion\":\"42\"}",
        empty_inputs,
        cancels,
      ),
    ),
    "VersionMismatch",
  )
  ignore(
    expect_ok_obj(
      dispatch_json(
        slot,
        "{\"command\":\"rotate_page\",\"pageId\":\"\{page_id_after}\",\"degrees\":180,\"expectedSourceVersion\":\"43\"}",
        empty_inputs,
        cancels,
      ),
    ),
  )
  let save2 = expect_ok_obj(
    dispatch_json(
      slot, "{\"command\":\"save\",\"target\":\"primary\",\"trackReceipt\":true}",
      empty_inputs, cancels,
    ),
  )
  assert_eq(save2.get("receiptId"), Some(Json::string("2")))
  assert_eq(save2.get("sourceVersion"), Some(Json::string("43")))

  let old_ack = expect_ok_obj(
    dispatch_json(
      slot, "{\"command\":\"confirm_save\",\"receiptId\":\"1\",\"outcome\":\"confirmed\"}",
      empty_inputs, cancels,
    ),
  )
  assert_eq(old_ack.get("status"), Some(Json::string("ignored")))
  assert_eq(old_ack.get("pendingCount"), Some(Json::number(1.0)))
  assert_eq(old_ack.get("isDirty"), Some(Json::boolean(true)))

  let new_ack = expect_ok_obj(
    dispatch_json(
      slot, "{\"command\":\"confirm_save\",\"receiptId\":\"2\",\"outcome\":\"confirmed\"}",
      empty_inputs, cancels,
    ),
  )
  assert_eq(new_ack.get("status"), Some(Json::string("dirtyCleared")))
  assert_eq(new_ack.get("pendingCount"), Some(Json::number(0.0)))
  assert_eq(new_ack.get("isDirty"), Some(Json::boolean(false)))
  slot.close()
}

///|
fn bytes_contains_ascii(haystack : Bytes, needle : String) -> Bool {
  let nlen = needle.length()
  if nlen == 0 || haystack.length() < nlen {
    return false
  }
  for i in 0..<=(haystack.length() - nlen) {
    let mut ok = true
    for j in 0..<nlen {
      if haystack[i + j] != needle.code_unit_at(j).to_int().to_byte() {
        ok = false
        break
      }
    }
    if ok {
      return true
    }
  }
  false
}

///|
test "P0-09 wire: Branch A/B cleanup failure purges pending_meta, exposes sourceVersion in redaction_status, freezes writes, and saves zero-secret output" {
  let slot = PdfSlot::new()
  let cancels = @common.CancelRegistry::new()
  let open_inputs = @common.InputList::new()
  open_inputs.push(wire_minimal_redaction_pdf())
  let empty = @common.InputList::new()

  ignore(
    expect_ok_obj(
      dispatch_json(
        slot, "{\"command\":\"open\",\"bytesSlot\":0,\"sourceId\":\"p09.pdf\",\"sourceVersion\":\"42\"}",
        open_inputs, cancels,
      ),
    ),
  )
  let meta0 = expect_ok_obj(
    dispatch_json(
      slot, "{\"command\":\"page_meta\",\"pageIndex\":0}", empty, cancels,
    ),
  )
  guard meta0.get("pageId") is Some(String(page_id)) else {
    fail("missing pageId")
  }
  ignore(
    expect_ok_obj(
      dispatch_json(
        slot,
        "{\"command\":\"rotate_page\",\"pageId\":\"\{page_id}\",\"degrees\":90}",
        empty,
        cancels,
      ),
    ),
  )
  ignore(
    expect_ok_obj(
      dispatch_json(
        slot, "{\"command\":\"save\",\"target\":\"primary\",\"trackReceipt\":true}",
        empty, cancels,
      ),
    ),
  )
  assert_true(slot.pending_meta.contains(1UL))

  let target_json = "[{\"kind\":\"textMarker\",\"pageIndex\":0,\"secretText\":\"SECRET_WIRE\"}]"
  // Branch A: hostReplacementOk=false -> original & pending_meta preserved, replay rejected.
  let r1 = expect_ok_obj(
    dispatch_json(
      slot,
      "{\"command\":\"apply_redactions\",\"targets\":\{target_json}}",
      empty,
      cancels,
    ),
  )
  guard r1.get("redactionId") is Some(String(rid1)) else {
    fail("missing redactionId 1")
  }
  assert_eq(
    expect_err_code(
      dispatch_json(
        slot,
        "{\"command\":\"confirm_redaction_replacement\",\"redactionId\":\"\{rid1}\",\"hostReplacementOk\":false,\"hostCleanupOk\":true}",
        empty,
        cancels,
      ),
    ),
    "IoError",
  )
  assert_true(slot.pending_meta.contains(1UL))
  let st_a = expect_ok_obj(
    dispatch_json(slot, "{\"command\":\"redaction_status\"}", empty, cancels),
  )
  assert_eq(st_a.get("sourceVersion"), Some(Json::string("42")))
  assert_eq(st_a.get("pendingRedactionId"), Some(Json::null()))
  assert_eq(st_a.get("redactionCleanupFailed"), Some(Json::boolean(true)))
  assert_eq(
    expect_err_code(
      dispatch_json(
        slot,
        "{\"command\":\"confirm_redaction_replacement\",\"redactionId\":\"\{rid1}\",\"hostReplacementOk\":true,\"hostCleanupOk\":true}",
        empty,
        cancels,
      ),
    ),
    "IoError",
  )

  // Branch B: fresh apply + confirm(true, false) -> IoError, pending_meta PURGED, sourceVersion=43, writes frozen!
  let r2 = expect_ok_obj(
    dispatch_json(
      slot,
      "{\"command\":\"apply_redactions\",\"targets\":\{target_json}}",
      empty,
      cancels,
    ),
  )
  guard r2.get("redactionId") is Some(String(rid2)) else {
    fail("missing redactionId 2")
  }
  assert_eq(
    expect_err_code(
      dispatch_json(
        slot,
        "{\"command\":\"confirm_redaction_replacement\",\"redactionId\":\"\{rid2}\",\"hostReplacementOk\":true,\"hostCleanupOk\":false}",
        empty,
        cancels,
      ),
    ),
    "IoError",
  )
  assert_true(slot.pending_meta.is_empty())
  let st_b = expect_ok_obj(
    dispatch_json(slot, "{\"command\":\"redaction_status\"}", empty, cancels),
  )
  assert_eq(st_b.get("sourceVersion"), Some(Json::string("43")))
  assert_eq(st_b.get("pendingRedactionId"), Some(Json::string(rid2)))
  assert_eq(st_b.get("redactionCleanupFailed"), Some(Json::boolean(true)))
  assert_eq(
    st_b.get("lastRedactionError"),
    Some(Json::string("redaction_host_cleanup_failed")),
  )

  let meta_clean = expect_ok_obj(
    dispatch_json(
      slot, "{\"command\":\"page_meta\",\"pageIndex\":0}", empty, cancels,
    ),
  )
  guard meta_clean.get("pageId") is Some(String(clean_pid)) else {
    fail("missing clean pageId")
  }
  assert_eq(
    expect_err_code(
      dispatch_json(
        slot,
        "{\"command\":\"rotate_page\",\"pageId\":\"\{clean_pid}\",\"degrees\":180}",
        empty,
        cancels,
      ),
    ),
    "IoError",
  )
  assert_eq(
    expect_err_code(
      dispatch_json(
        slot, "{\"command\":\"save\",\"target\":\"primary\",\"trackReceipt\":true}",
        empty, cancels,
      ),
    ),
    "IoError",
  )
  assert_eq(
    expect_err_code(
      dispatch_json(
        slot,
        "{\"command\":\"apply_redactions\",\"targets\":\{target_json}}",
        empty,
        cancels,
      ),
    ),
    "IoError",
  )

  // Host finishes cleanup -> confirm(rid2, true, true) -> Idle, sourceVersion stays 43, rotate + save has ZERO SECRET_WIRE!
  let confirmed = expect_ok_obj(
    dispatch_json(
      slot,
      "{\"command\":\"confirm_redaction_replacement\",\"redactionId\":\"\{rid2}\",\"hostReplacementOk\":true,\"hostCleanupOk\":true}",
      empty,
      cancels,
    ),
  )
  assert_eq(confirmed.get("sourceVersion"), Some(Json::string("43")))
  assert_eq(confirmed.get("canUndo"), Some(Json::boolean(false)))
  assert_eq(confirmed.get("pendingRedactionId"), Some(Json::null()))
  assert_eq(confirmed.get("redactionCleanupFailed"), Some(Json::boolean(false)))
  ignore(
    expect_ok_obj(
      dispatch_json(
        slot,
        "{\"command\":\"rotate_page\",\"pageId\":\"\{clean_pid}\",\"degrees\":180}",
        empty,
        cancels,
      ),
    ),
  )
  let save_after = expect_ok_obj(
    dispatch_json(
      slot, "{\"command\":\"save\",\"target\":\"primary\",\"trackReceipt\":true}",
      empty, cancels,
    ),
  )
  guard save_after.get("outputSlot") is Some(Number(slot_num, ..)) else {
    fail("missing outputSlot")
  }
  let saved_bytes = slot.take_output(slot_num.to_int())
  assert_false(bytes_contains_ascii(saved_bytes, "SECRET_WIRE"))
  assert_true(bytes_contains_ascii(saved_bytes, "KEEP_WIRE"))
  slot.close()
}

///|
test "P1-05 PDF wire: session budget inheritance across omitted, empty, partial, and tightening budgets" {
  let cancels = @common.CancelRegistry::new()
  let empty = @common.InputList::new()
  let target_json = "[{\"kind\":\"textMarker\",\"pageIndex\":0,\"secretText\":\"SECRET_WIRE\"}]"

  // 1. Session opened with { maxOps: 0 }: omitted, {}, { maxBytes: 10000 }, and { maxOps: 99 } MUST ALL fail with ResourceLimit!
  let s0 = PdfSlot::new()
  let open0 = @common.InputList::new()
  open0.push(wire_minimal_redaction_pdf())
  ignore(
    expect_ok_obj(
      dispatch_json(
        s0, "{\"command\":\"open\",\"bytesSlot\":0,\"budget\":{\"maxOps\":0}}", open0,
        cancels,
      ),
    ),
  )
  let m0 = expect_ok_obj(
    dispatch_json(
      s0, "{\"command\":\"page_meta\",\"pageIndex\":0}", empty, cancels,
    ),
  )
  guard m0.get("pageId") is Some(String(pid0)) else { fail("missing pageId") }
  for
    budget_suffix in [
      "", ",\"budget\":{}", ",\"budget\":{\"maxBytes\":10000}", ",\"budget\":{\"maxOps\":99}",
    ] {
    assert_eq(
      expect_err_code(
        dispatch_json(
          s0,
          "{\"command\":\"rotate_page\",\"pageId\":\"\{pid0}\",\"degrees\":90\{budget_suffix}}",
          empty,
          cancels,
        ),
      ),
      "ResourceLimit",
    )
    assert_eq(
      expect_err_code(
        dispatch_json(
          s0,
          "{\"command\":\"rotate_page_by\",\"pageId\":\"\{pid0}\",\"deltaDegrees\":90\{budget_suffix}}",
          empty,
          cancels,
        ),
      ),
      "ResourceLimit",
    )
    assert_eq(
      expect_err_code(
        dispatch_json(
          s0,
          "{\"command\":\"apply_redactions\",\"targets\":\{target_json}\{budget_suffix}}",
          empty,
          cancels,
        ),
      ),
      "ResourceLimit",
    )
  }
  s0.close()

  // 2. Session opened with { maxOps: 10 }: tightening { maxOps: 0 } fails, {} succeeds!
  let s10 = PdfSlot::new()
  let open10 = @common.InputList::new()
  open10.push(wire_minimal_redaction_pdf())
  ignore(
    expect_ok_obj(
      dispatch_json(
        s10, "{\"command\":\"open\",\"bytesSlot\":0,\"budget\":{\"maxOps\":10}}",
        open10, cancels,
      ),
    ),
  )
  let m10 = expect_ok_obj(
    dispatch_json(
      s10, "{\"command\":\"page_meta\",\"pageIndex\":0}", empty, cancels,
    ),
  )
  guard m10.get("pageId") is Some(String(pid10)) else { fail("missing pageId") }
  assert_eq(
    expect_err_code(
      dispatch_json(
        s10,
        "{\"command\":\"rotate_page\",\"pageId\":\"\{pid10}\",\"degrees\":90,\"budget\":{\"maxOps\":0}}",
        empty,
        cancels,
      ),
    ),
    "ResourceLimit",
  )
  assert_eq(
    expect_err_code(
      dispatch_json(
        s10,
        "{\"command\":\"apply_redactions\",\"targets\":\{target_json},\"budget\":{\"maxOps\":0}}",
        empty,
        cancels,
      ),
    ),
    "ResourceLimit",
  )
  ignore(
    expect_ok_obj(
      dispatch_json(
        s10,
        "{\"command\":\"rotate_page\",\"pageId\":\"\{pid10}\",\"degrees\":90,\"budget\":{}}",
        empty,
        cancels,
      ),
    ),
  )
  ignore(
    expect_ok_obj(
      dispatch_json(
        s10,
        "{\"command\":\"apply_redactions\",\"targets\":\{target_json},\"budget\":{\"maxBytes\":100000}}",
        empty,
        cancels,
      ),
    ),
  )
  s10.close()
}

///|
test "P0-09 wire: confirm_redaction_replacement purges undrained pre-redaction output slots on (true, false) and (true, true)" {
  let cancels = @common.CancelRegistry::new()
  let empty = @common.InputList::new()
  let target_json = "[{\"kind\":\"textMarker\",\"pageIndex\":0,\"secretText\":\"SECRET_WIRE\"}]"

  // Case 1: Branch B confirm(id, true, false) followed by confirm(id, true, true).
  let s1 = PdfSlot::new()
  let open1 = @common.InputList::new()
  open1.push(wire_minimal_redaction_pdf())
  ignore(
    expect_ok_obj(
      dispatch_json(
        s1, "{\"command\":\"open\",\"bytesSlot\":0,\"sourceId\":\"p09-out-b.pdf\",\"sourceVersion\":\"10\"}",
        open1, cancels,
      ),
    ),
  )
  let save1 = expect_ok_obj(
    dispatch_json(
      s1, "{\"command\":\"save\",\"target\":\"primary\",\"trackReceipt\":true}",
      empty, cancels,
    ),
  )
  assert_eq(save1.get("outputSlot"), Some(Json::number(0.0)))
  assert_eq(s1.outputs.live_len(), 1)

  let red1 = expect_ok_obj(
    dispatch_json(
      s1,
      "{\"command\":\"apply_redactions\",\"targets\":\{target_json}}",
      empty,
      cancels,
    ),
  )
  guard red1.get("redactionId") is Some(String(rid1)) else {
    fail("missing redactionId 1")
  }
  guard red1.get("outputSlot") is Some(Number(red_slot1, ..)) else {
    fail("missing redaction outputSlot 1")
  }
  let redacted_bytes1 = s1.take_output(red_slot1.to_int())
  assert_false(bytes_contains_ascii(redacted_bytes1, "SECRET_WIRE"))
  assert_true(bytes_contains_ascii(redacted_bytes1, "KEEP_WIRE"))
  // Pre-redaction save slot 0 is still undrained before confirmation.
  assert_eq(s1.outputs.live_len(), 1)

  assert_eq(
    expect_err_code(
      dispatch_json(
        s1,
        "{\"command\":\"confirm_redaction_replacement\",\"redactionId\":\"\{rid1}\",\"hostReplacementOk\":true,\"hostCleanupOk\":false}",
        empty,
        cancels,
      ),
    ),
    "IoError",
  )
  assert_eq(s1.take_output(0).length(), 0)
  assert_eq(s1.outputs.live_len(), 0)

  // Even if an output was queued before cleanup finishes, confirm(id, true, true) purges outputs too.
  ignore(s1.push_output(b"STALE_PRE_CLEANUP_OUTPUT"))
  assert_eq(s1.outputs.live_len(), 1)
  ignore(
    expect_ok_obj(
      dispatch_json(
        s1,
        "{\"command\":\"confirm_redaction_replacement\",\"redactionId\":\"\{rid1}\",\"hostReplacementOk\":true,\"hostCleanupOk\":true}",
        empty,
        cancels,
      ),
    ),
  )
  assert_eq(s1.take_output(0).length(), 0)
  assert_eq(s1.outputs.live_len(), 0)
  s1.close()

  // Case 2: Direct confirm(id, true, true) with undrained pre-redaction save at slot 0.
  let s2 = PdfSlot::new()
  let open2 = @common.InputList::new()
  open2.push(wire_minimal_redaction_pdf())
  ignore(
    expect_ok_obj(
      dispatch_json(
        s2, "{\"command\":\"open\",\"bytesSlot\":0,\"sourceId\":\"p09-out-ok.pdf\",\"sourceVersion\":\"20\"}",
        open2, cancels,
      ),
    ),
  )
  let save2 = expect_ok_obj(
    dispatch_json(
      s2, "{\"command\":\"save\",\"target\":\"primary\",\"trackReceipt\":true}",
      empty, cancels,
    ),
  )
  assert_eq(save2.get("outputSlot"), Some(Json::number(0.0)))
  assert_eq(s2.outputs.live_len(), 1)

  let red2 = expect_ok_obj(
    dispatch_json(
      s2,
      "{\"command\":\"apply_redactions\",\"targets\":\{target_json}}",
      empty,
      cancels,
    ),
  )
  guard red2.get("redactionId") is Some(String(rid2)) else {
    fail("missing redactionId 2")
  }
  guard red2.get("outputSlot") is Some(Number(red_slot2, ..)) else {
    fail("missing redaction outputSlot 2")
  }
  let redacted_bytes2 = s2.take_output(red_slot2.to_int())
  assert_false(bytes_contains_ascii(redacted_bytes2, "SECRET_WIRE"))
  assert_eq(s2.outputs.live_len(), 1)

  ignore(
    expect_ok_obj(
      dispatch_json(
        s2,
        "{\"command\":\"confirm_redaction_replacement\",\"redactionId\":\"\{rid2}\",\"hostReplacementOk\":true,\"hostCleanupOk\":true}",
        empty,
        cancels,
      ),
    ),
  )
  assert_eq(s2.take_output(0).length(), 0)
  assert_eq(s2.outputs.live_len(), 0)
  s2.close()
}
