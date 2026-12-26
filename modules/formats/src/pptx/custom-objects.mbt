///|
fn custom_obj_xml_escape(value : String) -> String raise @failure.Failure {
  @xml.escape_text(value)
  .replace_all(old="\"", new="&quot;")
  .replace_all(old="'", new="&apos;")
}

///|
fn custom_obj_parse_double(value : String?, fallback : Double) -> Double {
  match value {
    Some(text) => @string.parse_double(text[:]) catch { _ => fallback }
    None => fallback
  }
}

///|
fn custom_obj_parse_int(value : String?, fallback : Int32) -> Int32 {
  match value {
    Some(text) => @string.parse_int(text[:]) catch { _ => fallback }
    None => fallback
  }
}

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
fn custom_obj_serialize_inner(
  items : Array[StoredCustomObject],
) -> String raise @failure.Failure {
  let buf = StringBuilder()
  for item in items {
    buf.write_string("<odObj:Object")
    buf.write_string(" id=\"\{custom_obj_xml_escape(item.objectId)}\"")
    buf.write_string(" namespace=\"\{custom_obj_xml_escape(item.ns)}\"")
    buf.write_string(" pluginId=\"\{custom_obj_xml_escape(item.pluginId)}\"")
    buf.write_string(" version=\"\{custom_obj_xml_escape(item.version)}\"")
    buf.write_string(" mediaPart=\"\{custom_obj_xml_escape(item.mediaPart)}\"")
    buf.write_string(" relId=\"\{custom_obj_xml_escape(item.relId)}\"")
    buf.write_string(" shapeId=\"\{custom_obj_xml_escape(item.shapeId)}\"")
    buf.write_string(" slidePart=\"\{custom_obj_xml_escape(item.slidePart)}\"")
    buf.write_string(" x=\"\{item.geometry.x}\"")
    buf.write_string(" y=\"\{item.geometry.y}\"")
    buf.write_string(" width=\"\{item.geometry.width}\"")
    buf.write_string(" height=\"\{item.geometry.height}\"")
    buf.write_string(" rotation=\"\{item.geometry.rotation}\"")
    buf.write_string(
      " target=\"\{custom_obj_xml_escape(item.geometry.target)}\"",
    )
    buf.write_string(
      " anchor=\"\{custom_obj_xml_escape(item.geometry.anchor)}\"",
    )
    buf.write_string(" widthPx=\"\{item.widthPx}\"")
    buf.write_string(" heightPx=\"\{item.heightPx}\"")
    buf.write_string(">")
    buf.write_string("<odObj:Payload>")
    buf.write_string(custom_obj_xml_escape(item.payloadJson))
    buf.write_string("</odObj:Payload>")
    if item.vectorScene is Some(scene) {
      buf.write_string("<odObj:VectorScene>")
      buf.write_string(custom_obj_xml_escape(scene.stringify()))
      buf.write_string("</odObj:VectorScene>")
    }
    buf.write_string("</odObj:Object>")
  }
  buf.to_string()
}

///|
fn custom_obj_serialize_xml(
  items : Array[StoredCustomObject],
) -> String raise @failure.Failure {
  "<odObj:CustomObjects xmlns:odObj=\"\{custom_obj_ns_uri}\" version=\"1\">" +
  custom_obj_serialize_inner(items) +
  "</odObj:CustomObjects>"
}

///|
fn custom_obj_parse_doc(
  doc : @xml.Document,
) -> Array[StoredCustomObject] raise @failure.Failure {
  let nodes = doc.nodes()
  let out : Array[StoredCustomObject] = []
  guard nodes.length() > 0 &&
    nodes[0].uri == custom_obj_ns_uri &&
    nodes[0].name == "CustomObjects" else {
    @failure.reject(
      "malformed-pptx", "Invalid custom objects metadata root element",
    )
  }
  for node in nodes {
    if node.parent != 0 ||
      node.uri != custom_obj_ns_uri ||
      node.name != "Object" {
      continue
    }
    let mut payload = "{}"
    let mut scene : Json? = None
    for child in doc.children(node.id) {
      if child.uri == custom_obj_ns_uri && child.name == "Payload" {
        payload = child.text
      } else if child.uri == custom_obj_ns_uri && child.name == "VectorScene" {
        if !child.text.is_empty() {
          scene = Some(
            @json.parse(child.text) catch {
              _ =>
                @failure.reject(
                  "malformed-pptx", "Corrupt custom object vectorScene JSON",
                )
            },
          )
        }
      }
    }
    out.push({
      objectId: node.attribute("id").unwrap_or(""),
      ns: node.attribute("namespace").unwrap_or(""),
      pluginId: node.attribute("pluginId").unwrap_or(""),
      version: node.attribute("version").unwrap_or("1"),
      payloadJson: payload,
      geometry: {
        x: custom_obj_parse_double(node.attribute("x"), 0.0),
        y: custom_obj_parse_double(node.attribute("y"), 0.0),
        width: custom_obj_parse_double(node.attribute("width"), 100.0),
        height: custom_obj_parse_double(node.attribute("height"), 100.0),
        rotation: custom_obj_parse_double(node.attribute("rotation"), 0.0),
        target: node.attribute("target").unwrap_or(""),
        anchor: node.attribute("anchor").unwrap_or(""),
      },
      vectorScene: scene,
      mediaPart: node.attribute("mediaPart").unwrap_or(""),
      relId: node.attribute("relId").unwrap_or(""),
      shapeId: node.attribute("shapeId").unwrap_or(""),
      slidePart: node.attribute("slidePart").unwrap_or(""),
      widthPx: custom_obj_parse_int(node.attribute("widthPx"), 1),
      heightPx: custom_obj_parse_int(node.attribute("heightPx"), 1),
    })
  }
  out
}

///|
fn Session::custom_obj_has_part(self : Session, path : String) -> Bool {
  !self.removed.contains(path) &&
  (self.parts.contains(path) || self.opc.names.contains(path.to_lower()))
}

///|
fn Session::read_custom_objects(
  self : Session,
) -> Array[StoredCustomObject] raise @failure.Failure {
  if !self.custom_obj_has_part(custom_obj_part) {
    return []
  }
  let doc = self.parts
    .get(custom_obj_part)
    .unwrap_or_else(() => self.opc.xml(custom_obj_part))
  custom_obj_parse_doc(doc)
}

///|
fn Session::custom_obj_resolve_slide(
  self : Session,
  target : String,
) -> Int32 raise @failure.Failure {
  guard !self.slides.is_empty() else {
    @failure.reject("invalid-operation", "Presentation contains no slides")
  }
  if target.is_empty() {
    if self.slides.search_by(s => s.tree.part == self.last_slide) is Some(idx) {
      return idx
    }
    return 0
  }
  if self.slides.search_by(s => s.tree.part == target) is Some(idx) {
    return idx
  }
  let parsed = @string.parse_int(target[:]) catch { _ => -1 }
  if parsed >= 0 && parsed < self.slides.length() {
    return parsed
  }
  @failure.reject("invalid-operation", "Target slide does not exist: \{target}")
}

///|
fn custom_obj_pic_markup(
  shape_id : String,
  rel_id : String,
  object_id : String,
  ns : String,
  g : CustomObjectGeometry,
) -> String raise @failure.Failure {
  let x = (g.x * 12700.0).round().to_int64()
  let y = (g.y * 12700.0).round().to_int64()
  let cx = (g.width * 12700.0).round().to_int64()
  let cy = (g.height * 12700.0).round().to_int64()
  let rot_attr = if g.rotation != 0.0 {
    " rot=\"\{(g.rotation * 60000.0).round().to_int64()}\""
  } else {
    ""
  }
  let descr = custom_obj_xml_escape("custom-object:" + object_id)
  let name = custom_obj_xml_escape(ns + ":" + object_id)
  "<p:pic xmlns:p=\"\{presentation_uri}\" xmlns:a=\"\{drawing_uri}\" xmlns:r=\"\{relationship_uri}\"><p:nvPicPr><p:cNvPr id=\"\{custom_obj_xml_escape(shape_id)}\" name=\"\{name}\" descr=\"\{descr}\"/><p:cNvPicPr><a:picLocks noChangeAspect=\"1\"/></p:cNvPicPr><p:nvPr/></p:nvPicPr><p:blipFill><a:blip r:embed=\"\{custom_obj_xml_escape(rel_id)}\"/><a:stretch><a:fillRect/></a:stretch></p:blipFill><p:spPr><a:xfrm\{rot_attr}><a:off x=\"\{x}\" y=\"\{y}\"/><a:ext cx=\"\{cx}\" cy=\"\{cy}\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></p:spPr></p:pic>"
}

///|
fn custom_obj_find_pic(doc : @xml.Document, shape_id : String) -> Int32? {
  let nodes = doc.nodes()
  for node in nodes {
    if node.uri == presentation_uri &&
      node.name == "cNvPr" &&
      node.attribute("id") == Some(shape_id) {
      let mut cur = node.id
      while cur >= 0 {
        guard doc.find_node(cur) is Some(cur_node) else { break }
        if cur_node.uri == presentation_uri && cur_node.name == "pic" {
          return Some(cur)
        }
        cur = cur_node.parent
      }
    }
  }
  None
}

///|
fn custom_obj_append_pic(
  doc : @xml.Document,
  markup : String,
) -> (@xml.Document, @xml.Edit) raise @failure.Failure {
  let sp_tree = doc
    .nodes()
    .iter()
    .find_first(n => n.uri == presentation_uri && n.name == "spTree")
    .unwrap_or_else(() => {
      @failure.reject("malformed-pptx", "Slide is missing p:spTree")
    })
  doc.edit_source([insertion(sp_tree, markup)])
}

///|
fn custom_obj_remove_node(
  doc : @xml.Document,
  node_id : Int32,
) -> (@xml.Document, @xml.Edit) raise @failure.Failure {
  let node = doc.node(node_id)
  let parent = doc.node(node.parent)
  doc.edit_source([
    {
      node: parent.id,
      offset: node.start - parent.start,
      length: node.end - node.start,
      xml: "",
    },
  ])
}

///|
fn custom_obj_replace_root(
  doc : @xml.Document,
  inner_xml : String,
) -> (@xml.Document, @xml.Edit) raise @failure.Failure {
  let root = doc.nodes()[0]
  let change : @xml.SourceChange = if root.empty {
    {
      node: root.id,
      offset: root.opening_end - root.start - 2,
      length: 1,
      xml: ">" + inner_xml + "</" + root.qualified,
    }
  } else {
    {
      node: root.id,
      offset: root.opening_end - root.start,
      length: root.closing_start - root.opening_end,
      xml: inner_xml,
    }
  }
  doc.edit_source([change])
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
fn Session::custom_obj_next_media(
  self : Session,
  owner : String,
  media : Map[String, Bytes],
) -> (String, String) raise @failure.Failure {
  let links = self.relationships()
  for seq in 1..<=16384 {
    let path = "ppt/media/custom_obj_\{seq}.png"
    let rel = "odCustomObjImg\{seq}"
    if !self.opc.names.contains(path.to_lower()) &&
      !media.contains(path) &&
      !self.parts.contains(path) &&
      !links.iter().any(r => r.owner == owner && r.id == rel) {
      return (path, rel)
    }
  }
  @failure.reject("limit-exceeded", "Custom object image identities exhausted")
}

///|
fn Session::custom_obj_xml_part(
  self : Session,
  parts : Map[String, @xml.Document],
  path : String,
) -> @xml.Document raise @failure.Failure {
  match parts.get(path) {
    Some(doc) => doc
    None => self.opc.xml(path)
  }
}

///|
fn Session::custom_obj_add_rel_and_override(
  self : Session,
  parts : Map[String, @xml.Document],
  edits : Array[(String, @xml.Edit)],
  created_parts : Map[String, @xml.Document],
  owner : String,
  rel_id : String,
  rel_type : String,
  part_path : String,
  content_type : String,
) -> Unit raise @failure.Failure {
  let rels_path = relationship_part(owner)
  let rel_xml = "<Relationship xmlns=\"\{custom_obj_pkg_rel_uri}\" Id=\"\{custom_obj_xml_escape(rel_id)}\" Type=\"\{rel_type}\" Target=\"/\{custom_obj_xml_escape(part_path)}\"/>"
  if parts.contains(rels_path) || self.opc.names.contains(rels_path.to_lower()) {
    let cur = self.custom_obj_xml_part(parts, rels_path)
    let (next, step) = cur.edit_source([insertion(cur.nodes()[0], rel_xml)])
    parts[rels_path] = next
    if created_parts.contains(rels_path) {
      created_parts[rels_path] = next
    } else {
      edits.push((rels_path, step))
    }
  } else {
    let next = @xml.Document::parse(
      @utf8.encode(
        "<Relationships xmlns=\"\{custom_obj_pkg_rel_uri}\">\{rel_xml}</Relationships>",
      ),
      rels_path,
      self.budget.xml_depth,
      self.budget.entry_bytes,
    )
    parts[rels_path] = next
    created_parts[rels_path] = next
  }
  let types_path = "[Content_Types].xml"
  let cur_types = self.custom_obj_xml_part(parts, types_path)
  let target_name = "/" + part_path.to_lower()
  if !cur_types
    .nodes()
    .any(n => {
      n.parent == 0 &&
      n.name == "Override" &&
      n.attribute("PartName").map(v => v.to_lower()) == Some(target_name)
    }) {
    let override_xml = "<Override xmlns=\"\{custom_obj_content_types_uri}\" PartName=\"/\{custom_obj_xml_escape(part_path)}\" ContentType=\"\{content_type}\"/>"
    let (next_types, step) = cur_types.edit_source([
      insertion(cur_types.nodes()[0], override_xml),
    ])
    parts[types_path] = next_types
    edits.push((types_path, step))
  }
}

///|
fn Session::custom_obj_remove_rel_and_override(
  self : Session,
  parts : Map[String, @xml.Document],
  edits : Array[(String, @xml.Edit)],
  owner : String,
  rel_id : String,
  part_path : String,
) -> Unit raise @failure.Failure {
  let rels_path = relationship_part(owner)
  if parts.contains(rels_path) || self.opc.names.contains(rels_path.to_lower()) {
    let mut rels_doc = self.custom_obj_xml_part(parts, rels_path)
    for node in rels_doc.nodes() {
      if node.parent == 0 &&
        node.name == "Relationship" &&
        node.attribute("Id") == Some(rel_id) {
        let (next, step) = custom_obj_remove_node(rels_doc, node.id)
        rels_doc = next
        edits.push((rels_path, step))
        break
      }
    }
    parts[rels_path] = rels_doc
  }
  let types_path = "[Content_Types].xml"
  let mut types_doc = self.custom_obj_xml_part(parts, types_path)
  let target_name = "/" + part_path.to_lower()
  for node in types_doc.nodes() {
    if node.parent == 0 &&
      node.name == "Override" &&
      node.attribute("PartName").map(v => v.to_lower()) == Some(target_name) {
      let (next, step) = custom_obj_remove_node(types_doc, node.id)
      types_doc = next
      edits.push((types_path, step))
      break
    }
  }
  parts[types_path] = types_doc
}

///|
fn Session::custom_obj_write_meta(
  self : Session,
  items : Array[StoredCustomObject],
  parts : Map[String, @xml.Document],
  edits : Array[(String, @xml.Edit)],
  created_parts : Map[String, @xml.Document],
) -> Unit raise @failure.Failure {
  let inner_xml = custom_obj_serialize_inner(items)
  let xml = custom_obj_serialize_xml(items)
  if self.custom_obj_has_part(custom_obj_part) {
    let cur = self.custom_obj_xml_part(parts, custom_obj_part)
    let (next, step) = custom_obj_replace_root(cur, inner_xml)
    parts[custom_obj_part] = next
    edits.push((custom_obj_part, step))
  } else if self.opc.names.contains(custom_obj_part.to_lower()) {
    let cur = self.opc.xml(custom_obj_part)
    let (next, step) = custom_obj_replace_root(cur, inner_xml)
    parts[custom_obj_part] = next
    edits.push((custom_obj_part, step))
    self.custom_obj_add_rel_and_override(
      parts,
      edits,
      created_parts,
      self.main.part,
      custom_obj_rel_id,
      custom_obj_rel_type,
      custom_obj_part,
      "application/xml",
    )
  } else {
    let next = @xml.Document::parse(
      @utf8.encode(xml),
      custom_obj_part,
      self.budget.xml_depth,
      self.budget.entry_bytes,
    )
    parts[custom_obj_part] = next
    created_parts[custom_obj_part] = next
    self.custom_obj_add_rel_and_override(
      parts,
      edits,
      created_parts,
      self.main.part,
      custom_obj_rel_id,
      custom_obj_rel_type,
      custom_obj_part,
      "application/xml",
    )
  }
}

///|
fn Session::custom_obj_read_media(
  self : Session,
  path : String,
) -> Bytes raise @failure.Failure {
  match self.media.get(path) {
    Some(bytes) => bytes
    None => self.opc.read(path)
  }
}

///|
pub fn Session::upsert_custom_object(
  self : Session,
  revision : Int32,
  spec : CustomObjectSpec,
  png_bytes : Bytes,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  self.check_idle()
  check_custom_obj_id(spec.pluginId, "pluginId")
  check_custom_obj_id(spec.ns, "namespace")
  check_custom_obj_id(spec.objectId, "objectId")
  check_custom_obj_text_field(spec.version, 64, false, false, "version")
  check_custom_obj_payload(spec.payloadJson)
  check_custom_obj_geometry(spec.geometry)
  check_custom_obj_scene(spec.vectorScene)
  let (width_px, height_px) = check_custom_obj_png(png_bytes)
  let target_idx = self.custom_obj_resolve_slide(spec.geometry.target)
  let target_slide = self.slides[target_idx]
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
  let slides = self.slides.copy()
  let parts = self.parts.copy()
  let media = self.media.copy()
  let edits : Array[(String, @xml.Edit)] = []
  let created_parts : Map[String, @xml.Document] = Map([])
  let created_media : Map[String, Bytes] = Map([])
  let removed_media : Map[String, Bytes] = Map([])
  let (media_part, rel_id) = self.custom_obj_next_media(
    target_slide.tree.part,
    media,
  )
  media[media_part] = png_bytes
  created_media[media_part] = png_bytes
  self.custom_obj_add_rel_and_override(
    parts,
    edits,
    created_parts,
    target_slide.tree.part,
    rel_id,
    relationship_uri + "/image",
    media_part,
    "image/png",
  )
  let resolved_geometry : CustomObjectGeometry = {
    ..spec.geometry,
    target: target_slide.tree.part,
  }
  let shape_id = match existing_idx {
    Some(idx) => {
      let prev = items[idx]
      let old_bytes = self.custom_obj_read_media(prev.mediaPart)
      removed_media[prev.mediaPart] = old_bytes
      media.remove(prev.mediaPart)
      self.custom_obj_remove_rel_and_override(
        parts,
        edits,
        prev.slidePart,
        prev.relId,
        prev.mediaPart,
      )
      let markup = custom_obj_pic_markup(
        prev.shapeId,
        rel_id,
        spec.objectId,
        spec.ns,
        resolved_geometry,
      )
      if prev.slidePart == target_slide.tree.part {
        let doc = slides[target_idx].tree.document
        let (next_doc, step) = match custom_obj_find_pic(doc, prev.shapeId) {
          Some(pic_id) => {
            let pic_node = doc.node(pic_id)
            let parent = doc.node(pic_node.parent)
            doc.edit_source([
              {
                node: parent.id,
                offset: pic_node.start - parent.start,
                length: pic_node.end - pic_node.start,
                xml: markup,
              },
            ])
          }
          None => custom_obj_append_pic(doc, markup)
        }
        edits.push((target_slide.tree.part, step))
        slides[target_idx] = read_slide(
          self.opc,
          self.main,
          self.cache,
          Tree::new(target_slide.tree.part, next_doc),
          index=target_idx,
          parts~,
          date_time=self.date_time,
          media~,
        )
      } else {
        if slides.search_by(s => s.tree.part == prev.slidePart) is Some(old_idx) {
          let old_doc = slides[old_idx].tree.document
          if custom_obj_find_pic(old_doc, prev.shapeId) is Some(pic_id) {
            let (next_old, step) = custom_obj_remove_node(old_doc, pic_id)
            edits.push((prev.slidePart, step))
            slides[old_idx] = read_slide(
              self.opc,
              self.main,
              self.cache,
              Tree::new(prev.slidePart, next_old),
              index=old_idx,
              parts~,
              date_time=self.date_time,
              media~,
            )
          }
        }
        let (next_doc, step) = custom_obj_append_pic(
          slides[target_idx].tree.document,
          markup,
        )
        edits.push((target_slide.tree.part, step))
        slides[target_idx] = read_slide(
          self.opc,
          self.main,
          self.cache,
          Tree::new(target_slide.tree.part, next_doc),
          index=target_idx,
          parts~,
          date_time=self.date_time,
          media~,
        )
      }
      prev.shapeId
    }
    None => {
      let next_id = self.next_object_identity()
      let markup = custom_obj_pic_markup(
        next_id,
        rel_id,
        spec.objectId,
        spec.ns,
        resolved_geometry,
      )
      let (next_doc, step) = custom_obj_append_pic(
        slides[target_idx].tree.document,
        markup,
      )
      edits.push((target_slide.tree.part, step))
      slides[target_idx] = read_slide(
        self.opc,
        self.main,
        self.cache,
        Tree::new(target_slide.tree.part, next_doc),
        index=target_idx,
        parts~,
        date_time=self.date_time,
        media~,
      )
      next_id
    }
  }
  let stored : StoredCustomObject = {
    pluginId: spec.pluginId,
    ns: spec.ns,
    objectId: spec.objectId,
    version: spec.version,
    payloadJson: spec.payloadJson,
    geometry: resolved_geometry,
    vectorScene: spec.vectorScene,
    mediaPart: media_part,
    relId: rel_id,
    shapeId: shape_id,
    slidePart: target_slide.tree.part,
    widthPx: width_px,
    heightPx: height_px,
  }
  match existing_idx {
    Some(idx) => items[idx] = stored
    None => items.push(stored)
  }
  self.custom_obj_write_meta(items, parts, edits, created_parts)
  self.commit_slides(
    self.main,
    slides,
    edits,
    self.selection,
    parts~,
    created_parts~,
    media~,
    created_media~,
    removed_media~,
  )
  Json(
    Map([
      ("revision", Json(self.revision.to_double())),
      ("contentRevision", Json(self.content_revision.to_double())),
      ("object", custom_obj_to_json(stored)),
      ("objects", Json(items.map(custom_obj_to_json))),
    ]),
  )
}

///|
pub fn Session::delete_custom_object(
  self : Session,
  revision : Int32,
  ns : String,
  object_id : String,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  self.check_idle()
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
  let slides = self.slides.copy()
  let parts = self.parts.copy()
  let media = self.media.copy()
  let edits : Array[(String, @xml.Edit)] = []
  let created_parts : Map[String, @xml.Document] = Map([])
  let removed : Map[String, @xml.Document] = Map([])
  let removed_media : Map[String, Bytes] = Map([])
  let old_bytes = self.custom_obj_read_media(target.mediaPart)
  removed_media[target.mediaPart] = old_bytes
  media.remove(target.mediaPart)
  self.custom_obj_remove_rel_and_override(
    parts,
    edits,
    target.slidePart,
    target.relId,
    target.mediaPart,
  )
  if slides.search_by(s => s.tree.part == target.slidePart) is Some(s_idx) {
    let slide_doc = slides[s_idx].tree.document
    if custom_obj_find_pic(slide_doc, target.shapeId) is Some(pic_id) {
      let (next_doc, step) = custom_obj_remove_node(slide_doc, pic_id)
      edits.push((target.slidePart, step))
      slides[s_idx] = read_slide(
        self.opc,
        self.main,
        self.cache,
        Tree::new(target.slidePart, next_doc),
        index=s_idx,
        parts~,
        date_time=self.date_time,
        media~,
      )
    }
  }
  ignore(items.remove(idx))
  if items.is_empty() {
    let meta_doc = self.custom_obj_xml_part(parts, custom_obj_part)
    removed[custom_obj_part] = meta_doc
    parts.remove(custom_obj_part)
    self.custom_obj_remove_rel_and_override(
      parts,
      edits,
      self.main.part,
      custom_obj_rel_id,
      custom_obj_part,
    )
  } else {
    self.custom_obj_write_meta(items, parts, edits, created_parts)
  }
  self.commit_slides(
    self.main,
    slides,
    edits,
    self.selection,
    parts~,
    created_parts~,
    media~,
    removed~,
    removed_media~,
  )
  Json(
    Map([
      ("revision", Json(self.revision.to_double())),
      ("contentRevision", Json(self.content_revision.to_double())),
      ("deleted", Json(true)),
      ("objectId", Json(object_id)),
      ("objects", Json(items.map(custom_obj_to_json))),
    ]),
  )
}

///|
pub fn Session::duplicate_custom_object(
  self : Session,
  revision : Int32,
  ns : String,
  object_id : String,
  new_object_id~ : String? = None,
  offset_x~ : Double = 12.0,
  offset_y~ : Double = 12.0,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  self.check_idle()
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
  let png_bytes = self.custom_obj_read_media(source.mediaPart)
  let next_geometry : CustomObjectGeometry = {
    ..source.geometry,
    x: source.geometry.x + offset_x,
    y: source.geometry.y + offset_y,
    target: source.slidePart,
  }
  self.upsert_custom_object(
    revision,
    {
      pluginId: source.pluginId,
      ns: source.ns,
      objectId: copy_id,
      version: source.version,
      payloadJson: source.payloadJson,
      geometry: next_geometry,
      vectorScene: source.vectorScene,
    },
    png_bytes,
  )
}

///|
pub fn Session::list_custom_objects(
  self : Session,
  revision? : Int32,
  ns? : String,
) -> Json raise @failure.Failure {
  if revision is Some(rev) {
    self.check_revision(rev)
  } else {
    self.check()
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
