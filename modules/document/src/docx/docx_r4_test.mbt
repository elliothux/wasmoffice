///|
fn read_raw_doc_xml(saved : Bytes) -> String raise @base.CoreError {
  let saved_opc = @opc.OpcPackage::open_bytes(saved)
  @utf8.decode(saved_opc.read_part("word/document.xml")) catch {
    _ => panic()
  }
}

///|
fn assert_no_raw_control_in_t_elements(raw_xml : String) -> Unit raise {
  let doc = @xml.XmlDocument::parse_string(raw_xml) catch { _ => panic() }
  let nodes = doc.nodes()
  for node in nodes {
    if node.local_name == "t" && node.canonical_namespace_uri() == W_NS_TRANS {
      if !node.empty {
        let inner = raw_xml.unsafe_substring(
          start=node.opening_end,
          end=node.closing_start,
        )
        assert_false(inner.contains("\n"))
        assert_false(inner.contains("\r"))
        assert_false(inner.contains("\t"))
      }
    }
  }
}

///|
test "R4 P0-01 replace with newline, tab, CRLF, CR, and whitespace-preserving segments" {
  // 1. Replace "b" in "abc" with "X\nY": emits <w:t>aX</w:t><w:br/><w:t>Yc</w:t> and round-trips.
  let base_docx = build_rich_docx("<w:p><w:r><w:t>abc</w:t></w:r></w:p>")
  let (c1, s1) = @docx.open_docx_bytes(base_docx)
  let p1 = s1.state().paragraph_ids()[0]
  let after1 = @edit.replace_text(s1, p1, 1, 2, "X\nY")
  assert_eq(after1.paragraph_by_id(p1).unwrap().text, "aX\nYc")
  let (saved1, _) = @docx.save_docx(c1, s1.state())
  let raw1 = read_raw_doc_xml(saved1)
  assert_true(raw1.contains("<w:t>aX</w:t><w:br/><w:t>Yc</w:t>"))
  assert_no_raw_control_in_t_elements(raw1)
  let (_, re1) = @docx.open_docx_bytes(saved1)
  let rp1 = re1.state().paragraph_by_id(re1.state().paragraph_ids()[0]).unwrap()
  assert_eq(rp1.text, "aX\nYc")
  // Undo / redo exact.
  let undone1 = @edit.undo(s1).unwrap()
  assert_eq(undone1.paragraph_by_id(p1).unwrap().text, "abc")
  assert_eq(undone1.has_dirty_paragraphs(), false)
  let redone1 = @edit.redo(s1).unwrap()
  assert_eq(redone1.paragraph_by_id(p1).unwrap().text, "aX\nYc")

  // 2. Tab, per-segment xml:space="preserve", double LF, pure LF, CRLF, standalone CR.
  let cases = [
    ("\t", "a\tc", "<w:t>a</w:t><w:tab/><w:t>c</w:t>"),
    (
      "a \n b", "aa \n bc", "<w:t xml:space=\"preserve\">aa </w:t><w:br/><w:t xml:space=\"preserve\"> bc</w:t>",
    ),
    (
      " \nb", "a \nbc", "<w:t xml:space=\"preserve\">a </w:t><w:br/><w:t>bc</w:t>",
    ),
    ("a\n\nb", "aa\n\nbc", "<w:t>aa</w:t><w:br/><w:br/><w:t>bc</w:t>"),
    ("X\r\nY", "aX\nYc", "<w:t>aX</w:t><w:br/><w:t>Yc</w:t>"),
    ("X\rY", "aX\nYc", "<w:t>aX</w:t><w:br/><w:t>Yc</w:t>"),
  ]
  for tc in cases {
    let (repl, expected_text, expected_xml) = tc
    let (c, s) = @docx.open_docx_bytes(base_docx)
    let pid = s.state().paragraph_ids()[0]
    let after = @edit.replace_text(s, pid, 1, 2, repl)
    assert_eq(after.paragraph_by_id(pid).unwrap().text, expected_text)
    let (saved, _) = @docx.save_docx(c, s.state())
    let raw = read_raw_doc_xml(saved)
    assert_true(raw.contains(expected_xml))
    assert_no_raw_control_in_t_elements(raw)
    let (_, re) = @docx.open_docx_bytes(saved)
    assert_eq(
      re.state().paragraph_by_id(re.state().paragraph_ids()[0]).unwrap().text,
      expected_text,
    )
  }

  // 3. Pure "\n" replacing full run text (with and without non-space attr on <w:t>).
  let (cp, sp) = @docx.open_docx_bytes(base_docx)
  let pp = sp.state().paragraph_ids()[0]
  ignore(@edit.replace_paragraph_text(sp, pp, "\n"))
  let (saved_p, _) = @docx.save_docx(cp, sp.state())
  let raw_p = read_raw_doc_xml(saved_p)
  assert_true(raw_p.contains("<w:r><w:br/></w:r>"))
  assert_no_raw_control_in_t_elements(raw_p)
  let (_, re_p) = @docx.open_docx_bytes(saved_p)
  assert_eq(
    re_p.state().paragraph_by_id(re_p.state().paragraph_ids()[0]).unwrap().text,
    "\n",
  )

  let attr_docx = build_rich_docx(
    "<w:p><w:r xmlns:v=\"urn:example\"><w:t xml:space=\"preserve\" v:tid=\"T1\">abc</w:t></w:r></w:p>",
  )
  let (ca, sa) = @docx.open_docx_bytes(attr_docx)
  let pa = sa.state().paragraph_ids()[0]
  ignore(@edit.replace_paragraph_text(sa, pa, "\n"))
  let (saved_a, _) = @docx.save_docx(ca, sa.state())
  let raw_a = read_raw_doc_xml(saved_a)
  assert_true(raw_a.contains("<w:t v:tid=\"T1\"></w:t><w:br/>"))
  assert_no_raw_control_in_t_elements(raw_a)
  let (_, re_a) = @docx.open_docx_bytes(saved_a)
  assert_eq(
    re_a.state().paragraph_by_id(re_a.state().paragraph_ids()[0]).unwrap().text,
    "\n",
  )

  // 4. Empty <w:p/> inserting "X\n\tY" uses <w:br/> and <w:tab/>.
  let empty_docx = build_rich_docx("<w:p/>")
  let (ce, se) = @docx.open_docx_bytes(empty_docx)
  let pe = se.state().paragraph_ids()[0]
  ignore(@edit.replace_paragraph_text(se, pe, "X\n\tY"))
  let (saved_e, _) = @docx.save_docx(ce, se.state())
  let raw_e = read_raw_doc_xml(saved_e)
  assert_true(
    raw_e.contains("<w:r><w:t>X</w:t><w:br/><w:tab/><w:t>Y</w:t></w:r>"),
  )
  assert_no_raw_control_in_t_elements(raw_e)
  let (_, re_e) = @docx.open_docx_bytes(saved_e)
  assert_eq(
    re_e.state().paragraph_by_id(re_e.state().paragraph_ids()[0]).unwrap().text,
    "X\n\tY",
  )

  // 5. Empty <w:t/> replaced with "X\nY".
  let empty_t_docx = build_rich_docx("<w:p><w:r><w:t/></w:r></w:p>")
  let (cet, set) = @docx.open_docx_bytes(empty_t_docx)
  let pet = set.state().paragraph_ids()[0]
  ignore(@edit.replace_paragraph_text(set, pet, "X\nY"))
  let (saved_et, _) = @docx.save_docx(cet, set.state())
  let raw_et = read_raw_doc_xml(saved_et)
  assert_true(raw_et.contains("<w:t>X</w:t><w:br/><w:t>Y</w:t>"))
  assert_no_raw_control_in_t_elements(raw_et)
  let (_, re_et) = @docx.open_docx_bytes(saved_et)
  assert_eq(
    re_et.state().paragraph_by_id(re_et.state().paragraph_ids()[0]).unwrap().text,
    "X\nY",
  )
}

///|
test "R4 P0-01 bookmarked paragraph split around newline and tab preserves anchors and attrs" {
  // Bookmark wraps "xbz" in "axbzc"; replacing "b" with "X\n\tY" expands bookmark to [1, 7).
  let body = "<w:p><w:r><w:t>a</w:t></w:r>" +
    "<w:bookmarkStart w:id=\"1\" w:name=\"Wrap\"/>" +
    "<w:r xmlns:v=\"urn:example\" v:uid=\"R1\" w:rsidR=\"00AA11BB\"><w:rPr><w:b/></w:rPr><w:t v:tid=\"T1\">xbz</w:t></w:r>" +
    "<w:bookmarkEnd w:id=\"1\"/>" +
    "<w:r><w:t>c</w:t></w:r></w:p>"
  let (c1, s1) = @docx.open_docx_bytes(build_rich_docx(body))
  let p1 = s1.state().paragraph_ids()[0]
  let after1 = @edit.replace_text(s1, p1, 2, 3, "X\n\tY")
  let pa1 = after1.paragraph_by_id(p1).unwrap()
  assert_eq(pa1.text, "axX\n\tYzc")
  assert_eq(pa1.anchors[0].start, 1)
  assert_eq(pa1.anchors[0].end, 7)
  let (saved1, _) = @docx.save_docx(c1, s1.state())
  let raw1 = read_raw_doc_xml(saved1)
  assert_true(
    raw1.contains("<w:t v:tid=\"T1\">xX</w:t><w:br/><w:tab/><w:t>Yz</w:t>"),
  )
  assert_eq(count_occurrences(raw1, "v:uid=\"R1\""), 1)
  assert_eq(count_occurrences(raw1, "v:tid=\"T1\""), 1)
  assert_no_raw_control_in_t_elements(raw1)
  let (_, re1) = @docx.open_docx_bytes(saved1)
  let rp1 = re1.state().paragraph_by_id(re1.state().paragraph_ids()[0]).unwrap()
  assert_eq(rp1.text, pa1.text)
  assert_eq(rp1.anchors[0].start, pa1.anchors[0].start)
  assert_eq(rp1.anchors[0].end, pa1.anchors[0].end)

  // Bookmark boundary right before "\n" (offset 2) and right after "\n" (offset 3).
  let split_body = "<w:p><w:r><w:t>ab</w:t></w:r>" +
    "<w:bookmarkStart w:id=\"2\" w:name=\"Mid\"/><w:bookmarkEnd w:id=\"2\"/>" +
    "<w:r><w:t>cd</w:t></w:r></w:p>"
  let (c2, s2) = @docx.open_docx_bytes(build_rich_docx(split_body))
  let p2 = s2.state().paragraph_ids()[0]
  // Insert "\nX" right before the point bookmark at offset 2.
  let after2 = @edit.replace_text(s2, p2, 1, 2, "b\nX")
  let pa2 = after2.paragraph_by_id(p2).unwrap()
  assert_eq(pa2.text, "ab\nXcd")
  let (saved2, _) = @docx.save_docx(c2, s2.state())
  let raw2 = read_raw_doc_xml(saved2)
  assert_true(raw2.contains("<w:br/>"))
  assert_no_raw_control_in_t_elements(raw2)
  let (_, re2) = @docx.open_docx_bytes(saved2)
  let rp2 = re2.state().paragraph_by_id(re2.state().paragraph_ids()[0]).unwrap()
  assert_eq(rp2.text, pa2.text)
  assert_eq(rp2.anchors[0].start, pa2.anchors[0].start)
  assert_eq(rp2.anchors[0].end, pa2.anchors[0].end)

  // Pure "\n" replacing full bookmarked run text preserves non-space <w:t> attr once.
  let pure_body = "<w:p><w:r><w:t>a</w:t></w:r>" +
    "<w:bookmarkStart w:id=\"1\" w:name=\"Wrap\"/>" +
    "<w:r xmlns:v=\"urn:example\" v:uid=\"R1\"><w:t v:tid=\"T1\">b</w:t></w:r>" +
    "<w:bookmarkEnd w:id=\"1\"/>" +
    "<w:r><w:t>c</w:t></w:r></w:p>"
  let (c3, s3) = @docx.open_docx_bytes(build_rich_docx(pure_body))
  let p3 = s3.state().paragraph_ids()[0]
  let after3 = @edit.replace_text(s3, p3, 1, 2, "\n")
  let pa3 = after3.paragraph_by_id(p3).unwrap()
  let (saved3, _) = @docx.save_docx(c3, s3.state())
  let raw3 = read_raw_doc_xml(saved3)
  assert_true(raw3.contains("<w:t v:tid=\"T1\"></w:t><w:br/>"))
  assert_eq(count_occurrences(raw3, "v:tid=\"T1\""), 1)
  assert_no_raw_control_in_t_elements(raw3)
  let (_, re3) = @docx.open_docx_bytes(saved3)
  let rp3 = re3.state().paragraph_by_id(re3.state().paragraph_ids()[0]).unwrap()
  assert_eq(rp3.text, "a\nc")
  assert_eq(rp3.anchors[0].start, pa3.anchors[0].start)
  assert_eq(rp3.anchors[0].end, pa3.anchors[0].end)

  // Bookmark sits around a run and text with "\n" is inserted at offset 0.
  let inside_body = "<w:p><w:bookmarkStart w:id=\"3\" w:name=\"Pre\"/>" +
    "<w:r><w:t>abc</w:t></w:r>" +
    "<w:bookmarkEnd w:id=\"3\"/></w:p>"
  let (c4, s4) = @docx.open_docx_bytes(build_rich_docx(inside_body))
  let p4 = s4.state().paragraph_ids()[0]
  ignore(@edit.replace_text(s4, p4, 0, 0, "P\n"))
  let (saved4, _) = @docx.save_docx(c4, s4.state())
  let raw4 = read_raw_doc_xml(saved4)
  assert_true(
    raw4.contains(
      "<w:r><w:t>P</w:t><w:br/></w:r><w:bookmarkStart w:id=\"3\" w:name=\"Pre\"/><w:r><w:t>abc</w:t></w:r><w:bookmarkEnd w:id=\"3\"/>",
    ),
  )
  assert_no_raw_control_in_t_elements(raw4)
  let (_, re4) = @docx.open_docx_bytes(saved4)
  let rp4 = re4.state().paragraph_by_id(re4.state().paragraph_ids()[0]).unwrap()
  assert_eq(rp4.text, "P\nabc")
  assert_eq(rp4.anchors[0].start, 2)
  assert_eq(rp4.anchors[0].end, 5)
}

///|
test "R4 P0-01 shadowed default namespace and bookmarked hyperlink emit <br/>/<tab/> cleanly" {
  // Shadowed default namespace: existing <x:r><x:t>, empty <x:p/>, and bookmarked <x:p>.
  let shadowed_body = "<x:p xmlns:x=\"\{W_NS_TRANS}\" xmlns=\"urn:custom\"><x:r><x:t>abc</x:t></x:r></x:p>" +
    "<x:p xmlns:x=\"\{W_NS_TRANS}\" xmlns=\"urn:custom\"/>" +
    "<x:p xmlns:x=\"\{W_NS_TRANS}\" xmlns=\"urn:custom\">" +
    "<x:bookmarkStart x:id=\"9\" x:name=\"SB\"/><x:bookmarkEnd x:id=\"9\"/></x:p>"
  let (cs, ss) = @docx.open_docx_bytes(build_rich_docx(shadowed_body))
  let spids = ss.state().paragraph_ids()
  ignore(@edit.replace_text(ss, spids[0], 1, 2, "X\n\tY"))
  ignore(@edit.replace_paragraph_text(ss, spids[1], "X\n\tY"))
  ignore(@edit.replace_text(ss, spids[2], 0, 0, "X\n\tY"))
  let (saved_s, _) = @docx.save_docx(cs, ss.state())
  let raw_s = read_raw_doc_xml(saved_s)
  assert_eq(count_occurrences(raw_s, "<x:br/>"), 3)
  assert_eq(count_occurrences(raw_s, "<x:tab/>"), 3)
  assert_no_raw_control_in_t_elements(raw_s)
  let (_, re_s) = @docx.open_docx_bytes(saved_s)
  let rpids = re_s.state().paragraph_ids()
  assert_eq(re_s.state().paragraph_by_id(rpids[0]).unwrap().text, "aX\n\tYc")
  assert_eq(re_s.state().paragraph_by_id(rpids[1]).unwrap().text, "X\n\tY")
  assert_eq(re_s.state().paragraph_by_id(rpids[2]).unwrap().text, "X\n\tY")
  assert_eq(re_s.state().paragraph_by_id(rpids[2]).unwrap().anchors.length(), 1)

  // Bookmarked <w:hyperlink> editing text with "\n" and "\t" emits <w:br/>/<w:tab/> inside hyperlink.
  let hl_body = "<w:p><w:bookmarkStart w:id=\"12\" w:name=\"HL\"/>" +
    "<w:hyperlink w:anchor=\"Target\"><w:r><w:t>abc</w:t></w:r></w:hyperlink>" +
    "<w:bookmarkEnd w:id=\"12\"/><w:r><w:t>def</w:t></w:r></w:p>"
  let (ch, sh) = @docx.open_docx_bytes(build_rich_docx(hl_body))
  let ph = sh.state().paragraph_ids()[0]
  let after_h = @edit.replace_text(sh, ph, 1, 2, "X\n\tY")
  let pah = after_h.paragraph_by_id(ph).unwrap()
  assert_eq(pah.text, "aX\n\tYcdef")
  assert_eq(pah.anchors[0].start, 0)
  assert_eq(pah.anchors[0].end, 6)
  let (saved_h, _) = @docx.save_docx(ch, sh.state())
  let raw_h = read_raw_doc_xml(saved_h)
  assert_true(
    raw_h.contains(
      "<w:hyperlink w:anchor=\"Target\"><w:r><w:t>aX</w:t><w:br/><w:tab/><w:t>Yc</w:t></w:r></w:hyperlink>",
    ),
  )
  assert_no_raw_control_in_t_elements(raw_h)
  let (_, re_h) = @docx.open_docx_bytes(saved_h)
  let rph = re_h
    .state()
    .paragraph_by_id(re_h.state().paragraph_ids()[0])
    .unwrap()
  assert_eq(rph.text, pah.text)
  assert_eq(rph.anchors[0].start, pah.anchors[0].start)
  assert_eq(rph.anchors[0].end, pah.anchors[0].end)
}

///|
test "R4 P0-01 disallowed XML 1.0 control chars rejected pre-commit" {
  let (c, s) = @docx.open_docx_bytes(
    build_rich_docx("<w:p><w:r><w:t>abc</w:t></w:r></w:p>"),
  )
  let pid = s.state().paragraph_ids()[0]
  for bad in ["\u{0000}", "\u{0007}", "X\u{0000}Y", "X\u{0007}Y"] {
    let res : Result[@model.DocumentState, _] = Ok(
      @edit.replace_text(s, pid, 1, 2, bad),
    ) catch {
      e => Err(e)
    }
    assert_true(res is Err(@base.InvalidTarget(..)))
  }
  assert_eq(s.state().has_dirty_paragraphs(), false)
  assert_eq(s.can_undo(), false)
  assert_eq(s.state().paragraph_by_id(pid).unwrap().text, "abc")
  let (_, metrics) = @docx.save_docx(c, s.state())
  assert_eq(metrics.rewritten_parts, 0)
}
