///|
fn xp_png() -> Bytes {
  b"\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDR\x00\x00\x00\x04\x00\x00\x00\x04\x08\x02\x00\x00\x00\x00\x00\x00\x00"
}

///|
fn xp_zip(parts : Map[String, Bytes]) -> Bytes raise @failure.Failure {
  let pkg = @archive.Package::create(parts, @archive.Budget::default())
  defer pkg.close()
  pkg.save(Map([]))
}

///|
test "import_hwpx converts sections, styles, tables, and BinData images into valid DOCX" {
  let hpf = "<opf:package xmlns:opf=\"http://www.idpf.org/2007/opf\"><opf:metadata><opf:title>HWPX Doc</opf:title></opf:metadata><opf:manifest><opf:item id=\"sec0\" href=\"section0.xml\" media-type=\"application/xml\"/><opf:item id=\"img0\" href=\"../BinData/image1.png\" media-type=\"image/png\"/></opf:manifest><opf:spine><opf:itemref idref=\"sec0\"/></opf:spine></opf:package>"
  let header = "<hh:head xmlns:hh=\"http://www.hancom.co.kr/hwpml/2011/head\"><hh:refList><hh:charProperties><hh:charPr id=\"1\" height=\"1400\" textColor=\"#AA0000\"><hh:bold/></hh:charPr></hh:charProperties><hh:paraProperties><hh:paraPr id=\"2\"><hh:align horizontal=\"CENTER\"/></hh:paraPr></hh:paraProperties></hh:refList></hh:head>"
  let sec0 = "<hs:sec xmlns:hs=\"http://www.hancom.co.kr/hwpml/2011/section\" xmlns:hp=\"http://www.hancom.co.kr/hwpml/2011/paragraph\" xmlns:hc=\"http://www.hancom.co.kr/hwpml/2011/core\"><hp:p paraPrIDRef=\"2\"><hp:run charPrIDRef=\"1\"><hp:t>Korean Title</hp:t></hp:run><hp:run><hp:tbl><hp:tr><hp:tc><hp:cellSpan colSpan=\"2\" rowSpan=\"1\"/><hp:subList><hp:p><hp:run><hp:t>Cell Text</hp:t></hp:run></hp:p></hp:subList></hp:tc></hp:tr></hp:tbl></hp:run><hp:run><hp:pic><hc:img binaryItemIDRef=\"img0\"/></hp:pic></hp:run></hp:p></hs:sec>"
  let hwpx = xp_zip(
    Map([
      ("mimetype", @utf8.encode("application/hwp+zip")),
      ("Contents/content.hpf", @utf8.encode(hpf)),
      ("Contents/header.xml", @utf8.encode(header)),
      ("Contents/section0.xml", @utf8.encode(sec0)),
      ("BinData/image1.png", xp_png()),
    ]),
  )
  let res = import_hwpx(hwpx)
  assert_eq(res.target_format, "docx")
  assert_eq(@probe.probe_bytes(res.package_bytes).format, @probe.Docx)
  let opc = @opc.Package::open(res.package_bytes, @archive.Budget::default())
  defer opc.close()
  let doc_xml = @utf8.decode(opc.read("word/document.xml")[:])
  assert_true(doc_xml.contains("Korean Title"))
  assert_true(doc_xml.contains("AA0000"))
  assert_true(doc_xml.contains("<w:b/>"))
  assert_true(doc_xml.contains("Cell Text"))
  assert_true(doc_xml.contains("<w:gridSpan w:val=\"2\"/>"))
  assert_true(doc_xml.contains("r:embed=\"img1\""))
}

///|
test "import_vsdx converts pages, layers, shapes, 1D connectors, theme, and media into valid PPTX" {
  let pages_xml = "<Pages xmlns=\"http://schemas.microsoft.com/office/visio/2012/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><Page ID=\"0\" NameU=\"Flow\"><PageSheet><Cell N=\"PageWidth\" V=\"10\"/><Cell N=\"PageHeight\" V=\"8\"/><Section N=\"Layer\"><Row IX=\"0\"><Cell N=\"Name\" V=\"Nodes\"/></Row></Section></PageSheet><Rel r:id=\"rId1\"/></Page></Pages>"
  let pages_rels = "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.microsoft.com/visio/2010/relationships/page\" Target=\"page1.xml\"/></Relationships>"
  let page1 = "<PageContents xmlns=\"http://schemas.microsoft.com/office/visio/2012/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><Shapes><Shape ID=\"1\" NameU=\"Box\"><Cell N=\"PinX\" V=\"2\"/><Cell N=\"PinY\" V=\"6\"/><Cell N=\"Width\" V=\"2\"/><Cell N=\"Height\" V=\"1\"/><Cell N=\"FillForegnd\" V=\"#336699\"/><Cell N=\"LayerMember\" V=\"0\"/><Text>Start</Text></Shape><Shape ID=\"2\" NameU=\"Edge\"><Cell N=\"BeginX\" V=\"3\"/><Cell N=\"BeginY\" V=\"6\"/><Cell N=\"EndX\" V=\"6\"/><Cell N=\"EndY\" V=\"4\"/><Cell N=\"LineColor\" V=\"#111111\"/></Shape><Shape ID=\"3\" NameU=\"Logo\"><Cell N=\"PinX\" V=\"8\"/><Cell N=\"PinY\" V=\"2\"/><Cell N=\"Width\" V=\"1\"/><Cell N=\"Height\" V=\"1\"/><ForeignData><Rel r:id=\"img1\"/></ForeignData></Shape></Shapes></PageContents>"
  let page1_rels = "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"img1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/image\" Target=\"../media/logo.png\"/></Relationships>"
  let theme = "<a:theme xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\"><a:themeElements><a:clrScheme><a:accent1><a:srgbClr val=\"00AA55\"/></a:accent1></a:clrScheme></a:themeElements></a:theme>"
  let vsdx = xp_zip(
    Map([
      ("visio/document.xml", @utf8.encode("<VisioDocument/>")),
      ("visio/pages/pages.xml", @utf8.encode(pages_xml)),
      ("visio/pages/_rels/pages.xml.rels", @utf8.encode(pages_rels)),
      ("visio/pages/page1.xml", @utf8.encode(page1)),
      ("visio/pages/_rels/page1.xml.rels", @utf8.encode(page1_rels)),
      ("visio/media/logo.png", xp_png()),
      ("visio/theme/theme1.xml", @utf8.encode(theme)),
    ]),
  )
  let res = import_vsdx(vsdx)
  assert_eq(res.target_format, "pptx")
  assert_eq(@probe.probe_bytes(res.package_bytes).format, @probe.Pptx)
  let opc = @opc.Package::open(res.package_bytes, @archive.Budget::default())
  defer opc.close()
  let s1 = @utf8.decode(opc.read("ppt/slides/slide1.xml")[:])
  assert_true(s1.contains("Start"))
  assert_true(s1.contains("Box [Nodes]"))
  assert_true(s1.contains("p:cxnSp"))
  assert_true(s1.contains("r:embed=\"img1\""))
  let theme_out = @utf8.decode(opc.read("ppt/theme/theme1.xml")[:])
  assert_true(theme_out.contains("00AA55"))
}
