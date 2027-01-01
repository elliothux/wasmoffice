///|
/// Lazy DOCX container reader parsing only `word/document.xml`, its `.rels`,
/// and `word/settings.xml` (for `w:documentProtection`).

///|
/// Lazy telemetry snapshot captured while opening a DOCX container.
#derive(Debug, Eq)
pub struct DocxOpenMetrics {
  first_readable_bytes : Int32
  editable_bytes : Int32
  parsed_xml_parts : ReadOnlyArray[String]
}

///|
/// Opaque opened DOCX container holding the lazy OPC package and base XML document.
struct DocxContainer {
  opc : @opc.OpcPackage
  main_part : String
  document_xml : @xml.XmlDocument
  origin_digest : String
  open_metrics : DocxOpenMetrics
}

///|
/// Return the underlying lazy `OpcPackage`.
pub fn DocxContainer::opc(self : DocxContainer) -> @opc.OpcPackage {
  self.opc
}

///|
/// Return the resolved main document part name (e.g. `"word/document.xml"`).
pub fn DocxContainer::main_part(self : DocxContainer) -> String {
  self.main_part
}

///|
/// Return the base slice-preserving `XmlDocument` of the main document part.
pub fn DocxContainer::document_xml(self : DocxContainer) -> @xml.XmlDocument {
  self.document_xml
}

///|
/// Return the deterministic origin digest for this opened source.
pub fn DocxContainer::origin_digest(self : DocxContainer) -> String {
  self.origin_digest
}

///|
/// Return open-time byte and part telemetry.
pub fn DocxContainer::open_metrics(self : DocxContainer) -> DocxOpenMetrics {
  self.open_metrics
}

///|
/// Return the source identifier bound to the underlying `ByteSource`.
pub fn DocxContainer::source_id(self : DocxContainer) -> String {
  self.opc.archive().source().source_id()
}

///|
/// Return the expected source version bound to the underlying `ByteSource`.
pub fn DocxContainer::source_version(self : DocxContainer) -> UInt64 {
  self.opc.archive().source().expected_version()
}

///|
fn collect_body_paragraphs(
  doc : @xml.XmlDocument,
  parent_id : Int32,
  supported_uris : Array[String],
  ext : ExtCounts,
  field_stack : Array[FieldFrame],
  readonly_reason : String?,
  out : Array[@model.Paragraph],
) -> Unit raise @base.CoreError {
  let parent = doc.nodes()[parent_id]
  for cid in parent.children {
    let child = doc.nodes()[cid]
    if is_w(child, "p") {
      let temp_id = @base.NodeId::new((out.length() + 1).to_uint64())
      out.push(
        parse_paragraph(
          doc, child, temp_id, supported_uris, ext, field_stack, readonly_reason,
        ),
      )
    } else if is_w(child, "tbl") || is_w(child, "tr") || is_w(child, "tc") {
      ext.l1_unknown_elements += count_unknown_attrs(child)
      collect_body_paragraphs(
        doc,
        child.id,
        supported_uris,
        ext,
        field_stack,
        readonly_reason,
        out,
      )
    } else if is_w(child, "sdt") {
      ext.l3_content_controls += 1
      for scid in child.children {
        let sub = doc.nodes()[scid]
        if is_w(sub, "sdtContent") {
          collect_body_paragraphs(
            doc,
            sub.id,
            supported_uris,
            ext,
            field_stack,
            Some("inside w:sdt content control"),
            out,
          )
        }
      }
    } else if is_mce(child, "AlternateContent") {
      ext.l3_alternate_contents += 1
      if @xml.select_alternate_content_branch(doc, child.id, supported_uris)
        is Some(branch_id) {
        collect_body_paragraphs(
          doc,
          branch_id,
          supported_uris,
          ext,
          field_stack,
          Some("inside mc:AlternateContent"),
          out,
        )
      }
    } else if is_w(child, "sectPr") ||
      is_w(child, "bookmarkStart") ||
      is_w(child, "bookmarkEnd") ||
      is_w(child, "commentRangeStart") ||
      is_w(child, "commentRangeEnd") {
      continue
    } else if !is_known_docx_element_ns(child.canonical_namespace_uri()) {
      ext.l1_unknown_elements += 1
    }
  }
}

///|
fn resolve_main_part(opc : @opc.OpcPackage) -> String raise @base.CoreError {
  for rel in opc.root_relationships() {
    if !rel.external && rel.canonical_kind == OFFICE_DOC_REL {
      let target = rel.target
      guard opc.has_part(target) else {
        raise @base.InvalidTarget(
          reason="main officeDocument part not found: \{target}",
        )
      }
      return target
    }
  }
  raise @base.InvalidTarget(
    reason="missing root officeDocument relationship in DOCX package",
  )
}

///|
fn collect_logical_resources(
  opc : @opc.OpcPackage,
  rels : ReadOnlyArray[@opc.Relationship],
) -> ReadOnlyArray[@base.LogicalResourceRef] raise @base.CoreError {
  let out : Array[@base.LogicalResourceRef] = []
  let mut next_id = 1UL
  for rel in rels {
    if rel.external {
      continue
    }
    let kind = rel.canonical_kind
    if kind == IMAGE_REL || kind == MEDIA_REL || kind == CUSTOM_XML_REL {
      match opc.archive().entry_ci(rel.target) {
        Some(entry) => {
          let r = @base.LogicalResourceRef::new(
            id=@base.ResourceId::new(next_id),
            content_digest="zip-crc32:\{hex_u32(entry.crc32)}",
            byte_length=entry.uncompressed_size,
            origin=@base.EmbeddedOriginal(entry.name),
            export_policy=@base.Allowed,
            reconstructible=false,
          )
          out.push(r)
          next_id += 1UL
        }
        None => ()
      }
    }
  }
  ReadOnlyArray::from_array(out)
}

///|
/// Lazily open a DOCX from a versioned `ByteSource`, returning the container
/// and an initialized `DocumentSession`.
///
/// Parses ONLY `[Content_Types].xml`, `_rels/.rels`, the main document part
/// (e.g. `word/document.xml`), its `.rels` (if present), and `word/settings.xml`
/// (if present, solely for `w:documentProtection`). Never parses styles,
/// numbering, fonts, themes, customXml, or decodes media bytes.
pub fn open_docx_source(
  source : @archive.ByteSource,
  doc_id~ : @base.DocumentId = @base.DocumentId::new(1UL),
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> (DocxContainer, @edit.DocumentSession) raise @base.CoreError {
  let opc = @opc.OpcPackage::open_source(source, budget?, cancel?)
  let main_part = resolve_main_part(opc)
  let document_xml = opc.read_xml(main_part)
  let supported_uris = supported_docx_namespaces()
  @xml.check_document_must_understand(document_xml, supported_uris)
  let root = document_xml.root()
  guard is_w(root, "document") else {
    raise @base.InvalidTarget(
      reason="invalid DOCX main part root element <\{root.qualified_name}>",
    )
  }
  let doc_rels = opc.relationships_for(main_part)
  let resources = collect_logical_resources(opc, doc_rels)
  let first_readable_bytes = opc.bytes_read()
  // Check settings.xml solely for w:documentProtection enforcement.
  let mut settings_part : String? = None
  for rel in doc_rels {
    if !rel.external && rel.canonical_kind == SETTINGS_REL {
      if opc.has_part(rel.target) {
        settings_part = Some(rel.target)
        break
      }
    }
  }
  if settings_part is None && opc.has_part("word/settings.xml") {
    settings_part = Some("word/settings.xml")
  }
  let (doc_protected, edit_mode, prot_reason) = match settings_part {
    Some(sp) => {
      let settings_xml = opc.read_xml(sp)
      inspect_settings_protection(settings_xml, supported_uris)
    }
    None => (false, None, None)
  }
  let signed = opc.is_signed()
  let protection = @model.ProtectionState::new(
    signed~,
    document_protected=doc_protected,
    edit_restriction=edit_mode,
    reason=if signed {
      Some("OPC package is digitally signed")
    } else {
      prot_reason
    },
  )
  let ext = ExtCounts::{
    l1_unknown_elements: count_unknown_attrs(root),
    l1_unknown_parts: 0,
    l2_bookmarks: 0,
    l2_comment_ranges: 0,
    l2_anchors: 0,
    l3_fields: 0,
    l3_citations: 0,
    l3_content_controls: 0,
    l3_math_objects: 0,
    l3_drawings: 0,
    l3_alternate_contents: 0,
    l3_revisions: 0,
  }
  for part_name in opc.part_names() {
    if !is_standard_part_name(part_name) {
      ext.l1_unknown_parts += 1
    }
  }
  let paragraphs : Array[@model.Paragraph] = []
  let field_stack : Array[FieldFrame] = []
  let body_children = @xml.effective_children(
    document_xml,
    root.id,
    supported_uris,
  )
  for cid in body_children {
    let node = document_xml.nodes()[cid]
    if is_w(node, "body") {
      ext.l1_unknown_elements += count_unknown_attrs(node)
      collect_body_paragraphs(
        document_xml,
        node.id,
        supported_uris,
        ext,
        field_stack,
        None,
        paragraphs,
      )
    } else if !is_known_docx_element_ns(node.canonical_namespace_uri()) {
      ext.l1_unknown_elements += 1
    }
  }
  while field_stack.pop() is Some(frame) {
    let (kind, _) = classify_field_instruction(frame.instr.to_string())
    ext.l3_fields += 1
    if kind == @model.Citation || kind == @model.Bibliography {
      ext.l3_citations += 1
    }
  }
  let extensions = @model.ExtensionSummary::new(
    l1_unknown_elements=ext.l1_unknown_elements,
    l1_unknown_parts=ext.l1_unknown_parts,
    l2_bookmarks=ext.l2_bookmarks,
    l2_comment_ranges=ext.l2_comment_ranges,
    l2_anchors=ext.l2_anchors,
    l3_fields=ext.l3_fields,
    l3_citations=ext.l3_citations,
    l3_content_controls=ext.l3_content_controls,
    l3_math_objects=ext.l3_math_objects,
    l3_drawings=ext.l3_drawings,
    l3_alternate_contents=ext.l3_alternate_contents,
    l3_revisions=ext.l3_revisions,
    l4_signed=signed,
    l4_protected=doc_protected,
  )
  let cd_digest = opc.archive().central_directory_digest()
  let origin_digest = "docx-origin:\{source.source_id()}:v\{source.expected_version()}:\{main_part}:len=\{source.length()}:cd=\{cd_digest}"
  let layout_snapshot = extract_document_only_layout_snapshot(
    document_xml, supported_uris, paragraphs,
  )
  let session = @edit.DocumentSession::new(
    doc_id~,
    origin_digest~,
    paragraphs~,
    resources~,
    protection~,
    extensions~,
    layout_snapshot=Some(layout_snapshot),
  )
  let editable_bytes = opc.bytes_read()
  let open_metrics = DocxOpenMetrics::{
    first_readable_bytes,
    editable_bytes,
    parsed_xml_parts: ReadOnlyArray::from_array(opc.parsed_parts()),
  }
  let container = DocxContainer::{
    opc,
    main_part,
    document_xml,
    origin_digest,
    open_metrics,
  }
  (container, session)
}

///|
/// Lazily open a DOCX from immutable in-memory bytes.
pub fn open_docx_bytes(
  bytes : Bytes,
  source_id~ : String = "memory",
  source_version~ : UInt64 = 1UL,
  doc_id~ : @base.DocumentId = @base.DocumentId::new(1UL),
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> (DocxContainer, @edit.DocumentSession) raise @base.CoreError {
  let source = @archive.ByteSource::from_bytes(
    bytes,
    source_id~,
    source_version~,
  )
  open_docx_source(source, doc_id~, budget?, cancel?)
}
