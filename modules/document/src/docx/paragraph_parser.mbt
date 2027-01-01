///|
priv struct ExtCounts {
  mut l1_unknown_elements : Int32
  mut l1_unknown_parts : Int32
  mut l2_bookmarks : Int32
  mut l2_comment_ranges : Int32
  mut l2_anchors : Int32
  mut l3_fields : Int32
  mut l3_citations : Int32
  mut l3_content_controls : Int32
  mut l3_math_objects : Int32
  mut l3_drawings : Int32
  mut l3_alternate_contents : Int32
  mut l3_revisions : Int32
}

///|
priv struct FieldFrame {
  mut start_offset : Int32
  xml_node_id : Int32
  before_xml_offset : Int32
  instr : StringBuilder
  mut in_result : Bool
  mut continued_from_prev : Bool
}

///|
priv struct ParagraphParser {
  doc : @xml.XmlDocument
  supported_uris : Array[String]
  ext : ExtCounts
  text : StringBuilder
  mut cursor : Int32
  runs : Array[@model.RunSlice]
  anchors : Array[@model.InlineAnchor]
  protected_spans : Array[@model.ProtectedSpan]
  open_bookmarks : Map[String, (Int32, String?, Int32, Bool)]
  open_comments : Map[String, (Int32, Int32, Bool)]
  field_stack : Array[FieldFrame]
  mut style_id : String?
  mut insert_start_offset : Int32
  insert_end_offset : Int32
}

///|
fn ParagraphParser::append_text(
  self : ParagraphParser,
  slice_text : String,
  origin : @model.RunSliceOrigin,
  rpr_node_id : Int32,
  container_xml_id : Int32,
) -> Unit raise @base.CoreError {
  let start = self.cursor
  let end = start + slice_text.length()
  self.text.write_string(slice_text)
  self.cursor = end
  self.runs.push(
    @model.RunSlice::new(
      start~,
      end~,
      text=slice_text,
      origin~,
      rpr_node_id~,
      container_xml_id~,
    ),
  )
}

///|
fn ParagraphParser::emit_field_span(
  self : ParagraphParser,
  frame : FieldFrame,
  after_xml_offset : Int32,
  count_field : Bool,
) -> Unit raise @base.CoreError {
  let (kind, label) = classify_field_instruction(frame.instr.to_string())
  if count_field {
    self.ext.l3_fields += 1
    if kind == @model.Citation || kind == @model.Bibliography {
      self.ext.l3_citations += 1
    }
  }
  let before_off = if frame.continued_from_prev {
    self.insert_start_offset
  } else {
    frame.before_xml_offset
  }
  self.protected_spans.push(
    @model.ProtectedSpan::new(
      kind~,
      label~,
      start=frame.start_offset,
      end=self.cursor,
      xml_node_id=frame.xml_node_id,
      before_xml_offset=before_off,
      after_xml_offset~,
    ),
  )
}

///|
fn ParagraphParser::walk_math_node(
  self : ParagraphParser,
  node_id : Int32,
  container_xml_id : Int32,
) -> Unit raise @base.CoreError {
  let node = self.doc.nodes()[node_id]
  if is_m(node, "t") {
    if !node.text.is_empty() {
      self.append_text(
        node.text,
        @model.NonEditable(xml_node_id=node.id),
        -1,
        container_xml_id,
      )
    }
    return
  }
  for cid in node.children {
    self.walk_math_node(cid, container_xml_id)
  }
}

///|
fn ParagraphParser::walk_run_children(
  self : ParagraphParser,
  run_node : @xml.XmlNode,
  in_protected : Bool,
  in_deleted : Bool,
  container_xml_id : Int32,
  p_before : Int32,
  p_after : Int32,
) -> Unit raise @base.CoreError {
  self.ext.l1_unknown_elements += count_unknown_attrs(run_node)
  let mut rpr_node_id = -1
  for cid in run_node.children {
    let child = self.doc.nodes()[cid]
    if is_w(child, "rPr") {
      rpr_node_id = child.id
      self.ext.l1_unknown_elements += count_unknown_attrs(child)
      for gcid in child.children {
        let g = self.doc.nodes()[gcid]
        if !is_known_docx_element_ns(g.canonical_namespace_uri()) {
          self.ext.l1_unknown_elements += 1
        }
      }
      continue
    }
    if is_w(child, "fldChar") {
      let ftype = attr_ooxml_or_unqualified(child, "fldCharType", W_NS).unwrap_or(
        "",
      )
      if ftype == "begin" {
        self.field_stack.push(FieldFrame::{
          start_offset: self.cursor,
          xml_node_id: child.id,
          before_xml_offset: p_before,
          instr: StringBuilder(),
          in_result: false,
          continued_from_prev: false,
        })
      } else if ftype == "separate" {
        if self.field_stack.last() is Some(top) {
          top.in_result = true
        }
      } else if ftype == "end" {
        if self.field_stack.pop() is Some(frame) {
          self.emit_field_span(frame, p_after, true)
        }
      }
    } else if is_w(child, "instrText") {
      if self.field_stack.last() is Some(top) && !top.in_result {
        top.instr.write_string(child.text)
      }
    } else if is_w(child, "delInstrText") || is_w(child, "delText") {
      // Revision metadata / deleted text stays verbatim in XML and out of live text.
      continue
    } else if is_w(child, "t") {
      if in_deleted {
        continue
      }
      let is_locked = in_protected || !self.field_stack.is_empty()
      if is_locked {
        if !child.text.is_empty() {
          self.append_text(
            child.text,
            @model.NonEditable(xml_node_id=child.id),
            rpr_node_id,
            container_xml_id,
          )
        }
      } else {
        let has_preserve = child.attribute("space", uri=XML_NS) ==
          Some("preserve")
        self.append_text(
          child.text,
          @model.XmlText(
            xml_node_id=child.id,
            has_xml_space_preserve=has_preserve,
          ),
          rpr_node_id,
          container_xml_id,
        )
      }
    } else if is_w(child, "tab") {
      if !in_deleted {
        let start = self.cursor
        self.append_text(
          "\t",
          @model.NonEditable(xml_node_id=child.id),
          rpr_node_id,
          container_xml_id,
        )
        if !in_protected && self.field_stack.is_empty() {
          self.protected_spans.push(
            @model.ProtectedSpan::new(
              kind=@model.InlineObject,
              label="w:tab",
              start~,
              end=self.cursor,
              xml_node_id=child.id,
              before_xml_offset=p_before,
              after_xml_offset=p_after,
              run_xml_id=run_node.id,
              container_xml_id~,
              in_run_before_offset=child.raw_start,
              in_run_after_offset=child.raw_end,
            ),
          )
        }
      }
    } else if is_w(child, "br") || is_w(child, "cr") {
      if !in_deleted {
        let ch = if child.local_name == "cr" { "\r" } else { "\n" }
        let start = self.cursor
        self.append_text(
          ch,
          @model.NonEditable(xml_node_id=child.id),
          rpr_node_id,
          container_xml_id,
        )
        if !in_protected && self.field_stack.is_empty() {
          self.protected_spans.push(
            @model.ProtectedSpan::new(
              kind=@model.InlineObject,
              label="w:\{child.local_name}",
              start~,
              end=self.cursor,
              xml_node_id=child.id,
              before_xml_offset=p_before,
              after_xml_offset=p_after,
              run_xml_id=run_node.id,
              container_xml_id~,
              in_run_before_offset=child.raw_start,
              in_run_after_offset=child.raw_end,
            ),
          )
        }
      }
    } else if is_w(child, "drawing") ||
      is_w(child, "pict") ||
      is_w(child, "object") {
      self.ext.l3_drawings += 1
      self.protected_spans.push(
        @model.ProtectedSpan::new(
          kind=@model.Drawing,
          label="w:\{child.local_name}",
          start=self.cursor,
          end=self.cursor,
          xml_node_id=child.id,
          before_xml_offset=p_before,
          after_xml_offset=p_after,
        ),
      )
    } else if is_mce(child, "AlternateContent") {
      self.ext.l3_alternate_contents += 1
      let start = self.cursor
      if @xml.select_alternate_content_branch(
          self.doc,
          child.id,
          self.supported_uris,
        )
        is Some(branch_id) {
        let branch = self.doc.nodes()[branch_id]
        self.walk_branch_inline(branch, container_xml_id, p_before, p_after)
      }
      self.protected_spans.push(
        @model.ProtectedSpan::new(
          kind=@model.AlternateContent,
          label="mc:AlternateContent",
          start~,
          end=self.cursor,
          xml_node_id=child.id,
          before_xml_offset=p_before,
          after_xml_offset=p_after,
        ),
      )
    } else if is_w(child, "sym") ||
      is_w(child, "footnoteReference") ||
      is_w(child, "endnoteReference") ||
      is_w(child, "commentReference") ||
      is_w(child, "lastRenderedPageBreak") {
      if child.local_name != "lastRenderedPageBreak" {
        self.protected_spans.push(
          @model.ProtectedSpan::new(
            kind=@model.InlineObject,
            label="w:\{child.local_name}",
            start=self.cursor,
            end=self.cursor,
            xml_node_id=child.id,
            before_xml_offset=p_before,
            after_xml_offset=p_after,
          ),
        )
      }
    } else if !is_known_docx_element_ns(child.canonical_namespace_uri()) {
      self.ext.l1_unknown_elements += 1
      self.protected_spans.push(
        @model.ProtectedSpan::new(
          kind=@model.UnknownExtension,
          label=child.qualified_name,
          start=self.cursor,
          end=self.cursor,
          xml_node_id=child.id,
          before_xml_offset=p_before,
          after_xml_offset=p_after,
        ),
      )
    }
  }
}

///|
fn ParagraphParser::walk_branch_inline(
  self : ParagraphParser,
  branch : @xml.XmlNode,
  container_xml_id : Int32,
  p_before : Int32,
  p_after : Int32,
) -> Unit raise @base.CoreError {
  for cid in branch.children {
    let child = self.doc.nodes()[cid]
    if is_w(child, "r") {
      self.walk_run_children(
        child, true, false, container_xml_id, p_before, p_after,
      )
    } else if is_w(child, "t") {
      if !child.text.is_empty() {
        self.append_text(
          child.text,
          @model.NonEditable(xml_node_id=child.id),
          -1,
          container_xml_id,
        )
      }
    } else if is_w(child, "drawing") ||
      is_w(child, "pict") ||
      is_w(child, "object") {
      self.ext.l3_drawings += 1
    } else if is_m(child, "oMath") || is_m(child, "oMathPara") {
      self.ext.l3_math_objects += 1
      self.walk_math_node(child.id, container_xml_id)
    }
  }
}

///|
fn ParagraphParser::walk_inline_children(
  self : ParagraphParser,
  parent : @xml.XmlNode,
  in_protected : Bool,
  in_deleted : Bool,
  parent_is_p : Bool,
  outer_container_id : Int32,
  outer_before : Int32,
  outer_after : Int32,
) -> Unit raise @base.CoreError {
  for cid in parent.children {
    let child = self.doc.nodes()[cid]
    let container_id = if parent_is_p { child.id } else { outer_container_id }
    let p_before = if parent_is_p { child.raw_start } else { outer_before }
    let p_after = if parent_is_p { child.raw_end } else { outer_after }
    if parent_is_p && is_w(child, "pPr") {
      self.insert_start_offset = child.raw_end
      self.ext.l1_unknown_elements += count_unknown_attrs(child)
      for gcid in child.children {
        let g = self.doc.nodes()[gcid]
        if is_w(g, "pStyle") {
          self.style_id = attr_ooxml_or_unqualified(g, "val", W_NS)
        } else if !is_known_docx_element_ns(g.canonical_namespace_uri()) {
          self.ext.l1_unknown_elements += 1
        }
      }
    } else if is_w(child, "r") {
      let run_container_id = if parent_is_p { -1 } else { outer_container_id }
      self.walk_run_children(
        child, in_protected, in_deleted, run_container_id, p_before, p_after,
      )
    } else if is_w(child, "hyperlink") {
      self.walk_inline_children(
        child, in_protected, in_deleted, false, container_id, p_before, p_after,
      )
    } else if is_w(child, "bookmarkStart") {
      let id = attr_ooxml_or_unqualified(child, "id", W_NS).unwrap_or("")
      let name = attr_ooxml_or_unqualified(child, "name", W_NS)
      if !id.is_empty() {
        self.open_bookmarks[id] = (self.cursor, name, child.id, parent_is_p)
      }
    } else if is_w(child, "bookmarkEnd") {
      let id = attr_ooxml_or_unqualified(child, "id", W_NS).unwrap_or("")
      if !id.is_empty() {
        match self.open_bookmarks.get(id) {
          Some((start, name, start_nid, start_direct)) => {
            self.open_bookmarks.remove(id)
            self.ext.l2_bookmarks += 1
            self.ext.l2_anchors += 1
            let is_direct = start_direct && parent_is_p
            self.anchors.push(
              @model.InlineAnchor::new(
                id="bookmark:\{id}",
                kind=@model.Bookmark,
                name~,
                start~,
                end=self.cursor,
                start_affinity=@model.After,
                end_affinity=@model.Before,
                migratable=is_direct,
                xml_node_id=start_nid,
                end_xml_node_id=child.id,
                xml_direct_child=is_direct,
              ),
            )
          }
          None => {
            self.ext.l2_bookmarks += 1
            self.ext.l2_anchors += 1
            self.anchors.push(
              @model.InlineAnchor::new(
                id="bookmark-end:\{id}",
                kind=@model.BookmarkEndOnly,
                start=self.cursor,
                end=self.cursor,
                start_affinity=@model.Before,
                end_affinity=@model.Before,
                migratable=parent_is_p,
                xml_node_id=child.id,
                end_xml_node_id=-1,
                xml_direct_child=parent_is_p,
              ),
            )
          }
        }
      }
    } else if is_w(child, "commentRangeStart") {
      let id = attr_ooxml_or_unqualified(child, "id", W_NS).unwrap_or("")
      if !id.is_empty() {
        self.open_comments[id] = (self.cursor, child.id, parent_is_p)
      }
    } else if is_w(child, "commentRangeEnd") {
      let id = attr_ooxml_or_unqualified(child, "id", W_NS).unwrap_or("")
      if !id.is_empty() {
        match self.open_comments.get(id) {
          Some((start, start_nid, start_direct)) => {
            self.open_comments.remove(id)
            self.ext.l2_comment_ranges += 1
            self.ext.l2_anchors += 1
            let is_direct = start_direct && parent_is_p
            self.anchors.push(
              @model.InlineAnchor::new(
                id="comment:\{id}",
                kind=@model.CommentRange,
                start~,
                end=self.cursor,
                start_affinity=@model.After,
                end_affinity=@model.Before,
                migratable=is_direct,
                xml_node_id=start_nid,
                end_xml_node_id=child.id,
                xml_direct_child=is_direct,
              ),
            )
          }
          None => {
            self.ext.l2_comment_ranges += 1
            self.ext.l2_anchors += 1
            self.anchors.push(
              @model.InlineAnchor::new(
                id="comment-end:\{id}",
                kind=@model.CommentEndOnly,
                start=self.cursor,
                end=self.cursor,
                start_affinity=@model.Before,
                end_affinity=@model.Before,
                migratable=parent_is_p,
                xml_node_id=child.id,
                end_xml_node_id=-1,
                xml_direct_child=parent_is_p,
              ),
            )
          }
        }
      }
    } else if is_w(child, "fldSimple") {
      let instr = attr_ooxml_or_unqualified(child, "instr", W_NS).unwrap_or("")
      let (kind, label) = classify_field_instruction(instr)
      let start = self.cursor
      self.ext.l3_fields += 1
      if kind == @model.Citation || kind == @model.Bibliography {
        self.ext.l3_citations += 1
      }
      self.walk_inline_children(
        child, true, in_deleted, false, container_id, p_before, p_after,
      )
      self.protected_spans.push(
        @model.ProtectedSpan::new(
          kind~,
          label~,
          start~,
          end=self.cursor,
          xml_node_id=child.id,
          before_xml_offset=p_before,
          after_xml_offset=p_after,
        ),
      )
    } else if is_w(child, "sdt") {
      self.ext.l3_content_controls += 1
      let start = self.cursor
      for scid in child.children {
        let sub = self.doc.nodes()[scid]
        if is_w(sub, "sdtContent") {
          self.walk_inline_children(
            sub, true, in_deleted, false, container_id, p_before, p_after,
          )
        }
      }
      self.protected_spans.push(
        @model.ProtectedSpan::new(
          kind=@model.ContentControl,
          label="w:sdt",
          start~,
          end=self.cursor,
          xml_node_id=child.id,
          before_xml_offset=p_before,
          after_xml_offset=p_after,
        ),
      )
    } else if is_m(child, "oMath") || is_m(child, "oMathPara") {
      self.ext.l3_math_objects += 1
      let start = self.cursor
      self.walk_math_node(child.id, container_id)
      self.protected_spans.push(
        @model.ProtectedSpan::new(
          kind=@model.Math,
          label="m:\{child.local_name}",
          start~,
          end=self.cursor,
          xml_node_id=child.id,
          before_xml_offset=p_before,
          after_xml_offset=p_after,
        ),
      )
    } else if is_w(child, "ins") ||
      is_w(child, "del") ||
      is_w(child, "moveFrom") ||
      is_w(child, "moveTo") {
      self.ext.l3_revisions += 1
      let start = self.cursor
      let child_deleted = in_deleted ||
        child.local_name == "del" ||
        child.local_name == "moveFrom"
      self.walk_inline_children(
        child, true, child_deleted, false, container_id, p_before, p_after,
      )
      self.protected_spans.push(
        @model.ProtectedSpan::new(
          kind=@model.Revision,
          label="w:\{child.local_name}",
          start~,
          end=self.cursor,
          xml_node_id=child.id,
          before_xml_offset=p_before,
          after_xml_offset=p_after,
        ),
      )
    } else if is_mce(child, "AlternateContent") {
      self.ext.l3_alternate_contents += 1
      let start = self.cursor
      if @xml.select_alternate_content_branch(
          self.doc,
          child.id,
          self.supported_uris,
        )
        is Some(branch_id) {
        let branch = self.doc.nodes()[branch_id]
        self.walk_inline_children(
          branch, true, in_deleted, false, container_id, p_before, p_after,
        )
      }
      self.protected_spans.push(
        @model.ProtectedSpan::new(
          kind=@model.AlternateContent,
          label="mc:AlternateContent",
          start~,
          end=self.cursor,
          xml_node_id=child.id,
          before_xml_offset=p_before,
          after_xml_offset=p_after,
        ),
      )
    } else if is_w(child, "proofErr") ||
      is_w(child, "permStart") ||
      is_w(child, "permEnd") {
      continue
    } else if !is_known_docx_element_ns(child.canonical_namespace_uri()) {
      self.ext.l1_unknown_elements += 1
      if !@xml.is_ignorable_element(self.doc, child.id, self.supported_uris) {
        self.protected_spans.push(
          @model.ProtectedSpan::new(
            kind=@model.UnknownExtension,
            label=child.qualified_name,
            start=self.cursor,
            end=self.cursor,
            xml_node_id=child.id,
            before_xml_offset=p_before,
            after_xml_offset=p_after,
          ),
        )
      }
    }
  }
}

///|
fn parse_paragraph(
  doc : @xml.XmlDocument,
  p_node : @xml.XmlNode,
  temp_id : @base.NodeId,
  supported_uris : Array[String],
  ext : ExtCounts,
  field_stack : Array[FieldFrame],
  readonly_reason : String?,
) -> @model.Paragraph raise @base.CoreError {
  ext.l1_unknown_elements += count_unknown_attrs(p_node)
  let entered_in_field = !field_stack.is_empty()
  for frame in field_stack {
    frame.start_offset = 0
    frame.continued_from_prev = true
  }
  let parser = ParagraphParser::{
    doc,
    supported_uris,
    ext,
    text: StringBuilder(),
    cursor: 0,
    runs: [],
    anchors: [],
    protected_spans: [],
    open_bookmarks: Map([]),
    open_comments: Map([]),
    field_stack,
    style_id: None,
    insert_start_offset: if p_node.empty {
      -1
    } else {
      p_node.opening_end
    },
    insert_end_offset: if p_node.empty {
      -1
    } else {
      p_node.closing_start
    },
  }
  if !p_node.empty {
    parser.walk_inline_children(
      p_node,
      readonly_reason is Some(_),
      false,
      true,
      -1,
      p_node.opening_end,
      p_node.closing_start,
    )
  }
  let mut effective_readonly = readonly_reason
  if !parser.field_stack.is_empty() {
    let outermost = parser.field_stack[0]
    parser.emit_field_span(outermost, parser.insert_end_offset, false)
    if entered_in_field && effective_readonly is None {
      let (_, label) = classify_field_instruction(outermost.instr.to_string())
      effective_readonly = Some(
        "inside cross-paragraph complex field: \{label}",
      )
    }
  }
  for id, entry in parser.open_bookmarks {
    let (start, name, nid, start_direct) = entry
    ext.l2_bookmarks += 1
    ext.l2_anchors += 1
    parser.anchors.push(
      @model.InlineAnchor::new(
        id="bookmark-start:\{id}",
        kind=@model.BookmarkStartOnly,
        name~,
        start~,
        end=start,
        start_affinity=@model.After,
        end_affinity=@model.After,
        migratable=start_direct,
        xml_node_id=nid,
        end_xml_node_id=-1,
        xml_direct_child=start_direct,
      ),
    )
  }
  for id, entry in parser.open_comments {
    let (start, nid, start_direct) = entry
    ext.l2_comment_ranges += 1
    ext.l2_anchors += 1
    parser.anchors.push(
      @model.InlineAnchor::new(
        id="comment-start:\{id}",
        kind=@model.CommentStartOnly,
        start~,
        end=start,
        start_affinity=@model.After,
        end_affinity=@model.After,
        migratable=start_direct,
        xml_node_id=nid,
        end_xml_node_id=-1,
        xml_direct_child=start_direct,
      ),
    )
  }
  @model.Paragraph::new(
    id=temp_id,
    xml_node_id=p_node.id,
    insert_start_offset=parser.insert_start_offset,
    insert_end_offset=parser.insert_end_offset,
    text=parser.text.to_string(),
    style_id=parser.style_id,
    runs=ReadOnlyArray::from_array(parser.runs),
    anchors=ReadOnlyArray::from_array(parser.anchors),
    protected_spans=ReadOnlyArray::from_array(parser.protected_spans),
    readonly_reason=effective_readonly,
  )
}
