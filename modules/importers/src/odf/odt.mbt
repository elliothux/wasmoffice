///|
fn merge_odf_style(base : OdfStyle, overlay : OdfStyle) -> OdfStyle {
  {
    parent: None,
    bold: first_opt(overlay.bold, base.bold),
    italic: first_opt(overlay.italic, base.italic),
    underline: first_opt(overlay.underline, base.underline),
    strike: first_opt(overlay.strike, base.strike),
    size_pt: first_opt(overlay.size_pt, base.size_pt),
    color: first_opt(overlay.color, base.color),
    font: first_opt(overlay.font, base.font),
    fill: first_opt(overlay.fill, base.fill),
    align: first_opt(overlay.align, base.align),
    data_style: first_opt(overlay.data_style, base.data_style),
    col_width_pt: first_opt(overlay.col_width_pt, base.col_width_pt),
    row_height_pt: first_opt(overlay.row_height_pt, base.row_height_pt),
  }
}

///|
fn collect_odt_runs(
  doc : @xml.Document,
  node : @xml.Node,
  styles : OdfStyleSheet,
  inherited : OdfStyle,
  runs : Array[@common.DocxRun],
  images : Array[(String, Double?, Double?)],
  zip : @common.SafeZip,
  collector : @common.ImportCollector,
) -> Unit {
  for item in @common.xml_mixed_parts(doc, node) {
    match item {
      (Some(text), _) =>
        runs.push({
          text,
          bold: inherited.bold.unwrap_or(false),
          italic: inherited.italic.unwrap_or(false),
          underline: inherited.underline.unwrap_or(false),
          strike: inherited.strike.unwrap_or(false),
          size_pt: inherited.size_pt,
          color: inherited.color,
          font: inherited.font,
        })
      (_, Some(child)) =>
        match child.name {
          "span" => {
            let st = merge_odf_style(
              inherited,
              styles.resolve(@common.xml_attr(child, "style-name")),
            )
            collect_odt_runs(
              doc, child, styles, st, runs, images, zip, collector,
            )
          }
          "a" => {
            if @common.xml_attr(child, "href") is Some(href) {
              let lower = href.to_lower()
              if lower.has_prefix("javascript:") ||
                lower.has_prefix("vbscript:") {
                collector.loss(
                  "unsafe-uri-stripped", "content.xml <text:a>", "word/document.xml",
                  "Removed unsafe hyperlink scheme in ODT",
                )
              }
            }
            collect_odt_runs(
              doc, child, styles, inherited, runs, images, zip, collector,
            )
          }
          "s" => {
            let count = @common.xml_attr(child, "c")
              .bind(@common.parse_int_safe)
              .unwrap_or(1)
              .max(1)
              .min(256)
            runs.push(@common.DocxRun::plain(" ".repeat(count)))
          }
          "tab" => runs.push(@common.DocxRun::plain("\t"))
          "line-break" => runs.push(@common.DocxRun::plain("\n"))
          "frame" => {
            let w_pt = @common.xml_attr(child, "width").bind(
              @common.parse_length_pt,
            )
            let h_pt = @common.xml_attr(child, "height").bind(
              @common.parse_length_pt,
            )
            if @common.xml_first_child(doc, child.id, "image") is Some(img) {
              if @common.xml_attr(img, "href") is Some(href) {
                images.push((href, w_pt, h_pt))
              }
            } else {
              collector.loss(
                "unsupported-object", "content.xml <draw:frame>", "word/document.xml",
                "Unsupported non-image frame object omitted",
              )
            }
          }
          _ =>
            if child.name == "note" || child.name == "object" {
              collector.loss(
                "unsupported-object",
                "content.xml <\{child.qualified}>",
                "word/document.xml",
                "ODT embedded object or note omitted",
              )
            } else {
              collect_odt_runs(
                doc, child, styles, inherited, runs, images, zip, collector,
              )
            }
        }
      _ => ()
    }
  }
  let _ = zip
}

///|
fn emit_odt_image(
  href : String,
  w_pt : Double?,
  h_pt : Double?,
  zip : @common.SafeZip,
  builder : @common.DocxBuilder,
  budget : @common.ImportBudget,
  collector : @common.ImportCollector,
) -> Unit raise @failure.Failure {
  guard @common.resolve_zip_path("", href) is Some(safe_path) else {
    collector.loss(
      "skipped-resource",
      "content.xml <draw:image href=\"\{href}\">",
      "word/media",
      "Skipped external or unsafe image reference",
    )
    return
  }
  guard zip.read_ci(safe_path) is Some(img_bytes) else {
    collector.loss(
      "missing-resource",
      "content.xml <draw:image href=\"\{href}\">",
      "word/media",
      "Referenced ODT image entry missing from package",
    )
    return
  }
  if !builder.add_image(
      img_bytes,
      budget,
      width_pt?=w_pt,
      height_pt?=h_pt,
      alt=safe_path,
      part=safe_path,
    ) {
    collector.loss(
      "skipped-resource", safe_path, "word/media", "Image format unsupported, invalid, or exceeds pixel budget",
    )
  }
}

///|
fn emit_odt_block(
  doc : @xml.Document,
  node : @xml.Node,
  styles : OdfStyleSheet,
  zip : @common.SafeZip,
  builder : @common.DocxBuilder,
  budget : @common.ImportBudget,
  collector : @common.ImportCollector,
  list_level : Int32?,
  ordered : Bool,
) -> Unit raise @failure.Failure {
  budget.charge_steps(1, part="content.xml")
  match node.name {
    "h" | "p" => {
      budget.charge_objects(1, part="content.xml")
      let st = styles.resolve(@common.xml_attr(node, "style-name"))
      let runs : Array[@common.DocxRun] = []
      let images : Array[(String, Double?, Double?)] = []
      collect_odt_runs(doc, node, styles, st, runs, images, zip, collector)
      let heading = if node.name == "h" {
        Some(
          @common.xml_attr(node, "outline-level")
          .bind(@common.parse_int_safe)
          .unwrap_or(1)
          .max(1)
          .min(9),
        )
      } else {
        None
      }
      if !runs.is_empty() || images.is_empty() {
        builder.add_paragraph(
          runs,
          heading?,
          list_level?,
          ordered~,
          align?=st.align,
        )
      }
      for img in images {
        emit_odt_image(img.0, img.1, img.2, zip, builder, budget, collector)
      }
    }
    "list" => {
      let next_lvl = match list_level {
        Some(l) => l + 1
        None => 0
      }
      let is_ord = @common.xml_attr(node, "style-name")
        .bind(n => styles.list_ordered.get(n))
        .unwrap_or(ordered)
      for item in @common.xml_children(doc, node.id) {
        if item.name == "list-item" || item.name == "list-header" {
          for sub in @common.xml_children(doc, item.id) {
            emit_odt_block(
              doc,
              sub,
              styles,
              zip,
              builder,
              budget,
              collector,
              Some(next_lvl),
              is_ord,
            )
          }
        }
      }
    }
    "table" => {
      let (rows, widths) = convert_odt_table_with_zip(
        doc, node, styles, zip, budget, collector,
      )
      builder.add_table(rows, col_widths_pt=widths)
    }
    "section" =>
      for sub in @common.xml_children(doc, node.id) {
        emit_odt_block(
          doc, sub, styles, zip, builder, budget, collector, list_level, ordered,
        )
      }
    _ =>
      collector.loss(
        "unsupported-object",
        "content.xml <\{node.qualified}>",
        "word/document.xml",
        "Unsupported ODT block element omitted",
      )
  }
}

///|
fn convert_odt_table_with_zip(
  doc : @xml.Document,
  tbl_node : @xml.Node,
  styles : OdfStyleSheet,
  zip : @common.SafeZip,
  budget : @common.ImportBudget,
  collector : @common.ImportCollector,
) -> (Array[@common.DocxTableRow], Array[Double]) raise @failure.Failure {
  let rows : Array[@common.DocxTableRow] = []
  let col_widths : Array[Double] = []
  for child in @common.xml_children(doc, tbl_node.id) {
    if child.name == "table-column" {
      let rep = @common.xml_attr(child, "number-columns-repeated")
        .bind(@common.parse_int_safe)
        .unwrap_or(1)
        .max(1)
        .min(64)
      let st = styles.resolve(@common.xml_attr(child, "style-name"))
      let w = st.col_width_pt.unwrap_or(72.0)
      for _ in 0..<rep {
        col_widths.push(w)
      }
    } else if child.name == "table-row" || child.name == "table-header-rows" {
      let row_nodes = if child.name == "table-header-rows" {
        @common.xml_children(doc, child.id)
      } else {
        [child]
      }
      for rnode in row_nodes {
        if rnode.name != "table-row" {
          continue
        }
        let cells : Array[@common.DocxTableCell] = []
        for cnode in @common.xml_children(doc, rnode.id) {
          if cnode.name == "covered-table-cell" || cnode.name != "table-cell" {
            continue
          }
          budget.charge_objects(1, part="content.xml")
          let rspan = @common.xml_attr(cnode, "number-rows-spanned")
            .bind(@common.parse_int_safe)
            .unwrap_or(1)
            .max(1)
          let cspan = @common.xml_attr(cnode, "number-columns-spanned")
            .bind(@common.parse_int_safe)
            .unwrap_or(1)
            .max(1)
          let rep = @common.xml_attr(cnode, "number-columns-repeated")
            .bind(@common.parse_int_safe)
            .unwrap_or(1)
            .max(1)
            .min(64)
          let st = styles.resolve(@common.xml_attr(cnode, "style-name"))
          let paras : Array[Array[@common.DocxRun]] = []
          for pnode in @common.xml_children(doc, cnode.id) {
            if pnode.name == "p" || pnode.name == "h" {
              let runs : Array[@common.DocxRun] = []
              let pst = merge_odf_style(
                st,
                styles.resolve(@common.xml_attr(pnode, "style-name")),
              )
              let imgs : Array[(String, Double?, Double?)] = []
              collect_odt_runs(
                doc, pnode, styles, pst, runs, imgs, zip, collector,
              )
              if !imgs.is_empty() {
                collector.loss(
                  "table-cell-image", "content.xml <table:table-cell>", "word/document.xml",
                  "Inline image inside ODT table cell was omitted",
                )
              }
              paras.push(runs)
            }
          }
          for _ in 0..<rep {
            cells.push({
              row_span: rspan,
              col_span: cspan,
              paragraphs: paras,
              fill: st.fill,
            })
          }
        }
        if !cells.is_empty() {
          rows.push({ cells, })
        }
      }
    }
  }
  (rows, col_widths)
}

///|
/// Converts an ODT or OTT archive into a valid DOCX package with diagnostics and loss report.
pub fn import_odt(
  bytes : Bytes,
  budget~ : @common.ImportBudget = @common.ImportBudget::default(),
) -> @common.ImportResult raise @failure.Failure {
  let collector = @common.ImportCollector::new()
  let zip = @common.SafeZip::open(bytes, budget)
  defer zip.close()
  let is_template = read_odf_manifest(
    zip, "application/vnd.oasis.opendocument.text", "application/vnd.oasis.opendocument.text-template",
    collector,
  )
  let styles = OdfStyleSheet::new()
  if zip.read_xml_ci("styles.xml") is Some(style_doc) {
    styles.ingest(style_doc, collector, "styles.xml")
  }
  guard zip.read_xml_ci("content.xml") is Some(content_doc) else {
    @failure.reject("malformed-package", "ODT archive missing content.xml")
  }
  styles.ingest(content_doc, collector, "content.xml")
  let builder = @common.DocxBuilder::new()
  let mut found_body = false
  for node in content_doc.nodes() {
    if node.name == "text" &&
      node.parent >= 0 &&
      content_doc.nodes()[node.parent].name == "body" {
      found_body = true
      for child in @common.xml_children(content_doc, node.id) {
        emit_odt_block(
          content_doc,
          child,
          styles,
          zip,
          builder,
          budget,
          collector,
          None,
          false,
        )
      }
      break
    }
  }
  if !found_body {
    @failure.reject(
      "malformed-package", "ODT content.xml missing office:body/office:text",
    )
  }
  if is_template {
    collector.info(
      "template-source", "mimetype", "Imported OTT template; save-as produces a new DOCX document",
    )
  }
  let out = builder.build(budget)
  collector.finish("docx", out, template=is_template)
}
