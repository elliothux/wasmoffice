///|
fn[T] tpl_fail(
  err : @failure.Failure,
  part : String,
  path : Array[Int32],
  span : @template.TemplateSpan,
) -> T raise @failure.Failure {
  match err {
    @failure.Failure(code~, message~, ..) =>
      tpl_reject(code, message, part, path, span.startUtf16, span.endUtf16)
  }
}

///|
fn TplCompileCtx::check_numbering(
  self : TplCompileCtx,
  p_id : Int32,
  control_only : Bool,
  in_each : Bool,
  span : @template.TemplateSpan,
) -> Unit raise @failure.Failure {
  guard self.tree
    .child(p_id, "pPr")
    .bind(p => self.tree.child(p, "numPr"))
    .bind(np => self.tree.child(np, "numId"))
    is Some(nid) else {
    return
  }
  let raw = self.tree.nodes[nid].attribute("val", uri=word_uri).unwrap_or("0")
  let num_id = @string.parse_int(raw.trim(), radix=10) catch { _ => 0 }
  if num_id <= 0 {
    return
  }
  let path = tpl_node_path(self.tree, self.child_index, p_id)
  if control_only {
    tpl_reject(
      "unsupported-template",
      "Unpreservable numbering on control paragraph",
      self.part,
      path,
      span.startUtf16,
      span.endUtf16,
    )
  }
  if !in_each {
    return
  }
  if !self.numbering_loaded.val {
    self.numbering_loaded.val = true
    let kind = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/numbering"
    if self.session
      .relationships()
      .iter()
      .find_first(r => {
        r.owner == self.session.main && !r.external && r.kind == kind
      })
      is Some(rel) {
      self.has_numbering_part.val = true
      let nt = WordTree::new(self.session.part_xml(rel.target))
      for id in nt.children[0] {
        let n = nt.nodes[id]
        if n.uri == word_uri && n.name == "num" {
          let v = n.attribute("numId", uri=word_uri).unwrap_or("-1")
          let p = @string.parse_int(v.trim(), radix=10) catch { _ => -1 }
          if p > 0 {
            let bad = nt.children[id].any(c => {
              let cn = nt.nodes[c]
              cn.uri == word_uri &&
              (cn.name == "lvlOverride" || cn.name == "startOverride")
            })
            self.numbering_valid[p] = !bad
          }
        }
      }
    }
  }
  if !self.has_numbering_part.val ||
    self.numbering_valid.get(num_id) != Some(true) {
    tpl_reject(
      "unsupported-template",
      "Unpreservable numbering inside #each loop",
      self.part,
      path,
      span.startUtf16,
      span.endUtf16,
    )
  }
}

///|
fn tpl_parse_image_tag(text : String) -> (String, @template.TemplateSpan)? {
  let trimmed = text.trim().to_owned()
  if !trimmed.has_prefix("{{") || !trimmed.has_suffix("}}") {
    return None
  }
  let tokens = @template.parse_tokens(trimmed) catch { _ => return None }
  match tokens {
    [Image(name, span)] => Some((name, span))
    _ => None
  }
}

///|
fn TplCompileCtx::inspect_drawing_placeholder(
  self : TplCompileCtx,
  drawing_id : Int32,
) -> TplDrawingPatch? raise @failure.Failure {
  let path = tpl_node_path(self.tree, self.child_index, drawing_id)
  let rel_uri = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
  let mut image_name : String? = None
  let mut span : @template.TemplateSpan = { startUtf16: 0, endUtf16: 0, }
  let edits : Array[(Int32, Int32, Int32)] = []
  let mut box_cx = 0L
  let mut box_cy = 0L
  let mut has_embed = false
  for id in self.tree.descendants(drawing_id) {
    let node = self.tree.nodes[id]
    if node.name == "docPr" {
      let parsed = @string.parse_int(
        node.attribute("id").unwrap_or("0").trim(),
        radix=10,
      ) catch {
        _ => 0
      }
      if parsed > self.max_doc_pr_id {
        self.max_doc_pr_id = parsed
      }
      for a in node.attributes {
        if a.uri.is_empty() &&
          ["descr", "title", "name"].contains(a.name) &&
          a.value.contains("{{") {
          match tpl_parse_image_tag(a.value) {
            Some((name, sp)) => {
              image_name = Some(name)
              span = sp
              edits.push((a.start, a.end, 0))
            }
            None if a.name != "name" =>
              tpl_reject(
                "invalid-template",
                "Invalid image placeholder attribute",
                self.part,
                path,
                0,
                a.value.length(),
              )
            None => ()
          }
        }
      }
    } else if node.name == "extent" || node.name == "ext" {
      let ca = node.attributes
        .iter()
        .find_first(a => a.uri.is_empty() && a.name == "cx")
      let ya = node.attributes
        .iter()
        .find_first(a => a.uri.is_empty() && a.name == "cy")
      if ca is Some(c) && ya is Some(y) {
        let cv = @string.parse_int64(c.value.trim(), radix=10) catch { _ => 0L }
        let yv = @string.parse_int64(y.value.trim(), radix=10) catch { _ => 0L }
        if cv > 0L && yv > 0L {
          if box_cx == 0L {
            box_cx = cv
            box_cy = yv
          }
          edits.push((c.start, c.end, 1))
          edits.push((y.start, y.end, 2))
        }
      }
    } else if node.name == "blip" {
      if node.attributes
        .iter()
        .find_first(a => a.uri == rel_uri && a.name == "embed")
        is Some(a) {
        has_embed = true
        edits.push((a.start, a.end, 3))
      }
    }
  }
  guard image_name is Some(name) else { return None }
  guard box_cx > 0L && box_cy > 0L && has_embed else {
    tpl_reject(
      "invalid-image",
      "Placeholder image missing extent or blip embed",
      self.part,
      path,
      span.startUtf16,
      span.endUtf16,
    )
  }
  self.schema_tokens.push(@template.TemplateToken::Image(name, span))
  self.has_changes = true
  let d = self.tree.nodes[drawing_id]
  Some({
    start: d.start,
    end: d.end,
    image_name: name,
    span,
    path,
    box_cx,
    box_cy,
    edits,
  })
}

///|
priv enum InlFrame {
  InlIf(
    @template.TemplateExpr,
    Array[TplInlineItem],
    Array[TplInlineItem],
    Bool,
    @template.TemplateSpan,
  )
  InlEach(Array[String], Array[TplInlineItem], @template.TemplateSpan)
}

///|
fn push_inl(
  stack : Array[InlFrame],
  root : Array[TplInlineItem],
  item : TplInlineItem,
) -> Unit {
  if stack.is_empty() {
    root.push(item)
    return
  }
  match stack[stack.length() - 1] {
    InlIf(_, th, el, in_else, _) =>
      if in_else {
        el.push(item)
      } else {
        th.push(item)
      }
    InlEach(_, body, _) => body.push(item)
  }
}

///|
fn TplCompileCtx::compile_inline_items(
  self : TplCompileCtx,
  full_text : String,
  segs : Array[TplSeg],
  tokens : Array[@template.TemplateToken],
  path : Array[Int32],
  base_depth : Int32,
) -> (Array[TplInlineItem], Bool, Bool) raise @failure.Failure {
  let root : Array[TplInlineItem] = []
  let stack : Array[InlFrame] = []
  let mut has_ctrl = false
  let mut has_img = false
  for tok in tokens {
    let sp = tpl_token_span(tok)
    match tok {
      Text(text, span) =>
        if text.length() == span.endUtf16 - span.startUtf16 &&
          full_text[span.startUtf16:span.endUtf16].to_owned() == text {
          push_inl(stack, root, InlineSlice(span.startUtf16, span.endUtf16))
        } else {
          push_inl(
            stack,
            root,
            InlineEscaped(text, span, tpl_first_seg_for(segs, span.startUtf16)),
          )
        }
      Value(vp, fmt, span) =>
        push_inl(
          stack,
          root,
          InlineValue(vp, fmt, span, tpl_first_seg_for(segs, span.startUtf16)),
        )
      Image(name, span) => {
        has_img = true
        push_inl(
          stack,
          root,
          InlineImage(name, span, tpl_first_seg_for(segs, span.startUtf16)),
        )
      }
      IfOpen(expr, _) => {
        has_ctrl = true
        if base_depth + stack.length() + 1 > self.limits.maxDepth {
          tpl_reject(
            "limit-exceeded",
            "Max depth exceeded",
            self.part,
            path,
            sp.startUtf16,
            sp.endUtf16,
          )
        }
        stack.push(InlIf(expr, [], [], false, sp))
      }
      Else(_) => {
        has_ctrl = true
        let top = stack.length() - 1
        match stack.get(top) {
          Some(InlIf(expr, th, el, false, os)) =>
            stack[top] = InlIf(expr, th, el, true, os)
          _ =>
            tpl_reject(
              "invalid-template",
              "Unexpected {{else}}",
              self.part,
              path,
              sp.startUtf16,
              sp.endUtf16,
            )
        }
      }
      IfClose(_) => {
        has_ctrl = true
        match stack.pop() {
          Some(InlIf(expr, th, el, _, os)) =>
            push_inl(stack, root, InlineIf(expr, th, el, os))
          _ =>
            tpl_reject(
              "invalid-template",
              "Unmatched {{/if}}",
              self.part,
              path,
              sp.startUtf16,
              sp.endUtf16,
            )
        }
      }
      EachOpen(ep, _) => {
        has_ctrl = true
        if base_depth + stack.length() + 1 > self.limits.maxDepth {
          tpl_reject(
            "limit-exceeded",
            "Max depth exceeded",
            self.part,
            path,
            sp.startUtf16,
            sp.endUtf16,
          )
        }
        stack.push(InlEach(ep, [], sp))
      }
      EachClose(_) => {
        has_ctrl = true
        match stack.pop() {
          Some(InlEach(ep, body, os)) =>
            push_inl(stack, root, InlineEach(ep, body, os))
          _ =>
            tpl_reject(
              "invalid-template",
              "Unmatched {{/each}}",
              self.part,
              path,
              sp.startUtf16,
              sp.endUtf16,
            )
        }
      }
    }
  }
  guard stack.is_empty() else {
    let s = match stack[stack.length() - 1] {
      InlIf(_, _, _, _, s) | InlEach(_, _, s) => s
    }
    tpl_reject(
      "invalid-template",
      "Unclosed inline control block",
      self.part,
      path,
      s.startUtf16,
      s.endUtf16,
    )
  }
  (root, has_ctrl, has_img)
}

///|
fn TplCompileCtx::compile_paragraph_block(
  self : TplCompileCtx,
  p_id : Int32,
  kn : @xml.Node,
  source : String,
  stack : Array[TplOpenFrame],
  root : Array[TplBlock],
  base_depth : Int32,
) -> TplBlock? raise @failure.Failure {
  let p_path = tpl_node_path(self.tree, self.child_index, p_id)
  let (segs, field_m, prot_m, drawing_patches, sub_patches) = self.collect_paragraph_segs(
    p_id, source,
  )
  let buf = StringBuilder()
  for seg in segs {
    buf.write_string(seg.text)
  }
  let full_text = buf.to_string()
  let has_syntax = @template.has_template_syntax(full_text)
  if !has_syntax && drawing_patches.is_empty() && sub_patches.is_empty() {
    return Some(RawSlice(kn.start, kn.end))
  }
  let p_open = if kn.empty {
    ""
  } else {
    source[kn.start:kn.opening_end].to_owned()
  }
  let p_close = if kn.empty {
    ""
  } else {
    source[kn.closing_start:kn.end].to_owned()
  }
  if !has_syntax {
    self.has_changes = true
    return Some(
      Paragraph({
        path: p_path,
        start: kn.start,
        end: kn.end,
        p_open,
        ppr_xml: "",
        p_close,
        segs,
        items: [],
        rebuild_runs: false,
        drawing_patches,
        sub_patches,
      }),
    )
  }
  let tokens = @template.parse_tokens(full_text, limits=self.limits) catch {
    err =>
      tpl_fail(err, self.part, p_path, {
        startUtf16: 0,
        endUtf16: full_text.length(),
      })
  }
  for tok in tokens {
    if !(tok is Text(_, _)) {
      tpl_check_span_guards(
        self.part,
        p_path,
        segs,
        field_m,
        prot_m,
        tpl_token_span(tok),
      )
    }
  }
  if tpl_single_control_token(tokens) is Some(ctrl) {
    let sp = tpl_token_span(ctrl)
    if tpl_has_non_text_structure(self.tree, p_id) ||
      !drawing_patches.is_empty() ||
      !sub_patches.is_empty() {
      tpl_reject(
        "unsupported-template",
        "Control-only paragraph has non-text structure",
        self.part,
        p_path,
        sp.startUtf16,
        sp.endUtf16,
      )
    }
    self.check_numbering(p_id, true, false, sp)
    self.handle_control_token(ctrl, stack, root, p_path, base_depth)
    return None
  }
  if self.each_depth > 0 || tokens.any(t => t is EachOpen(_, _)) {
    self.check_numbering(p_id, false, true, {
      startUtf16: 0,
      endUtf16: full_text.length(),
    })
  }
  for tok in tokens {
    if !(tok is Text(_, _)) {
      self.schema_tokens.push(tok)
    }
  }
  let (items, has_ctrl, has_img) = self.compile_inline_items(
    full_text,
    segs,
    tokens,
    p_path,
    base_depth + stack.length(),
  )
  let rebuild_runs = has_ctrl || has_img
  if rebuild_runs && (!drawing_patches.is_empty() || !sub_patches.is_empty()) {
    tpl_reject(
      "unsupported-template",
      "Inline control/image conflicts with drawing placeholder",
      self.part,
      p_path,
      0,
      full_text.length(),
    )
  }
  self.has_changes = true
  let ppr_xml = self.tree
    .child(p_id, "pPr")
    .map(id => {
      source[self.tree.nodes[id].start:self.tree.nodes[id].end].to_owned()
    })
    .unwrap_or("")
  Some(
    Paragraph({
      path: p_path,
      start: kn.start,
      end: kn.end,
      p_open,
      ppr_xml,
      p_close,
      segs,
      items,
      rebuild_runs,
      drawing_patches,
      sub_patches,
    }),
  )
}

///|
fn TplCompileCtx::row_control_token(
  self : TplCompileCtx,
  row_id : Int32,
  row_path : Array[Int32],
) -> @template.TemplateToken? raise @failure.Failure {
  let buf = StringBuilder()
  let ps : Array[Int32] = []
  let mut has_guard = false
  for cell in self.tree.children[row_id] {
    let cn = self.tree.nodes[cell]
    if cn.uri != word_uri || cn.name != "tc" {
      continue
    }
    for bid in self.tree.children[cell] {
      let bn = self.tree.nodes[bid]
      if bn.uri == word_uri && bn.name == "tbl" {
        return None
      }
      if bn.uri == word_uri && bn.name == "p" {
        if tpl_has_non_text_structure(self.tree, bid) {
          return None
        }
        ps.push(bid)
        for d in self.tree.descendants(bid) {
          let dn = self.tree.nodes[d]
          if dn.uri == word_uri &&
            ["fldChar", "instrText", "permStart"].contains(dn.name) {
            has_guard = true
          }
          if dn.uri == word_uri && dn.name == "t" {
            buf.write_string(dn.text)
          }
        }
      }
    }
  }
  let text = buf.to_string()
  if !@template.has_template_syntax(text) {
    return None
  }
  let tokens = @template.parse_tokens(text, limits=self.limits) catch {
    err =>
      tpl_fail(err, self.part, row_path, {
        startUtf16: 0,
        endUtf16: text.length(),
      })
  }
  let ctrl = tpl_single_control_token(tokens)
  if ctrl is Some(tok) {
    let s = tpl_token_span(tok)
    if has_guard ||
      self.field_depth > 0 ||
      self.sdt_lock_depth > 0 ||
      !self.perm_ids.is_empty() {
      tpl_reject(
        "protected-content",
        "Control row intersects protected region or field",
        self.part,
        row_path,
        s.startUtf16,
        s.endUtf16,
      )
    }
    for p_id in ps {
      self.check_numbering(p_id, true, false, s)
    }
  }
  ctrl
}

///|
fn TplCompileCtx::compile_table(
  self : TplCompileCtx,
  tbl_id : Int32,
  source : String,
  outer_depth : Int32,
) -> TplBlock raise @failure.Failure {
  let tbl = self.tree.nodes[tbl_id]
  let root : Array[TplBlock] = []
  let stack : Array[TplOpenFrame] = []
  let mut owners : Map[Int32, Int32] = Map([])
  let mut prev = tbl.opening_end
  let mut changed = false
  for kid in self.tree.children[tbl_id] {
    let kn = self.tree.nodes[kid]
    if kn.uri != word_uri || kn.name != "tr" {
      continue
    }
    if kn.start > prev {
      tpl_push_block(stack, root, RawSlice(prev, kn.start))
    }
    prev = kn.end
    let row_path = tpl_node_path(self.tree, self.child_index, kid)
    if self.row_control_token(kid, row_path) is Some(ctrl) {
      let has_vm = self.tree.children[kid].any(c => {
        let cn = self.tree.nodes[c]
        cn.uri == word_uri &&
        cn.name == "tc" &&
        self.tree.child(c, "tcPr").bind(p => self.tree.child(p, "vMerge"))
        is Some(_)
      })
      if has_vm {
        let s = tpl_token_span(ctrl)
        tpl_reject(
          "unsupported-template",
          "vMerge on control row",
          self.part,
          row_path,
          s.startUtf16,
          s.endUtf16,
        )
      }
      changed = true
      self.handle_control_token(ctrl, stack, root, row_path, outer_depth)
      continue
    }
    let frame = match stack.last() {
      None => 0
      Some(OpenIf(_, _, _, _, _, _, f)) | Some(OpenEach(_, _, _, _, f)) => f
    }
    let next_owners : Map[Int32, Int32] = Map([])
    let mut col = table_row_grid_before(self.tree, kid)
    let cells : Array[TplBlock] = []
    let mut cprev = kn.opening_end
    let mut row_changed = false
    for r_kid in self.tree.children[kid] {
      let cn = self.tree.nodes[r_kid]
      if cn.uri != word_uri || cn.name != "tc" {
        continue
      }
      let tc_pr = self.tree.child(r_kid, "tcPr")
      let cspan = match tc_pr.bind(p => self.tree.child(p, "gridSpan")) {
        Some(gs) =>
          (@string.parse_int(
            self.tree.nodes[gs].attribute("val", uri=word_uri).unwrap_or("1"),
            radix=10,
          ) catch {
            _ => 1
          }).max(1)
        None => 1
      }
      if tc_pr.bind(p => self.tree.child(p, "vMerge")) is Some(vm) {
        let mode = self.tree.nodes[vm]
          .attribute("val", uri=word_uri)
          .unwrap_or("continue")
        let owner = if mode == "restart" {
          frame
        } else {
          owners.get(col).unwrap_or(-1)
        }
        if owner != frame {
          tpl_reject(
            "unsupported-template",
            "Vertical merge (vMerge) crosses loop boundary",
            self.part,
            tpl_node_path(self.tree, self.child_index, r_kid),
            0,
            0,
          )
        }
        for c = col; c < col + cspan; c = c + 1 {
          next_owners[c] = owner
        }
      }
      col += cspan
      if cn.start > cprev {
        cells.push(RawSlice(cprev, cn.start))
      }
      cprev = cn.end
      let saved = self.has_changes
      self.has_changes = false
      let inner = self.compile_container_children(
        r_kid,
        source,
        outer_depth + stack.length(),
      )
      if self.has_changes {
        row_changed = true
        cells.push(
          Container(
            source[cn.start:cn.opening_end].to_owned(),
            inner,
            source[cn.closing_start:cn.end].to_owned(),
          ),
        )
      } else {
        cells.push(RawSlice(cn.start, cn.end))
      }
      self.has_changes = saved || row_changed
    }
    owners = next_owners
    if row_changed {
      changed = true
      if kn.closing_start > cprev {
        cells.push(RawSlice(cprev, kn.closing_start))
      }
      tpl_push_block(
        stack,
        root,
        Container(
          source[kn.start:kn.opening_end].to_owned(),
          cells,
          source[kn.closing_start:kn.end].to_owned(),
        ),
      )
    } else {
      tpl_push_block(stack, root, RawSlice(kn.start, kn.end))
    }
  }
  guard stack.is_empty() else {
    let s = match stack[stack.length() - 1] {
      OpenIf(_, _, _, _, s, _, _) | OpenEach(_, _, s, _, _) => s
    }
    tpl_reject(
      "invalid-template",
      "Unclosed table-row control block",
      self.part,
      tpl_node_path(self.tree, self.child_index, tbl_id),
      s.startUtf16,
      s.endUtf16,
    )
  }
  if tbl.closing_start > prev {
    root.push(RawSlice(prev, tbl.closing_start))
  }
  if !changed {
    return RawSlice(tbl.start, tbl.end)
  }
  self.has_changes = true
  Container(
    source[tbl.start:tbl.opening_end].to_owned(),
    root,
    source[tbl.closing_start:tbl.end].to_owned(),
  )
}
