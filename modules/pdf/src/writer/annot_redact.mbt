///|
/// Annotation appearance-stream (`/AP /N`, `/R`, `/D`) scrubbing and recursive
/// image XObject lookup helpers for physical redaction (`OP-PDF-004`).

///|
fn scrub_ap_entry(
  ctx : RedactCtx,
  ap_val : @model.PdfValue,
  page_secrets : Array[String],
) -> (@model.PdfValue, Bool) raise @model.PdfError {
  let resolved = resolve_value_full(ctx.source, ap_val)
  match resolved {
    @model.Stream(dict~, ..) => {
      let decoded = (ctx.source.decode_stream)(resolved) catch {
        _ => return (ap_val, false)
      }
      let form_res = @model.dict_entries_get(dict, "Resources")
      let visited : Map[Int32, Bool] = Map([])
      let invoked_imgs : Map[String, Bool] = Map([])
      let invoked_forms : Map[Int32, Bool] = Map([])
      let sub = redact_stream_with_xobjects(
        ctx,
        decoded,
        form_res,
        page_secrets,
        [],
        Mat6::identity(),
        [],
        0,
        visited,
        invoked_imgs,
        invoked_forms,
      )
      let extra_form_updates = scrub_uninvoked_forms(
        ctx, form_res, page_secrets, 0, visited, invoked_forms,
      )
      let all_updates = sub.xobj_updates.copy()
      for u in extra_form_updates {
        all_updates.push(u)
      }
      if !sub.changed && all_updates.is_empty() {
        return (ap_val, false)
      }
      let ov = build_black_boxes_overlay(sub.boxes)
      let buf : Array[Byte] = Array(capacity=sub.bytes.length() + ov.length())
      append_bytes(buf, sub.bytes)
      append_bytes(buf, ov)
      let mut clean_dict = strip_dict_keys(dict, [
        "Filter", "DecodeParms", "Length",
      ])
      if !all_updates.is_empty() {
        clean_dict = set_dict_entry(
          clean_dict,
          "Resources",
          apply_xobj_updates_to_resources(ctx.source, form_res, all_updates),
        )
      }
      let synth_ref = ctx.alloc_synth()
      ctx.overrides[synth_ref.obj_num] = RawStream(
        dict=clean_dict,
        data=Bytes::from_array(buf[:]),
      )
      (@model.Ref(synth_ref), true)
    }
    @model.Dict(entries) => {
      let mut changed = false
      let out : Array[(String, @model.PdfValue)] = Array(
        capacity=entries.length(),
      )
      for pair in entries {
        let (next_v, c) = scrub_ap_entry(ctx, pair.1, page_secrets)
        if c {
          changed = true
        }
        out.push((pair.0, next_v))
      }
      if changed {
        (@model.Dict(out), true)
      } else {
        (ap_val, false)
      }
    }
    _ => (ap_val, false)
  }
}

///|
/// Scrub page `/Annots` entries (`/Contents`, `/V`, and `/AP /N`, `/R`, `/D` appearance streams).
/// Returns an updated direct `/Annots` array value when any inline annotation dict changed.
fn scrub_page_annotations(
  ctx : RedactCtx,
  page_orig : @model.PdfValue,
  page_secrets : Array[String],
) -> @model.PdfValue? raise @model.PdfError {
  if page_secrets.is_empty() {
    return None
  }
  guard page_orig.dict_get("Annots") is Some(annots_raw) else { return None }
  let annots_ref : @model.PdfObjRef? = match annots_raw {
    @model.Ref(r) => Some(r)
    _ => None
  }
  let annots_val = resolve_value_full(ctx.source, annots_raw)
  guard annots_val is @model.Array(items) else { return None }
  let next_items : Array[@model.PdfValue] = Array(capacity=items.length())
  let mut array_changed = false
  for item in items {
    let annot_ref : @model.PdfObjRef? = match item {
      @model.Ref(r) => Some(r)
      _ => None
    }
    let annot_val = resolve_value_full(ctx.source, item)
    guard annot_val is @model.Dict(entries) else {
      next_items.push(item)
      continue
    }
    let mut dict = scrub_pdf_value_strings(@model.Dict(entries), page_secrets)
      .as_dict()
      .unwrap_or(entries)
    let mut changed = @model.Dict(dict) != @model.Dict(entries)
    if @model.dict_entries_get(dict, "AP") is Some(ap_raw) {
      let ap_val = resolve_value_full(ctx.source, ap_raw)
      if ap_val is @model.Dict(ap_entries) {
        let mut ap_changed = false
        let next_ap : Array[(String, @model.PdfValue)] = Array(
          capacity=ap_entries.length(),
        )
        for pair in ap_entries {
          if pair.0 == "N" || pair.0 == "R" || pair.0 == "D" {
            let (next_v, c) = scrub_ap_entry(ctx, pair.1, page_secrets)
            if c {
              ap_changed = true
            }
            next_ap.push((pair.0, next_v))
          } else {
            next_ap.push(pair)
          }
        }
        if ap_changed {
          dict = set_dict_entry(dict, "AP", @model.Dict(next_ap))
          changed = true
        }
      }
    }
    if changed {
      if annot_ref is Some(r) {
        ctx.overrides[r.obj_num] = RawValue(@model.Dict(dict))
        next_items.push(item)
      } else {
        array_changed = true
        next_items.push(@model.Dict(dict))
      }
    } else {
      next_items.push(item)
    }
  }
  if array_changed {
    let next_arr = @model.Array(ReadOnlyArray::from_array(next_items))
    match annots_ref {
      Some(ar) => {
        ctx.overrides[ar.obj_num] = RawValue(next_arr)
        None
      }
      None => Some(next_arr)
    }
  } else {
    None
  }
}

///|
/// Verify whether `target_name` exists as an `/Image` XObject in `base_res` or any nested `/Form`.
fn image_xobject_exists_recursive(
  source : @model.PdfFullSource,
  base_res : @model.PdfValue?,
  target_name : String,
  depth : Int32,
  visited : Map[Int32, Bool],
) -> Bool {
  if depth >= 32 {
    return false
  }
  let xobjs = resolve_resources_xobjects(source, base_res)
  for pair in xobjs {
    let (xname, xraw) = pair
    guard xraw is @model.Ref(xref) else { continue }
    let xval = (source.resolve_object)(xref) catch { _ => continue }
    guard xval is @model.Stream(dict~, ..) else { continue }
    match @model.dict_entries_get(dict, "Subtype") {
      Some(@model.Name("Image")) if xname == target_name => return true
      Some(@model.Name("Form")) if !visited.contains(xref.obj_num) => {
        visited[xref.obj_num] = true
        let form_res = @model.dict_entries_get(dict, "Resources")
        if image_xobject_exists_recursive(
            source,
            form_res,
            target_name,
            depth + 1,
            visited,
          ) {
          return true
        }
      }
      _ => ()
    }
  }
  false
}
