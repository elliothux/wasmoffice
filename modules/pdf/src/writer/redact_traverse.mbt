///|
/// Recursive Form XObject, Image/SMask/Mask cloning, and page `/Annots` scrubbing
/// for irreversible physical redaction (`OP-PDF-004`).

///|
priv enum EmittedObj {
  RawValue(@model.PdfValue)
  RawStream(dict~ : Array[(String, @model.PdfValue)], data~ : Bytes)
}

///|
priv struct RedactCtx {
  source : @model.PdfFullSource
  overrides : Map[Int32, EmittedObj]
  mut next_synth_id : Int32
  candidate_sigs : Array[(Int32, Array[Bytes])]
  // Maps XObject obj_num -> set of page indices that actually invoke it via `Do`.
  xobj_users : Map[Int32, Map[Int32, Bool]]
  mut cur_page_idx : Int32
  cancel : @base.CancellationToken
}

///|
fn RedactCtx::is_xobj_used_on_other_page(
  self : RedactCtx,
  xobj_num : Int32,
) -> Bool {
  guard self.xobj_users.get(xobj_num) is Some(pages) else { return false }
  let mut other = false
  pages.each((pi, _) => if pi != self.cur_page_idx { other = true })
  other
}

///|
fn collect_page_xobj_users(
  source : @model.PdfFullSource,
  surviving : Array[@model.PdfPageMeta],
) -> Map[Int32, Map[Int32, Bool]] {
  let users : Map[Int32, Map[Int32, Bool]] = Map([])
  let record = (obj_num : Int32, p_idx : Int32) => {
    match users.get(obj_num) {
      Some(m) => m[p_idx] = true
      None => {
        let m : Map[Int32, Bool] = Map([])
        m[p_idx] = true
        users[obj_num] = m
      }
    }
  }
  fn walk_stream(
    decoded : Bytes,
    base_res : @model.PdfValue?,
    p_idx : Int32,
    depth : Int32,
    visited : Map[Int32, Bool],
  ) -> Unit {
    if depth >= 32 {
      return
    }
    let parsed = redact_content_stream_ex(decoded, [])
    let xobjs = resolve_resources_xobjects(source, base_res)
    for ds in parsed.do_sites {
      guard lookup_xobj_ref(xobjs, ds.name) is Some(xref) else { continue }
      record(xref.obj_num, p_idx)
      let xval = (source.resolve_object)(xref) catch { _ => continue }
      guard xval is @model.Stream(dict~, ..) &&
        @model.dict_entries_get(dict, "Subtype") is Some(@model.Name("Form")) &&
        !visited.contains(xref.obj_num) else {
        continue
      }
      visited[xref.obj_num] = true
      let form_dec = (source.decode_stream)(xval) catch {
        _ => {
          visited.remove(xref.obj_num)
          continue
        }
      }
      let form_res = match @model.dict_entries_get(dict, "Resources") {
        Some(fr) => Some(fr)
        None => base_res
      }
      walk_stream(form_dec, form_res, p_idx, depth + 1, visited)
      visited.remove(xref.obj_num)
    }
  }
  for p_idx in 0..<surviving.length() {
    let page = surviving[p_idx]
    let page_orig = (source.resolve_object)(page.obj_ref) catch {
      _ => continue
    }
    let eff_res = find_effective_resources(source, page, page_orig)
    let c_refs = extract_page_content_refs(source, page_orig)
    let visited : Map[Int32, Bool] = Map([])
    for cr in c_refs {
      let c_val = (source.resolve_object)(cr) catch { _ => continue }
      guard c_val is @model.Stream(..) else { continue }
      let decoded = (source.decode_stream)(c_val) catch { _ => continue }
      walk_stream(decoded, eff_res, p_idx, 0, visited)
    }
  }
  users
}

///|
fn RedactCtx::alloc_synth(self : RedactCtx) -> @model.PdfObjRef {
  let id = self.next_synth_id
  self.next_synth_id -= 1
  { obj_num: id, gen_num: 0, }
}

///|
fn is_inverted_decode(dict : Array[(String, @model.PdfValue)]) -> Bool {
  guard @model.dict_entries_get(dict, "Decode") is Some(@model.Array(arr)) &&
    arr.length() >= 2 else {
    return false
  }
  match (arr[0].as_number(), arr[1].as_number()) {
    (Some(d0), Some(d1)) => d0 > d1
    _ => false
  }
}

///|
fn resolve_resources_xobjects(
  source : @model.PdfFullSource,
  res_val : @model.PdfValue?,
) -> Array[(String, @model.PdfValue)] {
  guard res_val is Some(rv) else { return [] }
  let res_dict = resolve_value_full(source, rv)
  guard res_dict.dict_get("XObject") is Some(xv) else { return [] }
  match resolve_value_full(source, xv) {
    @model.Dict(entries) => entries
    _ => []
  }
}

///|
fn apply_xobj_updates_to_resources(
  source : @model.PdfFullSource,
  base_res : @model.PdfValue?,
  updates : Array[(String, @model.PdfObjRef)],
) -> @model.PdfValue {
  let res_entries : Array[(String, @model.PdfValue)] = match base_res {
    Some(rv) =>
      match resolve_value_full(source, rv) {
        @model.Dict(es) => es.copy()
        _ => []
      }
    None => []
  }
  let mut xobj_entries = resolve_resources_xobjects(source, base_res).copy()
  for pair in updates {
    xobj_entries = set_dict_entry(xobj_entries, pair.0, @model.Ref(pair.1))
  }
  @model.Dict(set_dict_entry(res_entries, "XObject", @model.Dict(xobj_entries)))
}

///|
fn fresh_xobj_name(
  existing : Array[(String, @model.PdfValue)],
  used : Array[(String, @model.PdfObjRef)],
  base_name : String,
) -> String {
  let mut k = 1
  for ;; {
    let cand = "\{base_name}_r\{k}"
    let mut taken = false
    for pair in existing {
      if pair.0 == cand {
        taken = true
        break
      }
    }
    if !taken {
      for pair in used {
        if pair.0 == cand {
          taken = true
          break
        }
      }
    }
    if !taken {
      return cand
    }
    k += 1
  }
}

///|
fn scrub_aux_mask_cloned(
  ctx : RedactCtx,
  mask_entry : @model.PdfValue,
  unit_rects : Array[@model.PdfRect],
  is_smask : Bool,
) -> @model.PdfValue? raise @model.PdfError {
  let orig_ref : @model.PdfObjRef? = match mask_entry {
    @model.Ref(r) => Some(r)
    _ => None
  }
  let resolved = resolve_value_full(ctx.source, mask_entry)
  guard resolved is @model.Stream(dict~, ..) else { return None }
  // Fail closed if a soft/explicit mask on a partially redacted image cannot be decoded.
  let decoded = (ctx.source.decode_stream)(resolved)
  let mw = match @model.dict_entries_get(dict, "Width") {
    Some(@model.Int(w)) if w > 0L => w.to_int()
    _ => 1
  }
  let mh = match @model.dict_entries_get(dict, "Height") {
    Some(@model.Int(h)) if h > 0L => h.to_int()
    _ => 1
  }
  let mbpc = match @model.dict_entries_get(dict, "BitsPerComponent") {
    Some(@model.Int(b)) if b > 0L => b.to_int()
    _ => 8
  }
  let inv = is_inverted_decode(dict)
  // SMask: opaque alpha is 1.0 (0xFF for default Decode [0 1], 0x00 for [1 0]),
  // pairing with RGB 0,0,0 for a solid opaque black box with zero silhouette leakage.
  // Explicit Image /Mask: painted sample is Decode 0 (0x00 for [0 1], 0xFF for [1 0]).
  let fill_one = if is_smask { !inv } else { inv }
  let (scrubbed_mask, mask_sigs) = scrub_mask_pixels(
    decoded, mw, mh, mbpc, unit_rects, fill_one,
  )
  let synth_ref = ctx.alloc_synth()
  let clean_dict = strip_dict_keys(
    dict,
    if is_smask {
      ["Filter", "DecodeParms", "Length", "Matte"]
    } else {
      ["Filter", "DecodeParms", "Length"]
    },
  )
  ctx.overrides[synth_ref.obj_num] = RawStream(
    dict=clean_dict,
    data=scrubbed_mask,
  )
  if orig_ref is Some(r) && !mask_sigs.is_empty() {
    ctx.candidate_sigs.push((r.obj_num, mask_sigs))
  }
  Some(@model.Ref(synth_ref))
}

///|
fn scrub_image_object_cloned(
  ctx : RedactCtx,
  img_ref : @model.PdfObjRef,
  unit_rects : Array[@model.PdfRect],
  fallback_rect : @model.PdfRect?,
  in_place~ : Bool = false,
) -> (@model.PdfObjRef, Bool) raise @model.PdfError {
  let xval = (ctx.source.resolve_object)(img_ref)
  guard xval is @model.Stream(dict~, byte_start~, byte_len~, ..) else {
    return (img_ref, false)
  }
  let width = match @model.dict_entries_get(dict, "Width") {
    Some(@model.Int(w)) if w > 0L => w.to_int()
    _ => 1
  }
  let height = match @model.dict_entries_get(dict, "Height") {
    Some(@model.Int(h)) if h > 0L => h.to_int()
    _ => 1
  }
  let bpc = match @model.dict_entries_get(dict, "BitsPerComponent") {
    Some(@model.Int(b)) if b > 0L => b.to_int()
    _ => 8
  }
  let (comps, cs_name) = image_colorspace_components(ctx.source, dict)
  let raw_compressed = read_raw_stream_slice(
    ctx.source.original_bytes,
    byte_start,
    byte_len,
  )
  let mut is_full = false
  if !unit_rects.is_empty() {
    for u in unit_rects {
      if is_full_unit_rect(u) {
        is_full = true
        break
      }
    }
  } else if fallback_rect is None {
    is_full = true
  }
  let dec_res : Result[Bytes, @model.PdfError] = Ok(
    (ctx.source.decode_stream)(xval),
  ) catch {
    err => Err(err)
  }
  match dec_res {
    Ok(decoded) => {
      let (scrubbed_data, eff_units, sigs) = scrub_image_pixels_at_units(
        decoded, width, height, comps, bpc, unit_rects, fallback_rect,
      )
      if eff_units.is_empty() {
        return (img_ref, false)
      }
      let all_sigs : Array[Bytes] = sigs.copy()
      if is_full && raw_compressed.length() >= 4 {
        all_sigs.push(raw_compressed)
      }
      let mut clean_dict = strip_dict_keys(dict, [
        "Filter", "DecodeParms", "Length",
      ])
      if is_full {
        // Also collect signatures from dropped /SMask / /Mask streams when unshared.
        if @model.dict_entries_get(dict, "SMask") is Some(sm_raw) {
          let sm_ref = match sm_raw {
            @model.Ref(r) => Some(r)
            _ => None
          }
          let sm_val = resolve_value_full(ctx.source, sm_raw)
          if sm_val is @model.Stream(..) {
            let sm_dec = (ctx.source.decode_stream)(sm_val) catch { _ => b"" }
            if sm_ref is Some(sr) && sm_dec.length() >= 4 {
              ctx.candidate_sigs.push((sr.obj_num, [sm_dec]))
            }
          }
        }
        clean_dict = strip_dict_keys(clean_dict, ["SMask", "Mask"])
      } else {
        if @model.dict_entries_get(dict, "SMask") is Some(sm_raw) {
          if scrub_aux_mask_cloned(ctx, sm_raw, eff_units, true) is Some(new_sm) {
            clean_dict = set_dict_entry(clean_dict, "SMask", new_sm)
          }
        }
        if @model.dict_entries_get(dict, "Mask") is Some(m_raw) {
          if scrub_aux_mask_cloned(ctx, m_raw, eff_units, false) is Some(new_m) {
            clean_dict = set_dict_entry(clean_dict, "Mask", new_m)
          }
        }
      }
      let target_ref = if in_place { img_ref } else { ctx.alloc_synth() }
      ctx.overrides[target_ref.obj_num] = RawStream(
        dict=clean_dict,
        data=scrubbed_data,
      )
      if !all_sigs.is_empty() {
        ctx.candidate_sigs.push(
          (if in_place { -2147483647 } else { img_ref.obj_num }, all_sigs),
        )
      }
      (target_ref, true)
    }
    Err(err) =>
      if is_full {
        let all_sigs : Array[Bytes] = []
        if raw_compressed.length() >= 4 {
          all_sigs.push(raw_compressed)
        }
        let pixel_len = width * height * comps
        let black : Array[Byte] = Array(capacity=pixel_len)
        if comps == 4 {
          for _ in 0..<(width * height) {
            black.push(0)
            black.push(0)
            black.push(0)
            black.push(0xFF)
          }
        } else {
          for _ in 0..<pixel_len {
            black.push(0)
          }
        }
        let mut clean_dict = strip_dict_keys(dict, [
          "Filter", "DecodeParms", "Length", "SMask", "Mask", "ColorSpace", "BitsPerComponent",
        ])
        clean_dict = set_dict_entry(
          clean_dict,
          "ColorSpace",
          @model.Name(cs_name),
        )
        clean_dict = set_dict_entry(
          clean_dict,
          "BitsPerComponent",
          @model.Int(8L),
        )
        let target_ref = if in_place { img_ref } else { ctx.alloc_synth() }
        ctx.overrides[target_ref.obj_num] = RawStream(
          dict=clean_dict,
          data=Bytes::from_array(black[:]),
        )
        if !all_sigs.is_empty() {
          ctx.candidate_sigs.push(
            (if in_place { -2147483647 } else { img_ref.obj_num }, all_sigs),
          )
        }
        (target_ref, true)
      } else {
        raise err
      }
  }
}

///|
fn lookup_xobj_ref(
  entries : Array[(String, @model.PdfValue)],
  name : String,
) -> @model.PdfObjRef? {
  match @model.dict_entries_get(entries, name) {
    Some(@model.Ref(r)) => Some(r)
    _ => None
  }
}

///|
fn compute_site_unit_rects(
  img_targets : Array[(String, @model.PdfRect?)],
  xname : String,
  ctm : Mat6,
) -> Array[@model.PdfRect] {
  let out : Array[@model.PdfRect] = []
  for it in img_targets {
    if it.0 != xname {
      continue
    }
    match it.1 {
      None => out.push({ llx: 0.0, lly: 0.0, urx: 1.0, ury: 1.0, })
      Some(user_rect) =>
        if user_rect_to_unit_rect(user_rect, ctm) is Some(ur) {
          out.push(ur)
        }
    }
  }
  out
}

///|
fn unit_rect_lists_eq(
  a : Array[@model.PdfRect],
  b : Array[@model.PdfRect],
) -> Bool {
  if a.length() != b.length() {
    return false
  }
  for i in 0..<a.length() {
    if a[i] != b[i] {
      return false
    }
  }
  true
}

///|
priv struct StreamRedactOutcome {
  bytes : Bytes
  boxes : Array[@model.PdfRect]
  xobj_updates : Array[(String, @model.PdfObjRef)]
  changed : Bool
  end_ctm : Mat6
  end_ctm_stack : Array[Mat6]
}

///|
fn redact_stream_with_xobjects(
  ctx : RedactCtx,
  decoded : Bytes,
  base_res : @model.PdfValue?,
  page_secrets : Array[String],
  img_targets : Array[(String, @model.PdfRect?)],
  ctm_in : Mat6,
  ctm_stack_in : Array[Mat6],
  depth : Int32,
  visited_forms : Map[Int32, Bool],
  invoked_img_names : Map[String, Bool],
  invoked_form_objs : Map[Int32, Bool],
) -> StreamRedactOutcome raise @model.PdfError {
  @model.check_pdf_cancel(ctx.cancel)
  let parsed = redact_content_stream_ex(
    decoded,
    page_secrets,
    ctm_in~,
    ctm_stack_in~,
  )
  let xobj_entries = resolve_resources_xobjects(ctx.source, base_res)
  let do_renames : Map[Int32, String] = Map([])
  let xobj_updates : Array[(String, @model.PdfObjRef)] = []
  let mut any_xobj_changed = false
  // Group `Do` sites by resource name so shared names with mixed hit/miss sites get cloned per site.
  let sites_by_name : Map[String, Array[DoSite]] = Map([])
  let name_order : Array[String] = []
  for ds in parsed.do_sites {
    match sites_by_name.get(ds.name) {
      Some(arr) => arr.push(ds)
      None => {
        name_order.push(ds.name)
        sites_by_name[ds.name] = [ds]
      }
    }
  }
  for xname in name_order {
    guard sites_by_name.get(xname) is Some(sites) else { continue }
    guard lookup_xobj_ref(xobj_entries, xname) is Some(xref) else { continue }
    let xval = (ctx.source.resolve_object)(xref) catch { _ => continue }
    guard xval is @model.Stream(dict~, ..) else { continue }
    match @model.dict_entries_get(dict, "Subtype") {
      Some(@model.Name("Image")) => {
        invoked_img_names[xname] = true
        if img_targets.is_empty() {
          continue
        }
        let mut has_target = false
        for it in img_targets {
          if it.0 == xname {
            has_target = true
            break
          }
        }
        if !has_target {
          continue
        }
        let site_hits : Array[(Int32, Array[@model.PdfRect])] = []
        let mut miss_count = 0
        for ds in sites {
          let units = compute_site_unit_rects(img_targets, xname, ds.ctm)
          if units.is_empty() {
            miss_count += 1
          } else {
            site_hits.push((ds.site_idx, units))
          }
        }
        if site_hits.is_empty() {
          continue
        }
        let mut all_same = miss_count == 0
        let first_units = site_hits[0].1
        for sh in site_hits {
          if !unit_rect_lists_eq(sh.1, first_units) {
            all_same = false
            break
          }
        }
        if all_same {
          let in_place = !ctx.is_xobj_used_on_other_page(xref.obj_num)
          let (target_ref, did_scrub) = scrub_image_object_cloned(
            ctx,
            xref,
            first_units,
            None,
            in_place~,
          )
          if did_scrub && !in_place {
            xobj_updates.push((xname, target_ref))
            any_xobj_changed = true
          }
        } else {
          for sh in site_hits {
            let (sidx, units) = sh
            let (cloned_ref, did_scrub) = scrub_image_object_cloned(
              ctx,
              xref,
              units,
              None,
            )
            if did_scrub {
              let rname = fresh_xobj_name(xobj_entries, xobj_updates, xname)
              xobj_updates.push((rname, cloned_ref))
              do_renames[sidx] = rname
              any_xobj_changed = true
            }
          }
        }
      }
      Some(@model.Name("Form")) => {
        invoked_form_objs[xref.obj_num] = true
        if depth >= 32 || visited_forms.contains(xref.obj_num) {
          continue
        }
        if page_secrets.is_empty() && img_targets.is_empty() {
          continue
        }
        let form_decoded = (ctx.source.decode_stream)(xval) catch {
          _ => continue
        }
        let form_mat = mat6_from_pdf_value(
          @model.dict_entries_get(dict, "Matrix"),
        )
        let form_res = match @model.dict_entries_get(dict, "Resources") {
          Some(fr) => Some(fr)
          None => base_res
        }
        let form_results : Array[(Int32, @model.PdfObjRef?)] = []
        visited_forms[xref.obj_num] = true
        let extra_nested = if @model.dict_entries_get(dict, "Resources")
          is Some(own_res) {
          scrub_uninvoked_forms(
            ctx,
            Some(own_res),
            page_secrets,
            depth + 1,
            visited_forms,
            invoked_form_objs,
          )
        } else {
          []
        }
        for ds in sites {
          let sub_res = redact_stream_with_xobjects(
            ctx,
            form_decoded,
            form_res,
            page_secrets,
            img_targets,
            form_mat.mul(ds.ctm),
            [],
            depth + 1,
            visited_forms,
            invoked_img_names,
            invoked_form_objs,
          )
          let combined_updates = sub_res.xobj_updates.copy()
          for u in extra_nested {
            combined_updates.push(u)
          }
          if sub_res.changed || !combined_updates.is_empty() {
            let ov = build_black_boxes_overlay(sub_res.boxes)
            let buf : Array[Byte] = Array(
              capacity=sub_res.bytes.length() + ov.length(),
            )
            append_bytes(buf, sub_res.bytes)
            append_bytes(buf, ov)
            let mut clean_dict = strip_dict_keys(dict, [
              "Filter", "DecodeParms", "Length",
            ])
            if !combined_updates.is_empty() {
              clean_dict = set_dict_entry(
                clean_dict,
                "Resources",
                apply_xobj_updates_to_resources(
                  ctx.source,
                  form_res,
                  combined_updates,
                ),
              )
            }
            // Text redaction is global across all pages, so overwrite text-only
            // Form XObjects in place (even if referenced via a shared /Resources dict).
            let target_ref = if combined_updates.is_empty() {
              xref
            } else {
              ctx.alloc_synth()
            }
            ctx.overrides[target_ref.obj_num] = RawStream(
              dict=clean_dict,
              data=Bytes::from_array(buf[:]),
            )
            form_results.push((ds.site_idx, Some(target_ref)))
          } else {
            form_results.push((ds.site_idx, None))
          }
          if img_targets.is_empty() {
            // Text-only redaction yields identical output for every invocation of this Form.
            let first_opt = form_results[0].1
            for k in 1..<sites.length() {
              form_results.push((sites[k].site_idx, first_opt))
            }
            break
          }
        }
        visited_forms.remove(xref.obj_num)
        let mut any_form_changed = false
        let mut all_changed = true
        for fr in form_results {
          if fr.1 is Some(_) {
            any_form_changed = true
          } else {
            all_changed = false
          }
        }
        if any_form_changed {
          if all_changed && img_targets.is_empty() {
            if form_results[0].1 is Some(first_ref) && first_ref != xref {
              xobj_updates.push((xname, first_ref))
              any_xobj_changed = true
            }
          } else if all_changed && form_results.length() == 1 {
            if form_results[0].1 is Some(only_ref) && only_ref != xref {
              xobj_updates.push((xname, only_ref))
              any_xobj_changed = true
            }
          } else {
            for fr in form_results {
              if fr.1 is Some(fref) && fref != xref {
                let rname = fresh_xobj_name(xobj_entries, xobj_updates, xname)
                xobj_updates.push((rname, fref))
                do_renames[fr.0] = rname
                any_xobj_changed = true
              }
            }
          }
        }
      }
      _ => ()
    }
  }
  let changed = parsed.text_changed ||
    !do_renames.is_empty() ||
    any_xobj_changed
  let out_bytes = if parsed.text_changed || !do_renames.is_empty() {
    assemble_content_stream(parsed.stmts, do_renames)
  } else {
    decoded
  }
  {
    bytes: out_bytes,
    boxes: parsed.boxes,
    xobj_updates,
    changed,
    end_ctm: parsed.end_ctm,
    end_ctm_stack: parsed.end_ctm_stack,
  }
}

///|
/// Ensure any uninvoked `/Form` XObjects reachable from `base_res` are also scrubbed
/// for `page_secrets` so no secret survives inside an unreferenced or indirectly named Form.
fn scrub_uninvoked_forms(
  ctx : RedactCtx,
  base_res : @model.PdfValue?,
  page_secrets : Array[String],
  depth : Int32,
  visited : Map[Int32, Bool],
  invoked_form_objs : Map[Int32, Bool],
) -> Array[(String, @model.PdfObjRef)] raise @model.PdfError {
  if page_secrets.is_empty() || depth >= 32 {
    return []
  }
  let updates : Array[(String, @model.PdfObjRef)] = []
  let xobj_entries = resolve_resources_xobjects(ctx.source, base_res)
  for pair in xobj_entries {
    let (xname, xraw) = pair
    guard xraw is @model.Ref(xref) else { continue }
    if invoked_form_objs.contains(xref.obj_num) ||
      visited.contains(xref.obj_num) {
      continue
    }
    let xval = (ctx.source.resolve_object)(xref) catch { _ => continue }
    guard xval is @model.Stream(dict~, ..) &&
      @model.dict_entries_get(dict, "Subtype") is Some(@model.Name("Form")) else {
      continue
    }
    visited[xref.obj_num] = true
    let form_res = match @model.dict_entries_get(dict, "Resources") {
      Some(fr) => Some(fr)
      None => base_res
    }
    let nested_updates = scrub_uninvoked_forms(
      ctx,
      form_res,
      page_secrets,
      depth + 1,
      visited,
      invoked_form_objs,
    )
    let decoded = (ctx.source.decode_stream)(xval) catch {
      _ => {
        visited.remove(xref.obj_num)
        continue
      }
    }
    let parsed = redact_content_stream_ex(decoded, page_secrets)
    visited.remove(xref.obj_num)
    if parsed.text_changed || !nested_updates.is_empty() {
      let body = if parsed.text_changed {
        let b = assemble_content_stream(parsed.stmts, Map([]))
        let ov = build_black_boxes_overlay(parsed.boxes)
        let buf : Array[Byte] = Array(capacity=b.length() + ov.length())
        append_bytes(buf, b)
        append_bytes(buf, ov)
        Bytes::from_array(buf[:])
      } else {
        decoded
      }
      let mut clean_dict = strip_dict_keys(dict, [
        "Filter", "DecodeParms", "Length",
      ])
      if !nested_updates.is_empty() {
        clean_dict = set_dict_entry(
          clean_dict,
          "Resources",
          apply_xobj_updates_to_resources(ctx.source, form_res, nested_updates),
        )
      }
      let synth_ref = ctx.alloc_synth()
      ctx.overrides[synth_ref.obj_num] = RawStream(dict=clean_dict, data=body)
      updates.push((xname, synth_ref))
    }
  }
  updates
}
