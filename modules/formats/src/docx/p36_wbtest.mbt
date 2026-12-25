///|
test "p36 docx outline, scope reading, deterministic audit, and batch trackingAuthor override" {
  let body = "<w:p><w:pPr><w:pStyle w:val=\"Heading1\"/></w:pPr><w:r><w:t>Title</w:t></w:r></w:p>" +
    "<w:p><w:pPr><w:pStyle w:val=\"Heading3\"/></w:pPr><w:r><w:t>Skipped Level</w:t></w:r></w:p>" +
    "<w:p><w:fldSimple w:instr=\"REF MissingBookmark\" w:dirty=\"true\"><w:r><w:t>?</w:t></w:r></w:fldSimple></w:p>" +
    "<w:p><w:r><w:t>AlphaBeta</w:t></w:r></w:p>"
  let session = p33_build_docx(body)
  defer session.close()

  let outline = session.outline(0)
  guard outline is { "counts": Object(counts), .. } else {
    fail("outline missing counts")
  }
  assert_eq(counts.get("paragraphs"), Some(Json(4)))

  // Nonexistent bookmark rejected with not-found.
  let missing_bm = try {
    ignore(session.read_scope(0, bookmark=Some("DoesNotExist")))
    false
  } catch {
    @failure.Failure(code="not-found", ..) => true
    _ => false
  }
  assert_true(missing_bm)

  // Deterministic audit detects heading jump, broken bookmark, and stale field.
  let a1 = session.audit(0)
  let a2 = session.audit(0)
  assert_eq(a1.stringify(), a2.stringify())
  guard a1 is { "findings": Array(findings), .. } else {
    fail("audit missing findings")
  }
  let codes : Array[String] = []
  for f in findings {
    if f is Object(fm) && fm.get("code") is Some(String(c)) {
      codes.push(c)
    }
  }
  assert_true(codes.contains("heading-level-jump"))
  assert_true(codes.contains("broken-bookmark"))
  assert_true(codes.contains("stale-field"))

  // Explicit trackingAuthor on execute_batch records w:ins attributed to AI without toggling live session tracking.
  let rev0 = session.current_revision()
  let tracking_before = session.tracking(rev0)
  guard tracking_before is { "enabled": False, .. } else {
    fail("expected live tracking disabled before batch")
  }
  let tree = WordTree::new(session.document())
  let body_node = tree.child(0, "body").unwrap()
  let p_ids : Array[Int32] = []
  for cid in tree.children.get(body_node).unwrap_or([]) {
    if tree.nodes[cid].name == "p" {
      p_ids.push(cid)
    }
  }
  let p_id = p_ids[3]
  let cmds : Array[Json] = [
    {
      "operation": Json("selectDocx"),
      "selection": {
        "anchor": { "paragraph": Json(p_id), "offset": Json(0) },
        "focus": { "paragraph": Json(p_id), "offset": Json(5) },
      },
    },
    { "operation": Json("insertText"), "text": Json("Gamma") },
  ]
  let probe = @layout.TextProbe::new()
  let res = session.execute_batch(
    rev0,
    "ai-fix",
    cmds,
    probe,
    Map([]),
    tracking_author=Some("AI Assistant"),
    tracking_date=Some("2026-12-23T00:00:00Z"),
  )
  if !res.committed || !res.changed || res.error is Some(_) {
    fail("batch failed: \{ToJson::to_json(res).stringify()}")
  }
  let tracking_after = session.tracking(res.revision)
  guard tracking_after is { "enabled": False, .. } else {
    fail("expected live tracking to stay disabled after batch")
  }
  let revs = session.revisions(res.revision)
  guard revs is { "items": Array(rev_items), .. } else {
    fail("missing revisions")
  }
  assert_true(!rev_items.is_empty())
  let mut saw_ai_author = false
  for item in rev_items {
    if item is Object(rm) && rm.get("author") == Some(Json("AI Assistant")) {
      saw_ai_author = true
    }
  }
  assert_true(saw_ai_author)
}
