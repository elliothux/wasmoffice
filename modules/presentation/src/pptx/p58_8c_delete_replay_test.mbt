///|
/// P1-07 tests for unified PPTX `delete_slide` affected-source hydration and
/// domain-level replayable-baseline preconditions.

///|
fn t8c_build_p1_07_linked_deck(
  extra_independent_slides~ : Int32 = 0,
) -> Bytes raise @base.CoreError {
  let slide1_body = "<p:sp>" +
    "<p:nvSpPr><p:cNvPr id=\"2\" name=\"JumpBtn\"><a:hlinkClick r:id=\"rId2\" action=\"ppaction://hlinksldjump\"/></p:cNvPr><p:cNvSpPr txBox=\"1\"/><p:nvPr/></p:nvSpPr>" +
    "<p:spPr><a:xfrm><a:off x=\"100\" y=\"200\"/><a:ext cx=\"3000\" cy=\"1000\"/></a:xfrm></p:spPr>" +
    "<p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:t>Cold Jump Source</a:t></a:r></a:p></p:txBody></p:sp>"
  let slide1_xml = wrap_slide_xml(slide1_body)
  let slide2_xml = wrap_slide_xml(make_sp_xml(2U, "Target", "Slide B Target"))
  let slides : Array[(String, Array[(String, String, String, Bool)])] = [
    (
      slide1_xml,
      [
        (
          "rId2", "http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide",
          "slide2.xml", false,
        ),
        (
          "rIdWeb", "http://schemas.openxmlformats.org/officeDocument/2006/relationships/hyperlink",
          "https://example.com", true,
        ),
      ],
    ),
    (slide2_xml, []),
  ]
  for i in 0..<extra_independent_slides {
    let n = i + 3
    slides.push(
      (wrap_slide_xml(make_sp_xml(2U, "Ind\{n}", "Independent \{n}")), []),
    )
  }
  build_test_pptx_bytes(slides)
}

///|
test "P1-07 codec: cold delete_slide of linked target -> load -> set_shape_text -> save/reopen -> replay_and_verify passes" {
  let raw = t8c_build_p1_07_linked_deck(extra_independent_slides=2)
  let (c, ed) = @pptx.PptxContainer::open_bytes(raw)
  inspect(c.open_metrics().decoded_slide_parts, content="0")
  let s1_id = ed.state().slide_at(0).unwrap().slide_id
  let s2_id = ed.state().slide_at(1).unwrap().slide_id
  let s3_id = ed.state().slide_at(2).unwrap().slide_id
  inspect(ed.state().slide_by_id(s1_id).unwrap().loaded is None, content="true")
  inspect(ed.state().slide_by_id(s2_id).unwrap().loaded is None, content="true")
  inspect(ed.state().slide_by_id(s3_id).unwrap().loaded is None, content="true")
  // Cold codec delete of linked target slide2 hydrates ONLY affected slide1 (never slide2/slide3/slide4).
  ignore(c.delete_slide(ed, s2_id))
  inspect(c.open_metrics().decoded_slide_parts, content="1")
  inspect(ed.state().slide_by_id(s3_id).unwrap().loaded is None, content="true")
  let base_s1 = ed.baseline_state().slide_by_id(s1_id).unwrap().loaded.unwrap()
  inspect(base_s1.rels.iter().any(r => r.id == "rId2"), content="true")
  inspect(base_s1.rels.iter().any(r => r.id == "rIdWeb"), content="true")
  // Load source slide in post-delete head and edit its text.
  let loaded_s1 = t8c_load_and_hydrate(c, ed, 0)
  inspect(loaded_s1.rels.iter().any(r => r.id == "rId2"), content="false")
  inspect(loaded_s1.rels.iter().any(r => r.id == "rIdWeb"), content="true")
  let edited_text = ReadOnlyArray::from_array(["Edited After Cold Link Delete"])
  let st_edited = ed.set_shape_text(s1_id, 2U, edited_text)
  // Save & reopen cleanly with stripped dead link + edited text.
  let (saved, _) = c.save(st_edited)
  let opc = @opc.OpcPackage::open_bytes(saved)
  inspect(opc.has_part("ppt/slides/slide2.xml"), content="false")
  let saved_xml = @utf8.decode(opc.read_part("ppt/slides/slide1.xml"))
  inspect(saved_xml.contains("Edited After Cold Link Delete"), content="true")
  inspect(saved_xml.contains("rId2"), content="false")
  let saved_rels = @utf8.decode(
    opc.read_part("ppt/slides/_rels/slide1.xml.rels"),
  )
  inspect(saved_rels.contains("Id=\"rId2\""), content="false")
  inspect(saved_rels.contains("Id=\"rIdWeb\""), content="true")
  let (c_re, ed_re) = @pptx.PptxContainer::open_bytes(saved)
  inspect(ed_re.state().slide_count(), content="3")
  let (re_s1, _) = c_re.load_slide(ed_re.state(), 0)
  assert_eq(re_s1.shape_by_id(2U).unwrap().paragraphs, edited_text)
  inspect(re_s1.rels.iter().any(r => r.id == "rId2"), content="false")
  inspect(re_s1.rels.iter().any(r => r.id == "rIdWeb"), content="true")
  // Deterministic replay from baseline MUST pass and match head StateIdentity!
  let head = ed.snapshot().state_identity()
  let (replayed, replayed_id) = @edit.PresentationSession::replay_and_verify(
    ed.baseline_state(),
    ed.baseline_identity(),
    ed.export_tx_log(),
    expected_head_id=head,
  )
  inspect(replayed_id == head, content="true")
  let rep_s1 = replayed.slide_by_id(s1_id).unwrap().loaded.unwrap()
  assert_eq(rep_s1.shape_by_id(2U).unwrap().paragraphs, edited_text)
  inspect(rep_s1.rels.iter().any(r => r.id == "rId2"), content="false")
  inspect(rep_s1.rels.iter().any(r => r.id == "rIdWeb"), content="true")
}

///|
test "P1-07 codec: warm pre-loaded source + cold delete -> undo -> load -> redo -> edit -> replay_and_verify passes" {
  let raw = t8c_build_p1_07_linked_deck()
  let (c, ed) = @pptx.PptxContainer::open_bytes(raw)
  let s1_id = ed.state().slide_at(0).unwrap().slide_id
  let s2_id = ed.state().slide_at(1).unwrap().slide_id
  // Warm pre-load slide1 while keeping slide2 unloaded.
  let warm_s1 = t8c_load_and_hydrate(c, ed, 0)
  inspect(warm_s1.rels.iter().any(r => r.id == "rId2"), content="true")
  inspect(ed.state().slide_by_id(s2_id).unwrap().loaded is None, content="true")
  // When source slide1 is already warm-loaded, prepare_delete_slide emits zero redundant hydrations.
  let preview = c.prepare_delete_slide(ed.state(), s2_id)
  inspect(preview.hydrated_affected_slides.is_empty(), content="true")
  // Cold delete slide2.
  ignore(c.delete_slide(ed, s2_id))
  inspect(ed.state().slide_count(), content="1")
  inspect(
    ed.state().slide_by_id(s1_id).unwrap().loaded
    .unwrap()
    .rels.iter()
    .any(r => r.id == "rId2"),
    content="false",
  )
  // Undo -> load both slides -> verify original target and hyperlink restored.
  inspect(ed.undo() is Some(_), content="true")
  inspect(ed.state().slide_count(), content="2")
  let loaded_s2 = t8c_load_and_hydrate(c, ed, 1)
  assert_eq(
    loaded_s2.shape_by_id(2U).unwrap().paragraphs,
    ReadOnlyArray::from_array(["Slide B Target"]),
  )
  let loaded_s1_undo = t8c_load_and_hydrate(c, ed, 0)
  inspect(loaded_s1_undo.rels.iter().any(r => r.id == "rId2"), content="true")
  // Redo -> edit slide1 -> save/reopen -> replay_and_verify passes!
  inspect(ed.redo() is Some(_), content="true")
  inspect(ed.state().slide_count(), content="1")
  let edited_text = ReadOnlyArray::from_array(["Warm Undo Redo Edited"])
  let st_edited = ed.set_shape_text(s1_id, 2U, edited_text)
  let head = ed.snapshot().state_identity()
  let (replayed, replayed_id) = @edit.PresentationSession::replay_and_verify(
    ed.baseline_state(),
    ed.baseline_identity(),
    ed.export_tx_log(),
    expected_head_id=head,
  )
  inspect(replayed_id == head, content="true")
  let rep_s1 = replayed.slide_by_id(s1_id).unwrap().loaded.unwrap()
  assert_eq(rep_s1.shape_by_id(2U).unwrap().paragraphs, edited_text)
  inspect(rep_s1.rels.iter().any(r => r.id == "rId2"), content="false")
  let (saved, _) = c.save(st_edited)
  let (c_re, ed_re) = @pptx.PptxContainer::open_bytes(saved)
  inspect(ed_re.state().slide_count(), content="1")
  let (re_s1, _) = c_re.load_slide(ed_re.state(), 0)
  assert_eq(re_s1.shape_by_id(2U).unwrap().paragraphs, edited_text)
  inspect(re_s1.rels.iter().any(r => r.id == "rId2"), content="false")
}

///|
test "P1-07 edit/codec: direct low-level delete_slide with unloaded removed_slide_rels fails closed with InvalidTarget" {
  let raw = t8c_build_p1_07_linked_deck()
  let (c, ed) = @pptx.PptxContainer::open_bytes(raw)
  let s1_id = ed.state().slide_at(0).unwrap().slide_id
  let s2_id = ed.state().slide_at(1).unwrap().slide_id
  let head_before = ed.snapshot().state_identity()
  let prep = c.prepare_delete_slide(ed.state(), s2_id)
  inspect(prep.hydrated_affected_slides.length(), content="1")
  assert_eq(prep.hydrated_affected_slides[0].0, s1_id)
  // `prepare_delete_slide` alone performs zero mutation of `ed`.
  inspect(ed.state().slide_by_id(s1_id).unwrap().loaded is None, content="true")
  // Direct low-level `ed.delete_slide` on unloaded `s1_id` MUST fail closed with `InvalidTarget`.
  let unloaded_err = try {
    ignore(
      ed.delete_slide(
        s2_id,
        prep.deleted_parts,
        prep.media_external_refs,
        part_overrides=prep.part_overrides,
        removed_slide_rels=prep.removed_slide_rels,
      ),
    )
    None
  } catch {
    e => Some(e)
  }
  match unloaded_err {
    Some(@base.InvalidTarget(reason~)) =>
      inspect(reason.contains("is not loaded yet"), content="true")
    _ => fail("expected InvalidTarget when removed_slide_rels target is unloaded")
  }
  inspect(ed.state().slide_count(), content="2")
  inspect(ed.snapshot().state_identity() == head_before, content="true")
  inspect(ed.can_undo(), content="false")
  inspect(ed.export_tx_log().entries.is_empty(), content="true")
  // Missing target slide in `removed_slide_rels` also fails closed with `InvalidTarget`.
  let missing_err = try {
    ignore(
      ed.delete_slide(
        s2_id,
        prep.deleted_parts,
        prep.media_external_refs,
        removed_slide_rels=ReadOnlyArray::from_array([
          (@base.NodeId::new(9999UL), ReadOnlyArray::from_array(["rId2"])),
        ]),
      ),
    )
    None
  } catch {
    e => Some(e)
  }
  match missing_err {
    Some(@base.InvalidTarget(reason~)) =>
      inspect(reason.contains("slide not found"), content="true")
    _ => fail("expected InvalidTarget when removed_slide_rels target is missing")
  }
  inspect(ed.state().slide_count(), content="2")
  inspect(ed.snapshot().state_identity() == head_before, content="true")
  // Subsequent authoritative `c.delete_slide(ed, s2_id)` succeeds cleanly and stays replayable!
  ignore(c.delete_slide(ed, s2_id))
  ignore(
    ed.set_shape_text(
      s1_id,
      2U,
      ReadOnlyArray::from_array(["Recovered After Rejection"]),
    ),
  )
  let head_after = ed.snapshot().state_identity()
  let (_, replayed_id) = @edit.PresentationSession::replay_and_verify(
    ed.baseline_state(),
    ed.baseline_identity(),
    ed.export_tx_log(),
    expected_head_id=head_after,
  )
  inspect(replayed_id == head_after, content="true")
}

///|
test "P1-07 codec: PptxContainer::delete_slide enforces permissions, budget, cancel, and keeps independent deletes zero-decode" {
  let raw = t8c_build_p1_07_linked_deck(extra_independent_slides=1)
  let (c, ed) = @pptx.PptxContainer::open_bytes(raw)
  let s2_id = ed.state().slide_at(1).unwrap().slide_id
  let s3_id = ed.state().slide_at(2).unwrap().slide_id
  let head_before = ed.snapshot().state_identity()
  // 1. Missing EditStructure permission rejects before decoding or mutating.
  let content_only = @base.PermissionSet::none().grant(
    @base.Permission::EditContent,
  )
  let perm_err = try {
    ignore(c.delete_slide(ed, s2_id, permissions=content_only))
    None
  } catch {
    e => Some(e)
  }
  inspect(perm_err is Some(@base.PermissionDenied(..)), content="true")
  inspect(c.open_metrics().decoded_slide_parts, content="0")
  // 2. Cancelled token rejects before decoding or mutating.
  let cancelled = @base.CancellationToken::new()
  cancelled.cancel(reason="test-cancel")
  let cancel_err = try {
    ignore(c.delete_slide(ed, s2_id, cancel=cancelled))
    None
  } catch {
    e => Some(e)
  }
  inspect(cancel_err is Some(@base.Cancelled(..)), content="true")
  inspect(c.open_metrics().decoded_slide_parts, content="0")
  // 3. Zero-ops budget rejects before decoding or mutating.
  let zero_ops = @base.Budget::new(
    max_ops=0,
    max_nodes=100,
    max_bytes=1024,
    max_resources=16,
  )
  let budget_err = try {
    ignore(c.delete_slide(ed, s2_id, budget=zero_ops))
    None
  } catch {
    e => Some(e)
  }
  inspect(budget_err is Some(@base.BudgetExceeded(..)), content="true")
  inspect(c.open_metrics().decoded_slide_parts, content="0")
  inspect(ed.snapshot().state_identity() == head_before, content="true")
  // 4. Deleting independent slide3 (no inbound hyperlinks) keeps decoded_slide_parts == 0!
  ignore(c.delete_slide(ed, s3_id))
  inspect(c.open_metrics().decoded_slide_parts, content="0")
  inspect(ed.state().slide_count(), content="2")
}
