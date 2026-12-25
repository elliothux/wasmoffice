///|
#derive(ToJson, Debug)
pub(all) struct DocxDiffBudget {
  max_blocks : Int32
  max_gap_lcs : Int32
  max_diffs : Int32
}

///|
pub extend DocxDiffBudget with ToJson::{to_json}

///|
pub extend DocxDiffBudget with Debug::{to_repr}

///|
pub fn DocxDiffBudget::default() -> DocxDiffBudget {
  { max_blocks: 2000, max_gap_lcs: 400, max_diffs: 2000, }
}

///|
pub fn DocxDiffBudget::validate(
  self : DocxDiffBudget,
) -> Unit raise @failure.Failure {
  guard self.max_blocks > 0 && self.max_blocks <= 100000 else {
    @failure.reject("invalid-operation", "max_blocks out of range")
  }
  guard self.max_gap_lcs > 0 && self.max_gap_lcs <= 2000 else {
    @failure.reject("invalid-operation", "max_gap_lcs out of range")
  }
  guard self.max_diffs > 0 && self.max_diffs <= 100000 else {
    @failure.reject("invalid-operation", "max_diffs out of range")
  }
}

///|
pub(all) struct DocxDiffItem {
  id : String
  kind : String
  summary : String
  leftAnchor : Json?
  rightAnchor : Json?
  locatable : Bool
  recalcImpact : Bool
  details : Json?
}

///|
pub impl ToJson for DocxDiffItem with fn to_json(self) -> Json {
  let obj : Map[String, Json] = {
    "id": Json(self.id),
    "kind": Json(self.kind),
    "summary": Json(self.summary),
    "locatable": Json(self.locatable),
    "recalcImpact": Json(self.recalcImpact),
  }
  if self.leftAnchor is Some(a) {
    obj["leftAnchor"] = a
  }
  if self.rightAnchor is Some(a) {
    obj["rightAnchor"] = a
  }
  if self.details is Some(d) {
    obj["details"] = d
  }
  Json::object(obj)
}

///|
pub extend DocxDiffItem with ToJson::{to_json}

///|
priv struct DiffAnchor {
  part : String
  path : Array[Int32]
  paragraph : Int32
  startUtf16 : Int32
  endUtf16 : Int32
}

///|
fn DiffAnchor::to_json(self : DiffAnchor) -> Json {
  {
    "kind": "docx",
    "part": self.part,
    "path": ToJson::to_json(self.path),
    "paragraph": self.paragraph,
    "startUtf16": self.startUtf16,
    "endUtf16": self.endUtf16,
  }
}

///|
fn make_diff_anchor(
  part : String,
  path : Array[Int32],
  paragraph : Int32,
  start_utf16 : Int32,
  end_utf16 : Int32,
) -> DiffAnchor {
  { part, path, paragraph, startUtf16: start_utf16, endUtf16: end_utf16, }
}

///|
priv struct DiffFmt {
  fields : Array[(String, Json)]
  key : String
}

///|
fn make_diff_fmt(fields : Array[(String, Json)]) -> DiffFmt {
  let key = fields.map(kv => kv.0 + "=" + kv.1.stringify()).join("|")
  { fields, key, }
}

///|
fn empty_diff_fmt() -> DiffFmt {
  { fields: [], key: "", }
}

///|
priv struct DiffRunSpan {
  startUtf16 : Int32
  endUtf16 : Int32
  text : String
  fmt : DiffFmt
}

///|
priv struct DiffParagraph {
  part : String
  path : Array[Int32]
  node_id : Int32
  text : String
  spans : Array[DiffRunSpan]
  pfmt : DiffFmt
  drawings : Array[String]
  has_formula : Bool
  has_unrefined_media : Bool
  canonical : String
  hash : String
}

///|
priv struct DiffTableCell {
  col_index : Int32
  grid_span : Int32
  v_merge : String
  blocks : Array[DiffBlock]
  anchor : DiffAnchor
  para_ids : Array[Int32]
  has_formula : Bool
  canonical : String
}

///|
priv struct DiffTableRow {
  row_index : Int32
  grid_before : Int32
  cells : Array[DiffTableCell]
  anchor : DiffAnchor
  para_ids : Array[Int32]
  has_formula : Bool
  has_unrefined_media : Bool
  canonical : String
  hash : String
}

///|
priv struct DiffTable {
  part : String
  rows : Array[DiffTableRow]
  anchor : DiffAnchor
  para_ids : Array[Int32]
  has_formula : Bool
  has_unrefined_media : Bool
  canonical : String
  hash : String
}

///|
priv enum DiffBlock {
  Para(DiffParagraph)
  Tbl(DiffTable)
}

///|
fn DiffBlock::key_pair(self : DiffBlock) -> (String, String) {
  match self {
    Para(p) => (p.hash, p.canonical)
    Tbl(t) => (t.hash, t.canonical)
  }
}

///|
fn DiffBlock::eq(self : DiffBlock, other : DiffBlock) -> Bool {
  match (self, other) {
    (Para(a), Para(b)) => a.canonical == b.canonical
    (Tbl(a), Tbl(b)) => a.canonical == b.canonical
    _ => false
  }
}

///|
fn DiffBlock::anchor_at(self : DiffBlock, mode : Int32) -> DiffAnchor {
  match self {
    Para(p) => {
      let (s, e) = match mode {
        0 => (0, 0)
        1 => (0, p.text.length())
        _ => (p.text.length(), p.text.length())
      }
      make_diff_anchor(p.part, p.path, p.node_id, s, e)
    }
    Tbl(t) => t.anchor
  }
}

///|
fn DiffBlock::meta(self : DiffBlock) -> (Array[Int32], Bool) {
  match self {
    Para(p) => ([p.node_id], p.has_formula)
    Tbl(t) => (t.para_ids, t.has_formula)
  }
}

///|
fn DiffBlock::has_unrefined_media(self : DiffBlock) -> Bool {
  match self {
    Para(p) => p.has_unrefined_media
    Tbl(t) => t.has_unrefined_media
  }
}

///|
/// Lexicographical UTF-16 code-unit comparison (avoids MoonBit shortlex String::compare).
fn diff_lex_compare(a : String, b : String) -> Int32 {
  let n = a.length().min(b.length())
  for i = 0; i < n; i = i + 1 {
    if a[i] != b[i] {
      return if a[i] < b[i] { -1 } else { 1 }
    }
  }
  if a.length() < b.length() {
    -1
  } else if a.length() > b.length() {
    1
  } else {
    0
  }
}

///|
/// Dual 64-bit FNV-1a bucket hash; matches always verify exact canonical equality.
fn diff_hash(value : String) -> String {
  let mut h1 = 0xcbf29ce484222325UL
  let mut h2 = 0x84222325cbf29ce4UL
  let prime = 0x100000001b3UL
  for i = 0; i < value.length(); i = i + 1 {
    let unit = value[i].to_int().to_uint64()
    h1 = (h1 ^ unit) * prime
    h2 = (h2 ^ (unit + i.to_uint64() * 31UL)) * prime
  }
  "\{value.length()}:\{h1}:\{h2}"
}

///|
fn diff_review_mode(review_view : String) -> String raise @failure.Failure {
  match review_view {
    "final" | "noMarkup" => "noMarkup"
    "original" => "original"
    "allMarkup" => "allMarkup"
    "simpleMarkup" => "simpleMarkup"
    _ => @failure.reject("invalid-operation", "Unsupported review_view")
  }
}

///|
fn resolve_run_fmt(
  styles : Styles?,
  tree : WordTree,
  pid : Int32,
  rid : Int32?,
  hyperlink : String,
) -> DiffFmt {
  guard styles is Some(s) else { return empty_diff_fmt() }
  let raw = s.character_style(tree, pid, rid, []) catch { _ => s.defaults }
  let color = raw.text_color("ffffff") catch { _ => "000000" }
  make_diff_fmt([
    ("family", Json(raw.family)),
    ("size", Json(raw.size)),
    ("color", Json(color)),
    ("bold", Json(raw.bold)),
    ("italic", Json(raw.italic)),
    ("underline", Json(raw.underline)),
    ("strike", Json(raw.strike)),
    ("caps", Json(raw.caps)),
    ("highlight", Json(raw.highlight)),
    ("vertAlign", Json(raw.vertAlign)),
    ("spacing", Json(raw.spacing)),
    ("hyperlink", Json(hyperlink)),
  ])
}

///|
fn resolve_para_fmt(styles : Styles?, tree : WordTree, pid : Int32) -> DiffFmt {
  guard styles is Some(s) else { return empty_diff_fmt() }
  let mut p = s.paragraph_style(tree, pid, []) catch { _ => s.paragraph }
  if tree.child(pid, "pPr") is Some(ppr) {
    p = paragraph_properties(tree, ppr, p) catch { _ => p }
  }
  let line = match p.line {
    @layout.Auto(v) => "auto:\{v}"
    @layout.Exact(v) => "exact:\{v}"
    @layout.AtLeast(v) => "atLeast:\{v}"
  }
  let ol = s.outline_level(tree, pid) catch { _ => None }
  make_diff_fmt([
    ("align", Json(p.align)),
    ("rtl", Json(p.rtl)),
    ("before", Json(p.before)),
    ("after", Json(p.after)),
    ("left", Json(p.left)),
    ("right", Json(p.right)),
    ("first", Json(p.first)),
    ("line", Json(line)),
    ("keepLines", Json(p.keepLines)),
    ("keepNext", Json(p.keepNext)),
    ("widowControl", Json(p.widowControl)),
    ("pageBreakBefore", Json(p.pageBreakBefore)),
    ("outlineLevel", ToJson::to_json(ol)),
  ])
}

///|
fn has_formula_text(s : String) -> Bool {
  s.contains("=") || s.to_upper().contains("FORMULA")
}

///|
fn extract_diff_paragraph(
  session : Session,
  styles : Styles?,
  tree : WordTree,
  path_tree : WordTree,
  ci : Map[Int32, Int32],
  part : String,
  rels : Map[String, String],
  image_rels : Map[String, (String, Bool)],
  pid : Int32,
  include_deleted : Bool,
) -> DiffParagraph {
  let text_buf = StringBuilder()
  let spans : Array[DiffRunSpan] = []
  let drawings : Array[String] = []
  let mut has_formula = false
  let mut has_unrefined_media = false
  let mut offset : Int32 = 0
  fn push_seg(value : String, fmt : DiffFmt) -> Unit {
    if value.is_empty() {
      return
    }
    let len = value.length()
    text_buf.write_string(value)
    match spans.last() {
      Some(prev) if prev.fmt.key == fmt.key =>
        spans[spans.length() - 1] = {
          ..prev,
          endUtf16: offset + len,
          text: prev.text + value,
        }
      _ =>
        spans.push({
          startUtf16: offset,
          endUtf16: offset + len,
          text: value,
          fmt,
        })
    }
    offset += len
  }
  fn walk_run(run_id : Int32, hyperlink : String, deleted : Bool) -> Unit {
    let buf = StringBuilder()
    for child in tree.children[run_id] {
      let node = tree.nodes[child]
      if node.uri != word_uri {
        continue
      }
      match node.name {
        "t" => buf.write_string(node.text)
        "delText" =>
          if deleted && include_deleted {
            buf.write_string(node.text)
          }
        "tab" => buf.write_char('\t')
        "br" | "cr" => buf.write_char('\n')
        "instrText" => if has_formula_text(node.text) { has_formula = true }
        "drawing" | "pict" => {
          let (sig, unref) = drawing_diff_signature(
            session, image_rels, tree, child,
          )
          drawings.push(sig)
          if unref {
            has_unrefined_media = true
          }
        }
        _ => ()
      }
    }
    let chunk = buf.to_string()
    if !chunk.is_empty() {
      push_seg(
        chunk,
        resolve_run_fmt(styles, tree, pid, Some(run_id), hyperlink),
      )
    }
  }
  fn walk_c(cid : Int32, hyperlink : String, deleted : Bool) -> Unit {
    for child in tree.children[cid] {
      let node = tree.nodes[child]
      if node.uri == math_uri && ["oMath", "oMathPara"].contains(node.name) {
        push_seg(
          extract_math_text(tree, child),
          resolve_run_fmt(styles, tree, pid, None, hyperlink),
        )
        continue
      }
      if node.uri != word_uri {
        continue
      }
      match node.name {
        "r" => walk_run(child, hyperlink, deleted)
        "hyperlink" =>
          walk_c(
            child,
            tree.hyperlink_url(child, rels).unwrap_or(hyperlink),
            deleted,
          )
        "fldSimple" => {
          if has_formula_text(
              node.attribute("instr", uri=word_uri).unwrap_or(""),
            ) {
            has_formula = true
          }
          walk_c(child, hyperlink, deleted)
        }
        "sdt" =>
          if tree.inline_control_content(child) is Some(c) {
            walk_c(c, hyperlink, deleted)
          }
        "ins" => walk_c(child, hyperlink, deleted)
        "del" => if include_deleted { walk_c(child, hyperlink, true) }
        _ => ()
      }
    }
  }
  walk_c(pid, "", false)
  let pfmt = resolve_para_fmt(styles, tree, pid)
  let cbuf = StringBuilder()
  cbuf.write_string("P:" + pfmt.key + "\u001f")
  for span in spans {
    cbuf.write_string(
      span.fmt.key + "\u001e\{span.text.length()}:\{span.text}\u001f",
    )
  }
  for d in drawings {
    cbuf.write_string("D:" + d + "\u001f")
  }
  let canonical = cbuf.to_string()
  {
    part,
    path: fast_structural_path(path_tree, ci, pid),
    node_id: pid,
    text: text_buf.to_string(),
    spans,
    pfmt,
    drawings,
    has_formula,
    has_unrefined_media,
    canonical,
    hash: diff_hash(canonical),
  }
}

///|
fn extract_diff_table(
  session : Session,
  styles : Styles?,
  tree : WordTree,
  path_tree : WordTree,
  ci : Map[Int32, Int32],
  part : String,
  rels : Map[String, String],
  image_rels : Map[String, (String, Bool)],
  table_id : Int32,
  include_deleted : Bool,
) -> DiffTable {
  let table_path = fast_structural_path(path_tree, ci, table_id)
  let seen_rows : Set[Int32] = Set([])
  let rows : Array[DiffTableRow] = []
  let para_ids : Array[Int32] = []
  let mut table_anchor = make_diff_anchor(part, table_path, -1, 0, 0)
  let mut table_formula = false
  let mut table_unrefined_media = false
  let tbuf = StringBuilder()
  tbuf.write_string("T:\u001d")
  for row_id in tree.table_children(table_id, "tr") {
    if seen_rows.contains(row_id) {
      continue
    }
    seen_rows.insert(row_id)
    if !include_deleted &&
      tree.row_revision(row_id) is Some(mark) &&
      tree.nodes[mark].name == "del" {
      continue
    }
    let row_path = fast_structural_path(path_tree, ci, row_id)
    let is_header = (tree.table_row_header(row_id) catch { _ => None }).unwrap_or(
      false,
    )
    let grid_before = table_row_grid_before(tree, row_id)
    let cells : Array[DiffTableCell] = []
    let row_pids : Array[Int32] = []
    let mut row_anchor = make_diff_anchor(part, row_path, -1, 0, 0)
    let mut row_formula = false
    let mut row_unrefined_media = false
    let mut col = grid_before
    let rbuf = StringBuilder()
    rbuf.write_string("R:hdr=\{is_header}|gb=\{grid_before}\u001e")
    for cell_id in tree.table_children(row_id, "tc") {
      let cell_path = fast_structural_path(path_tree, ci, cell_id)
      let props = tree.child(cell_id, "tcPr")
      let grid_span = match
        props.bind(p => tree.number(p, "gridSpan", "val") catch { _ => None }) {
        Some(v) if v >= 1.0 => v.to_int()
        _ => 1
      }
      let v_merge = props
        .bind(p => tree.child(p, "vMerge"))
        .map(id => {
          tree.nodes[id].attribute("val", uri=word_uri).unwrap_or("continue")
        })
        .unwrap_or("")
      let blocks = extract_diff_blocks_in(
        session, styles, tree, path_tree, ci, part, rels, image_rels, cell_id, include_deleted,
      )
      let cell_pids : Array[Int32] = []
      let mut cell_anchor = make_diff_anchor(part, cell_path, -1, 0, 0)
      let mut cell_formula = false
      let mut cell_unrefined_media = false
      let cbuf = StringBuilder()
      cbuf.write_string("C:col=\{col}|gs=\{grid_span}|vm=\{v_merge}\u001f")
      for b in blocks {
        cbuf.write_string(b.key_pair().1 + "\u001f")
        let (bpids, bf) = b.meta()
        if bf {
          cell_formula = true
        }
        if b.has_unrefined_media() {
          cell_unrefined_media = true
        }
        for pid in bpids {
          cell_pids.push(pid)
          if cell_anchor.paragraph < 0 && pid >= 0 {
            cell_anchor = b.anchor_at(0)
          }
        }
      }
      let cell_canonical = cbuf.to_string()
      rbuf.write_string(cell_canonical + "\u001e")
      row_formula = row_formula || cell_formula
      row_unrefined_media = row_unrefined_media || cell_unrefined_media
      row_pids.append(cell_pids)
      if row_anchor.paragraph < 0 && cell_anchor.paragraph >= 0 {
        row_anchor = cell_anchor
      }
      cells.push({
        col_index: col,
        grid_span,
        v_merge,
        blocks,
        anchor: cell_anchor,
        para_ids: cell_pids,
        has_formula: cell_formula,
        canonical: cell_canonical,
      })
      col += grid_span
    }
    let row_canonical = rbuf.to_string()
    tbuf.write_string(row_canonical + "\u001d")
    table_formula = table_formula || row_formula
    table_unrefined_media = table_unrefined_media || row_unrefined_media
    para_ids.append(row_pids)
    if table_anchor.paragraph < 0 && row_anchor.paragraph >= 0 {
      table_anchor = row_anchor
    }
    rows.push({
      row_index: rows.length(),
      grid_before,
      cells,
      anchor: row_anchor,
      para_ids: row_pids,
      has_formula: row_formula,
      has_unrefined_media: row_unrefined_media,
      canonical: row_canonical,
      hash: diff_hash(row_canonical),
    })
  }
  let canonical = tbuf.to_string()
  {
    part,
    rows,
    anchor: table_anchor,
    para_ids,
    has_formula: table_formula,
    has_unrefined_media: table_unrefined_media,
    canonical,
    hash: diff_hash(canonical),
  }
}

///|
fn extract_diff_blocks_in(
  session : Session,
  styles : Styles?,
  tree : WordTree,
  path_tree : WordTree,
  ci : Map[Int32, Int32],
  part : String,
  rels : Map[String, String],
  image_rels : Map[String, (String, Bool)],
  container_id : Int32,
  include_deleted : Bool,
) -> Array[DiffBlock] {
  let out : Array[DiffBlock] = []
  fn walk(cid : Int32) -> Unit {
    for kid in tree.children[cid] {
      let node = tree.nodes[kid]
      if node.uri != word_uri {
        continue
      }
      match node.name {
        "p" =>
          out.push(
            Para(
              extract_diff_paragraph(
                session, styles, tree, path_tree, ci, part, rels, image_rels, kid,
                include_deleted,
              ),
            ),
          )
        "tbl" =>
          out.push(
            Tbl(
              extract_diff_table(
                session, styles, tree, path_tree, ci, part, rels, image_rels, kid,
                include_deleted,
              ),
            ),
          )
        "sdt" => if tree.child(kid, "sdtContent") is Some(c) { walk(c) }
        _ => ()
      }
    }
  }
  walk(container_id)
  out
}

///|
priv struct DiffStory {
  key : String
  part : String
  blocks : Array[DiffBlock]
}

///|
fn collect_diff_stories(
  session : Session,
  review_mode : String,
) -> Array[DiffStory] raise @failure.Failure {
  let inc_del = review_mode == "allMarkup" || review_mode == "original"
  let styles : Styles? = Some(session.styles([])) catch { _ => None }
  let stories : Array[DiffStory] = []
  fn push_part(
    key : String,
    part : String,
    base : WordTree,
    root : Int32,
  ) -> Unit {
    let proj = base.review_projection(review_mode)
    let blocks = extract_diff_blocks_in(
      session,
      styles,
      proj,
      base,
      build_child_index(base),
      part,
      session.part_hyperlinks(part),
      session.part_image_rels(part),
      root,
      inc_del,
    )
    stories.push({ key, part, blocks, })
  }
  let base = session.tree_for(session.document())
  push_part("body", session.main, base, base.child(0, "body").unwrap())
  let extra : Array[(String, String)] = []
  let seen : Set[String] = Set([])
  for rel in (session.relationships() catch { _ => [] }) {
    if rel.owner != session.main || rel.external {
      continue
    }
    let kind = if rel.kind == running_rel_uri + "/header" {
      "header"
    } else if rel.kind == running_rel_uri + "/footer" {
      "footer"
    } else {
      continue
    }
    if !seen.contains(rel.target) &&
      session.opc.names.contains(rel.target.to_lower()) {
      seen.insert(rel.target)
      extra.push((kind + ":" + rel.target, rel.target))
    }
  }
  extra.sort_by((a, b) => diff_lex_compare(a.0, b.0))
  for (key, part) in extra {
    if (try session.part_xml(part) catch {
        _ => None
      } noraise {
        d => Some(d)
      })
      is Some(doc) {
      push_part(key, part, WordTree::new(doc), 0)
    }
  }
  for note_kind in ["footnote", "endnote"] {
    if (session.note_source(note_kind) catch { _ => None }) is Some(src) {
      let proj = src.tree.review_projection(review_mode)
      let ci = build_child_index(src.tree)
      let nrels = session.part_hyperlinks(src.part)
      let nimg_rels = session.part_image_rels(src.part)
      let blocks : Array[DiffBlock] = []
      for note in src.entries {
        for pid in note.paragraphs {
          blocks.push(
            Para(
              extract_diff_paragraph(
                session,
                styles,
                proj,
                src.tree,
                ci,
                src.part,
                nrels,
                nimg_rels,
                pid,
                inc_del,
              ),
            ),
          )
        }
      }
      stories.push({ key: note_kind + "s", part: src.part, blocks, })
    }
  }
  stories
}

///|
priv enum AlignStep {
  Match(Int32, Int32)
  Gap(Int32, Int32, Int32, Int32, Bool)
}

///|
fn longest_increasing_pairs(
  pairs : Array[(Int32, Int32)],
) -> Array[(Int32, Int32)] {
  if pairs.is_empty() {
    return []
  }
  let tails : Array[Int32] = []
  let prev = Array::make(pairs.length(), -1)
  for i = 0; i < pairs.length(); i = i + 1 {
    let r = pairs[i].1
    let mut lo = 0
    let mut hi = tails.length()
    while lo < hi {
      let mid = (lo + hi) / 2
      if pairs[tails[mid]].1 < r {
        lo = mid + 1
      } else {
        hi = mid
      }
    }
    if lo > 0 {
      prev[i] = tails[lo - 1]
    }
    if lo == tails.length() {
      tails.push(i)
    } else {
      tails[lo] = i
    }
  }
  let res : Array[(Int32, Int32)] = []
  let mut k = tails[tails.length() - 1]
  while k >= 0 {
    res.push(pairs[k])
    k = prev[k]
  }
  res.rev()
}

///|
fn[T] bounded_lcs_align(
  left : Array[T],
  l0 : Int32,
  l1 : Int32,
  right : Array[T],
  r0 : Int32,
  r1 : Int32,
  eq_of : (T, T) -> Bool,
  max_gap_lcs : Int32,
  out : Array[AlignStep],
) -> Bool {
  let (lm, rm) = (l1 - l0, r1 - r0)
  if lm == 0 && rm == 0 {
    return false
  }
  if lm == 0 || rm == 0 {
    out.push(Gap(l0, l1, r0, r1, false))
    return false
  }
  if lm > max_gap_lcs ||
    rm > max_gap_lcs ||
    lm.to_int64() * rm.to_int64() >
    max_gap_lcs.to_int64() * max_gap_lcs.to_int64() {
    out.push(Gap(l0, l1, r0, r1, true))
    return true
  }
  let cols = rm + 1
  let dp = Array::make((lm + 1) * cols, 0)
  for i = lm - 1; i >= 0; i = i - 1 {
    for j = rm - 1; j >= 0; j = j - 1 {
      dp[i * cols + j] = if eq_of(left[l0 + i], right[r0 + j]) {
        dp[(i + 1) * cols + j + 1] + 1
      } else {
        dp[(i + 1) * cols + j].max(dp[i * cols + j + 1])
      }
    }
  }
  let mut i = 0
  let mut j = 0
  let mut gl = -1
  let mut gr = -1
  while i < lm && j < rm {
    if eq_of(left[l0 + i], right[r0 + j]) {
      if gl >= 0 {
        out.push(Gap(l0 + gl, l0 + i, r0 + gr, r0 + j, false))
        gl = -1
        gr = -1
      }
      out.push(Match(l0 + i, r0 + j))
      i += 1
      j += 1
    } else {
      if gl < 0 {
        gl = i
        gr = j
      }
      if dp[(i + 1) * cols + j] >= dp[i * cols + j + 1] {
        i += 1
      } else {
        j += 1
      }
    }
  }
  if i < lm || j < rm || gl >= 0 {
    out.push(
      Gap(
        l0 + (if gl >= 0 { gl } else { i }),
        l1,
        r0 + (if gr >= 0 { gr } else { j }),
        r1,
        false,
      ),
    )
  }
  false
}

///|
/// Aligns sequences using prefix/suffix trim, unique-content anchoring (hash + exact eq),
/// and bounded LCS on each remaining gap.
fn[T] align_sequences(
  left : Array[T],
  right : Array[T],
  key_of : (T) -> String,
  eq_of : (T, T) -> Bool,
  max_gap_lcs : Int32,
) -> (Array[AlignStep], Bool) {
  let out : Array[AlignStep] = []
  let mut ls = 0
  let mut le = left.length()
  let mut rs = 0
  let mut re = right.length()
  while ls < le && rs < re && eq_of(left[ls], right[rs]) {
    out.push(Match(ls, rs))
    ls += 1
    rs += 1
  }
  let suffix : Array[(Int32, Int32)] = []
  while le > ls && re > rs && eq_of(left[le - 1], right[re - 1]) {
    le -= 1
    re -= 1
    suffix.push((le, re))
  }
  let mut truncated = false
  if ls == le || rs == re {
    if ls < le || rs < re {
      out.push(Gap(ls, le, rs, re, false))
    }
  } else {
    let l_b : Map[String, Array[Int32]] = Map([])
    let r_b : Map[String, Array[Int32]] = Map([])
    for i = ls; i < le; i = i + 1 {
      l_b.get_or_init(key_of(left[i]), () => []).push(i)
    }
    for j = rs; j < re; j = j + 1 {
      r_b.get_or_init(key_of(right[j]), () => []).push(j)
    }
    let raw_anchors : Array[(Int32, Int32)] = []
    for i = ls; i < le; i = i + 1 {
      let k = key_of(left[i])
      guard l_b.get(k) is Some(lb) && r_b.get(k) is Some(rb) else { continue }
      if lb.length() > 64 || rb.length() > 64 {
        continue
      }
      if lb.filter(li => eq_of(left[li], left[i])).length() != 1 {
        continue
      }
      let rm = rb.filter(rj => eq_of(left[i], right[rj]))
      if rm.length() == 1 {
        raw_anchors.push((i, rm[0]))
      }
    }
    let mut pl = ls
    let mut pr = rs
    for (ai, aj) in longest_increasing_pairs(raw_anchors) {
      if bounded_lcs_align(left, pl, ai, right, pr, aj, eq_of, max_gap_lcs, out) {
        truncated = true
      }
      out.push(Match(ai, aj))
      pl = ai + 1
      pr = aj + 1
    }
    if bounded_lcs_align(left, pl, le, right, pr, re, eq_of, max_gap_lcs, out) {
      truncated = true
    }
  }
  for k = suffix.length() - 1; k >= 0; k = k - 1 {
    out.push(Match(suffix[k].0, suffix[k].1))
  }
  (out, truncated)
}
