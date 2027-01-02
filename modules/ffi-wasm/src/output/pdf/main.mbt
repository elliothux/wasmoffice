///|
/// Isolated on-demand PDF print-job WasmGC foreign library.
/// Strictly zero OOXML, Office, document, spreadsheet, or presentation imports.

///|
priv struct OutputPdfSlot {
  mut container : @pdf_reader.PdfContainer?
  mut state : @pdf_model.PdfState?
  mut font_env : @fonts.LayoutFontEnv?
  mut glyph_unicode : Map[UInt64, Map[UInt32, String]]?
  mut font_licenses : ReadOnlyArray[@print.OutputFontLicense]
  outputs : @wire_common.OutputStore
}

///|
let sessions : Map[Int32, OutputPdfSlot] = Map([])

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
#export_name("output_pdf_new")
pub fn output_pdf_new() -> Int32 {
  let id = @wire_common.alloc_handle(sessions, next_handle)
  if id <= 0 {
    return -1
  }
  sessions[id] = {
    container: None,
    state: None,
    font_env: None,
    glyph_unicode: None,
    font_licenses: [],
    outputs: @wire_common.OutputStore::new(),
  }
  id
}

///|
fn clear_slot(slot : OutputPdfSlot) -> Unit {
  if slot.container is Some(c) {
    c.clear_caches()
  }
  slot.container = None
  slot.state = None
  slot.font_env = None
  slot.glyph_unicode = None
  slot.font_licenses = []
  slot.outputs.clear()
}

///|
#export_name("output_pdf_close")
pub fn output_pdf_close(handle : Int32) -> Unit {
  match sessions.get(handle) {
    Some(slot) => {
      clear_slot(slot)
      sessions.remove(handle)
    }
    None => ()
  }
}

///|
fn pdf_error_json(err : @pdf_model.PdfError) -> String {
  let code : @wire_common.ErrorCode = match err {
    @pdf_model.InvalidHeader(..)
    | @pdf_model.InvalidSyntax(..)
    | @pdf_model.InvalidXref(..)
    | @pdf_model.InvalidObject(..)
    | @pdf_model.RedactionResidueDetected(..) => Corruption
    @pdf_model.IoError(..) => IoError
    @pdf_model.UnsupportedFilter(..) | @pdf_model.UnsupportedConstruct(..) =>
      UnsupportedConstruct
    @pdf_model.PermissionDenied(..) => PermissionDenied
    @pdf_model.ClosedSession(..) => ClosedSession
    @pdf_model.InvalidTarget(..) => InvalidTarget
    @pdf_model.VersionMismatch(..) => VersionMismatch
    @pdf_model.StaleSnapshot(..) | @pdf_model.ReplayMismatch(..) =>
      StaleSnapshot
    @pdf_model.BudgetExceeded(..) => ResourceLimit
    @pdf_model.Cancelled(..) => Cancelled
  }
  @wire_common.err_json(code, err.message())
}

///|
fn build_pdf_pages(
  container : @pdf_reader.PdfContainer,
  state : @pdf_model.PdfState,
  font_env : @fonts.LayoutFontEnv,
  glyph_unicode : Map[UInt64, Map[UInt32, String]]?,
  cancel : @base.CancellationToken,
) -> (
  ReadOnlyArray[@print.PrintPageSource],
  Map[Int32, ReadOnlyArray[@scene.SceneDeltaOp]],
) raise @base.CoreError {
  let page_count = state.page_count()
  let projector = @vpdf.PdfPageProjector::new()
  defer projector.close()
  let out : Array[@print.PrintPageSource] = []
  let page_tables : Map[Int32, ReadOnlyArray[@scene.SceneDeltaOp]] = Map([])
  for i in 0..<page_count {
    cancel.check()
    let preview = match
      projector.project_page(
        container,
        state,
        i,
        font_env,
        doc_version=state.source_version().value(),
      ) {
      Ok(r) => r
      Err(msg) => raise @base.UnsupportedConstruct(reason=msg)
    }
    let (scene_nodes, table_ops) = match
      @ocommon.extract_scene_nodes_and_tables(preview.scene_delta) {
      Ok(pair) => pair
      Err(msg) => raise @base.UnsupportedConstruct(reason=msg)
    }
    page_tables[i] = table_ops
    let images : Array[@print.OutputImageAsset] = []
    for img in preview.images {
      images.push({
        img_id: img.img_id,
        img_ver: img.img_ver,
        width: img.width,
        height: img.height,
        rgba_pixels: img.rgba,
      })
    }
    out.push({
      page_index: i,
      source_width_pt: preview.page_width,
      source_height_pt: preview.page_height,
      scene_nodes,
      font_glyph_unicode: glyph_unicode,
      images: ReadOnlyArray::from_array(images),
    })
  }
  (ReadOnlyArray::from_array(out), page_tables)
}

///|
#export_name("output_pdf_call")
pub fn output_pdf_call(
  handle : Int32,
  request_json : String,
  inputs : @wire_common.InputList,
) -> String {
  guard sessions.get(handle) is Some(slot) else {
    return @wire_common.err_json(
      ClosedSession,
      "unknown output-pdf handle: \{handle}",
    )
  }
  let (cmd, obj) = match @wire_common.parse_command_request(request_json) {
    Ok(pair) => pair
    Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
  }
  if cmd == @wire_common.CMD_OUTPUT_PDF_OPEN {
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
    let cancel = match @wire_common.opt_cancel(cancels, obj) {
      Ok(c) => c
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let container = @pdf_reader.PdfContainer::open_bytes(
      bytes,
      cancel~,
      source_version=@base.VersionId::new(source_version),
      doc_id~,
    ) catch {
      err => return pdf_error_json(err)
    }
    let state = container.to_initial_state() catch {
      err => return pdf_error_json(err)
    }
    clear_slot(slot)
    slot.container = Some(container)
    slot.state = Some(state)
    slot.font_env = Some(parsed_fonts.font_env)
    slot.glyph_unicode = parsed_fonts.glyph_unicode
    slot.font_licenses = licenses
    return @wire_common.ok_json(
      Json::object({
        "format": Json::string("pdf"),
        "pageCount": @wire_common.i32_json(state.page_count()),
      }),
    )
  }
  if cmd == @wire_common.CMD_OUTPUT_PDF_CLOSE {
    clear_slot(slot)
    return @wire_common.ok_empty_json()
  }
  guard slot.container is Some(container) &&
    slot.state is Some(state) &&
    slot.font_env is Some(font_env) else {
    return @wire_common.err_json(ClosedSession, "output-pdf session is closed")
  }
  if cmd == @wire_common.CMD_OUTPUT_PDF_EXPORT_PRINT_JOB {
    let config = match @ocommon.parse_print_config(obj, slot.font_licenses) {
      Ok(c) => c
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let cancel = match @wire_common.opt_cancel(cancels, obj) {
      Ok(c) => c
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let (pages, page_tables) = build_pdf_pages(
      container,
      state,
      font_env,
      slot.glyph_unicode,
      cancel,
    ) catch {
      err => return @wire_common.core_error_json(err)
    }
    let job = @print.prepare_print_job(pages, config, Some(font_env), cancel~) catch {
      err => return @wire_common.core_error_json(err)
    }
    return @ocommon.build_print_job_response(slot.outputs, job, page_tables~)
  }
  @wire_common.err_json(InvalidTarget, "unknown output-pdf command: \{cmd}")
}
