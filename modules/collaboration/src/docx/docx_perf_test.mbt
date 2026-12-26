///|
/// Scaled benchmark test for P49 DOCX collaboration verifying:
/// - 100K chars in main story alongside unrelated stories (headers/footers/cells)
/// - 1,000 anchored comments
/// - Burst local single-char edits do NOT scan unrelated stories.
test "perf: 100K chars, 1,000 comments, burst edits stay scoped to target story" {
  let doc = @docx.DocxCollabDoc::new(
    generation="gen-perf",
    actor_id="alice",
    replica_id="rep-perf",
    client_id=1UL,
  )
  // Register 20 unrelated stories (headers, footers, table cells).
  for i in 0..<20 {
    doc.register_unopened_story(
      "hdr-\{i}",
      Header(part_id="word/header\{i}.xml"),
      b"<w:hdr/>",
    )
  }
  doc.register_story(
    "cell-side",
    TableCell(table_id="t1", row_id="r1", cell_id="cell-side"),
    "cp0",
  )
  let _ = doc.insert_text("cell-side", 0, "side cell")

  // Populate 100,000 UTF-16 chars in main story (10 x 10,000 chunks).
  let chunk = "a".repeat(10_000)
  for _ in 0..<10 {
    let _ = doc.insert_text("main", 0, chunk)
  }
  assert_eq(doc.story_stream_len("main"), 100_000)

  // Anchor 1,000 comments spread across the 100K-char story.
  for i in 0..<1_000 {
    let start = i * 95
    let _ = doc.create_comment("c-\{i}", "main", start, start + 5, "note \{i}")
  }
  assert_eq(doc.comments.length(), 1_000)

  // Burst 200 local single-char edits inside "cell-side" — must ONLY touch 1 story.
  for _ in 0..<200 {
    let _ = doc.insert_text("cell-side", 0, "x")
    assert_eq(doc.last_edit_stories_scanned, 1)
  }
  assert_eq(doc.story_plain_text("cell-side").length(), 209)
  // Burst 200 local single-char edits inside 100K-char "main" story.
  for _ in 0..<200 {
    let _ = doc.insert_text("main", 0, "z")
    assert_eq(doc.last_edit_stories_scanned, 1)
  }
  assert_eq(doc.story_stream_len("main"), 100_200)
  // Unopened header payload untouched.
  assert_eq(doc.unopened_payload("hdr-0"), Some(b"<w:hdr/>"))
  // Comments survive prefix insertions with shifted offsets.
  match doc.resolve_comment_range("c-0") {
    ResolvedRange(start_utf16~, end_utf16~, text~, ..) => {
      assert_eq(start_utf16, 200)
      assert_eq(end_utf16, 205)
      assert_eq(text, "aaaaa")
    }
    _ => fail("Expected shifted ResolvedRange for c-0")
  }
}
