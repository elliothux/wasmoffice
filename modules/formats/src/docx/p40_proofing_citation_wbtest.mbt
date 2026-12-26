///|
fn p40_body_paragraph_ids(
  session : Session,
) -> Array[Int32] raise @failure.Failure {
  let tree = WordTree::new(session.document())
  let body = tree.child(0, "body").unwrap()
  let ids : Array[Int32] = []
  for id in tree.descendants(body) {
    let node = tree.nodes[id]
    if node.uri == word_uri && node.name == "p" {
      ids.push(id)
    }
  }
  ids
}

///|
fn p40_default_citation(
  source_id : String,
  tag~ : String? = None,
  author~ : String = "Knuth, Donald",
  title~ : String = "The Art of Computer Programming",
  year~ : String = "1997",
  display_text~ : String = "(Knuth, 1997)",
  allow_fallback~ : Bool = false,
) -> ProviderCitationInput {
  {
    sourceId: source_id,
    tag,
    kind: Some("Book"),
    author,
    title,
    year,
    publisher: "Addison-Wesley",
    url: "https://example.org/taocp",
    displayText: display_text,
    allowStaticFallback: allow_fallback,
  }
}

///|
fn p40_parse_segments(frag : Json) -> Array[ProofingOffsetSegment] raise {
  guard frag is { "segments": Array(items), .. } else {
    fail("fragment missing segments")
  }
  items.map(item => @json.from_json(item))
}

///|
test "p40 proofing scope isolation, language detection, combining marks, CJK, and emoji" {
  let secret = "CONFIDENTIAL_UNSELECTED_TEXT"
  let body = "<w:p><w:pPr><w:rPr><w:lang w:val=\"en-US\" w:eastAsia=\"zh-CN\"/></w:rPr></w:pPr>" +
    "<w:r><w:t>cafe\u0301 你好世界 𝄞</w:t></w:r></w:p>" +
    "<w:p><w:r><w:t>\{secret}</w:t></w:r></w:p>"
  let session = p33_build_docx(body)
  defer session.close()
  let p_ids = p40_body_paragraph_ids(session)
  let p0 = p_ids[0]

  // Missing scope must be rejected (never dumps full document).
  let missing_scope = try {
    ignore(session.prepare_proofing_scope(0))
    false
  } catch {
    @failure.Failure(code="invalid-operation", ..) => true
    _ => false
  }
  assert_true(missing_scope)

  // Oversized paragraph/char budget rejected.
  let over_budget = try {
    ignore(
      session.prepare_proofing_scope(0, paragraph_ids=Some([p0]), max_chars=4),
    )
    false
  } catch {
    @failure.Failure(code="limit-exceeded", ..) => true
    _ => false
  }
  assert_true(over_budget)

  // Selecting only a Chinese substring never leaks unselected prefix/suffix or paragraph 2.
  let sel : Selection = {
    anchor: {
      paragraph: p0,
      offset: 6,
      affinity: "after",
      bidiLevel: None,
      frameStart: None,
    },
    focus: {
      paragraph: p0,
      offset: 10,
      affinity: "before",
      bidiLevel: None,
      frameStart: None,
    },
  }
  ignore(session.select(0, sel))
  let scoped = session.prepare_proofing_scope(
    0,
    request_id=Some("req-cjk-1"),
    use_selection=true,
  )
  assert_true(!scoped.stringify().contains(secret))
  assert_true(!scoped.stringify().contains("cafe"))
  guard scoped
    is {
      "requestId": String("req-cjk-1"),
      "language": String("zh-CN"),
      "fragments": Array([frag]),
      ..
    } else {
    fail("unexpected proofing scope: \{scoped.stringify()}")
  }
  guard frag
    is { "fragmentId": String(fid), "text": String("你好世界"), .. } else {
    fail("unexpected fragment: \{frag.stringify()}")
  }
  let segments = p40_parse_segments(frag)
  // Validate suggestion inside the slice maps fragment [1, 3) -> doc [7, 9) ("好世").
  let val = session.validate_proofing_suggestions(
    0,
    [{ fragmentId: fid, paragraphId: p0, segments, }],
    [
      {
        id: "s1",
        fragmentId: fid,
        startUtf16: 1,
        endUtf16: 3,
        originalText: "好世",
        replacement: "世界",
        kind: Some("grammar"),
        message: Some("Check wording"),
      },
    ],
    request_id=Some("req-cjk-1"),
  )
  guard val
    is {
      "suggestions": Array(
        [
          {
            "valid": True,
            "docStartUtf16": Number(7.0, ..),
            "docEndUtf16": Number(9.0, ..),
            "conflictGroup": Null,
            ..
          },
        ],
      ),
      ..
    } else {
    fail("unexpected cjk validation: \{val.stringify()}")
  }

  // Full paragraph scope tests combining mark e\u0301 at [3,5) and surrogate pair 𝄞 at [11,13).
  let full = session.prepare_proofing_scope(0, paragraph_ids=Some([p0]))
  assert_true(!full.stringify().contains(secret))
  guard full is { "fragments": Array([full_frag]), .. } else {
    fail("expected single fragment")
  }
  guard full_frag is { "fragmentId": String(full_fid), .. } else {
    fail("missing fragmentId")
  }
  let full_segments = p40_parse_segments(full_frag)
  let grapheme_val = session.validate_proofing_suggestions(
    0,
    [{ fragmentId: full_fid, paragraphId: p0, segments: full_segments, }],
    [
      {
        id: "bad-comb",
        fragmentId: full_fid,
        startUtf16: 4,
        endUtf16: 5,
        originalText: "\u0301",
        replacement: "",
        kind: None,
        message: None,
      },
      {
        id: "bad-surr",
        fragmentId: full_fid,
        startUtf16: 11,
        endUtf16: 12,
        originalText: "",
        replacement: "?",
        kind: None,
        message: None,
      },
      {
        id: "good-comb",
        fragmentId: full_fid,
        startUtf16: 3,
        endUtf16: 5,
        originalText: "e\u0301",
        replacement: "é",
        kind: None,
        message: None,
      },
    ],
  )
  guard grapheme_val is { "suggestions": Array(items), .. } else {
    fail("missing validated suggestions")
  }
  assert_eq(items.length(), 3)
  guard items[0]
    is { "valid": False, "reasonCode": String("invalid-position"), .. } else {
    fail("expected combining split rejection: \{items[0].stringify()}")
  }
  guard items[1]
    is { "valid": False, "reasonCode": String("invalid-position"), .. } else {
    fail("expected surrogate split rejection: \{items[1].stringify()}")
  }
  guard items[2]
    is {
      "valid": True,
      "docStartUtf16": Number(3.0, ..),
      "docEndUtf16": Number(5.0, ..),
      ..
    } else {
    fail("expected whole combining cluster valid: \{items[2].stringify()}")
  }

  // Apply splitting combining character must reject with ZERO mutation.
  let split_apply = try {
    ignore(session.apply_proofing_suggestion(0, p0, 4, 5, "\u0301", ""))
    false
  } catch {
    @failure.Failure(code="invalid-position", ..) => true
    _ => false
  }
  assert_true(split_apply)
  assert_eq(session.current_revision(), 0)
  assert_true(session.history.is_empty())

  // Valid apply + undo + redo.
  let applied = session.apply_proofing_suggestion(0, p0, 3, 5, "e\u0301", "é")
  guard applied is { "revision": Number(1.0, ..), "canUndo": True, .. } else {
    fail("expected revision 1 after apply: \{applied.stringify()}")
  }
  let after_text = WordTree::new(session.document()).paragraph_plain_text(p0)
  assert_eq(after_text, "café 你好世界 𝄞")

  let undone = session.undo_edit(1)
  guard undone is { "revision": Number(2.0, ..), "canRedo": True, .. } else {
    fail("expected revision 2 after undo")
  }
  assert_eq(
    WordTree::new(session.document()).paragraph_plain_text(p0),
    "cafe\u0301 你好世界 𝄞",
  )

  let redone = session.redo_edit(2)
  guard redone is { "revision": Number(3.0, ..), .. } else {
    fail("expected revision 3 after redo")
  }
  assert_eq(
    WordTree::new(session.document()).paragraph_plain_text(p0),
    "café 你好世界 𝄞",
  )

  // Stale revision and mismatched originalText rejected with zero mutation.
  let stale = try {
    ignore(session.validate_proofing_suggestions(0, [], []))
    false
  } catch {
    @failure.Failure(code="stale-revision", ..) => true
    _ => false
  }
  assert_true(stale)
  let mismatch = try {
    ignore(session.apply_proofing_suggestion(3, p0, 0, 4, "WRONG", "cafe"))
    false
  } catch {
    @failure.Failure(code="stale-content", ..) => true
    _ => false
  }
  assert_true(mismatch)
  assert_eq(session.current_revision(), 3)
}

///|
test "p40 proofing overlap grouping, dedup, protected controls, and tracked apply" {
  let body = "<w:p><w:r><w:t>Hello world today</w:t></w:r></w:p>" +
    "<w:p><w:sdt><w:sdtPr><w:lock w:val=\"contentLocked\"/><w:text/></w:sdtPr>" +
    "<w:sdtContent><w:r><w:t>Locked value</w:t></w:r></w:sdtContent></w:sdt></w:p>"
  let session = p33_build_docx(body)
  defer session.close()
  let p_ids = p40_body_paragraph_ids(session)
  let p0 = p_ids[0]
  let p_locked = p_ids[1]

  let scope = session.prepare_proofing_scope(
    0,
    paragraph_ids=Some([p0, p_locked]),
  )
  guard scope is { "fragments": Array([f0, f_lock]), .. } else {
    fail("expected 2 fragments")
  }
  guard f0 is { "fragmentId": String(fid0), "editable": True, .. } else {
    fail("expected editable p0: \{f0.stringify()}")
  }
  guard f_lock
    is {
      "fragmentId": String(fid_lock),
      "editable": False,
      "protectedReason": String(lock_reason),
      ..
    } &&
    !lock_reason.is_empty() else {
    fail("expected locked control metadata: \{f_lock.stringify()}")
  }
  let res = session.validate_proofing_suggestions(
    0,
    [
      { fragmentId: fid0, paragraphId: p0, segments: p40_parse_segments(f0), },
      {
        fragmentId: fid_lock,
        paragraphId: p_locked,
        segments: p40_parse_segments(f_lock),
      },
    ],
    [
      {
        id: "dup-a",
        fragmentId: fid0,
        startUtf16: 0,
        endUtf16: 5,
        originalText: "Hello",
        replacement: "Hi",
        kind: None,
        message: None,
      },
      {
        id: "dup-b",
        fragmentId: fid0,
        startUtf16: 0,
        endUtf16: 5,
        originalText: "Hello",
        replacement: "Hi",
        kind: None,
        message: None,
      },
      {
        id: "ov-2",
        fragmentId: fid0,
        startUtf16: 3,
        endUtf16: 11,
        originalText: "lo world",
        replacement: "low",
        kind: None,
        message: None,
      },
      {
        id: "disjoint",
        fragmentId: fid0,
        startUtf16: 12,
        endUtf16: 17,
        originalText: "today",
        replacement: "tomorrow",
        kind: None,
        message: None,
      },
      {
        id: "locked",
        fragmentId: fid_lock,
        startUtf16: 0,
        endUtf16: 6,
        originalText: "Locked",
        replacement: "Open",
        kind: None,
        message: None,
      },
    ],
  )
  guard res
    is {
      "duplicateCount": Number(1.0, ..),
      "droppedDuplicates": Array(
        [{ "id": String("dup-b"), "duplicateOf": String("dup-a"), .. }],
      ),
      "conflictGroups": Array(
        [
          {
            "groupId": String(group_id),
            "suggestionIds": Array([String("dup-a"), String("ov-2")]),
            ..
          },
        ],
      ),
      "suggestions": Array(items),
      ..
    } else {
    fail("unexpected overlap/dedup result: \{res.stringify()}")
  }
  assert_eq(items.length(), 4)
  guard items[0] is { "conflictGroup": String(g0), "valid": True, .. } &&
    g0 == group_id else {
    fail("dup-a missing conflictGroup")
  }
  guard items[1] is { "conflictGroup": String(g1), "valid": True, .. } &&
    g1 == group_id else {
    fail("ov-2 missing conflictGroup")
  }
  guard items[2] is { "conflictGroup": Null, "valid": True, .. } else {
    fail("disjoint should have null conflictGroup")
  }
  guard items[3]
    is { "valid": False, "reasonCode": String("protected-content"), .. } else {
    fail("locked control should be rejected: \{items[3].stringify()}")
  }

  // Applying to locked control raises protected-content with zero mutation.
  let locked_apply = try {
    ignore(
      session.apply_proofing_suggestion(0, p_locked, 0, 6, "Locked", "Open"),
    )
    false
  } catch {
    @failure.Failure(code="protected-content", ..) => true
    _ => false
  }
  assert_true(locked_apply)
  assert_eq(session.current_revision(), 0)
  assert_true(session.history.is_empty())

  // Tracked apply records w:ins/w:del without enabling live session tracking.
  let tracked = session.apply_proofing_suggestion(
    0,
    p0,
    0,
    5,
    "Hello",
    "Greetings",
    track_author=Some("Proof Bot"),
    track_date=Some("2026-12-25T10:00:00Z"),
  )
  guard tracked is { "revision": Number(1.0, ..), .. } else {
    fail("expected revision 1 after tracked apply")
  }
  guard session.tracking(1) is { "enabled": False, .. } else {
    fail("live tracking must remain disabled")
  }
  let revs = session.revisions(1)
  assert_true(revs.stringify().contains("Proof Bot"))
  ignore(session.undo_edit(1))
  assert_eq(
    WordTree::new(session.document()).paragraph_plain_text(p0),
    "Hello world today",
  )
}

///|
test "p40 provider citation atomic undo/redo, sourceId dedup, roundtrip, and static fallback" {
  let body = "<w:p><w:r><w:t>Intro </w:t></w:r></w:p>" +
    "<w:p><w:r><w:t>After </w:t></w:r></w:p>" +
    "<w:p><w:hyperlink r:id=\"h1\"><w:r><w:t>link</w:t></w:r></w:hyperlink></w:p>"
  let rels = "<Relationship Id=\"h1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/hyperlink\" Target=\"https://example.org\" TargetMode=\"External\"/>"
  let session = p33_build_docx(body, doc_rels_extra=rels)
  defer session.close()
  let probe = p27_load_probe()
  let profile : Map[String, String] = Map::from_array([
    ("Times New Roman", "preview-sans"),
    ("*", "preview-sans"),
  ])
  let images = @layout.Images::new()
  let p_ids = p40_body_paragraph_ids(session)
  let p0 = p_ids[0]
  let p_link = p_ids[2]

  let pos : Position = {
    paragraph: p0,
    offset: 6,
    affinity: "after",
    bidiLevel: None,
    frameStart: None,
  }
  ignore(session.select(0, { anchor: pos, focus: pos, }))

  // Missing title/author returns updatable: false with warning and no mutation unless allowStaticFallback: true.
  let no_title = p40_default_citation(
    "zotero:empty-1",
    author="",
    title="",
    display_text="[Ref 1]",
  )
  let warn_res = session.insert_provider_citation(
    0,
    no_title,
    probe~,
    profile~,
    images~,
  )
  guard warn_res
    is {
      "inserted": False,
      "updatable": False,
      "warning": String(warning_msg),
      ..
    } &&
    !warning_msg.is_empty() else {
    fail("expected static fallback warning: \{warn_res.stringify()}")
  }
  assert_eq(session.current_revision(), 0)

  // With allowStaticFallback: true inserts static text with warning.
  let fallback_res = session.insert_provider_citation(
    0,
    { ..no_title, allowStaticFallback: true, },
    probe~,
    profile~,
    images~,
  )
  guard fallback_res
    is {
      "inserted": True,
      "updatable": False,
      "insertedText": String("[Ref 1]"),
      "warning": String(fb_warn),
      ..
    } &&
    !fb_warn.is_empty() else {
    fail("expected static fallback insert: \{fallback_res.stringify()}")
  }
  let r1 = session.current_revision()
  assert_eq(r1, 1)
  assert_true(
    WordTree::new(session.document())
    .paragraph_plain_text(p0)
    .contains("[Ref 1]"),
  )
  ignore(session.undo_edit(r1))
  let r2 = session.current_revision()
  assert_eq(
    WordTree::new(session.document()).paragraph_plain_text(p0),
    "Intro ",
  )

  // Hyperlink target cannot host an updatable CITATION field -> warning without mutation.
  let link_pos : Position = {
    paragraph: p_link,
    offset: 2,
    affinity: "after",
    bidiLevel: None,
    frameStart: None,
  }
  ignore(session.select(r2, { anchor: link_pos, focus: link_pos, }))
  let link_res = session.insert_provider_citation(
    r2,
    p40_default_citation("zotero:link-test"),
    probe~,
    profile~,
    images~,
  )
  guard link_res
    is {
      "inserted": False,
      "updatable": False,
      "warning": String(link_warn),
      ..
    } &&
    !link_warn.is_empty() else {
    fail("expected hyperlink field warning: \{link_res.stringify()}")
  }
  assert_eq(session.current_revision(), r2)

  // Insert updatable CITATION field + bibliography source atomically (single undo step!).
  ignore(session.select(r2, { anchor: pos, focus: pos, }))
  let entry = p40_default_citation("zotero:item:KNUTH1997")
  let first = session.insert_provider_citation(
    r2,
    entry,
    probe~,
    profile~,
    images~,
  )
  guard first
    is {
      "inserted": True,
      "updatable": True,
      "deduplicated": False,
      "tag": String(first_tag),
      "warning": String(""),
      ..
    } else {
    fail("expected updatable citation insert: \{first.stringify()}")
  }
  let r3 = session.current_revision()
  assert_eq(r3, r2 + 1)
  assert_true(session.document().source().contains("CITATION"))
  assert_true(session.bibliography_part() is Some(_))

  // Single undo removes both CITATION field and created bibliography part.
  ignore(session.undo_edit(r3))
  let r4 = session.current_revision()
  assert_true(!session.document().source().contains("CITATION"))
  assert_true(session.bibliography_part() is None)

  // Single redo restores both.
  ignore(session.redo_edit(r4))
  let r5 = session.current_revision()
  assert_eq(r5, r4 + 1)
  assert_true(session.document().source().contains("CITATION"))
  assert_true(session.bibliography_part() is Some(_))

  // Save/reopen roundtrip preserves sourceId, CITATION field, and deduplicates second insert!
  let saved = session.save()
  let reopened = Session::open(saved, @archive.Budget::default())
  defer reopened.close()
  let reopened_part = reopened.bibliography_part().unwrap()
  let records = read_bibliography_sources(WordTree::new(reopened_part.1))
  assert_eq(records.length(), 1)
  assert_eq(records[0].value.tag, first_tag)
  assert_eq(records[0].source_id, "zotero:item:KNUTH1997")

  let rp = p40_body_paragraph_ids(reopened)[1]
  let rpos : Position = {
    paragraph: rp,
    offset: 6,
    affinity: "after",
    bidiLevel: None,
    frameStart: None,
  }
  ignore(reopened.select(0, { anchor: rpos, focus: rpos, }))
  let second = reopened.insert_provider_citation(
    0,
    p40_default_citation("zotero:item:KNUTH1997", tag=Some("DifferentHint")),
    probe~,
    profile~,
    images~,
  )
  guard second
    is {
      "inserted": True,
      "updatable": True,
      "deduplicated": True,
      "tag": String(second_tag),
      ..
    } else {
    fail("expected deduplicated citation insert: \{second.stringify()}")
  }
  assert_eq(second_tag, first_tag)
  let after_records = read_bibliography_sources(
    WordTree::new(reopened.bibliography_part().unwrap().1),
  )
  assert_eq(after_records.length(), 1)
  assert_eq(p33_count_substr(reopened.document().source(), "CITATION"), 2)
}

///|
test "p40 document protection, sdtContentLocked, and deleted-text gap rejection" {
  let settings = "<w:settings xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\">" +
    "<w:documentProtection w:edit=\"readOnly\" w:enforcement=\"1\"/></w:settings>"
  let body = "<w:p><w:r><w:t>Protected doc</w:t></w:r></w:p>"
  let ro = p33_build_docx(body, settings_xml=settings)
  defer ro.close()
  let p_ro = p40_body_paragraph_ids(ro)[0]
  let ro_apply = try {
    ignore(ro.apply_proofing_suggestion(0, p_ro, 0, 9, "Protected", "Editable"))
    false
  } catch {
    @failure.Failure(code="protected-content", ..) => true
    _ => false
  }
  assert_true(ro_apply)
  assert_eq(ro.current_revision(), 0)
  let pos_ro : Position = {
    paragraph: p_ro,
    offset: 0,
    affinity: "after",
    bidiLevel: None,
    frameStart: None,
  }
  ignore(ro.select(0, { anchor: pos_ro, focus: pos_ro, }))
  let ro_cite = try {
    ignore(
      ro.insert_provider_citation(
        0,
        p40_default_citation("zotero:ro", allow_fallback=true),
        probe=@layout.TextProbe::new(),
        profile=Map([]),
        images=@layout.Images::new(),
      ),
    )
    false
  } catch {
    @failure.Failure(code="protected-content", ..) => true
    _ => false
  }
  assert_true(ro_cite)
  assert_eq(ro.current_revision(), 0)

  // Deleted tracked text is excluded from proofing fragment and crossing the gap is rejected.
  let del_body = "<w:p><w:r><w:t>Hello </w:t></w:r>" +
    "<w:del w:id=\"1\" w:author=\"A\" w:date=\"2026-12-01T00:00:00Z\"><w:r><w:delText>OLD </w:delText></w:r></w:del>" +
    "<w:r><w:t>world</w:t></w:r></w:p>" +
    "<w:p><w:sdt><w:sdtPr><w:lock w:val=\"sdtContentLocked\"/><w:text/></w:sdtPr>" +
    "<w:sdtContent><w:r><w:t>Secret</w:t></w:r></w:sdtContent></w:sdt></w:p>"
  let s = p33_build_docx(del_body)
  defer s.close()
  let ids = p40_body_paragraph_ids(s)
  let scope = s.prepare_proofing_scope(0, paragraph_ids=Some([ids[0], ids[1]]))
  guard scope is { "fragments": Array([df, lf]), .. } else {
    fail("expected 2 fragments")
  }
  guard df is { "fragmentId": String(dfid), "text": String("Hello world"), .. } else {
    fail("deleted text should be omitted: \{df.stringify()}")
  }
  assert_true(!df.stringify().contains("OLD"))
  guard lf is { "editable": False, .. } else {
    fail("sdtContentLocked must be non-editable")
  }
  let dv = s.validate_proofing_suggestions(
    0,
    [
      {
        fragmentId: dfid,
        paragraphId: ids[0],
        segments: p40_parse_segments(df),
      },
    ],
    [
      {
        id: "cross-del",
        fragmentId: dfid,
        startUtf16: 4,
        endUtf16: 8,
        originalText: "o wo",
        replacement: "X",
        kind: None,
        message: None,
      },
      {
        id: "after-del",
        fragmentId: dfid,
        startUtf16: 6,
        endUtf16: 11,
        originalText: "world",
        replacement: "earth",
        kind: None,
        message: None,
      },
    ],
  )
  guard dv is { "suggestions": Array([r_cross, r_after]), .. } else {
    fail("expected 2 validated suggestions")
  }
  guard r_cross
    is { "valid": False, "reasonCode": String("invalid-position"), .. } else {
    fail("expected gap-crossing rejection: \{r_cross.stringify()}")
  }
  guard r_after
    is {
      "valid": True,
      "docStartUtf16": Number(10.0, ..),
      "docEndUtf16": Number(15.0, ..),
      ..
    } else {
    fail("expected post-del offset mapping [10,15): \{r_after.stringify()}")
  }
}
