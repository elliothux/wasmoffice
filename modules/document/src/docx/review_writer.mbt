///|
/// Lazy comments inspection, ID floor discovery, and single-pass
/// `word/comments.xml` + relationships writer.

///|
fn parse_comment_entries(doc : @xml.XmlDocument) -> Array[@model.CommentModel] {
  let out : Array[@model.CommentModel] = []
  let root = doc.root()
  if !is_w(root, "comments") {
    return out
  }
  for cid in root.children {
    let node = doc.nodes()[cid]
    if !is_w(node, "comment") {
      continue
    }
    let id = attr_ooxml_or_unqualified(node, "id", W_NS).unwrap_or("")
    if id.is_empty() {
      continue
    }
    let author = attr_ooxml_or_unqualified(node, "author", W_NS).unwrap_or("")
    let date = attr_ooxml_or_unqualified(node, "date", W_NS).unwrap_or("")
    let text = parse_paragraphs_plain_text(doc, node)
    out.push({ id, author, text, date, })
  }
  out
}

///|
fn find_comments_part_name(
  opc : @opc.OpcPackage,
  main_part : String,
) -> String? raise @base.CoreError {
  let doc_rels = opc.relationships_for(main_part)
  for rel in doc_rels {
    if !rel.external &&
      rel.canonical_kind == COMMENTS_REL &&
      opc.has_part(rel.target) {
      return Some(rel.target)
    }
  }
  if opc.has_part("word/comments.xml") {
    Some("word/comments.xml")
  } else {
    None
  }
}

///|
/// Lazily read existing comments from `word/comments.xml` without altering open-time telemetry.
pub fn DocxContainer::read_comments(
  self : DocxContainer,
) -> Array[@model.CommentModel] raise @base.CoreError {
  match find_comments_part_name(self.opc, self.main_part) {
    Some(part_name) => parse_comment_entries(self.opc.read_xml(part_name))
    None => []
  }
}

///|
fn scan_max_marker_id(
  doc : @xml.XmlDocument,
  node_id : Int32,
  local_names : Array[String],
  max_id : Ref[UInt64],
) -> Unit {
  let node = doc.nodes()[node_id]
  for target in local_names {
    if is_w(node, target) {
      if attr_ooxml_or_unqualified(node, "id", W_NS) is Some(raw) {
        if parse_i64_opt(raw) is Some(v) && v >= 0L {
          let uv = v.reinterpret_as_uint64()
          if uv > max_id.val {
            max_id.val = uv
          }
        }
      }
      break
    }
  }
  for cid in node.children {
    scan_max_marker_id(doc, cid, local_names, max_id)
  }
}

///|
/// Compute the minimum safe unique numeric `w:id` for a newly added comment.
pub fn DocxContainer::next_comment_id_floor(
  self : DocxContainer,
) -> UInt64 raise @base.CoreError {
  let max_id = Ref(0UL)
  scan_max_marker_id(
    self.document_xml,
    self.document_xml.root().id,
    ["commentRangeStart", "commentRangeEnd", "commentReference"],
    max_id,
  )
  match find_comments_part_name(self.opc, self.main_part) {
    Some(part_name) => {
      let cdoc = self.opc.read_xml(part_name)
      scan_max_marker_id(cdoc, cdoc.root().id, ["comment"], max_id)
    }
    None => ()
  }
  max_id.val + 1UL
}

///|
/// Compute the minimum safe unique numeric `w:id` for a newly added bookmark.
pub fn DocxContainer::next_bookmark_id_floor(self : DocxContainer) -> UInt64 {
  let max_id = Ref(0UL)
  scan_max_marker_id(
    self.document_xml,
    self.document_xml.root().id,
    ["bookmarkStart", "bookmarkEnd"],
    max_id,
  )
  max_id.val + 1UL
}

///|
/// Return whether `comment_id` exists in `word/comments.xml` or `word/document.xml`.
pub fn DocxContainer::has_comment_id(
  self : DocxContainer,
  comment_id : String,
) -> Bool raise @base.CoreError {
  for c in self.read_comments() {
    if c.id == comment_id {
      return true
    }
  }
  let found = Ref(false)
  fn visit(nid : Int32) -> Unit {
    if found.val {
      return
    }
    let node = self.document_xml.nodes()[nid]
    if is_w(node, "commentRangeStart") ||
      is_w(node, "commentRangeEnd") ||
      is_w(node, "commentReference") {
      if attr_ooxml_or_unqualified(node, "id", W_NS) == Some(comment_id) {
        found.val = true
        return
      }
    }
    for cid in node.children {
      visit(cid)
    }
  }
  visit(self.document_xml.root().id)
  found.val
}

///|
fn author_initials(author : String) -> String {
  if author.is_empty() {
    ""
  } else {
    author.unsafe_substring(start=0, end=1).to_upper()
  }
}

///|
fn build_comment_element_xml(
  w_prefix : String,
  comment_id : String,
  author : String,
  text : String,
  date : String,
) -> String raise @base.CoreError {
  let esc_author = @xml.escape_xml_attr(author)
  let esc_date = @xml.escape_xml_attr(date)
  let esc_initials = @xml.escape_xml_attr(author_initials(author))
  let buf = StringBuilder()
  buf.write_string(
    "<\{w_prefix}comment \{w_prefix}id=\"\{comment_id}\" \{w_prefix}author=\"\{esc_author}\" \{w_prefix}date=\"\{esc_date}\" \{w_prefix}initials=\"\{esc_initials}\"><\{w_prefix}p><\{w_prefix}r>",
  )
  append_inline_run_content(
    text,
    w_prefix,
    "",
    seg => {
      let preserve = if needs_xml_space_preserve(seg) {
        " xml:space=\"preserve\""
      } else {
        ""
      }
      let esc = @xml.escape_xml_text(seg)
      buf.write_string("<\{w_prefix}t\{preserve}>\{esc}</\{w_prefix}t>")
    },
    buf,
  )
  buf.write_string("</\{w_prefix}r></\{w_prefix}p></\{w_prefix}comment>")
  buf.to_string()
}

///|
fn ensure_comments_relationship(
  opc : @opc.OpcPackage,
  main_part : String,
  comments_part_name : String,
) -> @opc.PartUpdate? raise @base.CoreError {
  let rels = opc.relationships_for(main_part)
  let mut max_rid = 0
  for rel in rels {
    if !rel.external && rel.canonical_kind == COMMENTS_REL {
      return None
    }
    if rel.id.has_prefix("rId") {
      let tail = rel.id.unsafe_substring(start=3, end=rel.id.length())
      if parse_i64_opt(tail) is Some(n) && n.to_int() > max_rid {
        max_rid = n.to_int()
      }
    }
  }
  let target = if main_part.has_prefix("word/") &&
    comments_part_name.has_prefix("word/") {
    comments_part_name.unsafe_substring(
      start=5,
      end=comments_part_name.length(),
    )
  } else {
    "/" + comments_part_name
  }
  let rel_elem = "<Relationship Id=\"rId\{max_rid + 1}\" Type=\"\{COMMENTS_REL}\" Target=\"\{@xml.escape_xml_attr(target)}\"/>"
  let rels_path = @opc.rels_path_for_part(main_part)
  if opc.has_part(rels_path) {
    let rels_doc = opc.read_xml(rels_path)
    let root = rels_doc.root()
    let patched = if root.empty {
      @xml.apply_text_patches(rels_doc.source(), [
        @xml.XmlPatch::new(
          start=root.raw_end - 2,
          end=root.raw_end,
          replacement=">\{rel_elem}</\{root.qualified_name}>",
        ),
      ])
    } else {
      @xml.apply_text_patches(rels_doc.source(), [
        @xml.XmlPatch::new(
          start=root.closing_start,
          end=root.closing_start,
          replacement=rel_elem,
        ),
      ])
    }
    Some(
      @opc.SetPart(
        name=rels_path,
        bytes=@utf8.encode(patched),
        content_type=None,
      ),
    )
  } else {
    let created = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" +
      "<Relationships xmlns=\"\{RELATIONSHIPS_NS}\">\{rel_elem}</Relationships>"
    Some(
      @opc.SetPart(
        name=rels_path,
        bytes=@utf8.encode(created),
        content_type=None,
      ),
    )
  }
}

///|
/// Build single-pass `word/comments.xml` and relationship updates from authoritative
/// `DocumentState` comment collections.
fn build_comments_updates(
  opc : @opc.OpcPackage,
  main_part : String,
  added_comments : ReadOnlyArray[@model.CommentModel],
  deleted_comment_set : Map[String, Bool],
) -> (Array[@opc.PartUpdate], Array[String]) raise @base.CoreError {
  if added_comments.is_empty() && deleted_comment_set.is_empty() {
    return ([], [])
  }
  let live_added : Array[@model.CommentModel] = []
  for c in added_comments {
    if !deleted_comment_set.contains(c.id) {
      live_added.push(c)
    }
  }
  let existing_part = find_comments_part_name(opc, main_part)
  let updates : Array[@opc.PartUpdate] = []
  let serialized : Array[String] = []
  match existing_part {
    None => {
      if live_added.is_empty() {
        return ([], [])
      }
      let comments_part_name = "word/comments.xml"
      let buf = StringBuilder()
      buf.write_string(
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><w:comments xmlns:w=\"\{W_NS}\">",
      )
      for c in live_added {
        buf.write_string(
          build_comment_element_xml("w:", c.id, c.author, c.text, c.date),
        )
      }
      buf.write_string("</w:comments>")
      let xml_str = buf.to_string()
      ignore(@xml.XmlDocument::parse_string(xml_str))
      updates.push(
        @opc.SetPart(
          name=comments_part_name,
          bytes=@utf8.encode(xml_str),
          content_type=Some(COMMENTS_CONTENT_TYPE),
        ),
      )
      serialized.push(comments_part_name)
      if ensure_comments_relationship(opc, main_part, comments_part_name)
        is Some(rel_update) {
        updates.push(rel_update)
        serialized.push(@opc.rels_path_for_part(main_part))
      }
    }
    Some(part_name) => {
      let cdoc = opc.read_xml(part_name)
      let root = cdoc.root()
      let (w_prefix, _) = cdoc.resolve_tag_context(
        root.id,
        W_NS,
        preferred_ns_uri=root.namespace_uri,
      )
      let patches : Array[@xml.XmlPatch] = []
      let existing_ids : Map[String, Bool] = Map([])
      for cid in root.children {
        let node = cdoc.nodes()[cid]
        if is_w(node, "comment") {
          if attr_ooxml_or_unqualified(node, "id", W_NS) is Some(id) {
            if deleted_comment_set.contains(id) {
              patches.push(
                @xml.XmlPatch::new(
                  start=node.raw_start,
                  end=node.raw_end,
                  replacement="",
                ),
              )
            } else {
              existing_ids[id] = true
            }
          }
        }
      }
      let added_buf = StringBuilder()
      let mut any_added = false
      for c in live_added {
        if !existing_ids.contains(c.id) {
          added_buf.write_string(
            build_comment_element_xml(w_prefix, c.id, c.author, c.text, c.date),
          )
          any_added = true
        }
      }
      if patches.is_empty() && !any_added {
        return ([], [])
      }
      let next_xml = if any_added {
        let added_str = added_buf.to_string()
        if root.empty {
          @xml.apply_text_patches(cdoc.source(), [
            @xml.XmlPatch::new(
              start=root.raw_end - 2,
              end=root.raw_end,
              replacement=">\{added_str}</\{root.qualified_name}>",
            ),
          ])
        } else {
          patches.push(
            @xml.XmlPatch::new(
              start=root.closing_start,
              end=root.closing_start,
              replacement=added_str,
            ),
          )
          @xml.apply_text_patches(cdoc.source(), patches)
        }
      } else {
        @xml.apply_text_patches(cdoc.source(), patches)
      }
      ignore(@xml.XmlDocument::parse_string(next_xml))
      updates.push(
        @opc.SetPart(
          name=part_name,
          bytes=@utf8.encode(next_xml),
          content_type=None,
        ),
      )
      serialized.push(part_name)
      if any_added {
        if ensure_comments_relationship(opc, main_part, part_name)
          is Some(rel_update) {
          updates.push(rel_update)
          serialized.push(@opc.rels_path_for_part(main_part))
        }
      }
    }
  }
  (updates, serialized)
}
