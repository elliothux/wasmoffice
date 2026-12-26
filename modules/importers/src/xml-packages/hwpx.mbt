///|
priv struct HwpxCharStyle {
  size_pt : Double?
  bold : Bool
  italic : Bool
  underline : Bool
  strike : Bool
  color : String?
}

///|
priv struct HwpxHeader {
  char_props : Map[String, HwpxCharStyle]
  para_aligns : Map[String, String]
}

///|
fn parse_hwpx_header(doc : @xml.Document) -> HwpxHeader {
  let char_props : Map[String, HwpxCharStyle] = Map([])
  let para_aligns : Map[String, String] = Map([])
  for node in doc.nodes() {
    if node.name == "charPr" {
      guard @common.xml_attr(node, "id") is Some(id) else { continue }
      let height = @common.xml_attr(node, "height")
        .bind(@common.parse_double_safe)
        .map(h => h / 100.0)
      let color = @common.xml_attr(node, "textColor").bind(
        @common.normalize_hex_color,
      )
      let mut bold = false
      let mut italic = false
      let mut underline = false
      let mut strike = false
      for child in @common.xml_children(doc, node.id) {
        match child.name {
          "bold" => bold = true
          "italic" => italic = true
          "underline" => {
            let t = @common.xml_attr(child, "type").unwrap_or("BOTTOM")
            underline = t != "NONE"
          }
          "strikeout" => {
            let s = @common.xml_attr(child, "shape").unwrap_or("CONTINUOUS")
            strike = s != "NONE"
          }
          _ => ()
        }
      }
      char_props[id] = {
        size_pt: height,
        bold,
        italic,
        underline,
        strike,
        color,
      }
    } else if node.name == "paraPr" {
      guard @common.xml_attr(node, "id") is Some(id) else { continue }
      if @common.xml_first_child(doc, node.id, "align") is Some(al) {
        if @common.xml_attr(al, "horizontal") is Some(h) {
          let jc = match h.to_upper() {
            "CENTER" => Some("center")
            "RIGHT" => Some("right")
            "JUSTIFY" => Some("both")
            "LEFT" => Some("left")
            _ => None
          }
          if jc is Some(j) {
            para_aligns[id] = j
          }
        }
      }
    }
  }
  { char_props, para_aligns, }
}

///|
fn parse_hwpx_opf(
  doc : @xml.Document,
  base_dir : String,
) -> (Map[String, String], Array[String], String?) {
  let manifest : Map[String, String] = Map([])
  let spine : Array[String] = []
  let mut title : String? = None
  for node in doc.nodes() {
    match node.name {
      "title" => {
        let t = @common.xml_collect_text(doc, node)
          .trim(chars=" \t\r\n")
          .to_owned()
        if !t.is_empty() && title is None {
          title = Some(t)
        }
      }
      "item" =>
        if @common.xml_attr(node, "id") is Some(id) &&
          @common.xml_attr(node, "href") is Some(href) {
          if @common.resolve_zip_path(base_dir, href) is Some(resolved) {
            manifest[id] = resolved
          }
        }
      "itemref" =>
        if @common.xml_attr(node, "idref") is Some(idref) {
          spine.push(idref)
        }
      _ => ()
    }
  }
  (manifest, spine, title)
}

///|
fn hwpx_run_style(header : HwpxHeader, ref_id : String?) -> HwpxCharStyle {
  match ref_id.bind(id => header.char_props.get(id)) {
    Some(st) => st
    None =>
      {
        size_pt: None,
        bold: false,
        italic: false,
        underline: false,
        strike: false,
        color: None,
      }
  }
}

///|
fn emit_hwpx_para(
  doc : @xml.Document,
  pnode : @xml.Node,
  header : HwpxHeader,
  manifest : Map[String, String],
  zip : @common.SafeZip,
  builder : @common.DocxBuilder,
  budget : @common.ImportBudget,
  collector : @common.ImportCollector,
  section_part : String,
) -> Unit raise @failure.Failure {
  budget.charge_steps(1, part=section_part)
  budget.charge_objects(1, part=section_part)
  let mut runs : Array[@common.DocxRun] = []
  let align = @common.xml_attr(pnode, "paraPrIDRef").bind(id => {
    header.para_aligns.get(id)
  })
  for child in @common.xml_children(doc, pnode.id) {
    if child.name == "run" {
      let st = hwpx_run_style(header, @common.xml_attr(child, "charPrIDRef"))
      for sub in @common.xml_children(doc, child.id) {
        match sub.name {
          "t" => {
            let text = @common.xml_collect_text(doc, sub)
            if !text.is_empty() {
              runs.push({
                text,
                bold: st.bold,
                italic: st.italic,
                underline: st.underline,
                strike: st.strike,
                size_pt: st.size_pt,
                color: st.color,
                font: None,
              })
            }
          }
          "tbl" => {
            if !runs.is_empty() {
              builder.add_paragraph(runs, align?)
              runs = []
            }
            emit_hwpx_table(
              doc, sub, header, manifest, zip, builder, budget, collector, section_part,
            )
          }
          "pic" => {
            if !runs.is_empty() {
              builder.add_paragraph(runs, align?)
              runs = []
            }
            emit_hwpx_image(
              doc, sub, manifest, zip, builder, budget, collector, section_part,
            )
          }
          "secPr" | "ctrl" => ()
          "header" | "footer" | "footnote" | "endnote" | "equation" =>
            collector.loss(
              "unsupported-object",
              "\{section_part} <\{sub.qualified}>",
              "word/document.xml",
              "HWPX layout object omitted during conversion",
            )
          _ => ()
        }
      }
    }
  }
  if !runs.is_empty() {
    builder.add_paragraph(runs, align?)
  }
}

///|
fn emit_hwpx_image(
  doc : @xml.Document,
  pic : @xml.Node,
  manifest : Map[String, String],
  zip : @common.SafeZip,
  builder : @common.DocxBuilder,
  budget : @common.ImportBudget,
  collector : @common.ImportCollector,
  section_part : String,
) -> Unit raise @failure.Failure {
  let mut bin_ref : String? = None
  for node in doc.nodes() {
    if node.id > pic.id &&
      node.end <= pic.end &&
      node.name == "img" &&
      @common.xml_attr(node, "binaryItemIDRef") is Some(id) {
      bin_ref = Some(id)
      break
    }
  }
  guard bin_ref is Some(id) && manifest.get(id) is Some(path) else {
    collector.loss(
      "missing-resource",
      "\{section_part} <hp:pic>",
      "word/media",
      "HWPX image binaryItemIDRef missing from content.hpf manifest",
    )
    return
  }
  guard zip.read_ci(path) is Some(img_bytes) else {
    collector.loss(
      "missing-resource", path, "word/media", "Referenced HWPX BinData entry missing from archive",
    )
    return
  }
  if !builder.add_image(img_bytes, budget, alt=path, part=path) {
    collector.loss(
      "skipped-resource", path, "word/media", "HWPX image format unsupported, invalid, or exceeds pixel budget",
    )
  }
}

///|
fn emit_hwpx_table(
  doc : @xml.Document,
  tbl : @xml.Node,
  header : HwpxHeader,
  manifest : Map[String, String],
  zip : @common.SafeZip,
  builder : @common.DocxBuilder,
  budget : @common.ImportBudget,
  collector : @common.ImportCollector,
  section_part : String,
) -> Unit raise @failure.Failure {
  let _ = manifest
  let _ = zip
  let rows : Array[@common.DocxTableRow] = []
  for tr in @common.xml_children(doc, tbl.id) {
    if tr.name != "tr" {
      continue
    }
    let cells : Array[@common.DocxTableCell] = []
    for tc in @common.xml_children(doc, tr.id) {
      if tc.name != "tc" {
        continue
      }
      budget.charge_objects(1, part=section_part)
      let mut rspan = 1
      let mut cspan = 1
      if @common.xml_first_child(doc, tc.id, "cellSpan") is Some(sp) {
        rspan = @common.xml_attr(sp, "rowSpan")
          .bind(@common.parse_int_safe)
          .unwrap_or(1)
          .max(1)
        cspan = @common.xml_attr(sp, "colSpan")
          .bind(@common.parse_int_safe)
          .unwrap_or(1)
          .max(1)
      }
      let paras : Array[Array[@common.DocxRun]] = []
      if @common.xml_first_child(doc, tc.id, "subList") is Some(sublist) {
        for pnode in @common.xml_children(doc, sublist.id) {
          if pnode.name == "p" {
            let runs : Array[@common.DocxRun] = []
            for rnode in @common.xml_children(doc, pnode.id) {
              if rnode.name == "run" {
                let st = hwpx_run_style(
                  header,
                  @common.xml_attr(rnode, "charPrIDRef"),
                )
                for tn in @common.xml_children(doc, rnode.id) {
                  if tn.name == "t" {
                    runs.push({
                      text: @common.xml_collect_text(doc, tn),
                      bold: st.bold,
                      italic: st.italic,
                      underline: st.underline,
                      strike: st.strike,
                      size_pt: st.size_pt,
                      color: st.color,
                      font: None,
                    })
                  }
                }
              }
            }
            paras.push(runs)
          }
        }
      }
      if paras.is_empty() {
        paras.push([@common.DocxRun::plain(@common.xml_collect_text(doc, tc))])
      }
      cells.push({
        row_span: rspan,
        col_span: cspan,
        paragraphs: paras,
        fill: None,
      })
    }
    if !cells.is_empty() {
      rows.push({ cells, })
    }
  }
  builder.add_table(rows)
  let _ = collector
}

///|
/// Converts an HWPX package (`Contents/content.hpf`, `header.xml`, `section*.xml`, `BinData/*`) into DOCX.
pub fn import_hwpx(
  bytes : Bytes,
  budget~ : @common.ImportBudget = @common.ImportBudget::default(),
) -> @common.ImportResult raise @failure.Failure {
  let collector = @common.ImportCollector::new()
  let zip = @common.SafeZip::open(bytes, budget)
  defer zip.close()
  guard zip.find_ci("Contents/content.hpf") is Some(hpf_path) else {
    @failure.reject(
      "malformed-package", "HWPX archive missing Contents/content.hpf",
    )
  }
  let hpf_doc = zip.read_xml(hpf_path)
  if hpf_doc.nodes().is_empty() || hpf_doc.nodes()[0].name != "package" {
    @failure.reject(
      "malformed-package", "Invalid HWPX content.hpf root element",
    )
  }
  let (manifest, spine, title) = parse_hwpx_opf(
    hpf_doc,
    @common.zip_parent_dir(hpf_path),
  )
  let header = match zip.read_xml_ci("Contents/header.xml") {
    Some(hdoc) => parse_hwpx_header(hdoc)
    None => { char_props: Map([]), para_aligns: Map([]), }
  }
  let builder = @common.DocxBuilder::new()
  if title is Some(t) {
    builder.set_title(t)
  }
  let section_paths : Array[String] = []
  for idref in spine {
    if manifest.get(idref) is Some(path) && path.to_lower().contains("section") {
      section_paths.push(path)
    }
  }
  if section_paths.is_empty() {
    for name in zip.names() {
      let lower = name.to_lower()
      if lower.has_prefix("contents/section") && lower.has_suffix(".xml") {
        section_paths.push(name)
      }
    }
    section_paths.sort()
  }
  guard !section_paths.is_empty() else {
    @failure.reject(
      "malformed-package", "HWPX archive contains no section XML parts",
    )
  }
  for sec_path in section_paths {
    guard zip.find_ci(sec_path) is Some(actual_sec) else {
      collector.loss(
        "missing-resource", sec_path, "word/document.xml", "HWPX spine section part missing from archive",
      )
      continue
    }
    let sdoc = zip.read_xml(actual_sec)
    let root = sdoc.nodes()[0]
    for child in @common.xml_children(sdoc, root.id) {
      if child.name == "p" {
        emit_hwpx_para(
          sdoc, child, header, manifest, zip, builder, budget, collector, actual_sec,
        )
      }
    }
  }
  let out = builder.build(budget)
  collector.finish("docx", out)
}
