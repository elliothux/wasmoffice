///|
fn assert_no_nested_w_runs(raw_xml : String) -> Unit raise {
  let doc = @xml.XmlDocument::parse_string(raw_xml) catch { _ => panic() }
  let nodes = doc.nodes()
  for node in nodes {
    if node.local_name == "r" && node.canonical_namespace_uri() == W_NS_TRANS {
      let mut pid = node.parent
      while pid >= 0 {
        let p = nodes[pid]
        assert_false(
          p.local_name == "r" && p.canonical_namespace_uri() == W_NS_TRANS,
        )
        pid = p.parent
      }
    }
  }
}

///|
fn assert_all_x_inline_in_w_ns(raw_xml : String) -> Unit raise {
  let doc = @xml.XmlDocument::parse_string(raw_xml) catch { _ => panic() }
  for node in doc.nodes() {
    if node.prefix == Some("x") &&
      (
        node.local_name == "t" ||
        node.local_name == "br" ||
        node.local_name == "tab"
      ) {
      assert_eq(node.canonical_namespace_uri(), W_NS_TRANS)
    }
  }
}

///|
fn assert_anchor_ranges_eq(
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
test "R5 P0-01 Codex counterexample: ab -> insert LF+TAB -> save/reopen -> insert ! at 2" {
  let base_docx = build_rich_docx("<w:p><w:r><w:t>ab</w:t></w:r></w:p>")
  let (c1, s1) = @docx.open_docx_bytes(base_docx)
  let p1 = s1.state().paragraph_ids()[0]
  let after1 = @edit.replace_text(s1, p1, 1, 1, "\n\t")
  assert_eq(after1.paragraph_by_id(p1).unwrap().text, "a\n\tb")
  let (saved1, _) = @docx.save_docx(c1, s1.state())
  let raw1 = read_raw_doc_xml(saved1)
  assert_no_raw_control_in_t_elements(raw1)
  assert_no_nested_w_runs(raw1)

  let (c2, s2) = @docx.open_docx_bytes(saved1)
  let p2 = s2.state().paragraph_ids()[0]
  assert_eq(s2.state().paragraph_by_id(p2).unwrap().text, "a\n\tb")
  let after2 = @edit.replace_text(s2, p2, 2, 2, "!")
  assert_eq(after2.paragraph_by_id(p2).unwrap().text, "a\n!\tb")
  let (saved2, _) = @docx.save_docx(c2, s2.state())
  let raw2 = read_raw_doc_xml(saved2)
  assert_true(
    raw2.contains("<w:t>a</w:t><w:br/><w:t>!</w:t><w:tab/><w:t>b</w:t>"),
  )
  assert_no_raw_control_in_t_elements(raw2)
  assert_no_nested_w_runs(raw2)

  let (_, re2) = @docx.open_docx_bytes(saved2)
  let rp2 = re2.state().paragraph_by_id(re2.state().paragraph_ids()[0]).unwrap()
  assert_eq(rp2.text, "a\n!\tb")

  // Undo/redo restores exact text and dirty flags.
  let undone = @edit.undo(s2).unwrap()
  assert_eq(undone.paragraph_by_id(p2).unwrap().text, "a\n\tb")
  assert_eq(undone.has_dirty_paragraphs(), false)
  let redone = @edit.redo(s2).unwrap()
  assert_eq(redone.paragraph_by_id(p2).unwrap().text, "a\n!\tb")
  assert_eq(redone.has_dirty_paragraphs(), true)
}

///|
test "R5 P0-01 all 4 control combinations, edges, and w:cr intra-run insert" {
  let cases = [
    (
      "<w:p><w:r><w:br/><w:tab/></w:r></w:p>", 1, "!", "\n!\t", "<w:br/><w:t>!</w:t><w:tab/>",
    ),
    (
      "<w:p><w:r><w:tab/><w:tab/></w:r></w:p>", 1, "!", "\t!\t", "<w:tab/><w:t>!</w:t><w:tab/>",
    ),
    (
      "<w:p><w:r><w:br/><w:br/></w:r></w:p>", 1, "!", "\n!\n", "<w:br/><w:t>!</w:t><w:br/>",
    ),
    (
      "<w:p><w:r><w:t>a</w:t><w:br/><w:tab/><w:t>b</w:t></w:r></w:p>", 2, "!", "a\n!\tb",
      "<w:t>a</w:t><w:br/><w:t>!</w:t><w:tab/><w:t>b</w:t>",
    ),
    (
      "<w:p><w:r><w:br/><w:tab/></w:r></w:p>", 0, "S", "S\n\t", "<w:t>S</w:t><w:br/><w:tab/>",
    ),
    (
      "<w:p><w:r><w:br/><w:tab/></w:r></w:p>", 2, "E", "\n\tE", "<w:br/><w:tab/><w:t>E</w:t>",
    ),
    (
      "<w:p><w:r><w:cr/><w:tab/></w:r></w:p>", 1, "!", "\r!\t", "<w:cr/><w:t>!</w:t><w:tab/>",
    ),
  ]
  for tc in cases {
    let (body, off, ins, expected_text, expected_xml) = tc
    let (c, s) = @docx.open_docx_bytes(build_rich_docx(body))
    let pid = s.state().paragraph_ids()[0]
    let after = @edit.replace_text(s, pid, off, off, ins)
    assert_eq(after.paragraph_by_id(pid).unwrap().text, expected_text)
    let (saved, _) = @docx.save_docx(c, s.state())
    let raw = read_raw_doc_xml(saved)
    assert_true(raw.contains(expected_xml))
    assert_no_raw_control_in_t_elements(raw)
    assert_no_nested_w_runs(raw)
    let (_, re) = @docx.open_docx_bytes(saved)
    assert_eq(
      re.state().paragraph_by_id(re.state().paragraph_ids()[0]).unwrap().text,
      expected_text,
    )
  }
}

///|
test "R5 P0-01 three-round edit with multi-segment X+LF+Y insert between LF and TAB" {
  let base_docx = build_rich_docx("<w:p><w:r><w:t>ab</w:t></w:r></w:p>")
  // Round 1: ab -> a\n\tb
  let (c1, s1) = @docx.open_docx_bytes(base_docx)
  let p1 = s1.state().paragraph_ids()[0]
  ignore(@edit.replace_text(s1, p1, 1, 1, "\n\t"))
  let (saved1, _) = @docx.save_docx(c1, s1.state())

  // Round 2: a\n\tb -> a\nX\nY\tb
  let (c2, s2) = @docx.open_docx_bytes(saved1)
  let p2 = s2.state().paragraph_ids()[0]
  assert_eq(s2.state().paragraph_by_id(p2).unwrap().text, "a\n\tb")
  ignore(@edit.replace_text(s2, p2, 2, 2, "X\nY"))
  let (saved2, _) = @docx.save_docx(c2, s2.state())
  let raw2 = read_raw_doc_xml(saved2)
  assert_true(raw2.contains("<w:br/><w:t>X</w:t><w:br/><w:t>Y</w:t><w:tab/>"))
  assert_no_raw_control_in_t_elements(raw2)
  assert_no_nested_w_runs(raw2)

  // Round 3: insert "Z" right after "X\n" (offset 4 in "a\nX\nY\tb")
  let (c3, s3) = @docx.open_docx_bytes(saved2)
  let p3 = s3.state().paragraph_ids()[0]
  assert_eq(s3.state().paragraph_by_id(p3).unwrap().text, "a\nX\nY\tb")
  ignore(@edit.replace_text(s3, p3, 4, 4, "Z"))
  let (saved3, _) = @docx.save_docx(c3, s3.state())
  let raw3 = read_raw_doc_xml(saved3)
  assert_no_raw_control_in_t_elements(raw3)
  assert_no_nested_w_runs(raw3)
  let (_, re3) = @docx.open_docx_bytes(saved3)
  assert_eq(
    re3.state().paragraph_by_id(re3.state().paragraph_ids()[0]).unwrap().text,
    "a\nX\nZY\tb",
  )
}

///|
test "R5 P0-01 bold run and shadowed default namespace keep formatting and W_NS" {
  // Bold run: inserting "!" at offset 1 stays inside bold <w:r> with no nested <w:r>.
  let bold_docx = build_rich_docx(
    "<w:p><w:r><w:rPr><w:b/></w:rPr><w:br/><w:tab/></w:r></w:p>",
  )
  let (cb, sb) = @docx.open_docx_bytes(bold_docx)
  let pb = sb.state().paragraph_ids()[0]
  ignore(@edit.replace_text(sb, pb, 1, 1, "!"))
  let (saved_b, _) = @docx.save_docx(cb, sb.state())
  let raw_b = read_raw_doc_xml(saved_b)
  assert_true(
    raw_b.contains(
      "<w:r><w:rPr><w:b/></w:rPr><w:br/><w:t>!</w:t><w:tab/></w:r>",
    ),
  )
  assert_no_nested_w_runs(raw_b)
  let (_, re_b) = @docx.open_docx_bytes(saved_b)
  assert_eq(
    re_b.state().paragraph_by_id(re_b.state().paragraph_ids()[0]).unwrap().text,
    "\n!\t",
  )

  // Shadowed default namespace: insert "!" and "X\nY".
  let sh_body = "<x:p xmlns:x=\"\{W_NS_TRANS}\" xmlns=\"urn:custom\"><x:r><x:br/><x:tab/></x:r></x:p>" +
    "<x:p xmlns:x=\"\{W_NS_TRANS}\" xmlns=\"urn:custom\"><x:r><x:br/><x:tab/></x:r></x:p>"
  let (cs, ss) = @docx.open_docx_bytes(build_rich_docx(sh_body))
  let spids = ss.state().paragraph_ids()
  ignore(@edit.replace_text(ss, spids[0], 1, 1, "!"))
  ignore(@edit.replace_text(ss, spids[1], 1, 1, "X\nY"))
  let (saved_s, _) = @docx.save_docx(cs, ss.state())
  let raw_s = read_raw_doc_xml(saved_s)
  assert_true(raw_s.contains("<x:br/><x:t>!</x:t><x:tab/>"))
  assert_true(raw_s.contains("<x:br/><x:t>X</x:t><x:br/><x:t>Y</x:t><x:tab/>"))
  assert_all_x_inline_in_w_ns(raw_s)
  assert_no_raw_control_in_t_elements(raw_s)
  assert_no_nested_w_runs(raw_s)
  let (_, re_s) = @docx.open_docx_bytes(saved_s)
  let rpids = re_s.state().paragraph_ids()
  assert_eq(re_s.state().paragraph_by_id(rpids[0]).unwrap().text, "\n!\t")
  assert_eq(re_s.state().paragraph_by_id(rpids[1]).unwrap().text, "\nX\nY\t")
}

///|
test "R5 P0-01 bookmarked run and bookmarked hyperlink preserve text and anchors" {
  let bm_body = "<w:p><w:bookmarkStart w:id=\"0\" w:name=\"b\"/>" +
    "<w:r><w:t>a</w:t><w:br/><w:tab/><w:t>b</w:t></w:r>" +
    "<w:bookmarkEnd w:id=\"0\"/></w:p>"
  let bm_docx = build_rich_docx(bm_body)
  let bm_cases = [
    (2, "!", "a\n!\tb", 0, 5),
    (0, "!", "!a\n\tb", 1, 5),
    (4, "!", "a\n\tb!", 0, 4),
  ]
  for tc in bm_cases {
    let (off, ins, expected_text, exp_start, exp_end) = tc
    let (c, s) = @docx.open_docx_bytes(bm_docx)
    let pid = s.state().paragraph_ids()[0]
    let after = @edit.replace_text(s, pid, off, off, ins)
    let pa = after.paragraph_by_id(pid).unwrap()
    assert_eq(pa.text, expected_text)
    assert_eq(pa.anchors[0].start, exp_start)
    assert_eq(pa.anchors[0].end, exp_end)
    let (saved, _) = @docx.save_docx(c, s.state())
    let raw = read_raw_doc_xml(saved)
    assert_no_raw_control_in_t_elements(raw)
    assert_no_nested_w_runs(raw)
    let (_, re) = @docx.open_docx_bytes(saved)
    let rp = re.state().paragraph_by_id(re.state().paragraph_ids()[0]).unwrap()
    assert_eq(rp.text, pa.text)
    assert_anchor_ranges_eq(rp.anchors, pa.anchors)
  }

  // Bookmarked <w:hyperlink> containing <w:r><w:t>a</w:t><w:br/><w:tab/><w:t>b</w:t></w:r>.
  let hl_body = "<w:p><w:bookmarkStart w:id=\"1\" w:name=\"hl\"/>" +
    "<w:hyperlink w:anchor=\"Dest\"><w:r><w:t>a</w:t><w:br/><w:tab/><w:t>b</w:t></w:r></w:hyperlink>" +
    "<w:bookmarkEnd w:id=\"1\"/></w:p>"
  let (ch, sh) = @docx.open_docx_bytes(build_rich_docx(hl_body))
  let ph = sh.state().paragraph_ids()[0]
  let after_h = @edit.replace_text(sh, ph, 2, 2, "!")
  let pah = after_h.paragraph_by_id(ph).unwrap()
  assert_eq(pah.text, "a\n!\tb")
  assert_eq(pah.anchors[0].start, 0)
  assert_eq(pah.anchors[0].end, 5)
  let (saved_h, _) = @docx.save_docx(ch, sh.state())
  let raw_h = read_raw_doc_xml(saved_h)
  assert_true(
    raw_h.contains(
      "<w:hyperlink w:anchor=\"Dest\"><w:r><w:t>a</w:t><w:br/><w:t>!</w:t><w:tab/><w:t>b</w:t></w:r></w:hyperlink>",
    ),
  )
  assert_no_raw_control_in_t_elements(raw_h)
  assert_no_nested_w_runs(raw_h)
  let (_, re_h) = @docx.open_docx_bytes(saved_h)
  let rph = re_h
    .state()
    .paragraph_by_id(re_h.state().paragraph_ids()[0])
    .unwrap()
  assert_eq(rph.text, pah.text)
  assert_anchor_ranges_eq(rph.anchors, pah.anchors)
}

///|
test "R5 P0-01 multiple intra-run inserts in one session and two-round anchor migration" {
  // \n\n\n -> insert A at 1 -> \nA\n\n -> insert B at 3 -> \nA\nB\n
  let multi_docx = build_rich_docx(
    "<w:p><w:r><w:br/><w:br/><w:br/></w:r></w:p>",
  )
  let (cm, sm) = @docx.open_docx_bytes(multi_docx)
  let pm = sm.state().paragraph_ids()[0]
  ignore(@edit.replace_text(sm, pm, 1, 1, "A"))
  ignore(@edit.replace_text(sm, pm, 3, 3, "B"))
  assert_eq(sm.state().paragraph_by_id(pm).unwrap().text, "\nA\nB\n")
  let (saved_m, _) = @docx.save_docx(cm, sm.state())
  let raw_m = read_raw_doc_xml(saved_m)
  assert_true(raw_m.contains("<w:br/><w:t>A</w:t><w:br/><w:t>B</w:t><w:br/>"))
  assert_no_nested_w_runs(raw_m)
  let (_, re_m) = @docx.open_docx_bytes(saved_m)
  assert_eq(
    re_m.state().paragraph_by_id(re_m.state().paragraph_ids()[0]).unwrap().text,
    "\nA\nB\n",
  )

  // Two-round anchor migration with bold bookmarked run:
  // Round 1: insert "P" at 0 (shifts bookmark [0,2) -> [1,3))
  // Round 2: insert "!" between \n and \t at offset 2 (expands bookmark [1,3) -> [1,4))
  let mig_body = "<w:p><w:bookmarkStart w:id=\"7\" w:name=\"m\"/>" +
    "<w:r><w:rPr><w:b/></w:rPr><w:br/><w:tab/></w:r>" +
    "<w:bookmarkEnd w:id=\"7\"/></w:p>"
  let (c1, s1) = @docx.open_docx_bytes(build_rich_docx(mig_body))
  let p1 = s1.state().paragraph_ids()[0]
  let a1 = @edit.replace_text(s1, p1, 0, 0, "P")
  let pa1 = a1.paragraph_by_id(p1).unwrap()
  assert_eq(pa1.text, "P\n\t")
  assert_eq(pa1.anchors[0].start, 1)
  assert_eq(pa1.anchors[0].end, 3)
  let (saved1, _) = @docx.save_docx(c1, s1.state())
  let (c2, s2) = @docx.open_docx_bytes(saved1)
  let p2 = s2.state().paragraph_ids()[0]
  let sp2 = s2.state().paragraph_by_id(p2).unwrap()
  assert_eq(sp2.text, "P\n\t")
  assert_anchor_ranges_eq(sp2.anchors, pa1.anchors)
  let a2 = @edit.replace_text(s2, p2, 2, 2, "!")
  let pa2 = a2.paragraph_by_id(p2).unwrap()
  assert_eq(pa2.text, "P\n!\t")
  assert_eq(pa2.anchors[0].start, 1)
  assert_eq(pa2.anchors[0].end, 4)
  let (saved2, _) = @docx.save_docx(c2, s2.state())
  let raw2 = read_raw_doc_xml(saved2)
  assert_no_nested_w_runs(raw2)
  let (_, re2) = @docx.open_docx_bytes(saved2)
  let rp2 = re2.state().paragraph_by_id(re2.state().paragraph_ids()[0]).unwrap()
  assert_eq(rp2.text, "P\n!\t")
  assert_anchor_ranges_eq(rp2.anchors, pa2.anchors)
}

///|
test "R5 P0-01 paragraph-level InsertedAt strictly inside existing run_spans is rejected" {
  let pid = @base.NodeId::new(1UL)
  let br = @model.ProtectedSpan::new(
    kind=@model.InlineObject,
    label="w:br",
    start=0,
    end=1,
    xml_node_id=10,
    before_xml_offset=100,
    after_xml_offset=200,
    run_xml_id=5,
    in_run_before_offset=110,
    in_run_after_offset=120,
  )
  let tab = @model.ProtectedSpan::new(
    kind=@model.InlineObject,
    label="w:tab",
    start=1,
    end=2,
    xml_node_id=11,
    before_xml_offset=100,
    after_xml_offset=200,
    run_xml_id=5,
    in_run_before_offset=120,
    in_run_after_offset=130,
  )
  let bm_left = @model.InlineAnchor::new(
    id="bookmark:0",
    kind=@model.Bookmark,
    name=Some("left"),
    start=0,
    end=1,
    start_affinity=@model.After,
    end_affinity=@model.Before,
    migratable=true,
    xml_node_id=20,
    end_xml_node_id=21,
    xml_direct_child=true,
  )
  let bm_right = @model.InlineAnchor::new(
    id="bookmark:1",
    kind=@model.Bookmark,
    name=Some("right"),
    start=1,
    end=2,
    start_affinity=@model.After,
    end_affinity=@model.Before,
    migratable=true,
    xml_node_id=22,
    end_xml_node_id=23,
    xml_direct_child=true,
  )
  let r1 = @model.RunSlice::new(
    start=0,
    end=1,
    text="\n",
    origin=@model.NonEditable(xml_node_id=10),
  )
  let r2 = @model.RunSlice::new(
    start=1,
    end=2,
    text="\t",
    origin=@model.NonEditable(xml_node_id=11),
  )
  let p = @model.Paragraph::new(
    id=pid,
    xml_node_id=1,
    insert_start_offset=100,
    insert_end_offset=200,
    text="\n\t",
    runs=ReadOnlyArray::from_array([r1, r2]),
    anchors=ReadOnlyArray::from_array([bm_left, bm_right]),
    protected_spans=ReadOnlyArray::from_array([br, tab]),
  )
  let s = @edit.DocumentSession::new(
    doc_id=@base.DocumentId::new(1UL),
    origin_digest="sha256:r5",
    paragraphs=[p],
  )
  let res : Result[@model.DocumentState, _] = Ok(
    @edit.replace_text(s, pid, 1, 1, "!"),
  ) catch {
    e => Err(e)
  }
  match res {
    Err(@base.ResourceViolation(reason~, ..)) =>
      assert_true(reason.contains("inserted_run_in_existing_run"))
    _ => panic()
  }
  assert_eq(s.state().paragraph_by_id(pid).unwrap().text, "\n\t")
  assert_eq(s.state().has_dirty_paragraphs(), false)
}
