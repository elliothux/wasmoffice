///|
/// Converts an EPUB archive into a sanitized DOCX package following OPF spine order.
pub fn import_epub(
  bytes : Bytes,
  budget~ : @common.ImportBudget = @common.ImportBudget::default(),
) -> @common.ImportResult raise @failure.Failure {
  let collector = @common.ImportCollector::new()
  let zip = @common.SafeZip::open(bytes, budget)
  defer zip.close()
  if zip.read_ci("META-INF/encryption.xml") is Some(enc_bytes) {
    let (enc_text, _) = @common.decode_charset(enc_bytes, "utf-8")
    if enc_text.contains("EncryptedData") {
      @failure.reject(
        "encrypted-package",
        "EPUB container is encrypted and cannot be imported without decryption",
        part="META-INF/encryption.xml",
      )
    }
  }
  guard zip.read_xml_ci("META-INF/container.xml") is Some(container_doc) else {
    @failure.reject(
      "malformed-package", "EPUB archive missing META-INF/container.xml",
    )
  }
  let mut opf_raw : String? = None
  for node in container_doc.nodes() {
    if node.name == "rootfile" &&
      @common.xml_attr(node, "full-path") is Some(fp) {
      opf_raw = Some(fp)
      break
    }
  }
  guard opf_raw is Some(raw_opf) &&
    @common.resolve_zip_path("", raw_opf) is Some(opf_path) &&
    zip.find_ci(opf_path) is Some(actual_opf) else {
    @failure.reject(
      "malformed-package", "EPUB container.xml references missing or unsafe OPF path",
    )
  }
  let opf_doc = zip.read_xml(actual_opf)
  let opf_dir = @common.zip_parent_dir(actual_opf)
  let manifest : Map[String, (String, String)] = Map([])
  let spine : Array[String] = []
  let mut title : String? = None
  for node in opf_doc.nodes() {
    match node.name {
      "title" => {
        let t = @common.xml_collect_text(opf_doc, node)
          .trim(chars=" \t\r\n")
          .to_owned()
        if !t.is_empty() && title is None {
          title = Some(t)
        }
      }
      "item" =>
        if @common.xml_attr(node, "id") is Some(id) &&
          @common.xml_attr(node, "href") is Some(href) {
          let mt = @common.xml_attr(node, "media-type").unwrap_or("")
          if @common.resolve_zip_path(opf_dir, href) is Some(resolved) {
            manifest[id] = (resolved, mt)
          } else {
            collector.loss(
              "skipped-resource",
              "\{actual_opf} item:\{id} href=\"\{href}\"",
              "word/document.xml",
              "Skipped unsafe or external EPUB manifest item",
            )
          }
        }
      "itemref" =>
        if @common.xml_attr(node, "idref") is Some(idref) {
          spine.push(idref)
        }
      _ => ()
    }
  }
  guard !spine.is_empty() else {
    @failure.reject("malformed-package", "EPUB OPF spine contains no chapters")
  }
  let builder = @common.DocxBuilder::new()
  if title is Some(t) {
    builder.set_title(t)
  }
  let mut chapters = 0
  for idref in spine {
    guard manifest.get(idref) is Some((chapter_path, _)) else {
      collector.loss(
        "missing-resource",
        "spine idref:\{idref}",
        "word/document.xml",
        "EPUB spine itemref missing from OPF manifest",
      )
      continue
    }
    guard zip.read_ci(chapter_path) is Some(raw_html) else {
      collector.loss(
        "missing-resource", chapter_path, "word/document.xml", "EPUB chapter file missing from archive",
      )
      continue
    }
    let (html, fallback) = @common.decode_charset(raw_html, "utf-8")
    if fallback {
      collector.warn(
        "charset-fallback", chapter_path, "Applied fallback decoding on EPUB chapter bytes",
      )
    }
    let chapter_dir = @common.zip_parent_dir(chapter_path)
    let resolve_img = (src : String) => {
      guard @common.resolve_zip_path(chapter_dir, src) is Some(resolved) else {
        return None
      }
      zip.read_ci(resolved) catch {
        _ => None
      }
    }
    @common.append_sanitized_html(
      html,
      builder,
      budget,
      collector,
      chapter_path,
      resolve_img,
      page_break_first=chapters > 0,
    )
    chapters += 1
  }
  if chapters == 0 {
    @failure.reject(
      "malformed-package", "EPUB archive had no readable spine chapters",
    )
  }
  let out = builder.build(budget)
  collector.finish("docx", out)
}
