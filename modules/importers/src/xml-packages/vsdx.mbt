///|
fn parse_rels_map(
  zip : @common.SafeZip,
  owner_part : String,
) -> Map[String, String] raise @failure.Failure {
  let map : Map[String, String] = Map([])
  let rels_part = match owner_part.rev_find("/") {
    Some(idx) =>
      owner_part[:idx + 1].to_owned() +
      "_rels/" +
      owner_part[idx + 1:].to_owned() +
      ".rels"
    None => "_rels/" + owner_part + ".rels"
  }
  guard zip.read_xml_ci(rels_part) is Some(doc) else { return map }
  let base_dir = @common.zip_parent_dir(owner_part)
  for node in doc.nodes() {
    if node.name != "Relationship" {
      continue
    }
    if @common.xml_attr(node, "TargetMode").unwrap_or("Internal") == "External" {
      continue
    }
    guard @common.xml_attr(node, "Id") is Some(id) &&
      @common.xml_attr(node, "Target") is Some(target) else {
      continue
    }
    if @common.resolve_zip_path(base_dir, target) is Some(resolved) {
      map[id] = resolved
    }
  }
  map
}

///|
fn visio_cell_val(
  doc : @xml.Document,
  shape_id : Int32,
  cell_name : String,
) -> String? {
  for child in @common.xml_children(doc, shape_id) {
    if child.name == "Cell" && @common.xml_attr(child, "N") == Some(cell_name) {
      return @common.xml_attr(child, "V")
    }
  }
  None
}

///|
fn visio_sheet_cell(
  doc : @xml.Document,
  page_sheet_id : Int32,
  name : String,
) -> Double? {
  visio_cell_val(doc, page_sheet_id, name).bind(@common.parse_double_safe)
}

///|
fn parse_visio_theme(
  zip : @common.SafeZip,
  builder : @common.PptxBuilder,
) -> Unit raise @failure.Failure {
  guard zip.read_xml_ci("visio/theme/theme1.xml") is Some(doc) else { return }
  let slots = [
    "dk1", "lt1", "dk2", "lt2", "accent1", "accent2", "accent3", "accent4", "accent5",
    "accent6", "hlink", "folHlink",
  ]
  for node in doc.nodes() {
    if slots.contains(node.name) {
      if @common.xml_first_child(doc, node.id, "srgbClr") is Some(clr) {
        if @common.xml_attr(clr, "val") is Some(hex) {
          builder.set_theme_color(node.name, hex)
        }
      }
    }
  }
}

///|
fn parse_visio_layers(
  doc : @xml.Document,
  page_sheet_id : Int32,
) -> Map[String, String] {
  let layers : Map[String, String] = Map([])
  for child in @common.xml_children(doc, page_sheet_id) {
    if child.name == "Section" && @common.xml_attr(child, "N") == Some("Layer") {
      for row in @common.xml_children(doc, child.id) {
        if row.name == "Row" {
          if @common.xml_attr(row, "IX") is Some(ix) {
            for cell in @common.xml_children(doc, row.id) {
              if cell.name == "Cell" &&
                @common.xml_attr(cell, "N") == Some("Name") {
                if @common.xml_attr(cell, "V") is Some(name) {
                  layers[ix] = name
                }
              }
            }
          }
        }
      }
    }
  }
  layers
}

///|
fn inches_to_emu(inches : Double) -> Int64 {
  (inches * 914400.0).round().to_int64()
}

///|
/// Converts a Visio VSDX package into a PPTX presentation preserving page order,
/// page dimensions, layers, 2D shapes, 1D connectors, theme colors, and media.
pub fn import_vsdx(
  bytes : Bytes,
  budget~ : @common.ImportBudget = @common.ImportBudget::default(),
) -> @common.ImportResult raise @failure.Failure {
  let collector = @common.ImportCollector::new()
  let zip = @common.SafeZip::open(bytes, budget)
  defer zip.close()
  guard zip.find_ci("visio/document.xml") is Some(_) else {
    @failure.reject(
      "malformed-package", "VSDX archive missing visio/document.xml",
    )
  }
  let builder = @common.PptxBuilder::new()
  parse_visio_theme(zip, builder)
  guard zip.find_ci("visio/pages/pages.xml") is Some(pages_xml_path) else {
    @failure.reject(
      "malformed-package", "VSDX archive missing visio/pages/pages.xml",
    )
  }
  let pages_doc = zip.read_xml(pages_xml_path)
  let pages_rels = parse_rels_map(zip, pages_xml_path)
  let mut page_count = 0
  let mut set_size = false
  for node in pages_doc.nodes() {
    if node.name != "Page" {
      continue
    }
    page_count += 1
    let page_name = match @common.xml_attr(node, "NameU") {
      Some(v) => v
      None => @common.xml_attr(node, "Name").unwrap_or("Page \{page_count}")
    }
    let mut page_w_in = 11.0
    let mut page_h_in = 8.5
    if @common.xml_first_child(pages_doc, node.id, "PageSheet") is Some(ps) {
      page_w_in = visio_sheet_cell(pages_doc, ps.id, "PageWidth").unwrap_or(
        11.0,
      )
      page_h_in = visio_sheet_cell(pages_doc, ps.id, "PageHeight").unwrap_or(
        8.5,
      )
    }
    if !set_size && page_w_in > 0.0 && page_h_in > 0.0 {
      builder.set_slide_size_emu(
        inches_to_emu(page_w_in),
        inches_to_emu(page_h_in),
      )
      set_size = true
    }
    let rel_id = match @common.xml_first_child(pages_doc, node.id, "Rel") {
      Some(rel) => @common.xml_attr(rel, "id")
      None => None
    }
    let page_part = rel_id.bind(id => pages_rels.get(id))
    let slide = builder.add_slide(name=page_name)
    guard page_part is Some(pp) && zip.find_ci(pp) is Some(actual_page) else {
      collector.loss(
        "missing-resource",
        "page \{page_count} (\{page_name})",
        "ppt/slides/slide\{page_count}.xml",
        "VSDX page XML target missing from archive",
      )
      continue
    }
    let pdoc = zip.read_xml(actual_page)
    let page_media_rels = parse_rels_map(zip, actual_page)
    let mut layers : Map[String, String] = Map([])
    if @common.xml_first_child(pages_doc, node.id, "PageSheet") is Some(ps) {
      layers = parse_visio_layers(pages_doc, ps.id)
    }
    for snode in pdoc.nodes() {
      if snode.name != "Shape" {
        continue
      }
      budget.charge_steps(1, part=actual_page)
      budget.charge_objects(1, part=actual_page)
      let base_name = match @common.xml_attr(snode, "NameU") {
        Some(v) => v
        None => @common.xml_attr(snode, "Name").unwrap_or("Shape")
      }
      let layer_suffix = match visio_cell_val(pdoc, snode.id, "LayerMember") {
        Some(ix) =>
          match layers.get(ix) {
            Some(lname) => " [\{lname}]"
            None => ""
          }
        None => ""
      }
      let shape_name = base_name + layer_suffix
      let begin_x = visio_cell_val(pdoc, snode.id, "BeginX").bind(
        @common.parse_double_safe,
      )
      let begin_y = visio_cell_val(pdoc, snode.id, "BeginY").bind(
        @common.parse_double_safe,
      )
      let end_x = visio_cell_val(pdoc, snode.id, "EndX").bind(
        @common.parse_double_safe,
      )
      let end_y = visio_cell_val(pdoc, snode.id, "EndY").bind(
        @common.parse_double_safe,
      )
      let stroke = visio_cell_val(pdoc, snode.id, "LineColor")
        .bind(@common.normalize_hex_color)
        .unwrap_or("333333")
      // 1D connector detection (BeginX/BeginY/EndX/EndY or OneD/ObjType=2).
      if begin_x is Some(bx) &&
        begin_y is Some(by) &&
        end_x is Some(ex) &&
        end_y is Some(ey) {
        slide.add_connector(
          inches_to_emu(bx),
          inches_to_emu(page_h_in - by),
          inches_to_emu(ex),
          inches_to_emu(page_h_in - ey),
          stroke~,
          name=shape_name,
        )
        continue
      }
      let pin_x = visio_cell_val(pdoc, snode.id, "PinX")
        .bind(@common.parse_double_safe)
        .unwrap_or(1.0)
      let pin_y = visio_cell_val(pdoc, snode.id, "PinY")
        .bind(@common.parse_double_safe)
        .unwrap_or(1.0)
      let width = visio_cell_val(pdoc, snode.id, "Width")
        .bind(@common.parse_double_safe)
        .unwrap_or(1.5)
        .max(0.05)
      let height = visio_cell_val(pdoc, snode.id, "Height")
        .bind(@common.parse_double_safe)
        .unwrap_or(0.75)
        .max(0.05)
      let loc_x = visio_cell_val(pdoc, snode.id, "LocPinX")
        .bind(@common.parse_double_safe)
        .unwrap_or(width / 2.0)
      let loc_y = visio_cell_val(pdoc, snode.id, "LocPinY")
        .bind(@common.parse_double_safe)
        .unwrap_or(height / 2.0)
      // Visio Y originates at bottom-left; OOXML PPTX Y originates at top-left.
      let left_in = (pin_x - loc_x).max(0.0)
      let top_in = (page_h_in - (pin_y - loc_y + height)).max(0.0)
      let x_emu = inches_to_emu(left_in)
      let y_emu = inches_to_emu(top_in)
      let cx_emu = inches_to_emu(width)
      let cy_emu = inches_to_emu(height)
      if @common.xml_first_child(pdoc, snode.id, "ForeignData") is Some(fd) {
        if @common.xml_first_child(pdoc, fd.id, "Rel") is Some(frel) {
          if @common.xml_attr(frel, "id").bind(id => page_media_rels.get(id))
            is Some(media_path) {
            match zip.read_ci(media_path) {
              Some(img_bytes) => {
                if !slide.add_image(
                    img_bytes,
                    budget,
                    x_emu,
                    y_emu,
                    cx_emu,
                    cy_emu,
                    name=shape_name,
                    part=media_path,
                  ) {
                  collector.loss(
                    "skipped-resource", media_path, "ppt/media", "VSDX media image format unsupported, invalid, or exceeds pixel budget",
                  )
                }
                continue
              }
              None =>
                collector.loss(
                  "missing-resource", media_path, "ppt/media", "VSDX media part referenced by shape is missing",
                )
            }
          }
        }
      }
      let fill = visio_cell_val(pdoc, snode.id, "FillForegnd").bind(
        @common.normalize_hex_color,
      )
      let text = match @common.xml_first_child(pdoc, snode.id, "Text") {
        Some(tn) =>
          @common.xml_collect_text(pdoc, tn).trim(chars=" \t\r\n").to_owned()
        None => ""
      }
      slide.add_text_shape(
        x_emu,
        y_emu,
        cx_emu,
        cy_emu,
        text,
        fill?,
        stroke~,
        name=shape_name,
      )
    }
  }
  if page_count == 0 {
    @failure.reject("malformed-package", "VSDX pages.xml defines no pages")
  }
  collector.info(
    "vsdx-layer-mapping", "visio/pages/pages.xml", "Visio layers were encoded into PPTX shape names for traceability",
  )
  let out = builder.build(budget)
  collector.finish("pptx", out)
}
