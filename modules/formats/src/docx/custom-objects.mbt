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
    buf.write_string(" drawingId=\"\{item.drawingId}\"")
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
      "malformed-docx", "Invalid custom objects metadata root element",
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
                  "malformed-docx", "Corrupt custom object vectorScene JSON",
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
      drawingId: custom_obj_parse_int(node.attribute("drawingId"), 0),
      widthPx: custom_obj_parse_int(node.attribute("widthPx"), 1),
      heightPx: custom_obj_parse_int(node.attribute("heightPx"), 1),
    })
  }
  out
}

///|
fn custom_obj_remove_child(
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
fn Session::custom_obj_rels_path(self : Session) -> String {
  let segments = self.main.split("/").to_array()
  let directory = segments[:segments.length() - 1]
    .map(value => value.to_owned())
    .join("/")
  let path = (if directory.is_empty() { "" } else { directory + "/" }) +
    "_rels/" +
    segments.last().unwrap().to_owned() +
    ".rels"
  self.opc.names.get(path.to_lower()).unwrap_or(path)
}

///|
fn Session::custom_obj_media_prefix(self : Session) -> String {
  let segments = self.main.split("/").to_array()
  let directory = segments[:segments.length() - 1]
    .map(value => value.to_owned())
    .join("/")
  if directory.is_empty() {
    ""
  } else {
    directory + "/"
  }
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
fn custom_obj_drawing_markup(
  drawing_id : Int32,
  rel_id : String,
  object_id : String,
  ns : String,
  width : Double,
  height : Double,
) -> String raise @failure.Failure {
  let cx = (width * 12700.0).round().to_int64().to_string()
  let cy = (height * 12700.0).round().to_int64().to_string()
  let descr = custom_obj_xml_escape("custom-object:" + object_id)
  let title = custom_obj_xml_escape(ns + ":" + object_id)
  "<w:drawing xmlns:w=\"\{word_uri}\" xmlns:wp=\"\{picture_inline_uri}\" xmlns:a=\"\{picture_drawing_uri}\" xmlns:pic=\"\{custom_obj_pic_uri}\" xmlns:r=\"\{custom_obj_office_rel_uri}\"><wp:inline><wp:extent cx=\"\{cx}\" cy=\"\{cy}\"/><wp:docPr id=\"\{drawing_id}\" name=\"CustomObject \{drawing_id}\" descr=\"\{descr}\" title=\"\{title}\"/><wp:cNvGraphicFramePr><a:graphicFrameLocks noChangeAspect=\"1\"/></wp:cNvGraphicFramePr><a:graphic><a:graphicData uri=\"\{custom_obj_pic_uri}\"><pic:pic><pic:nvPicPr><pic:cNvPr id=\"\{drawing_id}\" name=\"CustomObject \{drawing_id}\"/><pic:cNvPicPr/></pic:nvPicPr><pic:blipFill><a:blip r:embed=\"\{custom_obj_xml_escape(rel_id)}\"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill><pic:spPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"\{cx}\" cy=\"\{cy}\"/></a:xfrm><a:prstGeom prst=\"rect\"/></pic:spPr></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing>"
}

///|
fn custom_obj_find_drawing(doc : @xml.Document, drawing_id : Int32) -> Int32? {
  let target_id = drawing_id.to_string()
  let nodes = doc.nodes()
  for node in nodes {
    if node.uri == picture_inline_uri &&
      node.name == "docPr" &&
      node.attribute("id") == Some(target_id) {
      let mut cur = node.id
      while cur >= 0 {
        guard doc.find_node(cur) is Some(cur_node) else { break }
        if cur_node.uri == word_uri && cur_node.name == "drawing" {
          return Some(cur)
        }
        cur = cur_node.parent
      }
    }
  }
  None
}

///|
fn custom_obj_append_drawing(
  doc : @xml.Document,
  drawing_xml : String,
) -> (@xml.Document, @xml.Edit, Int32) raise @failure.Failure {
  let nodes = doc.nodes()
  let mut body_id = -1
  let mut last_p = -1
  let mut sect_pr = -1
  for node in nodes {
    if node.parent == 0 && node.uri == word_uri && node.name == "body" {
      body_id = node.id
      break
    }
  }
  guard body_id >= 0 else {
    @failure.reject("malformed-docx", "Missing document body")
  }
  for child in doc.children(body_id) {
    if child.uri == word_uri && child.name == "p" {
      last_p = child.id
    } else if child.uri == word_uri && child.name == "sectPr" {
      sect_pr = child.id
    }
  }
  let run_xml = "<w:r xmlns:w=\"\{word_uri}\">\{drawing_xml}</w:r>"
  if last_p >= 0 {
    let (next, step) = {
      let p = doc.node(last_p)
      let change : @xml.SourceChange = if p.empty {
        {
          node: p.id,
          offset: p.opening_end - p.start - 2,
          length: 1,
          xml: ">" + run_xml + "</" + p.qualified,
        }
      } else {
        {
          node: p.id,
          offset: p.closing_start - p.start,
          length: 0,
          xml: run_xml,
        }
      }
      doc.edit_source([change])
    }
    return (next, step, last_p)
  }
  let para_xml = "<w:p xmlns:w=\"\{word_uri}\">\{run_xml}</w:p>"
  let (next, step) = if sect_pr >= 0 {
    let body = doc.node(body_id)
    let sp = doc.node(sect_pr)
    doc.edit_source([
      {
        node: body_id,
        offset: sp.start - body.start,
        length: 0,
        xml: para_xml,
      },
    ])
  } else {
    append_part_xml(doc, para_xml)
  }
  let mut p_id = body_id
  for n in next.nodes() {
    if n.parent == body_id && n.uri == word_uri && n.name == "p" {
      p_id = n.id
    }
  }
  (next, step, p_id)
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
  media : Map[String, Bytes],
) -> (String, String) raise @failure.Failure {
  let prefix = self.custom_obj_media_prefix()
  let links = self.relationships()
  let owner = self.main
  for seq in 1..<=16384 {
    let path = prefix + "media/custom_obj_\{seq}.png"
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
fn Session::custom_obj_remove_rel_and_override(
  self : Session,
  parts : Map[String, @xml.Document],
  edits : Map[String, Array[@xml.Edit]],
  rels_path : String,
  rel_id : String,
  part_path : String,
) -> Unit raise @failure.Failure {
  if parts.contains(rels_path) || self.opc.names.contains(rels_path.to_lower()) {
    let mut rels_doc = parts
      .get(rels_path)
      .unwrap_or_else(() => self.part_xml(rels_path))
    for node in rels_doc.nodes() {
      if node.parent == 0 &&
        node.name == "Relationship" &&
        node.attribute("Id") == Some(rel_id) {
        let (next, step) = custom_obj_remove_child(rels_doc, node.id)
        rels_doc = next
        edits.get_or_init(rels_path, () => []).push(step)
        break
      }
    }
    parts[rels_path] = rels_doc
  }
  let types_path = self.opc.names["[content_types].xml"]
  let mut types_doc = parts
    .get(types_path)
    .unwrap_or_else(() => self.part_xml(types_path))
  let target_name = "/" + part_path.to_lower()
  for node in types_doc.nodes() {
    if node.parent == 0 &&
      node.name == "Override" &&
      node.attribute("PartName").map(v => v.to_lower()) == Some(target_name) {
      let (next, step) = custom_obj_remove_child(types_doc, node.id)
      types_doc = next
      edits.get_or_init(types_path, () => []).push(step)
      break
    }
  }
  parts[types_path] = types_doc
}

///|
fn Session::custom_obj_add_rel_and_override(
  self : Session,
  parts : Map[String, @xml.Document],
  edits : Map[String, Array[@xml.Edit]],
  created : Map[String, @xml.Document],
  rels_path : String,
  rel_id : String,
  rel_type : String,
  part_path : String,
  content_type : String,
) -> Unit raise @failure.Failure {
  let rel_xml = "<Relationship xmlns=\"\{custom_obj_pkg_rel_uri}\" Id=\"\{custom_obj_xml_escape(rel_id)}\" Type=\"\{rel_type}\" Target=\"/\{custom_obj_xml_escape(part_path)}\"/>"
  if parts.contains(rels_path) || self.opc.names.contains(rels_path.to_lower()) {
    let cur = parts
      .get(rels_path)
      .unwrap_or_else(() => self.part_xml(rels_path))
    let (next, step) = append_part_xml(cur, rel_xml)
    parts[rels_path] = next
    if created.contains(rels_path) {
      created[rels_path] = next
    } else {
      edits.get_or_init(rels_path, () => []).push(step)
    }
  } else {
    let next = @xml.Document::parse(
      @utf8.encode(
        "<Relationships xmlns=\"\{custom_obj_pkg_rel_uri}\">\{rel_xml}</Relationships>",
      ),
      rels_path,
      self.opc.budget.xml_depth,
      self.opc.budget.entry_bytes,
    )
    parts[rels_path] = next
    created[rels_path] = next
    self.ensure_relationship_type(rels_path, parts, edits)
  }
  let types_path = self.opc.names["[content_types].xml"]
  let cur_types = parts
    .get(types_path)
    .unwrap_or_else(() => self.part_xml(types_path))
  let target_name = "/" + part_path.to_lower()
  if !cur_types
    .nodes()
    .any(n => {
      n.parent == 0 &&
      n.name == "Override" &&
      n.attribute("PartName").map(v => v.to_lower()) == Some(target_name)
    }) {
    let override_xml = "<Override xmlns=\"\{custom_obj_content_types_uri}\" PartName=\"/\{custom_obj_xml_escape(part_path)}\" ContentType=\"\{content_type}\"/>"
    let (next_types, step) = append_part_xml(cur_types, override_xml)
    parts[types_path] = next_types
    edits.get_or_init(types_path, () => []).push(step)
  }
}

///|
fn Session::custom_obj_write_meta(
  self : Session,
  items : Array[StoredCustomObject],
  parts : Map[String, @xml.Document],
  edits : Map[String, Array[@xml.Edit]],
  created : Map[String, @xml.Document],
  rels_path : String,
) -> Unit raise @failure.Failure {
  let inner_xml = custom_obj_serialize_inner(items)
  let xml = custom_obj_serialize_xml(items)
  if self.custom_obj_has_part(custom_obj_part) {
    let cur = parts
      .get(custom_obj_part)
      .unwrap_or_else(() => self.opc.xml(custom_obj_part))
    let (next, step) = custom_obj_replace_root(cur, inner_xml)
    parts[custom_obj_part] = next
    edits.get_or_init(custom_obj_part, () => []).push(step)
  } else if self.opc.names.contains(custom_obj_part.to_lower()) {
    let cur = self.opc.xml(custom_obj_part)
    let (next, step) = custom_obj_replace_root(cur, inner_xml)
    parts[custom_obj_part] = next
    edits.get_or_init(custom_obj_part, () => []).push(step)
    self.custom_obj_add_rel_and_override(
      parts, edits, created, rels_path, custom_obj_rel_id, custom_obj_rel_type, custom_obj_part,
      "application/xml",
    )
  } else {
    let next = @xml.Document::parse(
      @utf8.encode(xml),
      custom_obj_part,
      self.opc.budget.xml_depth,
      self.opc.budget.entry_bytes,
    )
    parts[custom_obj_part] = next
    created[custom_obj_part] = next
    self.custom_obj_add_rel_and_override(
      parts, edits, created, rels_path, custom_obj_rel_id, custom_obj_rel_type, custom_obj_part,
      "application/xml",
    )
  }
}

///|
fn Session::custom_obj_edit_bytes(
  xml : Array[@xml.Edit],
  edits : Map[String, Array[@xml.Edit]],
  created : Map[String, @xml.Document],
  removed_parts : Map[String, @xml.Document],
) -> Int32 raise @failure.Failure {
  let mut count = xml_part_edit_bytes(edits, created)
  for step in xml {
    let size = edit_bytes(step)
    guard size <= history_byte_limit - count else {
      @failure.reject(
        "limit-exceeded", "Custom object edit exceeds history budget",
      )
    }
    count += size
  }
  for _, doc in removed_parts {
    let size = doc.source().length() * 2
    guard size <= history_byte_limit - count else {
      @failure.reject(
        "limit-exceeded", "Custom object edit exceeds history budget",
      )
    }
    count += size
  }
  count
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
  self.check_encrypted_edit()
  check_custom_obj_id(spec.pluginId, "pluginId")
  check_custom_obj_id(spec.ns, "namespace")
  check_custom_obj_id(spec.objectId, "objectId")
  check_custom_obj_text_field(spec.version, 64, false, false, "version")
  check_custom_obj_payload(spec.payloadJson)
  check_custom_obj_geometry(spec.geometry)
  check_custom_obj_scene(spec.vectorScene)
  let (width_px, height_px) = check_custom_obj_png(png_bytes)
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
  let parts = self.parts.copy()
  let media = self.media.copy()
  let edits : Map[String, Array[@xml.Edit]] = Map([])
  let created : Map[String, @xml.Document] = Map([])
  let created_media : Map[String, Bytes] = Map([])
  let removed_media : Map[String, Bytes] = Map([])
  let rels_path = self.custom_obj_rels_path()
  let (media_part, rel_id) = self.custom_obj_next_media(media)
  media[media_part] = png_bytes
  created_media[media_part] = png_bytes
  self.custom_obj_add_rel_and_override(
    parts,
    edits,
    created,
    rels_path,
    rel_id,
    custom_obj_office_rel_uri + "/image",
    media_part,
    "image/png",
  )
  let document = self.document()
  let (drawing_id, candidate, doc_edit, para_id) = match existing_idx {
    Some(idx) => {
      let prev = items[idx]
      let old_bytes = self.custom_obj_read_media(prev.mediaPart)
      removed_media[prev.mediaPart] = old_bytes
      media.remove(prev.mediaPart)
      self.custom_obj_remove_rel_and_override(
        parts,
        edits,
        rels_path,
        prev.relId,
        prev.mediaPart,
      )
      let markup = custom_obj_drawing_markup(
        prev.drawingId,
        rel_id,
        spec.objectId,
        spec.ns,
        spec.geometry.width,
        spec.geometry.height,
      )
      match custom_obj_find_drawing(document, prev.drawingId) {
        Some(draw_id) => {
          let draw_node = document.node(draw_id)
          let parent = document.node(draw_node.parent)
          let (next_doc, step) = document.edit_source([
            {
              node: parent.id,
              offset: draw_node.start - parent.start,
              length: draw_node.end - draw_node.start,
              xml: markup,
            },
          ])
          (prev.drawingId, next_doc, step, draw_node.parent)
        }
        None => {
          let (next_doc, step, p_id) = custom_obj_append_drawing(
            document, markup,
          )
          (prev.drawingId, next_doc, step, p_id)
        }
      }
    }
    None => {
      let next_id = self.next_drawing_identity()
      let markup = custom_obj_drawing_markup(
        next_id,
        rel_id,
        spec.objectId,
        spec.ns,
        spec.geometry.width,
        spec.geometry.height,
      )
      let (next_doc, step, p_id) = custom_obj_append_drawing(document, markup)
      (next_id, next_doc, step, p_id)
    }
  }
  let stored : StoredCustomObject = {
    pluginId: spec.pluginId,
    ns: spec.ns,
    objectId: spec.objectId,
    version: spec.version,
    payloadJson: spec.payloadJson,
    geometry: spec.geometry,
    vectorScene: spec.vectorScene,
    mediaPart: media_part,
    relId: rel_id,
    drawingId: drawing_id,
    widthPx: width_px,
    heightPx: height_px,
  }
  match existing_idx {
    Some(idx) => items[idx] = stored
    None => items.push(stored)
  }
  self.custom_obj_write_meta(items, parts, edits, created, rels_path)
  let xml = [doc_edit]
  let bytes = Session::custom_obj_edit_bytes(xml, edits, created, Map([]))
  self.commit_edit(
    {
      xml,
      parts: edits,
      created,
      created_media,
      before: self.selection,
      after: self.selection,
      paragraphs: [para_id],
      bytes,
    },
    candidate,
    parts~,
    media~,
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
  self.check_encrypted_edit()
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
  let parts = self.parts.copy()
  let media = self.media.copy()
  let edits : Map[String, Array[@xml.Edit]] = Map([])
  let created : Map[String, @xml.Document] = Map([])
  let removed_parts : Map[String, @xml.Document] = Map([])
  let removed_media : Map[String, Bytes] = Map([])
  let rels_path = self.custom_obj_rels_path()
  let old_bytes = self.custom_obj_read_media(target.mediaPart)
  removed_media[target.mediaPart] = old_bytes
  media.remove(target.mediaPart)
  self.custom_obj_remove_rel_and_override(
    parts,
    edits,
    rels_path,
    target.relId,
    target.mediaPart,
  )
  let document = self.document()
  let (candidate, xml, paragraphs) = match
    custom_obj_find_drawing(document, target.drawingId) {
    Some(draw_id) => {
      let draw_node = document.node(draw_id)
      let (next_doc, step) = custom_obj_remove_child(document, draw_id)
      (next_doc, [step], [draw_node.parent])
    }
    None => (document, [], [])
  }
  ignore(items.remove(idx))
  if items.is_empty() {
    let meta_doc = parts
      .get(custom_obj_part)
      .unwrap_or_else(() => self.opc.xml(custom_obj_part))
    removed_parts[custom_obj_part] = meta_doc
    parts.remove(custom_obj_part)
    self.custom_obj_remove_rel_and_override(
      parts, edits, rels_path, custom_obj_rel_id, custom_obj_part,
    )
  } else {
    self.custom_obj_write_meta(items, parts, edits, created, rels_path)
  }
  let bytes = Session::custom_obj_edit_bytes(xml, edits, created, removed_parts)
  self.commit_edit(
    {
      xml,
      parts: edits,
      created,
      created_media: Map([]),
      before: self.selection,
      after: self.selection,
      paragraphs,
      bytes,
    },
    candidate,
    parts~,
    media~,
    removed_parts~,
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
  self.check_encrypted_edit()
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
    ignore(self.document())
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
