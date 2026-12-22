///|
fn r2_build_large_sheet_xml(
  row_count : Int32,
  trailing~ : String = "",
) -> String {
  let buf = StringBuilder()
  buf.write_string(
    "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><dimension ref=\"A1:B\{row_count}\"/><sheetData>",
  )
  for r in 1..<=row_count {
    buf.write_string(
      "<row r=\"\{r}\"><c r=\"A\{r}\" t=\"inlineStr\"><is><t>Row \{r} payload text 0123456789abcdef</t></is></c><c r=\"B\{r}\"><v>\{r}</v></c></row>",
    )
  }
  buf.write_string("</sheetData>")
  buf.write_string(trailing)
  buf.write_string("</worksheet>")
  buf.to_string()
}

///|
fn r2_build_single_sheet_zip(
  sheet_xml : String,
  deflate~ : Bool = false,
  extra_entries~ : Array[(String, Bytes, Bool)] = [],
  extra_rels~ : String = "",
  extra_ct~ : String = "",
) -> Bytes {
  let entries : Array[(String, Bytes, Bool)] = [
    (
      "[Content_Types].xml",
      @utf8.encode(
        "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"png\" ContentType=\"image/png\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml\"/>" +
        extra_ct +
        "</Types>",
      ),
      false,
    ),
    (
      "_rels/.rels",
      @utf8.encode(
        "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"officeDocument\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/>" +
        extra_rels +
        "</Relationships>",
      ),
      false,
    ),
    (
      "xl/workbook.xml",
      @utf8.encode(
        "<workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"S1\" sheetId=\"1\" r:id=\"rId1\"/></sheets></workbook>",
      ),
      false,
    ),
    (
      "xl/_rels/workbook.xml.rels",
      @utf8.encode(
        "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/><Relationship Id=\"styles\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/></Relationships>",
      ),
      false,
    ),
    ("xl/styles.xml", empty_cell_styles(), false),
    ("xl/worksheets/sheet1.xml", @utf8.encode(sheet_xml), deflate),
  ]
  entries.append(extra_entries)
  wb_p25_zip(entries)
}

///|
fn r2_parse_range_len(text : String) -> Int32 {
  let mut acc = 0
  for ch in text {
    acc = acc * 10 + (ch.to_int() - '0'.to_int())
  }
  acc
}

///|
fn[T] r2_run_ranged_op(
  zip : Bytes,
  budget : @archive.Budget,
  op : (Session) -> T raise @failure.Failure,
) -> (Int32, T) raise @failure.Failure {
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
    zip[offset.to_int():offset.to_int() + length]
  }
  let mut supplies = 0
  let mut session_opt : Session? = None
  for _ in 0..<256 {
    let mut needed : (Int64, Int32)? = None
    if session_opt is None {
      let opened = try {
        let opc = @opc.Package::open_reader(
          zip.length().to_int64(),
          read_at,
          budget,
        )
        Some(Session::open_indexed(opc, budget))
      } catch {
        @failure.Failure(code="source-range-required", part~, offset~, ..) => {
          needed = Some((offset.to_int64(), r2_parse_range_len(part)))
          None
        }
        err => raise err
      }
      if opened is Some(s) {
        session_opt = Some(s)
      } else {
        available.insert(needed.unwrap())
        supplies += 1
        continue
      }
    }
    let session = session_opt.unwrap()
    let result = Some(op(session)) catch {
      @failure.Failure(code="source-range-required", part~, offset~, ..) => {
        needed = Some((offset.to_int64(), r2_parse_range_len(part)))
        None
      }
      err => {
        session.close()
        raise err
      }
    }
    if result is Some(val) {
      session.close()
      return (supplies, val)
    }
    available.insert(needed.unwrap())
    supplies += 1
  }
  if session_opt is Some(s) {
    s.close()
  }
  @failure.reject("limit-exceeded", "Exceeded ranged retry limit")
}

///|
test "A-25/B-21 keeps A-05 mergeMaster on small and stored sheets while avoiding EOF scan on large deflate sheets" {
  let budget = @archive.Budget::range_file()
  // (1) Small indexed Deflate sheet immediately reports mergeMaster for A1:B1.
  let small_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\" t=\"inlineStr\"><is><t>Merged</t></is></c><c r=\"B1\"/></row></sheetData><mergeCells count=\"1\"><mergeCell ref=\"A1:B1\"/></mergeCells></worksheet>"
  let small_opc = @opc.Package::open(
    r2_build_single_sheet_zip(small_xml, deflate=true),
    budget,
  )
  let small_session = Session::open_indexed(small_opc, budget)
  defer small_session.close()
  let small_rows = small_session.extract_rows_batch(
    "xl/worksheets/sheet1.xml",
    range="A1:B1",
    sparse=true,
  )
  assert_true(small_rows.stringify().contains("\"mergeMaster\":\"A1\""))
  assert_true(small_rows.stringify().contains("\"mergesComplete\":true"))

  // (2) Large Stored sheet (> 256 KiB chunk) loads trailing mergeCells via bounded tail slice without finishing row blocks.
  let stored_xml = r2_build_large_sheet_xml(
    3000,
    trailing="<mergeCells count=\"1\"><mergeCell ref=\"A1:B1\"/></mergeCells>",
  )
  assert_true(@utf8.encode(stored_xml).length() > 262144)
  let stored_opc = @opc.Package::open(
    r2_build_single_sheet_zip(stored_xml, deflate=false),
    budget,
  )
  let stored_session = Session::open_indexed(stored_opc, budget)
  defer stored_session.close()
  let stored_rows = stored_session.extract_rows_batch(
    "xl/worksheets/sheet1.xml",
    range="A1:B1",
    sparse=true,
    batch_size=1,
  )
  assert_true(stored_rows.stringify().contains("\"mergeMaster\":\"A1\""))
  assert_true(stored_rows.stringify().contains("\"mergesComplete\":true"))
  assert_false(stored_session.row_blocks_complete())

  // (3) Large Deflate sheet (> 256 KiB decoded) does NOT scan to EOF on batch_size=1,
  // honestly signals mergesComplete=false, and transitions to true + mergeMaster=A1 after indexing completes.
  let deflate_xml = r2_build_large_sheet_xml(
    4500,
    trailing="<mergeCells count=\"1\"><mergeCell ref=\"A1:B1\"/></mergeCells>",
  )
  assert_true(@utf8.encode(deflate_xml).length() > 262144)
  let deflate_opc = @opc.Package::open(
    r2_build_single_sheet_zip(deflate_xml, deflate=true),
    budget,
  )
  let deflate_session = Session::open_indexed(deflate_opc, budget)
  defer deflate_session.close()
  let deflate_rows = deflate_session.extract_rows_batch(
    "xl/worksheets/sheet1.xml",
    sparse=true,
    batch_size=1,
  )
  assert_true(deflate_rows.stringify().contains("\"row\":1"))
  assert_true(deflate_rows.stringify().contains("\"mergesComplete\":false"))
  assert_false(deflate_session.row_blocks_complete())
  let (deflate_meta, _) = deflate_session.render_sheet_target(
    "xl/worksheets/sheet1.xml",
    range="A1:B2",
  )
  guard deflate_meta
    is { "trailingMetadataComplete": False, "degradations": Array(degs), .. } &&
    degs.any(d => d == Json("trailing-sheet-metadata-deferred")) else {
    fail(
      "Expected trailingMetadataComplete=false and diagnostic on large Deflate render: \{deflate_meta.stringify()}",
    )
  }
  deflate_session.pump_sparse_to(None)
  assert_true(deflate_session.row_blocks_complete())
  let deflate_after = deflate_session.extract_rows_batch(
    "xl/worksheets/sheet1.xml",
    range="A1:B1",
    sparse=true,
    batch_size=1,
  )
  assert_true(deflate_after.stringify().contains("\"mergeMaster\":\"A1\""))
  assert_true(deflate_after.stringify().contains("\"mergesComplete\":true"))
}

///|
test "A-01 and B-02 ranged XLSX image render and RGBA decode propagate ranges, avoid materialization, and honor maxBytes" {
  let budget = @archive.Budget::range_file()
  let png_bytes = @image.encode_png(2, 1, b"\xff\x00\x00\xff\x00\xff\x00\xff")
  let sheet_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row></sheetData><drawing r:id=\"dr1\"/></worksheet>"
  let sheet_rels = "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"dr1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/drawing\" Target=\"../drawings/drawing1.xml\"/></Relationships>"
  let drawing_xml = "<xdr:wsDr xmlns:xdr=\"http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><xdr:oneCellAnchor><xdr:from><xdr:col>0</xdr:col><xdr:colOff>0</xdr:colOff><xdr:row>0</xdr:row><xdr:rowOff>0</xdr:rowOff></xdr:from><xdr:ext cx=\"304800\" cy=\"304800\"/><xdr:pic><xdr:nvPicPr><xdr:cNvPr id=\"2\" name=\"Pic1\"/><xdr:cNvPicPr/></xdr:nvPicPr><xdr:blipFill><a:blip r:embed=\"img1\"/><a:stretch><a:fillRect/></a:stretch></xdr:blipFill><xdr:spPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"304800\" cy=\"304800\"/></a:xfrm><a:prstGeom prst=\"rect\"/></xdr:spPr></xdr:pic><xdr:clientData/></xdr:oneCellAnchor></xdr:wsDr>"
  let drawing_rels = "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"img1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/image\" Target=\"../media/image1.png\"/></Relationships>"
  let zip = r2_build_single_sheet_zip(
    sheet_xml,
    extra_entries=[
      ("xl/worksheets/_rels/sheet1.xml.rels", @utf8.encode(sheet_rels), false),
      ("xl/drawings/drawing1.xml", @utf8.encode(drawing_xml), false),
      ("xl/drawings/_rels/drawing1.xml.rels", @utf8.encode(drawing_rels), false),
      ("xl/media/image1.png", png_bytes, false),
    ],
    extra_ct="<Override PartName=\"/xl/drawings/drawing1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.drawing+xml\"/>",
  )
  let probe = @layout.TextProbe::new()
  defer probe.close()
  ignore(
    probe.add_font(
      @fs.read_file_to_bytes(
        "../../examples/web-sdk/fonts/LiberationSans-Regular.ttf",
      ),
      "sans",
    ),
  )
  @archive.start_reader_metrics()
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
    zip[offset.to_int():offset.to_int() + length]
  }
  let store = @layout.Images::new()
  let mut session_opt : Session? = None
  let mut rendered_meta : Json? = None
  let mut img_key : String? = None
  for _ in 0..<128 {
    let mut needed : (Int64, Int32)? = None
    if session_opt is None {
      let opened = try {
        let opc = @opc.Package::open_reader(
          zip.length().to_int64(),
          read_at,
          budget,
        )
        let s = Session::open_indexed(opc, budget)
        s.font_context = Some((probe, Map([("*", "sans")])))
        Some(s)
      } catch {
        @failure.Failure(code="source-range-required", part~, offset~, ..) => {
          needed = Some((offset.to_int64(), r2_parse_range_len(part)))
          None
        }
        err => raise err
      }
      if opened is Some(s) {
        session_opt = Some(s)
      } else {
        available.insert(needed.unwrap())
        continue
      }
    }
    let session = session_opt.unwrap()
    let step = try {
      if rendered_meta is None {
        let (meta, _scene) = session.render_sheet_target(
          "xl/worksheets/sheet1.xml",
          range="A1:C4",
          images=store,
        )
        rendered_meta = Some(meta)
        guard meta is { "images": Array([String(identity), ..]), .. } else {
          fail("Expected image identity in ranged render meta")
        }
        img_key = store.source_key(identity)
      }
      if img_key is Some(k) {
        // B-02: reject oversized RGBA decode before allocating pixel buffer
        try
          session.prepare_picture_image(
            session.current_revision(),
            k,
            store,
            max_bytes=4,
          )
        catch {
          @failure.Failure(code="limit-exceeded", ..) => ()
          @failure.Failure(code="source-range-required", ..) as err => raise err
          err => raise err
        } noraise {
          _ => fail("Expected limit-exceeded for 2x1 PNG with max_bytes=4")
        }
        let (_, prepared) = session.prepare_picture_image(
          session.current_revision(),
          k,
          store,
          max_bytes=64,
        )
        assert_true(prepared is Some(_))
      }
      true
    } catch {
      @failure.Failure(code="source-range-required", part~, offset~, ..) => {
        needed = Some((offset.to_int64(), r2_parse_range_len(part)))
        false
      }
      err => {
        session.close()
        raise err
      }
    }
    if step {
      break
    }
    available.insert(needed.unwrap())
  }
  assert_true(img_key is Some(_))
  assert_false(@archive.reader_metrics().materialized_sheet)
  if session_opt is Some(s) {
    s.close()
  }
}

///|
test "A-20/A-21 ranged XLSX inspect_full fetches docProps and protection and reports unknown edit when unreadable" {
  let budget = @archive.Budget::range_file()
  let sheet_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row></sheetData><sheetProtection sheet=\"1\"/></worksheet>"
  let core_xml = "<cp:coreProperties xmlns:cp=\"http://schemas.openxmlformats.org/package/2006/metadata/core-properties\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\"><dc:title>RangedBook</dc:title></cp:coreProperties>"
  let zip = r2_build_single_sheet_zip(
    sheet_xml,
    extra_entries=[("docProps/core.xml", @utf8.encode(core_xml), false)],
    extra_rels="<Relationship Id=\"core\" Type=\"http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties\" Target=\"docProps/core.xml\"/>",
    extra_ct="<Override PartName=\"/docProps/core.xml\" ContentType=\"application/vnd.openxmlformats-package.core-properties+xml\"/>",
  )
  let (supplies, report) = r2_run_ranged_op(zip, budget, s => s.inspect_full())
  assert_true(supplies >= 1)
  guard report
    is {
      "metadata": { "title": "RangedBook", .. },
      "sheets": [{ "protected": True, "protectionKnown": True, .. }],
      ..
    } else {
    fail("Expected ranged XLSX inspect_full docProps and protection")
  }

  // When visible sheet protection cannot be scanned (budget too tight), edit capability must be "unknown".
  let big_xml = r2_build_large_sheet_xml(120)
  let big_zip = r2_build_single_sheet_zip(big_xml, deflate=false)
  let tight_budget : @archive.Budget = {
    ..@archive.Budget::range_file(),
    entry_bytes: 2048L,
  }
  let opc_unknown = @opc.Package::open(big_zip, @archive.Budget::range_file())
  let session_unknown = Session::open_indexed(opc_unknown, tight_budget)
  defer session_unknown.close()
  let unknown_report = session_unknown.inspect_full()
  guard unknown_report
    is {
      "sheets": [{ "protectionKnown": False, .. }],
      "capabilities": Array(caps),
      ..
    } else {
    fail("Expected protectionKnown=false for unreadable sheet")
  }
  let edit_status = caps
    .iter()
    .find_first(c => c is { "action": "edit", .. })
    .bind(c => wb_p27_p28_str_field(c, "status"))
  assert_eq(edit_status, Some("unknown"))
}

///|
test "A-06 trims row block cells directly without falsely rejecting first cell" {
  let budget = @archive.Budget::default()
  let a1_text = "a".repeat(450)
  let b1_text = "b".repeat(170)
  let sheet_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\" t=\"inlineStr\"><is><t>\{a1_text}</t></is></c><c r=\"B1\" t=\"inlineStr\"><is><t>\{b1_text}</t></is></c></row></sheetData></worksheet>"
  let opc = @opc.Package::open(r2_build_single_sheet_zip(sheet_xml), budget)
  let session = Session::open_indexed(opc, budget)
  defer session.close()
  let batch1 = session.extract_blocks(max_bytes=2048)
  assert_true(@utf8.encode(batch1.stringify()).length() <= 2048)
  guard batch1
    is {
      "blocks": [{ "startCol": 1, "endCol": 1, "hasMore": True, .. }],
      "nextRow": 1,
      "nextCol": 2,
      "nextSegmentIndex": 1,
      "done": False,
      ..
    } else {
    fail(
      "Expected A1 trimmed cleanly with nextCol=2 nextSegmentIndex=1: \{batch1.stringify()}",
    )
  }
  let batch2 = session.extract_blocks(
    start_row=1,
    start_col=2,
    start_segment_index=1,
    max_bytes=2048,
  )
  assert_true(@utf8.encode(batch2.stringify()).length() <= 2048)
  guard batch2
    is {
      "blocks": [{ "startCol": 2, "endCol": 2, "hasMore": False, .. }],
      "done": True,
      ..
    } else {
    fail("Expected B1 in second batch: \{batch2.stringify()}")
  }
}

///|
test "A-18 structured search rejects mid-grapheme matches" {
  let budget = @archive.Budget::default()
  let sheet_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\" t=\"inlineStr\"><is><t>e\u{0301}</t></is></c></row></sheetData></worksheet>"
  let opc = @opc.Package::open(r2_build_single_sheet_zip(sheet_xml), budget)
  let session = Session::open_indexed(opc, budget)
  defer session.close()
  let split_hits = session.search_structured("e", limit=1)
  guard split_hits is { "hits": Array(h0), "truncated": False, .. } &&
    h0.is_empty() else {
    fail("Expected 0 hits when query splits grapheme cluster")
  }
  let full_hits = session.search_structured("e\u{0301}", limit=1)
  guard full_hits is { "hits": Array(h1), "truncated": False, .. } &&
    h1.length() == 1 else {
    fail("Expected 1 hit for complete grapheme cluster")
  }
}

///|
test "A-01 large Stored sparse worksheet discovers trailing <drawing>, decodes PNG, emits imageDimensions, and avoids materialization" {
  let budget = @archive.Budget::range_file()
  let png_bytes = @image.encode_png(2, 1, b"\xff\x00\x00\xff\x00\xff\x00\xff")
  let sheet_xml = r2_build_large_sheet_xml(
    3000,
    trailing="<drawing r:id=\"dr1\"/>",
  ).replace(
    old="<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">",
    new="<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\">",
  )
  assert_true(@utf8.encode(sheet_xml).length() > 262144)
  let sheet_rels = "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"dr1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/drawing\" Target=\"../drawings/drawing1.xml\"/></Relationships>"
  let drawing_xml = "<xdr:wsDr xmlns:xdr=\"http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><xdr:oneCellAnchor><xdr:from><xdr:col>0</xdr:col><xdr:colOff>0</xdr:colOff><xdr:row>0</xdr:row><xdr:rowOff>0</xdr:rowOff></xdr:from><xdr:ext cx=\"304800\" cy=\"304800\"/><xdr:pic><xdr:nvPicPr><xdr:cNvPr id=\"2\" name=\"Pic1\"/><xdr:cNvPicPr/></xdr:nvPicPr><xdr:blipFill><a:blip r:embed=\"img1\"/><a:stretch><a:fillRect/></a:stretch></xdr:blipFill><xdr:spPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"304800\" cy=\"304800\"/></a:xfrm><a:prstGeom prst=\"rect\"/></xdr:spPr></xdr:pic><xdr:clientData/></xdr:oneCellAnchor></xdr:wsDr>"
  let drawing_rels = "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"img1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/image\" Target=\"../media/image1.png\"/></Relationships>"
  let zip = r2_build_single_sheet_zip(
    sheet_xml,
    deflate=false,
    extra_entries=[
      ("xl/worksheets/_rels/sheet1.xml.rels", @utf8.encode(sheet_rels), false),
      ("xl/drawings/drawing1.xml", @utf8.encode(drawing_xml), false),
      ("xl/drawings/_rels/drawing1.xml.rels", @utf8.encode(drawing_rels), false),
      ("xl/media/image1.png", png_bytes, false),
    ],
    extra_ct="<Override PartName=\"/xl/drawings/drawing1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.drawing+xml\"/>",
  )
  let probe = @layout.TextProbe::new()
  defer probe.close()
  ignore(
    probe.add_font(
      @fs.read_file_to_bytes(
        "../../examples/web-sdk/fonts/LiberationSans-Regular.ttf",
      ),
      "sans",
    ),
  )
  @archive.start_reader_metrics()
  let opc = @opc.Package::open(zip, budget)
  let session = Session::open_indexed(opc, budget)
  defer session.close()
  session.font_context = Some((probe, Map([("*", "sans")])))
  let store = @layout.Images::new()
  let (meta, _scene) = session.render_sheet_target(
    "xl/worksheets/sheet1.xml",
    range="A1:C4",
    images=store,
  )
  guard meta
    is {
      "images": Array([String(identity), ..]),
      "imageDimensions": Array(
        [{ "key": String(dim_key), "width": 2, "height": 1, .. }, ..],
      ),
      "trailingMetadataComplete": True,
      ..
    } else {
    fail(
      "Expected picture identity and imageDimensions on large Stored sheet: \{meta.stringify()}",
    )
  }
  assert_eq(dim_key, identity)
  let key = store.source_key(identity).unwrap()
  let (_, prepared) = session.prepare_picture_image(
    session.current_revision(),
    key,
    store,
    max_bytes=64,
  )
  assert_true(prepared is Some({ width: 2, height: 1, .. }))
  assert_false(@archive.reader_metrics().materialized_sheet)
}

///|
test "A-26 sparse print pagination pumps large Deflate and Stored sheets for exact pageSetup and full pageCount" {
  let budget = @archive.Budget::range_file()
  let probe = @layout.TextProbe::new()
  defer probe.close()
  ignore(
    probe.add_font(
      @fs.read_file_to_bytes(
        "../../examples/web-sdk/fonts/LiberationSans-Regular.ttf",
      ),
      "sans",
    ),
  )
  let xml = r2_build_large_sheet_xml(
    4500,
    trailing="<pageSetup orientation=\"portrait\" paperSize=\"1\"/>",
  )
  assert_true(@utf8.encode(xml).length() > 262144)
  for deflate in [false, true] {
    let zip = r2_build_single_sheet_zip(xml, deflate~)
    let opc = @opc.Package::open(zip, budget)
    let session = Session::open_indexed(opc, budget)
    defer session.close()
    session.font_context = Some((probe, Map([("*", "sans")])))
    let (meta, scene) = session.render_sheet_target(
      "xl/worksheets/sheet1.xml",
      page_1based=1,
    ) catch {
      @failure.Failure(code~, message~, ..) =>
        fail("A-26 deflate=\{deflate} failed: \{code}: \{message}")
    }
    assert_true(scene.length() >= 28)
    guard meta
      is {
        "target": {
          "kind": "sheetPage",
          "page": 1,
          "pageCount": Number(count, ..),
          ..
        },
        ..
      } &&
      count > 1.0 else {
      fail(
        "Expected full print pageCount > 1 for deflate=\{deflate}: \{meta.stringify()}",
      )
    }
    assert_true(session.row_blocks_complete())
  }
}

///|
test "A-27 stored protection reads only bounded tail slice and multi-sheet ranged retries cache completed sheets" {
  let budget = @archive.Budget::range_file()
  let stored_xml = r2_build_large_sheet_xml(
    3000,
    trailing="<sheetProtection sheet=\"1\"/>",
  )
  let stored_bytes = @utf8.encode(stored_xml)
  assert_true(stored_bytes.length() > 262144)
  let deflate_xml = r2_build_large_sheet_xml(
    2000,
    trailing="<sheetProtection sheet=\"1\"/>",
  )
  let zip = wb_p27_p28_build_zip(
    [
      ("xl/worksheets/sheet1.xml", "S1", "visible", stored_xml),
      ("xl/worksheets/sheet2.xml", "S2", "visible", deflate_xml),
    ],
    deflate_first=false,
  )
  // Compress sheet2 manually by rebuilding with deflate=true on sheet2.
  let sheet2_zip = wb_p25_zip([
    (
      "[Content_Types].xml",
      @utf8.encode(
        "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/worksheets/sheet2.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml\"/></Types>",
      ),
      false,
    ),
    (
      "_rels/.rels", b"<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"officeDocument\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>",
      false,
    ),
    (
      "xl/workbook.xml",
      @utf8.encode(
        "<workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"S1\" sheetId=\"1\" r:id=\"rId1\"/><sheet name=\"S2\" sheetId=\"2\" r:id=\"rId2\"/></sheets></workbook>",
      ),
      false,
    ),
    (
      "xl/_rels/workbook.xml.rels",
      @utf8.encode(
        "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/><Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet2.xml\"/><Relationship Id=\"styles\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/></Relationships>",
      ),
      false,
    ),
    ("xl/styles.xml", empty_cell_styles(), false),
    ("xl/worksheets/sheet1.xml", stored_bytes, false),
    ("xl/worksheets/sheet2.xml", @utf8.encode(deflate_xml), true),
  ])
  ignore(zip)
  let available : Set[(Int64, Int32)] = Set([])
  let requested : Array[(Int64, Int32)] = []
  let read_at = (offset : Int64, length : Int32) => {
    if !available.contains((offset, length)) {
      @failure.reject(
        "source-range-required",
        "Need range",
        part="\{length}",
        offset=offset.to_int(),
      )
    }
    requested.push((offset, length))
    sheet2_zip[offset.to_int():offset.to_int() + length]
  }
  let mut session_opt : Session? = None
  let mut report_opt : Json? = None
  for _ in 0..<256 {
    let mut needed : (Int64, Int32)? = None
    if session_opt is None {
      let opened = try {
        let opc = @opc.Package::open_reader(
          sheet2_zip.length().to_int64(),
          read_at,
          budget,
        )
        Some(Session::open_indexed(opc, budget))
      } catch {
        @failure.Failure(code="source-range-required", part~, offset~, ..) => {
          needed = Some((offset.to_int64(), r2_parse_range_len(part)))
          None
        }
        err => raise err
      }
      if opened is Some(s) {
        session_opt = Some(s)
      } else {
        available.insert(needed.unwrap())
        continue
      }
    }
    let session = session_opt.unwrap()
    let rep = Some(session.inspect_full()) catch {
      @failure.Failure(code="source-range-required", part~, offset~, ..) => {
        needed = Some((offset.to_int64(), r2_parse_range_len(part)))
        None
      }
      err => {
        session.close()
        raise err
      }
    }
    if rep is Some(val) {
      report_opt = Some(val)
      break
    }
    available.insert(needed.unwrap())
  }
  if session_opt is Some(s) {
    s.close()
  }
  guard report_opt
    is Some(
      {
        "sheets": [
          { "protected": True, "protectionKnown": True, .. },
          { "protected": True, "protectionKnown": True, .. },
        ],
        ..
      },
    ) else {
    fail("Expected both sheets protected and known")
  }
  // Verify stored sheet1 bytes total read is bounded to <= 64 KiB tail (no full byte-0 scan).
  let mut sheet1_bytes_read = 0L
  let mut tail_read_count = 0
  for (offset, length) in requested {
    // sheet1 payload lies after headers and before sheet2 payload; the tail range is 65536 bytes.
    if length == 65536 {
      sheet1_bytes_read += length.to_int64()
      tail_read_count += 1
      ignore(offset)
    }
  }
  assert_true(tail_read_count == 1)
  assert_eq(sheet1_bytes_read, 65536L)
}

///|
test "B-19 inspect_full quick_only reads docProps without requesting worksheet ranges" {
  let budget = @archive.Budget::range_file()
  let sheet_xml = r2_build_large_sheet_xml(
    3000,
    trailing="<sheetProtection sheet=\"1\"/>",
  )
  let sheet_bytes = @utf8.encode(sheet_xml)
  let core_xml = "<cp:coreProperties xmlns:cp=\"http://schemas.openxmlformats.org/package/2006/metadata/core-properties\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\"><dc:title>QuickBook</dc:title></cp:coreProperties>"
  let zip = r2_build_single_sheet_zip(
    sheet_xml,
    deflate=false,
    extra_entries=[("docProps/core.xml", @utf8.encode(core_xml), false)],
    extra_rels="<Relationship Id=\"core\" Type=\"http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties\" Target=\"docProps/core.xml\"/>",
    extra_ct="<Override PartName=\"/docProps/core.xml\" ContentType=\"application/vnd.openxmlformats-package.core-properties+xml\"/>",
  )
  let available : Set[(Int64, Int32)] = Set([])
  let mut max_supplied = 0
  let read_at = (offset : Int64, length : Int32) => {
    if !available.contains((offset, length)) {
      @failure.reject(
        "source-range-required",
        "Need range",
        part="\{length}",
        offset=offset.to_int(),
      )
    }
    zip[offset.to_int():offset.to_int() + length]
  }
  let mut session_opt : Session? = None
  let mut report_opt : Json? = None
  for _ in 0..<64 {
    let mut needed : (Int64, Int32)? = None
    if session_opt is None {
      let opened = try {
        let opc = @opc.Package::open_reader(
          zip.length().to_int64(),
          read_at,
          budget,
        )
        Some(Session::open_indexed(opc, budget))
      } catch {
        @failure.Failure(code="source-range-required", part~, offset~, ..) => {
          needed = Some((offset.to_int64(), r2_parse_range_len(part)))
          None
        }
        err => raise err
      }
      if opened is Some(s) {
        session_opt = Some(s)
      } else {
        let r = needed.unwrap()
        available.insert(r)
        if r.1 > max_supplied {
          max_supplied = r.1
        }
        continue
      }
    }
    let session = session_opt.unwrap()
    let rep = Some(session.inspect_full(quick_only=true)) catch {
      @failure.Failure(code="source-range-required", part~, offset~, ..) => {
        needed = Some((offset.to_int64(), r2_parse_range_len(part)))
        None
      }
      err => {
        session.close()
        raise err
      }
    }
    if rep is Some(val) {
      report_opt = Some(val)
      break
    }
    let r = needed.unwrap()
    available.insert(r)
    if r.1 > max_supplied {
      max_supplied = r.1
    }
  }
  if session_opt is Some(s) {
    s.close()
  }
  guard report_opt
    is Some(
      {
        "metadata": { "title": "QuickBook", .. },
        "sheets": [{ "protectionKnown": False, .. }],
        ..
      },
    ) else {
    fail("Expected quick_only metadata and unscanned sheet protection state")
  }
  // Never requested the full worksheet payload.
  assert_true(max_supplied < sheet_bytes.length())
}
