///|
fn custom_obj_to_json(item : StoredCustomObject) -> Json {
  let fields : Map[String, Json] = Map([
    ("pluginId", Json(item.pluginId)),
    ("namespace", Json(item.ns)),
    ("objectId", Json(item.objectId)),
    ("version", Json(item.version)),
    ("payloadJson", Json(item.payloadJson)),
    (
      "geometry",
      Json(
        Map([
          ("x", Json(item.geometry.x)),
          ("y", Json(item.geometry.y)),
          ("width", Json(item.geometry.width)),
          ("height", Json(item.geometry.height)),
          ("rotation", Json(item.geometry.rotation)),
          ("target", Json(item.geometry.target)),
          ("anchor", Json(item.geometry.anchor)),
        ]),
      ),
    ),
    ("mediaPart", Json(item.mediaPart)),
    ("widthPx", Json(item.widthPx.to_double())),
    ("heightPx", Json(item.heightPx.to_double())),
  ])
  if item.vectorScene is Some(scene) {
    fields["vectorScene"] = scene
  }
  Json(fields)
}

///|
fn custom_obj_record_to_storage(item : StoredCustomObject) -> Json {
  let fields : Map[String, Json] = Map([
    ("pluginId", Json(item.pluginId)),
    ("namespace", Json(item.ns)),
    ("objectId", Json(item.objectId)),
    ("version", Json(item.version)),
    ("payloadJson", Json(item.payloadJson)),
    (
      "geometry",
      Json(
        Map([
          ("x", Json(item.geometry.x)),
          ("y", Json(item.geometry.y)),
          ("width", Json(item.geometry.width)),
          ("height", Json(item.geometry.height)),
          ("rotation", Json(item.geometry.rotation)),
          ("target", Json(item.geometry.target)),
          ("anchor", Json(item.geometry.anchor)),
        ]),
      ),
    ),
    ("mediaPart", Json(item.mediaPart)),
    ("pageId", Json(item.pageId)),
    ("widthPx", Json(item.widthPx.to_double())),
    ("heightPx", Json(item.heightPx.to_double())),
  ])
  if item.vectorScene is Some(scene) {
    fields["vectorScene"] = scene
  }
  Json(fields)
}

///|
fn custom_obj_str(fields : Map[String, Json], key : String) -> String {
  match fields.get(key) {
    Some(String(v)) => v
    _ => ""
  }
}

///|
fn custom_obj_num(
  fields : Map[String, Json],
  key : String,
  fallback : Double,
) -> Double {
  match fields.get(key) {
    Some(Number(v, ..)) => v
    _ => fallback
  }
}

///|
fn PdfSession::read_custom_objects(
  self : PdfSession,
) -> Array[StoredCustomObject] raise @failure.Failure {
  let catalog = resolve(
    self.document,
    @syntax.PdfIndirect(self.document.root()),
  )
  let entry = raw(catalog, "ODCustomObjects")
  if entry == @syntax.PdfNull {
    return []
  }
  let bytes = stream_bytes(self.document, entry) catch {
    _ =>
      @failure.reject(
        "malformed-pdf", "Invalid /ODCustomObjects metadata stream",
      )
  }
  let text = @utf8.decode_lossy(bytes[:])
  let parsed = @json.parse(text) catch {
    _ =>
      @failure.reject("malformed-pdf", "Corrupt /ODCustomObjects metadata JSON")
  }
  guard parsed is Object(root) && root.get("objects") is Some(Array(items)) else {
    @failure.reject(
      "malformed-pdf", "Unexpected /ODCustomObjects metadata schema",
    )
  }
  let out : Array[StoredCustomObject] = []
  for item in items {
    guard item is Object(fields) else { continue }
    let geom_fields = match fields.get("geometry") {
      Some(Object(gf)) => gf
      _ => Map([])
    }
    let scene = match fields.get("vectorScene") {
      Some(v) if !(v is Null) => Some(v)
      _ => None
    }
    out.push({
      pluginId: custom_obj_str(fields, "pluginId"),
      ns: custom_obj_str(fields, "namespace"),
      objectId: custom_obj_str(fields, "objectId"),
      version: custom_obj_str(fields, "version"),
      payloadJson: custom_obj_str(fields, "payloadJson"),
      geometry: {
        x: custom_obj_num(geom_fields, "x", 0.0),
        y: custom_obj_num(geom_fields, "y", 0.0),
        width: custom_obj_num(geom_fields, "width", 100.0),
        height: custom_obj_num(geom_fields, "height", 100.0),
        rotation: custom_obj_num(geom_fields, "rotation", 0.0),
        target: custom_obj_str(geom_fields, "target"),
        anchor: custom_obj_str(geom_fields, "anchor"),
      },
      vectorScene: scene,
      mediaPart: custom_obj_str(fields, "mediaPart"),
      pageId: custom_obj_str(fields, "pageId"),
      widthPx: custom_obj_num(fields, "widthPx", 1.0).to_int(),
      heightPx: custom_obj_num(fields, "heightPx", 1.0).to_int(),
    })
  }
  out
}

///|
fn PdfSession::check_custom_object_writable(
  self : PdfSession,
) -> Unit raise @failure.Failure {
  if self.permissions.signed || self.permissions.certified {
    @failure.reject(
      "protected-content", "Signed or certified PDF cannot modify custom objects",
    )
  }
  self.check_source_write()
}

///|
fn PdfSession::custom_obj_resolve_page(
  self : PdfSession,
  target : String,
) -> SourcePage raise @failure.Failure {
  guard !self.pages.is_empty() else {
    @failure.reject("invalid-page", "PDF contains no pages")
  }
  if target.is_empty() {
    if self.pages.iter().find_first(p => p.id == self.current) is Some(page) {
      return page
    }
    return self.pages[0]
  }
  if self.pages.iter().find_first(p => p.id == target) is Some(page) {
    return page
  }
  let parsed = @string.parse_int(target[:]) catch { _ => -1 }
  if parsed >= 0 && parsed < self.pages.length() {
    return self.pages[parsed]
  }
  @failure.reject("invalid-page", "Target PDF page does not exist: \{target}")
}

///|
fn custom_obj_unique_copy_id(
  base : String,
  items : Array[StoredCustomObject],
) -> String raise @failure.Failure {
  let used : Set[String] = Set([])
  for item in items {
    used.insert(item.objectId)
  }
  for i in 1..<=16384 {
    let suffix = "-copy-\{i}"
    let max_base = 128 - suffix.length()
    let stem = if base.length() > max_base {
      base[:max_base].to_owned()
    } else {
      base
    }
    let candidate = stem + suffix
    if !used.contains(candidate) {
      return candidate
    }
  }
  @failure.reject("limit-exceeded", "Custom object copy identifiers exhausted")
}

///|
fn PdfSession::custom_obj_find_block(
  self : PdfSession,
  page : SourcePage,
  object_id : String,
) -> (@syntax.PdfObject, @syntax.PdfObject)? raise {
  let page_obj = resolve(self.document, @syntax.PdfIndirect(page.number))
  let contents = page_contents(self.document, page_obj)
  for reference in contents {
    let obj = resolve(self.document, reference)
    guard obj is PdfStreamObject(s) else { continue }
    let tag = raw(s.dictionary, "ODCustomObjectId")
    if tag != @syntax.PdfNull && pdf_text_string(tag) == object_id {
      return Some((reference, raw(s.dictionary, "ODObject")))
    }
  }
  None
}

///|
fn PdfTransaction::custom_obj_remove_block(
  self : PdfTransaction,
  page : SourcePage,
  object_id : String,
) -> Unit raise {
  let page_obj = self.object(page.number)
  let contents = page_contents(self.session.document, page_obj)
  let kept : Array[@syntax.PdfObject] = []
  let removed_keys : Array[String] = []
  for reference in contents {
    let obj = match reference {
      PdfIndirect(num) => self.object(num)
      _ => resolve(self.session.document, reference)
    }
    if obj is PdfStreamObject(s) {
      let tag = raw(s.dictionary, "ODCustomObjectId")
      if tag != @syntax.PdfNull && pdf_text_string(tag) == object_id {
        if reference is PdfIndirect(num) {
          removed_keys.push("ODObject\{num}")
        }
        continue
      }
    }
    kept.push(reference)
  }
  let mut next_page = page_obj.with_entry(
    pdf_name("Contents"),
    @syntax.PdfArray(kept),
  )
  if !removed_keys.is_empty() {
    let resources = resolve(self.session.document, raw(next_page, "Resources"))
    if resources != @syntax.PdfNull {
      let xobjects = get(self.session.document, resources, "XObject")
      if xobjects != @syntax.PdfNull {
        let mut next_xobjs = xobjects.deep_copy()
        for key in removed_keys {
          next_xobjs = next_xobjs.remove_dict_entry(pdf_name(key))
        }
        let next_res = resources
          .deep_copy()
          .with_entry(pdf_name("XObject"), next_xobjs)
        next_page = next_page.with_entry(pdf_name("Resources"), next_res)
      }
    }
  }
  self.objects[page.number] = next_page
}

///|
fn PdfTransaction::custom_obj_write_catalog(
  self : PdfTransaction,
  items : Array[StoredCustomObject],
) -> Unit raise {
  let root_num = self.session.document.root()
  let catalog = self.object(root_num)
  if items.is_empty() {
    self.objects[root_num] = catalog.remove_dict_entry(
      pdf_name("ODCustomObjects"),
    )
  } else {
    let doc_json = Json(
      Map([
        ("version", Json(1)),
        ("objects", Json(items.map(custom_obj_record_to_storage))),
      ]),
    )
    let bytes = @utf8.encode(doc_json.stringify())
    let meta_ref = self.add(stream(bytes, []))
    self.objects[root_num] = catalog.with_entry(
      pdf_name("ODCustomObjects"),
      meta_ref,
    )
  }
}

///|
fn PdfSession::custom_obj_extract_rgba(
  self : PdfSession,
  form_ref : @syntax.PdfObject,
) -> (Int32, Int32, Bytes) raise @failure.Failure {
  let form_obj = resolve(self.document, form_ref)
  guard form_obj is PdfStreamObject(fs) else {
    @failure.reject("malformed-pdf", "Custom object Form XObject is missing")
  }
  let res = get(self.document, fs.dictionary, "Resources")
  let xobjs = get(self.document, res, "XObject")
  let img_ref = raw(xobjs, "Image")
  let img_obj = resolve(self.document, img_ref)
  guard img_obj is PdfStreamObject(im) else {
    @failure.reject("malformed-pdf", "Custom object Image XObject is missing")
  }
  let width = number(raw(im.dictionary, "Width")).to_int()
  let height = number(raw(im.dictionary, "Height")).to_int()
  guard width > 0 &&
    height > 0 &&
    width <= custom_obj_max_png_dim &&
    height <= custom_obj_max_png_dim &&
    width.to_int64() * height.to_int64() <= custom_obj_max_pixels else {
    @failure.reject("limit-exceeded", "Stored PDF custom image exceeds budget")
  }
  let rgb = stream_bytes(self.document, img_ref) catch {
    @failure.Failure(..) as e => raise e
    _ =>
      @failure.reject(
        "malformed-pdf", "Failed to decode stored PDF custom image RGB stream",
      )
  }
  let pixel_count = width * height
  guard rgb.length() == pixel_count * 3 else {
    @failure.reject(
      "malformed-pdf", "Stored PDF custom image RGB size mismatch",
    )
  }
  let smask_ref = raw(im.dictionary, "SMask")
  let alpha : Bytes? = if smask_ref != @syntax.PdfNull {
    let a = stream_bytes(self.document, smask_ref) catch {
      @failure.Failure(..) as e => raise e
      _ =>
        @failure.reject(
          "malformed-pdf", "Failed to decode stored PDF custom image SMask stream",
        )
    }
    guard a.length() == pixel_count else {
      @failure.reject(
        "malformed-pdf", "Stored PDF custom image SMask size mismatch",
      )
    }
    Some(a)
  } else {
    None
  }
  let rgba = Bytes::makei(pixel_count * 4, i => {
    let px = i / 4
    let ch = i % 4
    if ch == 3 {
      match alpha {
        Some(a) => a[px]
        None => b'\xff'
      }
    } else {
      rgb[px * 3 + ch]
    }
  })
  (width, height, rgba)
}

///|
fn PdfSession::custom_object_redaction_affected(
  self : PdfSession,
  page_id : String,
  selected : Array[PdfRedactionRegion],
) -> Array[PdfRedactionAffected] {
  let items = self.read_custom_objects() catch { _ => return [] }
  let out : Array[PdfRedactionAffected] = []
  for item in items {
    if item.pageId != page_id {
      continue
    }
    let bounds : RedactionBounds = {
      x: item.geometry.x,
      y: item.geometry.y,
      width: item.geometry.width,
      height: item.geometry.height,
    }
    if selected.any(region => redaction_intersects(bounds, region)) {
      out.push(redaction_affected(page_id, "custom-object", bounds))
    }
  }
  out
}

///|
fn PdfSession::upsert_custom_object_rgba(
  self : PdfSession,
  revision : Int32,
  spec : CustomObjectSpec,
  width_px : Int32,
  height_px : Int32,
  rgba : Bytes,
) -> Json raise @failure.Failure {
  self.check(revision)
  self.check_custom_object_writable()
  check_custom_obj_id(spec.pluginId, "pluginId")
  check_custom_obj_id(spec.ns, "namespace")
  check_custom_obj_id(spec.objectId, "objectId")
  check_custom_obj_text_field(spec.version, 64, false, false, "version")
  check_custom_obj_payload(spec.payloadJson)
  check_custom_obj_geometry(spec.geometry)
  check_custom_obj_scene(spec.vectorScene)
  let page = self.custom_obj_resolve_page(spec.geometry.target)
  let placement : PdfPlacement = {
    x: spec.geometry.x,
    y: spec.geometry.y,
    width: spec.geometry.width,
    height: spec.geometry.height,
    rotation: spec.geometry.rotation,
  }
  check_pdf_placement(placement)
  let items = self.read_custom_objects()
  let existing_idx = items.search_by(item => item.objectId == spec.objectId)
  if existing_idx is Some(idx) {
    guard items[idx].ns == spec.ns else {
      @failure.reject(
        "forbidden-operation", "Custom object belongs to a different namespace",
      )
    }
  } else {
    guard items.length() < custom_obj_max_count else {
      @failure.reject(
        "limit-exceeded", "Custom object count exceeds 256 entries",
      )
    }
  }
  let tx = self.transaction(revision)
  let mut stored_opt : StoredCustomObject? = None
  ignore(
    pdf_bound(self.budget, () => {
      if existing_idx is Some(idx) {
        let prev = items[idx]
        if self.pages.iter().find_first(p => p.id == prev.pageId)
          is Some(old_page) {
          tx.custom_obj_remove_block(old_page, spec.objectId)
        }
      }
      let form = tx.image_form(width_px, height_px, rgba)
      let block = tx.place_form(page, form, placement, true)
      guard block is PdfIndirect(block_num) &&
        tx.object(block_num) is PdfStreamObject(bs) else {
        abort("Expected custom object Form block")
      }
      tx.objects[block_num] = @syntax.pdf_stream(
        bs.dictionary.with_entry(
          pdf_name("ODCustomObjectId"),
          pdf_string(spec.objectId),
        ),
        bs.data,
      )
      let stored : StoredCustomObject = {
        pluginId: spec.pluginId,
        ns: spec.ns,
        objectId: spec.objectId,
        version: spec.version,
        payloadJson: spec.payloadJson,
        geometry: { ..spec.geometry, target: page.id, },
        vectorScene: spec.vectorScene,
        mediaPart: "pdf:/page/\{page.id}/object/\{block_num}",
        pageId: page.id,
        widthPx: width_px,
        heightPx: height_px,
      }
      match existing_idx {
        Some(idx) => items[idx] = stored
        None => items.push(stored)
      }
      tx.custom_obj_write_catalog(items)
      stored_opt = Some(stored)
      tx.commit(self.current)
    }),
  )
  let stored = stored_opt.unwrap()
  Json(
    Map([
      ("revision", Json(self.revision.to_double())),
      ("contentRevision", Json(self.revision.to_double())),
      ("object", custom_obj_to_json(stored)),
      ("objects", Json(items.map(custom_obj_to_json))),
    ]),
  )
}

///|
pub fn PdfSession::upsert_custom_object(
  self : PdfSession,
  revision : Int32,
  spec : CustomObjectSpec,
  png_bytes : Bytes,
) -> Json raise @failure.Failure {
  self.check(revision)
  self.check_custom_object_writable()
  check_custom_obj_id(spec.pluginId, "pluginId")
  check_custom_obj_id(spec.ns, "namespace")
  check_custom_obj_id(spec.objectId, "objectId")
  check_custom_obj_text_field(spec.version, 64, false, false, "version")
  check_custom_obj_payload(spec.payloadJson)
  check_custom_obj_geometry(spec.geometry)
  check_custom_obj_scene(spec.vectorScene)
  let (width_px, height_px, rgba) = check_custom_obj_png(png_bytes)
  self.upsert_custom_object_rgba(revision, spec, width_px, height_px, rgba)
}

///|
pub fn PdfSession::delete_custom_object(
  self : PdfSession,
  revision : Int32,
  ns : String,
  object_id : String,
) -> Json raise @failure.Failure {
  self.check(revision)
  self.check_custom_object_writable()
  check_custom_obj_id(ns, "namespace")
  check_custom_obj_id(object_id, "objectId")
  let items = self.read_custom_objects()
  guard items.search_by(item => item.objectId == object_id) is Some(idx) else {
    @failure.reject("invalid-operation", "Custom object not found")
  }
  let target = items[idx]
  guard target.ns == ns else {
    @failure.reject(
      "forbidden-operation", "Custom object belongs to a different namespace",
    )
  }
  let tx = self.transaction(revision)
  ignore(
    pdf_bound(self.budget, () => {
      if self.pages.iter().find_first(p => p.id == target.pageId) is Some(page) {
        tx.custom_obj_remove_block(page, object_id)
      }
      ignore(items.remove(idx))
      tx.custom_obj_write_catalog(items)
      tx.commit(self.current)
    }),
  )
  Json(
    Map([
      ("revision", Json(self.revision.to_double())),
      ("contentRevision", Json(self.revision.to_double())),
      ("deleted", Json(true)),
      ("objectId", Json(object_id)),
      ("objects", Json(items.map(custom_obj_to_json))),
    ]),
  )
}

///|
pub fn PdfSession::duplicate_custom_object(
  self : PdfSession,
  revision : Int32,
  ns : String,
  object_id : String,
  new_object_id~ : String? = None,
  offset_x~ : Double = 12.0,
  offset_y~ : Double = 12.0,
) -> Json raise @failure.Failure {
  self.check(revision)
  self.check_custom_object_writable()
  check_custom_obj_id(ns, "namespace")
  check_custom_obj_id(object_id, "objectId")
  check_custom_obj_finite(offset_x, -14400.0, 14400.0, "offsetX")
  check_custom_obj_finite(offset_y, -14400.0, 14400.0, "offsetY")
  let items = self.read_custom_objects()
  guard items.search_by(item => item.objectId == object_id) is Some(idx) else {
    @failure.reject("invalid-operation", "Custom object not found")
  }
  let source = items[idx]
  guard source.ns == ns else {
    @failure.reject(
      "forbidden-operation", "Custom object belongs to a different namespace",
    )
  }
  let copy_id = match new_object_id {
    Some(id) if !id.is_empty() => {
      check_custom_obj_id(id, "newObjectId")
      if items.iter().find_first(item => item.objectId == id) is Some(existing) {
        if existing.ns != ns {
          @failure.reject(
            "forbidden-operation", "Target custom object belongs to a different namespace",
          )
        }
        @failure.reject(
          "invalid-operation", "Target custom objectId already exists",
        )
      }
      id
    }
    _ => custom_obj_unique_copy_id(source.objectId, items)
  }
  let page = self.custom_obj_resolve_page(source.pageId)
  let found = self.custom_obj_find_block(page, source.objectId) catch {
    @failure.Failure(..) as e => raise e
    _ =>
      @failure.reject(
        "malformed-pdf", "Failed to inspect custom object Form XObject",
      )
  }
  guard found is Some((_, form_ref)) else {
    @failure.reject(
      "malformed-pdf", "Custom object fallback Form XObject is missing",
    )
  }
  let (width_px, height_px, rgba) = self.custom_obj_extract_rgba(form_ref)
  self.upsert_custom_object_rgba(
    revision,
    {
      pluginId: source.pluginId,
      ns: source.ns,
      objectId: copy_id,
      version: source.version,
      payloadJson: source.payloadJson,
      geometry: {
        ..source.geometry,
        x: source.geometry.x + offset_x,
        y: source.geometry.y + offset_y,
        target: source.pageId,
      },
      vectorScene: source.vectorScene,
    },
    width_px,
    height_px,
    rgba,
  )
}

///|
pub fn PdfSession::list_custom_objects(
  self : PdfSession,
  revision? : Int32,
  ns? : String,
) -> Json raise @failure.Failure {
  if revision is Some(rev) {
    self.check(rev)
  } else {
    guard !self.closed else {
      @failure.reject("closed-session", "PDF session is closed")
    }
  }
  if ns is Some(filter_ns) {
    check_custom_obj_id(filter_ns, "namespace")
  }
  let items = self.read_custom_objects()
  let filtered = match ns {
    Some(filter_ns) => items.filter(item => item.ns == filter_ns)
    None => items
  }
  Json(
    Map([
      ("revision", Json(self.revision.to_double())),
      ("objects", Json(filtered.map(custom_obj_to_json))),
    ]),
  )
}
