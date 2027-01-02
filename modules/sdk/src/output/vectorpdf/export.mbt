///|
/// High-level entry points for true vector PDF 1.7 export (`OP-OUT-002`):
/// license validation, cancellation safety, page assembly, and print-job bridging.

///|
fn check_font_export_allowed(
  face_id : UInt64,
  licenses : Map[UInt64, @print.OutputFontLicense],
  licenses_by_family : Map[String, @print.OutputFontLicense],
  font_env : @fonts.LayoutFontEnv?,
  options : VectorPdfOptions,
  has_font_program : Bool,
) -> Unit raise @base.CoreError {
  match licenses.get(face_id) {
    Some(lic) =>
      if !lic.embed_allowed || !lic.print_allowed {
        raise @base.PermissionDenied(
          permission=@base.Permission::ExportResources,
          detail="font_export_not_licensed: \{lic.family} (face_id=\{face_id})",
        )
      }
    None => {
      match font_env {
        Some(env) =>
          match env.get_face(face_id) {
            Some(face) => {
              let key = @fonts.normalize_family_name(face.family)
              match licenses_by_family.get(key) {
                Some(lic) => {
                  if !lic.embed_allowed || !lic.print_allowed {
                    raise @base.PermissionDenied(
                      permission=@base.Permission::ExportResources,
                      detail="font_export_not_licensed: \{face.family} (face_id=\{face_id})",
                    )
                  }
                  return
                }
                None => ()
              }
            }
            None => ()
          }
        None => ()
      }
      if options.require_explicit_font_license ||
        (options.embed_font_requested && has_font_program) {
        raise @base.PermissionDenied(
          permission=@base.Permission::ExportResources,
          detail="font_export_not_licensed: missing license metadata for face_id=\{face_id}",
        )
      }
    }
  }
}

///|
fn validate_page_input(
  page : VectorPdfPageInput,
  page_idx : Int32,
  licenses : Map[UInt64, @print.OutputFontLicense],
  licenses_by_family : Map[String, @print.OutputFontLicense],
  font_env : @fonts.LayoutFontEnv?,
  options : VectorPdfOptions,
  prog_by_face : Map[UInt64, VectorPdfFontProgram],
  referenced_faces : Map[UInt64, Bool],
) -> Unit raise @base.CoreError {
  if !@scene.is_finite_double(page.page_width_pt) ||
    !@scene.is_finite_double(page.page_height_pt) ||
    page.page_width_pt <= 0.0 ||
    page.page_height_pt <= 0.0 {
    raise @base.InvalidTarget(
      reason="page \{page_idx} dimensions must be finite and > 0, got \{page.page_width_pt}x\{page.page_height_pt}",
    )
  }
  for asset in page.images {
    asset.validate()
  }
  for node in page.scene_nodes {
    if !node.op.is_finite() || !node.bounds.is_finite() {
      raise @base.InvalidTarget(
        reason="page \{page_idx} contains non-finite geometry in node \{node.id}",
      )
    }
    match node.op {
      Glyphs(face_id~, ..) => {
        referenced_faces[face_id] = true
        check_font_export_allowed(
          face_id,
          licenses,
          licenses_by_family,
          font_env,
          options,
          prog_by_face.contains(face_id),
        )
      }
      _ => ()
    }
  }
  for run in page.text_runs {
    if !@scene.is_finite_double(run.font_size) ||
      !@scene.is_finite_double(run.x) ||
      !@scene.is_finite_double(run.y) ||
      run.font_size <= 0.0 {
      raise @base.InvalidTarget(
        reason="page \{page_idx} text run has invalid font_size or coordinates",
      )
    }
    referenced_faces[run.face_id] = true
    check_font_export_allowed(
      run.face_id,
      licenses,
      licenses_by_family,
      font_env,
      options,
      prog_by_face.contains(run.face_id),
    )
  }
}

///|
/// Exports device-independent WOSC pages directly to a `%PDF-1.7` vector document.
///
/// Enforces cancellation on every page and before final serialization, validates
/// `@fonts` export/embedding license flags (including SFNT `OS/2 fsType`, rejecting
/// unauthorized fonts with `@base.PermissionDenied`), embeds licensed TrueType
/// font programs as Type0 `/Identity-H` + `/CIDFontType2` + `/FontFile2` when
/// `embed_font_requested` is true, and emits zero full-page raster fallbacks.
pub fn export_vector_pdf(
  pages : ReadOnlyArray[VectorPdfPageInput],
  options~ : VectorPdfOptions = VectorPdfOptions::default(),
  font_env~ : @fonts.LayoutFontEnv? = None,
  font_programs~ : ReadOnlyArray[VectorPdfFontProgram] = [],
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> VectorPdfResult raise @base.CoreError {
  cancel.check()
  if pages.is_empty() {
    raise @base.InvalidTarget(
      reason="vector PDF export requires at least one page",
    )
  }
  let sfnt_derived : Array[@print.OutputFontLicense] = []
  let prog_by_face : Map[UInt64, VectorPdfFontProgram] = Map([])
  for prog in font_programs {
    let meta = @fonts.inspect_ttc_face(prog.sfnt_bytes[:], prog.face_index)
    let fam = match font_env {
      Some(env) =>
        match env.get_face(prog.face_id) {
          Some(f) => f.family
          None =>
            if meta.family_names.is_empty() {
              "Unknown"
            } else {
              meta.family_names[0]
            }
        }
      None =>
        if meta.family_names.is_empty() {
          "Unknown"
        } else {
          meta.family_names[0]
        }
    }
    sfnt_derived.push(
      @print.OutputFontLicense::from_os2(
        face_id=prog.face_id,
        family=fam,
        os2_version=meta.os2_version,
        fs_type_raw=meta.fs_type_raw,
        is_collection=meta.kind == @fonts.Collection,
      ),
    )
    prog_by_face[prog.face_id] = prog
  }
  let merged_licenses = @print.merge_font_licenses(
    ReadOnlyArray::from_array(sfnt_derived),
    options.font_licenses,
  )
  let license_map : Map[UInt64, @print.OutputFontLicense] = Map([])
  let licenses_by_family : Map[String, @print.OutputFontLicense] = Map([])
  for lic in merged_licenses {
    license_map[lic.face_id] = lic
    let key = @fonts.normalize_family_name(lic.family)
    if !key.is_empty() {
      match licenses_by_family.get(key) {
        Some(existing) => licenses_by_family[key] = existing.intersect(lic)
        None => licenses_by_family[key] = lic
      }
    }
  }
  // Pre-validate every page, image asset, and font license before creating PDF objects.
  let referenced_faces : Map[UInt64, Bool] = Map([])
  for i in 0..<pages.length() {
    cancel.check()
    validate_page_input(
      pages[i],
      i,
      license_map,
      licenses_by_family,
      font_env,
      options,
      prog_by_face,
      referenced_faces,
    )
  }
  let parsed_fonts : Map[UInt64, SfntEmbedFont] = Map([])
  for face_id, _ in referenced_faces {
    match prog_by_face.get(face_id) {
      Some(prog) =>
        if options.embed_font_requested {
          parsed_fonts[face_id] = parse_sfnt_embed_font(
            face_id,
            prog.sfnt_bytes,
            prog.face_index,
          )
        } else {
          let needs_cmap = pages.any(p => {
            match p.font_glyph_unicode {
              Some(by_face) => !by_face.contains(face_id)
              None => true
            }
          })
          if needs_cmap {
            match
              (Some(
                parse_sfnt_embed_font(face_id, prog.sfnt_bytes, prog.face_index),
              ) catch {
                _ => None
              }) {
              Some(parsed) => parsed_fonts[face_id] = parsed
              None => ()
            }
          }
        }
      None => ()
    }
  }
  let doc = PdfDocBuilder::new(
    options.compress_streams,
    options.embed_font_requested,
    options.lossy_fallback,
    parsed_fonts,
  )
  let page_ids : Array[Int32] = Array(capacity=pages.length())
  let mut total_path_ops = 0
  let mut total_rect_ops = 0
  let mut total_text_ops = 0
  for page in pages {
    cancel.check()
    let emitter = PageEmitter::new(
      doc,
      font_env,
      page.images,
      page.font_glyph_unicode,
    )
    // Flip page coordinates from WOSC top-left y-down to PDF bottom-left y-up.
    emitter.sb.write_string(
      "q\n1 0 0 -1 0 \{fmt_num(page.page_height_pt)} cm\n",
    )
    for node in page.scene_nodes {
      emitter.emit_node(node)
    }
    for run in page.text_runs {
      emitter.emit_unicode_text(
        run.face_id,
        run.font_size,
        run.x,
        run.y,
        run.text,
        run.color,
      )
    }
    while !emitter.gs_stack.is_empty() {
      emitter.pop_gs()
    }
    emitter.sb.write_string("Q\n")
    total_path_ops += emitter.vector_path_ops
    total_rect_ops += emitter.vector_rect_ops
    total_text_ops += emitter.text_draw_ops
    let content_body = doc.build_stream_obj(
      "",
      ascii_bytes(emitter.sb.to_string()),
    )
    let content_id = doc.add_obj(content_body)
    let res_dict = emitter.build_resources_dict()
    let media_box = "[0 0 \{fmt_num(page.page_width_pt)} \{fmt_num(page.page_height_pt)}]"
    let page_dict = "<< /Type /Page /Parent 2 0 R /MediaBox \{media_box} /Resources \{res_dict} /Contents \{content_id} 0 R >>"
    let page_id = doc.add_obj(ascii_bytes(page_dict))
    page_ids.push(page_id)
  }
  let pdf_bytes = doc.serialize(page_ids, options, cancel)
  {
    pdf_bytes,
    metrics: {
      page_count: pages.length(),
      vector_path_ops: total_path_ops,
      vector_rect_ops: total_rect_ops,
      text_draw_ops: total_text_ops,
      image_xobjects: doc.image_xobjects,
      ext_gstate_count: doc.ext_gstate_count,
      shading_count: doc.shading_count,
      full_page_raster_fallbacks: 0,
      substituted_glyph_count: doc.substituted_glyph_count,
      missing_codepoints: ReadOnlyArray::from_array(doc.missing_codepoints),
    },
  }
}

///|
/// Exports a prepared `PrintJobOutput` directly to a `%PDF-1.7` vector document.
pub fn export_print_job_to_vector_pdf(
  job : @print.PrintJobOutput,
  options~ : VectorPdfOptions = VectorPdfOptions::default(),
  font_env~ : @fonts.LayoutFontEnv? = None,
  font_programs~ : ReadOnlyArray[VectorPdfFontProgram] = [],
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> VectorPdfResult raise @base.CoreError {
  cancel.check()
  let pages : Array[VectorPdfPageInput] = Array(capacity=job.pages.length())
  for p in job.pages {
    pages.push({
      page_width_pt: p.layout.paper_width_pt,
      page_height_pt: p.layout.paper_height_pt,
      scene_nodes: p.scene_nodes,
      text_runs: [],
      font_glyph_unicode: p.font_glyph_unicode,
      images: p.images,
    })
  }
  export_vector_pdf(
    ReadOnlyArray::from_array(pages),
    options~,
    font_env~,
    font_programs~,
    cancel~,
  )
}
