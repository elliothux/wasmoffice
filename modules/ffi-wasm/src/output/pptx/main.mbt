///|
/// Isolated on-demand PPTX print & vector PDF export WasmGC foreign library.
/// Combines only `sdk/pptx` + `view/pptx` + `sdk/output/print` + `sdk/output/vectorpdf`.
/// Strictly zero spreadsheet imports.

///|
const EMU_PER_PT : Double = 12700.0

///|
priv struct OutputPptxSlot {
  mut session : @sdk_pptx.PptxSession?
  mut font_env : @fonts.LayoutFontEnv?
  mut glyph_unicode : Map[UInt64, Map[UInt32, String]]?
  mut font_licenses : ReadOnlyArray[@print.OutputFontLicense]
  mut font_programs : ReadOnlyArray[@vectorpdf.VectorPdfFontProgram]
  outputs : @wire_common.OutputStore
}

///|
let sessions : Map[Int32, OutputPptxSlot] = Map([])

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
#export_name("output_pptx_new")
pub fn output_pptx_new() -> Int32 {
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
    outputs: @wire_common.OutputStore::new(),
  }
  id
}

///|
fn clear_slot(slot : OutputPptxSlot) -> Unit {
  if slot.session is Some(s) {
    s.close()
  }
  slot.session = None
  slot.font_env = None
  slot.glyph_unicode = None
  slot.font_licenses = []
  slot.font_programs = []
  slot.outputs.clear()
}

///|
#export_name("output_pptx_close")
pub fn output_pptx_close(handle : Int32) -> Unit {
  match sessions.get(handle) {
    Some(slot) => {
      clear_slot(slot)
      sessions.remove(handle)
    }
    None => ()
  }
}

///|
fn pptx_node_sub_kind(node_id : UInt64) -> UInt64 {
  (node_id >> 60) & 0xFUL
}

///|
fn pptx_node_shape_ordinal(node_id : UInt64) -> Int32? {
  if pptx_node_sub_kind(node_id) == 0UL {
    None
  } else {
    Some(((node_id >> 20) & 0xFFFFFUL).to_int())
  }
}

///|
fn make_img_node(
  id : UInt64,
  bounds : @scene.Rect,
  op : @scene.DrawOp,
) -> @scene.DrawNode {
  {
    id,
    region_id: 0UL,
    spatial_id: 0U,
    clip_id: 0U,
    style_id: 0U,
    z_order: 10,
    bounds,
    resource_refs: [],
    op,
  }
}

///|
fn resolve_picture_asset(
  session : @sdk_pptx.PptxSession,
  rel_id : String,
  target_part : String,
  by_part : Map[String, @print.OutputImageAsset],
  decoded_cache : Map[String, @print.OutputImageAsset],
) -> @print.OutputImageAsset? raise @base.CoreError {
  if !target_part.is_empty() {
    if by_part.get(target_part) is Some(a) {
      return Some(a)
    }
    if by_part.get(target_part.to_lower()) is Some(a) {
      return Some(a)
    }
  }
  if !rel_id.is_empty() {
    if by_part.get(rel_id) is Some(a) {
      return Some(a)
    }
    if by_part.get(rel_id.to_lower()) is Some(a) {
      return Some(a)
    }
  }
  if target_part.is_empty() {
    return None
  }
  if decoded_cache.get(target_part) is Some(cached) {
    return Some(cached)
  }
  let raw = session.read_media_part(target_part)
  if !@ocommon.has_png_signature(raw) {
    return None
  }
  let asset = @ocommon.decode_png_rgba(
    raw,
    @ocommon.media_asset_id(target_part),
    1UL,
    part_name=target_part,
  )
  decoded_cache[target_part] = asset
  Some(asset)
}

///|
fn build_pptx_pages(
  session : @sdk_pptx.PptxSession,
  font_env : @fonts.LayoutFontEnv,
  glyph_unicode : Map[UInt64, Map[UInt32, String]]?,
  extra_images : ReadOnlyArray[@print.OutputImageAsset],
  images_by_part : Map[String, @print.OutputImageAsset],
  cancel : @base.CancellationToken,
) -> (
  ReadOnlyArray[@print.PrintPageSource],
  Map[Int32, ReadOnlyArray[@scene.SceneDeltaOp]],
) raise @base.CoreError {
  let slide_count = session.slide_count()
  let decoded_cache : Map[String, @print.OutputImageAsset] = Map([])
  let out : Array[@print.PrintPageSource] = []
  let page_tables : Map[Int32, ReadOnlyArray[@scene.SceneDeltaOp]] = Map([])
  for i in 0..<slide_count {
    cancel.check()
    let shapes = session.slide_shapes(i)
    let state = session.state_snapshot().state()
    let width = state.slide_width_emu().to_double() / EMU_PER_PT
    let height = state.slide_height_emu().to_double() / EMU_PER_PT
    let vp : @scene.ViewportSpec = {
      scroll_x: 0.0,
      scroll_y: 0.0,
      width,
      height,
      zoom: 1.0,
      prefetch_margin: 0.0,
    }
    let projector = @vpptx.PptxSlideProjector::new()
    let frame = match
      projector.project_full_slide_window(
        state,
        i,
        font_env,
        vp,
        doc_version=state.content_rev().value(),
      ) {
      Ok(f) => f
      Err(msg) => raise @base.UnsupportedConstruct(reason=msg)
    }
    let (raw_nodes, table_ops) = match
      @ocommon.extract_scene_nodes_and_tables(frame) {
      Ok(pair) => pair
      Err(msg) => raise @base.UnsupportedConstruct(reason=msg)
    }
    page_tables[i] = table_ops
    let has_image_for_ord : Map[Int32, (UInt64, UInt64)] = Map([])
    let mut max_id = 0UL
    for node in raw_nodes {
      if node.id > max_id {
        max_id = node.id
      }
      match node.op {
        @scene.Image(img_id~, img_ver~, ..) =>
          if pptx_node_shape_ordinal(node.id) is Some(ord) {
            has_image_for_ord[ord] = (img_id, img_ver)
          }
        _ => ()
      }
    }
    let replaced_ordinals : Map[Int32, Bool] = Map([])
    let appended_nodes : Array[@scene.DrawNode] = []
    let page_image_list : Array[@print.OutputImageAsset] = []
    let mut next_id = max_id + 1UL
    for ord in 0..<shapes.length() {
      let shape = shapes[ord]
      match shape.kind {
        Picture(rel_id~, target_part~) => {
          let asset_opt = resolve_picture_asset(
            session, rel_id, target_part, images_by_part, decoded_cache,
          )
          match asset_opt {
            Some(asset) =>
              match has_image_for_ord.get(ord) {
                Some((img_id, img_ver)) =>
                  page_image_list.push({ ..asset, img_id, img_ver, })
                None => {
                  let rect : @scene.Rect = {
                    x: shape.bounds_emu.x.to_double() / EMU_PER_PT,
                    y: shape.bounds_emu.y.to_double() / EMU_PER_PT,
                    w: shape.bounds_emu.cx.to_double() / EMU_PER_PT,
                    h: shape.bounds_emu.cy.to_double() / EMU_PER_PT,
                  }
                  if rect.w <= 0.0 || rect.h <= 0.0 {
                    continue
                  }
                  replaced_ordinals[ord] = true
                  let (cl, ct, cr, cb, alpha, has_crop, has_opacity) = match
                    shape.picture_style {
                    Some(ps) =>
                      (
                        ps.crop_l.to_double() / 100000.0,
                        ps.crop_t.to_double() / 100000.0,
                        ps.crop_r.to_double() / 100000.0,
                        ps.crop_b.to_double() / 100000.0,
                        ps.opacity_pct.to_double() / 100000.0,
                        ps.has_crop(),
                        ps.has_opacity(),
                      )
                    None => (0.0, 0.0, 0.0, 0.0, 1.0, false, false)
                  }
                  let vis_w = (1.0 - cl - cr).max(0.0)
                  let vis_h = (1.0 - ct - cb).max(0.0)
                  if vis_w <= 0.0 || vis_h <= 0.0 {
                    continue
                  }
                  let img_rect : @scene.Rect = if has_crop {
                    let full_w = rect.w / vis_w
                    let full_h = rect.h / vis_h
                    {
                      x: rect.x - cl * full_w,
                      y: rect.y - ct * full_h,
                      w: full_w,
                      h: full_h,
                    }
                  } else {
                    rect
                  }
                  page_image_list.push(asset)
                  let has_scope = has_opacity || has_crop
                  if has_opacity {
                    appended_nodes.push(
                      make_img_node(
                        next_id,
                        rect,
                        @scene.Layer(
                          opacity=alpha,
                          blend_mode=@scene.Normal,
                          clip_bounds=rect,
                        ),
                      ),
                    )
                    next_id += 1UL
                  } else if has_crop {
                    appended_nodes.push(
                      make_img_node(next_id, rect, @scene.ClipRect(rect~)),
                    )
                    next_id += 1UL
                  }
                  appended_nodes.push(
                    make_img_node(
                      next_id,
                      rect,
                      @scene.Image(
                        rect=img_rect,
                        img_id=asset.img_id,
                        img_ver=asset.img_ver,
                        sample_mode=@scene.Linear,
                      ),
                    ),
                  )
                  next_id += 1UL
                  if has_scope {
                    appended_nodes.push(
                      make_img_node(next_id, rect, @scene.Restore),
                    )
                    next_id += 1UL
                  }
                }
              }
            None => ()
          }
        }
        _ => ()
      }
    }
    let scene_nodes = if replaced_ordinals.is_empty() {
      raw_nodes
    } else {
      let filtered : Array[@scene.DrawNode] = Array(
        capacity=raw_nodes.length() + appended_nodes.length(),
      )
      for node in raw_nodes {
        let drop = match pptx_node_shape_ordinal(node.id) {
          Some(ord) if replaced_ordinals.contains(ord) => {
            let sk = pptx_node_sub_kind(node.id)
            sk == 1UL || sk == 2UL || sk == 3UL || sk == 13UL
          }
          _ => false
        }
        if !drop {
          filtered.push(node)
        }
      }
      for node in appended_nodes {
        filtered.push(node)
      }
      ReadOnlyArray::from_array(filtered)
    }
    let images = @ocommon.merge_image_assets(
      ReadOnlyArray::from_array(page_image_list),
      extra_images,
    )
    out.push({
      page_index: i,
      source_width_pt: width,
      source_height_pt: height,
      scene_nodes,
      font_glyph_unicode: glyph_unicode,
      images,
    })
  }
  (ReadOnlyArray::from_array(out), page_tables)
}

///|
#export_name("output_pptx_call")
pub fn output_pptx_call(
  handle : Int32,
  request_json : String,
  inputs : @wire_common.InputList,
) -> String {
  guard sessions.get(handle) is Some(slot) else {
    return @wire_common.err_json(
      ClosedSession,
      "unknown output-pptx handle: \{handle}",
    )
  }
  let (cmd, obj) = match @wire_common.parse_command_request(request_json) {
    Ok(pair) => pair
    Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
  }
  if cmd == @wire_common.CMD_OUTPUT_PPTX_OPEN {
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
    let session = @sdk_pptx.PptxSession::open_bytes(
      bytes,
      source_version~,
      doc_id=@base.DocumentId::new(doc_id),
      cancel~,
    ) catch {
      err => return @wire_common.core_error_json(err)
    }
    clear_slot(slot)
    slot.session = Some(session)
    slot.font_env = Some(parsed_fonts.font_env)
    slot.glyph_unicode = parsed_fonts.glyph_unicode
    slot.font_licenses = licenses
    slot.font_programs = ReadOnlyArray::from_array(font_programs)
    let count = session.slide_count() catch {
      err => return @wire_common.core_error_json(err)
    }
    return @wire_common.ok_json(
      Json::object({
        "format": Json::string("pptx"),
        "slideCount": @wire_common.i32_json(count),
      }),
    )
  }
  if cmd == @wire_common.CMD_OUTPUT_PPTX_CLOSE {
    clear_slot(slot)
    return @wire_common.ok_empty_json()
  }
  guard slot.session is Some(session) && slot.font_env is Some(font_env) else {
    return @wire_common.err_json(ClosedSession, "output-pptx session is closed")
  }
  if cmd == @wire_common.CMD_OUTPUT_PPTX_EXPORT_PRINT_JOB {
    let config = match @ocommon.parse_print_config(obj, slot.font_licenses) {
      Ok(c) => c
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let (extra_images, images_by_part) = match
      @ocommon.parse_image_assets(obj, inputs) {
      Ok(pair) => pair
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let cancel = match @wire_common.opt_cancel(cancels, obj) {
      Ok(c) => c
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let (pages, page_tables) = build_pptx_pages(
      session,
      font_env,
      slot.glyph_unicode,
      extra_images,
      images_by_part,
      cancel,
    ) catch {
      err => return @wire_common.core_error_json(err)
    }
    let job = @print.prepare_print_job(pages, config, Some(font_env), cancel~) catch {
      err => return @wire_common.core_error_json(err)
    }
    return @ocommon.build_print_job_response(slot.outputs, job, page_tables~)
  }
  if cmd == @wire_common.CMD_OUTPUT_PPTX_EXPORT_VECTOR_PDF {
    let config = match @ocommon.parse_print_config(obj, slot.font_licenses) {
      Ok(c) => c
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let options = match
      @ocommon.parse_vector_pdf_options(obj, slot.font_licenses) {
      Ok(o) => o
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let (extra_images, images_by_part) = match
      @ocommon.parse_image_assets(obj, inputs) {
      Ok(pair) => pair
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let cancel = match @wire_common.opt_cancel(cancels, obj) {
      Ok(c) => c
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let (pages, _) = build_pptx_pages(
      session,
      font_env,
      slot.glyph_unicode,
      extra_images,
      images_by_part,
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
  @wire_common.err_json(InvalidTarget, "unknown output-pptx command: \{cmd}")
}
