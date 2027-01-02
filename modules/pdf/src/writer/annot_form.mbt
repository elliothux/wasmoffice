///|
/// Appearance stream generators and incremental object emitters for
/// page tree reorganization (`/Pages`), rotated-page annotations (`/AP /N`),
/// and interactive AcroForm fields (`/Tx`, `/Btn`, `/Ch` with `/AP /N`).

///|
fn utf8_str_bytes(s : String) -> Bytes {
  @model.string_to_utf8_bytes(s)
}

///|
fn build_form_xobject_bytes(
  width : Double,
  height : Double,
  content : String,
  include_ext_gstate~ : Bool = false,
  include_font~ : Bool = true,
) -> Bytes {
  let w = if width > 0.0 { width } else { 1.0 }
  let h = if height > 0.0 { height } else { 1.0 }
  let content_bytes = utf8_str_bytes(content)
  let res = StringBuilder()
  res.write_string("<<")
  if include_font {
    res.write_string(
      " /Font << /F1 << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >> >>",
    )
  }
  if include_ext_gstate {
    res.write_string(
      " /ExtGState << /GS1 << /Type /ExtGState /ca 0.35 /CA 1.0 >> >>",
    )
  }
  res.write_string(" >>")
  let hdr = "<< /Type /XObject /Subtype /Form /FormType 1 /BBox [0 0 \{@model.format_pdf_num(w)} \{@model.format_pdf_num(h)}] /Resources \{res.to_string()} /Length \{content_bytes.length()} >>\nstream\n"
  let out : Array[Byte] = Array(
    capacity=hdr.length() + content_bytes.length() + 16,
  )
  append_ascii(out, hdr)
  append_bytes(out, content_bytes)
  append_ascii(out, "\nendstream")
  Bytes::from_array(out[:])
}

///|
/// Generate a genuine `/AP /N` Form XObject appearance stream for an annotation.
/// When `page_rotate` is `90 | 180 | 270`, counter-rotates `FreeText` text so it
/// reads upright horizontally in displayed viewport coordinates.
pub fn build_annotation_ap_stream(
  annot : @model.PdfAnnotation,
  page_rotate~ : Int32 = 0,
) -> Bytes {
  let r = annot.rect.normalized()
  let w = (r.urx - r.llx).max(1.0)
  let h = (r.ury - r.lly).max(1.0)
  let (cr, cg, cb) = annot.color_rgb
  let rs = @model.format_pdf_num(cr)
  let gs = @model.format_pdf_num(cg)
  let bs = @model.format_pdf_num(cb)
  let ws = @model.format_pdf_num(w)
  let hs = @model.format_pdf_num(h)
  match annot.subtype {
    @model.Square => {
      let lw = 1.5.min(w / 4.0).min(h / 4.0).max(0.5)
      let half = lw / 2.0
      let iw = (w - lw).max(0.5)
      let ih = (h - lw).max(0.5)
      let body = "q \{rs} \{gs} \{bs} RG \{@model.format_pdf_num(lw)} w \{@model.format_pdf_num(half)} \{@model.format_pdf_num(half)} \{@model.format_pdf_num(iw)} \{@model.format_pdf_num(ih)} re S Q"
      build_form_xobject_bytes(w, h, body, include_font=false)
    }
    @model.Highlight => {
      let body = "q /GS1 gs \{rs} \{gs} \{bs} rg 0 0 \{ws} \{hs} re f Q"
      build_form_xobject_bytes(
        w,
        h,
        body,
        include_ext_gstate=true,
        include_font=false,
      )
    }
    @model.Text => {
      let inner_w = (w - 1.0).max(0.5)
      let inner_h = (h - 1.0).max(0.5)
      let body = StringBuilder()
      body.write_string(
        "q \{rs} \{gs} \{bs} rg 0.5 0.5 \{@model.format_pdf_num(inner_w)} \{@model.format_pdf_num(inner_h)} re f 0.2 0.2 0.2 RG 0.75 w 0.5 0.5 \{@model.format_pdf_num(inner_w)} \{@model.format_pdf_num(inner_h)} re S",
      )
      if h >= 10.0 && w >= 10.0 {
        let x1 = @model.format_pdf_num(w * 0.2)
        let x2 = @model.format_pdf_num(w * 0.8)
        let y1 = @model.format_pdf_num(h * 0.65)
        let y2 = @model.format_pdf_num(h * 0.4)
        body.write_string(
          " \{x1} \{y1} m \{x2} \{y1} l S \{x1} \{y2} m \{x2} \{y2} l S",
        )
      }
      body.write_string(" Q")
      build_form_xobject_bytes(w, h, body.to_string(), include_font=false)
    }
    @model.FreeText => {
      let norm_rot = (page_rotate % 360 + 360) % 360
      let (vh, text_cm) = match norm_rot {
        90 => (w, "0 1 -1 0 \{ws} 0 cm ")
        180 => (h, "-1 0 0 -1 \{ws} \{hs} cm ")
        270 => (w, "0 -1 1 0 0 \{hs} cm ")
        _ => (h, "")
      }
      let font_size = 10.0.min((vh - 4.0).max(6.0))
      let baseline_y = ((vh - font_size) * 0.5 + 1.5).max(2.0)
      let esc = @model.escape_pdf_content_ascii(annot.contents)
      let body = "q 1 1 1 rg 0.5 0.5 \{@model.format_pdf_num((w - 1.0).max(0.5))} \{@model.format_pdf_num((h - 1.0).max(0.5))} re f \{rs} \{gs} \{bs} RG 1 w 0.5 0.5 \{@model.format_pdf_num((w - 1.0).max(0.5))} \{@model.format_pdf_num((h - 1.0).max(0.5))} re S \{text_cm}BT /F1 \{@model.format_pdf_num(font_size)} Tf 0 0 0 rg 4 \{@model.format_pdf_num(baseline_y)} Td (\{esc}) Tj ET Q"
      build_form_xobject_bytes(w, h, body, include_font=true)
    }
  }
}

///|
/// Build a PDF annotation dictionary referencing its generated `/AP << /N ... >>` Form XObject.
pub fn build_annotation_dict_bytes(
  annot : @model.PdfAnnotation,
  page_ref : @model.PdfObjRef,
  ap_ref : @model.PdfObjRef,
) -> Bytes {
  let (cr, cg, cb) = annot.color_rgb
  let sb = StringBuilder()
  sb.write_string("<< /Type /Annot /Subtype /\{annot.subtype.to_pdf_name()}")
  sb.write_string(" /Rect \{@model.format_pdf_rect(annot.rect)}")
  sb.write_string(" /P \{page_ref.to_pdf_string()}")
  sb.write_string(" /Contents \{@model.format_pdf_string(annot.contents)}")
  sb.write_string(
    " /C [\{@model.format_pdf_num(cr)} \{@model.format_pdf_num(cg)} \{@model.format_pdf_num(cb)}]",
  )
  sb.write_string(" /F 4")
  match annot.subtype {
    @model.FreeText => sb.write_string(" /DA (0 0 0 rg /F1 10 Tf)")
    @model.Square => sb.write_string(" /BS << /W 1.5 >>")
    @model.Text => sb.write_string(" /Name /Note")
    @model.Highlight => {
      let nr = annot.rect.normalized()
      let x0 = @model.format_pdf_num(nr.llx)
      let y0 = @model.format_pdf_num(nr.lly)
      let x1 = @model.format_pdf_num(nr.urx)
      let y1 = @model.format_pdf_num(nr.ury)
      sb.write_string(
        " /QuadPoints [\{x0} \{y1} \{x1} \{y1} \{x0} \{y0} \{x1} \{y0}]",
      )
    }
  }
  sb.write_string(" /AP << /N \{ap_ref.to_pdf_string()} >> >>")
  let out : Array[Byte] = []
  append_ascii(out, sb.to_string())
  Bytes::from_array(out[:])
}

///|
/// Generate a genuine `/AP /N` Form XObject appearance stream for text or choice AcroForm fields.
pub fn build_text_field_ap_stream(
  rect : @model.PdfRect,
  value : String,
) -> Bytes {
  let r = rect.normalized()
  let w = (r.urx - r.llx).max(12.0)
  let h = (r.ury - r.lly).max(12.0)
  let font_size = 11.0.min((h * 0.62).max(6.0))
  let baseline_y = ((h - font_size) * 0.5 + 1.0).max(2.0)
  let esc = @model.escape_pdf_content_ascii(value)
  let body = "q 1 1 1 rg 0.5 0.5 \{@model.format_pdf_num(w - 1.0)} \{@model.format_pdf_num(h - 1.0)} re f 0.3 0.3 0.3 RG 0.75 w 0.5 0.5 \{@model.format_pdf_num(w - 1.0)} \{@model.format_pdf_num(h - 1.0)} re S BT /F1 \{@model.format_pdf_num(font_size)} Tf 0 0 0 rg 3 \{@model.format_pdf_num(baseline_y)} Td (\{esc}) Tj ET Q"
  build_form_xobject_bytes(w, h, body, include_font=true)
}

///|
/// Generate `/AP /N` Form XObject appearance stream pair (`on`, `off`) for `/Btn` fields.
pub fn build_button_ap_stream(
  rect : @model.PdfRect,
  checked : Bool,
  is_radio : Bool,
) -> Bytes {
  let r = rect.normalized()
  let w = (r.urx - r.llx).max(8.0)
  let h = (r.ury - r.lly).max(8.0)
  let iw = (w - 1.0).max(4.0)
  let ih = (h - 1.0).max(4.0)
  let sb = StringBuilder()
  sb.write_string(
    "q 1 1 1 rg 0.5 0.5 \{@model.format_pdf_num(iw)} \{@model.format_pdf_num(ih)} re f 0.2 0.2 0.2 RG 1 w 0.5 0.5 \{@model.format_pdf_num(iw)} \{@model.format_pdf_num(ih)} re S",
  )
  if checked {
    if is_radio {
      let qx = @model.format_pdf_num(w * 0.25)
      let qy = @model.format_pdf_num(h * 0.25)
      let qw = @model.format_pdf_num(w * 0.5)
      let qh = @model.format_pdf_num(h * 0.5)
      sb.write_string(" 0 0 0 rg \{qx} \{qy} \{qw} \{qh} re f")
    } else {
      let x1 = @model.format_pdf_num(w * 0.2)
      let y1 = @model.format_pdf_num(h * 0.5)
      let x2 = @model.format_pdf_num(w * 0.42)
      let y2 = @model.format_pdf_num(h * 0.24)
      let x3 = @model.format_pdf_num(w * 0.82)
      let y3 = @model.format_pdf_num(h * 0.78)
      sb.write_string(
        " 0 0 0 RG 1.8 w \{x1} \{y1} m \{x2} \{y2} l \{x3} \{y3} l S",
      )
    }
  }
  sb.write_string(" Q")
  build_form_xobject_bytes(w, h, sb.to_string(), include_font=false)
}

///|
fn raw_dict_or_err(
  resolve_raw_dict : (@model.PdfObjRef) -> @model.PdfRawDictResult,
  obj_ref : @model.PdfObjRef,
  label : String,
) -> Bytes raise @model.PdfError {
  match resolve_raw_dict(obj_ref) {
    @model.Found(bytes) => bytes
    @model.Missing =>
      raise @model.InvalidObject(
        obj_num=obj_ref.obj_num,
        gen_num=obj_ref.gen_num,
        reason="target \{label} object not found in source PDF",
      )
    @model.Corrupt(reason) =>
      raise @model.InvalidObject(
        obj_num=obj_ref.obj_num,
        gen_num=obj_ref.gen_num,
        reason~,
      )
  }
}

///|
fn build_updated_annots_array_raw(
  page_val : @model.PdfValue?,
  deleted_refs : Array[@model.PdfObjRef],
  added_refs : Array[@model.PdfObjRef],
  resolve_value : (@model.PdfObjRef) -> @model.PdfValue?,
) -> String {
  let items : Array[String] = []
  let existing_refs : Map[Int32, Bool] = Map([])
  let deleted_map : Map[Int32, Bool] = Map([])
  for dr in deleted_refs {
    deleted_map[dr.obj_num] = true
  }
  if page_val is Some(pv) {
    if pv.dict_get("Annots") is Some(av) {
      let resolved = match av {
        @model.Ref(ar) => resolve_value(ar)
        other => Some(other)
      }
      if resolved is Some(@model.Array(arr)) {
        for el in arr {
          match el {
            @model.Ref(r) =>
              if !deleted_map.contains(r.obj_num) {
                existing_refs[r.obj_num] = true
                items.push(r.to_pdf_string())
              }
            other => items.push(@model.serialize_pdf_value(other))
          }
        }
      }
    }
  }
  for ar in added_refs {
    if !existing_refs.contains(ar.obj_num) && !deleted_map.contains(ar.obj_num) {
      items.push(ar.to_pdf_string())
    }
  }
  let sb = StringBuilder()
  sb.write_char('[')
  for i in 0..<items.length() {
    if i > 0 {
      sb.write_char(' ')
    }
    sb.write_string(items[i])
  }
  sb.write_char(']')
  sb.to_string()
}

///|
fn find_widget_on_state(
  widget_val : @model.PdfValue?,
  fallback : String,
  resolve_value : (@model.PdfObjRef) -> @model.PdfValue?,
) -> String {
  guard widget_val is Some(wv) else { return fallback }
  guard wv.dict_get("AP") is Some(ap_raw) else { return fallback }
  let ap = match ap_raw {
    @model.Ref(r) => resolve_value(r)
    other => Some(other)
  }
  guard ap is Some(ap_dict) else { return fallback }
  guard ap_dict.dict_get("N") is Some(n_raw) else { return fallback }
  let n_val = match n_raw {
    @model.Ref(r) => resolve_value(r)
    other => Some(other)
  }
  guard n_val is Some(@model.Dict(entries)) else { return fallback }
  for pair in entries {
    if pair.0 != "Off" {
      return pair.0
    }
  }
  fallback
}

///|
/// Collect all modified/new indirect objects required to persist `state` incrementally.
/// Guarantees pre-flight validation of every target dictionary before emitting bytes.
pub fn collect_incremental_edit_objects(
  source : @model.PdfIncrementalSourceExt,
  state : @model.PdfState,
  start_obj_num : Int32,
  cancel : @base.CancellationToken,
) -> (Array[(@model.PdfObjRef, Bytes)], Int32) raise @model.PdfError {
  let mut next_obj = start_obj_num
  let alloc = () => {
    let n = next_obj
    next_obj += 1
    @model.PdfObjRef::{ obj_num: n, gen_num: 0, }
  }
  // Track per-page patches keyed by obj_num so multiple edits to one page merge cleanly.
  let page_remove_keys : Map[Int32, Array[String]] = Map([])
  let page_append_parts : Map[Int32, Array[String]] = Map([])
  let page_refs_by_num : Map[Int32, @model.PdfObjRef] = Map([])
  let ensure_page_patch = (pref : @model.PdfObjRef) => {
    if !page_refs_by_num.contains(pref.obj_num) {
      page_refs_by_num[pref.obj_num] = pref
      page_remove_keys[pref.obj_num] = []
      page_append_parts[pref.obj_num] = []
    }
  }
  let add_page_entry = (pref : @model.PdfObjRef, key : String, raw : String) => {
    ensure_page_patch(pref)
    if page_remove_keys.get(pref.obj_num) is Some(keys) {
      let mut exists = false
      for k in keys {
        if k == key {
          exists = true
          break
        }
      }
      if !exists {
        keys.push(key)
      }
    }
    if page_append_parts.get(pref.obj_num) is Some(parts) {
      parts.push(raw)
    }
  }
  let emitted : Array[(@model.PdfObjRef, Bytes)] = []
  let pages_changed = state.has_page_order_change()
  // 1. Dirty rotations.
  for item in state.dirty_pages() {
    @model.check_pdf_cancel(cancel)
    let (meta, rot) = item
    add_page_entry(meta.obj_ref, "Rotate", "/Rotate \{rot}")
  }
  // 2. Page tree reorganization (reorder / move / delete): re-emit root /Pages flatly
  //    and materialize inherited /MediaBox, /CropBox, /Rotate, /Resources on surviving leaves.
  if pages_changed {
    let surviving = state.all_pages()
    let kids_sb = StringBuilder()
    kids_sb.write_char('[')
    for i in 0..<surviving.length() {
      if i > 0 {
        kids_sb.write_char(' ')
      }
      kids_sb.write_string(surviving[i].obj_ref.to_pdf_string())
    }
    kids_sb.write_char(']')
    let root_pages_ref = source.pages_root_ref
    let raw_pages = raw_dict_or_err(
      source.resolve_raw_dict,
      root_pages_ref,
      "Pages",
    )
    let patched_pages = patch_dict_raw(
      raw_pages,
      root_pages_ref,
      ["Kids", "Count"],
      "/Kids \{kids_sb.to_string()} /Count \{surviving.length()}",
      require_type="Pages",
    )
    emitted.push((root_pages_ref, patched_pages))
    for page in surviving {
      @model.check_pdf_cancel(cancel)
      let pval = (source.resolve_value)(page.obj_ref)
      add_page_entry(
        page.obj_ref,
        "Parent",
        "/Parent \{root_pages_ref.to_pdf_string()}",
      )
      if pval is Some(pv) {
        if pv.dict_get("MediaBox") is None {
          add_page_entry(
            page.obj_ref,
            "MediaBox",
            "/MediaBox \{@model.format_pdf_rect(page.media_box)}",
          )
        }
        if pv.dict_get("CropBox") is None {
          if page.crop_box is Some(cb) {
            add_page_entry(
              page.obj_ref,
              "CropBox",
              "/CropBox \{@model.format_pdf_rect(cb)}",
            )
          }
        }
        if pv.dict_get("Rotate") is None && page.effective_rotate != 0 {
          add_page_entry(
            page.obj_ref,
            "Rotate",
            "/Rotate \{page.effective_rotate}",
          )
        }
        if pv.dict_get("Resources") is None {
          if page.resources_ref is Some(rr) {
            add_page_entry(
              page.obj_ref,
              "Resources",
              "/Resources \{rr.to_pdf_string()}",
            )
          } else if page.resources_dict is Some(rd) {
            add_page_entry(
              page.obj_ref,
              "Resources",
              "/Resources \{@model.serialize_pdf_value(rd)}",
            )
          }
        }
      }
    }
  }
  // 3. Annotations with matching /AP << /N <Form XObject> >> appearance streams.
  for set in state.dirty_annotation_pages() {
    @model.check_pdf_cancel(cancel)
    let added_refs : Array[@model.PdfObjRef] = []
    let page_rot = match state.page_by_id(set.page_id) {
      Some(pm) => pm.effective_rotate
      None => 0
    }
    for annot in set.annotations {
      let ap_ref = alloc()
      let ap_bytes = build_annotation_ap_stream(annot, page_rotate=page_rot)
      emitted.push((ap_ref, ap_bytes))
      let annot_ref = match annot.obj_ref {
        Some(existing) => existing
        None => {
          let r = alloc()
          added_refs.push(r)
          r
        }
      }
      let annot_bytes = build_annotation_dict_bytes(annot, set.page_ref, ap_ref)
      emitted.push((annot_ref, annot_bytes))
    }
    let page_val = (source.resolve_value)(set.page_ref)
    let annots_raw = build_updated_annots_array_raw(
      page_val,
      set.deleted_obj_refs,
      added_refs,
      source.resolve_value,
    )
    add_page_entry(set.page_ref, "Annots", "/Annots \{annots_raw}")
  }
  // Emit merged page patches sorted by obj_num.
  let patched_page_nums : Array[Int32] = []
  page_refs_by_num.each((k, _) => patched_page_nums.push(k))
  patched_page_nums.sort()
  for pnum in patched_page_nums {
    guard page_refs_by_num.get(pnum) is Some(pref) else { continue }
    let rkeys = match page_remove_keys.get(pnum) {
      Some(ks) => ks
      None => []
    }
    let parts = match page_append_parts.get(pnum) {
      Some(ps) => ps
      None => []
    }
    let raw_page = raw_dict_or_err(source.resolve_raw_dict, pref, "Page")
    let sb = StringBuilder()
    for i in 0..<parts.length() {
      if i > 0 {
        sb.write_char(' ')
      }
      sb.write_string(parts[i])
    }
    let patched = patch_dict_raw(
      raw_page,
      pref,
      rkeys,
      sb.to_string(),
      require_type="Page",
    )
    emitted.push((pref, patched))
  }
  // 4. Interactive AcroForm fills with matching /AP << /N <Form XObject> >> appearance streams.
  for entry in state.dirty_form_entries() {
    @model.check_pdf_cancel(cancel)
    let field = entry.field
    let val = entry.new_value
    let widget_rect = match field.rect {
      Some(r) => r
      None => @model.PdfRect::{ llx: 0.0, lly: 0.0, urx: 120.0, ury: 20.0, }
    }
    let is_split = !(field.widget_refs.length() == 1 &&
      field.widget_refs[0] == field.obj_ref)
    match field.field_type {
      @model.Text | @model.Choice => {
        let ap_ref = alloc()
        emitted.push((ap_ref, build_text_field_ap_stream(widget_rect, val)))
        let v_raw = "/V \{@model.format_pdf_string(val)}"
        let ap_raw = "/AP << /N \{ap_ref.to_pdf_string()} >>"
        let f_val = (source.resolve_value)(field.obj_ref)
        let has_da = match f_val {
          Some(fv) => fv.dict_get("DA") is Some(_)
          None => false
        }
        let da_raw = if has_da { "" } else { " /DA (/F1 11 Tf 0 g)" }
        let idx_raw = if field.field_type == @model.Choice {
          let mut found_idx : Int32? = None
          for i in 0..<field.options.length() {
            if field.options[i] == val {
              found_idx = Some(i)
              break
            }
          }
          match found_idx {
            Some(i) => " /I [\{i}]"
            None => ""
          }
        } else {
          ""
        }
        let remove_field_keys = if field.field_type == @model.Choice {
          ["V", "I"]
        } else {
          ["V"]
        }
        let remove_merged_keys = if field.field_type == @model.Choice {
          ["V", "AP", "I"]
        } else {
          ["V", "AP"]
        }
        if is_split {
          let raw_field = raw_dict_or_err(
            source.resolve_raw_dict,
            field.obj_ref,
            "AcroForm field",
          )
          emitted.push(
            (
              field.obj_ref,
              patch_dict_raw(
                raw_field,
                field.obj_ref,
                remove_field_keys,
                "\{v_raw}\{idx_raw}\{da_raw}",
              ),
            ),
          )
          for wr in field.widget_refs {
            let raw_w = raw_dict_or_err(
              source.resolve_raw_dict,
              wr,
              "AcroForm widget",
            )
            let w_rect = match (source.resolve_value)(wr) {
              Some(wv) =>
                match wv.dict_get("Rect") {
                  Some(rv) =>
                    match rv.as_rect() {
                      Some(r) => r
                      None => widget_rect
                    }
                  None => widget_rect
                }
              None => widget_rect
            }
            let wap_ref = alloc()
            emitted.push((wap_ref, build_text_field_ap_stream(w_rect, val)))
            emitted.push(
              (
                wr,
                patch_dict_raw(
                  raw_w,
                  wr,
                  ["AP"],
                  "/AP << /N \{wap_ref.to_pdf_string()} >>",
                ),
              ),
            )
          }
        } else {
          let raw_field = raw_dict_or_err(
            source.resolve_raw_dict,
            field.obj_ref,
            "AcroForm field",
          )
          emitted.push(
            (
              field.obj_ref,
              patch_dict_raw(
                raw_field,
                field.obj_ref,
                remove_merged_keys,
                "\{v_raw} \{ap_raw}\{idx_raw}\{da_raw}",
              ),
            ),
          )
        }
      }
      @model.Button => {
        let on_name = match field.on_state_name {
          Some(s) if !s.is_empty() => s
          _ => "Yes"
        }
        let state_name = @model.normalize_button_value(val, on_name)
        let on_ap_ref = alloc()
        let off_ap_ref = alloc()
        emitted.push(
          (on_ap_ref, build_button_ap_stream(widget_rect, true, field.is_radio)),
        )
        emitted.push(
          (
            off_ap_ref,
            build_button_ap_stream(widget_rect, false, field.is_radio),
          ),
        )
        let v_raw = "/V \{@model.format_pdf_name(state_name)}"
        if is_split {
          let raw_field = raw_dict_or_err(
            source.resolve_raw_dict,
            field.obj_ref,
            "AcroForm button",
          )
          emitted.push(
            (
              field.obj_ref,
              patch_dict_raw(raw_field, field.obj_ref, ["V"], v_raw),
            ),
          )
          for wr in field.widget_refs {
            let w_val = (source.resolve_value)(wr)
            let w_on = find_widget_on_state(
              w_val,
              on_name,
              source.resolve_value,
            )
            let w_as = if state_name == "Off" {
              "Off"
            } else if w_on == state_name || field.widget_refs.length() == 1 {
              w_on
            } else {
              "Off"
            }
            let raw_w = raw_dict_or_err(
              source.resolve_raw_dict,
              wr,
              "AcroForm button widget",
            )
            let w_ap = "/AP << /N << \{@model.format_pdf_name(w_on)} \{on_ap_ref.to_pdf_string()} /Off \{off_ap_ref.to_pdf_string()} >> >>"
            emitted.push(
              (
                wr,
                patch_dict_raw(
                  raw_w,
                  wr,
                  ["AS", "AP"],
                  "/AS \{@model.format_pdf_name(w_as)} \{w_ap}",
                ),
              ),
            )
          }
        } else {
          let raw_field = raw_dict_or_err(
            source.resolve_raw_dict,
            field.obj_ref,
            "AcroForm button",
          )
          let ap_raw = "/AP << /N << \{@model.format_pdf_name(on_name)} \{on_ap_ref.to_pdf_string()} /Off \{off_ap_ref.to_pdf_string()} >> >>"
          emitted.push(
            (
              field.obj_ref,
              patch_dict_raw(
                raw_field,
                field.obj_ref,
                ["V", "AS", "AP"],
                "\{v_raw} /AS \{@model.format_pdf_name(state_name)} \{ap_raw}",
              ),
            ),
          )
        }
      }
    }
  }
  (emitted, next_obj)
}
