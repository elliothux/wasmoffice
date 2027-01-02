///|
/// Surgical DOCX writer rewriting ONLY the main document XML part when paragraphs
/// are dirty and passing all untouched OPC parts through byte-for-byte.

///|
/// Telemetry describing how a DOCX archive save executed.
#derive(Debug, Eq)
pub struct DocxSaveMetrics {
  rewritten_parts : Int32
  passthrough_parts : Int32
  deleted_parts : Int32
  bytes_read : Int32
  serialized_xml_parts : ReadOnlyArray[String]
}

///|
fn is_xml_ws(cu : UInt16) -> Bool {
  cu == ' ' || cu == '\t' || cu == '\r' || cu == '\n'
}

///|
fn needs_xml_space_preserve(text : String) -> Bool {
  let len = text.length()
  if len == 0 {
    return false
  }
  if is_xml_ws(text[0]) || is_xml_ws(text[len - 1]) {
    return true
  }
  let mut prev_space = false
  for i in 0..<len {
    let cu = text[i]
    if cu == '\t' || cu == '\r' || cu == '\n' {
      return true
    }
    if cu == ' ' {
      if prev_space {
        return true
      }
      prev_space = true
    } else {
      prev_space = false
    }
  }
  false
}

///|
fn declaration_encoding_patch(doc : @xml.XmlDocument) -> @xml.XmlPatch? {
  let decl_end = doc.declaration_end()
  if decl_end <= 0 {
    return None
  }
  let source = doc.source()
  let mut i = 5
  while i < decl_end - 2 {
    while i < decl_end - 2 && is_xml_ws(source[i]) {
      i += 1
    }
    let name_start = i
    while i < decl_end - 2 &&
          !is_xml_ws(source[i]) &&
          source[i] != '=' &&
          source[i] != '?' {
      i += 1
    }
    let name = source[name_start:i].to_owned()
    while i < decl_end - 2 && is_xml_ws(source[i]) {
      i += 1
    }
    if i >= decl_end - 2 || source[i] != '=' {
      return None
    }
    i += 1
    while i < decl_end - 2 && is_xml_ws(source[i]) {
      i += 1
    }
    if i >= decl_end - 2 || (source[i] != '"' && source[i] != '\'') {
      return None
    }
    let quote = source[i]
    i += 1
    let val_start = i
    while i < decl_end - 2 && source[i] != quote {
      i += 1
    }
    if i >= decl_end - 2 {
      return None
    }
    let val_end = i
    let val = source[val_start:val_end].to_owned().to_lower()
    i += 1
    if name == "encoding" {
      if val == "utf-8" || val == "utf8" {
        return None
      }
      return Some(
        @xml.XmlPatch::new(start=val_start, end=val_end, replacement="UTF-8"),
      )
    }
  }
  None
}

///|
fn has_inline_control_char(text : String) -> Bool {
  for i in 0..<text.length() {
    let cu = text[i]
    if cu == '\n' || cu == '\r' || cu == '\t' {
      return true
    }
  }
  false
}

///|
fn has_plain_text_segment(text : String) -> Bool {
  for i in 0..<text.length() {
    let cu = text[i]
    if cu != '\n' && cu != '\r' && cu != '\t' {
      return true
    }
  }
  false
}

///|
fn has_non_space_t_attr(t_node : @xml.XmlNode) -> Bool {
  for attr in t_node.attributes {
    if !(attr.local_name == "space" && attr.namespace_uri == XML_NS) {
      return true
    }
  }
  false
}

///|
fn t_opening_tag(
  doc : @xml.XmlDocument,
  t_node_id : Int32,
  chunk : String,
  has_preserve_hint : Bool,
  is_first_piece : Bool,
  per_segment_preserve~ : Bool = false,
) -> String raise @base.CoreError {
  let t_node = doc.nodes()[t_node_id]
  let existing_space = t_node.find_attribute("space", uri=XML_NS)
  let had_preserve = if per_segment_preserve {
    false
  } else {
    has_preserve_hint ||
    (match existing_space {
      Some(attr) => attr.value == "preserve"
      None => false
    })
  }
  let want_preserve = needs_xml_space_preserve(chunk) || had_preserve
  let omit_attr_qnames : Array[String] = []
  let extra_attrs : Array[(String, String)] = []
  match existing_space {
    Some(attr) =>
      if want_preserve {
        if !is_first_piece || attr.value != "preserve" {
          omit_attr_qnames.push(attr.qualified_name)
          extra_attrs.push(("xml:space", "preserve"))
        }
      } else if per_segment_preserve &&
        is_first_piece &&
        attr.value == "preserve" {
        omit_attr_qnames.push(attr.qualified_name)
      }
    None => if want_preserve { extra_attrs.push(("xml:space", "preserve")) }
  }
  if is_first_piece {
    doc.build_opening_tag(
      t_node_id,
      omit_attr_qnames~,
      extra_attrs~,
      include_namespaces=true,
      include_attrs=true,
    )
  } else {
    doc.build_opening_tag(
      t_node_id,
      omit_attr_qnames~,
      extra_attrs~,
      include_namespaces=true,
      include_attrs=false,
    )
  }
}

///|
/// Shared WordprocessingML inline encoder splitting `text` into plain-text
/// segments (passed to `write_text_segment`), `<br/>` (`\n`, and defensively
/// `\r\n`/`\r`), and `<tab/>` (`\t`).
fn append_inline_run_content(
  text : String,
  r_prefix : String,
  r_xmlns_attr : String,
  write_text_segment : (String) -> Unit raise @base.CoreError,
  buf : StringBuilder,
) -> Unit raise @base.CoreError {
  let len = text.length()
  let mut seg_start = 0
  let mut i = 0
  while i < len {
    let cu = text[i]
    if cu == '\n' || cu == '\r' || cu == '\t' {
      if i > seg_start {
        write_text_segment(text.unsafe_substring(start=seg_start, end=i))
      }
      if cu == '\t' {
        buf.write_string("<\{r_prefix}tab\{r_xmlns_attr}/>")
        i += 1
      } else {
        buf.write_string("<\{r_prefix}br\{r_xmlns_attr}/>")
        if cu == '\r' && i + 1 < len && text[i + 1] == '\n' {
          i += 2
        } else {
          i += 1
        }
      }
      seg_start = i
    } else {
      i += 1
    }
  }
  if seg_start < len {
    write_text_segment(text.unsafe_substring(start=seg_start, end=len))
  }
}

///|
fn build_run_element_xml_with_context(
  doc : @xml.XmlDocument,
  p_node_id : Int32,
  prefix : String,
  xmlns_attr : String,
  text : String,
) -> String raise @base.CoreError {
  let buf = StringBuilder()
  buf.write_string("<\{prefix}r\{xmlns_attr}>")
  append_inline_run_content(
    text,
    prefix,
    "",
    seg => {
      let preserve = if needs_xml_space_preserve(seg) {
        " xml:space=\"preserve\""
      } else {
        ""
      }
      let escaped = @xml.escape_xml_text(seg)
      buf.write_string("<\{prefix}t\{preserve}>\{escaped}</\{prefix}t>")
    },
    buf,
  )
  buf.write_string("</\{prefix}r>")
  let run_xml = buf.to_string()
  doc.verify_fragment_semantic(p_node_id, run_xml, expected_canonical_ns=W_NS)
  run_xml
}

///|
fn build_run_inline_fragment(
  doc : @xml.XmlDocument,
  run_node_id : Int32,
  text : String,
) -> String raise @base.CoreError {
  let (r_prefix, r_xmlns) = doc.resolve_tag_context(
    run_node_id,
    W_NS,
    preferred_ns_uri=doc.root().namespace_uri,
  )
  let buf = StringBuilder()
  append_inline_run_content(
    text,
    r_prefix,
    r_xmlns,
    seg => {
      let preserve = if needs_xml_space_preserve(seg) {
        " xml:space=\"preserve\""
      } else {
        ""
      }
      let escaped = @xml.escape_xml_text(seg)
      buf.write_string(
        "<\{r_prefix}t\{r_xmlns}\{preserve}>\{escaped}</\{r_prefix}t>",
      )
    },
    buf,
  )
  let frag = buf.to_string()
  doc.verify_fragment_semantic(run_node_id, frag, expected_canonical_ns=W_NS)
  frag
}

///|
fn append_in_run_patches_for_run(
  doc : @xml.XmlDocument,
  run_node_id : Int32,
  slices : Array[@model.RunSlice],
  patches : Array[@xml.XmlPatch],
) -> Int32 raise @base.CoreError {
  let by_offset : Map[Int32, String] = Map([])
  let mut count = 0
  for sl in slices {
    if sl.text.is_empty() {
      continue
    }
    match sl.origin {
      @model.InsertedInRun(offset~, ..) => {
        let prev = by_offset.get(offset).unwrap_or("")
        by_offset[offset] = prev + sl.text
        count += 1
      }
      _ => ()
    }
  }
  for offset, text in by_offset {
    let frag = build_run_inline_fragment(doc, run_node_id, text)
    patches.push(@xml.XmlPatch::new(start=offset, end=offset, replacement=frag))
  }
  count
}

///|
fn build_run_element_xml(
  doc : @xml.XmlDocument,
  p_node : @xml.XmlNode,
  text : String,
) -> String raise @base.CoreError {
  let (prefix, xmlns_attr) = doc.resolve_tag_context(
    p_node.id,
    W_NS,
    preferred_ns_uri=doc.root().namespace_uri,
  )
  build_run_element_xml_with_context(doc, p_node.id, prefix, xmlns_attr, text)
}

///|
fn append_t_node_patches(
  doc : @xml.XmlDocument,
  node_id : Int32,
  new_text : String,
  has_preserve_hint : Bool,
  patches : Array[@xml.XmlPatch],
) -> Unit raise @base.CoreError {
  let node = doc.nodes()[node_id]
  if has_inline_control_char(new_text) {
    let (r_prefix, r_xmlns) = doc.resolve_tag_context(
      node.parent,
      W_NS,
      preferred_ns_uri=doc.root().namespace_uri,
    )
    let t_closing_tag = doc.build_closing_tag(node_id)
    let buf = StringBuilder()
    let t_emitted = Ref(false)
    if !has_plain_text_segment(new_text) && has_non_space_t_attr(node) {
      buf.write_string(
        t_opening_tag(
          doc,
          node_id,
          "",
          has_preserve_hint,
          true,
          per_segment_preserve=true,
        ),
      )
      buf.write_string(t_closing_tag)
      t_emitted.val = true
    }
    append_inline_run_content(
      new_text,
      r_prefix,
      r_xmlns,
      seg => {
        buf.write_string(
          t_opening_tag(
            doc,
            node_id,
            seg,
            has_preserve_hint,
            !t_emitted.val,
            per_segment_preserve=true,
          ),
        )
        t_emitted.val = true
        buf.write_string(@xml.escape_xml_text(seg))
        buf.write_string(t_closing_tag)
      },
      buf,
    )
    let frag = buf.to_string()
    doc.verify_fragment_semantic(node.parent, frag, expected_canonical_ns=W_NS)
    patches.push(
      @xml.XmlPatch::new(
        start=node.raw_start,
        end=node.raw_end,
        replacement=frag,
      ),
    )
    return
  }
  let needs_preserve = needs_xml_space_preserve(new_text)
  let existing_space = node.find_attribute("space", uri=XML_NS)
  let has_preserve = has_preserve_hint ||
    (match existing_space {
      Some(attr) => attr.value == "preserve"
      None => false
    })
  let escaped = @xml.escape_xml_text(new_text)
  if node.empty {
    let attr_str = if needs_preserve && !has_preserve {
      " xml:space=\"preserve\""
    } else {
      ""
    }
    patches.push(
      @xml.XmlPatch::new(
        start=node.raw_end - 2,
        end=node.raw_end,
        replacement="\{attr_str}>\{escaped}</\{node.qualified_name}>",
      ),
    )
    return
  }
  if needs_preserve && !has_preserve {
    match existing_space {
      Some(attr) => {
        patches.push(
          @xml.XmlPatch::new(
            start=attr.value_start,
            end=attr.value_end,
            replacement="preserve",
          ),
        )
        patches.push(
          @xml.XmlPatch::new(
            start=node.opening_end,
            end=node.closing_start,
            replacement=escaped,
          ),
        )
      }
      None =>
        patches.push(
          @xml.XmlPatch::new(
            start=node.opening_end - 1,
            end=node.closing_start,
            replacement=" xml:space=\"preserve\">\{escaped}",
          ),
        )
    }
  } else {
    patches.push(
      @xml.XmlPatch::new(
        start=node.opening_end,
        end=node.closing_start,
        replacement=escaped,
      ),
    )
  }
}

///|
fn collect_xml_patches(
  doc : @xml.XmlDocument,
  state : @model.DocumentState,
) -> Array[@xml.XmlPatch] raise @base.CoreError {
  let patches : Array[@xml.XmlPatch] = []
  let inserted_by_offset : Map[Int32, String] = Map([])
  let inserted_p_node : Map[Int32, @xml.XmlNode] = Map([])
  let inserted_in_run_by_run_id : Map[Int32, Array[@model.RunSlice]] = Map([])
  let empty_p_text : Map[Int32, String] = Map([])
  let supported_uris = supported_docx_namespaces()
  for pid in state.dirty_paragraph_ids() {
    guard state.paragraph_by_id(pid) is Some(p) else { continue }
    if !p.dirty || p.xml_node_id < 0 {
      continue
    }
    let p_node = doc.nodes()[p.xml_node_id]
    if !p_node.empty {
      match build_anchor_plan(p_node, doc, p) {
        Some(plan) => {
          append_anchor_rewrite_patch(
            doc, p, p_node, plan, supported_uris, patches,
          )
          continue
        }
        None => ()
      }
    }
    for slice in p.runs {
      if !slice.modified {
        continue
      }
      match slice.origin {
        @model.XmlText(xml_node_id~, has_xml_space_preserve~) =>
          append_t_node_patches(
            doc,
            xml_node_id,
            slice.text,
            has_xml_space_preserve,
            patches,
          )
        @model.InsertedAt(offset~) =>
          if !slice.text.is_empty() {
            if p_node.empty {
              let prev = empty_p_text.get(p_node.id).unwrap_or("")
              empty_p_text[p_node.id] = prev + slice.text
            } else {
              let prev = inserted_by_offset.get(offset).unwrap_or("")
              inserted_by_offset[offset] = prev + slice.text
              inserted_p_node[offset] = p_node
            }
          }
        @model.InsertedInRun(run_xml_id~, ..) =>
          if !slice.text.is_empty() {
            match inserted_in_run_by_run_id.get(run_xml_id) {
              Some(list) => list.push(slice)
              None => inserted_in_run_by_run_id[run_xml_id] = [slice]
            }
          }
        @model.NonEditable(..) =>
          raise @base.UnsupportedConstruct(
            reason="cannot serialize modified non-editable run",
          )
      }
    }
  }
  for pid, text in empty_p_text {
    let p_node = doc.nodes()[pid]
    let run_xml = build_run_element_xml(doc, p_node, text)
    patches.push(
      @xml.XmlPatch::new(
        start=p_node.raw_end - 2,
        end=p_node.raw_end,
        replacement=">\{run_xml}</\{p_node.qualified_name}>",
      ),
    )
  }
  for offset, text in inserted_by_offset {
    let p_node = inserted_p_node[offset]
    let run_xml = build_run_element_xml(doc, p_node, text)
    patches.push(
      @xml.XmlPatch::new(start=offset, end=offset, replacement=run_xml),
    )
  }
  for run_xml_id, slices in inserted_in_run_by_run_id {
    ignore(append_in_run_patches_for_run(doc, run_xml_id, slices, patches))
  }
  if !patches.is_empty() {
    if declaration_encoding_patch(doc) is Some(enc_patch) {
      patches.push(enc_patch)
    }
  }
  patches
}

///|
/// Surgically save `state` over `container`, rewriting ONLY the main document
/// part when paragraphs are dirty and passing through all untouched parts verbatim.
///
/// Rejects L4 protected/signed documents, source-version drift, broken OPC
/// relationships, and cancelled tokens with zero output.
pub fn save_docx(
  container : DocxContainer,
  state : @model.DocumentState,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> (Bytes, DocxSaveMetrics) raise @base.CoreError {
  cancel.check()
  let protection = state.protection()
  if protection.is_protected() {
    let reason = match protection.reason {
      Some(r) => r
      None =>
        if protection.signed {
          "signed DOCX package cannot be saved"
        } else {
          "protected DOCX package cannot be saved"
        }
    }
    raise @base.PermissionDenied(
      permission=@base.Permission::EditContent,
      detail=reason,
    )
  }
  if !state.has_dirty_paragraphs() {
    let (out, metrics) = container.opc.save_with_updates([], cancel~)
    return (
      out,
      DocxSaveMetrics::{
        rewritten_parts: metrics.rewritten_parts,
        passthrough_parts: metrics.passthrough_parts,
        deleted_parts: metrics.deleted_parts,
        bytes_read: metrics.bytes_read,
        serialized_xml_parts: ReadOnlyArray::from_array([]),
      },
    )
  }
  let patches = collect_xml_patches(container.document_xml, state)
  if patches.is_empty() {
    let (out, metrics) = container.opc.save_with_updates([], cancel~)
    return (
      out,
      DocxSaveMetrics::{
        rewritten_parts: metrics.rewritten_parts,
        passthrough_parts: metrics.passthrough_parts,
        deleted_parts: metrics.deleted_parts,
        bytes_read: metrics.bytes_read,
        serialized_xml_parts: ReadOnlyArray::from_array([]),
      },
    )
  }
  let patched_xml = @xml.apply_text_patches(
    container.document_xml.source(),
    patches,
  )
  let xml_bytes = @utf8.encode(patched_xml)
  let (out, metrics) = container.opc.save_with_updates(
    [@opc.SetPart(name=container.main_part, bytes=xml_bytes, content_type=None)],
    cancel~,
  )
  (
    out,
    DocxSaveMetrics::{
      rewritten_parts: metrics.rewritten_parts,
      passthrough_parts: metrics.passthrough_parts,
      deleted_parts: metrics.deleted_parts,
      bytes_read: metrics.bytes_read,
      serialized_xml_parts: ReadOnlyArray::from_array([container.main_part]),
    },
  )
}
