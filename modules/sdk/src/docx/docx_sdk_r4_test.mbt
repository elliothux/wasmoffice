///|
fn read_ascii_doc_xml(docx_bytes : Bytes) -> String raise @base.CoreError {
  let zip = @archive.ZipArchive::open(
    @archive.ByteSource::from_bytes(docx_bytes),
  )
  let raw = zip.read_entry("word/document.xml")
  let buf = StringBuilder(capacity=raw.length())
  for i in 0..<raw.length() {
    let b = raw[i].to_int()
    if b < 0x80 {
      buf.write_char(b.unsafe_to_char())
    } else {
      panic()
    }
  }
  buf.to_string()
}

///|
fn r4_count_occurrences(haystack : String, needle : String) -> Int32 {
  if needle.is_empty() {
    return 0
  }
  let mut count = 0
  let mut i = 0
  while i + needle.length() <= haystack.length() {
    if haystack.unsafe_substring(start=i, end=i + needle.length()) == needle {
      count += 1
      i += needle.length()
    } else {
      i += 1
    }
  }
  count
}

///|
test "R4 P0-01 DocxSession newline, tab, CRLF, CR round-trip and undo/redo" {
  let primary = @common.SaveTarget::Primary("primary:memory")
  let base_bytes = make_ascii_docx("<w:p><w:r><w:t>abc</w:t></w:r></w:p>")
  // 1. Replacing "b" with "X\nY" emits <w:t>aX</w:t><w:br/><w:t>Yc</w:t> and round-trips.
  let s1 = @docx.DocxSession::open_bytes(base_bytes)
  let p1 = s1.paragraph_ids()[0]
  ignore(s1.replace_text(p1, 1, 2, "X\nY"))
  assert_eq(s1.paragraph_text(p1), "aX\nYc")
  let req1 = s1.prepare_save(target=primary)
  let xml1 = read_ascii_doc_xml(req1.output_bytes())
  assert_true(xml1.contains("<w:t>aX</w:t><w:br/><w:t>Yc</w:t>"))
  let re1 = @docx.DocxSession::open_bytes(req1.output_bytes())
  assert_eq(re1.paragraph_text(re1.paragraph_ids()[0]), "aX\nYc")
  assert_eq(s1.undo(), true)
  assert_eq(s1.paragraph_text(p1), "abc")
  assert_eq(s1.is_dirty(), false)
  assert_eq(s1.redo(), true)
  assert_eq(s1.paragraph_text(p1), "aX\nYc")

  // 2. Tab, whitespace segments, double LF, pure LF, CRLF, and standalone CR.
  let cases = [
    ("\t", "a\tc", "<w:t>a</w:t><w:tab/><w:t>c</w:t>"),
    (
      "a \n b", "aa \n bc", "<w:t xml:space=\"preserve\">aa </w:t><w:br/><w:t xml:space=\"preserve\"> bc</w:t>",
    ),
    ("a\n\nb", "aa\n\nbc", "<w:t>aa</w:t><w:br/><w:br/><w:t>bc</w:t>"),
    ("X\r\nY", "aX\nYc", "<w:t>aX</w:t><w:br/><w:t>Yc</w:t>"),
    ("X\rY", "aX\nYc", "<w:t>aX</w:t><w:br/><w:t>Yc</w:t>"),
  ]
  for tc in cases {
    let (repl, expected_text, expected_xml) = tc
    let s = @docx.DocxSession::open_bytes(base_bytes)
    let pid = s.paragraph_ids()[0]
    ignore(s.replace_text(pid, 1, 2, repl))
    assert_eq(s.paragraph_text(pid), expected_text)
    let req = s.prepare_save(target=primary)
    let xml = read_ascii_doc_xml(req.output_bytes())
    assert_true(xml.contains(expected_xml))
    let re = @docx.DocxSession::open_bytes(req.output_bytes())
    assert_eq(re.paragraph_text(re.paragraph_ids()[0]), expected_text)
  }

  let sp = @docx.DocxSession::open_bytes(base_bytes)
  let pp = sp.paragraph_ids()[0]
  ignore(sp.replace_paragraph_text(pp, "\n"))
  let req_p = sp.prepare_save(target=primary)
  assert_true(
    read_ascii_doc_xml(req_p.output_bytes()).contains("<w:r><w:br/></w:r>"),
  )
  let re_p = @docx.DocxSession::open_bytes(req_p.output_bytes())
  assert_eq(re_p.paragraph_text(re_p.paragraph_ids()[0]), "\n")
}

///|
test "R4 P0-01 DocxSession bookmarked split, shadowed ns, hyperlink, and XML 1.0 rejection" {
  let primary = @common.SaveTarget::Primary("primary:memory")
  let w_ns = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"

  // Bookmarked paragraph wrapping "xbz"; replacing "b" with "X\n\tY" expands bookmark to [1, 7).
  let bm_bytes = make_ascii_docx(
    "<w:p><w:r><w:t>a</w:t></w:r>" +
    "<w:bookmarkStart w:id=\"1\" w:name=\"Wrap\"/>" +
    "<w:r><w:t>xbz</w:t></w:r>" +
    "<w:bookmarkEnd w:id=\"1\"/>" +
    "<w:r><w:t>c</w:t></w:r></w:p>",
  )
  let sb = @docx.DocxSession::open_bytes(bm_bytes)
  let pb = sb.paragraph_ids()[0]
  ignore(sb.replace_text(pb, 2, 3, "X\n\tY"))
  assert_eq(sb.anchors(pb)[0].start, 1)
  assert_eq(sb.anchors(pb)[0].end, 7)
  let req_b = sb.prepare_save(target=primary)
  let xml_b = read_ascii_doc_xml(req_b.output_bytes())
  assert_true(xml_b.contains("<w:t>xX</w:t><w:br/><w:tab/><w:t>Yz</w:t>"))
  let re_b = @docx.DocxSession::open_bytes(req_b.output_bytes())
  let rpb = re_b.paragraph_ids()[0]
  assert_eq(re_b.paragraph_text(rpb), sb.paragraph_text(pb))
  assert_eq(re_b.anchors(rpb)[0].start, sb.anchors(pb)[0].start)
  assert_eq(re_b.anchors(rpb)[0].end, sb.anchors(pb)[0].end)

  // Shadowed default namespace: existing <x:r><x:t> and empty <x:p/>.
  let sh_bytes = make_ascii_docx(
    "<x:p xmlns:x=\"\{w_ns}\" xmlns=\"urn:custom\"><x:r><x:t>abc</x:t></x:r></x:p>" +
    "<x:p xmlns:x=\"\{w_ns}\" xmlns=\"urn:custom\"/>",
  )
  let ss = @docx.DocxSession::open_bytes(sh_bytes)
  let spids = ss.paragraph_ids()
  ignore(ss.replace_text(spids[0], 1, 2, "X\n\tY"))
  ignore(ss.replace_paragraph_text(spids[1], "X\n\tY"))
  let req_s = ss.prepare_save(target=primary)
  let xml_s = read_ascii_doc_xml(req_s.output_bytes())
  assert_eq(r4_count_occurrences(xml_s, "<x:br/>"), 2)
  assert_eq(r4_count_occurrences(xml_s, "<x:tab/>"), 2)
  let re_s = @docx.DocxSession::open_bytes(req_s.output_bytes())
  let rpids = re_s.paragraph_ids()
  assert_eq(re_s.paragraph_text(rpids[0]), "aX\n\tYc")
  assert_eq(re_s.paragraph_text(rpids[1]), "X\n\tY")

  // Bookmarked <w:hyperlink> editing with "\n" and "\t".
  let hl_bytes = make_ascii_docx(
    "<w:p><w:bookmarkStart w:id=\"12\" w:name=\"HL\"/>" +
    "<w:hyperlink w:anchor=\"Target\"><w:r><w:t>abc</w:t></w:r></w:hyperlink>" +
    "<w:bookmarkEnd w:id=\"12\"/><w:r><w:t>def</w:t></w:r></w:p>",
  )
  let sh = @docx.DocxSession::open_bytes(hl_bytes)
  let ph = sh.paragraph_ids()[0]
  ignore(sh.replace_text(ph, 1, 2, "X\n\tY"))
  let req_h = sh.prepare_save(target=primary)
  let xml_h = read_ascii_doc_xml(req_h.output_bytes())
  assert_true(
    xml_h.contains(
      "<w:hyperlink w:anchor=\"Target\"><w:r><w:t>aX</w:t><w:br/><w:tab/><w:t>Yc</w:t></w:r></w:hyperlink>",
    ),
  )
  let re_h = @docx.DocxSession::open_bytes(req_h.output_bytes())
  let rph = re_h.paragraph_ids()[0]
  assert_eq(re_h.paragraph_text(rph), sh.paragraph_text(ph))
  assert_eq(re_h.anchors(rph)[0].start, sh.anchors(ph)[0].start)
  assert_eq(re_h.anchors(rph)[0].end, sh.anchors(ph)[0].end)

  // Disallowed XML 1.0 control chars rejected pre-commit with is_dirty() == false.
  let bad = @docx.DocxSession::open_bytes(
    make_ascii_docx("<w:p><w:r><w:t>abc</w:t></w:r></w:p>"),
  )
  let bad_pid = bad.paragraph_ids()[0]
  for ch in ["\u{0000}", "\u{0007}"] {
    let res : Result[@base.VersionId, _] = Ok(
      bad.replace_text(bad_pid, 1, 2, ch),
    ) catch {
      e => Err(e)
    }
    assert_true(res is Err(@base.InvalidTarget(..)))
  }
  assert_eq(bad.is_dirty(), false)
  assert_eq(bad.can_undo(), false)
  assert_eq(bad.paragraph_text(bad_pid), "abc")
}
