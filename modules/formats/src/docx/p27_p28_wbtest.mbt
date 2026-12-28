///|
fn p27_load_probe() -> @layout.TextProbe raise {
  let probe = @layout.TextProbe::new()
  let bytes = @fs.read_file_to_bytes(
    "../../examples/web-sdk/fonts/LiberationSans-Regular.ttf",
  )
  ignore(probe.add_font(bytes, "preview-sans"))
  probe
}

///|
fn p27_read_le_i32(bytes : Bytes, offset : Int32) -> Int32 {
  bytes[offset].to_int() +
  (bytes[offset + 1].to_int() << 8) +
  (bytes[offset + 2].to_int() << 16) +
  (bytes[offset + 3].to_int() << 24)
}

///|
fn p27_build_package(
  parts : Map[String, Bytes],
) -> Session raise @failure.Failure {
  let budget = @archive.Budget::default()
  let opc = @opc.Package::create(parts, budget)
  Session::open_package(opc)
}

///|
fn p27_rich_docx() -> Session raise @failure.Failure {
  let ct = "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">" +
    "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>" +
    "<Default Extension=\"xml\" ContentType=\"application/xml\"/>" +
    "<Override PartName=\"/word/document.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml\"/>" +
    "<Override PartName=\"/word/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml\"/>" +
    "<Override PartName=\"/word/settings.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.settings+xml\"/>" +
    "<Override PartName=\"/word/numbering.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.numbering+xml\"/>" +
    "<Override PartName=\"/word/header1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.header+xml\"/>" +
    "<Override PartName=\"/word/footnotes.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.footnotes+xml\"/>" +
    "<Override PartName=\"/word/comments.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.comments+xml\"/>" +
    "<Override PartName=\"/docProps/core.xml\" ContentType=\"application/vnd.openxmlformats-package.core-properties+xml\"/>" +
    "<Override PartName=\"/docProps/app.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.extended-properties+xml\"/>" +
    "</Types>"
  let root_rels = "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"word/document.xml\"/>" +
    "<Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties\" Target=\"docProps/core.xml\"/>" +
    "<Relationship Id=\"rId3\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties\" Target=\"docProps/app.xml\"/>" +
    "</Relationships>"
  let doc_rels = "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"styles\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/>" +
    "<Relationship Id=\"settings\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/settings\" Target=\"settings.xml\"/>" +
    "<Relationship Id=\"num\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/numbering\" Target=\"numbering.xml\"/>" +
    "<Relationship Id=\"hdr1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/header\" Target=\"header1.xml\"/>" +
    "<Relationship Id=\"fn1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/footnotes\" Target=\"footnotes.xml\"/>" +
    "<Relationship Id=\"cm1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/comments\" Target=\"comments.xml\"/>" +
    "<Relationship Id=\"link1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/hyperlink\" Target=\"https://example.com/spec\" TargetMode=\"External\"/>" +
    "</Relationships>"
  let styles = "<w:styles xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\">" +
    "<w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii=\"Liberation Sans\" w:hAnsi=\"Liberation Sans\" w:eastAsia=\"Liberation Sans\" w:cs=\"Liberation Sans\"/><w:sz w:val=\"22\"/></w:rPr></w:rPrDefault><w:pPrDefault/></w:docDefaults>" +
    "<w:style w:type=\"paragraph\" w:default=\"1\" w:styleId=\"Normal\"><w:name w:val=\"Normal\"/></w:style>" +
    "<w:style w:type=\"paragraph\" w:styleId=\"Heading1\"><w:name w:val=\"heading 1\"/><w:basedOn w:val=\"Normal\"/><w:pPr><w:outlineLvl w:val=\"0\"/></w:pPr></w:style>" +
    "</w:styles>"
  let numbering = "<w:numbering xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\">" +
    "<w:abstractNum w:abstractNumId=\"1\"><w:lvl w:ilvl=\"0\"><w:start w:val=\"1\"/><w:numFmt w:val=\"decimal\"/><w:lvlText w:val=\"%1.\"/><w:lvlJc w:val=\"left\"/></w:lvl></w:abstractNum>" +
    "<w:num w:numId=\"1\"><w:abstractNumId w:val=\"1\"/></w:num>" +
    "</w:numbering>"
  let header1 = "<w:hdr xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\">" +
    "<w:p><w:r><w:t>Confidential Header</w:t></w:r></w:p>" +
    "</w:hdr>"
  let footnotes = "<w:footnotes xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\">" +
    "<w:footnote w:type=\"separator\" w:id=\"-1\"><w:p><w:r><w:separator/></w:r></w:p></w:footnote>" +
    "<w:footnote w:id=\"1\"><w:p><w:r><w:footnoteRef/></w:r><w:r><w:t>Footnote body text</w:t></w:r></w:p></w:footnote>" +
    "</w:footnotes>"
  let comments = "<w:comments xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\">" +
    "<w:comment w:id=\"0\" w:author=\"Alice\" w:initials=\"A\" w:date=\"2026-01-01T00:00:00Z\"><w:p><w:r><w:t>Review note</w:t></w:r></w:p></w:comment>" +
    "</w:comments>"
  let core = "<cp:coreProperties xmlns:cp=\"http://schemas.openxmlformats.org/package/2006/metadata/core-properties\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\" xmlns:dcterms=\"http://purl.org/dc/terms/\">" +
    "<dc:title>Contract Spec</dc:title><dc:creator>Bob</dc:creator>" +
    "</cp:coreProperties>"
  // Include bogus package-reported counts to verify inspect_full never trusts them.
  let app = "<Properties xmlns=\"http://schemas.openxmlformats.org/officeDocument/2006/extended-properties\">" +
    "<Application>MockOffice</Application><Pages>999</Pages><Paragraphs>888</Paragraphs><Words>777</Words>" +
    "</Properties>"
  let doc = "<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\" " +
    "xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\" " +
    "xmlns:wp=\"http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing\" " +
    "xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" " +
    "xmlns:pic=\"http://schemas.openxmlformats.org/drawingml/2006/picture\">" +
    "<w:body>" +
    "<w:p><w:pPr><w:pStyle w:val=\"Heading1\"/></w:pPr><w:r><w:t>Section One</w:t></w:r></w:p>" +
    "<w:p><w:r><w:t>Hello </w:t></w:r><w:hyperlink r:id=\"link1\"><w:r><w:t>World</w:t></w:r></w:hyperlink>" +
    "<w:del w:id=\"9\" w:author=\"Alice\" w:date=\"2026-01-01T00:00:00Z\"><w:r><w:delText> DeletedToken</w:delText></w:r></w:del>" +
    "<w:r><w:footnoteReference w:id=\"1\"/></w:r></w:p>" +
    "<w:p><w:pPr><w:numPr><w:ilvl w:val=\"0\"/><w:numId w:val=\"1\"/></w:numPr></w:pPr><w:r><w:t>First bullet foo</w:t></w:r></w:p>" +
    "<w:p><w:r><w:t>bar second</w:t></w:r></w:p>" +
    "<w:tbl><w:tblGrid><w:gridCol w:w=\"2400\"/><w:gridCol w:w=\"2400\"/></w:tblGrid>" +
    "<w:tr><w:trPr><w:tblHeader/></w:trPr>" +
    "<w:tc><w:tcPr><w:gridSpan w:val=\"2\"/></w:tcPr><w:p><w:r><w:t>Header Banner</w:t></w:r></w:p></w:tc></w:tr>" +
    "<w:tr><w:tc><w:tcPr><w:vMerge w:val=\"restart\"/></w:tcPr><w:p><w:r><w:t>Merged A</w:t></w:r></w:p></w:tc>" +
    "<w:tc><w:p><w:r><w:t>Cell B1</w:t></w:r></w:p></w:tc></w:tr>" +
    "<w:tr><w:tc><w:tcPr><w:vMerge/></w:tcPr><w:p/></w:tc>" +
    "<w:tc><w:p><w:r><w:t>Cell B2</w:t></w:r></w:p></w:tc></w:tr>" +
    "</w:tbl>" +
    "<w:p><w:pPr><w:sectPr><w:headerReference w:type=\"default\" r:id=\"hdr1\"/><w:pgSz w:w=\"12240\" w:h=\"15840\"/><w:pgMar w:top=\"1440\" w:right=\"1440\" w:bottom=\"1440\" w:left=\"1440\" w:header=\"720\" w:footer=\"720\" w:gutter=\"0\"/></w:sectPr></w:pPr><w:r><w:t>Page one end</w:t></w:r></w:p>" +
    "<w:p><w:r><w:t>Page two content</w:t></w:r></w:p>" +
    "<w:sectPr><w:headerReference w:type=\"default\" r:id=\"hdr1\"/><w:pgSz w:w=\"12240\" w:h=\"15840\"/><w:pgMar w:top=\"1440\" w:right=\"1440\" w:bottom=\"1440\" w:left=\"1440\" w:header=\"720\" w:footer=\"720\" w:gutter=\"0\"/></w:sectPr>" +
    "</w:body></w:document>"
  p27_build_package(
    Map::from_array([
      ("[Content_Types].xml", @utf8.encode(ct)),
      ("_rels/.rels", @utf8.encode(root_rels)),
      ("word/_rels/document.xml.rels", @utf8.encode(doc_rels)),
      ("word/document.xml", @utf8.encode(doc)),
      ("word/styles.xml", @utf8.encode(styles)),
      (
        "word/settings.xml", b"<w:settings xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"/>",
      ),
      ("word/numbering.xml", @utf8.encode(numbering)),
      ("word/header1.xml", @utf8.encode(header1)),
      ("word/footnotes.xml", @utf8.encode(footnotes)),
      ("word/comments.xml", @utf8.encode(comments)),
      ("docProps/core.xml", @utf8.encode(core)),
      ("docProps/app.xml", @utf8.encode(app)),
    ]),
  )
}

///|
test "inspect_full reports measured counts, real metadata, uncomputed pages, protection, and capabilities without mutating state" {
  let session = p27_rich_docx()
  defer session.close()
  let rev_before = session.revision
  let history_before = session.history.length()
  let selection_before = session.selection
  let report = session.inspect_full(
    profile=Map::from_array([("Liberation Sans", "preview-sans")]),
  )
  assert_eq(session.revision, rev_before)
  assert_eq(session.history.length(), history_before)
  assert_true(session.selection == selection_before)
  guard report
    is {
      "format": "docx",
      "status": "ok",
      "metadata": {
        "title": "Contract Spec",
        "author": "Bob",
        "application": "MockOffice",
        ..
      },
      "counts": {
        "paragraphs": {
          "value": Number(paragraphs, ..),
          "source": "measured",
          ..
        },
        "tables": { "value": Number(tables, ..), "source": "measured", .. },
        "headings": { "value": Number(headings, ..), "source": "measured", .. },
        "comments": { "value": Number(comments, ..), "source": "measured", .. },
        "footnotes": {
          "value": Number(footnotes, ..),
          "source": "measured",
          ..
        },
        ..
      },
      "pageCount": {
        "value": Null,
        "state": "uncomputed",
        "source": "uncomputed",
        ..
      },
      "protection": { "readOnly": false, "documentProtection": false, .. },
      "capabilities": Array(caps),
      ..
    } else {
    fail("Unexpected inspect_full structure: " + report.stringify())
  }
  // Never trust bogus app.xml counts (Pages=999, Paragraphs=888).
  assert_eq(paragraphs.to_int(), 11)
  assert_eq(tables.to_int(), 1)
  assert_eq(headings.to_int(), 1)
  assert_eq(comments.to_int(), 1)
  assert_eq(footnotes.to_int(), 1)
  assert_eq(caps.length(), 6)
  // Protect document and verify inspect_full reflects denied edit capability without mutating on inspect.
  ignore(session.set_document_protection(session.revision, true, "", b""))
  let protected_report = session.inspect_full(
    profile=Map::from_array([("Liberation Sans", "preview-sans")]),
  )
  guard protected_report
    is {
      "protection": { "readOnly": true, "documentProtection": true, .. },
      "capabilities": Array(pcaps),
      ..
    } else {
    fail("Expected protected inspect_full report")
  }
  let edit_cap = pcaps
    .iter()
    .find_first(c => c is { "action": "edit", .. })
    .unwrap()
  guard edit_cap is { "status": "denied", .. } else {
    fail("Expected edit capability denied when protected")
  }
}

///|
test "render_target renders single page FlatSceneBuffer, clips rect, enforces strict_fonts, and leaves state intact" {
  let session = p27_rich_docx()
  defer session.close()
  let probe = p27_load_probe()
  defer probe.close()
  let exact_profile = Map::from_array([("Liberation Sans", "preview-sans")])
  let fallback_profile = Map::from_array([("*", "preview-sans")])
  let rev_before = session.revision
  let hist_before = session.history.length()
  let sel_before = session.selection
  let nav_before = session.navigation_layout
  // Render page 2 only.
  let (meta, scene) = session.render_target(
    2,
    profile=exact_profile,
    transparent=true,
    strict_fonts=true,
    probe~,
  )
  // FlatSceneBuffer magic 0x3243444f and regionCount == 1.
  assert_eq(p27_read_le_i32(scene, 0), 0x3243444f)
  assert_eq(p27_read_le_i32(scene, 4), 1)
  guard meta
    is {
      "target": { "kind": "page", "page": Number(page_num, ..), .. },
      "revision": Number(rev, ..),
      "pageCount": Number(page_count, ..),
      "transparent": true,
      "fontSubstitutions": Array(subs),
      ..
    } else {
    fail("Unexpected render_target meta: " + meta.stringify())
  }
  assert_eq(page_num.to_int(), 2)
  assert_eq(page_count.to_int(), 2)
  assert_eq(rev.to_int(), rev_before)
  assert_eq(subs.length(), 0)
  // Verify no session mutation.
  assert_eq(session.revision, rev_before)
  assert_eq(session.history.length(), hist_before)
  assert_true(session.selection == sel_before)
  assert_eq(session.navigation_layout, nav_before)
  assert_true(session.flow_cache is None)
  // Rect clip and translation.
  let (rect_meta, rect_scene) = session.render_target(
    1,
    profile=exact_profile,
    rect=(10.0, 20.0, 120.0, 80.0),
    probe~,
  )
  assert_eq(p27_read_le_i32(rect_scene, 4), 1)
  guard rect_meta
    is {
      "width": Number(rw, ..),
      "height": Number(rh, ..),
      "transform": { "e": Number(tx, ..), "f": Number(ty, ..), .. },
      ..
    } else {
    fail("Unexpected rect meta")
  }
  assert_eq(rw, 120.0)
  assert_eq(rh, 80.0)
  assert_eq(tx, -10.0)
  assert_eq(ty, -20.0)
  // Empty intersection handles cleanly.
  let (empty_meta, empty_scene) = session.render_target(
    1,
    profile=exact_profile,
    rect=(5000.0, 5000.0, 50.0, 50.0),
    probe~,
  )
  assert_eq(p27_read_le_i32(empty_scene, 4), 1)
  guard empty_meta is { "width": Number(ew, ..), "height": Number(eh, ..), .. } else {
    fail("Unexpected empty intersection meta")
  }
  assert_eq(ew, 0.0)
  assert_eq(eh, 0.0)
  // Invalid page rejects.
  let mut bad_page = false
  ignore(session.render_target(3, profile=exact_profile, probe~)) catch {
    @failure.Failure(code~, ..) => {
      assert_eq(code, "invalid-operation")
      bad_page = true
    }
  }
  assert_true(bad_page)
  // Invalid rect rejects.
  let mut bad_rect = false
  ignore(
    session.render_target(
      1,
      profile=exact_profile,
      rect=(0.0, 0.0, -5.0, 10.0),
      probe~,
    ),
  ) catch {
    @failure.Failure(code~, ..) => {
      assert_eq(code, "invalid-operation")
      bad_rect = true
    }
  }
  assert_true(bad_rect)
  // strict_fonts rejects fallback substitution when only a non-matching font family is loaded.
  let sub_session = p27_build_package(
    Map::from_array([
      (
        "[Content_Types].xml",
        @utf8.encode(
          "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">" +
          "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>" +
          "<Default Extension=\"xml\" ContentType=\"application/xml\"/>" +
          "<Override PartName=\"/word/document.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml\"/>" +
          "</Types>",
        ),
      ),
      (
        "_rels/.rels",
        @utf8.encode(
          "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
          "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"word/document.xml\"/>" +
          "</Relationships>",
        ),
      ),
      (
        "word/document.xml",
        @utf8.encode(
          "<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:body>" +
          "<w:p><w:r><w:rPr><w:rFonts w:ascii=\"MissingFamily\" w:hAnsi=\"MissingFamily\"/></w:rPr><w:t>Fallback check</w:t></w:r></w:p>" +
          "<w:sectPr><w:pgSz w:w=\"12240\" w:h=\"15840\"/><w:pgMar w:top=\"1440\" w:right=\"1440\" w:bottom=\"1440\" w:left=\"1440\"/></w:sectPr>" +
          "</w:body></w:document>",
        ),
      ),
    ]),
  )
  defer sub_session.close()
  let sub_probe = @layout.TextProbe::new()
  defer sub_probe.close()
  let fallback_bytes = @fs.read_file_to_bytes(
    "../../examples/web-sdk/fonts/LiberationSans-Regular.ttf",
  )
  ignore(sub_probe.add_font(fallback_bytes, "preview-fallback"))
  let mut strict_rejected = false
  ignore(
    sub_session.render_target(
      1,
      profile=fallback_profile,
      strict_fonts=true,
      probe=sub_probe,
    ),
  ) catch {
    @failure.Failure(code~, ..) => {
      assert_eq(code, "missing-font")
      strict_rejected = true
    }
  }
  assert_true(strict_rejected)
  // Non-strict records fontSubstitutions.
  let (sub_meta, _) = sub_session.render_target(
    1,
    profile=fallback_profile,
    strict_fonts=false,
    probe=sub_probe,
  )
  guard sub_meta is { "fontSubstitutions": Array(sub_list), .. } else {
    fail("Expected fontSubstitutions")
  }
  assert_true(!sub_list.is_empty())
}

///|
test "extract_blocks emits ordered structured blocks, deduplicates headers, hides deletions by default, and paginates" {
  let session = p27_rich_docx()
  defer session.close()
  let res = session.extract_blocks(
    include_headers_footers=true,
    include_footnotes=true,
    include_comments=true,
  )
  guard res
    is {
      "blocks": Array(blocks),
      "done": true,
      "truncated": false,
      "endReason": "end-of-document",
      ..
    } else {
    fail("Unexpected extract_blocks result: " + res.stringify())
  }
  // Heading, 3 body paragraphs, 4 table-cell blocks (vMerge continuation skipped!),
  // 2 section paragraphs, 1 deduplicated header (not 2!), 1 footnote, 1 comment = 13 blocks.
  assert_eq(blocks.length(), 13)
  guard blocks[0]
    is {
      "kind": "heading",
      "headingLevel": Number(hl, ..),
      "text": "Section One",
      ..
    } else {
    fail("Expected heading block at index 0")
  }
  assert_eq(hl.to_int(), 1)
  guard blocks[1]
    is { "kind": "paragraph", "text": "Hello World", "runs": Array(runs1), .. } else {
    fail(
      "Expected paragraph with deleted text excluded: " + blocks[1].stringify(),
    )
  }
  assert_eq(runs1.length(), 2)
  guard runs1[1]
    is {
      "text": "World",
      "hyperlink": "https://example.com/spec",
      "startUtf16": Number(s1, ..),
      "endUtf16": Number(e1, ..),
      ..
    } else {
    fail("Expected hyperlink run metadata")
  }
  assert_eq(s1.to_int(), 6)
  assert_eq(e1.to_int(), 11)
  guard blocks[2]
    is {
      "kind": "list-item",
      "listMeta": { "numId": Number(nid, ..), "ordered": true, .. },
      ..
    } else {
    fail("Expected list-item block")
  }
  assert_eq(nid.to_int(), 1)
  // Check table header and merged cell spans.
  guard blocks[4]
    is {
      "kind": "table-cell",
      "text": "Header Banner",
      "tableMeta": {
        "row": Number(r0, ..),
        "col": Number(c0, ..),
        "colSpan": Number(cs0, ..),
        "isHeader": true,
        ..
      },
      ..
    } else {
    fail("Expected header table-cell block")
  }
  assert_eq(r0.to_int(), 0)
  assert_eq(c0.to_int(), 0)
  assert_eq(cs0.to_int(), 2)
  guard blocks[5]
    is {
      "kind": "table-cell",
      "text": "Merged A",
      "tableMeta": { "rowSpan": Number(rs1, ..), .. },
      ..
    } else {
    fail("Expected vertically merged cell")
  }
  assert_eq(rs1.to_int(), 2)
  // Count header blocks (must be deduplicated to 1 even though referenced in 2 sections).
  let header_blocks = blocks.filter(b => b is { "kind": "header", .. })
  assert_eq(header_blocks.length(), 1)
  // include_deleted=true exposes DeletedToken.
  let with_deleted = session.extract_blocks(include_deleted=true)
  guard with_deleted is { "blocks": Array(del_blocks), .. } else {
    fail("Unexpected include_deleted response")
  }
  guard del_blocks[1] is { "text": String(t_del), .. } else {
    fail("Expected text")
  }
  assert_true(t_del.contains("DeletedToken"))
  // Pagination with limit=2 and continuation.
  let page1 = session.extract_blocks(start_index=0, limit=2)
  guard page1
    is {
      "blocks": Array(p1_blocks),
      "nextIndex": Number(next_idx, ..),
      "done": false,
      "truncated": true,
      "endReason": "limit",
      ..
    } else {
    fail("Expected paginated limit result")
  }
  assert_eq(p1_blocks.length(), 2)
  assert_eq(next_idx.to_int(), 2)
  // max_bytes truncation.
  let byte_cap = session.extract_blocks(start_index=0, limit=64, max_bytes=400)
  guard byte_cap is { "truncated": true, "endReason": "max-bytes", .. } else {
    fail("Expected max-bytes truncation: " + byte_cap.stringify())
  }
}

///|
test "search_structured supports cross-run matching, case sensitivity, and prevents cross-block false hits" {
  let session = p27_rich_docx()
  defer session.close()
  // Cross-run match: "Hello " (run 0) + "World" (run 1).
  let hit_res = session.search_structured("hello world", match_case=false)
  guard hit_res is { "hits": Array(hits), "truncated": false, .. } else {
    fail("Unexpected search_structured result")
  }
  assert_eq(hits.length(), 1)
  guard hits[0]
    is {
      "startUtf16": Number(s, ..),
      "endUtf16": Number(e, ..),
      "matchText": "Hello World",
      "anchor": { "kind": "docx", "part": "word/document.xml", .. },
      ..
    } else {
    fail("Unexpected hit shape")
  }
  assert_eq(s.to_int(), 0)
  assert_eq(e.to_int(), 11)
  // Case-sensitive miss.
  let case_res = session.search_structured("hello world", match_case=true)
  guard case_res is { "hits": Array(case_hits), .. } else {
    fail("Unexpected case-sensitive result")
  }
  assert_eq(case_hits.length(), 0)
  // No cross-block false hit ("foo" at end of block 2 + "bar" at start of block 3).
  let cross_res = session.search_structured("foobar")
  guard cross_res is { "hits": Array(cross_hits), .. } else {
    fail("Unexpected cross-block result")
  }
  assert_eq(cross_hits.length(), 0)
  // Deleted text excluded by default.
  let del_res = session.search_structured("DeletedToken")
  guard del_res is { "hits": Array(del_hits), .. } else {
    fail("Unexpected deleted search result")
  }
  assert_eq(del_hits.length(), 0)
  // Header search when include_headers_footers=true.
  let hdr_res = session.search_structured(
    "Confidential",
    include_headers_footers=true,
  )
  guard hdr_res is { "hits": Array(hdr_hits), .. } else {
    fail("Unexpected header search result")
  }
  assert_eq(hdr_hits.length(), 1)
}

///|
test "extract_blocks emits image altText, textbox, footer, and endnote blocks" {
  let ct = "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">" +
    "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>" +
    "<Default Extension=\"xml\" ContentType=\"application/xml\"/>" +
    "<Default Extension=\"png\" ContentType=\"image/png\"/>" +
    "<Override PartName=\"/word/document.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml\"/>" +
    "<Override PartName=\"/word/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml\"/>" +
    "<Override PartName=\"/word/settings.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.settings+xml\"/>" +
    "<Override PartName=\"/word/footer1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.footer+xml\"/>" +
    "<Override PartName=\"/word/endnotes.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.endnotes+xml\"/>" +
    "</Types>"
  let root_rels = "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"word/document.xml\"/>" +
    "</Relationships>"
  let doc_rels = "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"styles\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/>" +
    "<Relationship Id=\"settings\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/settings\" Target=\"settings.xml\"/>" +
    "<Relationship Id=\"ftr1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/footer\" Target=\"footer1.xml\"/>" +
    "<Relationship Id=\"en1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/endnotes\" Target=\"endnotes.xml\"/>" +
    "<Relationship Id=\"img1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/image\" Target=\"media/img1.png\"/>" +
    "</Relationships>"
  let footer1 = "<w:ftr xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\">" +
    "<w:p><w:r><w:t>Footer Text</w:t></w:r></w:p></w:ftr>"
  let endnotes = "<w:endnotes xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\">" +
    "<w:endnote w:id=\"1\"><w:p><w:r><w:endnoteRef/></w:r><w:r><w:t>Endnote Text</w:t></w:r></w:p></w:endnote></w:endnotes>"
  let doc = "<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\" " +
    "xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\" " +
    "xmlns:wp=\"http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing\" " +
    "xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" " +
    "xmlns:pic=\"http://schemas.openxmlformats.org/drawingml/2006/picture\" " +
    "xmlns:wps=\"http://schemas.microsoft.com/office/word/2010/wordprocessingShape\">" +
    "<w:body><w:p><w:r><w:t>Lead</w:t></w:r>" +
    "<w:r><w:drawing><wp:inline><wp:extent cx=\"914400\" cy=\"914400\"/><wp:docPr id=\"1\" name=\"Pic1\" descr=\"Diagram Alt\"/><a:graphic><a:graphicData uri=\"http://schemas.openxmlformats.org/drawingml/2006/picture\"><pic:pic><pic:blipFill><a:blip r:embed=\"img1\"/></pic:blipFill></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r>" +
    "<w:r><w:drawing><wp:inline><wp:extent cx=\"914400\" cy=\"914400\"/><wp:docPr id=\"2\" name=\"Box1\"/><a:graphic><a:graphicData uri=\"http://schemas.microsoft.com/office/word/2010/wordprocessingShape\"><wps:wsp><wps:txbx><w:txbxContent><w:p><w:r><w:t>Inside Box</w:t></w:r></w:p></w:txbxContent></wps:txbx></wps:wsp></a:graphicData></a:graphic></wp:inline></w:drawing></w:r>" +
    "<w:r><w:endnoteReference w:id=\"1\"/></w:r></w:p>" +
    "<w:sectPr><w:footerReference w:type=\"default\" r:id=\"ftr1\"/></w:sectPr>" +
    "</w:body></w:document>"
  let session = p27_build_package(
    Map::from_array([
      ("[Content_Types].xml", @utf8.encode(ct)),
      ("_rels/.rels", @utf8.encode(root_rels)),
      ("word/_rels/document.xml.rels", @utf8.encode(doc_rels)),
      ("word/document.xml", @utf8.encode(doc)),
      ("word/styles.xml", @utf8.encode(default_docx_styles())),
      (
        "word/settings.xml", b"<w:settings xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"/>",
      ),
      ("word/footer1.xml", @utf8.encode(footer1)),
      ("word/endnotes.xml", @utf8.encode(endnotes)),
      ("word/media/img1.png", b"png"),
    ]),
  )
  defer session.close()
  let res = session.extract_blocks(
    include_headers_footers=true,
    include_footnotes=true,
  )
  guard res is { "blocks": Array(blocks), .. } else {
    fail("Unexpected extract_blocks result")
  }
  assert_true(
    blocks
    .iter()
    .any(b => b is { "kind": "image", "altText": "Diagram Alt", .. }),
  )
  assert_true(
    blocks
    .iter()
    .any(b => {
      b is { "kind": "textbox", "story": "textbox", "text": "Inside Box", .. }
    }),
  )
  assert_true(
    blocks.iter().any(b => b is { "kind": "footer", "text": "Footer Text", .. }),
  )
  assert_true(
    blocks
    .iter()
    .any(b => b is { "kind": "endnote", "text": "Endnote Text", .. }),
  )
}

///|
test "Wave 1 A-02 cold-start image mapping, A-08 cached cursor, A-09 committed doc, A-10 gridBefore and cell sdt" {
  let png_bytes = @base64.decode(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==",
  )
  let ct = "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">" +
    "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>" +
    "<Default Extension=\"xml\" ContentType=\"application/xml\"/>" +
    "<Default Extension=\"png\" ContentType=\"image/png\"/>" +
    "<Override PartName=\"/word/document.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml\"/>" +
    "<Override PartName=\"/word/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml\"/>" +
    "<Override PartName=\"/word/settings.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.settings+xml\"/>" +
    "</Types>"
  let root_rels = "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"word/document.xml\"/>" +
    "</Relationships>"
  let doc_rels = "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"styles\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/>" +
    "<Relationship Id=\"settings\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/settings\" Target=\"settings.xml\"/>" +
    "<Relationship Id=\"img1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/image\" Target=\"media/img1.png\"/>" +
    "</Relationships>"
  let doc = "<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\" " +
    "xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\" " +
    "xmlns:wp=\"http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing\" " +
    "xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" " +
    "xmlns:pic=\"http://schemas.openxmlformats.org/drawingml/2006/picture\">" +
    "<w:body>" +
    "<w:p><w:r><w:t>CommittedText</w:t></w:r>" +
    "<w:r><w:drawing><wp:inline><wp:extent cx=\"914400\" cy=\"914400\"/><wp:docPr id=\"1\" name=\"Pic1\"/><a:graphic><a:graphicData uri=\"http://schemas.openxmlformats.org/drawingml/2006/picture\"><pic:pic><pic:blipFill><a:blip r:embed=\"img1\"/></pic:blipFill></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>" +
    "<w:p><w:r><w:t>TailBlock</w:t></w:r></w:p>" +
    "<w:sectPr><w:pgSz w:w=\"12240\" w:h=\"15840\"/><w:pgMar w:top=\"1440\" w:right=\"1440\" w:bottom=\"1440\" w:left=\"1440\" w:header=\"720\" w:footer=\"720\" w:gutter=\"0\"/></w:sectPr>" +
    "</w:body></w:document>"
  let session = p27_build_package(
    Map::from_array([
      ("[Content_Types].xml", @utf8.encode(ct)),
      ("_rels/.rels", @utf8.encode(root_rels)),
      ("word/_rels/document.xml.rels", @utf8.encode(doc_rels)),
      ("word/document.xml", @utf8.encode(doc)),
      ("word/styles.xml", @utf8.encode(default_docx_styles())),
      (
        "word/settings.xml", b"<w:settings xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"/>",
      ),
      ("word/media/img1.png", png_bytes),
    ]),
  )
  defer session.close()
  // A-02: cold-start render_target populates source_key mapping in caller-supplied Images
  let probe = p27_load_probe()
  defer probe.close()
  let images = @layout.Images::new()
  let profile = Map([("*", "preview-sans")])
  let (meta, scene) = session.render_target(1, profile~, probe~, images~)
  assert_true(!scene.is_empty())
  guard meta is { "images": Array(rendered_imgs), .. } &&
    rendered_imgs is [String(identity), ..] else {
    fail("Expected rendered image identity in DOCX render_target meta")
  }
  assert_eq(images.source_key(identity), Some("img1"))

  // A-08: incremental cursor caches blocks and stops early for batch_size=1
  let batch0 = session.extract_blocks(start_index=0, limit=1)
  guard batch0 is { "blocks": Array(b0), "done": False, "nextIndex": 1, .. } &&
    b0.length() == 1 else {
    fail("Expected first incremental DOCX block")
  }
  guard session.extracted_blocks_cache is Some(cache) && !cache.complete else {
    fail("Expected extracted_blocks_cache to stop early before EOF")
  }
  let all = session.extract_blocks(start_index=0, limit=20)
  guard all is { "blocks": Array(_), "done": True, .. } else {
    fail("Expected complete DOCX extract_blocks")
  }

  // A-09: uncommitted composition does not leak into extract_blocks / inspect_full / render_target
  let rev = session.current_revision()
  let tail_p = session.texts[session.texts.length() - 1].paragraph
  let pos : Position = {
    paragraph: tail_p,
    offset: 0,
    affinity: "after",
    bidiLevel: None,
    frameStart: None,
  }
  ignore(session.select(rev, { anchor: pos, focus: pos, }))
  ignore(session.begin_composition(rev))
  let comp_id = session.composition_id
  ignore(session.update_composition(rev, comp_id, "UNCOMMITTED_IME"))
  assert_true(session.display_document().source().contains("UNCOMMITTED_IME"))
  let blocks_during_ime = session.extract_blocks(start_index=0, limit=20)
  assert_false(blocks_during_ime.stringify().contains("UNCOMMITTED_IME"))
  let inspect_during_ime = session.inspect_full(profile~)
  assert_false(inspect_during_ime.stringify().contains("UNCOMMITTED_IME"))
  let (meta_ime, _) = session.render_target(1, profile~, probe~, images~)
  assert_eq(meta_ime, meta)
  ignore(session.cancel_composition(rev, comp_id))

  // A-10: gridBefore=2 sets col=2 and w:tc/w:sdt/w:sdtContent/w:p preserves tableMeta
  let tbl_doc = "<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\">" +
    "<w:body>" +
    "<w:tbl><w:tblGrid><w:gridCol w:w=\"1200\"/><w:gridCol w:w=\"1200\"/><w:gridCol w:w=\"1200\"/></w:tblGrid>" +
    "<w:tr><w:trPr><w:gridBefore w:val=\"2\"/></w:trPr>" +
    "<w:tc><w:sdt><w:sdtContent><w:p><w:r><w:t>WrappedCell</w:t></w:r></w:p></w:sdtContent></w:sdt></w:tc></w:tr>" +
    "</w:tbl>" +
    "<w:sectPr/></w:body></w:document>"
  let tbl_session = p27_build_package(
    Map::from_array([
      ("[Content_Types].xml", @utf8.encode(ct)),
      ("_rels/.rels", @utf8.encode(root_rels)),
      ("word/_rels/document.xml.rels", @utf8.encode(doc_rels)),
      ("word/document.xml", @utf8.encode(tbl_doc)),
      ("word/styles.xml", @utf8.encode(default_docx_styles())),
      (
        "word/settings.xml", b"<w:settings xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"/>",
      ),
      ("word/media/img1.png", png_bytes),
    ]),
  )
  defer tbl_session.close()
  let tbl_all = tbl_session.extract_blocks(start_index=0, limit=20)
  guard tbl_all is { "blocks": Array(tbl_blocks), "done": True, .. } else {
    fail("Expected complete table extract_blocks")
  }
  assert_true(
    tbl_blocks
    .iter()
    .any(b => {
      b
      is {
        "kind": "table-cell",
        "text": "WrappedCell",
        "tableMeta": { "row": 0, "col": 2, "rowSpan": 1, "colSpan": 1, .. },
        ..
      }
    }),
  )
}

///|
test "A-08/B-08 DOCX ExtractedBlocksCache stays bounded, clears on completion/search/close/revision" {
  let ct = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/word/document.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml\"/></Types>"
  let root_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"word/document.xml\"/></Relationships>"
  let body = StringBuilder()
  body.write_string(
    "<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:body>",
  )
  for i in 0..<300 {
    body.write_string("<w:p><w:r><w:t>Paragraph \{i} needle</w:t></w:r></w:p>")
  }
  body.write_string("<w:sectPr/></w:body></w:document>")
  let session = p27_build_package(
    Map::from_array([
      ("[Content_Types].xml", @utf8.encode(ct)),
      ("_rels/.rels", @utf8.encode(root_rels)),
      ("word/document.xml", @utf8.encode(body.to_string())),
      ("word/styles.xml", @utf8.encode(default_docx_styles())),
      (
        "word/settings.xml", b"<w:settings xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"/>",
      ),
    ]),
  )
  defer session.close()

  // Search must use a transient cursor and leave extracted_blocks_cache empty.
  let hits = session.search_structured("needle", limit=5)
  guard hits is { "hits": Array(arr), "truncated": True, .. } &&
    arr.length() == 5 else {
    fail("Expected 5 truncated hits from DOCX search")
  }
  assert_true(session.extracted_blocks_cache is None)

  // Multi-batch iteration keeps sliding window bounded and clears upon completion.
  let mut idx = 0
  let mut max_cached = 0
  for _ in 0..<10 {
    let batch = session.extract_blocks(start_index=idx, limit=64)
    if session.extracted_blocks_cache is Some(cache) {
      max_cached = max_cached.max(cache.blocks.length())
    }
    if batch is { "done": True, .. } {
      break
    }
    guard batch is { "nextIndex": Number(n, ..), .. } else {
      fail("Expected nextIndex")
    }
    idx = n.to_int()
  }
  assert_true(max_cached <= 256)
  assert_true(session.extracted_blocks_cache is None)

  // Revision change clears partial cache.
  ignore(session.extract_blocks(start_index=0, limit=2))
  assert_true(session.extracted_blocks_cache is Some(_))
  let rev = session.current_revision()
  ignore(session.replace(session.texts[0].id, rev, "Updated"))
  assert_true(session.extracted_blocks_cache is None)

  // close() clears partial cache.
  ignore(session.extract_blocks(start_index=0, limit=2))
  assert_true(session.extracted_blocks_cache is Some(_))
  session.close()
  assert_true(session.extracted_blocks_cache is None)
}

///|
test "R6 B-19 inspect_full quick_only enforces metadata inflate budget and ranged inspect_full returns title" {
  let budget = @archive.Budget::default()
  let ct = "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/word/document.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml\"/><Override PartName=\"/word/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml\"/><Override PartName=\"/word/settings.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.settings+xml\"/><Override PartName=\"/docProps/core.xml\" ContentType=\"application/vnd.openxmlformats-package.core-properties+xml\"/></Types>"
  let root_rels = "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"word/document.xml\"/><Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties\" Target=\"docProps/core.xml\"/></Relationships>"
  let doc = "<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:body><w:p><w:r><w:t>Body</w:t></w:r></w:p><w:sectPr/></w:body></w:document>"
  let big_desc = "D".repeat(270_000)
  let big_core = "<cp:coreProperties xmlns:cp=\"http://schemas.openxmlformats.org/package/2006/metadata/core-properties\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\"><dc:title>ShouldSkip</dc:title><dc:description>\{big_desc}</dc:description></cp:coreProperties>"
  let big_zip = p27_build_zip([
    ("[Content_Types].xml", @utf8.encode(ct), false),
    ("_rels/.rels", @utf8.encode(root_rels), false),
    ("word/document.xml", @utf8.encode(doc), false),
    ("word/styles.xml", @utf8.encode(default_docx_styles()), false),
    (
      "word/settings.xml", b"<w:settings xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"/>",
      false,
    ),
    ("docProps/core.xml", @utf8.encode(big_core), true),
  ])
  let session = Session::open(big_zip, budget)
  defer session.close()
  try
    ignore(session.inspect_full(quick_only=true, max_metadata_inflate_bytes=-1))
  catch {
    @failure.Failure(code="invalid-operation", ..) => ()
    err => raise err
  } noraise {
    _ => fail("Expected invalid-operation for negative maxMetadataInflateBytes")
  }
  let quick = session.inspect_full(quick_only=true)
  guard quick
    is {
      "status": "incomplete",
      "depth": "quick",
      "metadataInflatedBytes": Number(0.0, ..),
      "missing": Array(missing),
      "metadata": { "title": Null, .. },
      "counts": { "paragraphs": { "source": "uncomputed", .. }, .. },
      ..
    } else {
    fail("Unexpected DOCX quick_only inspect_full report: \{quick.stringify()}")
  }
  assert_true(missing.contains(Json("docProps/core.xml")))
  assert_false(
    session.opc.archive.verified_entries.contains("docProps/core.xml"),
  )
  assert_false(session.opc.archive.cache.contains("docProps/core.xml"))

  // Ranged DOCX inspect_full re-raises source-range-required and retrieves title cleanly.
  let small_core = "<cp:coreProperties xmlns:cp=\"http://schemas.openxmlformats.org/package/2006/metadata/core-properties\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\"><dc:title>Ranged Docx Title</dc:title></cp:coreProperties>"
  let small_zip = p27_build_zip([
    ("[Content_Types].xml", @utf8.encode(ct), false),
    ("_rels/.rels", @utf8.encode(root_rels), false),
    ("word/document.xml", @utf8.encode(doc), false),
    ("word/styles.xml", @utf8.encode(default_docx_styles()), false),
    (
      "word/settings.xml", b"<w:settings xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"/>",
      false,
    ),
    ("docProps/core.xml", @utf8.encode(small_core), true),
  ])
  let available : Set[(Int64, Int32)] = Set([])
  let read_at = (offset : Int64, length : Int32) => {
    if !available.contains((offset, length)) {
      @failure.reject(
        "source-range-required",
        "Need range",
        part="\{length}",
        offset=offset.to_int(),
      )
    }
    small_zip[offset.to_int():offset.to_int() + length]
  }
  fn parse_len(part : String) -> Int32 {
    let mut val = 0
    for i in 0..<part.length() {
      val = val * 10 + part[i].to_int() - 48
    }
    val
  }
  let mut ranged_opt : Session? = None
  let mut report_opt : Json? = None
  for _ in 0..<64 {
    let mut needed : (Int64, Int32)? = None
    if ranged_opt is None {
      let opened = Some(
        Session::open_reader(
          small_zip.length().to_int64(),
          read_at,
          @archive.Budget::range_file(),
        ),
      ) catch {
        @failure.Failure(code="source-range-required", part~, offset~, ..) => {
          needed = Some((offset.to_int64(), parse_len(part)))
          None
        }
        err => raise err
      }
      match opened {
        Some(s) => ranged_opt = Some(s)
        None => {
          available.insert(needed.unwrap())
          continue
        }
      }
    }
    let rs = ranged_opt.unwrap()
    let rep = Some(rs.inspect_full(quick_only=true)) catch {
      @failure.Failure(code="source-range-required", part~, offset~, ..) => {
        needed = Some((offset.to_int64(), parse_len(part)))
        None
      }
      err => {
        rs.close()
        raise err
      }
    }
    match rep {
      Some(val) => {
        report_opt = Some(val)
        break
      }
      None => available.insert(needed.unwrap())
    }
  }
  let rs = ranged_opt.unwrap()
  defer rs.close()
  guard report_opt
    is Some(
      {
        "status": "ok",
        "depth": "quick",
        "metadata": { "title": "Ranged Docx Title", .. },
        ..
      },
    ) else {
    fail("Expected ranged DOCX quick inspect_full to return title")
  }
}
