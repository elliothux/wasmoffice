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
/// Builds an O(1) child-index lookup table in one linear pass to eliminate
/// repeated sibling scans when computing structural paths.
fn build_child_index(tree : WordTree) -> Map[Int32, Int32] {
  let index : Map[Int32, Int32] = Map([])
  for _, siblings in tree.children {
    for i, child in siblings {
      index[child] = i
    }
  }
  index
}

///|
fn fast_structural_path(
  tree : WordTree,
  child_index : Map[Int32, Int32],
  id : Int32,
) -> Array[Int32] {
  let reversed : Array[Int32] = []
  let mut current = id
  while current > 0 {
    guard tree.nodes.get(current) is Some(node) else { break }
    let parent = node.parent
    if parent < 0 {
      break
    }
    guard child_index.get(current) is Some(idx) else { break }
    reversed.push(idx)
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
priv struct PartExtractionCtx {
  tree : WordTree
  path_tree : WordTree
  child_index : Map[Int32, Int32]
  part : String
  rels : Map[String, String]
}

///|
priv enum PendingExtractionWork {
  Container(PartExtractionCtx, String, String?, Array[Int32], Int32)
  TableCell(
    PartExtractionCtx,
    String,
    String?,
    ExtractedTableMeta,
    Array[Int32],
    Int32,
  )
  Drawings(PartExtractionCtx, String, Array[Int32], Int32)
  HeaderFooterParts(Array[(String, String)], Int32)
  NoteEntries(Array[(PartExtractionCtx, String, Array[Int32])], Int32, Int32)
  Comments(CommentsSource, Map[Int32, Int32], Int32)
}

///|
priv struct ExtractedBlocksCache {
  revision : Int32
  content_revision : Int32
  policy_key : String
  document : @xml.Document
  parts : Map[String, @xml.Document]
  styles : Styles?
  numbering : NumberingContext?
  counters : Map[Int32, NumberCounter]
  include_deleted : Bool
  mut base_index : Int32
  mut blocks : Array[ExtractedBlock]
  stack : Array[PendingExtractionWork]
  mut complete : Bool
}

///|
fn ExtractedBlocksCache::list_meta(
  self : ExtractedBlocksCache,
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
fn ExtractedBlocksCache::emit_paragraph(
  self : ExtractedBlocksCache,
  ctx : PartExtractionCtx,
  story : String,
  kind_override : String?,
  table_meta : ExtractedTableMeta?,
  paragraph_id : Int32,
) -> Unit {
  let path = fast_structural_path(ctx.path_tree, ctx.child_index, paragraph_id)
  let heading_level : Int32? = match self.styles {
    Some(styles) =>
      (styles.outline_level(ctx.tree, paragraph_id) catch { _ => None }).map(l => {
        l + 1
      })
    None => None
  }
  let list_meta = if table_meta is None && kind_override is None {
    self.list_meta(ctx.tree, paragraph_id)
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
    ctx.tree,
    paragraph_id,
    ctx.rels,
    self.include_deleted,
  )
  self.blocks.push({
    kind,
    story,
    part: ctx.part,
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
      part: ctx.part,
      path,
      startUtf16: 0,
      endUtf16: text.length(),
    },
  })
  if !drawings.is_empty() {
    self.stack.push(Drawings(ctx, story, drawings, 0))
  }
}

///|
fn table_row_grid_before(tree : WordTree, row_id : Int32) -> Int32 {
  guard tree.child(row_id, "trPr").bind(p => tree.child(p, "gridBefore"))
    is Some(id) else {
    return 0
  }
  guard tree.nodes[id].attribute("val", uri=word_uri) is Some(raw) else {
    return 0
  }
  let value = @string.parse_int(raw) catch { _ => return 0 }
  if value >= 0 && value <= TableGridColumns {
    value
  } else {
    0
  }
}

///|
fn ExtractedBlocksCache::push_table(
  self : ExtractedBlocksCache,
  ctx : PartExtractionCtx,
  story : String,
  kind_override : String?,
  table_id : Int32,
) -> Unit {
  let tree = ctx.tree
  let table_path = fast_structural_path(
    ctx.path_tree,
    ctx.child_index,
    table_id,
  )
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
    // A-10: Start column index from w:trPr/w:gridBefore when present.
    let mut col = table_row_grid_before(tree, row_id)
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
  let cell_tasks : Array[PendingExtractionWork] = []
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
      cell_tasks.push(
        TableCell(ctx, story, kind_override, meta, tree.children[cell_id], 0),
      )
    }
  }
  for i = cell_tasks.length() - 1; i >= 0; i = i - 1 {
    self.stack.push(cell_tasks[i])
  }
}

///|
fn ExtractedBlocksCache::step_one_block(
  self : ExtractedBlocksCache,
  session : Session,
) -> Bool {
  while !self.stack.is_empty() {
    let top_idx = self.stack.length() - 1
    match self.stack[top_idx] {
      Container(ctx, story, kind_override, children, pos) => {
        if pos >= children.length() {
          ignore(self.stack.pop())
          continue
        }
        self.stack[top_idx] = Container(
          ctx,
          story,
          kind_override,
          children,
          pos + 1,
        )
        let id = children[pos]
        let node = ctx.tree.nodes[id]
        if node.uri != word_uri {
          continue
        }
        match node.name {
          "p" => {
            self.emit_paragraph(ctx, story, kind_override, None, id)
            return true
          }
          "tbl" => self.push_table(ctx, story, kind_override, id)
          "sdt" =>
            if ctx.tree.child(id, "sdtContent") is Some(content) {
              self.stack.push(
                Container(
                  ctx,
                  story,
                  kind_override,
                  ctx.tree.children[content],
                  0,
                ),
              )
            }
          _ => ()
        }
      }
      TableCell(ctx, story, kind_override, meta, children, pos) => {
        if pos >= children.length() {
          ignore(self.stack.pop())
          continue
        }
        self.stack[top_idx] = TableCell(
          ctx,
          story,
          kind_override,
          meta,
          children,
          pos + 1,
        )
        let id = children[pos]
        let node = ctx.tree.nodes[id]
        if node.uri != word_uri {
          continue
        }
        match node.name {
          "p" => {
            self.emit_paragraph(ctx, story, kind_override, Some(meta), id)
            return true
          }
          "tbl" => self.push_table(ctx, story, kind_override, id)
          // A-10: Descend into w:sdt/w:sdtContent inside cells while keeping tableMeta.
          "sdt" =>
            if ctx.tree.child(id, "sdtContent") is Some(content) {
              self.stack.push(
                TableCell(
                  ctx,
                  story,
                  kind_override,
                  meta,
                  ctx.tree.children[content],
                  0,
                ),
              )
            }
          _ => ()
        }
      }
      Drawings(ctx, story, drawings, pos) => {
        if pos >= drawings.length() {
          ignore(self.stack.pop())
          continue
        }
        self.stack[top_idx] = Drawings(ctx, story, drawings, pos + 1)
        let drawing_id = drawings[pos]
        let boxes = drawing_textbox_contents(ctx.tree, drawing_id)
        for i = boxes.length() - 1; i >= 0; i = i - 1 {
          let box_content = boxes[i]
          self.stack.push(
            Container(
              ctx,
              "textbox",
              Some("textbox"),
              ctx.tree.children[box_content],
              0,
            ),
          )
        }
        if drawing_has_picture(ctx.tree, drawing_id) {
          let drawing_path = fast_structural_path(
            ctx.path_tree,
            ctx.child_index,
            drawing_id,
          )
          let alt = extract_drawing_alt_text(ctx.tree, drawing_id)
          let alt_text = alt.unwrap_or("")
          self.blocks.push({
            kind: "image",
            story,
            part: ctx.part,
            path: drawing_path,
            headingLevel: None,
            listMeta: None,
            tableMeta: None,
            text: alt_text,
            runs: [],
            altText: alt,
            anchor: {
              kind: "docx",
              part: ctx.part,
              path: drawing_path,
              startUtf16: 0,
              endUtf16: alt_text.length(),
            },
          })
          return true
        }
      }
      HeaderFooterParts(parts, pos) => {
        if pos >= parts.length() {
          ignore(self.stack.pop())
          continue
        }
        self.stack[top_idx] = HeaderFooterParts(parts, pos + 1)
        let (part, kind) = parts[pos]
        let part_doc = session.part_xml(part) catch { _ => continue }
        let part_base = WordTree::new(part_doc)
        let part_tree = if self.include_deleted {
          part_base
        } else {
          part_base.review_projection("noMarkup")
        }
        let ctx : PartExtractionCtx = {
          tree: part_tree,
          path_tree: part_base,
          child_index: build_child_index(part_base),
          part,
          rels: session.part_hyperlinks(part),
        }
        self.stack.push(
          Container(ctx, kind, Some(kind), part_tree.children[0], 0),
        )
      }
      NoteEntries(groups, group_idx, p_idx) => {
        if group_idx >= groups.length() {
          ignore(self.stack.pop())
          continue
        }
        let (ctx, kind, p_ids) = groups[group_idx]
        if p_idx >= p_ids.length() {
          self.stack[top_idx] = NoteEntries(groups, group_idx + 1, 0)
          continue
        }
        self.stack[top_idx] = NoteEntries(groups, group_idx, p_idx + 1)
        self.emit_paragraph(ctx, kind, Some(kind), None, p_ids[p_idx])
        return true
      }
      Comments(source, child_index, pos) => {
        if pos >= source.entries.length() {
          ignore(self.stack.pop())
          continue
        }
        self.stack[top_idx] = Comments(source, child_index, pos + 1)
        let comment = source.entries[pos]
        let path = fast_structural_path(source.tree, child_index, comment.node)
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
        self.blocks.push({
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
        return true
      }
    }
  }
  self.complete = true
  false
}

///|
fn Session::new_blocks_cursor(
  self : Session,
  include_headers_footers~ : Bool,
  include_footnotes~ : Bool,
  include_comments~ : Bool,
  include_deleted~ : Bool,
) -> ExtractedBlocksCache raise @failure.Failure {
  // A-09: Always read committed document() rather than uncommitted display_document().
  let document = self.document()
  let policy_key = "\{include_headers_footers}:\{include_footnotes}:\{include_comments}:\{include_deleted}"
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
  let stack : Array[PendingExtractionWork] = []
  if include_comments {
    let source = self.comment_source() catch { _ => None }
    if source is Some(source) {
      stack.push(Comments(source, build_child_index(source.tree), 0))
    }
  }
  if include_footnotes {
    let groups : Array[(PartExtractionCtx, String, Array[Int32])] = []
    for kind in ["footnote", "endnote"] {
      let source = self.note_source(kind) catch { _ => None }
      if source is Some(source) {
        let proj = if include_deleted {
          source.tree
        } else {
          source.tree.review_projection("noMarkup")
        }
        let p_ids : Array[Int32] = []
        for note in source.entries {
          p_ids.append(note.paragraphs)
        }
        if !p_ids.is_empty() {
          let ctx : PartExtractionCtx = {
            tree: proj,
            path_tree: source.tree,
            child_index: build_child_index(source.tree),
            part: source.part,
            rels: self.part_hyperlinks(source.part),
          }
          groups.push((ctx, kind, p_ids))
        }
      }
    }
    if !groups.is_empty() {
      stack.push(NoteEntries(groups, 0, 0))
    }
  }
  if include_headers_footers {
    let seen_parts : Set[String] = Set([])
    let hf_parts : Array[(String, String)] = []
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
      hf_parts.push((part, kind))
    }
    if !hf_parts.is_empty() {
      stack.push(HeaderFooterParts(hf_parts, 0))
    }
  }
  let body = tree.child(0, "body").unwrap()
  let main_ctx : PartExtractionCtx = {
    tree,
    path_tree: base_tree,
    child_index: build_child_index(base_tree),
    part: self.main,
    rels: self.part_hyperlinks(self.main),
  }
  stack.push(Container(main_ctx, "main", None, tree.children[body], 0))
  let cache : ExtractedBlocksCache = {
    revision: self.revision,
    content_revision: self.content_revision,
    policy_key,
    document,
    parts: self.parts,
    styles,
    numbering,
    counters: Map([]),
    include_deleted,
    base_index: 0,
    blocks: [],
    stack,
    complete: false,
  }
  cache
}
