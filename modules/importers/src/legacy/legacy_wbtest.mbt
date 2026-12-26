///|
fn leg_png() -> Bytes {
  b"\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDR\x00\x00\x00\x01\x00\x00\x00\x01\x08\x02\x00\x00\x00\x00\x00\x00\x00"
}

///|
fn leg_hex(bytes : Bytes) -> String {
  let digits = "0123456789abcdef"
  let out = StringBuilder()
  for i = 0; i < bytes.length(); i = i + 1 {
    let b = bytes[i].to_int()
    out.write_char(digits[(b >> 4) & 0xF].to_int().to_char().unwrap())
    out.write_char(digits[b & 0xF].to_int().to_char().unwrap())
  }
  out.to_string()
}

///|
fn leg_zip(parts : Map[String, Bytes]) -> Bytes raise @failure.Failure {
  let pkg = @archive.Package::create(parts, @archive.Budget::default())
  defer pkg.close()
  pkg.save(Map([]))
}

///|
fn push_u16(out : Array[Byte], v : Int32) -> Unit {
  out.push((v & 0xFF).to_byte())
  out.push(((v >> 8) & 0xFF).to_byte())
}

///|
fn push_u32(out : Array[Byte], v : UInt32) -> Unit {
  out.push((v & 0xFFU).to_byte())
  out.push(((v >> 8) & 0xFFU).to_byte())
  out.push(((v >> 16) & 0xFFU).to_byte())
  out.push(((v >> 24) & 0xFFU).to_byte())
}

///|
fn push_i32(out : Array[Byte], v : Int32) -> Unit {
  push_u32(out, v.reinterpret_as_uint())
}

///|
fn push_f64(out : Array[Byte], v : Double) -> Unit {
  let bits = v.reinterpret_as_uint64()
  push_u32(out, (bits & 0xFFFFFFFFUL).to_uint())
  push_u32(out, (bits >> 32).to_uint())
}

///|
fn utf16le_bytes(s : String) -> Bytes {
  let out : Array[Byte] = []
  for i = 0; i < s.length(); i = i + 1 {
    push_u16(out, s[i].to_int())
  }
  Bytes::from_array(out)
}

///|
fn push_biff12_hdr(
  out : Array[Byte],
  rec_id : Int32,
  payload_len : Int32,
) -> Unit {
  if rec_id < 0x80 {
    out.push(rec_id.to_byte())
  } else {
    out.push(((rec_id & 0x7F) | 0x80).to_byte())
    out.push(((rec_id >> 7) & 0x7F).to_byte())
  }
  let mut v = payload_len
  while true {
    let chunk = v & 0x7F
    v = v >> 7
    if v == 0 {
      out.push(chunk.to_byte())
      break
    } else {
      out.push((chunk | 0x80).to_byte())
    }
  }
}

///|
fn push_biff12_rec(
  out : Array[Byte],
  rec_id : Int32,
  payload : Array[Byte],
) -> Unit {
  push_biff12_hdr(out, rec_id, payload.length())
  for b in payload {
    out.push(b)
  }
}

///|
fn push_biff12_wstr(out : Array[Byte], s : String) -> Unit {
  push_i32(out, s.length())
  for i = 0; i < s.length(); i = i + 1 {
    push_u16(out, s[i].to_int())
  }
}

///|
test "import_rtf converts codepage, Unicode, styles, table, PNG pict, and rejects invalid/over-budget" {
  let png_hex = leg_hex(leg_png())
  let rtf = "{\\rtf1\\ansi\\ansicpg1252{\\fonttbl{\\f0 Arial;}}{\\colortbl;\\red255\\green0\\blue0;}{\\*\\objdata 010203}\\b Bold\\b0 \\'80 \\u20013? \\fs32\\cf1 Big\\par\\trowd\\cellx2000\\cellx4000 A1\\intbl\\cell B1\\intbl\\cell\\row{\\pict\\pngblip " +
    png_hex +
    "}}"
  let res = import_rtf(@utf8.encode(rtf))
  assert_eq(res.target_format, "docx")
  assert_eq(@probe.probe_bytes(res.package_bytes).format, @probe.Docx)
  let opc = @opc.Package::open(res.package_bytes, @archive.Budget::default())
  defer opc.close()
  let xml = @utf8.decode(opc.read("word/document.xml")[:])
  assert_true(xml.contains("Bold"))
  assert_true(xml.contains("\u{20AC}"))
  assert_true(xml.contains("中"))
  assert_true(xml.contains("FF0000"))
  assert_true(xml.contains("<w:tbl>"))
  assert_true(xml.contains("A1"))
  assert_true(xml.contains("r:embed=\"img1\""))
  assert_true(res.loss_report.iter().any(l => l.code == "macro-or-ole-skipped"))

  // Malformed header rejected
  let bad : Result[@common.ImportResult, @failure.Failure] = Ok(
    import_rtf(@utf8.encode("not rtf")),
  ) catch {
    e => Err(e)
  }
  assert_true(bad is Err(_))

  // Over-budget rejected
  let tiny = { ..@common.ImportBudget::default(), max_steps: 2, }
  let over : Result[@common.ImportResult, @failure.Failure] = Ok(
    import_rtf(@utf8.encode(rtf), budget=tiny),
  ) catch {
    e => Err(e)
  }
  assert_true(over is Err(_))
}

///|
test "import_word2003_xml and import_excel2003_xml preserve semantics, R1C1 formulas, and macro warnings" {
  let wml = "<?xml version=\"1.0\"?><w:wordDocument xmlns:w=\"http://schemas.microsoft.com/office/word/2003/wordml\"><w:macrosPresent>yes</w:macrosPresent><w:body><w:p><w:pPr><w:pStyle w:val=\"Heading1\"/></w:pPr><w:r><w:t>Legacy Title</w:t></w:r></w:p><w:tbl><w:tr><w:tc><w:tcPr><w:gridSpan w:val=\"2\"/></w:tcPr><w:p><w:r><w:rPr><w:b/></w:rPr><w:t>Merged</w:t></w:r></w:p></w:tc></w:tr></w:tbl><w:binData w:name=\"wordml://01.png\">iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAA</w:binData></w:body></w:wordDocument>"
  let wres = import_word2003_xml(@utf8.encode(wml))
  assert_eq(wres.target_format, "docx")
  assert_eq(@probe.probe_bytes(wres.package_bytes).format, @probe.Docx)
  let wopc = @opc.Package::open(wres.package_bytes, @archive.Budget::default())
  defer wopc.close()
  let wxml = @utf8.decode(wopc.read("word/document.xml")[:])
  assert_true(wxml.contains("Legacy Title"))
  assert_true(wxml.contains("Merged"))
  assert_true(wxml.contains("r:embed=\"img1\""))
  assert_true(wres.diagnostics.iter().any(d => d.code == "macro-detected"))

  let sml = "<?xml version=\"1.0\"?><Workbook xmlns=\"urn:schemas-microsoft-com:office:spreadsheet\" xmlns:ss=\"urn:schemas-microsoft-com:office:spreadsheet\"><Styles><Style ss:ID=\"s1\"><Font ss:Bold=\"1\" ss:Color=\"#112233\"/><NumberFormat ss:Format=\"0.00\"/></Style></Styles><Worksheet ss:Name=\"Data\"><Table><Row><Cell ss:StyleID=\"s1\"><Data ss:Type=\"Number\">10</Data></Cell><Cell ss:MergeAcross=\"1\"><Data ss:Type=\"String\">Header</Data></Cell></Row><Row><Cell><Data ss:Type=\"Number\">20</Data></Cell></Row><Row><Cell ss:Formula=\"=SUM(R[-2]C:R[-1]C)\"><Data ss:Type=\"Number\">30</Data></Cell><Cell ss:Formula=\"=R1C1+RC[-1]\"><Data ss:Type=\"Number\">40</Data></Cell></Row></Table></Worksheet></Workbook>"
  let sres = import_excel2003_xml(@utf8.encode(sml))
  assert_eq(sres.target_format, "xlsx")
  assert_eq(@probe.probe_bytes(sres.package_bytes).format, @probe.Xlsx)
  let sopc = @opc.Package::open(sres.package_bytes, @archive.Budget::default())
  defer sopc.close()
  let sxml = @utf8.decode(sopc.read("xl/worksheets/sheet1.xml")[:])
  assert_true(sxml.contains("SUM(A1:A2)"))
  assert_true(sxml.contains("$A$1+A3"))
  assert_true(sxml.contains("<v>30</v>"))
  assert_true(sxml.contains("B1:C1"))

  // Wrong root rejected
  let wrong : Result[@common.ImportResult, @failure.Failure] = Ok(
    import_excel2003_xml(@utf8.encode(wml)),
  ) catch {
    e => Err(e)
  }
  assert_true(wrong is Err(_))
}

///|
test "import_xlsb decodes BIFF12 workbook, shared strings, formulas, cached values, merges, and macro diagnostics" {
  let wb : Array[Byte] = []
  let bs : Array[Byte] = []
  push_i32(bs, 0)
  push_i32(bs, 1)
  push_biff12_wstr(bs, "rId1")
  push_biff12_wstr(bs, "Metrics")
  push_biff12_rec(wb, 0x009C, bs)

  let sst : Array[Byte] = []
  let si : Array[Byte] = [b'\x00']
  push_biff12_wstr(si, "Total")
  push_biff12_rec(sst, 0x0013, si)

  let sheet : Array[Byte] = []
  // Row 0: A1="Total", B1=12.5, C1=true
  let r0 : Array[Byte] = []
  push_i32(r0, 0)
  push_biff12_rec(sheet, 0x0000, r0)
  let c0 : Array[Byte] = []
  push_i32(c0, 0)
  push_i32(c0, 0)
  push_i32(c0, 0)
  push_biff12_rec(sheet, 0x0007, c0)
  let c1 : Array[Byte] = []
  push_i32(c1, 1)
  push_i32(c1, 0)
  push_f64(c1, 12.5)
  push_biff12_rec(sheet, 0x0005, c1)
  let c2 : Array[Byte] = []
  push_i32(c2, 2)
  push_i32(c2, 0)
  c2.push(b'\x01')
  push_biff12_rec(sheet, 0x0004, c2)

  // Row 1: A2 = formula B1*2 (cached 25.0)
  let r1 : Array[Byte] = []
  push_i32(r1, 1)
  push_biff12_rec(sheet, 0x0000, r1)
  // BIFF12 rgce: ptgRef(B1: row=0, col=1), ptgInt(2), ptgMul
  let rgce : Array[Byte] = [b'\x44']
  push_i32(rgce, 0)
  push_u16(rgce, 1)
  rgce.push(b'\x1E')
  push_u16(rgce, 2)
  rgce.push(b'\x05')
  let f0 : Array[Byte] = []
  push_i32(f0, 0)
  push_i32(f0, 0)
  push_f64(f0, 25.0)
  push_u16(f0, 0)
  push_i32(f0, rgce.length())
  for b in rgce {
    f0.push(b)
  }
  push_biff12_rec(sheet, 0x0009, f0)

  // Merge D1:E1
  let mc : Array[Byte] = []
  push_i32(mc, 0)
  push_i32(mc, 0)
  push_i32(mc, 3)
  push_i32(mc, 4)
  push_biff12_rec(sheet, 0x00B0, mc)

  let rels = "<?xml version=\"1.0\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.bin\"/></Relationships>"
  let xlsb = leg_zip(
    Map([
      ("xl/workbook.bin", Bytes::from_array(wb)),
      ("xl/_rels/workbook.bin.rels", @utf8.encode(rels)),
      ("xl/sharedStrings.bin", Bytes::from_array(sst)),
      ("xl/worksheets/sheet1.bin", Bytes::from_array(sheet)),
      ("xl/vbaProject.bin", b"FAKE_VBA"),
    ]),
  )
  let res = import_xlsb(xlsb)
  assert_eq(res.target_format, "xlsx")
  assert_eq(@probe.probe_bytes(res.package_bytes).format, @probe.Xlsx)
  assert_true(res.diagnostics.iter().any(d => d.code == "macro-detected"))
  let opc = @opc.Package::open(res.package_bytes, @archive.Budget::default())
  defer opc.close()
  let sst_xml = @utf8.decode(opc.read("xl/sharedStrings.xml")[:])
  let sh_xml = @utf8.decode(opc.read("xl/worksheets/sheet1.xml")[:])
  assert_true(sst_xml.contains("Total"))
  assert_true(sh_xml.contains("$B$1*2"))
  assert_true(sh_xml.contains("<v>25</v>"))
  assert_true(sh_xml.contains("D1:E1"))

  // Encrypted XLSB rejected
  let enc = leg_zip(
    Map([("xl/workbook.bin", Bytes::from_array(wb)), ("EncryptionInfo", b"enc")]),
  )
  let enc_res : Result[@common.ImportResult, @failure.Failure] = Ok(
    import_xlsb(enc),
  ) catch {
    e => Err(e)
  }
  assert_true(enc_res is Err(_))
}
