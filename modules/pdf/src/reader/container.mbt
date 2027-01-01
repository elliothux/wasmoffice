///|
/// Lazy byte-slice PDF container opening trailer, xref, security/signature metadata,
/// and `/Pages` tree WITHOUT decoding any `/Contents` or `/XObject` image streams.

///|
/// Opened PDF container supporting on-demand object resolution and stream decoding.
struct PdfContainer {
  bytes : Bytes
  trailer : @model.PdfTrailerMeta
  xref : XrefTable
  security : @model.PdfSecurityInfo
  limits : @model.PdfLimits
  metrics : @model.PdfOpenMetrics
  object_cache : Map[Int32, @model.PdfValue]
  raw_dict_cache : Map[Int32, Bytes]
  objstm_cache : Map[Int32, Map[Int32, (Bytes, Int32, Int32)]]
  resolving : Map[Int32, Bool]
  pages : Array[@model.PdfPageMeta]
  source_version : @base.VersionId
  doc_id : UInt64
}

///|
/// Lazily open a PDF document from immutable in-memory bytes.
/// Leaves `decoded_content_streams == 0` and `decoded_image_streams == 0`.
pub fn PdfContainer::open_bytes(
  bytes : Bytes,
  limits~ : @model.PdfLimits = @model.PdfLimits::default(),
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
  source_version~ : @base.VersionId = @base.VersionId::new(1UL),
  doc_id~ : UInt64 = 1UL,
) -> PdfContainer raise @model.PdfError {
  @model.check_pdf_cancel(cancel)
  let metrics = @model.PdfOpenMetrics::new()
  let (pdf_offset, header_version) = find_pdf_header(
    bytes,
    limits.max_header_scan,
  )
  let startxref = find_startxref(bytes, pdf_offset)
  let xref = parse_xref_chain(
    bytes, pdf_offset, startxref, limits, metrics, cancel,
  )
  let root_ref = match
    @model.dict_entries_get(xref.latest_trailer_dict, "Root") {
    Some(@model.Ref(r)) => r
    _ =>
      raise @model.InvalidXref(reason="trailer missing valid /Root reference")
  }
  let info_ref = match
    @model.dict_entries_get(xref.latest_trailer_dict, "Info") {
    Some(@model.Ref(r)) => Some(r)
    _ => None
  }
  let trailer_size = match
    @model.dict_entries_get(xref.latest_trailer_dict, "Size") {
    Some(@model.Int(s64)) if s64 > 0L && s64 <= 2147483647L => {
      let s = s64.to_int()
      if s > xref.max_obj_num + 1 {
        s
      } else {
        xref.max_obj_num + 1
      }
    }
    _ => xref.max_obj_num + 1
  }
  let trailer : @model.PdfTrailerMeta = {
    root_ref,
    info_ref,
    id_raw: xref.latest_trailer_raw_id,
    size: trailer_size,
    last_startxref: xref.last_startxref,
    xref_style: xref.latest_style,
    is_hybrid: xref.is_hybrid,
    pdf_offset,
    header_version,
  }
  let init_sec = @model.PdfSecurityInfo::unrestricted()
  let container : PdfContainer = {
    bytes,
    trailer,
    xref,
    security: init_sec,
    limits,
    metrics,
    object_cache: Map([]),
    raw_dict_cache: Map([]),
    objstm_cache: Map([]),
    resolving: Map([]),
    pages: [],
    source_version,
    doc_id,
  }
  let (is_encrypted, enc_detail) = container.detect_encryption(cancel)
  let catalog_try = Ok(container.resolve_object(root_ref, cancel~)) catch {
    err => Err(err)
  }
  let catalog = match catalog_try {
    Ok(val) => val
    Err(err) =>
      if is_encrypted {
        raise @model.UnsupportedConstruct(
          reason="encrypted PDF cannot be read without decryption",
        )
      } else {
        raise err
      }
  }
  let (has_sig_cat, sig_count_cat, doc_mdp_perm) = container.detect_catalog_signatures(
    catalog, cancel,
  )
  let pages_root_ref = match catalog.dict_get("Pages") {
    Some(@model.Ref(r)) => r
    _ =>
      if is_encrypted {
        raise @model.UnsupportedConstruct(
          reason="encrypted PDF cannot be read without decryption",
        )
      } else {
        raise @model.InvalidObject(
          obj_num=root_ref.obj_num,
          gen_num=root_ref.gen_num,
          reason="catalog missing /Pages reference",
        )
      }
  }
  let pages : Array[@model.PdfPageMeta] = []
  let visited_nodes : Map[Int32, Bool] = Map([])
  let page_sig_count = container.traverse_pages(
    pages_root_ref,
    None,
    None,
    None,
    0,
    None,
    0,
    visited_nodes,
    pages,
    cancel,
  ) catch {
    err =>
      if is_encrypted {
        raise @model.UnsupportedConstruct(
          reason="encrypted PDF cannot be read without decryption",
        )
      } else {
        raise err
      }
  }
  let total_sigs = sig_count_cat + page_sig_count
  let has_signatures = has_sig_cat || total_sigs > 0 || doc_mdp_perm is Some(_)
  let can_modify_pages = !is_encrypted && !has_signatures
  let security : @model.PdfSecurityInfo = {
    is_encrypted,
    encryption_detail: enc_detail,
    has_signatures,
    signature_count: total_sigs,
    doc_mdp_perm,
    can_modify_pages,
  }
  { ..container, security, pages, }
}

///|
fn PdfContainer::detect_encryption(
  self : PdfContainer,
  cancel : @base.CancellationToken,
) -> (Bool, String?) {
  match @model.dict_entries_get(self.xref.latest_trailer_dict, "Encrypt") {
    None | Some(@model.Null) => (false, None)
    Some(enc_val) => {
      let detail = try {
        let resolved = self.resolve_value(enc_val, cancel~)
        let filt = match resolved.dict_get("Filter") {
          Some(@model.Name(s)) => s
          _ => "Unknown"
        }
        let v_part = match resolved.dict_get("V") {
          Some(@model.Int(v)) => " V=\{v}"
          _ => ""
        }
        let r_part = match resolved.dict_get("R") {
          Some(@model.Int(r)) => " R=\{r}"
          _ => ""
        }
        Some("/Filter /\{filt}\{v_part}\{r_part}")
      } catch {
        _ => Some("encrypted trailer entry")
      }
      (true, detail)
    }
  }
}

///|
fn PdfContainer::detect_catalog_signatures(
  self : PdfContainer,
  catalog : @model.PdfValue,
  cancel : @base.CancellationToken,
) -> (Bool, Int32, Int32?) {
  let mut has_sig = false
  let mut sig_count = 0
  let mut doc_mdp : Int32? = None
  // Check /Perms -> /DocMDP and /UR3.
  match catalog.dict_get("Perms") {
    Some(perms_val) => {
      let resolved_perms = self.resolve_value(perms_val, cancel~) catch {
        _ => @model.Null
      }
      if resolved_perms.dict_get("DocMDP") is Some(mdp_val) {
        has_sig = true
        sig_count += 1
        let sig_dict = self.resolve_value(mdp_val, cancel~) catch {
          _ => @model.Null
        }
        if sig_dict.dict_get("Reference") is Some(refs_val) {
          let resolved_refs = self.resolve_value(refs_val, cancel~) catch {
            _ => @model.Null
          }
          if resolved_refs is @model.Array(ref_items) {
            for item in ref_items {
              let ref_dict = self.resolve_value(item, cancel~) catch {
                _ => @model.Null
              }
              if ref_dict.dict_get("TransformMethod")
                is Some(@model.Name("DocMDP")) &&
                ref_dict.dict_get("TransformParams") is Some(tp_val) {
                let tp = self.resolve_value(tp_val, cancel~) catch {
                  _ => @model.Null
                }
                if tp.dict_get("P") is Some(@model.Int(p)) && p >= 1L && p <= 3L {
                  doc_mdp = Some(p.to_int())
                }
              }
            }
          }
        }
      }
      if resolved_perms.dict_get("UR3") is Some(_) {
        has_sig = true
        sig_count += 1
      }
    }
    None => ()
  }
  // Check /AcroForm -> /SigFlags and /Fields tree.
  match catalog.dict_get("AcroForm") {
    Some(af_val) => {
      let af = self.resolve_value(af_val, cancel~) catch { _ => @model.Null }
      match af.dict_get("SigFlags") {
        Some(@model.Int(flags)) if (flags & 1L) != 0L => has_sig = true
        _ => ()
      }
      if af.dict_get("Fields") is Some(fields_val) {
        let fields = self.resolve_value(fields_val, cancel~) catch {
          _ => @model.Null
        }
        if fields is @model.Array(items) {
          let visited : Map[Int32, Bool] = Map([])
          let count = self.count_sig_fields(items, None, 0, visited, cancel)
          sig_count += count
          if count > 0 {
            has_sig = true
          }
        }
      }
    }
    None => ()
  }
  (has_sig, sig_count, doc_mdp)
}

///|
fn PdfContainer::count_sig_fields(
  self : PdfContainer,
  fields : ReadOnlyArray[@model.PdfValue],
  inherited_ft : String?,
  depth : Int32,
  visited : Map[Int32, Bool],
  cancel : @base.CancellationToken,
) -> Int32 {
  if depth > self.limits.max_tree_depth || cancel.is_cancelled() {
    return 0
  }
  let mut count = 0
  for field_val in fields {
    if field_val is @model.Ref(r) {
      if visited.contains(r.obj_num) {
        continue
      }
      visited[r.obj_num] = true
    }
    let field = self.resolve_value(field_val, cancel~) catch { _ => continue }
    let ft = match field.dict_get("FT") {
      Some(@model.Name(name)) => Some(name)
      _ => inherited_ft
    }
    if ft == Some("Sig") {
      if field.dict_get("V") is Some(v_val) {
        let v_res = self.resolve_value(v_val, cancel~) catch {
          _ => @model.Null
        }
        if !(v_res is @model.Null) {
          count += 1
        }
      } else if field.dict_get("ByteRange") is Some(_) {
        count += 1
      }
    }
    if field.dict_get("Kids") is Some(kids_val) {
      let kids = self.resolve_value(kids_val, cancel~) catch {
        _ => @model.Null
      }
      if kids is @model.Array(kid_items) {
        count += self.count_sig_fields(
          kid_items,
          ft,
          depth + 1,
          visited,
          cancel,
        )
      }
    }
  }
  count
}

///|
fn PdfContainer::count_page_sig_widgets(
  self : PdfContainer,
  page_dict : @model.PdfValue,
  cancel : @base.CancellationToken,
) -> Int32 {
  match page_dict.dict_get("Annots") {
    None => 0
    Some(annots_val) => {
      let annots = self.resolve_value(annots_val, cancel~) catch {
        _ => return 0
      }
      guard annots is @model.Array(items) else { return 0 }
      let mut count = 0
      for item in items {
        let annot = self.resolve_value(item, cancel~) catch { _ => continue }
        let is_sig_ft = annot.dict_get("FT") is Some(@model.Name("Sig"))
        let is_widget = annot.dict_get("Subtype") is Some(@model.Name("Widget"))
        if is_sig_ft || is_widget {
          if annot.dict_get("ByteRange") is Some(_) {
            count += 1
          } else if annot.dict_get("V") is Some(v_val) {
            let v = self.resolve_value(v_val, cancel~) catch {
              _ => @model.Null
            }
            if is_sig_ft && !(v is @model.Null) {
              count += 1
            } else if v.dict_get("Type") is Some(@model.Name("Sig")) ||
              v.dict_get("ByteRange") is Some(_) {
              count += 1
            }
          }
        }
      }
      count
    }
  }
}

///|
fn PdfContainer::traverse_pages(
  self : PdfContainer,
  node_ref : @model.PdfObjRef,
  parent_ref : @model.PdfObjRef?,
  inherited_media_box : @model.PdfRect?,
  inherited_crop_box : @model.PdfRect?,
  inherited_rotate : Int32,
  inherited_res_ref : @model.PdfObjRef?,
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
  let res_ref = match node_val.dict_get("Resources") {
    Some(@model.Ref(r)) => Some(r)
    Some(@model.Dict(_)) => None
    Some(_) | None => inherited_res_ref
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

///|
fn PdfContainer::load_objstm(
  self : PdfContainer,
  objstm_num : Int32,
  cancel : @base.CancellationToken,
) -> Map[Int32, (Bytes, Int32, Int32)] raise @model.PdfError {
  if self.objstm_cache.get(objstm_num) is Some(cached) {
    return cached
  }
  let stm_ref : @model.PdfObjRef = { obj_num: objstm_num, gen_num: 0, }
  let stm_val = self.resolve_object(stm_ref, cancel~)
  guard stm_val is @model.Stream(dict~, byte_start~, byte_len~, ..) else {
    raise @model.InvalidObject(
      obj_num=objstm_num,
      gen_num=0,
      reason="expected /Type /ObjStm stream object",
    )
  }
  guard @model.dict_entries_get(dict, "Type") is Some(@model.Name("ObjStm")) else {
    raise @model.InvalidObject(
      obj_num=objstm_num,
      gen_num=0,
      reason="object stream missing /Type /ObjStm",
    )
  }
  guard @model.dict_entries_get(dict, "N") is Some(@model.Int(n64)) &&
    n64 >= 0L &&
    n64 <= self.limits.max_objstm_objects.to_int64() else {
    raise @model.InvalidObject(
      obj_num=objstm_num,
      gen_num=0,
      reason="invalid /N count in /ObjStm",
    )
  }
  guard @model.dict_entries_get(dict, "First") is Some(@model.Int(first64)) &&
    first64 >= 0L &&
    first64 <= 2147483647L else {
    raise @model.InvalidObject(
      obj_num=objstm_num,
      gen_num=0,
      reason="invalid /First offset in /ObjStm",
    )
  }
  let n = n64.to_int()
  let first = first64.to_int()
  let decoded = decode_stream_bytes(
    dict,
    self.bytes[byte_start:byte_start + byte_len],
    self.limits.max_stream_bytes,
    cancel,
  )
  if first > decoded.length() {
    raise @model.InvalidObject(
      obj_num=objstm_num,
      gen_num=0,
      reason="/First offset \{first} exceeds decoded /ObjStm length \{decoded.length()}",
    )
  }
  let lex = Lexer::new(
    decoded,
    start=0,
    limit=first,
    max_depth=self.limits.max_tree_depth,
  )
  let pairs : Array[(Int32, Int32)] = Array(capacity=n)
  for _ in 0..<n {
    lex.skip_ws_and_comments()
    let num_tok = lex.read_token()
    lex.skip_ws_and_comments()
    let off_tok = lex.read_token()
    guard parse_int64_token(num_tok) is Some(on64) &&
      on64 > 0L &&
      on64 <= 2147483647L &&
      parse_int64_token(off_tok) is Some(of64) &&
      of64 >= 0L &&
      of64 <= 2147483647L else {
      raise @model.InvalidObject(
        obj_num=objstm_num,
        gen_num=0,
        reason="invalid header pair '\{num_tok} \{off_tok}' in /ObjStm",
      )
    }
    let abs_off = first + of64.to_int()
    if abs_off < first || abs_off > decoded.length() {
      raise @model.InvalidObject(
        obj_num=objstm_num,
        gen_num=0,
        reason="object offset out of bounds in /ObjStm",
      )
    }
    pairs.push((on64.to_int(), abs_off))
  }
  pairs.sort_by((a, b) => {
    let off_cmp = a.1.compare(b.1)
    if off_cmp != 0 {
      off_cmp
    } else {
      a.0.compare(b.0)
    }
  })
  let index_map : Map[Int32, (Bytes, Int32, Int32)] = Map([])
  let mut next_distinct = decoded.length()
  let mut i = pairs.length() - 1
  while i >= 0 {
    let (obj_num, start) = pairs[i]
    index_map[obj_num] = (decoded, start, next_distinct)
    if i > 0 && pairs[i - 1].1 < start {
      next_distinct = start
    }
    i -= 1
  }
  self.objstm_cache[objstm_num] = index_map
  index_map
}

///|
/// Resolve an indirect object reference on demand (supports classic objects and `/ObjStm`).
pub fn PdfContainer::resolve_object(
  self : PdfContainer,
  obj_ref : @model.PdfObjRef,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @model.PdfValue raise @model.PdfError {
  @model.check_pdf_cancel(cancel)
  if self.object_cache.get(obj_ref.obj_num) is Some(cached) {
    return cached
  }
  if self.resolving.contains(obj_ref.obj_num) {
    raise @model.InvalidObject(
      obj_num=obj_ref.obj_num,
      gen_num=obj_ref.gen_num,
      reason="cyclic object resolution",
    )
  }
  self.resolving[obj_ref.obj_num] = true
  defer self.resolving.remove(obj_ref.obj_num)
  self.resolve_object_inner(obj_ref, cancel)
}

///|
fn PdfContainer::resolve_object_inner(
  self : PdfContainer,
  obj_ref : @model.PdfObjRef,
  cancel : @base.CancellationToken,
) -> @model.PdfValue raise @model.PdfError {
  match self.xref.entries.get(obj_ref.obj_num) {
    None | Some(Free) =>
      raise @model.InvalidObject(
        obj_num=obj_ref.obj_num,
        gen_num=obj_ref.gen_num,
        reason="object is missing or free in xref",
      )
    Some(InUse(offset~, gen_num~)) => {
      if gen_num != obj_ref.gen_num {
        raise @model.InvalidObject(
          obj_num=obj_ref.obj_num,
          gen_num=obj_ref.gen_num,
          reason="generation mismatch (xref has \{gen_num})",
        )
      }
      let abs_off = self.trailer.pdf_offset + offset
      if abs_off < self.trailer.pdf_offset || abs_off >= self.bytes.length() {
        raise @model.InvalidObject(
          obj_num=obj_ref.obj_num,
          gen_num=obj_ref.gen_num,
          reason="object byte offset \{offset} out of bounds",
        )
      }
      let mut cycle_err : @model.PdfError? = None
      let (actual_num, actual_gen, value, span_opt) = parse_indirect_object_at(
        self.bytes,
        abs_off,
        max_depth=self.limits.max_tree_depth,
        metrics=Some(self.metrics),
        resolve_length=len_ref => {
          let resolved = self.resolve_object(len_ref, cancel~) catch {
            err => {
              if err is @model.InvalidObject(reason~, ..) &&
                reason == "cyclic object resolution" {
                cycle_err = Some(err)
              }
              return None
            }
          }
          match resolved {
            @model.Int(n) if n >= 0L && n <= 2147483647L => Some(n.to_int())
            _ => None
          }
        },
      )
      if cycle_err is Some(err) {
        raise err
      }
      if actual_num != obj_ref.obj_num || actual_gen != obj_ref.gen_num {
        raise @model.InvalidObject(
          obj_num=obj_ref.obj_num,
          gen_num=obj_ref.gen_num,
          reason="indirect object header mismatch (got \{actual_num} \{actual_gen})",
        )
      }
      if span_opt is Some((ds, de)) {
        self.raw_dict_cache[obj_ref.obj_num] = slice_bytes(self.bytes, ds, de)
      }
      self.object_cache[obj_ref.obj_num] = value
      value
    }
    Some(Compressed(objstm_num~)) => {
      if obj_ref.gen_num != 0 {
        raise @model.InvalidObject(
          obj_num=obj_ref.obj_num,
          gen_num=obj_ref.gen_num,
          reason="compressed object in /ObjStm must have generation 0",
        )
      }
      let stm_map = self.load_objstm(objstm_num, cancel)
      guard stm_map.get(obj_ref.obj_num) is Some((decoded, start, end)) else {
        raise @model.InvalidObject(
          obj_num=obj_ref.obj_num,
          gen_num=0,
          reason="object not found in /ObjStm \{objstm_num}",
        )
      }
      let lex = Lexer::new(
        decoded,
        start~,
        limit=end,
        max_depth=self.limits.max_tree_depth,
        metrics=Some(self.metrics),
      )
      lex.skip_ws_and_comments()
      let val = if lex.pos + 1 < lex.limit &&
        decoded[lex.pos] == b'<' &&
        decoded[lex.pos + 1] == b'<' {
        let (entries, ds, de) = lex.parse_dict_with_span(1)
        self.raw_dict_cache[obj_ref.obj_num] = slice_bytes(decoded, ds, de)
        @model.Dict(entries)
      } else {
        lex.parse_value(0)
      }
      self.metrics.inc_parsed_objects()
      self.object_cache[obj_ref.obj_num] = val
      val
    }
  }
}

///|
/// Clear parsed object, raw dictionary, object-stream, and in-flight resolution caches.
pub fn PdfContainer::clear_caches(self : PdfContainer) -> Unit {
  self.object_cache.clear()
  self.raw_dict_cache.clear()
  self.objstm_cache.clear()
  self.resolving.clear()
}

///|
/// Follow indirect `Ref` chains with cycle detection.
pub fn PdfContainer::resolve_value(
  self : PdfContainer,
  val : @model.PdfValue,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @model.PdfValue raise @model.PdfError {
  let mut cur = val
  let mut hops = 0
  while cur is @model.Ref(r) {
    hops += 1
    if hops > 16 {
      raise @model.InvalidObject(
        obj_num=r.obj_num,
        gen_num=r.gen_num,
        reason="indirect reference chain too deep or cyclic",
      )
    }
    cur = self.resolve_object(r, cancel~)
  }
  cur
}

///|
/// Return the raw `<< ... >>` dictionary bytes for `obj_ref` (used by `writer`).
pub fn PdfContainer::resolve_raw_dict(
  self : PdfContainer,
  obj_ref : @model.PdfObjRef,
) -> @model.PdfRawDictResult {
  match self.xref.entries.get(obj_ref.obj_num) {
    None | Some(Free) => @model.Missing
    Some(InUse(gen_num~, ..)) if gen_num != obj_ref.gen_num =>
      @model.Corrupt(
        "generation mismatch for \{obj_ref.obj_num}: expected \{obj_ref.gen_num}, xref has \{gen_num}",
      )
    Some(Compressed(..)) if obj_ref.gen_num != 0 =>
      @model.Corrupt(
        "compressed object \{obj_ref.obj_num} must have generation 0",
      )
    _ => {
      if self.raw_dict_cache.get(obj_ref.obj_num) is Some(cached) {
        return @model.Found(cached)
      }
      let res = Ok(self.resolve_object(obj_ref)) catch { err => Err(err) }
      match res {
        Err(err) => @model.Corrupt(err.message())
        Ok(_) =>
          match self.raw_dict_cache.get(obj_ref.obj_num) {
            Some(raw) => @model.Found(raw)
            None => @model.Corrupt("object is not a PDF dictionary")
          }
      }
    }
  }
}

///|
/// Decode a stream value on demand with explicit byte budget and telemetry attribution.
pub fn PdfContainer::decode_stream(
  self : PdfContainer,
  stream_val : @model.PdfValue,
  max_bytes~ : Int32 = self.limits.max_stream_bytes,
  is_content~ : Bool = false,
  is_image~ : Bool = false,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> Bytes raise @model.PdfError {
  guard stream_val is @model.Stream(dict~, raw_bytes~, byte_start~, byte_len~) else {
    raise @model.InvalidTarget(reason="expected PDF stream value")
  }
  let view = if !raw_bytes.is_empty() {
    raw_bytes[:]
  } else {
    if byte_start < 0 ||
      byte_len < 0 ||
      byte_start + byte_len > self.bytes.length() {
      raise @model.InvalidSyntax(
        reason="stream byte range [\{byte_start}..\{byte_start + byte_len}] out of bounds",
        offset=byte_start,
      )
    }
    self.bytes[byte_start:byte_start + byte_len]
  }
  let effective_max = if max_bytes < self.limits.max_stream_bytes {
    max_bytes
  } else {
    self.limits.max_stream_bytes
  }
  let decoded = decode_stream_bytes(dict, view, effective_max, cancel)
  if is_content {
    self.metrics.inc_decoded_content_streams()
  }
  if is_image {
    self.metrics.inc_decoded_image_streams()
  }
  self.metrics.add_bytes_read(view.length())
  decoded
}

///|
/// Build an initial immutable `PdfState` from the opened page tree.
pub fn PdfContainer::to_initial_state(
  self : PdfContainer,
) -> @model.PdfState raise @model.PdfError {
  @model.PdfState::new(
    self.pages,
    security=self.security,
    source_version=self.source_version,
    doc_id=self.doc_id,
  )
}

///|
/// Produce a decoupled `PdfIncrementalSource` handle for `wasmoffice/pdf/writer`.
pub fn PdfContainer::to_incremental_source(
  self : PdfContainer,
) -> @model.PdfIncrementalSource {
  {
    original_bytes: self.bytes,
    trailer: self.trailer,
    security: self.security,
    source_version: self.source_version,
    resolve_raw_dict: r => self.resolve_raw_dict(r),
  }
}

///|
/// Return a snapshot of live open/decode metrics.
pub fn PdfContainer::metrics(self : PdfContainer) -> @model.PdfOpenMetrics {
  self.metrics.snapshot()
}

///|
/// Return detected security and signature info.
pub fn PdfContainer::security(self : PdfContainer) -> @model.PdfSecurityInfo {
  self.security
}

///|
/// Return parsed trailer metadata.
pub fn PdfContainer::trailer(self : PdfContainer) -> @model.PdfTrailerMeta {
  self.trailer
}

///|
/// Return all opened page metadata records in document order.
pub fn PdfContainer::pages(
  self : PdfContainer,
) -> ReadOnlyArray[@model.PdfPageMeta] {
  ReadOnlyArray::from_array(self.pages)
}

///|
/// Return the underlying immutable source bytes.
pub fn PdfContainer::source_bytes(self : PdfContainer) -> Bytes {
  self.bytes
}

///|
/// Return the source version captured at open time.
pub fn PdfContainer::source_version(self : PdfContainer) -> @base.VersionId {
  self.source_version
}

///|
/// Return the document identifier.
pub fn PdfContainer::doc_id(self : PdfContainer) -> UInt64 {
  self.doc_id
}
