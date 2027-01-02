///|
/// Isolated on-demand DOCX print & vector PDF export WasmGC foreign library.
/// Combines only `sdk/docx` + `view/docx` + `sdk/output/print` + `sdk/output/vectorpdf`.

///|
priv struct OutputDocxSlot {
  mut session : @sdk_docx.DocxSession?
  mut font_env : @fonts.LayoutFontEnv?
  mut glyph_unicode : Map[UInt64, Map[UInt32, String]]?
  mut font_licenses : ReadOnlyArray[@print.OutputFontLicense]
  mut font_programs : ReadOnlyArray[@vectorpdf.VectorPdfFontProgram]
  mut media_images : ReadOnlyArray[@print.OutputImageAsset]
  outputs : @wire_common.OutputStore
}

///|
let sessions : Map[Int32, OutputDocxSlot] = Map([])

///|
let cancels : @wire_common.CancelRegistry = @wire_common.CancelRegistry::new()

///|
let next_handle : Ref[Int32] = { val: 1, }

///|
#export_name("abi_version")
pub fn abi_version() -> Int32 {
  @wire_common.ABI_VERSION
}

///|
#export_name("abi_new_bytes")
pub fn abi_new_bytes(length : Int32) -> @common.StagingBytes {
  @common.transport_new_bytes(length)
}

///|
#export_name("abi_write_bytes")
pub fn abi_write_bytes(
  target : @common.StagingBytes,
  offset : Int32,
  count : Int32,
) -> Unit {
  @common.transport_write_bytes(target, offset, count)
}

///|
#export_name("abi_read_bytes")
pub fn abi_read_bytes(input : Bytes, offset : Int32, count : Int32) -> Unit {
  @common.transport_read_bytes(input, offset, count)
}

///|
#export_name("abi_byte_length")
pub fn abi_byte_length(input : Bytes) -> Int32 {
  @common.transport_byte_length(input)
}

///|
#export_name("abi_new_inputs")
pub fn abi_new_inputs() -> @wire_common.InputList {
  @common.transport_new_inputs()
}

///|
#export_name("abi_push_bytes")
pub fn abi_push_bytes(
  inputs : @wire_common.InputList,
  staged : @common.StagingBytes,
) -> Unit {
  @common.transport_push_bytes(inputs, staged)
}

///|
#export_name("abi_take_output")
pub fn abi_take_output(handle : Int32, slot : Int32) -> Bytes {
  match sessions.get(handle) {
    Some(s) => s.outputs.take(slot)
    None => Bytes::make(0, b'\x00')
  }
}

///|
#export_name("abi_clear_outputs")
pub fn abi_clear_outputs(handle : Int32) -> Unit {
  match sessions.get(handle) {
    Some(s) => s.outputs.clear()
    None => ()
  }
}

///|
#export_name("abi_cancel_new")
pub fn abi_cancel_new() -> Int32 {
  cancels.create()
}

///|
#export_name("abi_cancel_trigger")
pub fn abi_cancel_trigger(id : Int32, reason : String) -> Int32 {
  cancels.trigger(id, reason)
}

///|
#export_name("abi_cancel_free")
pub fn abi_cancel_free(id : Int32) -> Int32 {
  cancels.free(id)
}

///|
#export_name("output_docx_new")
pub fn output_docx_new() -> Int32 {
  let id = @wire_common.alloc_handle(sessions, next_handle)
  if id <= 0 {
    return -1
  }
  sessions[id] = {
    session: None,
    font_env: None,
    glyph_unicode: None,
    font_licenses: [],
    font_programs: [],
    media_images: [],
    outputs: @wire_common.OutputStore::new(),
  }
  id
}

///|
fn clear_slot(slot : OutputDocxSlot) -> Unit {
  if slot.session is Some(s) {
    s.close()
  }
  slot.session = None
  slot.font_env = None
  slot.glyph_unicode = None
  slot.font_licenses = []
  slot.font_programs = []
  slot.media_images = []
  slot.outputs.clear()
}

///|
#export_name("output_docx_close")
pub fn output_docx_close(handle : Int32) -> Unit {
  match sessions.get(handle) {
    Some(slot) => {
      clear_slot(slot)
      sessions.remove(handle)
    }
    None => ()
  }
}

///|
fn build_docx_pages(
  session : @sdk_docx.DocxSession,
  font_env : @fonts.LayoutFontEnv,
  glyph_unicode : Map[UInt64, Map[UInt32, String]]?,
  images : ReadOnlyArray[@print.OutputImageAsset],
  cancel : @base.CancellationToken,
) -> (
  ReadOnlyArray[@print.PrintPageSource],
  Map[Int32, ReadOnlyArray[@scene.SceneDeltaOp]],
) raise @base.CoreError {
  cancel.check()
  let state = session.document_state()
  let snap = session.extract_layout_snapshot()
  let default_style = @ocommon.default_text_style(font_env.primary_family)
  let layout_doc = @vdocx.DocxLayoutDoc::from_layout_snapshot(
    state,
    snap,
    default_style~,
  )
  let paginated = @vdocx.DocxPaginator::new().paginate_cold(
    layout_doc, font_env,
  )
  let page_spec = @vdocx.DocxPageViewSpec::from_section(
    layout_doc.initial_section,
    page_gap=0.0,
  )
  let doc_version = state.content_rev().value()
  let out : Array[@print.PrintPageSource] = []
  let page_tables : Map[Int32, ReadOnlyArray[@scene.SceneDeltaOp]] = Map([])
  for i in 0..<paginated.page_count() {
    cancel.check()
    let y_off = i.to_double() * page_spec.page_height
    let vp : @scene.ViewportSpec = {
      scroll_x: 0.0,
      scroll_y: y_off,
      width: page_spec.page_width,
      height: page_spec.page_height,
      zoom: 1.0,
      prefetch_margin: 0.0,
    }
    let projector = @vdocx.DocxWindowProjector::new(spec=page_spec)
    let frame = match
      projector.project_full_window(paginated, vp, doc_version~) {
      Ok(f) => f
      Err(msg) => raise @base.UnsupportedConstruct(reason=msg)
    }
    let (raw_nodes, table_ops) = match
      @ocommon.extract_scene_nodes_and_tables(frame) {
      Ok(pair) => pair
      Err(msg) => raise @base.UnsupportedConstruct(reason=msg)
    }
    page_tables[i] = if y_off == 0.0 {
      table_ops
    } else {
      let page_ops : Array[@scene.SceneDeltaOp] = Array(
        capacity=table_ops.length(),
      )
      for op in table_ops {
        match op {
          @scene.UpsertSpatial(spatial_id=1U, ..) => ()
          _ => page_ops.push(op)
        }
      }
      ReadOnlyArray::from_array(page_ops)
    }
    let scene_nodes = if y_off == 0.0 {
      raw_nodes
    } else {
      let mut max_id = 0UL
      let mut min_z = 0
      let mut max_z = 0
      for j in 0..<raw_nodes.length() {
        let node = raw_nodes[j]
        if node.id > max_id {
          max_id = node.id
        }
        if j == 0 || node.z_order < min_z {
          min_z = node.z_order
        }
        if j == 0 || node.z_order > max_z {
          max_z = node.z_order
        }
      }
      let open_z = if min_z > -2147483648 { min_z - 1 } else { min_z }
      let close_z = if max_z < 2147483647 { max_z + 1 } else { max_z }
      let page_bounds : @scene.Rect = {
        x: 0.0,
        y: 0.0,
        w: page_spec.page_width,
        h: page_spec.page_height,
      }
      let shifted : Array[@scene.DrawNode] = Array(
        capacity=raw_nodes.length() + 2,
      )
      shifted.push({
        id: max_id + 1UL,
        region_id: 0UL,
        spatial_id: 0U,
        clip_id: 0U,
        style_id: 0U,
        z_order: open_z,
        bounds: page_bounds,
        resource_refs: [],
        op: @scene.Transform(matrix=@scene.Mat2D::translate(0.0, -y_off)),
      })
      for node in raw_nodes {
        shifted.push(
          if node.spatial_id == 1U {
            { ..node, spatial_id: 0U, }
          } else {
            node
          },
        )
      }
      shifted.push({
        id: max_id + 2UL,
        region_id: 0UL,
        spatial_id: 0U,
        clip_id: 0U,
        style_id: 0U,
        z_order: close_z,
        bounds: page_bounds,
        resource_refs: [],
        op: @scene.Restore,
      })
      ReadOnlyArray::from_array(shifted)
    }
    out.push({
      page_index: i,
      source_width_pt: page_spec.page_width,
      source_height_pt: page_spec.page_height,
      scene_nodes,
      font_glyph_unicode: glyph_unicode,
      images,
    })
  }
  (ReadOnlyArray::from_array(out), page_tables)
}

///|
#export_name("output_docx_call")
pub fn output_docx_call(
  handle : Int32,
  request_json : String,
  inputs : @wire_common.InputList,
) -> String {
  guard sessions.get(handle) is Some(slot) else {
    return @wire_common.err_json(
      ClosedSession,
      "unknown output-docx handle: \{handle}",
    )
  }
  let (cmd, obj) = match @wire_common.parse_command_request(request_json) {
    Ok(pair) => pair
    Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
  }
  if cmd == @wire_common.CMD_OUTPUT_DOCX_OPEN {
    let bytes = match @wire_common.opt_input_bytes(inputs, obj, "bytesSlot") {
      Ok(b) => b
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let doc_id = match @wire_common.opt_uint64(obj, "docId") {
      Ok(Some(v)) => v
      Ok(None) => 1UL
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let source_version = match @wire_common.opt_uint64(obj, "sourceVersion") {
      Ok(Some(v)) => v
      Ok(None) => 1UL
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let parsed_fonts = match @ocommon.parse_output_font_env(obj, inputs) {
      Ok(p) => p
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let explicit_licenses = match
      @ocommon.parse_font_licenses(obj, "fontLicenses") {
      Ok(l) => l
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let licenses = @print.merge_font_licenses(
      parsed_fonts.derived_licenses,
      explicit_licenses,
    )
    let font_programs : Array[@vectorpdf.VectorPdfFontProgram] = []
    for entry in parsed_fonts.sfnt_entries {
      font_programs.push({
        face_id: entry.0,
        sfnt_bytes: entry.1,
        face_index: entry.2,
      })
    }
    let cancel = match @wire_common.opt_cancel(cancels, obj) {
      Ok(c) => c
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let session = @sdk_docx.DocxSession::open_bytes(
      bytes,
      source_version~,
      doc_id=@base.DocumentId::new(doc_id),
      cancel~,
    ) catch {
      err => return @wire_common.core_error_json(err)
    }
    let media_images = @ocommon.extract_zip_png_media(
      bytes, "word/media/", cancel,
    ) catch {
      err => {
        session.close()
        return @wire_common.core_error_json(err)
      }
    }
    clear_slot(slot)
    slot.session = Some(session)
    slot.font_env = Some(parsed_fonts.font_env)
    slot.glyph_unicode = parsed_fonts.glyph_unicode
    slot.font_licenses = licenses
    slot.font_programs = ReadOnlyArray::from_array(font_programs)
    slot.media_images = media_images
    let count = session.paragraph_count() catch {
      err => return @wire_common.core_error_json(err)
    }
    return @wire_common.ok_json(
      Json::object({
        "format": Json::string("docx"),
        "paragraphCount": @wire_common.i32_json(count),
      }),
    )
  }
  if cmd == @wire_common.CMD_OUTPUT_DOCX_CLOSE {
    clear_slot(slot)
    return @wire_common.ok_empty_json()
  }
  guard slot.session is Some(session) && slot.font_env is Some(font_env) else {
    return @wire_common.err_json(ClosedSession, "output-docx session is closed")
  }
  if cmd == @wire_common.CMD_OUTPUT_DOCX_EXPORT_PRINT_JOB {
    let config = match @ocommon.parse_print_config(obj, slot.font_licenses) {
      Ok(c) => c
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let (extra_images, _) = match @ocommon.parse_image_assets(obj, inputs) {
      Ok(pair) => pair
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let images = @ocommon.merge_image_assets(slot.media_images, extra_images)
    let cancel = match @wire_common.opt_cancel(cancels, obj) {
      Ok(c) => c
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let (pages, page_tables) = build_docx_pages(
      session,
      font_env,
      slot.glyph_unicode,
      images,
      cancel,
    ) catch {
      err => return @wire_common.core_error_json(err)
    }
    let job = @print.prepare_print_job(pages, config, Some(font_env), cancel~) catch {
      err => return @wire_common.core_error_json(err)
    }
    return @ocommon.build_print_job_response(slot.outputs, job, page_tables~)
  }
  if cmd == @wire_common.CMD_OUTPUT_DOCX_EXPORT_VECTOR_PDF {
    let config = match @ocommon.parse_print_config(obj, slot.font_licenses) {
      Ok(c) => c
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let options = match
      @ocommon.parse_vector_pdf_options(obj, slot.font_licenses) {
      Ok(o) => o
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let (extra_images, _) = match @ocommon.parse_image_assets(obj, inputs) {
      Ok(pair) => pair
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let images = @ocommon.merge_image_assets(slot.media_images, extra_images)
    let cancel = match @wire_common.opt_cancel(cancels, obj) {
      Ok(c) => c
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let (pages, _) = build_docx_pages(
      session,
      font_env,
      slot.glyph_unicode,
      images,
      cancel,
    ) catch {
      err => return @wire_common.core_error_json(err)
    }
    let job = @print.prepare_print_job(pages, config, Some(font_env), cancel~) catch {
      err => return @wire_common.core_error_json(err)
    }
    let res = @vectorpdf.export_print_job_to_vector_pdf(
      job,
      options~,
      font_env=Some(font_env),
      font_programs=slot.font_programs,
      cancel~,
    ) catch {
      err => return @wire_common.core_error_json(err)
    }
    return @ocommon.build_vector_pdf_response(slot.outputs, res)
  }
  @wire_common.err_json(InvalidTarget, "unknown output-docx command: \{cmd}")
}
