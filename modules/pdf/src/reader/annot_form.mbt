///|
/// Lazy AcroForm and page annotation parsers for `PdfContainer`.
///
/// Reads only dictionaries and arrays; NEVER decodes `/Contents` or `/XObject` streams.

///|
fn PdfContainer::try_resolve(
  self : PdfContainer,
  val : @model.PdfValue,
  cancel : @base.CancellationToken,
) -> @model.PdfValue {
  self.resolve_value(val, cancel~) catch {
    _ => @model.Null
  }
}

///|
fn extract_btn_on_state(
  container : PdfContainer,
  ap_val : @model.PdfValue?,
  cancel : @base.CancellationToken,
) -> String? {
  guard ap_val is Some(v) else { return None }
  let ap = container.resolve_value(v, cancel~) catch { _ => return None }
  guard ap.dict_get("N") is Some(n_val) else { return None }
  let n_obj = container.resolve_value(n_val, cancel~) catch { _ => return None }
  guard n_obj is @model.Dict(entries) else { return None }
  for pair in entries {
    let (k, _) = pair
    if k != "Off" {
      return Some(k)
    }
  }
  None
}

///|
fn extract_form_options(
  container : PdfContainer,
  opt_val : @model.PdfValue?,
  cancel : @base.CancellationToken,
) -> ReadOnlyArray[String] {
  guard opt_val is Some(v) else { return [] }
  let resolved = container.resolve_value(v, cancel~) catch { _ => return [] }
  guard resolved is @model.Array(items) else { return [] }
  let out : Array[String] = []
  for item in items {
    let el = container.resolve_value(item, cancel~) catch { _ => continue }
    match el {
      @model.Str(b) => out.push(@model.pdf_bytes_to_string(b))
      @model.Array(pair) if pair.length() >= 1 => {
        let first = container.resolve_value(pair[0], cancel~) catch {
          _ => continue
        }
        if first is @model.Str(b) {
          out.push(@model.pdf_bytes_to_string(b))
        }
      }
      _ => ()
    }
  }
  ReadOnlyArray::from_array(out)
}

///|
fn extract_field_value_string(
  container : PdfContainer,
  v_opt : @model.PdfValue?,
  cancel : @base.CancellationToken,
) -> String? {
  guard v_opt is Some(raw) else { return None }
  let v = container.resolve_value(raw, cancel~) catch { _ => return None }
  match v {
    @model.Str(b) => Some(@model.pdf_bytes_to_string(b))
    @model.Name(s) => Some(s)
    @model.Null => Some("")
    _ => None
  }
}

///|
fn find_page_index_by_ref(
  pages : Array[@model.PdfPageMeta],
  page_ref : @model.PdfObjRef?,
) -> Int32? {
  guard page_ref is Some(target) else { return None }
  for i in 0..<pages.length() {
    if pages[i].obj_ref == target {
      return Some(i)
    }
  }
  None
}

///|
fn PdfContainer::parse_form_field_node(
  self : PdfContainer,
  node_val : @model.PdfValue,
  parent_name : String,
  inherited_ft : String?,
  inherited_ff : Int32,
  inherited_v : @model.PdfValue?,
  inherited_dv : @model.PdfValue?,
  inherited_opt : @model.PdfValue?,
  depth : Int32,
  visited : Map[Int32, Bool],
  out : Array[@model.PdfFormFieldInfo],
  cancel : @base.CancellationToken,
) -> Unit {
  if depth > self.limits.max_tree_depth || cancel.is_cancelled() {
    return
  }
  let node_ref : @model.PdfObjRef? = match node_val {
    @model.Ref(r) => {
      if visited.contains(r.obj_num) {
        return
      }
      visited[r.obj_num] = true
      Some(r)
    }
    _ => None
  }
  let dict = self.resolve_value(node_val, cancel~) catch { _ => return }
  let partial_name = match dict.dict_get("T") {
    Some(tv) =>
      match self.try_resolve(tv, cancel) {
        @model.Str(b) => Some(@model.pdf_bytes_to_string(b))
        _ => None
      }
    None => None
  }
  let qualified_name = match (parent_name.is_empty(), partial_name) {
    (true, Some(t)) => t
    (false, Some(t)) => "\{parent_name}.\{t}"
    (_, None) => parent_name
  }
  let ft_str = match dict.dict_get("FT") {
    Some(fv) =>
      match self.try_resolve(fv, cancel) {
        @model.Name(n) => Some(n)
        _ => inherited_ft
      }
    None => inherited_ft
  }
  let ff = match dict.dict_get("Ff") {
    Some(fv) =>
      match self.try_resolve(fv, cancel) {
        @model.Int(n) if n >= -2147483648L && n <= 2147483647L => n.to_int()
        _ => inherited_ff
      }
    None => inherited_ff
  }
  let cur_v = match dict.dict_get("V") {
    Some(v) => Some(v)
    None => inherited_v
  }
  let cur_dv = match dict.dict_get("DV") {
    Some(v) => Some(v)
    None => inherited_dv
  }
  let cur_opt = match dict.dict_get("Opt") {
    Some(v) => Some(v)
    None => inherited_opt
  }
  let kids_opt : ReadOnlyArray[@model.PdfValue]? = match dict.dict_get("Kids") {
    Some(kv) =>
      match self.try_resolve(kv, cancel) {
        @model.Array(arr) => Some(arr)
        _ => None
      }
    None => None
  }
  // Check whether kids are child sub-fields (have /T) vs pure widget annotations (no /T).
  let mut has_named_child_fields = false
  let widget_refs : Array[@model.PdfObjRef] = []
  let mut first_widget_rect : @model.PdfRect? = None
  let mut first_widget_page_ref : @model.PdfObjRef? = None
  let mut first_widget_on_state : String? = None
  if kids_opt is Some(kids) {
    for kid in kids {
      let kid_dict = self.resolve_value(kid, cancel~) catch { _ => continue }
      if kid_dict.dict_get("T") is Some(_) {
        has_named_child_fields = true
      } else if kid is @model.Ref(kr) {
        widget_refs.push(kr)
        if first_widget_rect is None {
          if kid_dict.dict_get("Rect") is Some(rv) {
            first_widget_rect = self.try_resolve(rv, cancel).as_rect()
          }
        }
        if first_widget_page_ref is None {
          if kid_dict.dict_get("P") is Some(@model.Ref(pr)) {
            first_widget_page_ref = Some(pr)
          }
        }
        if first_widget_on_state is None {
          first_widget_on_state = extract_btn_on_state(
            self,
            kid_dict.dict_get("AP"),
            cancel,
          )
        }
      }
    }
  }
  if has_named_child_fields && kids_opt is Some(kids) {
    for kid in kids {
      self.parse_form_field_node(
        kid,
        qualified_name,
        ft_str,
        ff,
        cur_v,
        cur_dv,
        cur_opt,
        depth + 1,
        visited,
        out,
        cancel,
      )
    }
    return
  }
  // Terminal field (merged widget-field dict or field with pure widget /Kids).
  guard node_ref is Some(fref) && !qualified_name.is_empty() else { return }
  guard ft_str is Some(ft_name) else { return }
  guard @model.PdfFormFieldKind::from_pdf_name(ft_name) is Some(kind) else {
    return
  }
  let merged_rect = match dict.dict_get("Rect") {
    Some(rv) => self.try_resolve(rv, cancel).as_rect()
    None => first_widget_rect
  }
  let merged_page_ref : @model.PdfObjRef? = match dict.dict_get("P") {
    Some(@model.Ref(pr)) => Some(pr)
    _ => first_widget_page_ref
  }
  let merged_widgets : ReadOnlyArray[@model.PdfObjRef] = if widget_refs.is_empty() {
    [fref]
  } else {
    ReadOnlyArray::from_array(widget_refs)
  }
  let on_state = if kind == @model.Button {
    match extract_btn_on_state(self, dict.dict_get("AP"), cancel) {
      Some(s) => Some(s)
      None =>
        match first_widget_on_state {
          Some(s) => Some(s)
          None => Some("Yes")
        }
    }
  } else {
    None
  }
  let raw_val = match extract_field_value_string(self, cur_v, cancel) {
    Some(s) => s
    None =>
      if kind == @model.Button {
        match dict.dict_get("AS") {
          Some(asv) =>
            match self.try_resolve(asv, cancel) {
              @model.Name(s) => s
              _ => "Off"
            }
          None => "Off"
        }
      } else {
        ""
      }
  }
  let default_value = extract_field_value_string(self, cur_dv, cancel)
  let options = if kind == @model.Choice {
    extract_form_options(self, cur_opt, cancel)
  } else {
    []
  }
  out.push({
    name: qualified_name,
    field_type: kind,
    value: raw_val,
    default_value,
    options,
    obj_ref: fref,
    widget_refs: merged_widgets,
    rect: merged_rect,
    page_index: find_page_index_by_ref(self.pages, merged_page_ref),
    page_obj_ref: merged_page_ref,
    on_state_name: on_state,
    read_only: (ff & 1) != 0,
    required: (ff & 2) != 0,
    is_radio: kind == @model.Button && (ff & (1 << 15)) != 0,
    is_pushbutton: kind == @model.Button && (ff & (1 << 16)) != 0,
    flags: ff,
  })
}

///|
/// Parse all interactive AcroForm fields (`/FT /Tx`, `/Btn`, `/Ch`) under `/Root /AcroForm /Fields`.
fn PdfContainer::parse_acroform_fields(
  self : PdfContainer,
  catalog : @model.PdfValue,
  cancel : @base.CancellationToken,
) -> (Array[@model.PdfFormFieldInfo], @model.PdfObjRef?) {
  let out : Array[@model.PdfFormFieldInfo] = []
  let af_ref : @model.PdfObjRef? = match catalog.dict_get("AcroForm") {
    Some(@model.Ref(r)) => Some(r)
    _ => None
  }
  guard catalog.dict_get("AcroForm") is Some(af_val) else {
    return (out, af_ref)
  }
  let af = self.resolve_value(af_val, cancel~) catch {
    _ => return (out, af_ref)
  }
  guard af.dict_get("Fields") is Some(fields_val) else { return (out, af_ref) }
  let fields = self.resolve_value(fields_val, cancel~) catch {
    _ => return (out, af_ref)
  }
  guard fields is @model.Array(items) else { return (out, af_ref) }
  let visited : Map[Int32, Bool] = Map([])
  for item in items {
    self.parse_form_field_node(
      item,
      "",
      None,
      0,
      None,
      None,
      None,
      0,
      visited,
      out,
      cancel,
    )
  }
  (out, af_ref)
}

///|
fn parse_annot_color(
  container : PdfContainer,
  c_opt : @model.PdfValue?,
  subtype : @model.PdfAnnotSubtype,
  cancel : @base.CancellationToken,
) -> (Double, Double, Double) {
  guard c_opt is Some(v) else { return subtype.default_color_rgb() }
  let resolved = container.resolve_value(v, cancel~) catch {
    _ => return subtype.default_color_rgb()
  }
  match resolved {
    @model.Array(items) if items.length() >= 3 =>
      match (items[0].as_number(), items[1].as_number(), items[2].as_number()) {
        (Some(r), Some(g), Some(b)) => (r, g, b)
        _ => subtype.default_color_rgb()
      }
    _ => subtype.default_color_rgb()
  }
}

///|
/// Parse supported annotations (`Text`, `FreeText`, `Square`, `Highlight`) on every page.
fn PdfContainer::parse_all_page_annotations(
  self : PdfContainer,
  pages : Array[@model.PdfPageMeta],
  cancel : @base.CancellationToken,
) -> (Array[(UInt64, ReadOnlyArray[@model.PdfAnnotation])], UInt32) {
  let result : Array[(UInt64, ReadOnlyArray[@model.PdfAnnotation])] = []
  let mut next_id : UInt32 = 1U
  for page in pages {
    let page_dict = self.resolve_object(page.obj_ref, cancel~) catch {
      _ => continue
    }
    guard page_dict.dict_get("Annots") is Some(annots_val) else { continue }
    let annots = self.resolve_value(annots_val, cancel~) catch { _ => continue }
    guard annots is @model.Array(items) else { continue }
    let box = @model.page_effective_box(page)
    let page_list : Array[@model.PdfAnnotation] = []
    for item in items {
      let obj_ref : @model.PdfObjRef? = match item {
        @model.Ref(r) => Some(r)
        _ => None
      }
      let annot = self.resolve_value(item, cancel~) catch { _ => continue }
      guard annot.dict_get("Subtype") is Some(sv) else { continue }
      let sub_name = match self.try_resolve(sv, cancel) {
        @model.Name(s) => s
        _ => continue
      }
      guard @model.PdfAnnotSubtype::from_pdf_name(sub_name) is Some(subtype) else {
        continue
      }
      guard annot.dict_get("Rect") is Some(rv) else { continue }
      guard self.try_resolve(rv, cancel).as_rect() is Some(user_rect) else {
        continue
      }
      let contents = match annot.dict_get("Contents") {
        Some(cv) =>
          match self.try_resolve(cv, cancel) {
            @model.Str(b) => @model.pdf_bytes_to_string(b)
            _ => ""
          }
        None => ""
      }
      let color_rgb = parse_annot_color(
        self,
        annot.dict_get("C"),
        subtype,
        cancel,
      )
      let vis_rect = @model.user_space_to_visual_rect(
        user_rect,
        box,
        page.effective_rotate,
      )
      page_list.push({
        id: next_id,
        page_id: page.page_id,
        obj_ref,
        subtype,
        rect: user_rect.normalized(),
        visual_rect: vis_rect,
        contents,
        color_rgb,
      })
      next_id += 1U
    }
    if !page_list.is_empty() {
      result.push((page.page_id.value(), ReadOnlyArray::from_array(page_list)))
    }
  }
  (result, next_id)
}

///|
/// Return the root `/Pages` indirect object reference.
pub fn PdfContainer::pages_root_ref(self : PdfContainer) -> @model.PdfObjRef {
  self.pages_root_ref
}

///|
/// Return the `/AcroForm` indirect object reference, if present.
pub fn PdfContainer::acroform_ref(self : PdfContainer) -> @model.PdfObjRef? {
  self.acroform_ref
}

///|
/// Return the configured `PdfLimits`.
pub fn PdfContainer::limits(self : PdfContainer) -> @model.PdfLimits {
  self.limits
}

///|
/// Return all live (`InUse` or `Compressed`) object references from the xref table, sorted by `obj_num`.
pub fn PdfContainer::all_live_obj_refs(
  self : PdfContainer,
) -> Array[@model.PdfObjRef] {
  let out : Array[@model.PdfObjRef] = []
  self.xref.entries.each((obj_num, entry) => {
    match entry {
      InUse(gen_num~, ..) => out.push({ obj_num, gen_num, })
      Compressed(..) => out.push({ obj_num, gen_num: 0, })
      Free => ()
    }
  })
  out.sort_by((a, b) => a.obj_num.compare(b.obj_num))
  out
}

///|
/// Return a decoupled extended source handle for incremental writes covering
/// page reorganization, annotations, and AcroForm fields.
pub fn PdfContainer::to_incremental_source_ext(
  self : PdfContainer,
) -> @model.PdfIncrementalSourceExt {
  {
    base: self.to_incremental_source(),
    pages_root_ref: self.pages_root_ref,
    acroform_ref: self.acroform_ref,
    resolve_value: r => Some(self.resolve_object(r)) catch { _ => None },
    resolve_raw_dict: r => self.resolve_raw_dict(r),
  }
}

///|
/// Return a decoupled full-rewrite source handle for irreversible redaction.
pub fn PdfContainer::to_full_source(
  self : PdfContainer,
) -> @model.PdfFullSource {
  {
    original_bytes: self.bytes,
    trailer: self.trailer,
    security: self.security,
    source_version: self.source_version,
    pages_root_ref: self.pages_root_ref,
    resolve_object: r => self.resolve_object(r),
    decode_stream: v => self.decode_stream(v),
    resolve_raw_dict: r => self.resolve_raw_dict(r),
  }
}
