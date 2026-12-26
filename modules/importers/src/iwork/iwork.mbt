///|
const MaxPreviewPdfBytes : Int64 = 16_777_216L

///|
fn is_valid_pdf_bytes(bytes : Bytes) -> Bool {
  bytes.length() >= 8 && bytes[:5] == b"%PDF-"
}

///|
fn find_preview_pdf(
  zip : @common.SafeZip,
  budget : @common.ImportBudget,
) -> Bytes? raise @failure.Failure {
  let candidates = ["QuickLook/Preview.pdf", "preview.pdf"]
  for name in candidates {
    if zip.find_ci(name) is Some(actual) {
      let raw = zip.read(actual)
      let limit = budget.entry_bytes.min(MaxPreviewPdfBytes)
      if raw.length().to_int64() <= limit && is_valid_pdf_bytes(raw) {
        return Some(raw)
      }
    }
  }
  // Also tolerate single top-level bundle directory prefix (e.g. Doc.pages/QuickLook/Preview.pdf).
  for name in zip.names() {
    let lower = name.to_lower()
    if lower.has_suffix("/quicklook/preview.pdf") ||
      lower.has_suffix("/preview.pdf") {
      let raw = zip.read(name)
      let limit = budget.entry_bytes.min(MaxPreviewPdfBytes)
      if raw.length().to_int64() <= limit && is_valid_pdf_bytes(raw) {
        return Some(raw)
      }
    }
  }
  None
}

///|
priv struct IwaBundle {
  objects : Map[UInt64, IwaObject]
  order : Array[UInt64]
  data_files : Map[UInt64, String]
  media_bytes : Map[String, Bytes]
}

///|
fn load_iwa_bundle(
  zip : @common.SafeZip,
  kind : String,
  budget : @common.ImportBudget,
) -> IwaBundle raise @failure.Failure {
  let objects : Map[UInt64, IwaObject] = Map([])
  let order : Array[UInt64] = []
  let data_files : Map[UInt64, String] = Map([])
  let media_bytes : Map[String, Bytes] = Map([])
  let mut loaded_iwa = false
  for name in zip.names() {
    let lower = name.to_lower()
    if lower.has_suffix(".iwa") {
      loaded_iwa = true
      let raw = zip.read(name)
      parse_iwa_stream(raw, budget, name, objects, order)
    } else if lower.contains("data/") && !name.has_suffix("/") {
      let leaf = match name.rev_find("/") {
        Some(idx) => name[idx + 1:].to_owned()
        None => name
      }
      if lower.has_suffix(".png") ||
        lower.has_suffix(".jpg") ||
        lower.has_suffix(".jpeg") {
        let bytes = zip.read(name)
        media_bytes[leaf.to_lower()] = bytes
      }
    }
  }
  if !loaded_iwa {
    // Some iWork versions pack Index/*.iwa inside a nested Index.zip.
    for name in zip.names() {
      let lower = name.to_lower()
      if lower == "index.zip" || lower.has_suffix("/index.zip") {
        let inner_bytes = zip.read(name)
        let inner = @common.SafeZip::open(inner_bytes, budget)
        defer inner.close()
        for iname in inner.names() {
          if iname.to_lower().has_suffix(".iwa") {
            let raw = inner.read(iname)
            parse_iwa_stream(raw, budget, "\{name}::\{iname}", objects, order)
          }
        }
      }
    }
  }
  // Extract TSP.PackageMetadata (11006) data identifier -> Data/* filename map.
  for id in order {
    guard objects.get(id) is Some(obj) && obj.msg_type == 11006 else {
      continue
    }
    let fields = parse_proto_fields(obj.payload[:], 0, budget, "Metadata.iwa")
    for dm_bytes in proto_all_bytes(fields, 3) {
      let dm = parse_proto_fields(dm_bytes[:], 1, budget, "Metadata.iwa")
      if proto_first_varint(dm, 1) is Some(did) {
        let fname = match proto_first_string(dm, 5) {
          Some(s) if !s.is_empty() => s
          _ => proto_first_string(dm, 4).unwrap_or("")
        }
        if !fname.is_empty() {
          let leaf = match fname.rev_find("/") {
            Some(idx) => fname[idx + 1:].to_owned()
            None => fname
          }
          data_files[did] = leaf.to_lower()
        }
      }
    }
  }
  // Validate reference graph starting from all root objects for cycles/depth.
  let visited : Set[UInt64] = Set([])
  for id in order {
    let visiting : Set[UInt64] = Set([])
    validate_ref_graph(id, objects, visiting, visited, 0, kind, budget)
  }
  { objects, order, data_files, media_bytes, }
}

///|
fn resolve_iwa_media(bundle : IwaBundle, data_id : UInt64) -> Bytes? {
  guard bundle.data_files.get(data_id) is Some(leaf) else { return None }
  bundle.media_bytes.get(leaf)
}

///|
fn extract_image_data_id(
  obj : IwaObject,
  budget : @common.ImportBudget,
) -> UInt64? raise @failure.Failure {
  let fields = parse_proto_fields(obj.payload[:], 0, budget, "image")
  // TSD.ImageArchive (3005): field 2 = TSP.DataReference { field 1 = identifier }
  proto_first_ref(fields, 2, 1, budget, "image")
}

///|
fn extract_storage_texts(
  obj : IwaObject,
  budget : @common.ImportBudget,
) -> Array[String] raise @failure.Failure {
  let fields = parse_proto_fields(obj.payload[:], 0, budget, "storage")
  proto_all_strings(fields, 3)
}

///|
fn build_pages_docx(
  bundle : IwaBundle,
  budget : @common.ImportBudget,
  collector : @common.ImportCollector,
) -> Bytes? raise @failure.Failure {
  let builder = @common.DocxBuilder::new()
  let mut emitted = false
  let emitted_storages : Set[UInt64] = Set([])
  fn emit_storage(sid : UInt64) -> Unit raise @failure.Failure {
    if emitted_storages.contains(sid) {
      return
    }
    guard bundle.objects.get(sid) is Some(sobj) && sobj.msg_type == 2001 else {
      return
    }
    emitted_storages.insert(sid)
    for chunk in extract_storage_texts(sobj, budget) {
      for line in chunk.split("\n") {
        let s = line.to_owned()
        if !s.is_empty() {
          budget.charge_objects(1, part="pages-p")
          builder.add_paragraph([@common.DocxRun::plain(s)])
          emitted = true
        }
      }
    }
  }
  // Prefer TP.DocumentArchive (10000) body_storage (field 2) and drawables (field 4).
  for id in bundle.order {
    guard bundle.objects.get(id) is Some(obj) else { continue }
    if obj.msg_type == 10000 {
      let fields = parse_proto_fields(obj.payload[:], 0, budget, "pages-doc")
      if proto_first_ref(fields, 2, 1, budget, "pages-doc") is Some(body_id) {
        emit_storage(body_id)
      }
      for dref in proto_all_refs(fields, 4, 1, budget, "pages-doc") {
        if bundle.objects.get(dref) is Some(dobj) {
          if dobj.msg_type == 2011 {
            let df = parse_proto_fields(
              dobj.payload[:],
              0,
              budget,
              "pages-shape",
            )
            if proto_first_ref(df, 2, 1, budget, "pages-shape") is Some(sid) {
              emit_storage(sid)
            }
          } else if dobj.msg_type == 3005 {
            if extract_image_data_id(dobj, budget) is Some(did) &&
              resolve_iwa_media(bundle, did) is Some(img) {
              if builder.add_image(img, budget, alt="Pages Image", part="Data") {
                emitted = true
              } else {
                collector.loss(
                  "image-skipped",
                  "Data/id=\{did}",
                  "word/media",
                  "Pages image was unsupported or exceeded pixel budget",
                )
              }
            }
          }
        }
      }
    }
  }
  // Also emit remaining standalone TSWP.StorageArchive (2001) & TSD.ImageArchive (3005).
  for id in bundle.order {
    guard bundle.objects.get(id) is Some(obj) else { continue }
    if obj.msg_type == 2001 {
      emit_storage(id)
    } else if obj.msg_type == 3005 {
      if extract_image_data_id(obj, budget) is Some(did) &&
        resolve_iwa_media(bundle, did) is Some(img) {
        if builder.add_image(img, budget, alt="Pages Image", part="Data") {
          emitted = true
        }
      }
    }
  }
  if !emitted {
    return None
  }
  collector.loss(
    "iwork-layout-simplified",
    "Index/*.iwa",
    "word/document.xml",
    "Pages advanced typography, headers/footers, and vector styles were simplified",
    severity="info",
  )
  Some(builder.build(budget))
}

///|
fn parse_tst_table_model(
  obj : IwaObject,
  sheet : @common.XlsxSheetBuilder,
  budget : @common.ImportBudget,
) -> Bool raise @failure.Failure {
  let fields = parse_proto_fields(obj.payload[:], 0, budget, "numbers-table")
  let mut emitted = false
  // TST.TableModelArchive (6001): repeated cell message on field 10:
  //   field 1 = row (varint), field 2 = col (varint),
  //   field 3 = string value, field 4 = double (fixed64), field 5 = bool (varint)
  for cell_bytes in proto_all_bytes(fields, 10) {
    let cf = parse_proto_fields(cell_bytes[:], 1, budget, "numbers-cell")
    let row = proto_first_varint(cf, 1).unwrap_or(0UL).to_int()
    let col = proto_first_varint(cf, 2).unwrap_or(0UL).to_int()
    budget.charge_objects(1, part="numbers-cell")
    if proto_first_string(cf, 3) is Some(text) {
      sheet.set_cell(row, col, Text(text))
      emitted = true
    } else {
      let mut found_num = false
      for f in cf {
        if f.number == 4 && f.value is Fixed64(bits) {
          sheet.set_cell(row, col, Number(bits.reinterpret_as_double()))
          emitted = true
          found_num = true
          break
        }
      }
      if !found_num {
        if proto_first_varint(cf, 5) is Some(bv) {
          sheet.set_cell(row, col, Bool(bv != 0UL))
          emitted = true
        }
      }
    }
  }
  emitted
}

///|
fn build_numbers_xlsx(
  bundle : IwaBundle,
  budget : @common.ImportBudget,
  collector : @common.ImportCollector,
) -> Bytes? raise @failure.Failure {
  let builder = @common.XlsxBuilder::new()
  let mut emitted = false
  let mapped_tables : Set[UInt64] = Set([])
  // TN.SheetArchive (2): field 1 = sheet name, field 2 = repeated TSP.Reference drawable (TST.TableInfoArchive 6000)
  for id in bundle.order {
    guard bundle.objects.get(id) is Some(obj) && obj.msg_type == 2 else {
      continue
    }
    let sf = parse_proto_fields(obj.payload[:], 0, budget, "numbers-sheet")
    let sheet_name = proto_first_string(sf, 1).unwrap_or("Sheet")
    let table_refs = proto_all_refs(sf, 2, 1, budget, "numbers-sheet")
    for tidx = 0; tidx < table_refs.length(); tidx = tidx + 1 {
      let tref = table_refs[tidx]
      guard bundle.objects.get(tref) is Some(tobj) else { continue }
      let (tname, model_opt) = if tobj.msg_type == 6000 {
        let tf = parse_proto_fields(tobj.payload[:], 0, budget, "numbers-tinfo")
        let nm = proto_first_string(tf, 1).unwrap_or("Table \{tidx + 1}")
        let mref = proto_first_ref(tf, 2, 1, budget, "numbers-tinfo")
        (nm, mref.bind(mid => bundle.objects.get(mid)))
      } else if tobj.msg_type == 6001 {
        let tf = parse_proto_fields(
          tobj.payload[:],
          0,
          budget,
          "numbers-tmodel",
        )
        (proto_first_string(tf, 1).unwrap_or("Table \{tidx + 1}"), Some(tobj))
      } else {
        continue
      }
      guard model_opt is Some(mobj) && mobj.msg_type == 6001 else { continue }
      mapped_tables.insert(mobj.id)
      let ws_name = if table_refs.length() > 1 {
        "\{sheet_name} - \{tname}"
      } else {
        sheet_name
      }
      let ws = builder.add_sheet(ws_name)
      collector.info(
        "numbers-table-mapped",
        "sheet=\{sheet_name}/table=\{tname}",
        "Mapped Numbers table '\{tname}' on sheet '\{sheet_name}' to worksheet '\{ws.name}'",
      )
      if parse_tst_table_model(mobj, ws, budget) {
        emitted = true
      }
    }
  }
  // Fallback for standalone TST.TableModelArchive (6001) objects.
  for id in bundle.order {
    if mapped_tables.contains(id) {
      continue
    }
    guard bundle.objects.get(id) is Some(obj) && obj.msg_type == 6001 else {
      continue
    }
    let tf = parse_proto_fields(obj.payload[:], 0, budget, "numbers-tmodel")
    let tname = proto_first_string(tf, 1).unwrap_or("Table")
    let ws = builder.add_sheet(tname)
    collector.info(
      "numbers-table-mapped",
      "table=\{tname}",
      "Mapped Numbers table '\{tname}' to worksheet '\{ws.name}'",
    )
    if parse_tst_table_model(obj, ws, budget) {
      emitted = true
    }
  }
  if !emitted {
    return None
  }
  collector.loss(
    "numbers-formulas-simplified",
    "Index/*.iwa",
    "xl/worksheets",
    "Numbers formulas, charts, and styling outside cached cell values were simplified",
    severity="info",
  )
  Some(builder.build(budget))
}

///|
fn build_keynote_pptx(
  bundle : IwaBundle,
  budget : @common.ImportBudget,
  collector : @common.ImportCollector,
) -> Bytes? raise @failure.Failure {
  let builder = @common.PptxBuilder::new()
  let mut emitted = false
  fn emit_slide(
    slide_obj : IwaObject,
    idx : Int32,
  ) -> Unit raise @failure.Failure {
    let slide = builder.add_slide(name="Slide \{idx + 1}")
    let sf = parse_proto_fields(
      slide_obj.payload[:],
      0,
      budget,
      "keynote-slide",
    )
    let mut y = 600000L
    // KN.SlideArchive (5): field 2 = repeated TSP.Reference drawables (2011 Shape / 3005 Image),
    // field 3 = title storage ref, field 4 = body storage ref
    for ref_field in [3, 4] {
      if proto_first_ref(sf, ref_field, 1, budget, "keynote-slide") is Some(sid) &&
        bundle.objects.get(sid) is Some(sobj) &&
        sobj.msg_type == 2001 {
        let lines = extract_storage_texts(sobj, budget)
        if !lines.is_empty() {
          budget.charge_objects(1, part="keynote-text")
          slide.add_text_shape(
            457200L,
            y,
            8229600L,
            1000000L,
            lines.join("\n"),
            font_size_pt=if ref_field == 3 { 28.0 } else { 18.0 },
            bold=ref_field == 3,
          )
          y += 1200000L
          emitted = true
        }
      }
    }
    for dref in proto_all_refs(sf, 2, 1, budget, "keynote-slide") {
      guard bundle.objects.get(dref) is Some(dobj) else { continue }
      if dobj.msg_type == 2011 {
        let df = parse_proto_fields(dobj.payload[:], 0, budget, "keynote-shape")
        if proto_first_ref(df, 2, 1, budget, "keynote-shape") is Some(sid) &&
          bundle.objects.get(sid) is Some(sobj) &&
          sobj.msg_type == 2001 {
          let lines = extract_storage_texts(sobj, budget)
          if !lines.is_empty() {
            budget.charge_objects(1, part="keynote-shape")
            slide.add_text_shape(
              457200L,
              y,
              8229600L,
              900000L,
              lines.join("\n"),
            )
            y += 1050000L
            emitted = true
          }
        }
      } else if dobj.msg_type == 3005 {
        if extract_image_data_id(dobj, budget) is Some(did) &&
          resolve_iwa_media(bundle, did) is Some(img) {
          if slide.add_image(
              img,
              budget,
              457200L,
              y,
              3200000L,
              2400000L,
              part="Data",
            ) {
            y += 2500000L
            emitted = true
          } else {
            collector.loss(
              "image-skipped",
              "Data/id=\{did}",
              "ppt/media",
              "Keynote image was unsupported or exceeded pixel budget",
            )
          }
        }
      }
    }
  }
  let slide_ids : Array[UInt64] = []
  // Follow KN.ShowArchive (2) slide_tree (field 1) -> KN.SlideNodeArchive (4) -> slide (field 1)
  for id in bundle.order {
    guard bundle.objects.get(id) is Some(obj) && obj.msg_type == 2 else {
      continue
    }
    let show_f = parse_proto_fields(obj.payload[:], 0, budget, "keynote-show")
    for nref in proto_all_refs(show_f, 1, 1, budget, "keynote-show") {
      if bundle.objects.get(nref) is Some(nobj) {
        if nobj.msg_type == 4 {
          let nf = parse_proto_fields(
            nobj.payload[:],
            0,
            budget,
            "keynote-node",
          )
          if proto_first_ref(nf, 1, 1, budget, "keynote-node") is Some(sref) {
            slide_ids.push(sref)
          }
        } else if nobj.msg_type == 5 {
          slide_ids.push(nref)
        }
      }
    }
  }
  if slide_ids.is_empty() {
    for id in bundle.order {
      if bundle.objects.get(id) is Some(obj) && obj.msg_type == 5 {
        slide_ids.push(id)
      }
    }
  }
  for idx = 0; idx < slide_ids.length(); idx = idx + 1 {
    if bundle.objects.get(slide_ids[idx]) is Some(sobj) && sobj.msg_type == 5 {
      emit_slide(sobj, idx)
    }
  }
  if !emitted {
    return None
  }
  collector.loss(
    "keynote-animations-simplified",
    "Index/*.iwa",
    "ppt/slides",
    "Keynote transitions, builds, and master styling were simplified",
    severity="info",
  )
  Some(builder.build(budget))
}

///|
fn detect_iwork_kind(zip : @common.SafeZip) -> String raise @failure.Failure {
  for name in zip.names() {
    let lower = name.to_lower()
    if lower.contains(".pages/") || lower.has_suffix("pages.iwa") {
      return "pages"
    }
    if lower.contains(".numbers/") || lower.has_suffix("numbers.iwa") {
      return "numbers"
    }
    if lower.contains(".key/") ||
      lower.contains(".keynote/") ||
      lower.has_suffix("keynote.iwa") {
      return "keynote"
    }
  }
  @failure.reject(
    "unsupported-format", "Could not determine iWork format (pages/numbers/keynote)",
  )
}

///|
fn import_iwork_kind(
  bytes : Bytes,
  kind : String,
  prefer_preview : Bool,
  budget : @common.ImportBudget,
) -> @common.ImportResult raise @failure.Failure {
  let zip = @common.SafeZip::open(bytes, budget)
  defer zip.close()
  let collector = @common.ImportCollector::new()
  let preview_pdf = find_preview_pdf(zip, budget)
  if prefer_preview {
    guard preview_pdf is Some(pdf) else {
      @failure.reject(
        "missing-part", "Requested iWork preview-only mode, but no valid QuickLook/Preview.pdf was found",
      )
    }
    collector.info(
      "iwork-preview-only", "QuickLook/Preview.pdf", "Returning embedded PDF preview as read-only preview (not editable)",
    )
    return collector.finish(
      "pdf",
      pdf,
      preview_only=true,
      preview_pdf_bytes=pdf,
    )
  }
  let bundle_res : Result[IwaBundle, @failure.Failure] = Ok(
    load_iwa_bundle(zip, kind, budget),
  ) catch {
    err => Err(err)
  }
  match bundle_res {
    Err(err) =>
      // Propagate corruption/limit/cycle errors explicitly instead of silently masking as preview.
      raise err
    Ok(bundle) => {
      let target_and_pkg : (String, Bytes?) = match kind {
        "pages" => ("docx", build_pages_docx(bundle, budget, collector))
        "numbers" => ("xlsx", build_numbers_xlsx(bundle, budget, collector))
        "keynote" | "key" =>
          ("pptx", build_keynote_pptx(bundle, budget, collector))
        _ =>
          @failure.reject(
            "unsupported-format",
            "Unsupported iWork format: \{kind}",
          )
      }
      match target_and_pkg.1 {
        Some(pkg_bytes) =>
          collector.finish(
            target_and_pkg.0,
            pkg_bytes,
            preview_only=false,
            preview_pdf_bytes?=preview_pdf,
          )
        None =>
          match preview_pdf {
            Some(pdf) => {
              collector.warn(
                "iwork-preview-fallback", "QuickLook/Preview.pdf", "No editable semantic IWA objects found; falling back to embedded PDF preview (not editable)",
              )
              collector.loss(
                "editable-import-unavailable", "Index/*.iwa", "preview.pdf", "Document could not be converted to editable OOXML; only read-only PDF preview is available",
              )
              collector.finish(
                "pdf",
                pdf,
                preview_only=true,
                preview_pdf_bytes=pdf,
              )
            }
            None =>
              @failure.reject(
                "unsupported-package", "iWork archive has neither editable IWA content nor a valid QuickLook/Preview.pdf",
              )
          }
      }
    }
  }
}

///|
/// Imports an Apple Pages archive into DOCX (or read-only PDF preview).
pub fn import_pages(
  bytes : Bytes,
  prefer_preview~ : Bool = false,
  budget~ : @common.ImportBudget = @common.ImportBudget::default(),
) -> @common.ImportResult raise @failure.Failure {
  import_iwork_kind(bytes, "pages", prefer_preview, budget)
}

///|
/// Imports an Apple Numbers archive into XLSX (or read-only PDF preview).
pub fn import_numbers(
  bytes : Bytes,
  prefer_preview~ : Bool = false,
  budget~ : @common.ImportBudget = @common.ImportBudget::default(),
) -> @common.ImportResult raise @failure.Failure {
  import_iwork_kind(bytes, "numbers", prefer_preview, budget)
}

///|
/// Imports an Apple Keynote archive into PPTX (or read-only PDF preview).
pub fn import_keynote(
  bytes : Bytes,
  prefer_preview~ : Bool = false,
  budget~ : @common.ImportBudget = @common.ImportBudget::default(),
) -> @common.ImportResult raise @failure.Failure {
  import_iwork_kind(bytes, "keynote", prefer_preview, budget)
}

///|
/// Dispatches an iWork archive (`pages`, `numbers`, `keynote`) by explicit format or ZIP entry hints.
pub fn import_iwork(
  bytes : Bytes,
  format? : String,
  prefer_preview~ : Bool = false,
  budget~ : @common.ImportBudget = @common.ImportBudget::default(),
) -> @common.ImportResult raise @failure.Failure {
  let kind = match format {
    Some(raw) if !raw.trim(chars=" \t\r\n").is_empty() =>
      raw.trim(chars=" \t\r\n").to_owned().to_lower()
    _ => {
      let zip = @common.SafeZip::open(bytes, budget)
      defer zip.close()
      detect_iwork_kind(zip)
    }
  }
  import_iwork_kind(bytes, kind, prefer_preview, budget)
}
