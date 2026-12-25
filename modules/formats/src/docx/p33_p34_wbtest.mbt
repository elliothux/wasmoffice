///|
fn p33_build_docx(
  body_xml : String,
  extra_parts~ : Array[(String, Bytes)] = [],
  doc_rels_extra~ : String = "",
  ct_extra~ : String = "",
  settings_xml~ : String = "<w:settings xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"/>",
) -> Session raise @failure.Failure {
  let ct = "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">" +
    "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>" +
    "<Default Extension=\"xml\" ContentType=\"application/xml\"/>" +
    "<Override PartName=\"/word/document.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml\"/>" +
    "<Override PartName=\"/word/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml\"/>" +
    "<Override PartName=\"/word/settings.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.settings+xml\"/>" +
    "<Override PartName=\"/docProps/core.xml\" ContentType=\"application/vnd.openxmlformats-package.core-properties+xml\"/>" +
    ct_extra +
    "</Types>"
  let root_rels = "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"word/document.xml\"/>" +
    "<Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties\" Target=\"docProps/core.xml\"/>" +
    "</Relationships>"
  let doc_rels = "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"styles\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/>" +
    "<Relationship Id=\"settings\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/settings\" Target=\"settings.xml\"/>" +
    doc_rels_extra +
    "</Relationships>"
  let doc = "<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\" " +
    "xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\" " +
    "xmlns:wp=\"http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing\" " +
    "xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" " +
    "xmlns:pic=\"http://schemas.openxmlformats.org/drawingml/2006/picture\">" +
    "<w:body>" +
    body_xml +
    "<w:sectPr><w:pgSz w:w=\"12240\" w:h=\"15840\"/><w:pgMar w:top=\"1440\" w:right=\"1440\" w:bottom=\"1440\" w:left=\"1440\" w:header=\"720\" w:footer=\"720\" w:gutter=\"0\"/></w:sectPr>" +
    "</w:body></w:document>"
  let core = "<cp:coreProperties xmlns:cp=\"http://schemas.openxmlformats.org/package/2006/metadata/core-properties\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\"><dc:title>Template</dc:title></cp:coreProperties>"
  let parts : Map[String, Bytes] = Map::from_array([
    ("[Content_Types].xml", @utf8.encode(ct)),
    ("_rels/.rels", @utf8.encode(root_rels)),
    ("word/_rels/document.xml.rels", @utf8.encode(doc_rels)),
    ("word/document.xml", @utf8.encode(doc)),
    ("word/styles.xml", @utf8.encode(default_docx_styles())),
    ("word/settings.xml", @utf8.encode(settings_xml)),
    ("docProps/core.xml", @utf8.encode(core)),
  ])
  for (name, bytes) in extra_parts {
    parts[name] = bytes
  }
  Session::open_package(@opc.Package::create(parts, @archive.Budget::default()))
}

///|
fn p33_read_part_bytes(
  docx_bytes : Bytes,
  part : String,
) -> Bytes raise @failure.Failure {
  let opc = @opc.Package::open(docx_bytes, @archive.Budget::default())
  defer opc.close()
  opc.read(part)
}

///|
fn p33_read_part_text(
  docx_bytes : Bytes,
  part : String,
) -> String raise @failure.Failure {
  let opc = @opc.Package::open(docx_bytes, @archive.Budget::default())
  defer opc.close()
  opc.xml(part).source()
}

///|
fn p33_count_substr(haystack : String, needle : String) -> Int32 {
  let mut count = 0
  let mut pos = 0
  let nlen = needle.length()
  while pos + nlen <= haystack.length() {
    if haystack[pos:pos + nlen].to_owned() == needle {
      count += 1
      pos += nlen
    } else {
      pos += 1
    }
  }
  count
}

///|
fn p33_make_png(w : Int32, h : Int32) -> Bytes raise @failure.Failure {
  let rgba = Bytes::makei(w * h * 4, i => {
    if i % 4 == 3 {
      b'\xff'
    } else {
      b'\x33'
    }
  })
  @image.encode_png(w, h, rgba)
}

///|
test "p33 cross-run placeholder inherits first run rPr, single braces untouched, and single-pass escaping" {
  let body = "<w:p>" +
    "<w:r><w:t>Keep {single} </w:t></w:r>" +
    "<w:r><w:rPr><w:b/></w:rPr><w:t>{{</w:t></w:r>" +
    "<w:r><w:rPr><w:i/></w:rPr><w:t>cust</w:t></w:r>" +
    "<w:r><w:t>omer}}</w:t></w:r>" +
    "<w:r><w:t> / {{payload}}</w:t></w:r>" +
    "</w:p>"
  let session = p33_build_docx(body)
  defer session.close()
  let rev_before = session.revision
  let hist_before = session.history.length()
  let sel_before = session.selection
  let plan = session.compile_template()
  // Session remains strictly read-only after compile.
  assert_eq(session.revision, rev_before)
  assert_eq(session.history.length(), hist_before)
  assert_true(session.selection == sel_before)
  assert_true(plan.schema.any(f => f.path == "customer"))
  assert_true(plan.schema.any(f => f.path == "payload"))
  assert_true(plan.to_json() is { "format": "docx", "version": 1.0, .. })
  let (out_bytes, diags) = plan.generate({
    "customer": "Acme & <Co>",
    "payload": "=1+1 <w:r>{{nested}}</w:r> \"q\" 's'",
  })
  assert_eq(diags.length(), 0)
  // Session remains strictly read-only after generate.
  assert_eq(session.revision, rev_before)
  assert_eq(session.history.length(), hist_before)
  let xml = p33_read_part_text(out_bytes, "word/document.xml")
  assert_true(xml.contains("Keep {single} "))
  assert_true(
    xml.contains(
      "<w:rPr><w:b/></w:rPr><w:t xml:space=\"preserve\">Acme &amp; &lt;Co&gt;</w:t>",
    ),
  )
  assert_true(
    xml.contains(
      "=1+1 &lt;w:r&gt;{{nested}}&lt;/w:r&gt; &quot;q&quot; &apos;s&apos;",
    ),
  )
  assert_false(xml.contains("{{customer}}"))
  assert_false(xml.contains("{{payload}}"))
}

///|
test "p33 whole-paragraph if/else removes control paragraphs and inline if/each works" {
  let body = "<w:p><w:r><w:t>{{#if showNote}}</w:t></w:r></w:p>" +
    "<w:p><w:r><w:t>YES: {{note}}</w:t></w:r></w:p>" +
    "<w:p><w:r><w:t>{{else}}</w:t></w:r></w:p>" +
    "<w:p><w:r><w:t>NO NOTE</w:t></w:r></w:p>" +
    "<w:p><w:r><w:t>{{/if}}</w:t></w:r></w:p>" +
    "<w:p><w:r><w:t>Tags: {{#each tags}}[{{this}}]{{/each}} {{#if vip}}VIP{{else}}STD{{/if}}</w:t></w:r></w:p>"
  let session = p33_build_docx(body)
  defer session.close()
  let plan = session.compile_template()
  let (yes_bytes, _) = plan.generate({
    "showNote": true,
    "note": "Hi",
    "tags": ["a", "b"],
    "vip": true,
  })
  let yes_xml = p33_read_part_text(yes_bytes, "word/document.xml")
  assert_true(yes_xml.contains("YES: Hi"))
  assert_false(yes_xml.contains("NO NOTE"))
  assert_false(yes_xml.contains("{{#if"))
  assert_false(yes_xml.contains("{{else}}"))
  assert_false(yes_xml.contains("{{/if}}"))
  assert_eq(p33_count_substr(yes_xml, "<w:p>"), 2)
  assert_true(yes_xml.contains("[a]"))
  assert_true(yes_xml.contains("[b]"))
  assert_true(yes_xml.contains("VIP"))
  let (no_bytes, _) = plan.generate({
    "showNote": false,
    "note": "Unused",
    "tags": [],
    "vip": false,
  })
  let no_xml = p33_read_part_text(no_bytes, "word/document.xml")
  assert_false(no_xml.contains("YES:"))
  assert_true(no_xml.contains("NO NOTE"))
  assert_true(no_xml.contains("STD"))
  assert_eq(p33_count_substr(no_xml, "<w:p>"), 2)
}

///|
test "p33 table-row each handles 0, 1, and 3 items preserving styles and untouched parts" {
  let tbl = "<w:tbl><w:tblGrid><w:gridCol w:w=\"4000\"/><w:gridCol w:w=\"2000\"/></w:tblGrid>" +
    "<w:tr><w:tc><w:p><w:r><w:t>Item</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>Qty</w:t></w:r></w:p></w:tc></w:tr>" +
    "<w:tr><w:tc><w:tcPr><w:gridSpan w:val=\"2\"/></w:tcPr><w:p><w:r><w:t>{{#each items}}</w:t></w:r></w:p></w:tc></w:tr>" +
    "<w:tr><w:tc><w:tcPr><w:tcW w:w=\"4000\" w:type=\"dxa\"/></w:tcPr><w:p><w:r><w:t>{{name}}</w:t></w:r></w:p></w:tc>" +
    "<w:tc><w:tcPr><w:tcW w:w=\"2000\" w:type=\"dxa\"/></w:tcPr><w:p><w:r><w:t>{{qty}}</w:t></w:r></w:p></w:tc></w:tr>" +
    "<w:tr><w:tc><w:tcPr><w:gridSpan w:val=\"2\"/></w:tcPr><w:p><w:r><w:t>{{/each}}</w:t></w:r></w:p></w:tc></w:tr>" +
    "</w:tbl>"
  let session = p33_build_docx(tbl)
  defer session.close()
  let orig_bytes = session.save()
  let orig_styles = p33_read_part_bytes(orig_bytes, "word/styles.xml")
  let orig_settings = p33_read_part_bytes(orig_bytes, "word/settings.xml")
  let orig_core = p33_read_part_bytes(orig_bytes, "docProps/core.xml")
  let plan = session.compile_template()
  for
    (count, items) in [
      (0, Json::array([])),
      (1, Json::array([{ "name": "Pen", "qty": 2 }])),
      (
        3,
        Json::array([
          { "name": "A", "qty": 1 },
          { "name": "B", "qty": 2 },
          { "name": "C", "qty": 3 },
        ]),
      ),
    ] {
    let (out_bytes, _) = plan.generate({ "items": items })
    let xml = p33_read_part_text(out_bytes, "word/document.xml")
    assert_eq(p33_count_substr(xml, "<w:tr>"), 1 + count)
    assert_false(xml.contains("{{#each"))
    assert_false(xml.contains("{{/each}}"))
    assert_eq(p33_read_part_bytes(out_bytes, "word/styles.xml"), orig_styles)
    assert_eq(
      p33_read_part_bytes(out_bytes, "word/settings.xml"),
      orig_settings,
    )
    assert_eq(p33_read_part_bytes(out_bytes, "docProps/core.xml"), orig_core)
    if count == 3 {
      assert_true(xml.contains("w:w=\"4000\""))
      assert_true(
        xml.contains(">C<") || xml.contains("xml:space=\"preserve\">C<"),
      )
    }
  }
}

///|
test "p33 image placeholder inserts valid PNG, replaces drawing frame preserving aspect ratio, and rejects fake images" {
  let png = p33_make_png(40, 20)
  let session = p33_build_docx(
    "<w:p><w:r><w:t>{{@image logo}}</w:t></w:r></w:p>",
  )
  defer session.close()
  let plan = session.compile_template()
  let (out_bytes, _) = plan.generate(
    {},
    images=Map::from_array([("logo", png)]),
  )
  let opc = @opc.Package::open(out_bytes, @archive.Budget::default())
  defer opc.close()
  let doc_xml = opc.xml("word/document.xml").source()
  assert_true(doc_xml.contains("drawing"))
  assert_true(doc_xml.contains("tplImg1"))
  assert_true(opc.names.contains("word/media/tpl_image_1.png"))
  assert_eq(opc.read("word/media/tpl_image_1.png"), png)
  // Fake image bytes rejected with invalid-image and anchor.
  let mut caught = ""
  ignore(plan.generate({}, images=Map::from_array([("logo", b"not-a-png")]))) catch {
    @failure.Failure(code~, part~, offset~, ..) => {
      assert_eq(code, "invalid-image")
      assert_eq(part, "word/document.xml")
      assert_true(offset >= 0)
      caught = code
    }
  }
  assert_eq(caught, "invalid-image")
  // Existing drawing frame placeholder preserves box aspect ratio (200x100 box vs 40x20 PNG).
  let old_png = p33_make_png(10, 10)
  let drawing_xml = "<w:p><w:r><w:drawing><wp:inline><wp:extent cx=\"200000\" cy=\"200000\"/>" +
    "<wp:docPr id=\"7\" name=\"Box\" descr=\"{{@image logo}}\"/>" +
    "<a:graphic><a:graphicData uri=\"http://schemas.openxmlformats.org/drawingml/2006/picture\">" +
    "<pic:pic><pic:blipFill><a:blip r:embed=\"oldImg\"/></pic:blipFill>" +
    "<pic:spPr><a:xfrm><a:ext cx=\"200000\" cy=\"200000\"/></a:xfrm></pic:spPr></pic:pic>" +
    "</a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>"
  let ds = p33_build_docx(
    drawing_xml,
    extra_parts=[("word/media/old.png", old_png)],
    doc_rels_extra="<Relationship Id=\"oldImg\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/image\" Target=\"media/old.png\"/>",
    ct_extra="<Default Extension=\"png\" ContentType=\"image/png\"/>",
  )
  defer ds.close()
  let dplan = ds.compile_template()
  let (dout, _) = dplan.generate({}, images=Map::from_array([("logo", png)]))
  let dxml = p33_read_part_text(dout, "word/document.xml")
  assert_true(dxml.contains("cx=\"200000\" cy=\"100000\""))
  assert_true(dxml.contains("tplImg1"))
  assert_false(dxml.contains("{{@image"))
}

///|
test "p33 rejects missing fields, vMerge crossings, field crossings, protected regions, unpreservable numbering, forbidden exprs, and limits" {
  // Missing field error vs Empty warning.
  let s_miss = p33_build_docx("<w:p><w:r><w:t>{{who}}</w:t></w:r></w:p>")
  defer s_miss.close()
  let p_miss = s_miss.compile_template()
  let mut miss_code = ""
  ignore(p_miss.generate({})) catch {
    @failure.Failure(code~, part~, offset~, message~) => {
      miss_code = code
      assert_eq(part, "word/document.xml")
      assert_true(offset >= 0)
      assert_true(message.contains("startUtf16="))
    }
  }
  assert_eq(miss_code, "missing-field")
  let (_, diags) = p_miss.generate({}, missing=@template.MissingPolicy::Empty)
  assert_eq(diags.length(), 1)
  assert_eq(diags[0].code, "missing-field")
  // vMerge crossing loop boundary.
  let vm_tbl = "<w:tbl><w:tblGrid><w:gridCol w:w=\"3000\"/></w:tblGrid>" +
    "<w:tr><w:tc><w:tcPr><w:vMerge w:val=\"restart\"/></w:tcPr><w:p><w:r><w:t>Top</w:t></w:r></w:p></w:tc></w:tr>" +
    "<w:tr><w:tc><w:p><w:r><w:t>{{#each items}}</w:t></w:r></w:p></w:tc></w:tr>" +
    "<w:tr><w:tc><w:tcPr><w:vMerge/></w:tcPr><w:p><w:r><w:t>{{x}}</w:t></w:r></w:p></w:tc></w:tr>" +
    "<w:tr><w:tc><w:p><w:r><w:t>{{/each}}</w:t></w:r></w:p></w:tc></w:tr></w:tbl>"
  let s_vm = p33_build_docx(vm_tbl)
  defer s_vm.close()
  let mut vm_code = ""
  ignore(s_vm.compile_template()) catch {
    @failure.Failure(code~, ..) => vm_code = code
  }
  assert_eq(vm_code, "unsupported-template")
  // Field crossing.
  let fld_body = "<w:p><w:r><w:t>{{na</w:t></w:r><w:r><w:fldChar w:fldCharType=\"begin\"/></w:r><w:r><w:t>me}}</w:t></w:r><w:r><w:fldChar w:fldCharType=\"end\"/></w:r></w:p>"
  let s_fld = p33_build_docx(fld_body)
  defer s_fld.close()
  let mut fld_code = ""
  ignore(s_fld.compile_template()) catch {
    @failure.Failure(code~, ..) => fld_code = code
  }
  assert_eq(fld_code, "protected-content")
  // permStart protected region.
  let perm_body = "<w:p><w:permStart w:id=\"1\"/><w:r><w:t>{{secret}}</w:t></w:r><w:permEnd w:id=\"1\"/></w:p>"
  let s_perm = p33_build_docx(perm_body)
  defer s_perm.close()
  let mut perm_code = ""
  ignore(s_perm.compile_template()) catch {
    @failure.Failure(code~, ..) => perm_code = code
  }
  assert_eq(perm_code, "protected-content")
  // Locked content control.
  let sdt_body = "<w:p><w:sdt><w:sdtPr><w:lock w:val=\"contentLocked\"/></w:sdtPr><w:sdtContent><w:r><w:t>{{locked}}</w:t></w:r></w:sdtContent></w:sdt></w:p>"
  let s_sdt = p33_build_docx(sdt_body)
  defer s_sdt.close()
  let mut sdt_code = ""
  ignore(s_sdt.compile_template()) catch {
    @failure.Failure(code~, ..) => sdt_code = code
  }
  assert_eq(sdt_code, "protected-content")
  // Document protection.
  let s_dp = p33_build_docx(
    "<w:p><w:r><w:t>{{x}}</w:t></w:r></w:p>",
    settings_xml="<w:settings xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:documentProtection w:edit=\"readOnly\" w:enforcement=\"1\"/></w:settings>",
  )
  defer s_dp.close()
  let mut dp_code = ""
  ignore(s_dp.compile_template()) catch {
    @failure.Failure(code~, ..) => dp_code = code
  }
  assert_eq(dp_code, "protected-content")
  // Unpreservable numbering on control-only paragraph.
  let num_body = "<w:p><w:pPr><w:numPr><w:ilvl w:val=\"0\"/><w:numId w:val=\"1\"/></w:numPr></w:pPr><w:r><w:t>{{#if ok}}</w:t></w:r></w:p><w:p><w:r><w:t>x</w:t></w:r></w:p><w:p><w:r><w:t>{{/if}}</w:t></w:r></w:p>"
  let s_num = p33_build_docx(num_body)
  defer s_num.close()
  let mut num_code = ""
  ignore(s_num.compile_template()) catch {
    @failure.Failure(code~, ..) => num_code = code
  }
  assert_eq(num_code, "unsupported-template")
  // Unclosed tag.
  let s_bad = p33_build_docx("<w:p><w:r><w:t>{{#if a}}</w:t></w:r></w:p>")
  defer s_bad.close()
  let mut bad_code = ""
  ignore(s_bad.compile_template()) catch {
    @failure.Failure(code~, ..) => bad_code = code
  }
  assert_eq(bad_code, "invalid-template")
  // Forbidden expressions: __proto__, constructor, prototype, a[0], fn().
  for
    expr in [
      "{{__proto__.x}}", "{{constructor}}", "{{prototype}}", "{{a[0]}}", "{{fn()}}",
    ] {
    let s_f = p33_build_docx("<w:p><w:r><w:t>\{expr}</w:t></w:r></w:p>")
    defer s_f.close()
    let mut fc = ""
    ignore(s_f.compile_template()) catch {
      @failure.Failure(code~, ..) => fc = code
    }
    assert_true(fc == "forbidden-path" || fc == "forbidden-expression")
  }
  // Cross-story control block rejection.
  let hdr_rels = "<Relationship Id=\"hdr1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/header\" Target=\"header1.xml\"/>"
  let hdr_xml = "<w:hdr xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:p><w:r><w:t>{{/if}}</w:t></w:r></w:p></w:hdr>"
  let s_cs = p33_build_docx(
    "<w:p><w:r><w:t>{{#if a}}</w:t></w:r></w:p>",
    extra_parts=[("word/header1.xml", @utf8.encode(hdr_xml))],
    doc_rels_extra=hdr_rels,
    ct_extra="<Override PartName=\"/word/header1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.header+xml\"/>",
  )
  defer s_cs.close()
  let mut cs_code = ""
  ignore(s_cs.compile_template()) catch {
    @failure.Failure(code~, ..) => cs_code = code
  }
  assert_eq(cs_code, "invalid-template")
  // maxDepth boundary and boundary+1.
  let d_lim : @template.TemplateLimits = {
    ..@template.TemplateLimits::default(),
    maxDepth: 2,
  }
  let s_d2 = p33_build_docx(
    "<w:p><w:r><w:t>{{#if a}}{{#if b}}ok{{/if}}{{/if}}</w:t></w:r></w:p>",
  )
  defer s_d2.close()
  ignore(s_d2.compile_template(limits=d_lim))
  let s_d3 = p33_build_docx(
    "<w:p><w:r><w:t>{{#if a}}{{#if b}}{{#if c}}no{{/if}}{{/if}}{{/if}}</w:t></w:r></w:p>",
  )
  defer s_d3.close()
  let mut d_code = ""
  ignore(s_d3.compile_template(limits=d_lim)) catch {
    @failure.Failure(code~, ..) => d_code = code
  }
  assert_eq(d_code, "limit-exceeded")
  // maxExpandedUnits boundary and boundary+1.
  let u_lim : @template.TemplateLimits = {
    ..@template.TemplateLimits::default(),
    maxExpandedUnits: 3,
  }
  let s_u = p33_build_docx(
    "<w:p><w:r><w:t>{{#each items}}</w:t></w:r></w:p><w:p><w:r><w:t>{{this}}</w:t></w:r></w:p><w:p><w:r><w:t>{{/each}}</w:t></w:r></w:p>",
  )
  defer s_u.close()
  let p_u = s_u.compile_template(limits=u_lim)
  ignore(p_u.generate({ "items": ["1", "2", "3"] }))
  let mut u_code = ""
  ignore(p_u.generate({ "items": ["1", "2", "3", "4"] })) catch {
    @failure.Failure(code~, ..) => u_code = code
  }
  assert_eq(u_code, "limit-exceeded")
}

///|
test "p34 execute_batch chains steps atomically with single undo/redo, no-op, dry-run, rollback, and forbidden ops" {
  let session = p33_build_docx("<w:p><w:r><w:t>Hello</w:t></w:r></w:p>")
  defer session.close()
  let probe = @layout.TextProbe::new()
  defer probe.close()
  let profile : Map[String, String] = Map([])
  let p_id = session.texts[0].paragraph
  let sel0 : Json = {
    "anchor": { "paragraph": p_id, "offset": 5, "affinity": "after" },
    "focus": { "paragraph": p_id, "offset": 5, "affinity": "after" },
  }
  let sel_all : Json = {
    "anchor": { "paragraph": p_id, "offset": 0, "affinity": "after" },
    "focus": { "paragraph": p_id, "offset": 5, "affinity": "before" },
  }
  // clone_candidate isolation check.
  let cand = session.clone_candidate()
  ignore(
    cand.replace_range(
      cand.revision,
      {
        anchor: {
          paragraph: p_id,
          offset: 0,
          affinity: "after",
          bidiLevel: None,
          frameStart: None,
        },
        focus: {
          paragraph: p_id,
          offset: 5,
          affinity: "before",
          bidiLevel: None,
          frameStart: None,
        },
      },
      "TEMP",
    ),
  )
  cand.close()
  assert_true(session.document().source().contains("Hello"))
  assert_eq(session.revision, 0)
  // Dry-run returns candidateBytes without touching live session.
  let dry = session.execute_batch(
    session.revision,
    "dry-edit",
    [
      { "op": "selectDocx", "selection": sel0 },
      { "op": "insertText", "text": " World" },
    ],
    probe,
    profile,
    dry_run=true,
  )
  assert_false(dry.committed)
  assert_true(dry.dryRun)
  assert_true(dry.changed)
  assert_eq(session.revision, 0)
  assert_eq(session.history.length(), 0)
  assert_true(session.selection is None)
  guard dry.candidateBytes is Some(cand_bytes) else {
    fail("Expected candidateBytes")
  }
  assert_true(
    p33_read_part_text(cand_bytes, "word/document.xml").contains("Hello World"),
  )
  // Multi-step commit (step 2 sees step 1 selection; single revision bump; 1 undo/redo).
  let res = session.execute_batch(
    session.revision,
    "multi-edit",
    [
      { "op": "selectDocx", "selection": sel0 },
      { "op": "insertText", "text": " World" },
      {
        "op": "formatCharacter",
        "selection": sel_all,
        "format": { "bold": true },
      },
    ],
    probe,
    profile,
  )
  assert_true(res.committed)
  assert_true(res.changed)
  assert_eq(res.revision, 1)
  assert_eq(res.contentRevision, 1)
  assert_eq(session.revision, 1)
  assert_eq(session.history.length(), 1)
  assert_true(session.document().source().contains("World"))
  assert_true(
    session.document().source().contains("<od:b od:val=\"1\"/>") ||
    session.document().source().contains("b "),
  )
  // Single undo restores pre-batch document and selection.
  ignore(session.undo_edit(session.revision))
  assert_eq(session.history.length(), 0)
  assert_eq(session.redo.length(), 1)
  assert_true(session.document().source().contains("Hello"))
  assert_false(session.document().source().contains("World"))
  assert_true(session.selection is None)
  // Single redo re-applies entire batch.
  ignore(session.redo_edit(session.revision))
  assert_true(session.document().source().contains("World"))
  // No-op batch succeeds with committed=true, changed=false, 0 history, no revision bump.
  let rev_noop = session.revision
  let hist_noop = session.history.length()
  let noop = session.execute_batch(
    rev_noop,
    "noop",
    [{ "op": "replaceRange", "selection": sel_all, "text": "Hello" }],
    probe,
    profile,
  )
  assert_true(noop.committed)
  assert_false(noop.changed)
  assert_true(noop.error is None)
  assert_eq(session.revision, rev_noop)
  assert_eq(session.history.length(), hist_noop)
  // Selection-only batch succeeds with committed=true, changed=false.
  let sel_noop = session.execute_batch(
    rev_noop,
    "select-only",
    [{ "op": "selectDocx", "selection": sel0 }],
    probe,
    profile,
  )
  assert_true(sel_noop.committed)
  assert_false(sel_noop.changed)
  assert_true(sel_noop.error is None)
  assert_eq(session.revision, rev_noop)
  assert_eq(session.history.length(), hist_noop)
  // Step-2 failure rolls back completely leaving live session untouched.
  let xml_before = session.document().source()
  let fail_res = session.execute_batch(
    session.revision,
    "bad-step2",
    [
      { "op": "selectDocx", "selection": sel0 },
      { "op": "insertText", "text": "!" },
      { "op": "setStyle", "selection": sel_all, "style": "NoSuchStyle" },
    ],
    probe,
    profile,
  )
  assert_false(fail_res.committed)
  assert_eq(fail_res.appliedSteps, 2)
  assert_eq(session.revision, rev_noop)
  assert_eq(session.history.length(), hist_noop)
  assert_eq(session.document().source(), xml_before)
  guard fail_res.error is Some(err) else { fail("Expected step error") }
  assert_eq(err.stepIndex, 2)
  assert_eq(err.operation, "setStyle")
  // Nested batch & forbidden operations rejected.
  for
    bad_op in [
      "executeBatchDocx", "saveDocx", "undoDocx", "redoDocx", "exportMarkup", "open",
    ] {
    let br = session.execute_batch(
      session.revision,
      "forbidden",
      [{ "op": bad_op }],
      probe,
      profile,
    )
    assert_false(br.committed)
    guard br.error is Some(be) else {
      fail("Expected forbidden error for " + bad_op)
    }
    assert_eq(be.code, "forbidden-operation")
  }
  // Batch creating a new part (word/numbering.xml) and editing it in step 2 undoes/redoes in 1 step.
  let list_res = session.execute_batch(
    session.revision,
    "list-create-twice",
    [
      {
        "op": "setList",
        "selection": sel_all,
        "action": "create",
        "format": "bullet",
      },
      {
        "op": "setList",
        "selection": sel_all,
        "action": "create",
        "format": "decimal",
      },
    ],
    probe,
    profile,
  )
  assert_true(list_res.committed)
  assert_true(session.parts.contains("word/numbering.xml"))
  ignore(session.undo_edit(session.revision))
  assert_false(session.parts.contains("word/numbering.xml"))
  ignore(session.redo_edit(session.revision))
  assert_true(session.parts.contains("word/numbering.xml"))
}
