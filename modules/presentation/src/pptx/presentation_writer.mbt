///|
/// Slide/relationships XML builders, unique OPC part/ID allocators, and surgical
/// serializers for `ppt/presentation.xml` and `ppt/_rels/presentation.xml.rels`.

///|
fn build_minimal_slide_xml() -> Bytes {
  let xml = XML_HEADER +
    "<p:sld xmlns:a=\"\{A_NS}\" xmlns:r=\"\{R_NS}\" xmlns:p=\"\{P_NS}\">" +
    "<p:cSld><p:spTree>" +
    "<p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>" +
    "<p:grpSpPr/>" +
    "</p:spTree></p:cSld>" +
    "<p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr>" +
    "</p:sld>"
  @utf8.encode(xml)
}

///|
fn build_rels_xml(
  entries : Array[(String, String, String, Bool)],
) -> Bytes raise @base.CoreError {
  let buf = StringBuilder()
  buf.write_string(XML_HEADER)
  buf.write_string("<Relationships xmlns=\"\{RELS_NS}\">")
  for entry in entries {
    let id = @xml.escape_xml_attr(entry.0)
    let kind = @xml.escape_xml_attr(entry.1)
    let target = @xml.escape_xml_attr(entry.2)
    let mode = if entry.3 { " TargetMode=\"External\"" } else { "" }
    buf.write_string(
      "<Relationship Id=\"\{id}\" Type=\"\{kind}\" Target=\"\{target}\"\{mode}/>",
    )
  }
  buf.write_string("</Relationships>")
  @utf8.encode(buf.to_string())
}

///|
priv struct RelInfo {
  id : String
  canonical_kind : String
  target : String
  external : Bool
}

///|
fn parse_rels_bytes(
  owner : String,
  raw_bytes : Bytes,
) -> (Array[RelInfo], @xml.XmlDocument) raise @base.CoreError {
  let doc = @xml.XmlDocument::parse_bytes(raw_bytes)
  let nodes = doc.nodes()
  let out : Array[RelInfo] = []
  for cid in doc.root().children {
    let n = nodes[cid]
    if n.local_name != "Relationship" {
      continue
    }
    guard n.attribute("Id") is Some(id) &&
      n.attribute("Type") is Some(kind) &&
      n.attribute("Target") is Some(raw_target) else {
      continue
    }
    let external = n.attribute("TargetMode").unwrap_or("Internal") == "External"
    let target = if external {
      raw_target
    } else {
      @opc.resolve_target(owner, raw_target)
    }
    out.push({
      id,
      canonical_kind: @xml.normalize_ooxml_uri(kind),
      target,
      external,
    })
  }
  (out, doc)
}

///|
fn collect_part_rels(
  opc : @opc.OpcPackage,
  state : @model.PresentationState,
  owner : String,
) -> Array[RelInfo] raise @base.CoreError {
  let rels_path = @opc.rels_path_for_part(owner)
  match state.pending_part_override(rels_path) {
    Some(bytes) => {
      let (rels, _) = parse_rels_bytes(owner, bytes)
      rels
    }
    None =>
      if opc.has_part(owner) {
        let out : Array[RelInfo] = []
        for r in opc.relationships_for(owner) {
          out.push({
            id: r.id,
            canonical_kind: r.canonical_kind,
            target: r.target,
            external: r.external,
          })
        }
        out
      } else {
        []
      }
  }
}

///|
fn rewrite_rels_xml_surgical(
  raw_bytes : Bytes,
  target_overrides : Map[String, String],
  omit_ids : Map[String, Bool],
) -> Bytes raise @base.CoreError {
  let doc = @xml.XmlDocument::parse_bytes(raw_bytes)
  let nodes = doc.nodes()
  let patches : Array[@xml.XmlPatch] = []
  for cid in doc.root().children {
    let child = nodes[cid]
    if child.local_name != "Relationship" {
      continue
    }
    guard child.attribute("Id") is Some(id) else { continue }
    if omit_ids.contains(id) {
      patches.push(
        @xml.XmlPatch::new(
          start=child.raw_start,
          end=child.raw_end,
          replacement="",
        ),
      )
      continue
    }
    if target_overrides.get(id) is Some(new_target) {
      if child.find_attribute("Target") is Some(attr) {
        patches.push(
          @xml.XmlPatch::new(
            start=attr.value_start,
            end=attr.value_end,
            replacement=@xml.escape_xml_attr(new_target),
          ),
        )
      }
    }
  }
  let patched = @xml.apply_text_patches(doc.source(), patches)
  @utf8.encode(patched)
}

///|
fn collect_used_part_keys(
  opc : @opc.OpcPackage,
  state : @model.PresentationState,
) -> Map[String, Bool] {
  let used : Map[String, Bool] = Map([])
  for name in opc.part_names() {
    used[name.to_lower()] = true
  }
  for slot in state.to_array() {
    used[slot.part_path.to_lower()] = true
  }
  for pair in state.pending_part_overrides() {
    used[pair.0.to_lower()] = true
  }
  for path in state.pending_deleted_parts() {
    used[path.to_lower()] = true
  }
  for path in state.pending_deleted_media() {
    used[path.to_lower()] = true
  }
  used
}

///|
fn allocate_unique_part_path(
  used : Map[String, Bool],
  prefix : String,
  suffix : String,
) -> String {
  let mut n = 1
  for ;; {
    let candidate = "\{prefix}\{n}\{suffix}"
    let key = candidate.to_lower()
    if !used.contains(key) {
      used[key] = true
      return candidate
    }
    n += 1
  }
}

///|
fn PptxContainer::allocate_slide_part_path(
  self : PptxContainer,
  used : Map[String, Bool],
) -> String {
  let mut n = self.next_slide_num
  for ;; {
    let candidate = "ppt/slides/slide\{n}.xml"
    let key = candidate.to_lower()
    if !used.contains(key) {
      used[key] = true
      self.next_slide_num = n + 1
      return candidate
    }
    n += 1
  }
}

///|
fn PptxContainer::allocate_slide_id(
  self : PptxContainer,
  state : @model.PresentationState,
) -> @base.NodeId {
  let mut candidate = self.next_slide_id
  for id in state.slide_ids() {
    if id.value() >= candidate {
      candidate = id.value() + 1UL
    }
  }
  self.next_slide_id = candidate + 1UL
  @base.NodeId::new(candidate)
}

///|
fn PptxContainer::allocate_pres_rel_id(
  self : PptxContainer,
  state : @model.PresentationState,
) -> String raise @base.CoreError {
  let used : Map[String, Bool] = Map([])
  for rel in self.opc.relationships_for(self.main_part) {
    used[rel.id] = true
  }
  for slot in state.to_array() {
    used[slot.rel_id] = true
  }
  let mut n = self.next_pres_rel_num
  for ;; {
    let candidate = "rId\{n}"
    if !used.contains(candidate) {
      self.next_pres_rel_num = n + 1
      return candidate
    }
    n += 1
  }
}

///|
/// Surgically rewrite ONLY `<p:sldIdLst>` inside `ppt/presentation.xml` matching `state` order.
pub fn serialize_presentation_xml_surgical(
  doc : @xml.XmlDocument,
  state : @model.PresentationState,
) -> Bytes raise @base.CoreError {
  let root = doc.root()
  let nodes = doc.nodes()
  let (p_prefix, p_xmlns) = doc.resolve_tag_context(root.id, P_NS)
  let (r_prefix, r_xmlns) = doc.resolve_tag_context(root.id, R_NS)
  let inner_buf = StringBuilder()
  for slot in state.to_array() {
    inner_buf.write_string(
      "<\{p_prefix}sldId\{p_xmlns} id=\"\{slot.slide_id.value()}\" \{r_prefix}id=\"\{@xml.escape_xml_attr(slot.rel_id)}\"/>",
    )
  }
  let inner = inner_buf.to_string()
  let patches : Array[@xml.XmlPatch] = []
  match first_child(doc, root.id, P_NS, "sldIdLst") {
    Some(lst_id) => {
      let lst_node = nodes[lst_id]
      if !inner.is_empty() && r_xmlns.is_empty() {
        doc.verify_fragment_semantic(lst_id, inner, expected_canonical_ns=P_NS)
      }
      if lst_node.empty {
        patches.push(
          @xml.XmlPatch::new(
            start=lst_node.raw_end - 2,
            end=lst_node.raw_end,
            replacement=">\{inner}</\{lst_node.qualified_name}>",
          ),
        )
      } else {
        patches.push(
          @xml.XmlPatch::new(
            start=lst_node.opening_end,
            end=lst_node.closing_start,
            replacement=inner,
          ),
        )
      }
    }
    None => {
      let frag = "<\{p_prefix}sldIdLst\{p_xmlns}\{r_xmlns}>\{inner}</\{p_prefix}sldIdLst>"
      let insert_pos = match first_child(doc, root.id, P_NS, "sldSz") {
        Some(sz_id) => nodes[sz_id].raw_start
        None =>
          match first_child(doc, root.id, P_NS, "notesSz") {
            Some(nsz_id) => nodes[nsz_id].raw_start
            None =>
              match first_child(doc, root.id, P_NS, "defaultTextStyle") {
                Some(dt_id) => nodes[dt_id].raw_start
                None => root.closing_start
              }
          }
      }
      patches.push(
        @xml.XmlPatch::new(start=insert_pos, end=insert_pos, replacement=frag),
      )
    }
  }
  let patched = @xml.apply_text_patches(doc.source(), patches)
  @utf8.encode(patched)
}

///|
/// Surgically update slide `<Relationship>` entries in `ppt/_rels/presentation.xml.rels`,
/// preserving masters, themes, notesMaster, presProps, viewProps, tableStyles, and unknown rels.
pub fn serialize_presentation_rels_surgical(
  opc : @opc.OpcPackage,
  main_part : String,
  state : @model.PresentationState,
) -> (String, Bytes) raise @base.CoreError {
  let rels_path = @opc.rels_path_for_part(main_part)
  let raw_bytes = opc.read_part(rels_path)
  let doc = @xml.XmlDocument::parse_bytes(raw_bytes)
  let nodes = doc.nodes()
  let live_by_rel_id : Map[String, @model.SlideSlot] = Map([])
  for slot in state.to_array() {
    live_by_rel_id[slot.rel_id] = slot
  }
  let mut slide_rel_kind = SLIDE_REL
  let present_rel_ids : Map[String, Bool] = Map([])
  let patches : Array[@xml.XmlPatch] = []
  for cid in doc.root().children {
    let child = nodes[cid]
    if child.local_name != "Relationship" {
      continue
    }
    guard child.attribute("Id") is Some(id) &&
      child.attribute("Type") is Some(kind) else {
      continue
    }
    let canonical = @xml.normalize_ooxml_uri(kind)
    if canonical != SLIDE_REL {
      continue
    }
    slide_rel_kind = kind
    if live_by_rel_id.get(id) is Some(slot) {
      present_rel_ids[id] = true
      let desired = relative_target(main_part, slot.part_path)
      if child.find_attribute("Target") is Some(attr) && attr.value != desired {
        patches.push(
          @xml.XmlPatch::new(
            start=attr.value_start,
            end=attr.value_end,
            replacement=@xml.escape_xml_attr(desired),
          ),
        )
      }
    } else {
      patches.push(
        @xml.XmlPatch::new(
          start=child.raw_start,
          end=child.raw_end,
          replacement="",
        ),
      )
    }
  }
  let inserts = StringBuilder()
  let escaped_kind = @xml.escape_xml_attr(slide_rel_kind)
  for slot in state.to_array() {
    if !present_rel_ids.contains(slot.rel_id) {
      let escaped_id = @xml.escape_xml_attr(slot.rel_id)
      let escaped_target = @xml.escape_xml_attr(
        relative_target(main_part, slot.part_path),
      )
      inserts.write_string(
        "<Relationship Id=\"\{escaped_id}\" Type=\"\{escaped_kind}\" Target=\"\{escaped_target}\"/>",
      )
    }
  }
  let insert_str = inserts.to_string()
  if !insert_str.is_empty() {
    let root = doc.root()
    if root.empty {
      patches.push(
        @xml.XmlPatch::new(
          start=root.raw_end - 2,
          end=root.raw_end,
          replacement=">\{insert_str}</\{root.qualified_name}>",
        ),
      )
    } else {
      patches.push(
        @xml.XmlPatch::new(
          start=root.closing_start,
          end=root.closing_start,
          replacement=insert_str,
        ),
      )
    }
  }
  let patched = @xml.apply_text_patches(doc.source(), patches)
  (rels_path, @utf8.encode(patched))
}
