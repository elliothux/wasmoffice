///|
fn dispatch_json(
  session : @replica.ReplicaSession,
  req : String,
  inputs~ : Array[Bytes] = [],
) -> (Json, Array[Bytes]) raise {
  session.dispatch(req, inputs)
}

///|
test "WOCB binary frame encode and decode round-trip via replica facade" {
  let s = @replica.ReplicaSession::new()
  defer s.close()
  let (enc_val, enc_out) = dispatch_json(
    s,
    "{\"operation\":\"encodeFrame\",\"msgType\":\"tx\",\"meta\":{\"txId\":\"r1:1\",\"lamport\":\"9\"},\"bodySlot\":0}",
    inputs=[b"hello-wocb"],
  )
  assert_eq(enc_out.length(), 1)
  guard enc_val is Object(em) else { fail("expected object") }
  assert_eq(em.get("outputCount"), Some(Json(1)))
  let frame_bytes = enc_out[0]
  assert_true(frame_bytes.length() > 16)

  let (dec_val, dec_out) = dispatch_json(
    s,
    "{\"operation\":\"decodeFrame\",\"frameSlot\":0}",
    inputs=[frame_bytes],
  )
  assert_eq(dec_out.length(), 1)
  assert_eq(dec_out[0], b"hello-wocb")
  guard dec_val is Object(dm) else { fail("expected object") }
  assert_eq(dm.get("msgType"), Some(Json("tx")))
  assert_eq(dm.get("bodyLength"), Some(Json(10.0)))
}

///|
test "xlsx replica session insert rows shifts formula and recalculates" {
  let s = @replica.ReplicaSession::new()
  defer s.close()
  ignore(
    dispatch_json(
      s, "{\"operation\":\"openSession\",\"format\":\"xlsx\",\"replicaId\":\"r1\",\"generation\":\"1\"}",
    ),
  )
  ignore(
    dispatch_json(
      s, "{\"operation\":\"xlsxAddSheet\",\"sheetId\":\"s1\",\"name\":\"Sheet1\",\"initialRows\":100,\"initialCols\":26}",
    ),
  )
  ignore(
    dispatch_json(
      s, "{\"operation\":\"xlsxSetCell\",\"sheetId\":\"s1\",\"cell\":\"C1\",\"value\":10}",
    ),
  )
  ignore(
    dispatch_json(
      s, "{\"operation\":\"xlsxSetCell\",\"sheetId\":\"s1\",\"cell\":\"C5\",\"value\":20}",
    ),
  )
  ignore(
    dispatch_json(
      s, "{\"operation\":\"xlsxSetFormula\",\"sheetId\":\"s1\",\"cell\":\"D1\",\"formula\":\"=SUM(C1:C5)\"}",
    ),
  )
  ignore(
    dispatch_json(
      s, "{\"operation\":\"xlsxInsertRows\",\"sheetId\":\"s1\",\"index\":2,\"count\":2}",
    ),
  )
  let (f_val, _) = dispatch_json(
    s, "{\"operation\":\"xlsxFormula\",\"sheetId\":\"s1\",\"cell\":\"D1\"}",
  )
  guard f_val is Object(fm) else { fail("expected object") }
  assert_eq(fm.get("formula"), Some(Json("=SUM(C1:C7)")))
  let (e_val, _) = dispatch_json(
    s, "{\"operation\":\"xlsxEvalCell\",\"sheetId\":\"s1\",\"cell\":\"D1\"}",
  )
  guard e_val is Object(em) else { fail("expected object") }
  assert_eq(em.get("value"), Some(Json(30.0)))
}

///|
test "docx replica session text, comment, state vector, and diff" {
  let s = @replica.ReplicaSession::new()
  defer s.close()
  ignore(
    dispatch_json(
      s, "{\"operation\":\"openSession\",\"format\":\"docx\",\"replicaId\":\"r1\",\"actorId\":\"a1\",\"generation\":\"1\",\"clientId\":1}",
    ),
  )
  ignore(
    dispatch_json(
      s, "{\"operation\":\"docxInsertText\",\"storyId\":\"main\",\"utf16Offset\":0,\"text\":\"Hello world\"}",
    ),
  )
  ignore(
    dispatch_json(
      s, "{\"operation\":\"docxCreateComment\",\"threadId\":\"t1\",\"storyId\":\"main\",\"startUtf16\":0,\"endUtf16\":5,\"body\":\"Nice\"}",
    ),
  )
  ignore(
    dispatch_json(
      s, "{\"operation\":\"docxReplyComment\",\"threadId\":\"t1\",\"replyId\":\"rp1\",\"text\":\"Thanks\"}",
    ),
  )
  let (txt_val, _) = dispatch_json(
    s, "{\"operation\":\"docxText\",\"storyId\":\"main\"}",
  )
  guard txt_val is Object(tm) else { fail("expected object") }
  assert_eq(tm.get("text"), Some(Json("Hello world")))
  let (_, sv_out) = dispatch_json(
    s, "{\"operation\":\"docxEncodeStateVector\"}",
  )
  assert_eq(sv_out.length(), 1)
  let (_, diff_out) = dispatch_json(
    s,
    "{\"operation\":\"docxEncodeDiff\",\"svSlot\":0}",
    inputs=[sv_out[0]],
  )
  assert_eq(diff_out.length(), 1)
}

///|
test "pptx replica session creates slide and shape and returns digest" {
  let s = @replica.ReplicaSession::new()
  defer s.close()
  ignore(
    dispatch_json(
      s, "{\"operation\":\"openSession\",\"format\":\"pptx\",\"replicaId\":\"r1\",\"generation\":\"1\",\"clientId\":1}",
    ),
  )
  ignore(
    dispatch_json(
      s, "{\"operation\":\"pptxCreateNode\",\"nodeId\":\"slide-1\",\"kind\":\"slide\",\"parentId\":\"root\"}",
    ),
  )
  ignore(
    dispatch_json(
      s, "{\"operation\":\"pptxCreateNode\",\"nodeId\":\"shape-1\",\"kind\":\"shape\",\"parentId\":\"slide-1\"}",
    ),
  )
  let (ord_val, _) = dispatch_json(s, "{\"operation\":\"pptxSlideOrder\"}")
  guard ord_val is Object(om) else { fail("expected object") }
  assert_eq(om.get("slides"), Some(Json([Json("slide-1")])))
  let (dig_val, _) = dispatch_json(s, "{\"operation\":\"pptxDigest\"}")
  guard dig_val is Object(dm) else { fail("expected object") }
  assert_eq(dm.get("conflictCount"), Some(Json(0.0)))
}

///|
test "pdf replica session enforces default-deny writes and accepts annotations/forms" {
  let s = @replica.ReplicaSession::new()
  defer s.close()
  ignore(
    dispatch_json(
      s, "{\"operation\":\"openSession\",\"format\":\"pdf\",\"replicaId\":\"r1\",\"generation\":\"1\",\"fields\":[{\"fieldId\":\"name\",\"kind\":\"text\",\"maxLength\":64}]}",
    ),
  )
  ignore(
    dispatch_json(
      s, "{\"operation\":\"pdfAddHighlight\",\"annotationId\":\"h1\",\"pageId\":\"p1\",\"quadPoints\":[10,10,100,10,10,30,100,30],\"textAnchor\":\"hi\"}",
    ),
  )
  ignore(
    dispatch_json(
      s, "{\"operation\":\"pdfSetFormField\",\"fieldId\":\"name\",\"value\":\"Alice\"}",
    ),
  )
  let (ok_val, _) = dispatch_json(
    s, "{\"operation\":\"pdfCheckWriteAllowed\",\"writeKind\":\"annotation\"}",
  )
  guard ok_val is Object(okm) else { fail("expected object") }
  assert_eq(okm.get("allowed"), Some(Json(true)))
  let mut denied = false
  let _ = dispatch_json(
    s, "{\"operation\":\"pdfCheckWriteAllowed\",\"writeKind\":\"bodyText\"}",
  ) catch {
    _ => {
      denied = true
      (Json::null(), [])
    }
  }
  assert_true(denied)
  let (st_val, _) = dispatch_json(s, "{\"operation\":\"pdfExportStatus\"}")
  guard st_val is Object(sm) else { fail("expected object") }
  assert_eq(sm.get("hasBlockingConflicts"), Some(Json(false)))
}

///|
test "closed replica session rejects further dispatches" {
  let s = @replica.ReplicaSession::new()
  s.close()
  let mut failed = false
  let _ = dispatch_json(s, "{\"operation\":\"sessionInfo\"}") catch {
    @replica.ReplicaError(code~, ..) => {
      failed = code == "closed-session"
      (Json::null(), [])
    }
    _ => (Json::null(), [])
  }
  assert_true(failed)
}

///|
test "pptx replica sequential moves chain causally and concurrent moves conflict" {
  let s = @replica.ReplicaSession::new()
  defer s.close()
  ignore(
    dispatch_json(
      s, "{\"operation\":\"openSession\",\"format\":\"pptx\",\"replicaId\":\"r1\",\"generation\":\"1\",\"clientId\":1}",
    ),
  )
  ignore(
    dispatch_json(
      s, "{\"operation\":\"pptxCreateNode\",\"nodeId\":\"slide-1\",\"kind\":\"slide\",\"parentId\":\"root\"}",
    ),
  )
  ignore(
    dispatch_json(
      s, "{\"operation\":\"pptxCreateNode\",\"nodeId\":\"slide-2\",\"kind\":\"slide\",\"parentId\":\"root\"}",
    ),
  )
  ignore(
    dispatch_json(
      s, "{\"operation\":\"pptxCreateNode\",\"nodeId\":\"slide-3\",\"kind\":\"slide\",\"parentId\":\"root\"}",
    ),
  )
  ignore(
    dispatch_json(
      s, "{\"operation\":\"pptxCreateNode\",\"nodeId\":\"shape-1\",\"kind\":\"shape\",\"parentId\":\"slide-1\"}",
    ),
  )
  // Sequential move with omitted preds chains onto the current causal frontier tips.
  let (seq_move, _) = dispatch_json(
    s, "{\"operation\":\"pptxMoveNode\",\"nodeId\":\"shape-1\",\"parentId\":\"slide-2\"}",
  )
  guard seq_move is Object(sm) else { fail("expected object") }
  assert_eq(sm.get("conflictCount"), Some(Json(0.0)))
  assert_eq(s.pptx.unwrap().get_node("shape-1").unwrap().parent_id, "slide-2")

  // Explicit concurrent moves with the same old preds (after seq_move r1:5:0) trigger concurrent-geometry-conflict.
  let (m1, _) = dispatch_json(
    s, "{\"operation\":\"pptxMoveNode\",\"replicaId\":\"r2\",\"opCounter\":1,\"nodeId\":\"shape-1\",\"parentId\":\"slide-1\",\"preds\":[{\"replicaId\":\"r1\",\"counter\":\"5\",\"step\":0}]}",
  )
  guard m1 is Object(m1m) else { fail("expected object") }
  assert_eq(m1m.get("conflictCount"), Some(Json(0.0)))

  let (m2, _) = dispatch_json(
    s, "{\"operation\":\"pptxMoveNode\",\"replicaId\":\"r3\",\"opCounter\":1,\"nodeId\":\"shape-1\",\"parentId\":\"slide-3\",\"preds\":[{\"replicaId\":\"r1\",\"counter\":\"5\",\"step\":0}]}",
  )
  guard m2 is Object(m2m) else { fail("expected object") }
  assert_eq(m2m.get("conflictCount"), Some(Json(1.0)))
  let conflicts = s.pptx.unwrap().conflicts()
  assert_eq(conflicts.length(), 1)
  assert_eq(conflicts[0].reason, "concurrent-geometry-conflict")

  // Sequential delete after divergence joins both tips without spurious errors.
  let (del_res, _) = dispatch_json(
    s, "{\"operation\":\"pptxDeleteNode\",\"nodeId\":\"shape-1\"}",
  )
  guard del_res is Object(dm) else { fail("expected object") }
  assert_eq(dm.get("conflictCount"), Some(Json(0.0)))

  // Explicit empty preds array is preserved (simulates offline concurrent root op).
  let (conc_empty, _) = dispatch_json(
    s, "{\"operation\":\"pptxMoveNode\",\"replicaId\":\"r4\",\"opCounter\":1,\"nodeId\":\"slide-2\",\"parentId\":\"root\",\"preds\":[]}",
  )
  guard conc_empty is Object(cm) else { fail("expected object") }
  assert_eq(cm.get("integratedCount"), Some(Json(1.0)))

  // Invalid preds payload is rejected cleanly.
  let mut bad_preds = false
  let _ = dispatch_json(
    s, "{\"operation\":\"pptxMoveNode\",\"nodeId\":\"slide-2\",\"parentId\":\"root\",\"preds\":\"bad\"}",
  ) catch {
    @replica.ReplicaError(code~, ..) => {
      bad_preds = code == "invalid-operation"
      (Json::null(), [])
    }
    _ => (Json::null(), [])
  }
  assert_true(bad_preds)
}
