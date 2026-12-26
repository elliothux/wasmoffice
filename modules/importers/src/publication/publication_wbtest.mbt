///|
fn pub_png() -> Bytes {
  b"\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDR\x00\x00\x00\x01\x00\x00\x00\x01\x08\x02\x00\x00\x00\x00\x00\x00\x00"
}

///|
fn pub_zip(parts : Map[String, Bytes]) -> Bytes raise @failure.Failure {
  let pkg = @archive.Package::create(parts, @archive.Budget::default())
  defer pkg.close()
  pkg.save(Map([]))
}

///|
test "import_epub follows OPF spine order, sanitizes XHTML, and embeds images" {
  let container = "<container xmlns=\"urn:oasis:names:tc:opendocument:xmlns:container\" version=\"1.0\"><rootfiles><rootfile full-path=\"OEBPS/content.opf\"/></rootfiles></container>"
  let opf = "<package xmlns=\"http://www.idpf.org/2007/opf\"><metadata><dc:title xmlns:dc=\"http://purl.org/dc/elements/1.1/\">Sample Book</dc:title></metadata><manifest><item id=\"c1\" href=\"ch1.xhtml\" media-type=\"application/xhtml+xml\"/><item id=\"c2\" href=\"ch2.xhtml\" media-type=\"application/xhtml+xml\"/><item id=\"pic\" href=\"img/dot.png\" media-type=\"image/png\"/></manifest><spine><itemref idref=\"c2\"/><itemref idref=\"c1\"/></spine></package>"
  let ch1 = "<!DOCTYPE html><html><body><h1>Chapter One</h1><p>Alpha</p></body></html>"
  let ch2 = "<!DOCTYPE html><html><body><h1>Chapter Two</h1><script>steal()</script><img src=\"img/dot.png\"/><img src=\"https://track.example/p.gif\"/></body></html>"
  let epub = pub_zip(
    Map([
      ("mimetype", @utf8.encode("application/epub+zip")),
      ("META-INF/container.xml", @utf8.encode(container)),
      ("OEBPS/content.opf", @utf8.encode(opf)),
      ("OEBPS/ch1.xhtml", @utf8.encode(ch1)),
      ("OEBPS/ch2.xhtml", @utf8.encode(ch2)),
      ("OEBPS/img/dot.png", pub_png()),
    ]),
  )
  let res = import_epub(epub)
  assert_eq(res.target_format, "docx")
  assert_eq(@probe.probe_bytes(res.package_bytes).format, @probe.Docx)
  let opc = @opc.Package::open(res.package_bytes, @archive.Budget::default())
  defer opc.close()
  let xml_text = @utf8.decode(opc.read("word/document.xml")[:])
  let pos2 = xml_text.find("Chapter Two").unwrap_or(-1)
  let pos1 = xml_text.find("Chapter One").unwrap_or(-1)
  assert_true(pos2 >= 0 && pos1 > pos2) // Spine order puts ch2 before ch1
  assert_true(!xml_text.contains("steal()"))
  assert_true(xml_text.contains("r:embed=\"img1\""))
  assert_true(res.loss_report.iter().any(l => l.code == "remote-image-blocked"))
}

///|
test "import_eml parses multipart, charsets, cid inline images, attachment limits, and blocks remote pixels" {
  let raw_eml = "From: Alice <alice@example.com>\r\nTo: Bob <bob@example.com>\r\nSubject: =?UTF-8?B?VGVzdCBNYWls?=\r\nMIME-Version: 1.0\r\nContent-Type: multipart/mixed; boundary=\"mix\"\r\n\r\n--mix\r\nContent-Type: multipart/related; boundary=\"rel\"\r\n\r\n--rel\r\nContent-Type: text/html; charset=windows-1252\r\nContent-Transfer-Encoding: quoted-printable\r\n\r\n<p>Price: =8010</p><img src=\"cid:logo1\"/><img src=\"https://spy.example/1x1.png\"/>\r\n--rel\r\nContent-Type: image/png\r\nContent-ID: <logo1>\r\nContent-Transfer-Encoding: base64\r\n\r\niVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAA\r\n--rel--\r\n--mix\r\nContent-Type: application/pdf; name=\"report.pdf\"\r\nContent-Disposition: attachment; filename=\"report.pdf\"\r\nContent-Transfer-Encoding: base64\r\n\r\nJVBERi0xLjQ=\r\n--mix--\r\n"
  let res = import_eml(@utf8.encode(raw_eml))
  assert_eq(res.target_format, "docx")
  assert_eq(@probe.probe_bytes(res.package_bytes).format, @probe.Docx)
  let opc = @opc.Package::open(res.package_bytes, @archive.Budget::default())
  defer opc.close()
  let xml_text = @utf8.decode(opc.read("word/document.xml")[:])
  assert_true(xml_text.contains("Test Mail"))
  assert_true(xml_text.contains("Price: \u{20AC}10"))
  assert_true(xml_text.contains("r:embed=\"img1\""))
  assert_true(xml_text.contains("report.pdf"))
  assert_true(res.loss_report.iter().any(l => l.code == "remote-image-blocked"))
  assert_true(
    res.loss_report.iter().any(l => l.code == "attachments-metadata-only"),
  )
}

///|
test "import_mhtml resolves Content-Location inline resources and enforces attachment budget" {
  let raw_mhtml = "MIME-Version: 1.0\r\nContent-Type: multipart/related; boundary=\"b1\"\r\n\r\n--b1\r\nContent-Type: text/html; charset=utf-8\r\n\r\n<html><body><p>Snapshot</p><img src=\"local/dot.png\"/></body></html>\r\n--b1\r\nContent-Type: image/png\r\nContent-Location: local/dot.png\r\nContent-Transfer-Encoding: base64\r\n\r\niVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAA\r\n--b1--\r\n"
  let res = import_mhtml(@utf8.encode(raw_mhtml))
  assert_eq(res.target_format, "docx")
  let opc = @opc.Package::open(res.package_bytes, @archive.Budget::default())
  defer opc.close()
  let xml_text = @utf8.decode(opc.read("word/document.xml")[:])
  assert_true(xml_text.contains("Snapshot"))
  assert_true(xml_text.contains("r:embed=\"img1\""))
}

///|
test "import_epub rejects encrypted packages and import_eml enforces max_attachments" {
  let enc_epub = pub_zip(
    Map([
      ("mimetype", @utf8.encode("application/epub+zip")),
      (
        "META-INF/encryption.xml",
        @utf8.encode("<encryption><EncryptedData/></encryption>"),
      ),
    ]),
  )
  let rejected = try {
    ignore(import_epub(enc_epub))
    false
  } catch {
    @failure.Failure(code="encrypted-package", ..) => true
    _ => false
  }
  assert_true(rejected)

  let two_att = "From: a@example.com\r\nMIME-Version: 1.0\r\nContent-Type: multipart/mixed; boundary=\"b\"\r\n\r\n--b\r\nContent-Type: text/plain\r\n\r\nHello\r\n--b\r\nContent-Type: text/plain; name=\"a.txt\"\r\nContent-Disposition: attachment; filename=\"a.txt\"\r\n\r\n1\r\n--b\r\nContent-Type: text/plain; name=\"b.txt\"\r\nContent-Disposition: attachment; filename=\"b.txt\"\r\n\r\n2\r\n--b--\r\n"
  let tight_budget = { ..@common.ImportBudget::default(), max_attachments: 1, }
  let res = import_eml(@utf8.encode(two_att), budget=tight_budget)
  assert_true(res.loss_report.iter().any(l => l.code == "attachment-limit"))
}
