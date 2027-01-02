///|
/// Irreversible full-rewrite PDF emitter for physical redaction (`OP-PDF-004`).
///
/// NEVER performs incremental append. Rebuilds a clean single-revision `%PDF-1.7`
/// from scratch with sequential object numbers `1..M`, single classic `xref` table,
/// zero `/Prev`, zero `/ObjStm`, zero orphaned objects, physically scrubbed text and
/// image/`/SMask`/`/Mask` streams, scrubbed `/Annots` and recursive `/Form` XObjects,
/// and scrubbed `/Info` and XMP `/Metadata`.

///|
fn strip_dict_keys(
  dict : Array[(String, @model.PdfValue)],
  keys : Array[String],
) -> Array[(String, @model.PdfValue)] {
  let out : Array[(String, @model.PdfValue)] = []
  for pair in dict {
    let mut drop = false
    for k in keys {
      if pair.0 == k {
        drop = true
        break
      }
    }
    if !drop {
      out.push(pair)
    }
  }
  out
}

///|
fn set_dict_entry(
  dict : Array[(String, @model.PdfValue)],
  key : String,
  value : @model.PdfValue,
) -> Array[(String, @model.PdfValue)] {
  let out = strip_dict_keys(dict, [key])
  out.push((key, value))
  out
}

///|
fn scrub_pdf_value_strings(
  val : @model.PdfValue,
  secrets : Array[String],
) -> @model.PdfValue {
  if secrets.is_empty() {
    return val
  }
  match val {
    @model.Str(b) => {
      let (cleaned, changed, _) = strip_secrets_from_pdf_bytes(b, secrets)
      if changed {
        @model.Str(cleaned)
      } else {
        val
      }
    }
    @model.Array(items) => {
      let out : Array[@model.PdfValue] = Array(capacity=items.length())
      for item in items {
        out.push(scrub_pdf_value_strings(item, secrets))
      }
      @model.Array(ReadOnlyArray::from_array(out))
    }
    @model.Dict(entries) => {
      let out : Array[(String, @model.PdfValue)] = Array(
        capacity=entries.length(),
      )
      for pair in entries {
        out.push((pair.0, scrub_pdf_value_strings(pair.1, secrets)))
      }
      @model.Dict(out)
    }
    _ => val
  }
}

///|
fn collect_refs_in_value(
  val : @model.PdfValue,
  out : Array[@model.PdfObjRef],
) -> Unit {
  match val {
    @model.Ref(r) => out.push(r)
    @model.Array(items) =>
      for item in items {
        collect_refs_in_value(item, out)
      }
    @model.Dict(entries) =>
      for pair in entries {
        collect_refs_in_value(pair.1, out)
      }
    @model.Stream(dict~, ..) =>
      for pair in dict {
        collect_refs_in_value(pair.1, out)
      }
    _ => ()
  }
}

///|
fn remap_value_refs(
  val : @model.PdfValue,
  obj_map : Map[Int32, Int32],
) -> @model.PdfValue {
  match val {
    @model.Ref(r) =>
      match obj_map.get(r.obj_num) {
        Some(new_num) => @model.Ref({ obj_num: new_num, gen_num: 0, })
        None => @model.Null
      }
    @model.Array(items) => {
      let out : Array[@model.PdfValue] = Array(capacity=items.length())
      for item in items {
        out.push(remap_value_refs(item, obj_map))
      }
      @model.Array(ReadOnlyArray::from_array(out))
    }
    @model.Dict(entries) => {
      let out : Array[(String, @model.PdfValue)] = Array(
        capacity=entries.length(),
      )
      for pair in entries {
        out.push((pair.0, remap_value_refs(pair.1, obj_map)))
      }
      @model.Dict(out)
    }
    @model.Stream(dict~, raw_bytes~, byte_start~, byte_len~) => {
      let out : Array[(String, @model.PdfValue)] = Array(capacity=dict.length())
      for pair in dict {
        out.push((pair.0, remap_value_refs(pair.1, obj_map)))
      }
      @model.Stream(dict=out, raw_bytes~, byte_start~, byte_len~)
    }
    _ => val
  }
}

///|
fn image_colorspace_components(
  source : @model.PdfFullSource,
  dict : Array[(String, @model.PdfValue)],
) -> (Int32, String) {
  match @model.dict_entries_get(dict, "ColorSpace") {
    Some(cs_raw) => {
      let cs = match cs_raw {
        @model.Ref(r) => (source.resolve_object)(r) catch { _ => @model.Null }
        other => other
      }
      match cs {
        @model.Name("DeviceGray") => (1, "DeviceGray")
        @model.Name("DeviceCMYK") => (4, "DeviceCMYK")
        @model.Name("DeviceRGB") => (3, "DeviceRGB")
        @model.Array(items) if !items.is_empty() =>
          match items[0] {
            @model.Name("DeviceGray") => (1, "DeviceGray")
            @model.Name("DeviceCMYK") => (4, "DeviceCMYK")
            _ => (3, "DeviceRGB")
          }
        _ => (3, "DeviceRGB")
      }
    }
    None => (3, "DeviceRGB")
  }
}

///|
fn resolve_value_full(
  source : @model.PdfFullSource,
  val : @model.PdfValue,
) -> @model.PdfValue {
  let mut cur = val
  let mut hops = 0
  while cur is @model.Ref(r) && hops < 16 {
    hops += 1
    cur = (source.resolve_object)(r) catch { _ => return @model.Null }
  }
  cur
}

///|
fn find_effective_resources(
  source : @model.PdfFullSource,
  page_meta : @model.PdfPageMeta,
  page_dict : @model.PdfValue,
) -> @model.PdfValue? {
  match page_dict.dict_get("Resources") {
    Some(rv) => return Some(resolve_value_full(source, rv))
    None => ()
  }
  if page_meta.resources_ref is Some(rr) {
    return Some((source.resolve_object)(rr) catch { _ => @model.Null })
  }
  if page_meta.resources_dict is Some(rd) {
    return Some(rd)
  }
  let mut cur_parent = page_dict.dict_get("Parent")
  let mut hops = 0
  while cur_parent is Some(@model.Ref(pr)) && hops < 32 {
    hops += 1
    let pnode = (source.resolve_object)(pr) catch { _ => break }
    if pnode.dict_get("Resources") is Some(rv) {
      return Some(resolve_value_full(source, rv))
    }
    cur_parent = pnode.dict_get("Parent")
  }
  None
}

///|
fn extract_page_content_refs(
  source : @model.PdfFullSource,
  page_dict : @model.PdfValue,
) -> Array[@model.PdfObjRef] {
  let out : Array[@model.PdfObjRef] = []
  guard page_dict.dict_get("Contents") is Some(cv) else { return out }
  match cv {
    @model.Ref(r) => {
      let resolved = (source.resolve_object)(r) catch { _ => return out }
      match resolved {
        @model.Stream(..) => out.push(r)
        @model.Array(arr) =>
          for item in arr {
            if item is @model.Ref(sr) {
              out.push(sr)
            }
          }
        _ => ()
      }
    }
    @model.Array(arr) =>
      for item in arr {
        if item is @model.Ref(sr) {
          out.push(sr)
        }
      }
    _ => ()
  }
  out
}

///|
fn read_raw_stream_slice(
  orig : Bytes,
  byte_start : Int32,
  byte_len : Int32,
) -> Bytes {
  if byte_start < 0 || byte_len <= 0 || byte_start + byte_len > orig.length() {
    return b""
  }
  Bytes::from_iter(orig[byte_start:byte_start + byte_len].iter())
}

///|
fn validate_redaction_targets(
  state : @model.PdfState,
  targets : Array[@model.RedactionTarget],
) -> Unit raise @model.PdfError {
  if targets.is_empty() {
    raise @model.InvalidTarget(reason="redaction targets must not be empty")
  }
  let page_count = state.page_count()
  for t in targets {
    match t {
      @model.TextMarker(page_index~, secret_text~, rect~) => {
        if page_index < 0 || page_index >= page_count {
          raise @model.InvalidTarget(
            reason="redaction text target page_index \{page_index} out of bounds",
          )
        }
        if secret_text.is_empty() {
          raise @model.InvalidTarget(
            reason="redaction secret_text must not be empty",
          )
        }
        if rect is Some(r) {
          ignore(@model.validate_pdf_rect(r))
        }
      }
      @model.ImageRegion(page_index~, image_name~, rect~) => {
        if page_index < 0 || page_index >= page_count {
          raise @model.InvalidTarget(
            reason="redaction image target page_index \{page_index} out of bounds",
          )
        }
        if image_name.is_empty() {
          raise @model.InvalidTarget(
            reason="redaction image_name must not be empty",
          )
        }
        if rect is Some(r) {
          ignore(@model.validate_pdf_rect(r))
        }
      }
    }
  }
}

///|
/// Build a brand-new single-revision clean `%PDF-1.7` applying physical redactions.
/// Returns `(redacted_pdf_bytes, scrubbed_image_signatures)`.
/// Callers MUST run the independent kernel residue verifier on `redacted_pdf_bytes`
/// before returning any success receipt.
pub fn rewrite_redacted_pdf(
  source : @model.PdfFullSource,
  state : @model.PdfState,
  targets : Array[@model.RedactionTarget],
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> (Bytes, Array[Bytes]) raise @model.PdfError {
  @model.check_pdf_cancel(cancel)
  if source.security.is_encrypted {
    raise @model.UnsupportedConstruct(reason="encrypted PDF cannot be redacted")
  }
  if source.security.has_signatures {
    raise @model.PermissionDenied(detail="signed PDF forbids redaction")
  }
  if !source.security.can_modify_pages {
    raise @model.PermissionDenied(
      detail="PDF security permissions forbid redaction",
    )
  }
  validate_redaction_targets(state, targets)
  let all_secrets : Array[String] = []
  let text_secrets_by_page : Map[Int32, Array[String]] = Map([])
  let explicit_rects_by_page : Map[Int32, Array[@model.PdfRect]] = Map([])
  let image_targets_by_page : Map[Int32, Array[(String, @model.PdfRect?)]] = Map([],
  )
  for t in targets {
    match t {
      @model.TextMarker(page_index~, secret_text~, rect~) => {
        all_secrets.push(secret_text)
        match text_secrets_by_page.get(page_index) {
          Some(arr) => arr.push(secret_text)
          None => text_secrets_by_page[page_index] = [secret_text]
        }
        if rect is Some(r) {
          match explicit_rects_by_page.get(page_index) {
            Some(arr) => arr.push(r.normalized())
            None => explicit_rects_by_page[page_index] = [r.normalized()]
          }
        }
      }
      @model.ImageRegion(page_index~, image_name~, rect~) => {
        let clean_name = if image_name.has_prefix("/") {
          image_name[1:].to_owned()
        } else {
          image_name
        }
        match image_targets_by_page.get(page_index) {
          Some(arr) => arr.push((clean_name, rect))
          None => image_targets_by_page[page_index] = [(clean_name, rect)]
        }
      }
    }
  }
  let surviving = state.all_pages()
  let xobj_users = collect_page_xobj_users(source, surviving)
  let ctx : RedactCtx = {
    source,
    overrides: Map([]),
    next_synth_id: -1,
    candidate_sigs: [],
    xobj_users,
    cur_page_idx: 0,
    cancel,
  }
  let root_pages_ref = source.pages_root_ref
  let root_pages_orig = (source.resolve_object)(root_pages_ref)
  let root_pages_dict = match root_pages_orig {
    @model.Dict(entries) =>
      scrub_pdf_value_strings(@model.Dict(entries), all_secrets)
      .as_dict()
      .unwrap_or(entries)
    _ => [("Type", @model.Name("Pages"))]
  }
  let kids_arr : Array[@model.PdfValue] = []
  for p in surviving {
    kids_arr.push(@model.Ref(p.obj_ref))
  }
  // Every surviving leaf page materializes its own effective /Resources below,
  // so strip /Resources from the flattened root /Pages node to avoid retaining
  // replaced XObjects (e.g. redacted JPXDecode images) via inheritance.
  let clean_pages_dict = set_dict_entry(
    set_dict_entry(
      strip_dict_keys(root_pages_dict, ["Resources"]),
      "Kids",
      @model.Array(ReadOnlyArray::from_array(kids_arr)),
    ),
    "Count",
    @model.Int(surviving.length().to_int64()),
  )
  ctx.overrides[root_pages_ref.obj_num] = RawValue(
    @model.Dict(clean_pages_dict),
  )
  for p_idx in 0..<surviving.length() {
    @model.check_pdf_cancel(cancel)
    ctx.cur_page_idx = p_idx
    let page = surviving[p_idx]
    let page_orig = (source.resolve_object)(page.obj_ref)
    let mut page_dict = match page_orig {
      @model.Dict(entries) =>
        scrub_pdf_value_strings(@model.Dict(entries), all_secrets)
        .as_dict()
        .unwrap_or(entries)
      _ =>
        raise @model.InvalidObject(
          obj_num=page.obj_ref.obj_num,
          gen_num=page.obj_ref.gen_num,
          reason="page object is not a dictionary",
        )
    }
    page_dict = set_dict_entry(page_dict, "Parent", @model.Ref(root_pages_ref))
    if @model.dict_entries_get(page_dict, "MediaBox") is None {
      page_dict = set_dict_entry(
        page_dict,
        "MediaBox",
        @model.Array(
          ReadOnlyArray::from_array([
            @model.Real(page.media_box.llx),
            @model.Real(page.media_box.lly),
            @model.Real(page.media_box.urx),
            @model.Real(page.media_box.ury),
          ]),
        ),
      )
    }
    if @model.dict_entries_get(page_dict, "CropBox") is None {
      if page.crop_box is Some(cb) {
        page_dict = set_dict_entry(
          page_dict,
          "CropBox",
          @model.Array(
            ReadOnlyArray::from_array([
              @model.Real(cb.llx),
              @model.Real(cb.lly),
              @model.Real(cb.urx),
              @model.Real(cb.ury),
            ]),
          ),
        )
      }
    }
    if page.effective_rotate != 0 ||
      @model.dict_entries_get(page_dict, "Rotate") is Some(_) {
      page_dict = set_dict_entry(
        page_dict,
        "Rotate",
        @model.Int(page.effective_rotate.to_int64()),
      )
    }
    if @model.dict_entries_get(page_dict, "Resources") is None {
      if page.resources_ref is Some(rr) {
        page_dict = set_dict_entry(page_dict, "Resources", @model.Ref(rr))
      } else if page.resources_dict is Some(rd) {
        page_dict = set_dict_entry(
          page_dict,
          "Resources",
          scrub_pdf_value_strings(rd, all_secrets),
        )
      }
    }
    let page_secrets = match text_secrets_by_page.get(p_idx) {
      Some(s) => s
      None => []
    }
    let page_img_targets = match image_targets_by_page.get(p_idx) {
      Some(ts) => ts
      None => []
    }
    let eff_res = find_effective_resources(source, page, page_orig)
    for it in page_img_targets {
      let (target_name, _) = it
      let seen_res : Map[Int32, Bool] = Map([])
      if !image_xobject_exists_recursive(
          source, eff_res, target_name, 0, seen_res,
        ) {
        raise @model.InvalidTarget(
          reason="redaction image XObject '/\{target_name}' not found on page \{p_idx}",
        )
      }
    }
    let overlay_rects : Array[@model.PdfRect] = []
    if explicit_rects_by_page.get(p_idx) is Some(er) {
      for r in er {
        overlay_rects.push(r)
      }
    }
    let page_xobj_updates : Array[(String, @model.PdfObjRef)] = []
    let visited_forms : Map[Int32, Bool] = Map([])
    let invoked_img_names : Map[String, Bool] = Map([])
    let invoked_form_objs : Map[Int32, Bool] = Map([])
    if !page_secrets.is_empty() || !page_img_targets.is_empty() {
      let c_refs = extract_page_content_refs(source, page_orig)
      let mut overlay_attached = false
      let mut cur_ctm = Mat6::identity()
      let mut cur_stack : Array[Mat6] = []
      let new_c_refs : Array[@model.PdfObjRef] = []
      let mut any_content_replaced = false
      for cr in c_refs {
        let c_val = (source.resolve_object)(cr)
        guard c_val is @model.Stream(dict~, ..) else {
          new_c_refs.push(cr)
          continue
        }
        let decoded = (source.decode_stream)(c_val)
        let res = redact_stream_with_xobjects(
          ctx, decoded, eff_res, page_secrets, page_img_targets, cur_ctm, cur_stack,
          0, visited_forms, invoked_img_names, invoked_form_objs,
        )
        cur_ctm = res.end_ctm
        cur_stack = res.end_ctm_stack
        for u in res.xobj_updates {
          page_xobj_updates.push(u)
        }
        if res.changed {
          for b in res.boxes {
            overlay_rects.push(b)
          }
          let base_dict = strip_dict_keys(dict, [
            "Filter", "DecodeParms", "Length",
          ])
          let merged = if !overlay_attached && !overlay_rects.is_empty() {
            overlay_attached = true
            let ov = build_black_boxes_overlay(overlay_rects)
            let buf : Array[Byte] = Array(
              capacity=res.bytes.length() + ov.length(),
            )
            append_bytes(buf, res.bytes)
            append_bytes(buf, ov)
            Bytes::from_array(buf[:])
          } else {
            res.bytes
          }
          let synth_c = ctx.alloc_synth()
          ctx.overrides[synth_c.obj_num] = RawStream(
            dict=base_dict,
            data=merged,
          )
          new_c_refs.push(synth_c)
          any_content_replaced = true
        } else {
          new_c_refs.push(cr)
        }
      }
      if !overlay_attached &&
        !overlay_rects.is_empty() &&
        !new_c_refs.is_empty() {
        let last_idx = new_c_refs.length() - 1
        let last_ref = new_c_refs[last_idx]
        match ctx.overrides.get(last_ref.obj_num) {
          Some(RawStream(dict~, data~)) => {
            let ov = build_black_boxes_overlay(overlay_rects)
            let buf : Array[Byte] = Array(capacity=data.length() + ov.length())
            append_bytes(buf, data)
            append_bytes(buf, ov)
            ctx.overrides[last_ref.obj_num] = RawStream(
              dict~,
              data=Bytes::from_array(buf[:]),
            )
          }
          _ => {
            let c_val = (source.resolve_object)(last_ref)
            if c_val is @model.Stream(dict~, ..) {
              let decoded = (source.decode_stream)(c_val)
              let ov = build_black_boxes_overlay(overlay_rects)
              let buf : Array[Byte] = Array(
                capacity=decoded.length() + ov.length(),
              )
              append_bytes(buf, decoded)
              append_bytes(buf, ov)
              let synth_c = ctx.alloc_synth()
              ctx.overrides[synth_c.obj_num] = RawStream(
                dict=strip_dict_keys(dict, ["Filter", "DecodeParms", "Length"]),
                data=Bytes::from_array(buf[:]),
              )
              new_c_refs[last_idx] = synth_c
              any_content_replaced = true
            }
          }
        }
      }
      if any_content_replaced {
        if new_c_refs.length() == 1 {
          page_dict = set_dict_entry(
            page_dict,
            "Contents",
            @model.Ref(new_c_refs[0]),
          )
        } else {
          let arr : Array[@model.PdfValue] = Array(capacity=new_c_refs.length())
          for r in new_c_refs {
            arr.push(@model.Ref(r))
          }
          page_dict = set_dict_entry(
            page_dict,
            "Contents",
            @model.Array(ReadOnlyArray::from_array(arr)),
          )
        }
      }
      // Handle uninvoked /Form XObjects on this page when redacting text markers.
      let extra_forms = scrub_uninvoked_forms(
        ctx, eff_res, page_secrets, 0, visited_forms, invoked_form_objs,
      )
      for u in extra_forms {
        page_xobj_updates.push(u)
      }
      // Fallback for ImageRegion targets with no `/<name> Do` invocation in content/Form streams.
      if !page_img_targets.is_empty() {
        let top_xobjs = resolve_resources_xobjects(source, eff_res)
        for it in page_img_targets {
          let (target_name, target_rect) = it
          if invoked_img_names.contains(target_name) {
            continue
          }
          guard lookup_xobj_ref(top_xobjs, target_name) is Some(xref) else {
            continue
          }
          let xval = (source.resolve_object)(xref) catch { _ => continue }
          guard xval is @model.Stream(dict~, ..) &&
            @model.dict_entries_get(dict, "Subtype")
            is Some(@model.Name("Image")) else {
            continue
          }
          let in_place = !ctx.is_xobj_used_on_other_page(xref.obj_num)
          let (target_ref, did_scrub) = scrub_image_object_cloned(
            ctx,
            xref,
            [],
            target_rect,
            in_place~,
          )
          if did_scrub && !in_place {
            page_xobj_updates.push((target_name, target_ref))
          }
        }
      }
      if !page_xobj_updates.is_empty() {
        page_dict = set_dict_entry(
          page_dict,
          "Resources",
          apply_xobj_updates_to_resources(source, eff_res, page_xobj_updates),
        )
      }
    }
    // Scrub page /Annots (/Contents, /V, and /AP /N, /R, /D appearance streams).
    if scrub_page_annotations(ctx, page_orig, all_secrets) is Some(next_annots) {
      page_dict = set_dict_entry(page_dict, "Annots", next_annots)
    }
    ctx.overrides[page.obj_ref.obj_num] = RawValue(@model.Dict(page_dict))
  }
  // Scrub /Catalog (/Metadata XMP omitted if containing secrets) and /Info.
  let root_ref = source.trailer.root_ref
  let catalog_orig = (source.resolve_object)(root_ref)
  let mut catalog_dict = match catalog_orig {
    @model.Dict(entries) =>
      scrub_pdf_value_strings(@model.Dict(entries), all_secrets)
      .as_dict()
      .unwrap_or(entries)
    _ => [("Type", @model.Name("Catalog"))]
  }
  if @model.dict_entries_get(catalog_dict, "Metadata") is Some(meta_val) {
    let resolved_meta = resolve_value_full(source, meta_val)
    if resolved_meta is @model.Stream(..) {
      let decoded_meta = (source.decode_stream)(resolved_meta) catch {
        _ => b""
      }
      let meta_str = @model.pdf_bytes_to_string(decoded_meta)
      let (_, has_secret) = strip_secrets_from_string(meta_str, all_secrets)
      if has_secret {
        catalog_dict = strip_dict_keys(catalog_dict, ["Metadata"])
      }
    }
  }
  ctx.overrides[root_ref.obj_num] = RawValue(@model.Dict(catalog_dict))
  if source.trailer.info_ref is Some(info_ref) {
    let info_orig = (source.resolve_object)(info_ref) catch { _ => @model.Null }
    if info_orig is @model.Dict(_) {
      let scrubbed_info = scrub_pdf_value_strings(info_orig, all_secrets)
      ctx.overrides[info_ref.obj_num] = RawValue(scrubbed_info)
    }
  }
  // BFS reachability from /Root (and /Info if present) to drop ALL orphaned old objects.
  let reachable_order : Array[Int32] = []
  let ref_by_num : Map[Int32, @model.PdfObjRef] = Map([])
  let seen : Map[Int32, Bool] = Map([])
  let queue : Array[@model.PdfObjRef] = [root_ref]
  if source.trailer.info_ref is Some(ir) {
    queue.push(ir)
  }
  let mut q_idx = 0
  while q_idx < queue.length() {
    @model.check_pdf_cancel(cancel)
    let cur = queue[q_idx]
    q_idx += 1
    if seen.contains(cur.obj_num) {
      continue
    }
    seen[cur.obj_num] = true
    ref_by_num[cur.obj_num] = cur
    reachable_order.push(cur.obj_num)
    let eff_val : EmittedObj = match ctx.overrides.get(cur.obj_num) {
      Some(ov) => ov
      None => {
        let orig = (source.resolve_object)(cur) catch { _ => @model.Null }
        match orig {
          @model.Stream(dict~, byte_start~, byte_len~, ..) => {
            let is_meta = @model.dict_entries_get(dict, "Type")
              is Some(@model.Name("Metadata"))
            if is_meta && !all_secrets.is_empty() {
              let dec = (source.decode_stream)(orig) catch { _ => b"" }
              let s = @model.pdf_bytes_to_string(dec)
              let (cleaned, changed) = strip_secrets_from_string(s, all_secrets)
              if changed {
                let ov_stm = RawStream(
                  dict=strip_dict_keys(dict, ["Filter", "DecodeParms", "Length"]),
                  data=@model.string_to_utf8_bytes(cleaned),
                )
                ctx.overrides[cur.obj_num] = ov_stm
                ov_stm
              } else {
                RawStream(
                  dict~,
                  data=read_raw_stream_slice(
                    source.original_bytes,
                    byte_start,
                    byte_len,
                  ),
                )
              }
            } else {
              RawStream(
                dict~,
                data=read_raw_stream_slice(
                  source.original_bytes,
                  byte_start,
                  byte_len,
                ),
              )
            }
          }
          other => {
            let scrubbed = scrub_pdf_value_strings(other, all_secrets)
            if scrubbed != other {
              ctx.overrides[cur.obj_num] = RawValue(scrubbed)
            }
            RawValue(scrubbed)
          }
        }
      }
    }
    let child_refs : Array[@model.PdfObjRef] = []
    match eff_val {
      RawValue(v) => collect_refs_in_value(v, child_refs)
      RawStream(dict~, ..) =>
        for pair in dict {
          collect_refs_in_value(pair.1, child_refs)
        }
    }
    for cr in child_refs {
      if !seen.contains(cr.obj_num) {
        queue.push(cr)
      }
    }
  }
  // Only assert byte-absence for original image/mask streams dropped from the rewritten PDF
  // (shared XObjects intentionally retained on unredacted sibling pages/sites stay reachable).
  let scrubbed_sigs : Array[Bytes] = []
  for pair in ctx.candidate_sigs {
    let (orig_obj_num, sigs) = pair
    if orig_obj_num == -2147483647 || !seen.contains(orig_obj_num) {
      for s in sigs {
        scrubbed_sigs.push(s)
      }
    }
  }
  // Assign sequential fresh object numbers 1..M (Catalog=1, Pages=2).
  let obj_map : Map[Int32, Int32] = Map([])
  let ordered_old : Array[Int32] = []
  let mut next_num = 1
  obj_map[root_ref.obj_num] = next_num
  ordered_old.push(root_ref.obj_num)
  next_num += 1
  if !obj_map.contains(root_pages_ref.obj_num) {
    obj_map[root_pages_ref.obj_num] = next_num
    ordered_old.push(root_pages_ref.obj_num)
    next_num += 1
  }
  for old_num in reachable_order {
    if !obj_map.contains(old_num) {
      obj_map[old_num] = next_num
      ordered_old.push(old_num)
      next_num += 1
    }
  }
  let out : Array[Byte] = []
  append_ascii(out, "%PDF-1.7\n%")
  out.push(0xE2)
  out.push(0xE3)
  out.push(0xCF)
  out.push(0xD3)
  out.push(0x0A)
  let offsets : Array[Int32] = Array(capacity=ordered_old.length())
  for old_num in ordered_old {
    let new_num = match obj_map.get(old_num) {
      Some(n) => n
      None => continue
    }
    offsets.push(out.length())
    let eff_val : EmittedObj = match ctx.overrides.get(old_num) {
      Some(ov) => ov
      None => {
        let orig_ref = match ref_by_num.get(old_num) {
          Some(r) => r
          None => @model.PdfObjRef::{ obj_num: old_num, gen_num: 0, }
        }
        let orig = (source.resolve_object)(orig_ref) catch { _ => @model.Null }
        match orig {
          @model.Stream(dict~, byte_start~, byte_len~, ..) =>
            RawStream(
              dict~,
              data=read_raw_stream_slice(
                source.original_bytes,
                byte_start,
                byte_len,
              ),
            )
          other => RawValue(scrub_pdf_value_strings(other, all_secrets))
        }
      }
    }
    append_ascii(out, "\{new_num} 0 obj\n")
    match eff_val {
      RawValue(v) => {
        let remapped = remap_value_refs(v, obj_map)
        append_ascii(out, @model.serialize_pdf_value(remapped))
        append_ascii(out, "\nendobj\n")
      }
      RawStream(dict~, data~) => {
        let clean_dict = set_dict_entry(
          strip_dict_keys(dict, ["Length"]),
          "Length",
          @model.Int(data.length().to_int64()),
        )
        let remapped = remap_value_refs(@model.Dict(clean_dict), obj_map)
        append_ascii(out, @model.serialize_pdf_value(remapped))
        append_ascii(out, "\nstream\n")
        append_bytes(out, data)
        append_ascii(out, "\nendstream\nendobj\n")
      }
    }
  }
  let xref_offset = out.length()
  let total_objs = offsets.length() + 1
  append_ascii(out, "xref\n0 \{total_objs}\n0000000000 65535 f\r\n")
  for off in offsets {
    append_ascii(out, "\{pad_left_zero(off, 10)} 00000 n\r\n")
  }
  append_ascii(out, "trailer\n<< /Size \{total_objs} /Root 1 0 R")
  if source.trailer.info_ref is Some(ir) {
    if obj_map.get(ir.obj_num) is Some(new_info) {
      append_ascii(out, " /Info \{new_info} 0 R")
    }
  }
  append_ascii(out, " >>\nstartxref\n\{xref_offset}\n%%EOF\n")
  (Bytes::from_array(out[:]), scrubbed_sigs)
}
