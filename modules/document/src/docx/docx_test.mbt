///|
const W_NS_TRANS : String = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"

///|
const W_NS_STRICT : String = "http://purl.oclc.org/ooxml/wordprocessingml/main"

///|
fn build_rich_docx(
  body_inner : String,
  settings_xml? : String,
  doc_encoding~ : String = "utf-8",
  extra_parts~ : Array[(String, Bytes)] = [],
  extra_rels~ : String = "",
  extra_ct~ : String = "",
  comment~ : String = "",
  force_zip64~ : Bool = false,
  strict~ : Bool = false,
) -> Bytes raise @base.CoreError {
  let w_ns = if strict { W_NS_STRICT } else { W_NS_TRANS }
  let r_ns = if strict {
    "http://purl.oclc.org/ooxml/officeDocument/relationships"
  } else {
    "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
  }
  let office_rel = if strict {
    "http://purl.oclc.org/ooxml/officeDocument/relationships/officeDocument"
  } else {
    "http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument"
  }
  let styles_rel = if strict {
    "http://purl.oclc.org/ooxml/officeDocument/relationships/styles"
  } else {
    "http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles"
  }
  let settings_rel = if strict {
    "http://purl.oclc.org/ooxml/officeDocument/relationships/settings"
  } else {
    "http://schemas.openxmlformats.org/officeDocument/2006/relationships/settings"
  }
  let image_rel = if strict {
    "http://purl.oclc.org/ooxml/officeDocument/relationships/image"
  } else {
    "http://schemas.openxmlformats.org/officeDocument/2006/relationships/image"
  }
  let cxml_rel = if strict {
    "http://purl.oclc.org/ooxml/officeDocument/relationships/customXml"
  } else {
    "http://schemas.openxmlformats.org/officeDocument/2006/relationships/customXml"
  }
  let settings_ct = match settings_xml {
    Some(_) =>
      "<Override PartName=\"/word/settings.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.settings+xml\"/>"
    None => ""
  }
  let ct = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" +
    "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">" +
    "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>" +
    "<Default Extension=\"xml\" ContentType=\"application/xml\"/>" +
    "<Default Extension=\"png\" ContentType=\"image/png\"/>" +
    "<Override PartName=\"/word/document.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml\"/>" +
    "<Override PartName=\"/word/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml\"/>" +
    settings_ct +
    extra_ct +
    "</Types>"
  let root_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rId1\" Type=\"\{office_rel}\" Target=\"word/document.xml\"/>" +
    "</Relationships>"
  let settings_rel_xml = match settings_xml {
    Some(_) =>
      "<Relationship Id=\"rId4\" Type=\"\{settings_rel}\" Target=\"settings.xml\"/>"
    None => ""
  }
  let doc_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rId1\" Type=\"\{styles_rel}\" Target=\"styles.xml\"/>" +
    "<Relationship Id=\"rId2\" Type=\"\{image_rel}\" Target=\"media/image1.png\"/>" +
    "<Relationship Id=\"rId3\" Type=\"\{cxml_rel}\" Target=\"../customXml/item1.xml\"/>" +
    settings_rel_xml +
    extra_rels +
    "</Relationships>"
  let decl_enc = match doc_encoding {
    "utf-16le" | "utf-16be" => "UTF-16"
    "iso-8859-1" => "ISO-8859-1"
    _ => "UTF-8"
  }
  let doc_xml_str = "<?xml version=\"1.0\" encoding=\"\{decl_enc}\" standalone=\"yes\"?>" +
    "<w:document xmlns:w=\"\{w_ns}\" xmlns:r=\"\{r_ns}\" xmlns:mc=\"http://schemas.openxmlformats.org/markup-compatibility/2006\" xmlns:m=\"http://schemas.openxmlformats.org/officeDocument/2006/math\" xmlns:ext=\"http://example.com/unknown-ext\" mc:Ignorable=\"ext\">" +
    "<w:body>\{body_inner}<w:sectPr/></w:body></w:document>"
  let doc_bytes = encode_xml(doc_xml_str, doc_encoding)
  let styles_bytes = @utf8.encode(
    "<?xml version=\"1.0\" encoding=\"UTF-8\"?><w:styles xmlns:w=\"\{w_ns}\"><w:style w:type=\"paragraph\" w:styleId=\"Heading1\"/></w:styles>",
  )
  let img_bytes = Bytes::from_array([
    0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d,
  ])
  let cxml_bytes = @utf8.encode(
    "<b:Sources xmlns:b=\"http://schemas.openxmlformats.org/officeDocument/2006/bibliography\"><b:Source><b:Tag>Doe2020</b:Tag></b:Source></b:Sources>",
  )
  let entries : Array[(String, Bytes)] = [
    ("[Content_Types].xml", @utf8.encode(ct)),
    ("_rels/.rels", @utf8.encode(root_rels)),
    ("word/document.xml", doc_bytes),
    ("word/_rels/document.xml.rels", @utf8.encode(doc_rels)),
    ("word/styles.xml", styles_bytes),
    ("word/media/image1.png", img_bytes),
    ("customXml/item1.xml", cxml_bytes),
  ]
  if settings_xml is Some(sx) {
    entries.push(("word/settings.xml", @utf8.encode(sx)))
  }
  for part in extra_parts {
    entries.push(part)
  }
  @archive.create_zip(entries, comment~, force_zip64~)
}

///|
fn encode_xml(xml : String, encoding : String) -> Bytes {
  match encoding {
    "utf-16le" => {
      let out : Array[Byte] = [0xff, 0xfe]
      for i in 0..<xml.length() {
        let cu = xml[i].to_int()
        out.push((cu & 0xff).to_byte())
        out.push(((cu >> 8) & 0xff).to_byte())
      }
      Bytes::from_array(out)
    }
    "utf-16be" => {
      let out : Array[Byte] = [0xfe, 0xff]
      for i in 0..<xml.length() {
        let cu = xml[i].to_int()
        out.push(((cu >> 8) & 0xff).to_byte())
        out.push((cu & 0xff).to_byte())
      }
      Bytes::from_array(out)
    }
    "iso-8859-1" => {
      let out : Array[Byte] = []
      for i in 0..<xml.length() {
        out.push((xml[i].to_int() & 0xff).to_byte())
      }
      Bytes::from_array(out)
    }
    _ => @utf8.encode(xml)
  }
}

///|
test "lazy open, surgical edit preserving L1/L2/L3, undo pass-through, and raw byte equality" {
  let unknown_part_bytes = @utf8.encode(
    "<ext:payload xmlns:ext=\"http://example.com/ext\">raw-v1</ext:payload>",
  )
  let body = "<ext:docMeta xmlns:ext=\"http://example.com/unknown-ext\" id=\"m1\"/>" +
    "<w:p w:rsidR=\"00AA11\"><w:pPr><w:pStyle w:val=\"Heading1\"/></w:pPr>" +
    "<w:r><w:rPr><w:b/></w:rPr><w:t>Hello World</w:t></w:r></w:p>" +
    "<w:p><w:r><w:t xml:space=\"preserve\">Ref </w:t></w:r>" +
    "<w:r><w:fldChar w:fldCharType=\"begin\"/></w:r>" +
    "<w:r><w:instrText xml:space=\"preserve\"> CITATION Doe2020 \\l 1033 </w:instrText></w:r>" +
    "<w:r><w:fldChar w:fldCharType=\"separate\"/></w:r>" +
    "<w:r><w:t>(Doe, 2020)</w:t></w:r>" +
    "<w:r><w:fldChar w:fldCharType=\"end\"/></w:r>" +
    "<w:r><w:t xml:space=\"preserve\"> </w:t></w:r>" +
    "<w:bookmarkStart w:id=\"7\" w:name=\"sec1\"/>" +
    "<w:commentRangeStart w:id=\"9\"/>" +
    "<w:r><w:t>note</w:t></w:r>" +
    "<w:commentRangeEnd w:id=\"9\"/>" +
    "<w:bookmarkEnd w:id=\"7\"/>" +
    "<w:r><w:drawing/></w:r></w:p>"
  let input = build_rich_docx(body, extra_parts=[
    ("vendor/custom.xml", unknown_part_bytes),
  ])
  let orig_opc = @opc.OpcPackage::open_bytes(input)
  let (container, session) = @docx.open_docx_bytes(input)
  // Lazy open MUST NOT parse styles, media, customXml, or unknown parts.
  let parsed = container.open_metrics().parsed_xml_parts
  assert_false(parsed.contains("word/styles.xml"))
  assert_false(parsed.contains("word/media/image1.png"))
  assert_false(parsed.contains("customXml/item1.xml"))
  assert_false(parsed.contains("vendor/custom.xml"))
  assert_true(parsed.contains("word/document.xml"))
  // Verify extension summary and logical resources (image + customXml).
  let ext = session.state().extensions()
  assert_eq(ext.l1_unknown_elements, 1)
  assert_eq(ext.l1_unknown_parts, 1)
  assert_eq(ext.l2_bookmarks, 1)
  assert_eq(ext.l2_comment_ranges, 1)
  assert_eq(ext.l3_fields, 1)
  assert_eq(ext.l3_citations, 1)
  assert_eq(ext.l3_drawings, 1)
  assert_eq(session.state().resources().length(), 2)
  let pids = session.state().paragraph_ids()
  assert_eq(pids.length(), 2)
  let p0 = session.state().paragraph_by_id(pids[0]).unwrap()
  assert_eq(p0.style_id, Some("Heading1"))
  assert_eq(p0.text, "Hello World")
  let p1 = session.state().paragraph_by_id(pids[1]).unwrap()
  assert_eq(p1.text, "Ref (Doe, 2020) note")
  // Replace plain paragraph 0 with leading/trailing spaces & XML-escaped chars.
  ignore(@edit.replace_paragraph_text(session, pids[0], "  A & B <C>  "))
  // Editing overlapping citation in paragraph 1 is rejected with zero mutation.
  let overlap_res : Result[@model.DocumentState, _] = Ok(
    @edit.replace_text(session, pids[1], 5, 9, "BAD"),
  ) catch {
    e => Err(e)
  }
  assert_true(overlap_res is Err(@base.UnsupportedConstruct(..)))
  // Editing plain text BEFORE citation in SAME paragraph succeeds & relocates anchors.
  ignore(@edit.replace_text(session, pids[1], 0, 3, "Reference"))
  let p1_after = session.state().paragraph_by_id(pids[1]).unwrap()
  assert_eq(p1_after.text, "Reference (Doe, 2020) note")
  assert_eq(p1_after.protected_spans[0].start, 10)
  assert_eq(p1_after.protected_spans[0].end, 21)
  // Anchors shifted from [16, 20) to [22, 26).
  assert_eq(p1_after.anchors[0].start, 22)
  assert_eq(p1_after.anchors[0].end, 26)
  // Redo reapplies edit cleanly before surgical save.
  ignore(@edit.undo(session))
  ignore(@edit.redo(session))
  let (saved, metrics) = @docx.save_docx(container, session.state())
  assert_eq(metrics.rewritten_parts, 1)
  assert_eq(
    metrics.serialized_xml_parts,
    ReadOnlyArray::from_array(["word/document.xml"]),
  )
  // Verify untouched parts are byte-for-byte identical.
  let saved_opc = @opc.OpcPackage::open_bytes(saved)
  assert_eq(
    saved_opc.read_part("word/styles.xml"),
    orig_opc.read_part("word/styles.xml"),
  )
  assert_eq(
    saved_opc.read_part("word/media/image1.png"),
    orig_opc.read_part("word/media/image1.png"),
  )
  assert_eq(
    saved_opc.read_part("customXml/item1.xml"),
    orig_opc.read_part("customXml/item1.xml"),
  )
  assert_eq(saved_opc.read_part("vendor/custom.xml"), unknown_part_bytes)
  // Verify raw XML preserved formatting, L1 extension, and citation instruction.
  let raw_doc = @utf8.decode(saved_opc.read_part("word/document.xml")) catch {
    _ => panic()
  }
  assert_true(raw_doc.contains("<w:rPr><w:b/></w:rPr>"))
  assert_true(raw_doc.contains("xml:space=\"preserve\""))
  assert_true(raw_doc.contains("<ext:docMeta"))
  assert_true(raw_doc.contains("CITATION Doe2020"))
  // Reopen cleanly and verify round-tripped text, styles, and anchors.
  let (_, reopened) = @docx.open_docx_bytes(saved)
  let r_ids = reopened.state().paragraph_ids()
  let rp0 = reopened.state().paragraph_by_id(r_ids[0]).unwrap()
  assert_eq(rp0.text, "  A & B <C>  ")
  assert_eq(rp0.style_id, Some("Heading1"))
  let rp1 = reopened.state().paragraph_by_id(r_ids[1]).unwrap()
  assert_eq(rp1.text, "Reference (Doe, 2020) note")
  assert_eq(rp1.anchors[0].start, 22)
  assert_eq(rp1.anchors[0].end, 26)
  assert_eq(rp1.protected_spans[0].start, 10)
  assert_eq(rp1.protected_spans[0].end, 21)
  assert_eq(reopened.state().resources().length(), 2)
  // Undo both edits back to clean initial state -> zero XML serialization.
  ignore(@edit.undo(session))
  ignore(@edit.undo(session))
  assert_eq(session.state().has_dirty_paragraphs(), false)
  let (clean_bytes, clean_metrics) = @docx.save_docx(container, session.state())
  assert_eq(clean_metrics.rewritten_parts, 0)
  assert_eq(clean_metrics.serialized_xml_parts.length(), 0)
  let clean_opc = @opc.OpcPackage::open_bytes(clean_bytes)
  assert_eq(
    clean_opc.read_part("word/document.xml"),
    orig_opc.read_part("word/document.xml"),
  )
}

///|
test "L4 rejections: documentProtection, signed package, unsupported mc:MustUnderstand" {
  // 1. Enforced w:documentProtection
  let prot_settings = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><w:settings xmlns:w=\"\{W_NS_TRANS}\"><w:documentProtection w:edit=\"readOnly\" w:enforcement=\"1\"/></w:settings>"
  let prot_docx = build_rich_docx(
    "<w:p><w:r><w:t>Locked</w:t></w:r></w:p>",
    settings_xml=prot_settings,
  )
  let (pc, ps) = @docx.open_docx_bytes(prot_docx)
  assert_eq(ps.state().protection().is_protected(), true)
  assert_eq(ps.state().protection().document_protected, true)
  let ppid = ps.state().paragraph_ids()[0]
  let pp_edit : Result[@model.DocumentState, _] = Ok(
    @edit.replace_paragraph_text(ps, ppid, "Changed"),
  ) catch {
    e => Err(e)
  }
  assert_true(pp_edit is Err(@base.PermissionDenied(..)))
  let pp_save : Result[(Bytes, @docx.DocxSaveMetrics), _] = Ok(
    @docx.save_docx(pc, ps.state()),
  ) catch {
    e => Err(e)
  }
  assert_true(pp_save is Err(@base.PermissionDenied(..)))
  // 2. Signed OPC package
  let signed_docx = build_rich_docx(
    "<w:p><w:r><w:t>Signed</w:t></w:r></w:p>",
    extra_parts=[("_xmlsignatures/sig1.xml", @utf8.encode("<sig/>"))],
    extra_ct="<Override PartName=\"/_xmlsignatures/sig1.xml\" ContentType=\"application/vnd.openxmlformats-package.digital-signature-xmlsignature+xml\"/>",
  )
  let (sc, ss) = @docx.open_docx_bytes(signed_docx)
  assert_eq(ss.state().protection().signed, true)
  let spid = ss.state().paragraph_ids()[0]
  let sp_edit : Result[@model.DocumentState, _] = Ok(
    @edit.replace_paragraph_text(ss, spid, "Tampered"),
  ) catch {
    e => Err(e)
  }
  assert_true(sp_edit is Err(@base.PermissionDenied(..)))
  let sp_save : Result[(Bytes, @docx.DocxSaveMetrics), _] = Ok(
    @docx.save_docx(sc, ss.state()),
  ) catch {
    e => Err(e)
  }
  assert_true(sp_save is Err(@base.PermissionDenied(..)))
  // 3. Unsupported mc:MustUnderstand
  let mu_docx = build_rich_docx(
    "<w:p mc:MustUnderstand=\"ext\"><w:r><w:t>Future</w:t></w:r></w:p>",
  )
  let mu_open : Result[(@docx.DocxContainer, @edit.DocumentSession), _] = Ok(
    @docx.open_docx_bytes(mu_docx),
  ) catch {
    e => Err(e)
  }
  assert_true(mu_open is Err(@base.UnsupportedConstruct(..)))
}

///|
test "Strict OOXML, MCE AlternateContent, XML encodings, long comment, and ZIP64" {
  // Strict OOXML
  let strict_docx = build_rich_docx(
    "<w:p><w:r><w:t>StrictHello</w:t></w:r></w:p>",
    strict=true,
  )
  let (sc, ss) = @docx.open_docx_bytes(strict_docx)
  let spid = ss.state().paragraph_ids()[0]
  assert_eq(ss.state().paragraph_by_id(spid).unwrap().text, "StrictHello")
  ignore(@edit.replace_paragraph_text(ss, spid, "StrictUpdated"))
  let (strict_saved, _) = @docx.save_docx(sc, ss.state())
  let (_, strict_reopened) = @docx.open_docx_bytes(strict_saved)
  let r_spid = strict_reopened.state().paragraph_ids()[0]
  assert_eq(
    strict_reopened.state().paragraph_by_id(r_spid).unwrap().text,
    "StrictUpdated",
  )
  // MCE AlternateContent selects Fallback when Choice Requires unknown prefix
  let mce_docx = build_rich_docx(
    "<w:p><w:r><w:t>Pre </w:t></w:r>" +
    "<mc:AlternateContent><mc:Choice Requires=\"ext\"><w:r><w:t>ChoiceOnly</w:t></w:r></mc:Choice>" +
    "<mc:Fallback><w:r><w:t>FallbackText</w:t></w:r></mc:Fallback></mc:AlternateContent></w:p>",
  )
  let (_, ms) = @docx.open_docx_bytes(mce_docx)
  let mpid = ms.state().paragraph_ids()[0]
  assert_eq(ms.state().paragraph_by_id(mpid).unwrap().text, "Pre FallbackText")
  // Editing outside AlternateContent succeeds; overlapping Fallback rejects.
  let fb_res : Result[@model.DocumentState, _] = Ok(
    @edit.replace_text(ms, mpid, 5, 8, "X"),
  ) catch {
    e => Err(e)
  }
  assert_true(fb_res is Err(@base.UnsupportedConstruct(..)))
  ignore(@edit.replace_text(ms, mpid, 0, 3, "Before"))
  assert_eq(
    ms.state().paragraph_by_id(mpid).unwrap().text,
    "Before FallbackText",
  )
  // XML encodings: UTF-16LE, UTF-16BE, ISO-8859-1 upgraded to UTF-8 on Unicode edit
  for enc in ["utf-16le", "utf-16be", "iso-8859-1"] {
    let encoded_docx = build_rich_docx(
      "<w:p><w:r><w:t>Cafe</w:t></w:r></w:p>",
      doc_encoding=enc,
    )
    let (ec, es) = @docx.open_docx_bytes(encoded_docx)
    let epid = es.state().paragraph_ids()[0]
    assert_eq(es.state().paragraph_by_id(epid).unwrap().text, "Cafe")
    ignore(@edit.replace_paragraph_text(es, epid, "Café 日本語"))
    let (enc_saved, _) = @docx.save_docx(ec, es.state())
    let enc_opc = @opc.OpcPackage::open_bytes(enc_saved)
    let xml_text = @utf8.decode(enc_opc.read_part("word/document.xml")) catch {
      _ => panic()
    }
    assert_true(xml_text.contains("encoding=\"UTF-8\""))
    let (_, enc_reopened) = @docx.open_docx_bytes(enc_saved)
    let repid = enc_reopened.state().paragraph_ids()[0]
    assert_eq(
      enc_reopened.state().paragraph_by_id(repid).unwrap().text,
      "Café 日本語",
    )
  }
  // Long ZIP comment (>4KiB) + ZIP64
  let long_comment = String::make(5000, 'Z')
  let z64_docx = build_rich_docx(
    "<w:p><w:r><w:t>Zip64OK</w:t></w:r></w:p>",
    comment=long_comment,
    force_zip64=true,
  )
  let (zc, zs) = @docx.open_docx_bytes(z64_docx)
  let zpid = zs.state().paragraph_ids()[0]
  assert_eq(zs.state().paragraph_by_id(zpid).unwrap().text, "Zip64OK")
  ignore(@edit.replace_paragraph_text(zs, zpid, "Zip64Edited"))
  let (zsaved, _) = @docx.save_docx(zc, zs.state())
  let (_, zreopened) = @docx.open_docx_bytes(zsaved)
  assert_eq(
    zreopened
    .state()
    .paragraph_by_id(zreopened.state().paragraph_ids()[0])
    .unwrap().text,
    "Zip64Edited",
  )
}

///|
test "fldSimple, sdt, oMath, citation-only insert before/after, and unknown paragraph attribute" {
  let body = "<w:p ext:tag=\"p-meta\">" +
    "<w:fldSimple w:instr=\" PAGE \"><w:r><w:t>12</w:t></w:r></w:fldSimple>" +
    "<w:sdt><w:sdtContent><w:r><w:t>Locked</w:t></w:r></w:sdtContent></w:sdt>" +
    "<m:oMath><m:r><m:t>x+1</m:t></m:r></m:oMath>" +
    "</w:p>" +
    "<w:p><w:r><w:fldChar w:fldCharType=\"begin\"/></w:r>" +
    "<w:r><w:instrText xml:space=\"preserve\"> CITATION Smith2021 </w:instrText></w:r>" +
    "<w:r><w:fldChar w:fldCharType=\"separate\"/></w:r>" +
    "<w:r><w:t>(Smith, 2021)</w:t></w:r>" +
    "<w:r><w:fldChar w:fldCharType=\"end\"/></w:r></w:p>" +
    "<w:p><w:pPr><w:pStyle w:val=\"Normal\"/></w:pPr></w:p>"
  let input = build_rich_docx(body)
  let (container, session) = @docx.open_docx_bytes(input)
  let ext = session.state().extensions()
  assert_true(ext.l1_unknown_elements >= 1)
  assert_eq(ext.l3_fields, 2)
  assert_eq(ext.l3_citations, 1)
  assert_eq(ext.l3_content_controls, 1)
  assert_eq(ext.l3_math_objects, 1)
  let pids = session.state().paragraph_ids()
  let p0 = session.state().paragraph_by_id(pids[0]).unwrap()
  assert_eq(p0.text, "12Lockedx+1")
  assert_eq(p0.protected_spans.length(), 3)
  let r_p0 : Result[@model.DocumentState, _] = Ok(
    @edit.replace_text(session, pids[0], 0, 2, "99"),
  ) catch {
    e => Err(e)
  }
  assert_true(r_p0 is Err(@base.UnsupportedConstruct(..)))
  // Citation-only paragraph allows inserting plain text before AND after the citation.
  ignore(@edit.replace_text(session, pids[1], 0, 0, "See "))
  ignore(
    @edit.replace_text(
      session,
      pids[1],
      session.state().paragraph_by_id(pids[1]).unwrap().text.length(),
      session.state().paragraph_by_id(pids[1]).unwrap().text.length(),
      " for details.",
    ),
  )
  // Empty paragraph accepts inserted text while keeping w:pStyle.
  ignore(@edit.replace_paragraph_text(session, pids[2], "Filled"))
  let (saved, _) = @docx.save_docx(container, session.state())
  let (_, reopened) = @docx.open_docx_bytes(saved)
  let r_pids = reopened.state().paragraph_ids()
  assert_eq(
    reopened.state().paragraph_by_id(r_pids[0]).unwrap().text,
    "12Lockedx+1",
  )
  assert_eq(
    reopened.state().paragraph_by_id(r_pids[1]).unwrap().text,
    "See (Smith, 2021) for details.",
  )
  let rp2 = reopened.state().paragraph_by_id(r_pids[2]).unwrap()
  assert_eq(rp2.text, "Filled")
  assert_eq(rp2.style_id, Some("Normal"))
}

///|
test "P0-03 cross-paragraph complex field protects spanned paragraphs, tables, and mid-paragraph close" {
  // Replicates Codex valid-field.docx:
  // P0: "Pre " + begin / REF Test / separate
  // P1: "cached" (wholly inside cross-paragraph field -> readonly)
  // P2: end (closes field at 0)
  // P3: bookmark Test = "cached" (editable)
  let body = "<w:p><w:r><w:t xml:space=\"preserve\">Pre </w:t></w:r>" +
    "<w:r><w:fldChar w:fldCharType=\"begin\"/></w:r>" +
    "<w:r><w:instrText xml:space=\"preserve\"> REF Test </w:instrText></w:r>" +
    "<w:r><w:fldChar w:fldCharType=\"separate\"/></w:r></w:p>" +
    "<w:p><w:r><w:t>cached</w:t></w:r></w:p>" +
    "<w:p><w:r><w:fldChar w:fldCharType=\"end\"/></w:r></w:p>" +
    "<w:p><w:bookmarkStart w:id=\"1\" w:name=\"Test\"/>" +
    "<w:r><w:t>cached</w:t></w:r><w:bookmarkEnd w:id=\"1\"/></w:p>"
  let input = build_rich_docx(body)
  let (container, session) = @docx.open_docx_bytes(input)
  let pids = session.state().paragraph_ids()
  assert_eq(pids.length(), 4)
  assert_eq(session.state().extensions().l3_fields, 1)
  let p1 = session.state().paragraph_by_id(pids[1]).unwrap()
  assert_eq(p1.text, "cached")
  assert_true(p1.readonly_reason is Some(_))
  assert_eq(p1.protected_spans.length(), 1)
  assert_eq(p1.protected_spans[0].start, 0)
  assert_eq(p1.protected_spans[0].end, 6)
  // Replacing, inserting at 0, and inserting at text.length() in P1 all reject with zero mutation.
  for range in [(0, 6), (0, 0), (6, 6)] {
    let res : Result[@model.DocumentState, _] = Ok(
      @edit.replace_text(session, pids[1], range.0, range.1, "TAMPER"),
    ) catch {
      e => Err(e)
    }
    assert_true(res is Err(@base.UnsupportedConstruct(..)))
  }
  assert_eq(session.state().paragraph_by_id(pids[1]).unwrap().text, "cached")
  assert_eq(session.can_undo(), false)
  // Editing plain text BEFORE begin in P0 succeeds.
  ignore(@edit.replace_text(session, pids[0], 0, 3, "Lead"))
  // Editing bookmark paragraph P3 (outside the field) succeeds.
  ignore(@edit.replace_text(session, pids[3], 0, 6, "source"))
  let (saved, _) = @docx.save_docx(container, session.state())
  let (_, reopened) = @docx.open_docx_bytes(saved)
  let rpids = reopened.state().paragraph_ids()
  assert_eq(reopened.state().paragraph_by_id(rpids[0]).unwrap().text, "Lead ")
  assert_eq(reopened.state().paragraph_by_id(rpids[1]).unwrap().text, "cached")
  assert_true(
    reopened.state().paragraph_by_id(rpids[1]).unwrap().readonly_reason
    is Some(_),
  )
  assert_eq(reopened.state().paragraph_by_id(rpids[3]).unwrap().text, "source")
  // Mid-paragraph close + nested field + table cell paragraph spanned by complex field.
  let nested_body = "<w:p><w:r><w:fldChar w:fldCharType=\"begin\"/></w:r>" +
    "<w:r><w:instrText xml:space=\"preserve\"> REF Outer </w:instrText></w:r>" +
    "<w:r><w:fldChar w:fldCharType=\"separate\"/></w:r></w:p>" +
    "<w:tbl><w:tr><w:tc><w:p><w:r><w:t xml:space=\"preserve\">t </w:t></w:r>" +
    "<w:r><w:fldChar w:fldCharType=\"begin\"/></w:r>" +
    "<w:r><w:instrText xml:space=\"preserve\"> PAGE </w:instrText></w:r>" +
    "<w:r><w:fldChar w:fldCharType=\"separate\"/></w:r>" +
    "<w:r><w:t>1</w:t></w:r>" +
    "<w:r><w:fldChar w:fldCharType=\"end\"/></w:r>" +
    "<w:r><w:t xml:space=\"preserve\"> x</w:t></w:r></w:p></w:tc></w:tr></w:tbl>" +
    "<w:p><w:r><w:t>tail</w:t></w:r>" +
    "<w:r><w:fldChar w:fldCharType=\"end\"/></w:r>" +
    "<w:r><w:t xml:space=\"preserve\"> after</w:t></w:r></w:p>"
  let nested_bytes = build_rich_docx(nested_body)
  let (_, ns) = @docx.open_docx_bytes(nested_bytes)
  let npids = ns.state().paragraph_ids()
  assert_eq(ns.state().extensions().l3_fields, 2)
  // Table cell paragraph stays wholly read-only because Outer is still open.
  let tbl_p = ns.state().paragraph_by_id(npids[1]).unwrap()
  assert_eq(tbl_p.text, "t 1 x")
  assert_true(tbl_p.readonly_reason is Some(_))
  let tbl_res : Result[@model.DocumentState, _] = Ok(
    @edit.replace_text(ns, npids[1], 4, 5, "Z"),
  ) catch {
    e => Err(e)
  }
  assert_true(tbl_res is Err(@base.UnsupportedConstruct(..)))
  // Final paragraph closes Outer at offset 4: [0, 4) rejected, strictly after 4 editable.
  let end_p = ns.state().paragraph_by_id(npids[2]).unwrap()
  assert_eq(end_p.text, "tail after")
  assert_eq(end_p.readonly_reason, None)
  let inside_res : Result[@model.DocumentState, _] = Ok(
    @edit.replace_text(ns, npids[2], 0, 2, "NO"),
  ) catch {
    e => Err(e)
  }
  assert_true(inside_res is Err(@base.UnsupportedConstruct(..)))
  ignore(@edit.replace_text(ns, npids[2], 5, 10, "free"))
  assert_eq(ns.state().paragraph_by_id(npids[2]).unwrap().text, "tail free")
}

///|
test "P0-02 all 8 bookmark boundary edits round-trip exact anchor ranges and text" {
  let body = "<w:p w:rsidR=\"00AB12\"><w:bookmarkStart w:id=\"12\" w:name=\"MyMark\"/>" +
    "<w:r><w:t>abc</w:t></w:r><w:bookmarkEnd w:id=\"12\"/>" +
    "<w:r><w:t>def</w:t></w:r></w:p>"
  let input = build_rich_docx(body)
  let cases = [
    (0, 3, "XYZ"),
    (3, 6, "XYZ"),
    (3, 3, "XYZ"),
    (0, 6, "XYZ"),
    (1, 5, "XYZ"),
    (3, 5, "XYZ"),
    (2, 3, "XYZ"),
    (6, 6, "XYZ"),
  ]
  for tc in cases {
    let (start, end, repl) = tc
    let (container, session) = @docx.open_docx_bytes(input)
    let pid = session.state().paragraph_ids()[0]
    let after = @edit.replace_text(session, pid, start, end, repl)
    let p_mem = after.paragraph_by_id(pid).unwrap()
    let (saved, _) = @docx.save_docx(container, after)
    let (_, reopened) = @docx.open_docx_bytes(saved)
    let rpid = reopened.state().paragraph_ids()[0]
    let p_re = reopened.state().paragraph_by_id(rpid).unwrap()
    assert_eq(p_re.text, p_mem.text)
    assert_eq(p_re.anchors.length(), p_mem.anchors.length())
    for i in 0..<p_mem.anchors.length() {
      assert_eq(p_re.anchors[i].id, p_mem.anchors[i].id)
      assert_eq(p_re.anchors[i].name, p_mem.anchors[i].name)
      assert_eq(p_re.anchors[i].start, p_mem.anchors[i].start)
      assert_eq(p_re.anchors[i].end, p_mem.anchors[i].end)
    }
    // Opening <w:p ...> attributes stay preserved.
    let saved_opc = @opc.OpcPackage::open_bytes(saved)
    let raw_doc = @utf8.decode(saved_opc.read_part("word/document.xml")) catch {
      _ => panic()
    }
    assert_true(raw_doc.contains("w:rsidR=\"00AB12\""))
  }
}

///|
test "P0-02 comment ranges, bold rPr split, L1 preservation, and non-direct-child anchor guard" {
  let body = "<w:p><w:pPr><w:pStyle w:val=\"Normal\"/></w:pPr>" +
    "<ext:inlineMeta xmlns:ext=\"http://example.com/unknown-ext\" tag=\"keep\"/>" +
    "<w:bookmarkStart w:id=\"1\" w:name=\"B1\"/>" +
    "<w:commentRangeStart w:id=\"2\"/>" +
    "<w:r><w:rPr><w:b/></w:rPr><w:t>abc</w:t></w:r>" +
    "<w:commentRangeEnd w:id=\"2\"/>" +
    "<w:bookmarkEnd w:id=\"1\"/>" +
    "<w:r><w:rPr><w:b/></w:rPr><w:t>def</w:t></w:r></w:p>" +
    "<w:p><w:hyperlink r:id=\"rId99\"><w:bookmarkStart w:id=\"3\" w:name=\"Nested\"/>" +
    "<w:r><w:t>link</w:t></w:r><w:bookmarkEnd w:id=\"3\"/></w:hyperlink>" +
    "<w:r><w:t xml:space=\"preserve\"> tail</w:t></w:r></w:p>"
  let input = build_rich_docx(body)
  let (container, session) = @docx.open_docx_bytes(input)
  let pids = session.state().paragraph_ids()
  // Insert at 3 splits the bold run while preserving <w:rPr><w:b/></w:rPr> on both halves and L1 tag.
  ignore(@edit.replace_text(session, pids[0], 3, 3, "XYZ"))
  let p0_mem = session.state().paragraph_by_id(pids[0]).unwrap()
  // Non-direct-child bookmark inside w:hyperlink is marked non-migratable.
  let p1_mem = session.state().paragraph_by_id(pids[1]).unwrap()
  assert_eq(p1_mem.anchors[0].xml_direct_child, false)
  assert_eq(p1_mem.anchors[0].migratable, false)
  // Editing overlapping the non-direct-child bookmark is rejected before commit.
  let nested_res : Result[@model.DocumentState, _] = Ok(
    @edit.replace_text(session, pids[1], 1, 3, "X"),
  ) catch {
    e => Err(e)
  }
  assert_true(nested_res is Err(@base.UnsupportedConstruct(..)))
  // Editing strictly AFTER the non-direct-child bookmark succeeds.
  ignore(@edit.replace_text(session, pids[1], 5, 9, "end"))
  let (saved, _) = @docx.save_docx(container, session.state())
  let saved_opc = @opc.OpcPackage::open_bytes(saved)
  let raw_doc = @utf8.decode(saved_opc.read_part("word/document.xml")) catch {
    _ => panic()
  }
  assert_true(raw_doc.contains("<ext:inlineMeta"))
  // Verify split bold run kept <w:rPr><w:b/></w:rPr> around both "abc" and "XYZ".
  assert_true(
    raw_doc.contains("<w:r><w:rPr><w:b/></w:rPr><w:t>abc</w:t></w:r>"),
  )
  assert_true(
    raw_doc.contains("<w:r><w:rPr><w:b/></w:rPr><w:t>XYZ</w:t></w:r>"),
  )
  let (_, reopened) = @docx.open_docx_bytes(saved)
  let rpids = reopened.state().paragraph_ids()
  let rp0 = reopened.state().paragraph_by_id(rpids[0]).unwrap()
  assert_eq(rp0.text, p0_mem.text)
  assert_eq(rp0.style_id, Some("Normal"))
  assert_eq(rp0.anchors.length(), 2)
  for a in rp0.anchors {
    assert_eq(a.start, 0)
    assert_eq(a.end, 3)
  }
  let rp1 = reopened.state().paragraph_by_id(rpids[1]).unwrap()
  assert_eq(rp1.text, "link end")
  assert_eq(rp1.anchors[0].start, 0)
  assert_eq(rp1.anchors[0].end, 4)
}

///|
fn count_occurrences(haystack : String, needle : String) -> Int32 {
  let nlen = needle.length()
  if nlen == 0 {
    return 0
  }
  let mut count = 0
  let mut pos = 0
  while pos + nlen <= haystack.length() {
    if haystack.unsafe_substring(start=pos, end=pos + nlen) == needle {
      count += 1
      pos += nlen
    } else {
      pos += 1
    }
  }
  count
}

///|
test "P0-01 Counterexample A: local prefix on <x:r> preserved when split across bookmark" {
  let body = "<w:p><w:bookmarkStart w:id=\"12\" w:name=\"B\"/>" +
    "<x:r xmlns:x=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><x:t>abc</x:t></x:r>" +
    "<w:bookmarkEnd w:id=\"12\"/>" +
    "<w:r><w:t>def</w:t></w:r></w:p>"
  let input = build_rich_docx(body)
  let (container, session) = @docx.open_docx_bytes(input)
  let pid = session.state().paragraph_ids()[0]
  ignore(@edit.replace_text(session, pid, 3, 3, "XYZ"))
  let (saved, _) = @docx.save_docx(container, session.state())
  let saved_opc = @opc.OpcPackage::open_bytes(saved)
  let raw_doc = @utf8.decode(saved_opc.read_part("word/document.xml")) catch {
    _ => panic()
  }
  assert_eq(
    count_occurrences(
      raw_doc, "<x:r xmlns:x=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\">",
    ),
    2,
  )
  let (_, reopened) = @docx.open_docx_bytes(saved)
  let rp = reopened
    .state()
    .paragraph_by_id(reopened.state().paragraph_ids()[0])
    .unwrap()
  assert_eq(rp.text, "abcXYZdef")
  assert_eq(rp.anchors.length(), 1)
  assert_eq(rp.anchors[0].start, 0)
  assert_eq(rp.anchors[0].end, 3)
}

///|
test "P0-01 Counterexample B: vendor attr kept once, rsid copied, and full delete keeps attr" {
  let body = "<w:p><w:bookmarkStart w:id=\"12\" w:name=\"B\"/>" +
    "<w:r xmlns:v=\"urn:example\" v:uid=\"KEEP_ME\" w:rsidR=\"00AA11BB\"><w:t>abc</w:t></w:r>" +
    "<w:bookmarkEnd w:id=\"12\"/>" +
    "<w:r><w:t>def</w:t></w:r></w:p>"
  let input = build_rich_docx(body)
  // 1. Split across bookmark boundary by inserting "XYZ" at (3, 3).
  let (container, session) = @docx.open_docx_bytes(input)
  let pid = session.state().paragraph_ids()[0]
  ignore(@edit.replace_text(session, pid, 3, 3, "XYZ"))
  let (saved, _) = @docx.save_docx(container, session.state())
  let saved_opc = @opc.OpcPackage::open_bytes(saved)
  let raw_doc = @utf8.decode(saved_opc.read_part("word/document.xml")) catch {
    _ => panic()
  }
  assert_eq(count_occurrences(raw_doc, "xmlns:v=\"urn:example\""), 2)
  assert_eq(count_occurrences(raw_doc, "v:uid=\"KEEP_ME\""), 1)
  assert_eq(count_occurrences(raw_doc, "w:rsidR=\"00AA11BB\""), 2)
  let (_, reopened) = @docx.open_docx_bytes(saved)
  let rp = reopened
    .state()
    .paragraph_by_id(reopened.state().paragraph_ids()[0])
    .unwrap()
  assert_eq(rp.text, "abcXYZdef")
  assert_eq(rp.anchors[0].start, 0)
  assert_eq(rp.anchors[0].end, 3)
  // 2. Full deletion of the run text retains the run element with v:uid and xmlns:v.
  let (del_container, del_session) = @docx.open_docx_bytes(input)
  let del_pid = del_session.state().paragraph_ids()[0]
  ignore(@edit.replace_text(del_session, del_pid, 0, 3, ""))
  let (del_saved, _) = @docx.save_docx(del_container, del_session.state())
  let del_opc = @opc.OpcPackage::open_bytes(del_saved)
  let del_raw = @utf8.decode(del_opc.read_part("word/document.xml")) catch {
    _ => panic()
  }
  assert_eq(count_occurrences(del_raw, "xmlns:v=\"urn:example\""), 1)
  assert_eq(count_occurrences(del_raw, "v:uid=\"KEEP_ME\""), 1)
  let (_, del_reopened) = @docx.open_docx_bytes(del_saved)
  let drp = del_reopened
    .state()
    .paragraph_by_id(del_reopened.state().paragraph_ids()[0])
    .unwrap()
  assert_eq(drp.text, "def")
}

///|
test "P0-01 local namespace on <w:t> and non-<w:t> child preservation when split" {
  let body = "<w:p><w:bookmarkStart w:id=\"12\" w:name=\"B\"/>" +
    "<w:r xmlns:ext=\"http://example.com/unknown-ext\" v:uid=\"R1\" xmlns:v=\"urn:example\">" +
    "<w:rPr><w:b/></w:rPr>" +
    "<y:t xmlns:y=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\" v:tid=\"T1\">abc</y:t>" +
    "<ext:meta tag=\"stay\"/>" +
    "</w:r>" +
    "<w:bookmarkEnd w:id=\"12\"/>" +
    "<w:r><w:t>def</w:t></w:r></w:p>"
  let input = build_rich_docx(body)
  let (container, session) = @docx.open_docx_bytes(input)
  let pid = session.state().paragraph_ids()[0]
  ignore(@edit.replace_text(session, pid, 3, 3, " XYZ"))
  let (saved, _) = @docx.save_docx(container, session.state())
  let saved_opc = @opc.OpcPackage::open_bytes(saved)
  let raw_doc = @utf8.decode(saved_opc.read_part("word/document.xml")) catch {
    _ => panic()
  }
  assert_eq(
    count_occurrences(
      raw_doc, "xmlns:y=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"",
    ),
    2,
  )
  assert_eq(count_occurrences(raw_doc, "v:uid=\"R1\""), 1)
  assert_eq(count_occurrences(raw_doc, "v:tid=\"T1\""), 1)
  assert_eq(count_occurrences(raw_doc, "xml:space=\"preserve\""), 1)
  assert_eq(count_occurrences(raw_doc, "<ext:meta tag=\"stay\"/>"), 1)
  let (_, reopened) = @docx.open_docx_bytes(saved)
  let rp = reopened
    .state()
    .paragraph_by_id(reopened.state().paragraph_ids()[0])
    .unwrap()
  assert_eq(rp.text, "abc XYZdef")
  assert_eq(rp.anchors[0].start, 0)
  assert_eq(rp.anchors[0].end, 3)
}

///|
test "P0-03 origin_digest and StateIdentity distinguish DOCX differing only in styles.xml" {
  let doc_a = build_rich_docx("<w:p><w:r><w:t>Same</w:t></w:r></w:p>")
  let base_opc = @opc.OpcPackage::open_bytes(doc_a)
  let entries : Array[(String, Bytes)] = []
  for name in base_opc.part_names() {
    if name == "word/styles.xml" {
      entries.push(
        (
          name,
          @utf8.encode(
            "<?xml version=\"1.0\" encoding=\"UTF-8\"?><w:styles xmlns:w=\"\{W_NS_TRANS}\"><w:style w:type=\"paragraph\" w:styleId=\"Heading2\"/></w:styles>",
          ),
        ),
      )
    } else {
      entries.push((name, base_opc.read_part(name)))
    }
  }
  let doc_b = @archive.create_zip(entries)
  assert_eq(doc_a.length(), doc_b.length())
  let (ca, sa) = @docx.open_docx_bytes(doc_a)
  let (cb, sb) = @docx.open_docx_bytes(doc_b)
  assert_true(ca.origin_digest() != cb.origin_digest())
  assert_true(sa.snapshot().state_identity() != sb.snapshot().state_identity())
}

///|
test "P0-05 bookmarked hyperlink boundary inserts, no trailing run, and pre-commit rejection" {
  // 1. Codex Round 3 hyper_test.mbt exact case: insert "XYZ" at (3, 3).
  let with_tail = build_rich_docx(
    "<w:p><w:bookmarkStart w:id=\"12\" w:name=\"B\"/>" +
    "<w:hyperlink w:anchor=\"Other\"><w:r><w:t>abc</w:t></w:r></w:hyperlink>" +
    "<w:bookmarkEnd w:id=\"12\"/><w:r><w:t>def</w:t></w:r></w:p>",
  )
  let (c1, s1) = @docx.open_docx_bytes(with_tail)
  let p1 = s1.state().paragraph_ids()[0]
  ignore(@edit.replace_text(s1, p1, 3, 3, "XYZ"))
  let (saved1, _) = @docx.save_docx(c1, s1.state())
  let raw1 = @utf8.decode(
    @opc.OpcPackage::open_bytes(saved1).read_part("word/document.xml"),
  ) catch {
    _ => panic()
  }
  assert_true(
    raw1.contains(
      "<w:hyperlink w:anchor=\"Other\"><w:r><w:t>abc</w:t></w:r></w:hyperlink>",
    ),
  )
  let (_, re1) = @docx.open_docx_bytes(saved1)
  let rp1 = re1.state().paragraph_by_id(re1.state().paragraph_ids()[0]).unwrap()
  assert_eq(rp1.text, "abcXYZdef")
  assert_eq(rp1.anchors[0].start, 0)
  assert_eq(rp1.anchors[0].end, 3)
  // 2. Bookmarked hyperlink with NO trailing run: insert at (3, 3) and at (0, 0).
  let no_tail = build_rich_docx(
    "<w:p><w:bookmarkStart w:id=\"12\" w:name=\"B\"/>" +
    "<w:hyperlink w:anchor=\"Other\"><w:r><w:t>abc</w:t></w:r></w:hyperlink>" +
    "<w:bookmarkEnd w:id=\"12\"/></w:p>",
  )
  for tc in [(3, "abcXYZ", 0, 3), (0, "XYZabc", 3, 6)] {
    let (pos, expected_text, bm_start, bm_end) = tc
    let (c2, s2) = @docx.open_docx_bytes(no_tail)
    let p2 = s2.state().paragraph_ids()[0]
    ignore(@edit.replace_text(s2, p2, pos, pos, "XYZ"))
    let (saved2, _) = @docx.save_docx(c2, s2.state())
    let raw2 = @utf8.decode(
      @opc.OpcPackage::open_bytes(saved2).read_part("word/document.xml"),
    ) catch {
      _ => panic()
    }
    assert_true(
      raw2.contains(
        "<w:hyperlink w:anchor=\"Other\"><w:r><w:t>abc</w:t></w:r></w:hyperlink>",
      ),
    )
    let (_, re2) = @docx.open_docx_bytes(saved2)
    let rp2 = re2
      .state()
      .paragraph_by_id(re2.state().paragraph_ids()[0])
      .unwrap()
    assert_eq(rp2.text, expected_text)
    assert_eq(rp2.anchors[0].start, bm_start)
    assert_eq(rp2.anchors[0].end, bm_end)
  }
  // 3. Edit [1, 5) -> "XYZ" would push bookmark end strictly inside <w:hyperlink>: rejected pre-commit.
  let (c3, s3) = @docx.open_docx_bytes(with_tail)
  let p3 = s3.state().paragraph_ids()[0]
  let bad : Result[@model.DocumentState, _] = Ok(
    @edit.replace_text(s3, p3, 1, 5, "XYZ"),
  ) catch {
    e => Err(e)
  }
  assert_true(bad is Err(@base.UnsupportedConstruct(..)))
  assert_eq(s3.state().has_dirty_paragraphs(), false)
  assert_eq(s3.can_undo(), false)
  assert_eq(s3.state().paragraph_by_id(p3).unwrap().text, "abcdef")
  let (_, clean_metrics) = @docx.save_docx(c3, s3.state())
  assert_eq(clean_metrics.rewritten_parts, 0)
}

///|
test "P0-03 shadowed default namespace on empty and bookmarked paragraphs" {
  let body = "<x:p xmlns:x=\"\{W_NS_TRANS}\" xmlns=\"urn:custom\"/>" +
    "<x:p xmlns:x=\"\{W_NS_TRANS}\" xmlns=\"urn:custom\">" +
    "<x:bookmarkStart x:id=\"1\" x:name=\"B\"/><x:bookmarkEnd x:id=\"1\"/></x:p>"
  let (c, s) = @docx.open_docx_bytes(build_rich_docx(body))
  let pids = s.state().paragraph_ids()
  ignore(@edit.replace_paragraph_text(s, pids[0], "EmptyShadowed"))
  ignore(@edit.replace_text(s, pids[1], 0, 0, "BookmarkShadowed"))
  let (saved, _) = @docx.save_docx(c, s.state())
  let raw = @utf8.decode(
    @opc.OpcPackage::open_bytes(saved).read_part("word/document.xml"),
  ) catch {
    _ => panic()
  }
  assert_true(raw.contains("<x:r><x:t>EmptyShadowed</x:t></x:r>"))
  assert_true(raw.contains("<x:r><x:t>BookmarkShadowed</x:t></x:r>"))
  let (_, re) = @docx.open_docx_bytes(saved)
  let rpids = re.state().paragraph_ids()
  assert_eq(re.state().paragraph_by_id(rpids[0]).unwrap().text, "EmptyShadowed")
  let rp1 = re.state().paragraph_by_id(rpids[1]).unwrap()
  assert_eq(rp1.text, "BookmarkShadowed")
  assert_eq(rp1.anchors.length(), 1)
  // Strict WordprocessingML with shadowed default namespace also resolves to x: prefix.
  let strict_body = "<x:p xmlns:x=\"\{W_NS_STRICT}\" xmlns=\"urn:custom\"/>"
  let (sc, ss) = @docx.open_docx_bytes(
    build_rich_docx(strict_body, strict=true),
  )
  ignore(
    @edit.replace_paragraph_text(
      ss,
      ss.state().paragraph_ids()[0],
      "StrictShadowed",
    ),
  )
  let (strict_saved, _) = @docx.save_docx(sc, ss.state())
  let (_, sre) = @docx.open_docx_bytes(strict_saved)
  assert_eq(
    sre.state().paragraph_by_id(sre.state().paragraph_ids()[0]).unwrap().text,
    "StrictShadowed",
  )
}
