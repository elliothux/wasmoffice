///|
const MaxUnrefinedRanges : Int32 = 256

///|
pub struct DocxDiffSession {
  diff_id : String
  left_revision : Int32
  right_revision : Int32
  total : Int32
  truncated : Bool
  unrefined_ranges : Array[Json]
  priv items : Array[DocxDiffItem]
  priv item_meta : Map[
    String,
    (DiffAnchor, DiffAnchor, Array[Int32], Array[Int32]),
  ]
  priv right_session : Session?
  priv owns_right : Bool
  priv review_view : String
  priv mut closed : Bool
}

///|
priv struct DiffBuilder {
  budget : DocxDiffBudget
  left_main : String
  right_main : String
  items : Array[DocxDiffItem]
  item_meta : Map[String, (DiffAnchor, DiffAnchor, Array[Int32], Array[Int32])]
  unrefined_ranges : Array[Json]
  mut truncated : Bool
}

///|
fn DiffBuilder::is_saturated(self : DiffBuilder) -> Bool {
  self.items.length() >= self.budget.max_diffs &&
  self.unrefined_ranges.length() >= MaxUnrefinedRanges
}

///|
fn DiffBuilder::push_unrefined(
  self : DiffBuilder,
  story : String,
  part : String,
  reason : String,
  l0 : Int32,
  l1 : Int32,
  r0 : Int32,
  r1 : Int32,
) -> Unit {
  self.truncated = true
  if self.unrefined_ranges.length() < MaxUnrefinedRanges {
    self.unrefined_ranges.push({
      "story": story,
      "part": part,
      "reason": reason,
      "leftStart": l0,
      "leftEnd": l1,
      "rightStart": r0,
      "rightEnd": r1,
    })
  }
}

///|
fn DiffBuilder::emit(
  self : DiffBuilder,
  story : String,
  kind : String,
  summary : String,
  left : DiffAnchor,
  right : DiffAnchor,
  details : Json,
  recalc~ : Bool = false,
  l_rows~ : Array[Int32] = [],
  r_rows~ : Array[Int32] = [],
) -> Unit {
  if self.items.length() >= self.budget.max_diffs {
    self.push_unrefined(
      story,
      left.part,
      "max-diffs",
      left.startUtf16,
      left.endUtf16,
      right.startUtf16,
      right.endUtf16,
    )
    return
  }
  let id = "diff-" + (self.items.length() + 1).to_string()
  let locatable = (left.part == self.left_main && left.paragraph >= 0) ||
    (right.part == self.right_main && right.paragraph >= 0) ||
    !l_rows.is_empty() ||
    !r_rows.is_empty()
  self.item_meta[id] = (left, right, l_rows, r_rows)
  self.items.push({
    id,
    kind,
    summary,
    leftAnchor: Some(left.to_json()),
    rightAnchor: Some(right.to_json()),
    locatable,
    recalcImpact: recalc,
    details: Some(details),
  })
}

///|
fn adjacent_block_anchor(
  blocks : Array[DiffBlock],
  index : Int32,
  fallback_part : String,
) -> DiffAnchor {
  if index < blocks.length() {
    blocks[index].anchor_at(0)
  } else if index > 0 && index - 1 < blocks.length() {
    blocks[index - 1].anchor_at(2)
  } else {
    make_diff_anchor(fallback_part, [0, 0], -1, 0, 0)
  }
}

///|
fn diff_graphemes(text : String) -> (Array[String], Array[Int32]) {
  let bounds = @layout.grapheme_boundaries(text)
  let clusters : Array[String] = []
  for i = 0; i + 1 < bounds.length(); i = i + 1 {
    clusters.push(text[bounds[i]:bounds[i + 1]].to_owned())
  }
  (clusters, bounds)
}

///|
fn diff_fmt_changes(left : DiffFmt, right : DiffFmt) -> Array[Json] {
  let changes : Array[Json] = []
  for i = 0; i < left.fields.length() && i < right.fields.length(); i = i + 1 {
    let (prop, lv) = left.fields[i]
    let (_, rv) = right.fields[i]
    if lv != rv {
      changes.push({ "property": prop, "left": lv, "right": rv })
    }
  }
  changes
}

///|
fn run_fmt_at(spans : Array[DiffRunSpan], utf16_offset : Int32) -> DiffFmt {
  for span in spans {
    if utf16_offset >= span.startUtf16 && utf16_offset < span.endUtf16 {
      return span.fmt
    }
  }
  empty_diff_fmt()
}

///|
fn summarize_diff_text(text : String) -> String {
  let clean = text.replace_all(old="\n", new=" ").replace_all(old="\t", new=" ")
  if clean.length() <= 48 {
    return clean
  }
  let mut cut = 0
  for b in @layout.grapheme_boundaries(clean) {
    if b <= 45 {
      cut = b
    } else {
      break
    }
  }
  clean[:cut].to_owned() + "..."
}

///|
fn DiffBuilder::refine_format_on_matches(
  self : DiffBuilder,
  story : String,
  lp : DiffParagraph,
  rp : DiffParagraph,
  matched : Array[(Int32, Int32)],
  lb : Array[Int32],
  rb : Array[Int32],
  recalc : Bool,
) -> Unit {
  if lp.pfmt.key != rp.pfmt.key {
    let pchanges = diff_fmt_changes(lp.pfmt, rp.pfmt)
    self.emit(
      story,
      "format",
      "Paragraph formatting changed",
      make_diff_anchor(lp.part, lp.path, lp.node_id, 0, lp.text.length()),
      make_diff_anchor(rp.part, rp.path, rp.node_id, 0, rp.text.length()),
      { "story": story, "scope": "paragraph", "changes": Json::array(pchanges) },
      recalc~,
    )
  }
  let mut key = ""
  let mut al0 : Int32 = -1
  let mut al1 : Int32 = -1
  let mut ar0 : Int32 = -1
  let mut ar1 : Int32 = -1
  let mut changes : Array[Json] = []
  fn flush() -> Unit {
    if al0 >= 0 && !changes.is_empty() {
      self.emit(
        story,
        "format",
        "Run formatting changed",
        make_diff_anchor(lp.part, lp.path, lp.node_id, al0, al1),
        make_diff_anchor(rp.part, rp.path, rp.node_id, ar0, ar1),
        { "story": story, "scope": "run", "changes": Json::array(changes) },
        recalc~,
      )
      al0 = -1
      key = ""
      changes = []
    }
  }
  for (li, ri) in matched {
    if self.is_saturated() {
      break
    }
    let (l0, l1, r0, r1) = (lb[li], lb[li + 1], rb[ri], rb[ri + 1])
    let (lf, rf) = (run_fmt_at(lp.spans, l0), run_fmt_at(rp.spans, r0))
    if lf.key == rf.key {
      flush()
      continue
    }
    let next_key = lf.key + "->" + rf.key
    if al0 >= 0 && key == next_key && al1 == l0 && ar1 == r0 {
      al1 = l1
      ar1 = r1
    } else {
      flush()
      key = next_key
      al0 = l0
      al1 = l1
      ar0 = r0
      ar1 = r1
      changes = diff_fmt_changes(lf, rf)
    }
  }
  flush()
}

///|
fn DiffBuilder::refine_paragraph_pair(
  self : DiffBuilder,
  story : String,
  lp : DiffParagraph,
  rp : DiffParagraph,
) -> Unit {
  if lp.canonical == rp.canonical || self.is_saturated() {
    return
  }
  let recalc = lp.has_formula || rp.has_formula
  let (lg, lb) = diff_graphemes(lp.text)
  let (rg, rb) = diff_graphemes(rp.text)
  if lp.text == rp.text {
    self.refine_format_on_matches(
      story,
      lp,
      rp,
      Array::makei(lg.length(), i => (i, i)),
      lb,
      rb,
      recalc,
    )
  } else {
    let (raw_steps, gap_trunc) = align_sequences(
      lg,
      rg,
      s => s,
      (a, b) => a == b,
      self.budget.max_gap_lcs,
    )
    let steps = coalesce_tiny_text_gaps(raw_steps, lg, rg)
    let matched : Array[(Int32, Int32)] = []
    for step in steps {
      if self.is_saturated() {
        break
      }
      match step {
        Match(li, ri) => matched.push((li, ri))
        Gap(gl0, gl1, gr0, gr1, unrefined) => {
          let (l0, l1, r0, r1) = (lb[gl0], lb[gl1], rb[gr0], rb[gr1])
          let l_txt = lp.text[l0:l1].to_owned()
          let r_txt = rp.text[r0:r1].to_owned()
          let (kind, msg, details) : (String, String, Json) = if unrefined {
            self.push_unrefined(story, lp.part, "max-gap-lcs", l0, l1, r0, r1)
            (
              "replace",
              "Unrefined text change",
              {
                "story": story,
                "leftText": l_txt,
                "rightText": r_txt,
                "unrefined": true,
              },
            )
          } else if gl0 == gl1 {
            (
              "insert",
              "Inserted \"\{summarize_diff_text(r_txt)}\"",
              { "story": story, "rightText": r_txt },
            )
          } else if gr0 == gr1 {
            (
              "delete",
              "Deleted \"\{summarize_diff_text(l_txt)}\"",
              { "story": story, "leftText": l_txt },
            )
          } else {
            (
              "replace",
              "Replaced \"\{summarize_diff_text(l_txt)}\" with \"\{summarize_diff_text(r_txt)}\"",
              { "story": story, "leftText": l_txt, "rightText": r_txt },
            )
          }
          self.emit(
            story,
            kind,
            msg,
            make_diff_anchor(lp.part, lp.path, lp.node_id, l0, l1),
            make_diff_anchor(rp.part, rp.path, rp.node_id, r0, r1),
            details,
            recalc~,
          )
        }
      }
    }
    if gap_trunc {
      self.truncated = true
    }
    self.refine_format_on_matches(story, lp, rp, matched, lb, rb, recalc)
  }
  if lp.drawings != rp.drawings && !self.is_saturated() {
    self.emit(
      story,
      "block",
      "Embedded drawing or picture changed",
      make_diff_anchor(lp.part, lp.path, lp.node_id, 0, lp.text.length()),
      make_diff_anchor(rp.part, rp.path, rp.node_id, 0, rp.text.length()),
      {
        "story": story,
        "leftDrawings": ToJson::to_json(lp.drawings),
        "rightDrawings": ToJson::to_json(rp.drawings),
      },
      recalc~,
    )
  }
}

///|
fn cell_plain_text(cell : DiffTableCell) -> String {
  cell.blocks
  .filter_map(b => {
    match b {
      Para(p) => Some(p.text)
      Tbl(_) => None
    }
  })
  .join("\n")
}

///|
fn row_grid_json(row : DiffTableRow) -> Json {
  Json::array(
    row.cells.map(c => {
      (
        { "col": c.col_index, "gridSpan": c.grid_span, "vMerge": c.v_merge } :
        Json)
    }),
  )
}

///|
fn DiffBuilder::refine_table_row_pair(
  self : DiffBuilder,
  story : String,
  lr : DiffTableRow,
  rr : DiffTableRow,
) -> Unit {
  if lr.canonical == rr.canonical || self.is_saturated() {
    return
  }
  let recalc = lr.has_formula || rr.has_formula
  let (lg, rg) = (row_grid_json(lr), row_grid_json(rr))
  if lr.grid_before != rr.grid_before || lg != rg {
    self.emit(
      story,
      "table-merge",
      "Table row \{lr.row_index} grid or merge structure changed",
      lr.anchor,
      rr.anchor,
      { "story": story, "row": lr.row_index, "leftGrid": lg, "rightGrid": rg },
      recalc~,
      l_rows=lr.para_ids,
      r_rows=rr.para_ids,
    )
  }
  let r_by_col : Map[Int32, DiffTableCell] = Map([])
  for rc in rr.cells {
    r_by_col[rc.col_index] = rc
  }
  for lc in lr.cells {
    if self.is_saturated() {
      break
    }
    guard r_by_col.get(lc.col_index) is Some(rc) else { continue }
    if lc.canonical == rc.canonical {
      continue
    }
    let (lt, rt) = (cell_plain_text(lc), cell_plain_text(rc))
    let content_changed = lt != rt
    let merge_changed = lc.grid_span != rc.grid_span || lc.v_merge != rc.v_merge
    let format_changed = !content_changed && !merge_changed
    if content_changed ||
      format_changed ||
      lc.blocks.length() != rc.blocks.length() {
      let msg = if content_changed {
        "Table cell (\{lr.row_index}, \{lc.col_index}) text changed"
      } else {
        "Table cell (\{lr.row_index}, \{lc.col_index}) formatting changed"
      }
      self.emit(
        story,
        "table-cell",
        msg,
        { ..lc.anchor, endUtf16: lt.length(), },
        { ..rc.anchor, endUtf16: rt.length(), },
        {
          "story": story,
          "row": lr.row_index,
          "col": lc.col_index,
          "contentChanged": content_changed,
          "formatChanged": format_changed,
          "leftText": lt,
          "rightText": rt,
        },
        recalc=recalc || lc.has_formula || rc.has_formula,
        l_rows=lc.para_ids,
        r_rows=rc.para_ids,
      )
    }
  }
}

///|
fn DiffBuilder::refine_table_pair(
  self : DiffBuilder,
  story : String,
  lt : DiffTable,
  rt : DiffTable,
) -> Unit {
  if lt.canonical == rt.canonical || self.is_saturated() {
    return
  }
  let (steps, gap_trunc) = align_sequences(
    lt.rows,
    rt.rows,
    r => r.hash,
    (a, b) => a.canonical == b.canonical,
    self.budget.max_gap_lcs,
  )
  if gap_trunc {
    self.truncated = true
  }
  for step in steps {
    if self.is_saturated() {
      break
    }
    match step {
      Match(li, ri) =>
        if lt.rows[li].has_unrefined_media || rt.rows[ri].has_unrefined_media {
          self.push_unrefined(
            story,
            lt.part,
            "unrefined-media",
            li,
            li + 1,
            ri,
            ri + 1,
          )
        }
      Gap(gl0, gl1, gr0, gr1, unrefined) =>
        if unrefined {
          self.push_unrefined(story, lt.part, "max-gap-lcs", gl0, gl1, gr0, gr1)
          self.emit(
            story,
            "block",
            "Unrefined table rows changed",
            lt.anchor,
            rt.anchor,
            {
              "story": story,
              "leftRows": gl1 - gl0,
              "rightRows": gr1 - gr0,
              "unrefined": true,
            },
            recalc=lt.has_formula || rt.has_formula,
            l_rows=lt.para_ids,
            r_rows=rt.para_ids,
          )
        } else {
          let (lu, ru) = (gl1 - gl0, gr1 - gr0)
          let paired = lu.min(ru)
          for k = 0; k < paired; k = k + 1 {
            self.refine_table_row_pair(
              story,
              lt.rows[gl0 + k],
              rt.rows[gr0 + k],
            )
          }
          for k = paired; k < lu; k = k + 1 {
            let lr = lt.rows[gl0 + k]
            let ra = if gr1 < rt.rows.length() {
              rt.rows[gr1].anchor
            } else {
              rt.anchor
            }
            self.emit(
              story,
              "table-row-delete",
              "Table row \{lr.row_index} deleted",
              lr.anchor,
              ra,
              {
                "story": story,
                "rowIndex": lr.row_index,
                "cellCount": lr.cells.length(),
              },
              recalc=lr.has_formula,
              l_rows=lr.para_ids,
            )
          }
          for k = paired; k < ru; k = k + 1 {
            let rr = rt.rows[gr0 + k]
            let la = if gl1 < lt.rows.length() {
              lt.rows[gl1].anchor
            } else {
              lt.anchor
            }
            self.emit(
              story,
              "table-row-insert",
              "Table row \{rr.row_index} inserted",
              la,
              rr.anchor,
              {
                "story": story,
                "rowIndex": rr.row_index,
                "cellCount": rr.cells.length(),
              },
              recalc=rr.has_formula,
              r_rows=rr.para_ids,
            )
          }
        }
    }
  }
}

///|
fn block_summary(verb : String, block : DiffBlock) -> String {
  match block {
    Para(p) => "\{verb} paragraph \"\{summarize_diff_text(p.text)}\""
    Tbl(t) => "\{verb} table (\{t.rows.length()} rows)"
  }
}

///|
fn DiffBuilder::compare_story(
  self : DiffBuilder,
  story : String,
  left_part : String,
  right_part : String,
  left_raw : Array[DiffBlock],
  right_raw : Array[DiffBlock],
) -> Unit {
  let l_cap = left_raw.length().min(self.budget.max_blocks)
  let r_cap = right_raw.length().min(self.budget.max_blocks)
  let left = if l_cap < left_raw.length() {
    left_raw[:l_cap].to_owned()
  } else {
    left_raw
  }
  let right = if r_cap < right_raw.length() {
    right_raw[:r_cap].to_owned()
  } else {
    right_raw
  }
  let (steps, gap_trunc) = align_sequences(
    left,
    right,
    b => b.key_pair().0,
    DiffBlock::eq,
    self.budget.max_gap_lcs,
  )
  if gap_trunc {
    self.truncated = true
  }
  for step in steps {
    if self.is_saturated() {
      break
    }
    match step {
      Match(li, ri) =>
        if left[li].has_unrefined_media() || right[ri].has_unrefined_media() {
          self.push_unrefined(
            story,
            left_part,
            "unrefined-media",
            li,
            li + 1,
            ri,
            ri + 1,
          )
        }
      Gap(gl0, gl1, gr0, gr1, unrefined) =>
        if unrefined {
          self.push_unrefined(
            story, left_part, "max-gap-lcs", gl0, gl1, gr0, gr1,
          )
          self.emit(
            story,
            "block",
            "Unrefined block range changed (\{gl1 - gl0} -> \{gr1 - gr0} blocks)",
            adjacent_block_anchor(left, gl0, left_part),
            adjacent_block_anchor(right, gr0, right_part),
            {
              "story": story,
              "leftCount": gl1 - gl0,
              "rightCount": gr1 - gr0,
              "unrefined": true,
            },
          )
        } else {
          let (lu, ru) = (gl1 - gl0, gr1 - gr0)
          let paired = lu.min(ru)
          fn emit_del(lb : DiffBlock, ra : DiffAnchor) -> Unit {
            let (p, f) = lb.meta()
            self.emit(
              story,
              "delete",
              block_summary("Deleted", lb),
              lb.anchor_at(1),
              ra,
              { "story": story },
              recalc=f,
              l_rows=p,
            )
          }
          fn emit_ins(la : DiffAnchor, rb : DiffBlock) -> Unit {
            let (p, f) = rb.meta()
            self.emit(
              story,
              "insert",
              block_summary("Inserted", rb),
              la,
              rb.anchor_at(1),
              { "story": story },
              recalc=f,
              r_rows=p,
            )
          }
          for k = 0; k < paired; k = k + 1 {
            if self.is_saturated() {
              break
            }
            let (lb, rb) = (left[gl0 + k], right[gr0 + k])
            match (lb, rb) {
              (Para(lp), Para(rp)) => self.refine_paragraph_pair(story, lp, rp)
              (Tbl(lt), Tbl(rt)) => self.refine_table_pair(story, lt, rt)
              _ => {
                emit_del(lb, rb.anchor_at(0))
                emit_ins(lb.anchor_at(2), rb)
              }
            }
          }
          for k = paired; k < lu && !self.is_saturated(); k = k + 1 {
            emit_del(
              left[gl0 + k],
              adjacent_block_anchor(right, gr1, right_part),
            )
          }
          for k = paired; k < ru && !self.is_saturated(); k = k + 1 {
            emit_ins(
              adjacent_block_anchor(left, gl1, left_part),
              right[gr0 + k],
            )
          }
        }
    }
  }
  if l_cap < left_raw.length() || r_cap < right_raw.length() {
    self.push_unrefined(
      story,
      left_part,
      "max-blocks",
      l_cap,
      left_raw.length(),
      r_cap,
      right_raw.length(),
    )
    self.emit(
      story,
      "block",
      "Comparison truncated beyond max_blocks budget",
      adjacent_block_anchor(left, l_cap, left_part),
      adjacent_block_anchor(right, r_cap, right_part),
      {
        "story": story,
        "reason": "max-blocks",
        "leftRemaining": left_raw.length() - l_cap,
        "rightRemaining": right_raw.length() - r_cap,
      },
    )
  }
}

///|
/// Compares two open DOCX sessions without mutating revision, history, selection, or saved bytes.
pub fn Session::compare_docx_session(
  self : Session,
  right_session : Session,
  review_view~ : String = "final",
  diff_budget~ : DocxDiffBudget = DocxDiffBudget::default(),
  diff_id~ : String = "diff-1",
  owns_right~ : Bool = false,
) -> DocxDiffSession raise @failure.Failure {
  ignore(self.document())
  ignore(right_session.document())
  diff_budget.validate()
  let mode = diff_review_mode(review_view)
  let left_stories = collect_diff_stories(self, mode)
  let right_stories = collect_diff_stories(right_session, mode)
  let right_map : Map[String, DiffStory] = Map([])
  for s in right_stories {
    right_map[s.key] = s
  }
  let builder : DiffBuilder = {
    budget: diff_budget,
    left_main: self.main,
    right_main: right_session.main,
    items: [],
    item_meta: Map([]),
    unrefined_ranges: [],
    truncated: false,
  }
  let seen : Set[String] = Set([])
  for ls in left_stories {
    seen.insert(ls.key)
    match right_map.get(ls.key) {
      Some(rs) =>
        builder.compare_story(ls.key, ls.part, rs.part, ls.blocks, rs.blocks)
      None =>
        builder.compare_story(ls.key, ls.part, right_session.main, ls.blocks, [])
    }
  }
  for rs in right_stories {
    if !seen.contains(rs.key) {
      builder.compare_story(rs.key, self.main, rs.part, [], rs.blocks)
    }
  }
  {
    diff_id,
    left_revision: self.revision,
    right_revision: right_session.revision,
    total: builder.items.length(),
    truncated: builder.truncated,
    unrefined_ranges: builder.unrefined_ranges,
    items: builder.items,
    item_meta: builder.item_meta,
    right_session: Some(right_session),
    owns_right,
    review_view,
    closed: false,
  }
}

///|
/// Opens `right_bytes` read-only and compares it against `self` without mutating `self`.
pub fn Session::compare_docx(
  self : Session,
  right_bytes : Bytes,
  budget : @archive.Budget,
  review_view~ : String = "final",
  diff_budget~ : DocxDiffBudget = DocxDiffBudget::default(),
  diff_id~ : String = "diff-1",
) -> DocxDiffSession raise @failure.Failure {
  ignore(self.document())
  let right_session = Session::open(right_bytes, budget)
  errdefer right_session.close()
  self.compare_docx_session(
    right_session,
    review_view~,
    diff_budget~,
    diff_id~,
    owns_right=true,
  )
}

///|
/// Returns a paginated slice of diff items matching `@common.DiffPageResult`.
pub fn DocxDiffSession::page(
  self : DocxDiffSession,
  offset : Int32,
  limit : Int32,
) -> Json raise @failure.Failure {
  guard !self.closed else {
    @failure.reject("closed-session", "Diff session is closed")
  }
  guard offset >= 0 else {
    @failure.reject(
      "invalid-operation", "Diff page offset must be non-negative",
    )
  }
  guard limit >= 1 && limit <= 500 else {
    @failure.reject(
      "invalid-operation", "Diff page limit must be between 1 and 500",
    )
  }
  let end = (offset + limit).min(self.total)
  let slice : Array[Json] = []
  for i = offset; i < end; i = i + 1 {
    slice.push(ToJson::to_json(self.items[i]))
  }
  {
    "diffId": self.diff_id,
    "total": self.total,
    "offset": offset,
    "limit": limit,
    "truncated": self.truncated,
    "unrefinedRanges": Json::array(self.unrefined_ranges),
    "leftRevision": self.left_revision,
    "rightRevision": self.right_revision,
    "items": Json::array(slice),
  }
}

///|
fn resolve_anchor_rects(
  layout : @layout.Layout,
  anchor : DiffAnchor?,
  row_paras : Array[Int32],
) -> (Int32?, Array[Json]) {
  fn rect_json(r : @layout.SelectionRect) -> Json {
    {
      "page": r.page,
      "line": r.line,
      "x": r.x,
      "y": r.y,
      "width": r.width,
      "height": r.height,
    }
  }
  if !row_paras.is_empty() {
    let rects = row_revision_rects(Set::from_array(row_paras), layout) catch {
      _ => []
    }
    if !rects.is_empty() {
      return (Some(rects[0].page), rects.map(rect_json))
    }
  }
  guard anchor is Some(a) && a.paragraph >= 0 else { return (None, []) }
  let mut low : Int32 = -1
  let mut high : Int32? = None
  for page in layout.pages {
    for line in page.lines {
      if line.paragraph != a.paragraph || line.repeated {
        continue
      }
      for caret in line.carets {
        if caret.offset <= a.startUtf16 {
          low = low.max(caret.offset)
        }
        if caret.offset >= a.endUtf16 {
          high = Some(high.unwrap_or(caret.offset).min(caret.offset))
        }
      }
    }
  }
  guard low >= 0 else { return (None, []) }
  let rects = revision_selection_rects(
    layout,
    a.paragraph,
    low,
    high.unwrap_or(low).max(low),
  ) catch {
    _ => []
  }
  if rects.is_empty() {
    (None, [])
  } else {
    (Some(rects[0].page), rects.map(rect_json))
  }
}

///|
/// Resolves left and right layout geometry for one diff item without mutating either session.
pub fn DocxDiffSession::diff_geometry(
  self : DocxDiffSession,
  item_id : String,
  left_session : Session,
  left_layout : @layout.Layout,
  probe : @layout.TextProbe,
  profile : Map[String, String],
) -> Json raise @failure.Failure {
  guard !self.closed else {
    @failure.reject("closed-session", "Diff session is closed")
  }
  guard self.left_revision == left_session.revision else {
    @failure.reject(
      "stale-diff", "Document changed since diff was created; compare again",
    )
  }
  guard self.item_meta.get(item_id) is Some((la, ra, lr, rr)) else {
    @failure.reject("invalid-operation", "Unknown diff item id: " + item_id)
  }
  ignore(left_session.document())
  let (left_page, left_rects) = resolve_anchor_rects(left_layout, Some(la), lr)
  let mut right_page : Int32? = None
  let mut right_rects : Array[Json] = []
  if (ra.paragraph >= 0 || !rr.is_empty()) &&
    self.right_session is Some(rs) &&
    !rs.closed {
    let mode = diff_review_mode(self.review_view) catch { _ => "noMarkup" }
    let forked = probe.fork_render_resources()
    defer forked.close()
    let pair : (Int32?, Array[Json]) = try {
      let rflow = { ..rs, review_mode: mode, }.flow_from(
        rs.document(),
        review=true,
      )
      let images = @layout.Images::new()
      prepare_render_image_headers(rs, rflow, images, [])
      resolve_anchor_rects(
        @layout.paginate(
          forked,
          rflow,
          profile,
          images,
          source_versions=false,
          share_geometry=true,
        ),
        Some(ra),
        rr,
      )
    } catch {
      _ => (None, [])
    }
    right_page = pair.0
    right_rects = pair.1
  }
  {
    "itemId": item_id,
    "leftPage": left_page.map(p => Json(p)).unwrap_or(Json::null()),
    "leftRects": Json::array(left_rects),
    "rightPage": right_page.map(p => Json(p)).unwrap_or(Json::null()),
    "rightRects": Json::array(right_rects),
    "locatable": !left_rects.is_empty() || !right_rects.is_empty(),
  }
}

///|
/// Releases any right-side session owned by this diff session.
pub fn DocxDiffSession::close(self : DocxDiffSession) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  if self.owns_right && self.right_session is Some(rs) {
    rs.close()
  }
  self.items.clear()
  self.item_meta.clear()
  self.unrefined_ranges.clear()
}
