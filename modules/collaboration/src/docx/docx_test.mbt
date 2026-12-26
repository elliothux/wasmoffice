///|
fn expect_docx_err(
  f : () -> Unit raise @docx.DocxError,
  expected : @protocol.CollabErrorCode,
) -> Unit raise {
  let mut got : @protocol.CollabErrorCode? = None
  f() catch {
    @docx.DocxError(code~, ..) => got = Some(code)
  }
  assert_eq(got, Some(expected))
}

///|
/// Deterministic xorshift64 PRNG for fixed-seed fuzz convergence tests.
struct DocxRng {
  mut state : UInt64
}

///|
fn DocxRng::new(seed : UInt64) -> DocxRng {
  { state: seed, }
}

///|
fn DocxRng::next(self : DocxRng) -> UInt64 {
  let mut x = self.state
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  self.state = x
  x
}

///|
fn DocxRng::next_int(self : DocxRng, bound : Int32) -> Int32 {
  (self.next() % bound.to_uint64()).to_int()
}

///|
test "manual 甲🍎乙: comment sticks to 🍎, suggested delete keeps visible, reject restores, accept orphans" {
  // Base doc with "甲🍎乙" (UTF-16 offsets: 甲=0, 🍎=1..2, 乙=3)
  let base = @docx.DocxCollabDoc::new(
    generation="gen-1",
    actor_id="alice",
    replica_id="rep-seed-1",
    client_id=1UL,
  )
  let _ = base.insert_text("main", 0, "甲🍎乙")
  let seed = base.encode_delta()

  let doc_a = @docx.DocxCollabDoc::new(
    generation="gen-1",
    actor_id="alice",
    replica_id="rep-a",
    client_id=100UL,
  )
  let doc_b = @docx.DocxCollabDoc::new(
    generation="gen-1",
    actor_id="bob",
    replica_id="rep-b",
    client_id=200UL,
  )
  doc_a.apply_delta(seed)
  doc_b.apply_delta(seed)

  // A comments on 🍎 [1, 3)
  let c = doc_a.create_comment("c1", "main", 1, 3, "Keep this apple")
  assert_eq(c.range.start.affinity, After)
  assert_eq(c.range.end.affinity, Before)
  assert_eq(c.context_snippet, "🍎")

  // B inserts "X" before 🍎 (at offset 1)
  let _ = doc_b.insert_text("main", 1, "X")
  // B also inserts "Y" right after 🍎 (now at offset 4)
  let _ = doc_b.insert_text("main", 4, "Y")

  // Exchange deltas
  doc_a.apply_delta(doc_b.encode_delta())
  doc_b.apply_delta(doc_a.encode_delta())
  assert_eq(doc_a.story_plain_text("main"), "甲X🍎Y乙")
  assert_eq(doc_b.story_plain_text("main"), "甲X🍎Y乙")

  // Comment STILL covers ONLY 🍎 (outer typing did NOT expand the range)
  match doc_a.resolve_comment_range("c1") {
    ResolvedRange(start_utf16~, end_utf16~, text~, ..) => {
      assert_eq(start_utf16, 2)
      assert_eq(end_utf16, 4)
      assert_eq(text, "🍎")
    }
    _ => fail("Expected ResolvedRange for 🍎")
  }

  // Suggested delete on 🍎 keeps 🍎 visible in original/review view
  let rev = doc_b.propose_delete("rev-del-1", "main", 2, 4)
  assert_eq(rev.author_id, "bob")
  assert_eq(
    doc_b.view_text("main", include_pending_deletes=true),
    "甲X🍎Y乙",
  )
  assert_eq(doc_b.view_text("main", include_pending_deletes=false), "甲XY乙")

  // Rejecting the delete removes only the mark, leaving 🍎 restored and visible
  let _ = doc_b.decide_revision("rev-del-1", Reject)
  assert_eq(doc_b.story_plain_text("main"), "甲X🍎Y乙")
  assert_eq(
    doc_b.view_text("main", include_pending_deletes=false),
    "甲X🍎Y乙",
  )

  // Propose a second delete on 🍎 and accept it -> removes ONLY 🍎, orphans c1 with context
  let _ = doc_a.propose_delete("rev-del-2", "main", 2, 4)
  let _ = doc_a.decide_revision("rev-del-2", Accept)
  assert_eq(doc_a.story_plain_text("main"), "甲XY乙")
  match doc_a.resolve_comment_range("c1") {
    OrphanedRange(last_para_id~, context_snippet~, ..) => {
      assert_eq(last_para_id, "p0")
      assert_eq(context_snippet, "🍎")
    }
    _ => fail("Expected OrphanedRange preserving 🍎 context")
  }
}

///|
test "surrogate-pair split guard rejects mid-emoji operations" {
  let doc = @docx.DocxCollabDoc::new(
    generation="gen-surr",
    actor_id="alice",
    replica_id="rep-a",
    client_id=1UL,
  )
  let _ = doc.insert_text("main", 0, "甲🍎乙")
  // UTF-16 offset 2 sits right between high and low surrogates of 🍎.
  expect_docx_err(
    () => {
      let _ = doc.insert_text("main", 2, "X")
    },
    Unsupported,
  )
  expect_docx_err(() => doc.delete_text("main", 2, 1), Unsupported)
  expect_docx_err(() => doc.split_paragraph("main", "p0", 2, "p1"), Unsupported)
  expect_docx_err(
    () => {
      let _ = doc.create_point("main", 2, After)
    },
    Unsupported,
  )
  // Valid boundaries succeed
  let _ = doc.insert_text("main", 3, "!")
  assert_eq(doc.story_plain_text("main"), "甲🍎!乙")

  // Surrogate-pair guard also holds on stories > 4,096 UTF-16 units.
  let _ = doc.insert_text("main", 0, "a".repeat(5_000))
  // 🍎 is now at UTF-16 offsets 5001..5002 -> offset 5002 splits it.
  expect_docx_err(
    () => {
      let _ = doc.insert_text("main", 5_002, "X")
    },
    Unsupported,
  )
}

///|
test "concurrent paragraph split + typing in both halves preserves both, merge keeps alias" {
  let base = @docx.DocxCollabDoc::new(
    generation="gen-para",
    actor_id="alice",
    replica_id="rep-seed-2",
    client_id=2UL,
  )
  let _ = base.insert_text("main", 0, "hello world")
  let seed = base.encode_delta()

  let doc_a = @docx.DocxCollabDoc::new(
    generation="gen-para",
    actor_id="alice",
    replica_id="rep-a",
    client_id=10UL,
  )
  let doc_b = @docx.DocxCollabDoc::new(
    generation="gen-para",
    actor_id="bob",
    replica_id="rep-b",
    client_id=20UL,
  )
  doc_a.apply_delta(seed)
  doc_b.apply_delta(seed)

  // A splits between "hello " and "world" (offset 6)
  let p1_props : @docx.ParagraphProps = {
    ..@docx.ParagraphProps::default(),
    style_id: Some("Heading1"),
  }
  doc_a.split_paragraph("main", "p0", 6, "p1", props=p1_props)
  // B concurrently types in first half AND second half
  let _ = doc_b.insert_text("main", 5, "!")
  let _ = doc_b.insert_text("main", 12, "?")

  doc_a.apply_delta(doc_b.encode_delta())
  doc_b.apply_delta(doc_a.encode_delta())
  assert_eq(doc_a.story_plain_text("main"), "hello! world?")
  assert_eq(doc_b.story_plain_text("main"), "hello! world?")

  // Verify two paragraph segments exist
  let segs = doc_a.story_segments("main")
  let mut saw_p1_marker = false
  for seg in segs {
    match seg {
      ParaMarker(para_id~, ..) if para_id == "p1" => saw_p1_marker = true
      _ => ()
    }
  }
  assert_true(saw_p1_marker)

  // Merge p1 back into p0 keeping left props, verify alias retained until safe GC
  doc_a.merge_paragraphs("main", "p0", "p1", keep_left_props=true)
  assert_eq(doc_a.resolve_para_alias("p1"), "p0")
  assert_false(doc_a.gc_para_alias("p1", safe=false))
  assert_eq(doc_a.resolve_para_alias("p1"), "p0")
  assert_true(doc_a.gc_para_alias("p1", safe=true))
  assert_eq(doc_a.resolve_para_alias("p1"), "p1")
}

///|
test "cross-table, section property, nested control merges and container deletion emit conflicts" {
  let doc = @docx.DocxCollabDoc::new(
    generation="gen-conflict",
    actor_id="alice",
    replica_id="rep-a",
    client_id=1UL,
  )
  let _ = doc.insert_text("main", 0, "beforeafter")
  // Insert table slot at offset 6
  doc.insert_table("main", 6, "tbl1", [
    { row_id: "r1", cell_ids: ["tbl1:r1:c1", "tbl1:r1:c2"], },
  ])
  // Table cell has independent child sub-story
  let _ = doc.insert_text("tbl1:r1:c1", 0, "CellA")
  assert_eq(doc.story_plain_text("tbl1:r1:c1"), "CellA")
  assert_eq(doc.story_plain_text("main"), "beforeafter")

  // Split after table so p1 sits on the other side of tbl1
  doc.split_paragraph("main", "p0", 7, "p1")
  expect_docx_err(() => doc.merge_paragraphs("main", "p0", "p1"), Conflict)

  // Section property boundary merge conflict
  doc.split_paragraph("main", "p1", 10, "p2", props={
    ..@docx.ParagraphProps::default(),
    has_section_props: true,
  })
  expect_docx_err(() => doc.merge_paragraphs("main", "p1", "p2"), Conflict)

  // Nested control boundary merge conflict
  doc.split_paragraph("main", "p2", 12, "p3", props={
    ..@docx.ParagraphProps::default(),
    nested_control_id: Some("sdt-9"),
  })
  expect_docx_err(() => doc.merge_paragraphs("main", "p2", "p3"), Conflict)

  // Deleting a container while peer wrote inside preserves peer content in conflict
  let _ = doc.record_container_peer_write("main", "tbl1", "peer cell edit")
  match doc.delete_container("main", "tbl1") {
    Some(c) => {
      assert_eq(c.kind, DeletedContainerPeerWrite)
      assert_eq(c.preserved_peer_content, Some("peer cell edit"))
    }
    None => fail("Expected DeletedContainerPeerWrite conflict")
  }
}

///|
test "unopened header/footer/footnote stories preserve payload and reject writes" {
  let doc = @docx.DocxCollabDoc::new(
    generation="gen-hdr",
    actor_id="alice",
    replica_id="rep-a",
    client_id=1UL,
  )
  let raw_hdr = b"<w:hdr><w:p><w:r><w:t>Header</w:t></w:r></w:p></w:hdr>"
  let raw_ftr = b"<w:ftr><w:p><w:r><w:t>Footer</w:t></w:r></w:p></w:ftr>"
  let raw_fn = b"<w:footnotes><w:footnote w:id=\"1\"/></w:footnotes>"
  doc.register_unopened_story(
    "header1",
    Header(part_id="word/header1.xml"),
    raw_hdr,
  )
  doc.register_unopened_story(
    "footer1",
    Footer(part_id="word/footer1.xml"),
    raw_ftr,
  )
  doc.register_unopened_story(
    "footnote1",
    Footnote(part_id="word/footnotes.xml"),
    raw_fn,
  )

  expect_docx_err(
    () => {
      let _ = doc.insert_text("header1", 0, "hack")
    },
    Forbidden,
  )
  expect_docx_err(
    () => {
      let _ = doc.create_comment("c1", "footer1", 0, 0, "nope")
    },
    Forbidden,
  )
  expect_docx_err(
    () => doc.split_paragraph("footnote1", "p0", 0, "p1"),
    Forbidden,
  )
  assert_eq(doc.unopened_payload("header1"), Some(raw_hdr))
  assert_eq(doc.unopened_payload("footer1"), Some(raw_ftr))
  assert_eq(doc.unopened_payload("footnote1"), Some(raw_fn))
}

///|
test "tri-state character formatting: causal override, provenance, active style, coalescing, opaque attrs" {
  let base = @docx.DocxCollabDoc::new(
    generation="gen-fmt",
    actor_id="alice",
    replica_id="rep-seed-3",
    client_id=3UL,
  )
  let _ = base.insert_text("main", 0, "abcd")
  let seed = base.encode_delta()

  let doc_a = @docx.DocxCollabDoc::new(
    generation="gen-fmt",
    actor_id="alice",
    replica_id="rep-a",
    client_id=10UL,
  )
  let doc_b = @docx.DocxCollabDoc::new(
    generation="gen-fmt",
    actor_id="bob",
    replica_id="rep-b",
    client_id=20UL,
  )
  doc_a.apply_delta(seed)
  doc_b.apply_delta(seed)

  // Different keys merge cleanly (bold on [0,2), italic on [1,3))
  let _ = doc_a.format_range("main", 0, 2, "bold", Value("true"))
  let _ = doc_b.format_range("main", 1, 3, "italic", Value("true"))
  // Opaque font attr preserved and excluded from semantic sort order
  let _ = doc_a.format_range(
    "main",
    0,
    2,
    "font",
    Value("Noto Sans CJK"),
    opaque_attr=true,
  )
  // Same key concurrent override: Off vs Value("true") on "bold" at [0, 1)
  let _ = doc_b.format_range("main", 0, 1, "bold", Off)

  doc_a.apply_delta(doc_b.encode_delta())
  doc_b.apply_delta(doc_a.encode_delta())

  // Both replicas agree on winning bold op and retain overridden provenance
  let prov_a = doc_a.item_format_provenance("main", 0)
  let prov_b = doc_b.item_format_provenance("main", 0)
  assert_eq(prov_a, prov_b)
  let mut saw_bold_prov = false
  for p in prov_a {
    if p.key == "bold" {
      saw_bold_prov = true
      assert_eq(p.overridden_ops.length(), 1)
    }
  }
  assert_true(saw_bold_prov)

  // Newly inserted text inherits active input style, NOT historical FormatOp
  doc_a.set_active_input_style("main", "underline", Value("single"))
  let _ = doc_a.insert_text("main", 4, "ZZ")
  let runs = doc_a.normalized_runs("main")
  let last_run = runs[runs.length() - 1]
  // Coalesced into a single "ZZ" run with underline=Value("single")
  assert_eq(last_run.text, "ZZ")
  assert_eq(last_run.attrs, [("underline", Value("single"))])

  // Verify opaque font attribute preserved on first run
  let first_run = runs[0]
  assert_eq(first_run.opaque_attrs, [("font", "Noto Sans CJK")])
}

///|
test "combining characters, bidi text, and concurrent same-position input" {
  let base = @docx.DocxCollabDoc::new(
    generation="gen-bidi",
    actor_id="alice",
    replica_id="rep-seed-4",
    client_id=4UL,
  )
  // "e\u0301" (combining acute) + Arabic bidi "مرحبا"
  let _ = base.insert_text("main", 0, "e\u0301مرحبا")
  assert_eq(@docx.next_grapheme_boundary("e\u0301مرحبا", 0), 2)
  let seed = base.encode_delta()

  let r1 = @docx.DocxCollabDoc::new(
    generation="gen-bidi",
    actor_id="alice",
    replica_id="rep-1",
    client_id=100UL,
  )
  let r2 = @docx.DocxCollabDoc::new(
    generation="gen-bidi",
    actor_id="bob",
    replica_id="rep-2",
    client_id=200UL,
  )
  let r3 = @docx.DocxCollabDoc::new(
    generation="gen-bidi",
    actor_id="carol",
    replica_id="rep-3",
    client_id=300UL,
  )
  r1.apply_delta(seed)
  r2.apply_delta(seed)
  r3.apply_delta(seed)

  let _ = r1.insert_text("main", 2, "A")
  let _ = r2.insert_text("main", 2, "B")
  let _ = r3.insert_text("main", 2, "C")

  let d1 = r1.encode_delta()
  let d2 = r2.encode_delta()
  let d3 = r3.encode_delta()
  // Deliver in different orders + duplicates
  r1.apply_delta(d3)
  r1.apply_delta(d2)
  r1.apply_delta(d2)
  r2.apply_delta(d1)
  r2.apply_delta(d3)
  r3.apply_delta(d2)
  r3.apply_delta(d1)

  assert_eq(r1.story_plain_text("main"), "e\u0301ABCمرحبا")
  assert_eq(r2.story_plain_text("main"), r1.story_plain_text("main"))
  assert_eq(r3.story_plain_text("main"), r1.story_plain_text("main"))
}

///|
test "opposite review decisions preserve both, block save; reply + undo preserves reply" {
  let base = @docx.DocxCollabDoc::new(
    generation="gen-rev",
    actor_id="alice",
    replica_id="rep-seed-5",
    client_id=5UL,
  )
  let _ = base.insert_text("main", 0, "hello world")
  let _ = base.propose_delete("rev-1", "main", 6, 11)
  let _ = base.create_comment("c-1", "main", 0, 5, "Nice greeting")
  let seed = base.encode_delta()

  let alice = @docx.DocxCollabDoc::new(
    generation="gen-rev",
    actor_id="alice",
    replica_id="rep-a",
    client_id=10UL,
  )
  let bob = @docx.DocxCollabDoc::new(
    generation="gen-rev",
    actor_id="bob",
    replica_id="rep-b",
    client_id=20UL,
  )
  alice.apply_delta(seed)
  bob.apply_delta(seed)

  // Opposite concurrent review decisions: alice Accepts, bob Rejects
  let _ = alice.decide_revision("rev-1", Accept)
  let _ = bob.decide_revision("rev-1", Reject)
  alice.apply_delta(bob.encode_delta())
  bob.apply_delta(alice.encode_delta())

  assert_false(alice.can_save())
  assert_false(bob.can_save())
  expect_docx_err(() => alice.validate_save(), Conflict)
  let mark = alice.revisions.get("rev-1").unwrap()
  assert_true(mark.conflict)
  assert_eq(mark.decisions.length(), 2)

  // Concurrent resolve + reply keeps reply and marks needs_review = true
  let _ = alice.resolve_comment("c-1", true)
  let _ = bob.reply_comment("c-1", "r-1", "Wait, please double-check")
  alice.apply_delta(bob.encode_delta())
  bob.apply_delta(alice.encode_delta())

  let t_a = alice.comments.get("c-1").unwrap()
  let t_b = bob.comments.get("c-1").unwrap()
  assert_eq(t_a.replies.length(), 1)
  assert_eq(t_b.replies.length(), 1)
  assert_true(t_a.needs_review)
  assert_true(t_b.needs_review)

  // Undoing comment creation when peer replied refuses destructive delete and keeps peer reply
  let doc_u = @docx.DocxCollabDoc::new(
    generation="gen-undo",
    actor_id="alice",
    replica_id="rep-a",
    client_id=10UL,
  )
  let _ = doc_u.insert_text("main", 0, "abc")
  let _ = doc_u.create_comment("c-undo", "main", 0, 3, "Alice comment")
  let doc_peer = @docx.DocxCollabDoc::new(
    generation="gen-undo",
    actor_id="bob",
    replica_id="rep-b",
    client_id=20UL,
  )
  doc_peer.apply_delta(doc_u.encode_delta())
  let _ = doc_peer.reply_comment("c-undo", "r-peer", "Bob reply")
  doc_u.apply_delta(doc_peer.encode_delta())
  match doc_u.undo_comment("c-undo") {
    Conflicted(_) => ()
    _ => fail("Expected undo conflict preserving peer reply")
  }
  assert_eq(doc_u.comments.get("c-undo").unwrap().replies.length(), 1)
  assert_false(doc_u.comments.get("c-undo").unwrap().deleted)
}

///|
test "IME composition draft defers commit, handles deleted target and revoked permission" {
  let doc = @docx.DocxCollabDoc::new(
    generation="gen-ime",
    actor_id="alice",
    replica_id="rep-a",
    client_id=1UL,
  )
  let _ = doc.insert_text("main", 0, "AB")
  let before_revs = doc.emitted_revisions
  let before_pres = doc.emitted_presence

  // Normal IME draft tracks remote insert before commit
  let _ = doc.begin_ime_draft("d1", "main", 1)
  let _ = doc.update_ime_draft("d1", "你")
  let _ = doc.update_ime_draft("d1", "你好")
  assert_eq(doc.emitted_revisions, before_revs)
  assert_eq(doc.emitted_presence, before_pres)
  assert_eq(doc.story_plain_text("main"), "AB")
  let _ = doc.insert_text("main", 0, ">>")
  match doc.commit_ime_draft("d1") {
    Committed(utf16_offset~) => assert_eq(utf16_offset, 3)
    _ => fail("Expected Committed at 3")
  }
  assert_eq(doc.story_plain_text("main"), ">>A你好B")

  // Target deleted during IME returns NeedsExportOrReselect with draft text
  let _ = doc.begin_ime_draft("d2", "main", 3)
  let _ = doc.update_ime_draft("d2", "世界")
  doc.delete_text("main", 3, 2)
  match doc.commit_ime_draft("d2") {
    NeedsExportOrReselect(draft_text~, ..) => assert_eq(draft_text, "世界")
    _ => fail("Expected NeedsExportOrReselect on deleted target")
  }

  // Permission revoked during IME preserves draft text without mutating doc
  let _ = doc.begin_ime_draft("d3", "main", 0)
  let _ = doc.update_ime_draft("d3", "draft-kept")
  doc.set_role(Commenter)
  match doc.commit_ime_draft("d3") {
    NeedsExportOrReselect(draft_text~, ..) =>
      assert_eq(draft_text, "draft-kept")
    _ => fail("Expected NeedsExportOrReselect on revoked role")
  }
  assert_eq(doc.story_plain_text("main"), ">>AB")
}

///|
test "protection, locked control, field boundary, comment-only role, and edit budgets" {
  let doc = @docx.DocxCollabDoc::new(
    generation="gen-guard",
    actor_id="alice",
    replica_id="rep-a",
    client_id=1UL,
  )
  let _ = doc.insert_text("main", 0, "0123456789")
  doc.add_locked_control("main", {
    control_id: "ctrl-1",
    para_id: "p0",
    start_utf16: 2,
    end_utf16: 5,
    locked: true,
  })
  doc.add_field_boundary("main", {
    field_id: "fld-1",
    para_id: "p0",
    start_utf16: 6,
    end_utf16: 9,
    locked: false,
  })
  expect_docx_err(
    () => {
      let _ = doc.insert_text("main", 3, "X")
    },
    Forbidden,
  )
  expect_docx_err(() => doc.delete_text("main", 5, 3), Conflict)

  // Comment-only role allows comments, rejects body text edits
  doc.set_role(Commenter)
  let _ = doc.create_comment("c-ok", "main", 0, 2, "Allowed comment")
  expect_docx_err(
    () => {
      let _ = doc.insert_text("main", 0, "X")
    },
    Forbidden,
  )
  doc.set_role(Editor)

  // Exact 100_000 text units passes; 100_001 fails atomically
  let b_ok = @docx.DocxEditBatch::new()
  b_ok.push(
    InsertText(story_id="main", utf16_offset=0, text="a".repeat(100_000)),
  )
  assert_eq(b_ok.text_units, 100_000)
  expect_docx_err(
    () => b_ok.push(InsertText(story_id="main", utf16_offset=0, text="x")),
    LimitExceeded,
  )

  // Exact 1_024 blocks passes; 1_025 fails atomically
  let b_blk = @docx.DocxEditBatch::new()
  b_blk.add_block_count(1_024)
  assert_eq(b_blk.touched_blocks, 1_024)
  expect_docx_err(() => b_blk.add_block_count(1), LimitExceeded)

  // Cancel produces zero partial batch
  let b_cancel = @docx.DocxEditBatch::new()
  b_cancel.push(
    InsertText(story_id="main", utf16_offset=0, text="SHOULD_NOT_LAND"),
  )
  b_cancel.cancel()
  expect_docx_err(() => doc.commit_edit_batch(b_cancel), Conflict)
  assert_eq(doc.story_plain_text("main"), "0123456789")
}

///|
test "3-human + 1-agent fixed-seed fuzz convergence across shuffled/duplicated deltas" {
  let rng = DocxRng::new(0xD0C5_2026_0049_BEEFUL)
  let base = @docx.DocxCollabDoc::new(
    generation="gen-fuzz",
    actor_id="seed",
    replica_id="rep-seed-6",
    client_id=6UL,
  )
  let _ = base.insert_text("main", 0, "Intro 甲🍎乙 End")
  let seed = base.encode_delta()

  let names = ["human-a", "human-b", "human-c", "agent-1"]
  let rids = ["rep-a", "rep-b", "rep-c", "rep-z"]
  let cids : Array[UInt64] = [101UL, 202UL, 303UL, 404UL]
  let replicas : Array[@docx.DocxCollabDoc] = []
  for i in 0..<4 {
    let d = @docx.DocxCollabDoc::new(
      generation="gen-fuzz",
      actor_id=names[i],
      replica_id=rids[i],
      client_id=cids[i],
    )
    d.apply_delta(seed)
    replicas.push(d)
  }

  let deltas : Array[@docx.DocxReplicaDelta] = []
  for step in 0..<24 {
    let ri = rng.next_int(4)
    let r = replicas[ri]
    let len = r.story_stream_len("main")
    let action = rng.next_int(4)
    if action == 0 {
      // Safe boundary insert (avoid splitting 🍎 surrogate pair)
      let mut off = rng.next_int(len + 1)
      let txt = r.story_plain_text("main")
      if off > 0 &&
        off < txt.length() &&
        @docx.is_high_surrogate(txt.code_unit_at(off - 1).to_int()) {
        off = off + 1
      }
      let ch = if ri == 3 { "[AI\{step}]" } else { "\{names[ri][0]}" }
      let _ = r.insert_text("main", off, ch)
    } else if action == 1 {
      let tid = "c-\{ri}-\{step}"
      let _ = r.create_comment(tid, "main", 0, 2, "note-\{step}")
    } else if action == 2 {
      let rid = "rev-\{ri}-\{step}"
      let _ = r.propose_insert(rid, "main", len, "+")
    } else {
      let _ = r.format_range(
        "main",
        0,
        1,
        "bold",
        if step % 2 == 0 {
          Value("true")
        } else {
          Off
        },
      )
    }
    deltas.push(r.encode_delta())
  }

  // Shuffle and duplicate delta delivery independently per replica.
  for ri in 0..<4 {
    let order : Array[Int32] = []
    for i in 0..<deltas.length() {
      order.push(i)
    }
    for i in 0..<order.length() {
      let j = rng.next_int(order.length())
      let tmp = order[i]
      order[i] = order[j]
      order[j] = tmp
    }
    for idx in order {
      replicas[ri].apply_delta(deltas[idx])
      if rng.next_int(3) == 0 {
        replicas[ri].apply_delta(deltas[idx])
      }
    }
  }

  let snap0 = replicas[0].normalized_snapshot()
  for ri in 1..<4 {
    assert_eq(replicas[ri].normalized_snapshot(), snap0)
  }

  // Verify next edit converges cleanly across all 4 replicas as well.
  let _ = replicas[0].insert_text("main", 0, "NEXT:")
  let tail_delta = replicas[0].encode_delta()
  for ri in 1..<4 {
    replicas[ri].apply_delta(tail_delta)
    assert_eq(
      replicas[ri].normalized_snapshot(),
      replicas[0].normalized_snapshot(),
    )
  }
}

///|
test "causal format override beats replica_id tie-break; review decision isolated from undo; deleted para anchor never jumps" {
  // 1. Causal format override: bob receives alice's bold=Value("true") and overrides to Inherit.
  let alice = @docx.DocxCollabDoc::new(
    generation="gen-edge",
    actor_id="alice",
    replica_id="rep-z",
    client_id=20UL,
  )
  let _ = alice.insert_text("main", 0, "hi")
  let _ = alice.format_range("main", 0, 2, "bold", Value("true"))
  let bob = @docx.DocxCollabDoc::new(
    generation="gen-edge",
    actor_id="bob",
    replica_id="rep-a",
    client_id=10UL,
  )
  bob.apply_delta(alice.encode_delta())
  let _ = bob.format_range("main", 0, 2, "bold", Inherit)
  alice.apply_delta(bob.encode_delta())
  let prov_a = alice.item_format_provenance("main", 0)
  let prov_b = bob.item_format_provenance("main", 0)
  assert_eq(prov_a, prov_b)
  assert_eq(prov_a[0].value, Inherit)
  assert_eq(prov_a[0].overridden_ops.length(), 1)

  // 2. Personal undo is strictly separated from accept/reject review decisions.
  let _ = alice.propose_delete("rev-iso", "main", 0, 1)
  let before_undo_len = alice.undo.undo_len()
  let _ = alice.decide_revision("rev-iso", Accept)
  assert_eq(alice.undo.undo_len(), before_undo_len)
  assert_eq(alice.story_plain_text("main"), "i")

  // 3. Anchor inside deleted paragraph returns Orphaned and never jumps to adjacent paragraph.
  alice.split_paragraph("main", "p0", 1, "p1")
  let _ = alice.insert_text("main", 2, "mid")
  let pt_in_p1 = alice.create_point("main", 3, After)
  assert_eq(pt_in_p1.anchor_para_id, "p1")
  let _ = alice.delete_container("main", "p1")
  match alice.resolve_point(pt_in_p1) {
    Orphaned(last_para_id~, ..) => assert_eq(last_para_id, "p1")
    _ => fail("Expected Orphaned anchor when paragraph deleted")
  }
}
