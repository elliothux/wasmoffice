///|
/// On-demand PDF content stream interpreter loop, operator dispatch, scope stack
/// balancing, and single-page `/Contents` loader.

///|
priv struct PageInterpResult {
  page_width : Double
  page_height : Double
  rotation : Int32
  nodes : Map[UInt64, @scene.DrawNode]
  diagnostics : ReadOnlyArray[PdfPreviewDiagnostic]
  images : ReadOnlyArray[PdfDecodedImage]
  referenced_resources : ReadOnlyArray[@pdf_model.PdfObjRef]
  used_faces : ReadOnlyArray[@fonts.FontFaceRef]
  missed_codepoints : ReadOnlyArray[UInt32]
  resolved_fonts : ReadOnlyArray[(String, UInt64?, UInt64?)]
}

///|
priv struct InterpContext {
  container : @pdf_reader.PdfContainer
  cache : PdfResourceCache
  font_env : @fonts.LayoutFontEnv
  budget : PdfPreviewBudget
  page_index : Int32
  page_obj_ref : @pdf_model.PdfObjRef
  region_id : UInt64
  page_rect : @scene.Rect
  nodes : Map[UInt64, @scene.DrawNode]
  diagnostics : Array[PdfPreviewDiagnostic]
  images : Array[PdfDecodedImage]
  seen_images : Map[@pdf_model.PdfObjRef, Bool]
  referenced_set : Map[@pdf_model.PdfObjRef, Bool]
  referenced_list : Array[@pdf_model.PdfObjRef]
  seen_cs_diags : Map[String, Bool]
  seen_missing_fonts : Map[String, Bool]
  seen_unsupported_ops : Map[String, Bool]
  used_faces : Map[@fonts.FontFaceRef, Bool]
  missed_cps : Map[UInt32, Bool]
  resolved_font_sigs : Map[String, (UInt64?, UInt64?)]
  mut node_seq : UInt64
  mut ops_executed : Int32
  mut gs : GraphicsState
  gs_stack : Array[GraphicsState]
  mut min_gs_depth : Int32
  scope_stack : Array[ScopeEntry]
  mut tm : @scene.Mat2D
  mut tlm : @scene.Mat2D
  path_segs : Array[@scene.PathSeg]
  mut path_subpath_count : Int32
  mut path_rect_only : @scene.Rect?
  mut cur_x : Double
  mut cur_y : Double
  mut start_x : Double
  mut start_y : Double
  mut pending_clip_even_odd : Bool?
  mut mask_collector : Array[@scene.MaskPrim]?
}

///|
fn InterpContext::record_ref(
  self : InterpContext,
  obj_ref : @pdf_model.PdfObjRef,
) -> Unit {
  if !self.referenced_set.contains(obj_ref) {
    self.referenced_set[obj_ref] = true
    self.referenced_list.push(obj_ref)
  }
}

///|
fn InterpContext::record_unsupported_cs(
  self : InterpContext,
  cs_name : String,
  context : String,
) -> Unit {
  let key = cs_name + "|" + context
  if !self.seen_cs_diags.contains(key) {
    self.seen_cs_diags[key] = true
    self.diagnostics.push(UnsupportedColorSpace(color_space=cs_name, context~))
  }
}

///|
fn InterpContext::record_unsupported_op(
  self : InterpContext,
  op : String,
) -> Unit {
  if !self.seen_unsupported_ops.contains(op) {
    self.seen_unsupported_ops[op] = true
    self.diagnostics.push(UnsupportedOperator(op~))
  }
}

///|
fn InterpContext::emit_node(
  self : InterpContext,
  tag : UInt64,
  bounds : @scene.Rect,
  op : @scene.DrawOp,
  resource_refs~ : ReadOnlyArray[@scene.ResourceRef] = [],
) -> Result[Unit, String] {
  if !bounds.is_finite() || !op.is_finite() {
    return Ok(())
  }
  let id = match make_pdf_node_id(tag, self.page_index, self.node_seq) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  self.node_seq += 1UL
  self.nodes[id] = {
    id,
    region_id: self.region_id,
    spatial_id: 0U,
    clip_id: 0U,
    style_id: 0U,
    z_order: self.nodes.length(),
    bounds,
    resource_refs,
    op,
  }
  Ok(())
}

///|
fn InterpContext::push_scope(
  self : InterpContext,
  bounds : @scene.Rect,
  op : @scene.DrawOp,
  is_mask~ : Bool = false,
  is_blend_layer~ : Bool = false,
) -> Result[Unit, String] {
  if self.mask_collector is Some(_) {
    return Ok(())
  }
  if self.emit_node(NODE_TAG_SCOPE, bounds, op) is Err(e) {
    return Err(e)
  }
  self.scope_stack.push({
    save_level: self.gs_stack.length(),
    op,
    bounds,
    is_mask,
    is_blend_layer,
  })
  Ok(())
}

///|
fn InterpContext::unwind_to_save_level(
  self : InterpContext,
  target_level : Int32,
) -> Result[Unit, String] {
  while !self.scope_stack.is_empty() &&
        self.scope_stack[self.scope_stack.length() - 1].save_level >=
        target_level {
    ignore(self.scope_stack.pop())
    if self.emit_node(NODE_TAG_SCOPE, self.page_rect, @scene.Restore) is Err(e) {
      return Err(e)
    }
  }
  Ok(())
}

///|
fn InterpContext::remove_scope_entry(
  self : InterpContext,
  idx : Int32,
) -> Result[Unit, String] {
  let re_push : Array[ScopeEntry] = []
  let mut count = self.scope_stack.length() - idx
  while count > 0 {
    if self.scope_stack.pop() is Some(entry) {
      if self.emit_node(NODE_TAG_SCOPE, self.page_rect, @scene.Restore)
        is Err(e) {
        return Err(e)
      }
      if count > 1 {
        re_push.push(entry)
      }
    }
    count -= 1
  }
  let mut j = re_push.length() - 1
  while j >= 0 {
    let entry = re_push[j]
    if self.emit_node(NODE_TAG_SCOPE, entry.bounds, entry.op) is Err(e) {
      return Err(e)
    }
    self.scope_stack.push(entry)
    j -= 1
  }
  Ok(())
}

///|
fn InterpContext::pop_active_mask(self : InterpContext) -> Result[Unit, String] {
  let mut i = self.scope_stack.length() - 1
  while i >= 0 {
    if self.scope_stack[i].is_mask {
      return self.remove_scope_entry(i)
    }
    i -= 1
  }
  Ok(())
}

///|
fn InterpContext::replace_blend_layer(
  self : InterpContext,
  next_mode : @scene.BlendMode,
) -> Result[Unit, String] {
  if self.mask_collector is Some(_) {
    return Ok(())
  }
  let cur_level = self.gs_stack.length()
  let mut i = self.scope_stack.length() - 1
  while i >= 0 && self.scope_stack[i].save_level == cur_level {
    if self.scope_stack[i].is_blend_layer {
      if self.remove_scope_entry(i) is Err(e) {
        return Err(e)
      }
      break
    }
    i -= 1
  }
  if !(next_mode is @scene.Normal) {
    self.push_scope(
      self.page_rect,
      @scene.Layer(
        opacity=1.0,
        blend_mode=next_mode,
        clip_bounds=self.page_rect,
      ),
      is_blend_layer=true,
    )
  } else {
    Ok(())
  }
}

///|
fn InterpContext::clear_path(self : InterpContext) -> Unit {
  self.path_segs.clear()
  self.path_subpath_count = 0
  self.path_rect_only = None
  self.pending_clip_even_odd = None
}

///|
fn InterpContext::scaled_dashes(
  self : InterpContext,
  scale : Double,
) -> ReadOnlyArray[Double] {
  let limit = self.gs.dash_array.length().min(@scene.MAX_DASHES)
  let out : Array[Double] = Array(capacity=limit)
  for i in 0..<limit {
    out.push((self.gs.dash_array[i] * scale).max(0.0))
  }
  ReadOnlyArray::from_array(out)
}

///|
fn InterpContext::resolve_resource_entry(
  self : InterpContext,
  resources : @pdf_model.PdfValue,
  category : String,
  name : String,
) -> (@pdf_model.PdfObjRef?, @pdf_model.PdfValue)? {
  let cat_raw = match resources.dict_get(category) {
    Some(v) => v
    None => return None
  }
  let cat = self.container.resolve_value(cat_raw) catch { _ => return None }
  let entry = match cat.dict_get(name) {
    Some(v) => v
    None => return None
  }
  match entry {
    @pdf_model.Ref(r) => {
      let val = self.container.resolve_object(r) catch { _ => return None }
      Some((Some(r), val))
    }
    inline => Some((None, inline))
  }
}

///|
fn InterpContext::execute_content_stream(
  self : InterpContext,
  content_bytes : Bytes,
  resources : @pdf_model.PdfValue,
  form_depth : Int32,
) -> Result[Unit, String] {
  let (tokens, lex_diags) = tokenize_content_stream(content_bytes)
  for d in lex_diags {
    self.diagnostics.push(d)
  }
  let operands : Array[ContentToken] = []
  let font_cache : Map[String, ResolvedPdfFont] = Map([])
  for tok in tokens {
    match tok {
      Op(op) => {
        self.ops_executed += 1
        if self.ops_executed > self.budget.max_ops_per_page {
          self.diagnostics.push(
            MalformedContentStream(
              detail="content stream exceeded max_ops_per_page (\{self.budget.max_ops_per_page})",
            ),
          )
          break
        }
        if self.dispatch_op(op, operands, resources, font_cache, form_depth)
          is Err(e) {
          return Err(e)
        }
        operands.clear()
      }
      other => operands.push(other)
    }
  }
  Ok(())
}

///|
fn resolve_inherited_page_resources(
  container : @pdf_reader.PdfContainer,
  page_meta : @pdf_model.PdfPageMeta,
  page_dict : @pdf_model.PdfValue,
) -> @pdf_model.PdfValue {
  if page_dict.dict_get("Resources") is Some(res_val) {
    return resolve_or_null(container, res_val)
  }
  let mut parent_opt = page_meta.parent_ref
  let mut hops = 0
  while parent_opt is Some(pref) && hops < 32 {
    hops += 1
    let pval = container.resolve_object(pref) catch { _ => break }
    if pval.dict_get("Resources") is Some(res_val) {
      return resolve_or_null(container, res_val)
    }
    parent_opt = match pval.dict_get("Parent") {
      Some(@pdf_model.Ref(next_ref)) => Some(next_ref)
      _ => None
    }
  }
  @pdf_model.Null
}

///|
fn decode_page_contents(
  container : @pdf_reader.PdfContainer,
  page_obj_ref : @pdf_model.PdfObjRef,
  page_dict : @pdf_model.PdfValue,
  cache : PdfResourceCache,
  diagnostics : Array[PdfPreviewDiagnostic],
) -> Bytes {
  let raw_contents = match page_dict.dict_get("Contents") {
    Some(v) => v
    None => return b""
  }
  let resolved = resolve_or_null(container, raw_contents)
  let stream_vals : Array[(@pdf_model.PdfObjRef, @pdf_model.PdfValue)] = match
    resolved {
    @pdf_model.Stream(..) as s => {
      let sref = match raw_contents {
        @pdf_model.Ref(r) => r
        _ => page_obj_ref
      }
      [(sref, s)]
    }
    @pdf_model.Array(items) => {
      let list : Array[(@pdf_model.PdfObjRef, @pdf_model.PdfValue)] = []
      for item in items {
        let sref = match item {
          @pdf_model.Ref(r) => r
          _ => page_obj_ref
        }
        let s = container.resolve_value(item) catch {
          err => {
            diagnostics.push(MalformedContentStream(detail=err.message()))
            continue
          }
        }
        if s is @pdf_model.Stream(..) {
          list.push((sref, s))
        }
      }
      list
    }
    _ => return b""
  }
  let parts : Array[Bytes] = Array(capacity=stream_vals.length())
  let mut total_bytes = 0L
  for item in stream_vals {
    let (sref, s) = item
    let remaining = cache.budget.max_stream_bytes.to_int64() - total_bytes
    if remaining <= 0L {
      diagnostics.push(
        MalformedContentStream(
          detail="page /Contents exceeded max_stream_bytes",
        ),
      )
      break
    }
    let dec = container.decode_stream(
      s,
      max_bytes=remaining.to_int(),
      is_content=true,
    ) catch {
      @pdf_model.UnsupportedFilter(name~) => {
        diagnostics.push(UnsupportedDecoder(obj_ref=sref, filter=name))
        continue
      }
      err => {
        diagnostics.push(MalformedContentStream(detail=err.message()))
        continue
      }
    }
    cache.metrics.decoded_content_streams += 1
    total_bytes += dec.length().to_int64()
    parts.push(dec)
  }
  concat_content_streams(parts)
}

///|
/// Interpret exactly one visible PDF page into WOSC v2 draw nodes without
/// resolving or decoding any other page.
fn interpret_visible_page(
  container : @pdf_reader.PdfContainer,
  page_meta : @pdf_model.PdfPageMeta,
  rotation : Int32,
  cache : PdfResourceCache,
  font_env : @fonts.LayoutFontEnv,
  viewport : @scene.ViewportSpec,
) -> Result[PageInterpResult, String] {
  if container.security().is_encrypted {
    return Err("encrypted_pdf_unsupported")
  }
  let box = match page_meta.crop_box {
    Some(cb) => cb
    None => page_meta.media_box
  }
  let (page_width, page_height, base_ctm) = page_viewport_transform(
    box, rotation,
  )
  let page_rect : @scene.Rect = {
    x: 0.0,
    y: 0.0,
    w: page_width,
    h: page_height,
  }
  let page_dict = container.resolve_object(page_meta.obj_ref) catch {
    err => return Err(err.message())
  }
  let resources = resolve_inherited_page_resources(
    container, page_meta, page_dict,
  )
  let diagnostics : Array[PdfPreviewDiagnostic] = []
  let content_bytes = decode_page_contents(
    container,
    page_meta.obj_ref,
    page_dict,
    cache,
    diagnostics,
  )
  cache.metrics.parsed_pages_count += 1
  let ctx : InterpContext = {
    container,
    cache,
    font_env,
    budget: cache.budget,
    page_index: page_meta.page_index,
    page_obj_ref: page_meta.obj_ref,
    region_id: page_meta.page_index.to_uint64() + 1UL,
    page_rect,
    nodes: Map([]),
    diagnostics,
    images: [],
    seen_images: Map([]),
    referenced_set: Map([]),
    referenced_list: [],
    seen_cs_diags: Map([]),
    seen_missing_fonts: Map([]),
    seen_unsupported_ops: Map([]),
    used_faces: Map([]),
    missed_cps: Map([]),
    resolved_font_sigs: Map([]),
    node_seq: 0UL,
    ops_executed: 0,
    gs: GraphicsState::initial(base_ctm),
    gs_stack: [],
    min_gs_depth: 0,
    scope_stack: [],
    tm: @scene.Mat2D::identity(),
    tlm: @scene.Mat2D::identity(),
    path_segs: [],
    path_subpath_count: 0,
    path_rect_only: None,
    cur_x: 0.0,
    cur_y: 0.0,
    start_x: 0.0,
    start_y: 0.0,
    pending_clip_even_odd: None,
    mask_collector: None,
  }
  // Single root viewport Transform (NODE_TAG_CHROME, seq = 0) so every state
  // op and leaf op composes under the exact same viewport matrix.
  if ctx.emit_node(
      NODE_TAG_CHROME,
      page_rect,
      @scene.Transform(matrix=viewport.to_spatial_matrix()),
    )
    is Err(e) {
    return Err(e)
  }
  if ctx.emit_node(
      NODE_TAG_CHROME,
      page_rect,
      @scene.FillRect(
        rect=page_rect,
        color=@scene.Rgba8::new(b'\xFF', b'\xFF', b'\xFF', b'\xFF'),
      ),
    )
    is Err(e) {
    return Err(e)
  }
  if !content_bytes.is_empty() {
    if ctx.execute_content_stream(content_bytes, resources, 0) is Err(e) {
      return Err(e)
    }
  }
  if ctx.unwind_to_save_level(0) is Err(e) {
    return Err(e)
  }
  if ctx.emit_node(NODE_TAG_CHROME, page_rect, @scene.Restore) is Err(e) {
    return Err(e)
  }
  let used_faces : Array[@fonts.FontFaceRef] = Array(
    capacity=ctx.used_faces.length(),
  )
  ctx.used_faces.each((f, _) => used_faces.push(f))
  let missed_cps : Array[UInt32] = Array(capacity=ctx.missed_cps.length())
  ctx.missed_cps.each((cp, _) => missed_cps.push(cp))
  let resolved_fonts : Array[(String, UInt64?, UInt64?)] = Array(
    capacity=ctx.resolved_font_sigs.length(),
  )
  ctx.resolved_font_sigs.each((name, sig) => {
    resolved_fonts.push((name, sig.0, sig.1))
  })
  let norm_rot = (rotation % 360 + 360) % 360
  Ok({
    page_width,
    page_height,
    rotation: norm_rot,
    nodes: ctx.nodes,
    diagnostics: ReadOnlyArray::from_array(ctx.diagnostics),
    images: ReadOnlyArray::from_array(ctx.images),
    referenced_resources: ReadOnlyArray::from_array(ctx.referenced_list),
    used_faces: ReadOnlyArray::from_array(used_faces),
    missed_codepoints: ReadOnlyArray::from_array(missed_cps),
    resolved_fonts: ReadOnlyArray::from_array(resolved_fonts),
  })
}
