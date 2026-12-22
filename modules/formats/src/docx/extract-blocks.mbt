///|
#derive(ToJson)
priv struct BlockAnchor {
  kind : String
  part : String
  path : Array[Int32]
  startUtf16 : Int32
  endUtf16 : Int32
}

///|
priv struct ExtractedRun {
  startUtf16 : Int32
  endUtf16 : Int32
  text : String
  hyperlink : String?
  deleted : Bool
}

///|
fn ExtractedRun::to_json(self : ExtractedRun) -> Json {
  let obj : Map[String, Json] = {
    "startUtf16": Json(self.startUtf16),
    "endUtf16": Json(self.endUtf16),
    "text": Json(self.text),
  }
  if self.hyperlink is Some(url) {
    obj["hyperlink"] = Json(url)
  }
  if self.deleted {
    obj["deleted"] = Json(true)
  }
  Json::object(obj)
}

///|
priv struct ExtractedListMeta {
  numId : Int32
  level : Int32
  ordered : Bool
  label : String?
}

///|
fn ExtractedListMeta::to_json(self : ExtractedListMeta) -> Json {
  let obj : Map[String, Json] = {
    "numId": Json(self.numId),
    "level": Json(self.level),
    "ordered": Json(self.ordered),
  }
  if self.label is Some(label) {
    obj["label"] = Json(label)
  }
  Json::object(obj)
}

///|
#derive(ToJson)
priv struct ExtractedTableMeta {
  tablePath : Array[Int32]
  row : Int32
  col : Int32
  rowSpan : Int32
  colSpan : Int32
  isHeader : Bool
}

///|
priv struct ExtractedBlock {
  kind : String
  story : String
  part : String
  path : Array[Int32]
  headingLevel : Int32?
  listMeta : ExtractedListMeta?
  tableMeta : ExtractedTableMeta?
  text : String
  runs : Array[ExtractedRun]
  altText : String?
  anchor : BlockAnchor
}

///|
fn ExtractedBlock::to_json(self : ExtractedBlock) -> Json {
  let obj : Map[String, Json] = {
    "kind": Json(self.kind),
    "story": Json(self.story),
    "part": Json(self.part),
    "path": ToJson::to_json(self.path),
    "text": Json(self.text),
    "runs": Json::array(self.runs.map(r => r.to_json())),
    "anchor": ToJson::to_json(self.anchor),
  }
  if self.headingLevel is Some(level) {
    obj["headingLevel"] = Json(level)
  }
  if self.listMeta is Some(meta) {
    obj["listMeta"] = meta.to_json()
  }
  if self.tableMeta is Some(meta) {
    obj["tableMeta"] = ToJson::to_json(meta)
  }
  if self.altText is Some(alt) {
    obj["altText"] = Json(alt)
  }
  Json::object(obj)
}

///|
fn WordTree::structural_path(self : WordTree, id : Int32) -> Array[Int32] {
  let reversed : Array[Int32] = []
  let mut current = id
  while current > 0 {
    guard self.nodes.get(current) is Some(node) else { break }
    let parent = node.parent
    if parent < 0 {
      break
    }
    let siblings = self.children.get(parent).unwrap_or([])
    let mut index = -1
    for i, sibling in siblings {
      if sibling == current {
        index = i
        break
      }
    }
    if index < 0 {
      break
    }
    reversed.push(index)
    current = parent
  }
  reversed.rev()
}

///|
fn Session::part_hyperlinks(
  self : Session,
  part : String,
) -> Map[String, String] {
  let map : Map[String, String] = Map([])
  let rels = self.relationships() catch { _ => return map }
  let kind = running_rel_uri + "/hyperlink"
  for rel in rels {
    if rel.owner == part && rel.kind == kind && rel.external {
      map[rel.id] = rel.target
    }
  }
  map
}

///|
fn WordTree::hyperlink_url(
  self : WordTree,
  hyperlink_id : Int32,
  rels : Map[String, String],
) -> String? {
  let node = self.nodes[hyperlink_id]
  if node.attribute("anchor", uri=word_uri) is Some(anchor) &&
    !anchor.is_empty() {
    return Some("#" + anchor)
  }
  node.attribute("id", uri=running_rel_uri).bind(rid => rels.get(rid))
}

///|
fn extract_math_text(tree : WordTree, math_id : Int32) -> String {
  let out = StringBuilder()
  for id in tree.descendants(math_id) {
    let node = tree.nodes[id]
    if node.uri == math_uri && node.name == "t" {
      out.write_string(node.text)
    }
  }
  out.to_string()
}

///|
fn extract_paragraph_inlines(
  tree : WordTree,
  paragraph_id : Int32,
  rels : Map[String, String],
  include_deleted : Bool,
) -> (String, Array[ExtractedRun], Array[Int32]) {
  let text_builder = StringBuilder()
  let runs : Array[ExtractedRun] = []
  let drawings : Array[Int32] = []
  let mut offset = 0
  fn push_run(value : String, hyperlink : String?, deleted : Bool) -> Unit {
    if value.is_empty() {
      return
    }
    let len = value.length()
    text_builder.write_string(value)
    runs.push({
      startUtf16: offset,
      endUtf16: offset + len,
      text: value,
      hyperlink,
      deleted,
    })
    offset += len
  }
  fn walk_run(run_id : Int32, hyperlink : String?, deleted : Bool) -> Unit {
    let run_buf = StringBuilder()
    for child in tree.children[run_id] {
      let node = tree.nodes[child]
      if node.uri != word_uri {
        continue
      }
      match node.name {
        "t" => run_buf.write_string(node.text)
        "delText" =>
          if deleted && include_deleted {
            run_buf.write_string(node.text)
          }
        "tab" => run_buf.write_char('\t')
        "br" | "cr" => run_buf.write_char('\n')
        "drawing" | "pict" => drawings.push(child)
        _ => ()
      }
    }
    push_run(run_buf.to_string(), hyperlink, deleted)
  }
  fn walk_container(
    container_id : Int32,
    hyperlink : String?,
    deleted : Bool,
  ) -> Unit {
    for child in tree.children[container_id] {
      let node = tree.nodes[child]
      if node.uri == math_uri && ["oMath", "oMathPara"].contains(node.name) {
        push_run(extract_math_text(tree, child), hyperlink, deleted)
        continue
      }
      if node.uri != word_uri {
        continue
      }
      match node.name {
        "r" => walk_run(child, hyperlink, deleted)
        "hyperlink" => {
          let target = match tree.hyperlink_url(child, rels) {
            Some(url) => Some(url)
            None => hyperlink
          }
          walk_container(child, target, deleted)
        }
        "fldSimple" => walk_container(child, hyperlink, deleted)
        "sdt" =>
          if tree.inline_control_content(child) is Some(content) {
            walk_container(content, hyperlink, deleted)
          }
        "ins" => walk_container(child, hyperlink, deleted)
        "del" => if include_deleted { walk_container(child, hyperlink, true) }
        _ => ()
      }
    }
  }
  walk_container(paragraph_id, None, false)
  (text_builder.to_string(), runs, drawings)
}

///|
fn extract_drawing_alt_text(tree : WordTree, drawing_id : Int32) -> String? {
  for id in tree.descendants(drawing_id) {
    let node = tree.nodes[id]
    if node.name == "docPr" {
      if node.attribute("descr") is Some(descr) && !descr.trim().is_empty() {
        return Some(descr)
      }
      if node.attribute("title") is Some(title) && !title.trim().is_empty() {
        return Some(title)
      }
    }
  }
  None
}

///|
fn drawing_has_picture(tree : WordTree, drawing_id : Int32) -> Bool {
  for id in tree.descendants(drawing_id) {
    let node = tree.nodes[id]
    if (node.uri == picture_drawing_uri && node.name == "blip") ||
      (
        node.uri == picture_drawing_uri &&
        node.name == "graphicData" &&
        node.attribute("uri") ==
        Some("http://schemas.openxmlformats.org/drawingml/2006/picture")
      ) {
      return true
    }
  }
  false
}

///|
fn drawing_textbox_contents(
  tree : WordTree,
  drawing_id : Int32,
) -> Array[Int32] {
  let contents : Array[Int32] = []
  for id in tree.descendants(drawing_id) {
    let node = tree.nodes[id]
    if node.uri == word_uri && node.name == "txbxContent" {
      contents.push(id)
    }
  }
  contents
}

///|
priv struct ExtractionState {
  styles : Styles?
  numbering : NumberingContext?
  counters : Map[Int32, NumberCounter]
  include_deleted : Bool
  blocks : Array[ExtractedBlock]
}

///|
fn ExtractionState::list_meta(
  self : ExtractionState,
  tree : WordTree,
  paragraph_id : Int32,
) -> ExtractedListMeta? {
  guard self.styles is Some(styles) else { return None }
  let reference = styles.numbering_reference(tree, paragraph_id) catch {
    _ => None
  }
  guard reference is Some((num_id, level_idx)) else { return None }
  let mut ordered = true
  let mut label : String? = None
  if self.numbering is Some(ctx) {
    try {
      let def = ctx.definition(num_id)
      if def.levels.get(level_idx) is Some(level) {
        ordered = !["bullet", "none"].contains(level.format)
        let counter = match self.counters.get(def.abstract_id) {
          Some(c) => c
          None => {
            let c : NumberCounter = {
              values: Array::make(9, 0),
              seen: Map([]),
              previous: -1,
            }
            self.counters[def.abstract_id] = c
            c
          }
        }
        counter.advance(def, num_id, level_idx)
        if level.format != "none" && !level.pattern.is_empty() {
          label = Some(numbering_label(def.levels, counter.values, level_idx))
        }
      }
    } catch {
      _ => ()
    }
  }
  Some({ numId: num_id, level: level_idx, ordered, label, })
}

///|
fn ExtractionState::emit_paragraph(
  self : ExtractionState,
  tree : WordTree,
  path_tree : WordTree,
  part : String,
  story : String,
  kind_override : String?,
  table_meta : ExtractedTableMeta?,
  paragraph_id : Int32,
  rels : Map[String, String],
) -> Unit {
  let path = path_tree.structural_path(paragraph_id)
  let heading_level : Int32? = match self.styles {
    Some(styles) =>
      (styles.outline_level(tree, paragraph_id) catch { _ => None }).map(l => {
        l + 1
      })
    None => None
  }
  let list_meta = if table_meta is None && kind_override is None {
    self.list_meta(tree, paragraph_id)
  } else {
    None
  }
  let kind = match kind_override {
    Some(k) => k
    None =>
      if table_meta is Some(_) {
        "table-cell"
      } else if heading_level is Some(_) {
        "heading"
      } else if list_meta is Some(_) {
        "list-item"
      } else {
        "paragraph"
      }
  }
  let (text, runs, drawings) = extract_paragraph_inlines(
    tree,
    paragraph_id,
    rels,
    self.include_deleted,
  )
  self.blocks.push({
    kind,
    story,
    part,
    path,
    headingLevel: if kind_override is None {
      heading_level
    } else {
      None
    },
    listMeta: list_meta,
    tableMeta: table_meta,
    text,
    runs,
    altText: None,
    anchor: {
      kind: "docx",
      part,
      path,
      startUtf16: 0,
      endUtf16: text.length(),
    },
  })
  for drawing_id in drawings {
    if drawing_has_picture(tree, drawing_id) {
      let drawing_path = path_tree.structural_path(drawing_id)
      let alt = extract_drawing_alt_text(tree, drawing_id)
      let alt_text = alt.unwrap_or("")
      self.blocks.push({
        kind: "image",
        story,
        part,
        path: drawing_path,
        headingLevel: None,
        listMeta: None,
        tableMeta: None,
        text: alt_text,
        runs: [],
        altText: alt,
        anchor: {
          kind: "docx",
          part,
          path: drawing_path,
          startUtf16: 0,
          endUtf16: alt_text.length(),
        },
      })
    }
    for box_content in drawing_textbox_contents(tree, drawing_id) {
      for box_child in tree.children[box_content] {
        let box_node = tree.nodes[box_child]
        if box_node.uri == word_uri && box_node.name == "p" {
          self.emit_paragraph(
            tree,
            path_tree,
            part,
            "textbox",
            Some("textbox"),
            None,
            box_child,
            rels,
          )
        } else if box_node.uri == word_uri && box_node.name == "tbl" {
          self.emit_table(
            tree,
            path_tree,
            part,
            "textbox",
            Some("textbox"),
            box_child,
            rels,
          )
        }
      }
    }
  }
}

///|
fn ExtractionState::emit_table(
  self : ExtractionState,
  tree : WordTree,
  path_tree : WordTree,
  part : String,
  story : String,
  kind_override : String?,
  table_id : Int32,
  rels : Map[String, String],
) -> Unit {
  let table_path = path_tree.structural_path(table_id)
  let rows = tree.table_children(table_id, "tr")
  let seen_rows : Set[Int32] = Set([])
  let row_cells_list : Array[Array[(Int32, Int32, Int32, Int32)]] = []
  let row_headers : Array[Bool] = []
  let mut previous : Map[(Int32, Int32), (Int32, Int32)] = Map([])
  for _, row_id in rows {
    if seen_rows.contains(row_id) {
      continue
    }
    seen_rows.insert(row_id)
    if !self.include_deleted &&
      tree.row_revision(row_id) is Some(mark) &&
      tree.nodes[mark].name == "del" {
      continue
    }
    let is_header = (tree.table_row_header(row_id) catch { _ => None }).unwrap_or(
      false,
    )
    row_headers.push(is_header)
    let cells = tree.table_children(row_id, "tc")
    let row_entries : Array[(Int32, Int32, Int32, Int32)] = []
    let current : Map[(Int32, Int32), (Int32, Int32)] = Map([])
    let mut col = 0
    let row_index = row_cells_list.length()
    for c_idx, cell_id in cells {
      let props = tree.child(cell_id, "tcPr")
      let col_span = match
        props.bind(p => tree.number(p, "gridSpan", "val") catch { _ => None }) {
        Some(v) if v >= 1.0 => v.to_int()
        _ => 1
      }
      let merge_state = props
        .bind(p => tree.child(p, "vMerge"))
        .map(id => {
          tree.nodes[id].attribute("val", uri=word_uri).unwrap_or("continue")
        })
        .unwrap_or("")
      let mut row_span = 1
      if merge_state == "continue" {
        if previous.get((col, col_span)) is Some((mr, mc)) {
          let master = row_cells_list[mr][mc]
          row_cells_list[mr][mc] = (master.0, master.1, master.2, master.3 + 1)
          current[(col, col_span)] = (mr, mc)
          row_span = 0
        }
      } else if merge_state == "restart" {
        current[(col, col_span)] = (row_index, c_idx)
      }
      row_entries.push((cell_id, col, col_span, row_span))
      col += col_span
    }
    row_cells_list.push(row_entries)
    previous = current
  }
  for r_idx, row_entries in row_cells_list {
    let is_header = row_headers[r_idx]
    for entry in row_entries {
      let (cell_id, col, col_span, row_span) = entry
      if row_span == 0 {
        continue
      }
      let meta : ExtractedTableMeta = {
        tablePath: table_path,
        row: r_idx,
        col,
        rowSpan: row_span,
        colSpan: col_span,
        isHeader: is_header,
      }
      for child in tree.children[cell_id] {
        let node = tree.nodes[child]
        if node.uri != word_uri {
          continue
        }
        if node.name == "p" {
          self.emit_paragraph(
            tree,
            path_tree,
            part,
            story,
            kind_override,
            Some(meta),
            child,
            rels,
          )
        } else if node.name == "tbl" {
          self.emit_table(
            tree, path_tree, part, story, kind_override, child, rels,
          )
        }
      }
    }
  }
}

///|
fn ExtractionState::emit_container_blocks(
  self : ExtractionState,
  tree : WordTree,
  path_tree : WordTree,
  part : String,
  story : String,
  kind_override : String?,
  container_id : Int32,
  rels : Map[String, String],
) -> Unit {
  for id in tree.children[container_id] {
    let node = tree.nodes[id]
    if node.uri != word_uri {
      continue
    }
    match node.name {
      "p" =>
        self.emit_paragraph(
          tree,
          path_tree,
          part,
          story,
          kind_override,
          None,
          id,
          rels,
        )
      "tbl" =>
        self.emit_table(tree, path_tree, part, story, kind_override, id, rels)
      "sdt" =>
        if tree.child(id, "sdtContent") is Some(content) {
          self.emit_container_blocks(
            tree, path_tree, part, story, kind_override, content, rels,
          )
        }
      _ => ()
    }
  }
}

///|
fn Session::collect_structured_blocks(
  self : Session,
  include_headers_footers~ : Bool,
  include_footnotes~ : Bool,
  include_comments~ : Bool,
  include_deleted~ : Bool,
) -> Array[ExtractedBlock] raise @failure.Failure {
  let document = self.display_document()
  let base_tree = self.tree_for(document)
  let tree = if include_deleted {
    base_tree
  } else {
    base_tree.review_projection("noMarkup")
  }
  let styles : Styles? = Some(self.styles([])) catch { _ => None }
  let numbering : NumberingContext? = Some(self.numbering_context()) catch {
    _ => None
  }
  let state : ExtractionState = {
    styles,
    numbering,
    counters: Map([]),
    include_deleted,
    blocks: [],
  }
  let main_rels = self.part_hyperlinks(self.main)
  let body = tree.child(0, "body").unwrap()
  state.emit_container_blocks(
    tree,
    base_tree,
    self.main,
    "main",
    None,
    body,
    main_rels,
  )
  if include_headers_footers {
    let seen_parts : Set[String] = Set([])
    for id in base_tree.order {
      let node = base_tree.nodes[id]
      if node.uri != word_uri ||
        !["headerReference", "footerReference"].contains(node.name) {
        continue
      }
      let kind = if node.name == "headerReference" {
        "header"
      } else {
        "footer"
      }
      let part = self.running_part(base_tree, id, kind) catch { _ => continue }
      if seen_parts.contains(part) {
        continue
      }
      seen_parts.insert(part)
      let part_doc = self.part_xml(part) catch { _ => continue }
      let part_base = WordTree::new(part_doc)
      let part_tree = if include_deleted {
        part_base
      } else {
        part_base.review_projection("noMarkup")
      }
      let rels = self.part_hyperlinks(part)
      state.emit_container_blocks(
        part_tree,
        part_base,
        part,
        kind,
        Some(kind),
        0,
        rels,
      )
    }
  }
  if include_footnotes {
    for kind in ["footnote", "endnote"] {
      let source = self.note_source(kind) catch { _ => None }
      if source is Some(source) {
        let rels = self.part_hyperlinks(source.part)
        let proj = if include_deleted {
          source.tree
        } else {
          source.tree.review_projection("noMarkup")
        }
        for note in source.entries {
          for p_id in note.paragraphs {
            state.emit_paragraph(
              proj,
              source.tree,
              source.part,
              kind,
              Some(kind),
              None,
              p_id,
              rels,
            )
          }
        }
      }
    }
  }
  if include_comments {
    let source = self.comment_source() catch { _ => None }
    if source is Some(source) {
      for comment in source.entries {
        let path = source.tree.structural_path(comment.node)
        let runs : Array[ExtractedRun] = if comment.text.is_empty() {
          []
        } else {
          [
            {
              startUtf16: 0,
              endUtf16: comment.text.length(),
              text: comment.text,
              hyperlink: None,
              deleted: false,
            },
          ]
        }
        state.blocks.push({
          kind: "comment",
          story: "comment",
          part: source.part,
          path,
          headingLevel: None,
          listMeta: None,
          tableMeta: None,
          text: comment.text,
          runs,
          altText: None,
          anchor: {
            kind: "docx",
            part: source.part,
            path,
            startUtf16: 0,
            endUtf16: comment.text.length(),
          },
        })
      }
    }
  }
  state.blocks
}

///|
/// Extracts bounded, ordered structured blocks from the DOCX document without mutating state.
pub fn Session::extract_blocks(
  self : Session,
  start_index~ : Int32 = 0,
  limit~ : Int32 = 64,
  max_bytes~ : Int32 = 1_048_576,
  include_headers_footers~ : Bool = false,
  include_footnotes~ : Bool = false,
  include_comments~ : Bool = false,
  include_deleted~ : Bool = false,
) -> Json raise @failure.Failure {
  ignore(self.document())
  guard start_index >= 0 else {
    @failure.reject("invalid-operation", "start_index must be non-negative")
  }
  guard limit >= 1 && limit <= 256 else {
    @failure.reject("invalid-operation", "limit must be between 1 and 256")
  }
  guard max_bytes >= 1 && max_bytes <= 1_048_576 else {
    @failure.reject(
      "invalid-operation", "max_bytes must be between 1 and 1048576",
    )
  }
  let all = self.collect_structured_blocks(
    include_headers_footers~,
    include_footnotes~,
    include_comments~,
    include_deleted~,
  )
  let total = all.length()
  if start_index >= total {
    return {
      "blocks": Json::array([]),
      "nextIndex": total,
      "done": true,
      "truncated": false,
      "endReason": "end-of-document",
      "revision": self.revision,
    }
  }
  let emitted : Array[Json] = []
  let mut used_bytes = 2
  let mut cursor = start_index
  let mut hit_max_bytes = false
  while cursor < total && emitted.length() < limit {
    let block_json = all[cursor].to_json()
    let encoded_len = @utf8.encode(block_json.stringify()).length() +
      (if emitted.is_empty() { 0 } else { 1 })
    if used_bytes + encoded_len > max_bytes {
      if emitted.is_empty() {
        @failure.reject(
          "limit-exceeded", "Extracted block exceeds max_bytes budget",
        )
      }
      hit_max_bytes = true
      break
    }
    used_bytes += encoded_len
    emitted.push(block_json)
    cursor += 1
  }
  let done = cursor >= total
  let truncated = !done
  let end_reason = if done {
    "end-of-document"
  } else if hit_max_bytes {
    "max-bytes"
  } else {
    "limit"
  }
  {
    "blocks": Json::array(emitted),
    "nextIndex": cursor,
    "done": done,
    "truncated": truncated,
    "endReason": end_reason,
    "revision": self.revision,
  }
}

///|
fn bounded_excerpt(text : String, start : Int32, end : Int32) -> String {
  let boundaries = @layout.grapheme_boundaries(text)
  let raw_start = (start - 24).max(0)
  let raw_end = (end + 48).min(start + 120).min(text.length())
  let mut safe_start = 0
  for b in boundaries {
    if b <= raw_start {
      safe_start = b
    } else {
      break
    }
  }
  let mut safe_end = text.length()
  for b in boundaries {
    if b >= raw_end {
      safe_end = b
      break
    }
  }
  text[safe_start:safe_end].to_owned()
}

///|
/// Searches structured blocks literally with cross-run matching and UTF-16 block anchors.
pub fn Session::search_structured(
  self : Session,
  query : String,
  match_case~ : Bool = false,
  limit~ : Int32 = 50,
  include_headers_footers~ : Bool = false,
  include_footnotes~ : Bool = false,
) -> Json raise @failure.Failure {
  ignore(self.document())
  guard limit >= 1 && limit <= 1000 else {
    @failure.reject("invalid-operation", "limit must be between 1 and 1000")
  }
  guard !query.is_empty() &&
    query.length() <= TextCommandUnits &&
    @xml.valid_text(
      query.replace_all(old="\u000b", new="").replace_all(old="\u000c", new=""),
    ) else {
    @failure.reject(
      "invalid-operation", "Search requires bounded nonempty literal text",
    )
  }
  let pattern = @layout.LiteralPattern::new(
    query,
    match_case~,
    whole_word=false,
  )
  let blocks = self.collect_structured_blocks(
    include_headers_footers~,
    include_footnotes~,
    include_comments=false,
    include_deleted=false,
  )
  let hits : Array[Json] = []
  let mut truncated = false
  for block_index, block in blocks {
    if truncated {
      break
    }
    if block.text.is_empty() {
      continue
    }
    for (start, end) in pattern.matches(block.text) {
      if hits.length() >= limit {
        truncated = true
        break
      }
      let anchor : BlockAnchor = {
        kind: "docx",
        part: block.part,
        path: block.path,
        startUtf16: start,
        endUtf16: end,
      }
      hits.push({
        "blockIndex": Json(block_index),
        "kind": Json(block.kind),
        "story": Json(block.story),
        "part": Json(block.part),
        "path": ToJson::to_json(block.path),
        "startUtf16": Json(start),
        "endUtf16": Json(end),
        "matchText": Json(block.text[start:end].to_owned()),
        "excerpt": Json(bounded_excerpt(block.text, start, end)),
        "anchor": ToJson::to_json(anchor),
      })
    }
  }
  {
    "hits": Json::array(hits),
    "truncated": truncated,
    "endReason": if truncated {
      "limit"
    } else {
      "end-of-document"
    },
    "revision": self.revision,
  }
}
