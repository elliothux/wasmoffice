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
fn parse_table_model(
  doc : @xml.XmlDocument,
  tbl_node : @xml.XmlNode,
  table_id : @base.NodeId,
  para_id_by_xml : Map[Int32, @base.NodeId],
  para_text_by_xml : Map[Int32, String],
) -> @model.TableModel {
  let grid_cols : Array[Int32] = []
  let rows : Array[@model.TableRowModel] = []
  for cid in tbl_node.children {
    let child = doc.nodes()[cid]
    if is_w(child, "tblGrid") {
      for gcid in child.children {
        let g = doc.nodes()[gcid]
        if is_w(g, "gridCol") {
          match attr_ooxml_or_unqualified(g, "w", W_NS) {
            Some(raw) =>
              match parse_i64_opt(raw) {
                Some(w) if w > 0L => grid_cols.push(w.to_int())
                _ => grid_cols.push(1440)
              }
            None => grid_cols.push(1440)
          }
        }
      }
    } else if is_w(child, "tr") {
      let mut is_header = false
      let cells : Array[@model.TableCellModel] = []
      for tcid in child.children {
        let tc = doc.nodes()[tcid]
        if is_w(tc, "trPr") {
          for pr_cid in tc.children {
            let pr_child = doc.nodes()[pr_cid]
            if is_w(pr_child, "tblHeader") && parse_w_bool(pr_child) {
              is_header = true
            }
          }
        } else if is_w(tc, "tc") {
          let mut grid_span = 1
          let mut v_merge = @model.MergeNone
          let pids : Array[@base.NodeId] = []
          let text_buf = StringBuilder()
          let mut first_p = true
          for p_cid in tc.children {
            let p_child = doc.nodes()[p_cid]
            if is_w(p_child, "tcPr") {
              for pr_id in p_child.children {
                let pr_node = doc.nodes()[pr_id]
                if is_w(pr_node, "gridSpan") {
                  if attr_ooxml_or_unqualified(pr_node, "val", W_NS)
                    is Some(raw_gs) {
                    if parse_i64_opt(raw_gs) is Some(gs) && gs >= 1L {
                      grid_span = gs.to_int()
                    }
                  }
                } else if is_w(pr_node, "vMerge") {
                  match attr_ooxml_or_unqualified(pr_node, "val", W_NS) {
                    Some(v) if v.trim().to_owned().to_lower() == "restart" =>
                      v_merge = @model.MergeRestart
                    _ => v_merge = @model.MergeContinue
                  }
                }
              }
            } else if is_w(p_child, "p") {
              if para_id_by_xml.get(p_child.id) is Some(pid) {
                pids.push(pid)
              }
              if !first_p {
                text_buf.write_char('\n')
              }
              if para_text_by_xml.get(p_child.id) is Some(ptxt) {
                text_buf.write_string(ptxt)
              }
              first_p = false
            }
          }
          cells.push(
            @model.TableCellModel::new(
              grid_span~,
              v_merge~,
              paragraph_ids=ReadOnlyArray::from_array(pids),
              text=text_buf.to_string(),
              xml_node_id=tc.id,
            ),
          )
        }
      }
      rows.push({
        is_header,
        cells: ReadOnlyArray::from_array(cells),
        xml_node_id: child.id,
      })
    }
  }
  if grid_cols.is_empty() && !rows.is_empty() {
    let cols_needed = rows[0].grid_col_count()
    for _ in 0..<cols_needed {
      grid_cols.push(1440)
    }
  }
  {
    id: table_id,
    xml_node_id: tbl_node.id,
    grid_cols_twips: ReadOnlyArray::from_array(grid_cols),
    rows: ReadOnlyArray::from_array(rows),
    revision: 1UL,
    struct_dirty: false,
  }
}

///|
fn collect_body_paragraphs(
  doc : @xml.XmlDocument,
  parent_id : Int32,
  supported_uris : Array[String],
  ext : ExtCounts,
  field_stack : Array[FieldFrame],
  body_perms : Array[PermFrame],
  readonly_reason : String?,
  out : Array[@model.Paragraph],
  revisions_out : Array[@model.RevisionModel],
  tables_out : Array[@model.TableModel],
  next_table_ord : Ref[UInt64],
  para_id_by_xml : Map[Int32, @base.NodeId],
  para_text_by_xml : Map[Int32, String],
  in_table : Bool,
) -> Unit raise @base.CoreError {
  let parent = doc.nodes()[parent_id]
  for cid in parent.children {
    let child = doc.nodes()[cid]
    if is_w(child, "p") {
      let temp_id = @base.NodeId::new((out.length() + 1).to_uint64())
      let p = parse_paragraph(
        doc,
        child,
        temp_id,
        supported_uris,
        ext,
        field_stack,
        readonly_reason,
        revisions_out~,
        body_perms~,
      )
      para_id_by_xml[child.id] = temp_id
      para_text_by_xml[child.id] = p.text
      out.push(p)
    } else if is_w(child, "tbl") {
      ext.l1_unknown_elements += count_unknown_attrs(child)
      let my_table_id = @base.NodeId::new(
        SYNTH_TABLE_ID_BASE + next_table_ord.val,
      )
      if !in_table {
        next_table_ord.val += 1UL
      }
      collect_body_paragraphs(
        doc,
        child.id,
        supported_uris,
        ext,
        field_stack,
        body_perms,
        readonly_reason,
        out,
        revisions_out,
        tables_out,
        next_table_ord,
        para_id_by_xml,
        para_text_by_xml,
        true,
      )
      if !in_table {
        tables_out.push(
          parse_table_model(
            doc, child, my_table_id, para_id_by_xml, para_text_by_xml,
          ),
        )
      }
    } else if is_w(child, "tr") || is_w(child, "tc") {
      ext.l1_unknown_elements += count_unknown_attrs(child)
      collect_body_paragraphs(
        doc,
        child.id,
        supported_uris,
        ext,
        field_stack,
        body_perms,
        readonly_reason,
        out,
        revisions_out,
        tables_out,
        next_table_ord,
        para_id_by_xml,
        para_text_by_xml,
        in_table,
      )
    } else if is_w(child, "permStart") {
      let pid = attr_ooxml_or_unqualified(child, "id", W_NS).unwrap_or("")
      if perm_start_is_protected(child) {
        body_perms.push({ id: pid, start_offset: 0, xml_node_id: child.id, })
      }
    } else if is_w(child, "permEnd") {
      let pid = attr_ooxml_or_unqualified(child, "id", W_NS).unwrap_or("")
      let mut idx = body_perms.length() - 1
      while idx >= 0 {
        if body_perms[idx].id == pid || pid.is_empty() {
          ignore(body_perms.remove(idx))
          break
        }
        idx -= 1
      }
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
            body_perms,
            Some("inside w:sdt content control"),
            out,
            revisions_out,
            tables_out,
            next_table_ord,
            para_id_by_xml,
            para_text_by_xml,
            in_table,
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
          body_perms,
          Some("inside mc:AlternateContent"),
          out,
          revisions_out,
          tables_out,
          next_table_ord,
          para_id_by_xml,
          para_text_by_xml,
          in_table,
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
  let revisions : Array[@model.RevisionModel] = []
  let tables : Array[@model.TableModel] = []
  let next_table_ord = Ref(1UL)
  let para_id_by_xml : Map[Int32, @base.NodeId] = Map([])
  let para_text_by_xml : Map[Int32, String] = Map([])
  let field_stack : Array[FieldFrame] = []
  let body_perms : Array[PermFrame] = []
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
        body_perms,
        None,
        paragraphs,
        revisions,
        tables,
        next_table_ord,
        para_id_by_xml,
        para_text_by_xml,
        false,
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
    tables=ReadOnlyArray::from_array(tables),
    revisions=ReadOnlyArray::from_array(revisions),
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
