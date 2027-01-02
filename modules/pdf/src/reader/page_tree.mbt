///|
/// Recursive `/Pages` tree traversal for `PdfContainer`, preserving inherited
/// `/MediaBox`, `/CropBox`, `/Rotate`, and both indirect and direct `/Resources`.

///|
fn PdfContainer::traverse_pages(
  self : PdfContainer,
  node_ref : @model.PdfObjRef,
  parent_ref : @model.PdfObjRef?,
  inherited_media_box : @model.PdfRect?,
  inherited_crop_box : @model.PdfRect?,
  inherited_rotate : Int32,
  inherited_res_ref : @model.PdfObjRef?,
  inherited_res_dict : @model.PdfValue?,
  depth : Int32,
  visited : Map[Int32, Bool],
  out : Array[@model.PdfPageMeta],
  cancel : @base.CancellationToken,
) -> Int32 raise @model.PdfError {
  @model.check_pdf_cancel(cancel)
  if depth > self.limits.max_tree_depth {
    raise @model.BudgetExceeded(
      kind="pdf_pages_tree_depth",
      actual=depth,
      limit=self.limits.max_tree_depth,
    )
  }
  if visited.contains(node_ref.obj_num) {
    raise @model.InvalidObject(
      obj_num=node_ref.obj_num,
      gen_num=node_ref.gen_num,
      reason="cycle detected in /Pages tree",
    )
  }
  visited[node_ref.obj_num] = true
  let node_val = self.resolve_object(node_ref, cancel~)
  let media_box = match node_val.dict_get("MediaBox") {
    Some(v) =>
      match self.resolve_value(v, cancel~).as_rect() {
        Some(r) => Some(r)
        None =>
          raise @model.InvalidObject(
            obj_num=node_ref.obj_num,
            gen_num=node_ref.gen_num,
            reason="invalid /MediaBox rectangle",
          )
      }
    None => inherited_media_box
  }
  let crop_box = match node_val.dict_get("CropBox") {
    Some(v) =>
      match self.resolve_value(v, cancel~).as_rect() {
        Some(r) => Some(r)
        None => inherited_crop_box
      }
    None => inherited_crop_box
  }
  let explicit_rotate : Int32? = match node_val.dict_get("Rotate") {
    Some(v) =>
      match self.resolve_value(v, cancel~) {
        @model.Int(deg) if deg >= -2147483648L && deg <= 2147483647L =>
          Some(@model.normalize_rotation(deg.to_int()))
        _ =>
          raise @model.InvalidObject(
            obj_num=node_ref.obj_num,
            gen_num=node_ref.gen_num,
            reason="invalid /Rotate integer value",
          )
      }
    None => None
  }
  let (res_ref, res_dict) : (@model.PdfObjRef?, @model.PdfValue?) = match
    node_val.dict_get("Resources") {
    Some(@model.Ref(r)) => (Some(r), None)
    Some(@model.Dict(_) as d) => (None, Some(d))
    Some(_) | None => (inherited_res_ref, inherited_res_dict)
  }
  match node_val.dict_get("Type") {
    Some(@model.Name("Pages")) => {
      let next_rot = match explicit_rotate {
        Some(r) => r
        None => inherited_rotate
      }
      guard node_val.dict_get("Kids") is Some(kids_val) else {
        raise @model.InvalidObject(
          obj_num=node_ref.obj_num,
          gen_num=node_ref.gen_num,
          reason="/Pages node missing /Kids array",
        )
      }
      guard self.resolve_value(kids_val, cancel~) is @model.Array(kids) else {
        raise @model.InvalidObject(
          obj_num=node_ref.obj_num,
          gen_num=node_ref.gen_num,
          reason="/Pages /Kids must be an array",
        )
      }
      let mut sigs = 0
      for kid in kids {
        guard kid is @model.Ref(kid_ref) else {
          raise @model.InvalidObject(
            obj_num=node_ref.obj_num,
            gen_num=node_ref.gen_num,
            reason="/Pages /Kids entry must be an indirect reference",
          )
        }
        sigs += self.traverse_pages(
          kid_ref,
          Some(node_ref),
          media_box,
          crop_box,
          next_rot,
          res_ref,
          res_dict,
          depth + 1,
          visited,
          out,
          cancel,
        )
      }
      sigs
    }
    Some(@model.Name("Page")) => {
      guard media_box is Some(mb) else {
        raise @model.InvalidObject(
          obj_num=node_ref.obj_num,
          gen_num=node_ref.gen_num,
          reason="/Page missing required /MediaBox (direct or inherited)",
        )
      }
      if out.length() >= self.limits.max_objects {
        raise @model.BudgetExceeded(
          kind="pdf_pages",
          actual=out.length() + 1,
          limit=self.limits.max_objects,
        )
      }
      let page_index = out.length()
      let effective_rotate = match explicit_rotate {
        Some(r) => r
        None => inherited_rotate
      }
      out.push({
        page_id: @base.NodeId::new(page_index.to_uint64() + 1UL),
        page_index,
        obj_ref: node_ref,
        parent_ref,
        media_box: mb,
        crop_box,
        inherited_rotate,
        explicit_rotate,
        effective_rotate,
        resources_ref: res_ref,
        resources_dict: res_dict,
      })
      self.count_page_sig_widgets(node_val, cancel)
    }
    _ =>
      raise @model.InvalidObject(
        obj_num=node_ref.obj_num,
        gen_num=node_ref.gen_num,
        reason="expected /Type /Pages or /Type /Page",
      )
  }
}
