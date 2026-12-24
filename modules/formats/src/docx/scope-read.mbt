///|
fn docx_paragraph_text(tree : WordTree, p_id : Int32) -> String {
  let buf = StringBuilder()
  for desc in tree.descendants(p_id) {
    let n = tree.nodes[desc]
    if n.uri == word_uri && n.name == "t" {
      buf.write_string(inline_text(n))
    } else if n.uri == word_uri && n.name == "tab" {
      buf.write_char('\t')
    }
  }
  buf.to_string()
}

///|
fn docx_has_media_descendant(tree : WordTree, p_id : Int32) -> Bool {
  for desc in tree.descendants(p_id) {
    let n = tree.nodes[desc]
    if n.name == "drawing" || n.name == "blip" || n.name == "imagedata" {
      return true
    }
  }
  false
}

///|
fn docx_block_style_sources(
  tree : WordTree,
  styles : Styles,
  p_id : Int32,
) -> Array[Json] {
  let out : Array[Json] = []
  let p_style = tree
    .child(p_id, "pPr")
    .bind(ppr => tree.child(ppr, "pStyle"))
    .bind(node => tree.nodes[node].attribute("val", uri=word_uri))
  match p_style {
    Some(name) =>
      out.push({
        "property": Json("paragraphStyle"),
        "value": Json(name),
        "source": Json("style"),
      })
    None =>
      out.push({
        "property": Json("paragraphStyle"),
        "value": Json("Normal"),
        "source": Json("default"),
      })
  }
  let level = styles.outline_level(tree, p_id) catch { _ => None }
  if level is Some(lv) {
    out.push({
      "property": Json("headingLevel"),
      "value": Json(lv + 1),
      "source": Json(if p_style is Some(_) { "style" } else { "direct" }),
    })
  }
  let has_direct_rpr = tree
    .descendants(p_id)
    .any(id => {
      let n = tree.nodes[id]
      n.uri == word_uri && n.name == "rPr"
    })
  if has_direct_rpr {
    out.push({
      "property": Json("runFormatting"),
      "value": Json("present"),
      "source": Json("direct"),
    })
  }
  out
}

///|
/// Returns a compact DOCX outline without changing selection or history.
pub fn Session::outline(
  self : Session,
  revision : Int32,
  max_entries~ : Int32 = 256,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  let cap = max_entries.max(1).min(512)
  let tree = WordTree::new(self.document())
  let body = tree.child(0, "body").unwrap()
  let styles = self.styles([])
  let bookmarks = tree.bookmark_catalog()
  let entries : Array[Json] = []
  let mut heading_count = 0
  let mut table_count = 0
  let mut paragraph_count = 0
  let mut pending_revisions = 0

  for id in tree.order {
    let n = tree.nodes[id]
    if n.uri == word_uri &&
      ["ins", "del", "rPrChange", "pPrChange"].contains(n.name) {
      pending_revisions += 1
    }
  }
  let mut block_index = 0
  for child_id in tree.children.get(body).unwrap_or([]) {
    let node = tree.nodes[child_id]
    if node.uri != word_uri {
      continue
    }
    if node.name == "p" {
      paragraph_count += 1
      let level = styles.outline_level(tree, child_id) catch { _ => None }
      if level is Some(lv) {
        heading_count += 1
        if entries.length() < cap {
          let txt = docx_paragraph_text(tree, child_id).trim().to_owned()
          entries.push({
            "kind": Json("heading"),
            "blockIndex": Json(block_index),
            "paragraphId": Json(child_id),
            "level": Json(lv + 1),
            "text": Json(txt[:txt.length().min(128)].to_owned()),
          })
        }
      }
      block_index += 1
    } else if node.name == "tbl" {
      table_count += 1
      if entries.length() < cap {
        entries.push({
          "kind": Json("table"),
          "blockIndex": Json(block_index),
          "nodeId": Json(child_id),
        })
      }
      block_index += 1
    }
  }
  {
    "format": Json("docx"),
    "revision": Json(self.revision),
    "contentRevision": Json(self.content_revision),
    "entries": Json::array(entries),
    "counts": {
      "paragraphs": Json(paragraph_count),
      "headings": Json(heading_count),
      "tables": Json(table_count),
      "bookmarks": Json(bookmarks.length()),
      "pendingRevisions": Json(pending_revisions),
    },
    "hiddenSummary": {
      "hiddenTextCount": Json(0),
      "pendingRevisions": Json(pending_revisions),
    },
  }
}

///|
/// Reads a bounded, versioned DOCX scope by selection, bookmark, or block range.
pub fn Session::read_scope(
  self : Session,
  revision : Int32,
  use_selection~ : Bool = false,
  story~ : String? = None,
  block_start~ : Int32? = None,
  block_end~ : Int32? = None,
  bookmark~ : String? = None,
  max_objects~ : Int32 = 64,
  max_bytes~ : Int32 = 262144,
  cursor~ : String? = None,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  let obj_limit = max_objects.max(1).min(256)
  let byte_limit = max_bytes.max(256).min(1048576)
  let start_offset = match cursor {
    None | Some("") => 0
    Some(raw) => {
      let parsed = @string.parse_int(raw[:]) catch {
        _ => @failure.reject("invalid-operation", "Invalid scope cursor")
      }
      guard parsed >= 0 else {
        @failure.reject("invalid-operation", "Invalid scope cursor")
      }
      parsed
    }
  }
  if story is Some(s) && !s.is_empty() && s != "main" {
    @failure.reject("not-found", "Unsupported or missing DOCX story: \{s}")
  }
  let tree = WordTree::new(self.document())
  let body = tree.child(0, "body").unwrap()
  let styles = self.styles([])
  let body_blocks : Array[Int32] = []
  for child_id in tree.children.get(body).unwrap_or([]) {
    let n = tree.nodes[child_id]
    if n.uri == word_uri && (n.name == "p" || n.name == "tbl") {
      body_blocks.push(child_id)
    }
  }

  let (first, last) = if bookmark is Some(bm_name) && !bm_name.is_empty() {
    let catalog = tree.bookmark_catalog()
    match catalog.iter().find_first(b => b.name == bm_name) {
      Some(bm) => {
        let p_id = match bm.selection {
          Some(sel) => sel.anchor.paragraph
          None =>
            @failure.reject(
              "not-found",
              "Bookmark has no locatable range: \{bm_name}",
            )
        }
        match body_blocks.search(p_id) {
          Some(idx) => (idx, idx)
          None =>
            @failure.reject(
              "not-found",
              "Bookmark target is outside main story: \{bm_name}",
            )
        }
      }
      None => @failure.reject("not-found", "Bookmark not found: \{bm_name}")
    }
  } else if use_selection {
    match self.selection {
      Some(sel) => {
        let a_idx = body_blocks.search(sel.anchor.paragraph).unwrap_or(0)
        let f_idx = body_blocks.search(sel.focus.paragraph).unwrap_or(a_idx)
        (a_idx.min(f_idx), a_idx.max(f_idx))
      }
      None => (0, (body_blocks.length() - 1).max(0))
    }
  } else {
    let lo = block_start.unwrap_or(0)
    let hi = block_end.unwrap_or(lo)
    guard lo >= 0 && hi >= lo && lo < body_blocks.length() else {
      @failure.reject(
        "not-found",
        "DOCX block range [\{lo}, \{hi}] is out of bounds",
      )
    }
    (lo, hi.min(body_blocks.length() - 1))
  }

  let items : Array[Json] = []
  let mut bytes_used = 0
  let mut next_cursor : Json = Json::null()
  let mut truncated = false
  let mut idx = first + start_offset
  while idx <= last && idx < body_blocks.length() {
    let node_id = body_blocks[idx]
    let node = tree.nodes[node_id]
    let text = docx_paragraph_text(tree, node_id)
    let has_media = docx_has_media_descendant(tree, node_id)
    let media : Array[Json] = if has_media {
      [
        {
          "kind": Json("image"),
          "blockIndex": Json(idx),
          "hidden": Json(false),
        },
      ]
    } else {
      []
    }
    let item : Json = {
      "objectId": Json("\{self.main}#\{idx}"),
      "kind": Json(if node.name == "tbl" { "table" } else { "paragraph" }),
      "location": {
        "protocolVersion": Json(1),
        "format": Json("docx"),
        "revision": Json(self.revision),
        "part": Json(self.main),
        "blockIndex": Json(idx),
        "startUtf16": Json(0),
        "endUtf16": Json(text.length()),
      },
      "unit": Json("utf16"),
      "hidden": Json(false),
      "hiddenTainted": Json(false),
      "taintedSources": Json::array([]),
      "effectiveStyles": if node.name == "p" {
        Json::array(docx_block_style_sources(tree, styles, node_id))
      } else {
        Json::array([])
      },
      "content": {
        "text": Json(text),
        "blockIndex": Json(idx),
        "paragraphId": Json(node_id),
      },
      "notes": Json::array([]),
      "media": Json::array(media),
    }
    let encoded_len = @utf8.encode(item.stringify()).length()
    if items.length() >= obj_limit ||
      (!items.is_empty() && bytes_used + encoded_len > byte_limit) {
      truncated = true
      next_cursor = Json((idx - first).to_string())
      break
    }
    items.push(item)
    bytes_used += encoded_len
    idx += 1
  }
  {
    "revision": Json(self.revision),
    "unit": Json("utf16"),
    "items": Json::array(items),
    "nextCursor": next_cursor,
    "truncated": Json(truncated),
    "bytesUsed": Json(bytes_used),
  }
}
