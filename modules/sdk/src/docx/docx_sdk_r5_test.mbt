///|
fn assert_sdk_anchors_eq(
  a : ReadOnlyArray[@model.InlineAnchor],
  b : ReadOnlyArray[@model.InlineAnchor],
) -> Unit raise {
  assert_eq(a.length(), b.length())
  for i in 0..<a.length() {
    assert_eq(a[i].id, b[i].id)
    assert_eq(a[i].kind, b[i].kind)
    assert_eq(a[i].name, b[i].name)
    assert_eq(a[i].start, b[i].start)
    assert_eq(a[i].end, b[i].end)
  }
}

///|
test "R5 P0-01 DocxSession Codex counterexample, combinations, and multi-round edit" {
  let primary = @common.SaveTarget::Primary("primary:memory")
  // 1. Exact Codex counterexample: ab -> insert "\n\t" -> save -> reopen -> insert "!" at 2.
  let s1 = @docx.DocxSession::open_bytes(
    make_ascii_docx("<w:p><w:r><w:t>ab</w:t></w:r></w:p>"),
  )
  let p1 = s1.paragraph_ids()[0]
  ignore(s1.replace_text(p1, 1, 1, "\n\t"))
  assert_eq(s1.paragraph_text(p1), "a\n\tb")
  let req1 = s1.prepare_save(target=primary)
  let s2 = @docx.DocxSession::open_bytes(req1.output_bytes())
  let p2 = s2.paragraph_ids()[0]
  assert_eq(s2.paragraph_text(p2), "a\n\tb")
  ignore(s2.replace_text(p2, 2, 2, "!"))
  assert_eq(s2.paragraph_text(p2), "a\n!\tb")
  let req2 = s2.prepare_save(target=primary)
  assert_true(
    read_ascii_doc_xml(req2.output_bytes()).contains(
      "<w:t>a</w:t><w:br/><w:t>!</w:t><w:tab/><w:t>b</w:t>",
    ),
  )
  let re2 = @docx.DocxSession::open_bytes(req2.output_bytes())
  assert_eq(re2.paragraph_text(re2.paragraph_ids()[0]), "a\n!\tb")
  assert_eq(s2.undo(), true)
  assert_eq(s2.paragraph_text(p2), "a\n\tb")
  assert_eq(s2.is_dirty(), false)
  assert_eq(s2.redo(), true)
  assert_eq(s2.paragraph_text(p2), "a\n!\tb")

  // 2. All 4 control combinations plus edges.
  let cases = [
    ("<w:p><w:r><w:br/><w:tab/></w:r></w:p>", 1, "!", "\n!\t"),
    ("<w:p><w:r><w:tab/><w:tab/></w:r></w:p>", 1, "!", "\t!\t"),
    ("<w:p><w:r><w:br/><w:br/></w:r></w:p>", 1, "!", "\n!\n"),
    (
      "<w:p><w:r><w:t>a</w:t><w:br/><w:tab/><w:t>b</w:t></w:r></w:p>", 2, "!", "a\n!\tb",
    ),
    ("<w:p><w:r><w:br/><w:tab/></w:r></w:p>", 0, "S", "S\n\t"),
    ("<w:p><w:r><w:br/><w:tab/></w:r></w:p>", 2, "E", "\n\tE"),
  ]
  for tc in cases {
    let (body, off, ins, expected) = tc
    let s = @docx.DocxSession::open_bytes(make_ascii_docx(body))
    let pid = s.paragraph_ids()[0]
    ignore(s.replace_text(pid, off, off, ins))
    assert_eq(s.paragraph_text(pid), expected)
    let req = s.prepare_save(target=primary)
    let re = @docx.DocxSession::open_bytes(req.output_bytes())
    assert_eq(re.paragraph_text(re.paragraph_ids()[0]), expected)
  }

  // 3. Three-round edit: ab -> a\n\tb -> a\nX\nY\tb -> a\nX\nZY\tb.
  let r1 = @docx.DocxSession::open_bytes(
    make_ascii_docx("<w:p><w:r><w:t>ab</w:t></w:r></w:p>"),
  )
  ignore(r1.replace_text(r1.paragraph_ids()[0], 1, 1, "\n\t"))
  let r2 = @docx.DocxSession::open_bytes(
    r1.prepare_save(target=primary).output_bytes(),
  )
  ignore(r2.replace_text(r2.paragraph_ids()[0], 2, 2, "X\nY"))
  let r3 = @docx.DocxSession::open_bytes(
    r2.prepare_save(target=primary).output_bytes(),
  )
  ignore(r3.replace_text(r3.paragraph_ids()[0], 4, 4, "Z"))
  let re3 = @docx.DocxSession::open_bytes(
    r3.prepare_save(target=primary).output_bytes(),
  )
  assert_eq(re3.paragraph_text(re3.paragraph_ids()[0]), "a\nX\nZY\tb")
}

///|
test "R5 P0-01 DocxSession bold run, shadowed ns, bookmark, hyperlink, and multi-insert" {
  let primary = @common.SaveTarget::Primary("primary:memory")
  let w_ns = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"

  // Bold run preserves <w:rPr><w:b/></w:rPr> with no nested <w:r>.
  let sb = @docx.DocxSession::open_bytes(
    make_ascii_docx(
      "<w:p><w:r><w:rPr><w:b/></w:rPr><w:br/><w:tab/></w:r></w:p>",
    ),
  )
  ignore(sb.replace_text(sb.paragraph_ids()[0], 1, 1, "!"))
  let b_xml = read_ascii_doc_xml(sb.prepare_save(target=primary).output_bytes())
  assert_true(
    b_xml.contains(
      "<w:r><w:rPr><w:b/></w:rPr><w:br/><w:t>!</w:t><w:tab/></w:r>",
    ),
  )

  // Shadowed default namespace emits <x:t>/<x:br/> cleanly.
  let ss = @docx.DocxSession::open_bytes(
    make_ascii_docx(
      "<x:p xmlns:x=\"\{w_ns}\" xmlns=\"urn:custom\"><x:r><x:br/><x:tab/></x:r></x:p>" +
      "<x:p xmlns:x=\"\{w_ns}\" xmlns=\"urn:custom\"><x:r><x:br/><x:tab/></x:r></x:p>",
    ),
  )
  let spids = ss.paragraph_ids()
  ignore(ss.replace_text(spids[0], 1, 1, "!"))
  ignore(ss.replace_text(spids[1], 1, 1, "X\nY"))
  let s_req = ss.prepare_save(target=primary)
  let s_xml = read_ascii_doc_xml(s_req.output_bytes())
  assert_true(s_xml.contains("<x:br/><x:t>!</x:t><x:tab/>"))
  assert_true(s_xml.contains("<x:br/><x:t>X</x:t><x:br/><x:t>Y</x:t><x:tab/>"))
  let re_s = @docx.DocxSession::open_bytes(s_req.output_bytes())
  let rpids = re_s.paragraph_ids()
  assert_eq(re_s.paragraph_text(rpids[0]), "\n!\t")
  assert_eq(re_s.paragraph_text(rpids[1]), "\nX\nY\t")

  // Bookmarked run at offsets 2, 0, and 4.
  let bm_bytes = make_ascii_docx(
    "<w:p><w:bookmarkStart w:id=\"0\" w:name=\"b\"/>" +
    "<w:r><w:t>a</w:t><w:br/><w:tab/><w:t>b</w:t></w:r>" +
    "<w:bookmarkEnd w:id=\"0\"/></w:p>",
  )
  for tc in [(2, "a\n!\tb"), (0, "!a\n\tb"), (4, "a\n\tb!")] {
    let (off, expected) = tc
    let s = @docx.DocxSession::open_bytes(bm_bytes)
    let pid = s.paragraph_ids()[0]
    ignore(s.replace_text(pid, off, off, "!"))
    let req = s.prepare_save(target=primary)
    let re = @docx.DocxSession::open_bytes(req.output_bytes())
    let rpid = re.paragraph_ids()[0]
    assert_eq(re.paragraph_text(rpid), expected)
    assert_sdk_anchors_eq(re.anchors(rpid), s.anchors(pid))
  }

  // Bookmarked hyperlink containing <w:r><w:t>a</w:t><w:br/><w:tab/><w:t>b</w:t></w:r>.
  let sh = @docx.DocxSession::open_bytes(
    make_ascii_docx(
      "<w:p><w:bookmarkStart w:id=\"1\" w:name=\"hl\"/>" +
      "<w:hyperlink w:anchor=\"Dest\"><w:r><w:t>a</w:t><w:br/><w:tab/><w:t>b</w:t></w:r></w:hyperlink>" +
      "<w:bookmarkEnd w:id=\"1\"/></w:p>",
    ),
  )
  let ph = sh.paragraph_ids()[0]
  ignore(sh.replace_text(ph, 2, 2, "!"))
  let h_req = sh.prepare_save(target=primary)
  assert_true(
    read_ascii_doc_xml(h_req.output_bytes()).contains(
      "<w:hyperlink w:anchor=\"Dest\"><w:r><w:t>a</w:t><w:br/><w:t>!</w:t><w:tab/><w:t>b</w:t></w:r></w:hyperlink>",
    ),
  )
  let re_h = @docx.DocxSession::open_bytes(h_req.output_bytes())
  let rph = re_h.paragraph_ids()[0]
  assert_eq(re_h.paragraph_text(rph), "a\n!\tb")
  assert_eq(re_h.anchors(rph)[0].start, 0)
  assert_eq(re_h.anchors(rph)[0].end, 5)

  // Two separate inserts in the same run in one session (\n\n\n -> \nA\nB\n) + two-round anchor migration.
  let sm = @docx.DocxSession::open_bytes(
    make_ascii_docx("<w:p><w:r><w:br/><w:br/><w:br/></w:r></w:p>"),
  )
  let pm = sm.paragraph_ids()[0]
  ignore(sm.replace_text(pm, 1, 1, "A"))
  ignore(sm.replace_text(pm, 3, 3, "B"))
  let re_m = @docx.DocxSession::open_bytes(
    sm.prepare_save(target=primary).output_bytes(),
  )
  assert_eq(re_m.paragraph_text(re_m.paragraph_ids()[0]), "\nA\nB\n")

  let m1 = @docx.DocxSession::open_bytes(
    make_ascii_docx(
      "<w:p><w:bookmarkStart w:id=\"7\" w:name=\"m\"/>" +
      "<w:r><w:rPr><w:b/></w:rPr><w:br/><w:tab/></w:r>" +
      "<w:bookmarkEnd w:id=\"7\"/></w:p>",
    ),
  )
  let mp1 = m1.paragraph_ids()[0]
  ignore(m1.replace_text(mp1, 0, 0, "P"))
  let m2 = @docx.DocxSession::open_bytes(
    m1.prepare_save(target=primary).output_bytes(),
  )
  let mp2 = m2.paragraph_ids()[0]
  ignore(m2.replace_text(mp2, 2, 2, "!"))
  let re_mig = @docx.DocxSession::open_bytes(
    m2.prepare_save(target=primary).output_bytes(),
  )
  let rmp = re_mig.paragraph_ids()[0]
  assert_eq(re_mig.paragraph_text(rmp), "P\n!\t")
  assert_sdk_anchors_eq(re_mig.anchors(rmp), m2.anchors(mp2))
}
