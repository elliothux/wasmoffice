///|
/// P50 restricted PDF collaboration tests (blackbox against public API).

///|
struct PdfRng {
  mut state : UInt64
}

///|
fn PdfRng::new(seed : UInt64) -> PdfRng {
  { state: seed, }
}

///|
fn PdfRng::next(self : PdfRng) -> UInt64 {
  let mut x = self.state
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  self.state = x
  x
}

///|
fn PdfRng::next_int(self : PdfRng, bound : Int32) -> Int32 {
  (self.next() % bound.to_uint64()).to_int()
}

///|
fn pdf_oid(r : String, c : UInt64) -> @crdt.OpId {
  { replica_id: r, counter: c, step: 0U, }
}

///|
fn expect_pdf_err(
  f : () -> Unit raise @pptx_pdf.PptxPdfError,
  expected : @protocol.CollabErrorCode,
) -> Unit raise {
  let mut got : @protocol.CollabErrorCode? = None
  f() catch {
    @pptx_pdf.PptxPdfError(code~, ..) => got = Some(code)
  }
  assert_eq(got, Some(expected))
}

///|
test "PDF rotated cropBox scaled quadPoints round-trip error <= 0.01 pt" {
  let rotations : Array[Int32] = [0, 90, 180, 270]
  let scales : Array[Double] = [0.75, 1.0, 1.5, 2.25]
  for rot in rotations {
    for sc in scales {
      let geom : @pptx_pdf.PdfPageGeometry = {
        page_id: "p1",
        media_box: { x0: 0.0, y0: 0.0, x1: 612.0, y1: 792.0, },
        crop_box: { x0: 36.0, y0: 54.0, x1: 576.0, y1: 738.0, },
        rotation: rot,
        scale: sc,
      }
      let user_quad : Array[Double] = [
        72.5, 650.25, 220.75, 650.25, 72.5, 620.5, 220.75, 620.5,
      ]
      let vp = geom.user_quads_to_viewport(user_quad)
      let back = geom.viewport_quads_to_user(vp)
      for i in 0..<user_quad.length() {
        assert_true(
          (back[i] - user_quad[i]).abs() <=
          @pptx_pdf.PdfQuadRoundtripTolerancePt,
        )
      }
      expect_pdf_err(
        () => {
          let _ = geom.viewport_to_user(-5.0, 10.0)
        },
        @protocol.CollabErrorCode::Unsupported,
      )
      expect_pdf_err(
        () => {
          let _ = geom.viewport_to_user(0.0 / 0.0, 10.0)
        },
        @protocol.CollabErrorCode::Unsupported,
      )
    }
  }
}

///|
test "PDF highlight replies orphan delete blocks lossy export until resolved" {
  let page : @pptx_pdf.PdfPageGeometry = {
    page_id: "p1",
    media_box: { x0: 0.0, y0: 0.0, x1: 612.0, y1: 792.0, },
    crop_box: { x0: 0.0, y0: 0.0, x1: 612.0, y1: 792.0, },
    rotation: 90,
    scale: 1.5,
  }
  let e1 = @pptx_pdf.PdfCollabEngine::new("r1", "gen-1", [page], [])
  let e2 = @pptx_pdf.PdfCollabEngine::new("r2", "gen-1", [page], [])
  let hl_op : @pptx_pdf.PdfLogOp = {
    id: pdf_oid("a", 1UL),
    lamport: 1UL,
    preds: [],
    generation: "gen-1",
    author_id: "alice",
    kind: @pptx_pdf.PdfOpKind::AddHighlight(
      target={
        generation: "gen-1",
        page_id: "p1",
        annotation_id: "ann1",
        quad_points: [100.0, 100.0, 300.0, 100.0, 100.0, 120.0, 300.0, 120.0],
      },
      text_anchor="Clause 4.2",
      color="ffeb3b",
      from_viewport=true,
    ),
  }
  let r1_op : @pptx_pdf.PdfLogOp = {
    id: pdf_oid("b", 1UL),
    lamport: 2UL,
    preds: [hl_op.id],
    generation: "gen-1",
    author_id: "bob",
    kind: @pptx_pdf.PdfOpKind::AddReply(
      reply_id="rep1",
      parent_id="ann1",
      page_id="p1",
      text="Looks good",
    ),
  }
  let del_op : @pptx_pdf.PdfLogOp = {
    id: pdf_oid("a", 2UL),
    lamport: 2UL,
    preds: [hl_op.id],
    generation: "gen-1",
    author_id: "alice",
    kind: @pptx_pdf.PdfOpKind::DeleteAnnotation(
      annotation_id="ann1",
      page_id="p1",
    ),
  }
  let _ = e1.submit_op(hl_op)
  let _ = e1.submit_op(del_op)
  let _ = e1.submit_op(r1_op)
  let _ = e2.submit_op(hl_op)
  let _ = e2.submit_op(r1_op)
  let _ = e2.submit_op(del_op)
  assert_true(e1.has_blocking_conflicts())
  assert_false(e1.export_status().can_export_lossless)
  assert_eq(e1.orphaned_threads().length(), 1)
  assert_eq(e1.ordered_replies()[0].reply_id, "rep1")
  assert_eq(e1.canonical_state_digest(), e2.canonical_state_digest())
  e1.resolve_orphan_thread("rep1")
  assert_false(e1.has_blocking_conflicts())
  assert_true(e1.export_status().can_export_lossless)
}

///|
test "PDF multi-widget forms, MV-Register conflict, validation, JS rejection, generation bump" {
  let page : @pptx_pdf.PdfPageGeometry = {
    page_id: "p1",
    media_box: { x0: 0.0, y0: 0.0, x1: 612.0, y1: 792.0, },
    crop_box: { x0: 0.0, y0: 0.0, x1: 612.0, y1: 792.0, },
    rotation: 0,
    scale: 1.0,
  }
  let fields : Array[@pptx_pdf.PdfFormFieldDef] = [
    {
      field_id: "fullName",
      kind: @pptx_pdf.PdfFormFieldKind::Text,
      widget_ids: ["w1", "w2"],
      read_only: false,
      max_length: 20,
      valid_options: [],
      allow_custom_value: false,
      has_script_action: false,
    },
    {
      field_id: "agree",
      kind: @pptx_pdf.PdfFormFieldKind::Checkbox,
      widget_ids: ["w_chk"],
      read_only: false,
      max_length: 0,
      valid_options: [],
      allow_custom_value: false,
      has_script_action: false,
    },
    {
      field_id: "tier",
      kind: @pptx_pdf.PdfFormFieldKind::Choice,
      widget_ids: ["w_ch"],
      read_only: false,
      max_length: 0,
      valid_options: ["free", "pro"],
      allow_custom_value: false,
      has_script_action: false,
    },
    {
      field_id: "locked",
      kind: @pptx_pdf.PdfFormFieldKind::Text,
      widget_ids: ["w_ro"],
      read_only: true,
      max_length: 10,
      valid_options: [],
      allow_custom_value: false,
      has_script_action: false,
    },
  ]
  let e = @pptx_pdf.PdfCollabEngine::new("r1", "gen-1", [page], fields)
  let denied : Array[@pptx_pdf.PdfWriteKind] = [
    @pptx_pdf.PdfWriteKind::BodyText,
    @pptx_pdf.PdfWriteKind::PageSwap,
    @pptx_pdf.PdfWriteKind::PageRotate,
    @pptx_pdf.PdfWriteKind::CertificateSign,
    @pptx_pdf.PdfWriteKind::PermanentRedaction,
    @pptx_pdf.PdfWriteKind::ScriptAction,
  ]
  for wk in denied {
    expect_pdf_err(
      () => {
        let _ = e.submit_op({
          id: pdf_oid("bad", 1UL),
          lamport: 1UL,
          preds: [],
          generation: "gen-1",
          author_id: "alice",
          kind: @pptx_pdf.PdfOpKind::AttemptRestrictedWrite(kind=wk),
        })
      },
      @protocol.CollabErrorCode::Forbidden,
    )
  }
  expect_pdf_err(
    () => {
      let _ = e.submit_op({
        id: pdf_oid("v", 1UL),
        lamport: 1UL,
        preds: [],
        generation: "gen-1",
        author_id: "alice",
        kind: @pptx_pdf.PdfOpKind::SetFormField(
          field_id="locked",
          value=@pptx_pdf.PdfFormValue::TextValue("x"),
          appearance="ap",
          action_script="",
        ),
      })
    },
    @protocol.CollabErrorCode::Forbidden,
  )
  expect_pdf_err(
    () => {
      let _ = e.submit_op({
        id: pdf_oid("v", 2UL),
        lamport: 1UL,
        preds: [],
        generation: "gen-1",
        author_id: "alice",
        kind: @pptx_pdf.PdfOpKind::SetFormField(
          field_id="fullName",
          value=@pptx_pdf.PdfFormValue::TextValue(
            "this text is way longer than twenty characters",
          ),
          appearance="ap",
          action_script="",
        ),
      })
    },
    @protocol.CollabErrorCode::LimitExceeded,
  )
  expect_pdf_err(
    () => {
      let _ = e.submit_op({
        id: pdf_oid("v", 3UL),
        lamport: 1UL,
        preds: [],
        generation: "gen-1",
        author_id: "alice",
        kind: @pptx_pdf.PdfOpKind::SetFormField(
          field_id="tier",
          value=@pptx_pdf.PdfFormValue::ChoiceValue("enterprise"),
          appearance="ap",
          action_script="",
        ),
      })
    },
    @protocol.CollabErrorCode::Unsupported,
  )
  expect_pdf_err(
    () => {
      let _ = e.submit_op({
        id: pdf_oid("v", 4UL),
        lamport: 1UL,
        preds: [],
        generation: "gen-1",
        author_id: "alice",
        kind: @pptx_pdf.PdfOpKind::SetFormField(
          field_id="fullName",
          value=@pptx_pdf.PdfFormValue::TextValue("alice"),
          appearance="ap",
          action_script="app.alert(1)",
        ),
      })
    },
    @protocol.CollabErrorCode::Forbidden,
  )
  let _ = e.submit_op({
    id: pdf_oid("a", 1UL),
    lamport: 1UL,
    preds: [],
    generation: "gen-1",
    author_id: "alice",
    kind: @pptx_pdf.PdfOpKind::SetFormField(
      field_id="fullName",
      value=@pptx_pdf.PdfFormValue::TextValue("Alice"),
      appearance="apA",
      action_script="",
    ),
  })
  let _ = e.submit_op({
    id: pdf_oid("b", 1UL),
    lamport: 1UL,
    preds: [],
    generation: "gen-1",
    author_id: "bob",
    kind: @pptx_pdf.PdfOpKind::SetFormField(
      field_id="agree",
      value=@pptx_pdf.PdfFormValue::BoolValue(true),
      appearance="checked",
      action_script="",
    ),
  })
  assert_eq(
    e.get_widget("w1").unwrap().value,
    @pptx_pdf.PdfFormValue::TextValue("Alice"),
  )
  assert_eq(
    e.get_widget("w2").unwrap().value,
    @pptx_pdf.PdfFormValue::TextValue("Alice"),
  )
  assert_eq(e.get_widget("w2").unwrap().appearance, "apA")
  assert_false(e.has_blocking_conflicts())
  // Same-field concurrent identical value converges without blocking conflict
  let _ = e.submit_op({
    id: pdf_oid("c", 1UL),
    lamport: 1UL,
    preds: [],
    generation: "gen-1",
    author_id: "carol",
    kind: @pptx_pdf.PdfOpKind::SetFormField(
      field_id="agree",
      value=@pptx_pdf.PdfFormValue::BoolValue(true),
      appearance="checked",
      action_script="",
    ),
  })
  assert_false(e.has_blocking_conflicts())
  // Same-field concurrent distinct value blocks authoritative save
  let _ = e.submit_op({
    id: pdf_oid("b", 2UL),
    lamport: 1UL,
    preds: [],
    generation: "gen-1",
    author_id: "bob",
    kind: @pptx_pdf.PdfOpKind::SetFormField(
      field_id="fullName",
      value=@pptx_pdf.PdfFormValue::TextValue("Alicia"),
      appearance="apB",
      action_script="",
    ),
  })
  assert_eq(e.get_field_candidates("fullName").length(), 2)
  assert_true(e.has_blocking_conflicts())
  assert_false(e.export_status().can_save_authoritative)
  e.resolve_field_conflict("fullName", 1)
  assert_eq(
    e.get_widget("w1").unwrap().value,
    @pptx_pdf.PdfFormValue::TextValue("Alicia"),
  )
  assert_eq(
    e.get_widget("w2").unwrap().value,
    @pptx_pdf.PdfFormValue::TextValue("Alicia"),
  )
  assert_true(e.export_status().can_save_authoritative)
  expect_pdf_err(
    () => {
      e.replace_generation(
        "gen-2",
        [page],
        fields,
        @pptx_pdf.PdfReplacementReason::RedactionReplacement,
      )
    },
    @protocol.CollabErrorCode::Forbidden,
  )
  e.set_shared_writes_active(false)
  e.replace_generation(
    "gen-2",
    [page],
    fields,
    @pptx_pdf.PdfReplacementReason::RedactionReplacement,
  )
  assert_true(e.is_history_stripped())
  assert_eq(e.export_history_op_keys().length(), 0)
  assert_eq(
    e.get_widget("w1").unwrap().value,
    @pptx_pdf.PdfFormValue::TextValue(""),
  )
  expect_pdf_err(
    () => {
      let _ = e.submit_op({
        id: pdf_oid("old", 1UL),
        lamport: 1UL,
        preds: [],
        generation: "gen-1",
        author_id: "alice",
        kind: @pptx_pdf.PdfOpKind::SetFormField(
          field_id="agree",
          value=@pptx_pdf.PdfFormValue::BoolValue(true),
          appearance="checked",
          action_script="",
        ),
      })
    },
    @protocol.CollabErrorCode::WrongGeneration,
  )
  expect_pdf_err(
    () => {
      e.attach_asset({
        generation: "gen-1",
        sha256: "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
        byte_len: 10L,
      })
    },
    @protocol.CollabErrorCode::WrongGeneration,
  )
}

///|
test "PDF 3-human + 1-agent fixed-seed fuzz convergence" {
  let rng = PdfRng::new(0x5044_465F_5035_3002UL)
  let peers = ["h1", "h2", "h3", "agent"]
  let page : @pptx_pdf.PdfPageGeometry = {
    page_id: "p1",
    media_box: { x0: 0.0, y0: 0.0, x1: 612.0, y1: 792.0, },
    crop_box: { x0: 0.0, y0: 0.0, x1: 612.0, y1: 792.0, },
    rotation: 180,
    scale: 1.25,
  }
  let fields : Array[@pptx_pdf.PdfFormFieldDef] = [
    {
      field_id: "f1",
      kind: @pptx_pdf.PdfFormFieldKind::Text,
      widget_ids: ["fw1", "fw2"],
      read_only: false,
      max_length: 32,
      valid_options: [],
      allow_custom_value: false,
      has_script_action: false,
    },
    {
      field_id: "f2",
      kind: @pptx_pdf.PdfFormFieldKind::Checkbox,
      widget_ids: ["fw3"],
      read_only: false,
      max_length: 0,
      valid_options: [],
      allow_custom_value: false,
      has_script_action: false,
    },
  ]
  let pdf_engines : Array[@pptx_pdf.PdfCollabEngine] = []
  for i in 0..<4 {
    pdf_engines.push(
      @pptx_pdf.PdfCollabEngine::new(peers[i], "g1", [page], fields),
    )
  }
  let pdf_ops : Array[@pptx_pdf.PdfLogOp] = []
  for i in 0..<24 {
    let p = peers[rng.next_int(4)]
    let c = (i + 1).to_uint64()
    let m = rng.next_int(3)
    let op : @pptx_pdf.PdfLogOp = if m == 0 {
      {
        id: pdf_oid(p, c),
        lamport: 1UL,
        preds: [],
        generation: "g1",
        author_id: p,
        kind: @pptx_pdf.PdfOpKind::AddHighlight(
          target={
            generation: "g1",
            page_id: "p1",
            annotation_id: "a\{i}",
            quad_points: [10.0, 20.0, 50.0, 20.0, 10.0, 35.0, 50.0, 35.0],
          },
          text_anchor="t\{i}",
          color="ffee00",
          from_viewport=true,
        ),
      }
    } else if m == 1 {
      {
        id: pdf_oid(p, c),
        lamport: 1UL,
        preds: [],
        generation: "g1",
        author_id: p,
        kind: @pptx_pdf.PdfOpKind::SetFormField(
          field_id="f1",
          value=@pptx_pdf.PdfFormValue::TextValue("val\{rng.next_int(3)}"),
          appearance="ap",
          action_script="",
        ),
      }
    } else {
      {
        id: pdf_oid(p, c),
        lamport: 1UL,
        preds: [],
        generation: "g1",
        author_id: p,
        kind: @pptx_pdf.PdfOpKind::SetFormField(
          field_id="f2",
          value=@pptx_pdf.PdfFormValue::BoolValue(rng.next_int(2) == 0),
          appearance="chk",
          action_script="",
        ),
      }
    }
    pdf_ops.push(op)
  }
  for e_idx in 0..<4 {
    let perm = pdf_ops.copy()
    for i in 0..<perm.length() {
      let j = rng.next_int(perm.length())
      let tmp = perm[i]
      perm[i] = perm[j]
      perm[j] = tmp
    }
    for op in perm {
      let _ = pdf_engines[e_idx].submit_op(op)
      if rng.next_int(4) == 0 {
        let _ = pdf_engines[e_idx].submit_op(op)
      }
    }
  }
  let pdf_digest = pdf_engines[0].canonical_state_digest()
  for i in 1..<4 {
    assert_eq(pdf_engines[i].canonical_state_digest(), pdf_digest)
  }
}
