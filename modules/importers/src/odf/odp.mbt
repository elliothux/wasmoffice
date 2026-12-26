///|
fn extract_odp_frame_text(
  doc : @xml.Document,
  frame : @xml.Node,
) -> (String, Double, Bool, String?) {
  let lines : Array[String] = []
  for child in @common.xml_children(doc, frame.id) {
    if child.name == "p" || child.name == "h" {
      lines.push(@common.xml_collect_text(doc, child))
    } else if child.name == "list" {
      for li in @common.xml_children(doc, child.id) {
        if li.name == "list-item" {
          let item = @common.xml_collect_text(doc, li)
          if !item.is_empty() {
            lines.push("• " + item)
          }
        }
      }
    }
  }
  (lines.join("\n"), 16.0, false, None)
}

///|
fn emit_odp_element(
  doc : @xml.Document,
  node : @xml.Node,
  styles : OdfStyleSheet,
  zip : @common.SafeZip,
  slide : @common.PptxSlideBuilder,
  budget : @common.ImportBudget,
  collector : @common.ImportCollector,
  slide_idx : Int32,
) -> Unit raise @failure.Failure {
  budget.charge_steps(1, part="content.xml")
  let x = @common.xml_attr(node, "x")
    .bind(@common.parse_length_emu)
    .unwrap_or(457200L)
  let y = @common.xml_attr(node, "y")
    .bind(@common.parse_length_emu)
    .unwrap_or(457200L)
  let w = @common.xml_attr(node, "width")
    .bind(@common.parse_length_emu)
    .unwrap_or(3048000L)
  let h = @common.xml_attr(node, "height")
    .bind(@common.parse_length_emu)
    .unwrap_or(1143000L)
  match node.name {
    "frame" =>
      if @common.xml_first_child(doc, node.id, "text-box") is Some(tb) {
        budget.charge_objects(1, part="content.xml")
        let (text, sz, bold, color) = extract_odp_frame_text(doc, tb)
        let st = styles.resolve(@common.xml_attr(node, "style-name"))
        slide.add_text_shape(
          x,
          y,
          w,
          h,
          text,
          font_size_pt=st.size_pt.unwrap_or(sz),
          color?=first_opt(st.color, color),
          bold=st.bold.unwrap_or(bold),
          italic=st.italic.unwrap_or(false),
          fill?=st.fill,
          name=@common.xml_attr(node, "name").unwrap_or("TextBox"),
        )
      } else if @common.xml_first_child(doc, node.id, "image") is Some(img) {
        if @common.xml_attr(img, "href") is Some(href) {
          match @common.resolve_zip_path("", href) {
            Some(safe_path) =>
              match zip.read_ci(safe_path) {
                Some(img_bytes) => {
                  budget.charge_objects(1, part=safe_path)
                  if !slide.add_image(
                      img_bytes,
                      budget,
                      x,
                      y,
                      w,
                      h,
                      name=safe_path,
                      part=safe_path,
                    ) {
                    collector.loss(
                      "skipped-resource",
                      "slide \{slide_idx} <draw:image href=\"\{href}\">",
                      "ppt/media",
                      "Image format unsupported, invalid, or exceeds pixel budget",
                    )
                  }
                }
                None =>
                  collector.loss(
                    "missing-resource",
                    "slide \{slide_idx} <draw:image href=\"\{href}\">",
                    "ppt/media",
                    "Referenced ODP image missing from archive",
                  )
              }
            None =>
              collector.loss(
                "skipped-resource",
                "slide \{slide_idx} <draw:image href=\"\{href}\">",
                "ppt/media",
                "Skipped external or unsafe ODP image reference",
              )
          }
        }
      } else if @common.xml_first_child(doc, node.id, "table") is Some(tbl) {
        budget.charge_objects(1, part="content.xml")
        let rows : Array[Array[String]] = []
        for child in @common.xml_children(doc, tbl.id) {
          if child.name == "table-row" {
            let cells : Array[String] = []
            for c in @common.xml_children(doc, child.id) {
              if c.name == "table-cell" {
                cells.push(@common.xml_collect_text(doc, c))
              }
            }
            if !cells.is_empty() {
              rows.push(cells)
            }
          }
        }
        slide.add_table(
          x,
          y,
          w,
          h,
          rows,
          name=@common.xml_attr(node, "name").unwrap_or("Table"),
        )
      } else {
        collector.loss(
          "unsupported-object",
          "slide \{slide_idx} <draw:frame>",
          "ppt/slides/slide\{slide_idx}.xml",
          "Unsupported ODP frame content omitted",
        )
      }
    "custom-shape" | "rect" | "ellipse" => {
      budget.charge_objects(1, part="content.xml")
      let st = styles.resolve(@common.xml_attr(node, "style-name"))
      let text = @common.xml_collect_text(doc, node)
      let preset = if node.name == "ellipse" { "ellipse" } else { "rect" }
      slide.add_text_shape(
        x,
        y,
        w,
        h,
        text,
        font_size_pt=st.size_pt.unwrap_or(14.0),
        color?=st.color,
        bold=st.bold.unwrap_or(false),
        fill?=st.fill,
        stroke="444444",
        preset~,
        name=@common.xml_attr(node, "name").unwrap_or(node.name),
      )
    }
    "line" => {
      budget.charge_objects(1, part="content.xml")
      let x1 = @common.xml_attr(node, "x1")
        .bind(@common.parse_length_emu)
        .unwrap_or(x)
      let y1 = @common.xml_attr(node, "y1")
        .bind(@common.parse_length_emu)
        .unwrap_or(y)
      let x2 = @common.xml_attr(node, "x2")
        .bind(@common.parse_length_emu)
        .unwrap_or(x + w)
      let y2 = @common.xml_attr(node, "y2")
        .bind(@common.parse_length_emu)
        .unwrap_or(y + h)
      let st = styles.resolve(@common.xml_attr(node, "style-name"))
      slide.add_connector(
        x1,
        y1,
        x2,
        y2,
        stroke=st.color.unwrap_or("333333"),
        name=@common.xml_attr(node, "name").unwrap_or("Line"),
      )
    }
    "notes" => {
      let note_text = @common.xml_collect_text(doc, node)
      if !note_text.trim(chars=" \t\r\n").is_empty() {
        slide.set_notes(note_text)
      }
    }
    "g" =>
      for sub in @common.xml_children(doc, node.id) {
        emit_odp_element(
          doc, sub, styles, zip, slide, budget, collector, slide_idx,
        )
      }
    _ =>
      collector.loss(
        "unsupported-object",
        "slide \{slide_idx} <\{node.qualified}>",
        "ppt/slides/slide\{slide_idx}.xml",
        "Unsupported ODP slide element omitted",
      )
  }
}

///|
/// Converts an ODP or OTP presentation archive into a valid PPTX package.
pub fn import_odp(
  bytes : Bytes,
  budget~ : @common.ImportBudget = @common.ImportBudget::default(),
) -> @common.ImportResult raise @failure.Failure {
  let collector = @common.ImportCollector::new()
  let zip = @common.SafeZip::open(bytes, budget)
  defer zip.close()
  let is_template = read_odf_manifest(
    zip, "application/vnd.oasis.opendocument.presentation", "application/vnd.oasis.opendocument.presentation-template",
    collector,
  )
  let styles = OdfStyleSheet::new()
  if zip.read_xml_ci("styles.xml") is Some(style_doc) {
    styles.ingest(style_doc, collector, "styles.xml")
  }
  guard zip.read_xml_ci("content.xml") is Some(content_doc) else {
    @failure.reject("malformed-package", "ODP archive missing content.xml")
  }
  styles.ingest(content_doc, collector, "content.xml")
  let builder = @common.PptxBuilder::new()
  let mut slide_count = 0
  for node in content_doc.nodes() {
    if node.name == "presentation" &&
      node.parent >= 0 &&
      content_doc.nodes()[node.parent].name == "body" {
      for page in @common.xml_children(content_doc, node.id) {
        if page.name != "page" {
          continue
        }
        slide_count += 1
        let slide_name = @common.xml_attr(page, "name").unwrap_or(
          "Slide \{slide_count}",
        )
        if @common.xml_attr(page, "master-page-name") is Some(mp) {
          collector.loss(
            "master-page-approximated",
            "slide \{slide_count} master:\{mp}",
            "ppt/slideMasters/slideMaster1.xml",
            "ODP master page styling mapped to default PPTX master/theme",
            severity="info",
          )
        }
        let slide = builder.add_slide(name=slide_name)
        for elem in @common.xml_children(content_doc, page.id) {
          emit_odp_element(
            content_doc, elem, styles, zip, slide, budget, collector, slide_count,
          )
        }
      }
      break
    }
  }
  if slide_count == 0 {
    @failure.reject(
      "malformed-package", "ODP content.xml contains no presentation pages",
    )
  }
  if is_template {
    collector.info(
      "template-source", "mimetype", "Imported OTP template; save-as produces a new PPTX presentation",
    )
  }
  let out = builder.build(budget)
  collector.finish("pptx", out, template=is_template)
}
