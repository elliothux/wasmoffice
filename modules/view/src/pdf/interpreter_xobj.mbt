///|
/// PDF `Do` XObject execution helpers for Image and Form XObjects.
fn InterpContext::exec_do(
  self : InterpContext,
  resources : @pdf_model.PdfValue,
  xobj_name : String,
  form_depth : Int32,
) -> Result[Unit, String] {
  let (obj_ref_opt, xobj_val) = match
    self.resolve_resource_entry(resources, "XObject", xobj_name) {
    Some(v) => v
    None => return Ok(())
  }
  guard xobj_val is @pdf_model.Stream(dict~, ..) else { return Ok(()) }
  let subtype = match @pdf_model.dict_entries_get(dict, "Subtype") {
    Some(@pdf_model.Name(s)) => s
    _ => return Ok(())
  }
  match subtype {
    "Image" => self.exec_do_image(obj_ref_opt, resources)
    "Form" =>
      self.exec_do_form(obj_ref_opt, xobj_val, dict, resources, form_depth)
    _ => Ok(())
  }
}

///|
fn InterpContext::exec_do_image(
  self : InterpContext,
  obj_ref_opt : @pdf_model.PdfObjRef?,
  resources : @pdf_model.PdfValue,
) -> Result[Unit, String] {
  if self.mask_collector is Some(_) {
    return Ok(())
  }
  guard obj_ref_opt is Some(obj_ref) else { return Ok(()) }
  self.record_ref(obj_ref)
  let img = match
    self.cache.get_or_decode_image(
      self.container,
      obj_ref,
      self.page_index,
      self.diagnostics,
      resources~,
    ) {
    Some(i) => i
    None => return Ok(())
  }
  if !self.seen_images.contains(obj_ref) {
    self.seen_images[obj_ref] = true
    self.images.push(img)
  }
  let img_ref = @scene.ResourceRef::new(img.img_id, img.img_ver, @scene.Image)
  let (p0x, p0y) = mat_apply(self.gs.ctm, 0.0, 1.0)
  let (p1x, p1y) = mat_apply(self.gs.ctm, 1.0, 0.0)
  let bounds = transform_rect_bounds(self.gs.ctm, {
    llx: 0.0,
    lly: 0.0,
    urx: 1.0,
    ury: 1.0,
  })
  let has_alpha_layer = self.gs.fill_alpha < 0.9999
  if has_alpha_layer {
    if self.emit_node(
        NODE_TAG_SCOPE,
        bounds,
        @scene.Layer(
          opacity=self.gs.fill_alpha,
          blend_mode=@scene.Normal,
          clip_bounds=bounds,
        ),
      )
      is Err(e) {
      return Err(e)
    }
  }
  let axis_aligned = try_axis_aligned_rect(self.gs.ctm, 0.0, 0.0, 1.0, 1.0)
    is Some(_) &&
    p0x <= p1x &&
    p0y <= p1y
  let emit_res = if axis_aligned {
    let rect : @scene.Rect = {
      x: p0x,
      y: p0y,
      w: (p1x - p0x).max(0.0),
      h: (p1y - p0y).max(0.0),
    }
    self.emit_node(
      NODE_TAG_IMAGE,
      rect,
      @scene.Image(
        rect~,
        img_id=img.img_id,
        img_ver=img.img_ver,
        sample_mode=@scene.Linear,
      ),
      resource_refs=[img_ref],
    )
  } else {
    let img_mat = self.gs.ctm.multiply({
      a: 1.0,
      b: 0.0,
      c: 0.0,
      d: -1.0,
      e: 0.0,
      f: 1.0,
    })
    if self.emit_node(NODE_TAG_SCOPE, bounds, @scene.Transform(matrix=img_mat))
      is Err(e) {
      return Err(e)
    }
    let local_rect : @scene.Rect = { x: 0.0, y: 0.0, w: 1.0, h: 1.0, }
    if self.emit_node(
        NODE_TAG_IMAGE,
        local_rect,
        @scene.Image(
          rect=local_rect,
          img_id=img.img_id,
          img_ver=img.img_ver,
          sample_mode=@scene.Linear,
        ),
        resource_refs=[img_ref],
      )
      is Err(e) {
      return Err(e)
    }
    self.emit_node(NODE_TAG_SCOPE, bounds, @scene.Restore)
  }
  if emit_res is Err(e) {
    return Err(e)
  }
  if has_alpha_layer {
    self.emit_node(NODE_TAG_SCOPE, bounds, @scene.Restore)
  } else {
    Ok(())
  }
}

///|
fn InterpContext::exec_do_form(
  self : InterpContext,
  obj_ref_opt : @pdf_model.PdfObjRef?,
  xobj_val : @pdf_model.PdfValue,
  dict : Array[(String, @pdf_model.PdfValue)],
  resources : @pdf_model.PdfValue,
  form_depth : Int32,
) -> Result[Unit, String] {
  if form_depth >= self.budget.max_form_depth {
    self.diagnostics.push(
      MalformedContentStream(
        detail="form XObject nesting exceeded max_form_depth",
      ),
    )
    return Ok(())
  }
  let (form_dict, form_bytes) = match obj_ref_opt {
    Some(obj_ref) => {
      self.record_ref(obj_ref)
      match
        self.cache.get_or_decode_form(
          self.container,
          obj_ref,
          self.page_index,
          self.diagnostics,
        ) {
        Some(v) => v
        None => return Ok(())
      }
    }
    None => {
      let b = self.container.decode_stream(
        xobj_val,
        max_bytes=self.budget.max_stream_bytes,
        is_content=true,
      ) catch {
        err => {
          self.diagnostics.push(MalformedContentStream(detail=err.message()))
          return Ok(())
        }
      }
      self.cache.metrics.decoded_content_streams += 1
      (dict, b)
    }
  }
  if self.gs_stack.length() >= MAX_GRAPHICS_STATE_DEPTH {
    self.diagnostics.push(
      MalformedContentStream(detail="graphics state stack overflow"),
    )
    return Ok(())
  }
  let level_before = self.gs_stack.length()
  let saved_min_gs = self.min_gs_depth
  self.gs_stack.push(self.gs.clone())
  self.min_gs_depth = level_before + 1
  self.gs = {
    ..self.gs,
    ctm: self.gs.ctm.multiply(parse_matrix_from_dict(form_dict)),
  }
  let mut clip_err : String? = None
  if @pdf_model.dict_entries_get(form_dict, "BBox") is Some(bbox_raw) {
    if resolve_or_null(self.container, bbox_raw).as_rect() is Some(bbox) {
      let nb = bbox.normalized()
      let clip_res = match
        try_axis_aligned_rect(
          self.gs.ctm,
          nb.llx,
          nb.lly,
          nb.urx - nb.llx,
          nb.ury - nb.lly,
        ) {
        Some(r) => self.push_scope(r, @scene.ClipRect(rect=r))
        None => {
          let (x0, y0) = mat_apply(self.gs.ctm, nb.llx, nb.lly)
          let (x1, y1) = mat_apply(self.gs.ctm, nb.urx, nb.lly)
          let (x2, y2) = mat_apply(self.gs.ctm, nb.urx, nb.ury)
          let (x3, y3) = mat_apply(self.gs.ctm, nb.llx, nb.ury)
          let segs : ReadOnlyArray[@scene.PathSeg] = [
            @scene.Move(x0, y0),
            @scene.Line(x1, y1),
            @scene.Line(x2, y2),
            @scene.Line(x3, y3),
            @scene.Close,
          ]
          self.push_scope(
            compute_segs_bounds(segs, 0.0),
            @scene.ClipPath(even_odd=false, segs~),
          )
        }
      }
      if clip_res is Err(e) {
        clip_err = Some(e)
      }
    }
  }
  let run_res = match clip_err {
    Some(e) => Err(e)
    None => {
      let form_res = match @pdf_model.dict_entries_get(form_dict, "Resources") {
        Some(r) => resolve_or_null(self.container, r)
        None => resources
      }
      self.execute_content_stream(form_bytes, form_res, form_depth + 1)
    }
  }
  let unwind_res = self.unwind_to_save_level(level_before + 1)
  while self.gs_stack.length() > level_before + 1 {
    ignore(self.gs_stack.pop())
  }
  self.min_gs_depth = saved_min_gs
  if self.gs_stack.pop() is Some(prev) {
    self.gs = prev
  }
  match run_res {
    Err(e) => Err(e)
    Ok(_) => unwind_res
  }
}
