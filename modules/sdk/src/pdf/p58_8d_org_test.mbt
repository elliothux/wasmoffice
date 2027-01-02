///|
/// OP-PDF-003 page organization, rotated-page annotation, and AcroForm tests.

///|
test "OP-PDF-003: page organization, rotated-page annotations with /AP, interactive AcroForm fill, undo/redo, replay, save/reopen, Save Copy" {
  let orig = p8d_build_rich_org_annot_form_pdf()
  let s = @pdf.PdfSdkSession::open_bytes(
    orig,
    source_id="org-form.pdf",
    source_version=10UL,
  )
  assert_eq(s.page_count(), 3)
  let p0 = s.page_at(0).unwrap()
  let p1 = s.page_at(1).unwrap()
  let p2 = s.page_at(2).unwrap()
  assert_eq(p0.effective_rotate, 90)
  assert_eq(p1.effective_rotate, 270)
  assert_eq(p2.effective_rotate, 180)
  assert_eq(p0.crop_box.unwrap().llx, 18.0)

  // Reject deleting until down to 1 page, and reject invalid permutations.
  let dup_res : Result[@base.VersionId, @model.PdfError] = Ok(
    s.reorder_pages([p0.page_id, p0.page_id, p2.page_id]),
  ) catch {
    err => Err(err)
  }
  guard dup_res is Err(@model.InvalidTarget(..)) else {
    fail("expected InvalidTarget for duplicate reorder_pages")
  }
  // Reorder and move pages.
  ignore(s.reorder_pages([p2.page_id, p0.page_id, p1.page_id]))
  assert_eq(s.page_at(0).unwrap().page_id, p2.page_id)
  assert_eq(s.page_at(1).unwrap().page_id, p0.page_id)
  ignore(s.move_page(p1.page_id, 0))
  assert_eq(s.page_at(0).unwrap().page_id, p1.page_id)
  // Delete page p2, undo, redo.
  ignore(s.delete_page(p2.page_id))
  assert_eq(s.page_count(), 2)
  assert_true(s.undo())
  assert_eq(s.page_count(), 3)
  assert_true(s.redo())
  assert_eq(s.page_count(), 2)
  // Verify cannot delete last remaining page.
  ignore(s.delete_page(p1.page_id))
  assert_eq(s.page_count(), 1)
  let last_res : Result[@base.VersionId, @model.PdfError] = Ok(
    s.delete_page(p0.page_id),
  ) catch {
    err => Err(err)
  }
  guard last_res is Err(@model.InvalidTarget(..)) else {
    fail("expected InvalidTarget deleting last remaining page")
  }
  // Restore p1 so we save 2 surviving pages (p1 at idx 0 rot 270, p0 at idx 1 rot 90).
  assert_true(s.undo())
  assert_eq(s.page_count(), 2)

  // Add all 4 annotation subtypes on rotated pages (90 and 270).
  let vis_rect : @model.PdfRect = {
    llx: 10.0,
    lly: 20.0,
    urx: 110.0,
    ury: 60.0,
  }
  let a_text = s.add_annotation(
    p0.page_id,
    @model.Text,
    vis_rect,
    "Sticky Note",
  )
  let a_free = s.add_annotation(
    p0.page_id,
    @model.FreeText,
    { llx: 50.0, lly: 80.0, urx: 200.0, ury: 110.0, },
    "Rotated FreeText",
    color_rgb=Some((0.0, 0.4, 0.9)),
  )
  let a_sq = s.add_annotation(
    p1.page_id,
    @model.Square,
    { llx: 30.0, lly: 40.0, urx: 130.0, ury: 90.0, },
    "Box",
  )
  let _ = s.add_annotation(
    p0.page_id,
    @model.Highlight,
    { llx: 10.0, lly: 120.0, urx: 120.0, ury: 140.0, },
    "HL",
  )
  // Verify exact rotated-page coordinate transform for p0 (rotate 90, CropBox [18, 24, 594, 768]).
  let expected_u0 = @model.visual_rect_to_user_space(
    vis_rect,
    @model.page_effective_box(p0),
    90,
  )
  assert_eq(expected_u0.llx, 18.0 + 20.0)
  assert_eq(expected_u0.lly, 24.0 + 10.0)
  assert_eq(expected_u0.urx, 18.0 + 60.0)
  assert_eq(expected_u0.ury, 24.0 + 110.0)
  assert_eq(s.annotations(p0.page_id)[0].rect, expected_u0)
  // Move and delete annotation.
  let moved_vis : @model.PdfRect = {
    llx: 25.0,
    lly: 35.0,
    urx: 145.0,
    ury: 75.0,
  }
  ignore(s.move_annotation(p0.page_id, a_free, moved_vis))
  ignore(s.delete_annotation(p0.page_id, a_text))
  assert_eq(s.annotations(p0.page_id).length(), 2)
  assert_eq(s.annotations(p1.page_id).length(), 1)
  assert_eq(s.annotations(p1.page_id)[0].id, a_sq)

  // Interactive AcroForm filling + guards.
  let fields = s.form_fields()
  assert_eq(fields.length(), 6)
  ignore(s.set_form_field("person.name", "Jane Doe"))
  ignore(s.set_form_field("agree", "Yes"))
  ignore(s.set_form_field("plan", "Enterprise"))
  // Read-only, invalid choice, pushbutton must fail cleanly.
  let ro_err : Result[@base.VersionId, @model.PdfError] = Ok(
    s.set_form_field("locked", "Hack"),
  ) catch {
    err => Err(err)
  }
  guard ro_err is Err(@model.PermissionDenied(..)) else {
    fail("expected PermissionDenied for read-only form field")
  }
  let bad_opt : Result[@base.VersionId, @model.PdfError] = Ok(
    s.set_form_field("plan", "InvalidTier"),
  ) catch {
    err => Err(err)
  }
  guard bad_opt is Err(@model.InvalidTarget(..)) else {
    fail("expected InvalidTarget for invalid choice option")
  }
  let push_err : Result[@base.VersionId, @model.PdfError] = Ok(
    s.set_form_field("submit", "Click"),
  ) catch {
    err => Err(err)
  }
  guard push_err is Err(@model.InvalidTarget(..)) else {
    fail("expected InvalidTarget for pushbutton field")
  }

  // Transaction log replay verification across all new ops.
  let log = s.export_tx_log()
  let head = s.state_snapshot()
  let (replayed, replayed_id) = @edit.PdfEditor::replay_and_verify(
    s.baseline_state(),
    s.baseline_identity(),
    log,
    expected_head_id=head.state_identity(),
  )
  assert_eq(replayed_id, head.state_identity())
  assert_eq(replayed.page_count(), 2)
  assert_eq(replayed.form_field("person.name").unwrap().value, "Jane Doe")
  assert_eq(replayed.form_field("agree").unwrap().value, "Yes")
  assert_eq(replayed.form_field("plan").unwrap().value, "Enterprise")

  // Simulate primary save failure -> original readable, dirty stays true, Save Copy succeeds!
  let primary_req = s.begin_save(
    target=@common.SaveTarget::Primary("primary:org-form.pdf"),
  )
  let fail_receipt = @common.SaveReceipt::new(
    request_seq=primary_req.request_seq(),
    doc_id=primary_req.doc_id(),
    source_id=primary_req.source_id(),
    target=primary_req.target(),
    version_id=primary_req.version_id(),
    content_hash=primary_req.content_hash(),
    outcome=@common.SaveOutcome::Failed(reason="disk full"),
  )
  guard s.confirm_save(fail_receipt) is @common.AckResult::StillDirty(..) else {
    fail("expected StillDirty on failed primary save")
  }
  assert_true(s.is_dirty())
  let copy_req = s.begin_save(
    target=@common.SaveTarget::Copy("copy:fallback.pdf"),
  )
  let saved = copy_req.output_bytes()
  assert_prefix_preserved(orig, saved)

  // Reopen saved output and independently verify pages, inherited boxes/rotations/resources,
  // annotations with /AP /N Form XObjects, unrelated /Link preserved, and AcroForm values + /AP!
  let re = @pdf.PdfSdkSession::open_bytes(saved)
  assert_eq(re.page_count(), 2)
  let rp0 = re.page_at(0).unwrap()
  let rp1 = re.page_at(1).unwrap()
  assert_eq(rp0.effective_rotate, 270)
  assert_eq(rp1.effective_rotate, 90)
  assert_eq(rp0.crop_box.unwrap().llx, 18.0)
  assert_eq(rp1.crop_box.unwrap().ury, 768.0)
  assert_eq(rp0.resources_ref, Some({ obj_num: 8, gen_num: 0, }))
  assert_eq(rp1.resources_ref, Some({ obj_num: 8, gen_num: 0, }))
  assert_eq(re.annotations(rp0.page_id).length(), 1)
  assert_eq(re.annotations(rp1.page_id).length(), 2)
  // Verify FreeText /AP /N contains exact drawn text.
  let freetext_annot = re.annotations(rp1.page_id)[0]
  assert_eq(freetext_annot.subtype, @model.FreeText)
  assert_eq(freetext_annot.contents, "Rotated FreeText")
  let ft_dict = re.resolve_object(freetext_annot.obj_ref.unwrap())
  let ft_ap_ref = ft_dict
    .dict_get("AP")
    .unwrap()
    .dict_get("N")
    .unwrap()
    .as_ref()
    .unwrap()
  let ft_ap_val = re.resolve_object(ft_ap_ref)
  assert_eq(ft_ap_val.dict_get("Subtype"), Some(@model.Name("Form")))
  let ft_ap_bytes = re.decode_stream(ft_ap_val)
  assert_true(bytes_contain_ascii(ft_ap_bytes, "(Rotated FreeText) Tj"))
  // Verify unrelated /Link annotation ref 11 0 R survived inside page 1's /Annots!
  let p1_dict = re.resolve_object(rp1.obj_ref)
  let p1_annots = p1_dict.dict_get("Annots").unwrap().as_array().unwrap()
  let mut saw_link = false
  for el in p1_annots {
    if el == @model.Ref({ obj_num: 11, gen_num: 0, }) {
      saw_link = true
    }
  }
  assert_true(saw_link)
  // Verify filled AcroForm fields, /NeedAppearances preserved, and /AP /N streams match values!
  assert_eq(re.form_fields().length(), 6)
  let name_f = re
    .form_fields()
    .iter()
    .find_first(f => f.name == "person.name")
    .unwrap()
  assert_eq(name_f.value, "Jane Doe")
  let name_dict = re.resolve_object(name_f.obj_ref)
  let name_ap_ref = name_dict
    .dict_get("AP")
    .unwrap()
    .dict_get("N")
    .unwrap()
    .as_ref()
    .unwrap()
  let name_ap_bytes = re.decode_stream(re.resolve_object(name_ap_ref))
  assert_true(bytes_contain_ascii(name_ap_bytes, "(Jane Doe) Tj"))
  let agree_f = re
    .form_fields()
    .iter()
    .find_first(f => f.name == "agree")
    .unwrap()
  assert_eq(agree_f.value, "Yes")
  let agree_dict = re.resolve_object(agree_f.obj_ref)
  assert_eq(agree_dict.dict_get("AS"), Some(@model.Name("Yes")))
  assert_eq(agree_dict.dict_get("V"), Some(@model.Name("Yes")))
  let plan_f = re
    .form_fields()
    .iter()
    .find_first(f => f.name == "plan")
    .unwrap()
  assert_eq(plan_f.value, "Enterprise")
  let af_dict = re.resolve_object({ obj_num: 10, gen_num: 0, })
  assert_eq(af_dict.dict_get("NeedAppearances"), Some(@model.Bool(true)))
}

///|
test "OP-PDF-003: coordinate round-trip across 0/90/180/270 rotations and XRef-stream page reorder + annotation" {
  let box : @model.PdfRect = { llx: 18.0, lly: 24.0, urx: 594.0, ury: 768.0, }
  let vis : @model.PdfRect = { llx: 30.0, lly: 40.0, urx: 180.0, ury: 110.0, }
  for rot in [0, 90, 180, 270] {
    let user = @model.visual_rect_to_user_space(vis, box, rot)
    let back = @model.user_space_to_visual_rect(user, box, rot)
    assert_eq(back.llx, vis.llx)
    assert_eq(back.lly, vis.lly)
    assert_eq(back.urx, vis.urx)
    assert_eq(back.ury, vis.ury)
  }
  // XRef-stream PDF reorder + annotation incremental save and reopen.
  let orig = build_objstm_xref_stream_pdf()
  let s = @pdf.PdfSdkSession::open_bytes(orig)
  let p1 = s.page_at(1).unwrap()
  ignore(s.move_page(p1.page_id, 0))
  ignore(
    s.add_annotation(
      p1.page_id,
      @model.Highlight,
      { llx: 15.0, lly: 25.0, urx: 95.0, ury: 45.0, },
      "XRef HL",
    ),
  )
  let saved = s.save_incremental_bytes()
  assert_prefix_preserved(orig, saved)
  let re = @pdf.PdfSdkSession::open_bytes(saved)
  assert_eq(re.page_count(), 2)
  assert_eq(re.page_at(0).unwrap().effective_rotate, 90)
  assert_eq(re.page_at(1).unwrap().effective_rotate, 0)
  assert_eq(re.annotations(re.page_at(0).unwrap().page_id).length(), 1)
  assert_eq(re.open_metrics().xref_sections_parsed, 2)
}
