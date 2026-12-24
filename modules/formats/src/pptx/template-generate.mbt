///|
priv enum PptxTplNode {
  TplText(String, @template.TemplateSpan)
  TplInterp(
    Array[String],
    @template.TemplateFormatSpec?,
    @template.TemplateSpan,
  )
  TplImage
  TplIf(
    @template.TemplateExpr,
    Array[PptxTplNode],
    Array[PptxTplNode],
    @template.TemplateSpan,
  )
  TplEach(Array[String], Array[PptxTplNode], @template.TemplateSpan)
}

///|
priv enum PptxTplFrame {
  FrameIf(
    @template.TemplateExpr,
    Array[PptxTplNode],
    Array[PptxTplNode],
    Bool,
    @template.TemplateSpan,
  )
  FrameEach(Array[String], Array[PptxTplNode], @template.TemplateSpan)
}

///|
fn push_tpl_node(
  stack : Array[PptxTplFrame],
  root : Array[PptxTplNode],
  node : PptxTplNode,
) -> Unit {
  if stack.is_empty() {
    root.push(node)
    return
  }
  match stack[stack.length() - 1] {
    FrameIf(_, then_nodes, else_nodes, in_else, _) =>
      if in_else {
        else_nodes.push(node)
      } else {
        then_nodes.push(node)
      }
    FrameEach(_, body_nodes, _) => body_nodes.push(node)
  }
}

///|
fn parse_tpl_nodes(
  source : String,
  limits : @template.TemplateLimits,
  loc : TplLoc,
) -> Array[PptxTplNode] raise @failure.Failure {
  let tokens = @template.parse_tokens(source, limits~) catch {
    @failure.Failure(code~, message~, offset~, ..) =>
      reject_tpl(code, message, loc, start=Some(offset))
  }
  let root : Array[PptxTplNode] = []
  let stack : Array[PptxTplFrame] = []
  for token in tokens {
    match token {
      Text(text, sp) => push_tpl_node(stack, root, TplText(text, sp))
      Value(path, fmt, sp) =>
        push_tpl_node(stack, root, TplInterp(path, fmt, sp))
      Image(_, _) => push_tpl_node(stack, root, TplImage)
      IfOpen(expr, sp) => {
        guard stack.length() + 1 <= limits.maxDepth else {
          reject_tpl(
            "limit-exceeded",
            "Max depth \{limits.maxDepth}",
            loc,
            start=Some(sp.startUtf16),
          )
        }
        stack.push(FrameIf(expr, [], [], false, sp))
      }
      Else(sp) => {
        guard !stack.is_empty() else {
          reject_tpl(
            "invalid-template",
            "Unexpected {{else}}",
            loc,
            start=Some(sp.startUtf16),
          )
        }
        let top = stack.length() - 1
        match stack[top] {
          FrameIf(e, t, f, false, open_sp) =>
            stack[top] = FrameIf(e, t, f, true, open_sp)
          FrameIf(_, _, _, true, _) =>
            reject_tpl(
              "invalid-template",
              "Duplicate {{else}}",
              loc,
              start=Some(sp.startUtf16),
            )
          FrameEach(_, _, _) =>
            reject_tpl(
              "invalid-template",
              "{{else}} inside #each",
              loc,
              start=Some(sp.startUtf16),
            )
        }
      }
      IfClose(sp) =>
        match stack.pop() {
          Some(FrameIf(e, t, f, _, open_sp)) =>
            push_tpl_node(stack, root, TplIf(e, t, f, open_sp))
          _ =>
            reject_tpl(
              "invalid-template",
              "Unmatched {{/if}}",
              loc,
              start=Some(sp.startUtf16),
            )
        }
      EachOpen(path, sp) => {
        guard stack.length() + 1 <= limits.maxDepth else {
          reject_tpl(
            "limit-exceeded",
            "Max depth \{limits.maxDepth}",
            loc,
            start=Some(sp.startUtf16),
          )
        }
        stack.push(FrameEach(path, [], sp))
      }
      EachClose(sp) =>
        match stack.pop() {
          Some(FrameEach(path, body, open_sp)) =>
            push_tpl_node(stack, root, TplEach(path, body, open_sp))
          _ =>
            reject_tpl(
              "invalid-template",
              "Unmatched {{/each}}",
              loc,
              start=Some(sp.startUtf16),
            )
        }
    }
  }
  guard stack.is_empty() else {
    reject_tpl("invalid-template", "Unclosed template control block", loc)
  }
  root
}

///|
fn utf8_len_of(text : String) -> Int64 {
  let len = text.length()
  let mut total = 0L
  let mut i = 0
  while i < len {
    let cu = text[i].to_int()
    if cu < 0x80 {
      total += 1L
      i += 1
    } else if cu < 0x800 {
      total += 2L
      i += 1
    } else if i + 1 < len &&
      cu >= 0xd800 &&
      cu <= 0xdbff &&
      text[i + 1].to_int() >= 0xdc00 &&
      text[i + 1].to_int() <= 0xdfff {
      total += 4L
      i += 2
    } else {
      total += 3L
      i += 1
    }
  }
  total
}

///|
fn run_xml_prefix(run : TemplateRunPiece) -> String {
  let q = run.node.qualified
  if q.length() > 1 && q.has_suffix("r") && q[q.length() - 2].to_int() == 58 {
    q[0:q.length() - 1].to_owned()
  } else {
    ""
  }
}

///|
fn first_covering_run(
  runs : Array[TemplateRunPiece],
  offset : Int32,
) -> TemplateRunPiece {
  for run in runs {
    if run.end_utf16 > offset {
      return run
    }
  }
  runs[0]
}

///|
fn emit_styled_text(
  ctx : @template.TemplateContext,
  out : StringBuilder,
  run : TemplateRunPiece,
  value : String,
  loc : TplLoc,
  sp : @template.TemplateSpan,
) -> Unit raise @failure.Failure {
  if value.is_empty() {
    return
  }
  ctx.spend_bytes(utf8_len_of(value), sp) catch {
    @failure.Failure(code~, message~, ..) =>
      reject_tpl(
        code,
        message,
        loc,
        start=Some(sp.startUtf16),
        end=Some(sp.endUtf16),
      )
  }
  let pfx = run_xml_prefix(run)
  let lines = value
    .replace_all(old="\r\n", new="\n")
    .replace_all(old="\r", new="\n")
    .split("\n")
    .map(s => s.to_owned())
    .to_array()
  for i, part in lines {
    if i > 0 {
      out.write_string("<\{pfx}br/>")
    }
    if !part.is_empty() || lines.length() == 1 {
      let esc = @xml.escape_text(part)
      out.write_string(
        "<\{pfx}r>\{run.rpr_xml}<\{pfx}t xml:space=\"preserve\">\{esc}</\{pfx}t></\{pfx}r>",
      )
    }
  }
}

///|
fn emit_literal_span(
  ctx : @template.TemplateContext,
  out : StringBuilder,
  group : TemplateParagraphGroup,
  text : String,
  sp : @template.TemplateSpan,
  loc : TplLoc,
) -> Unit raise @failure.Failure {
  if text.is_empty() {
    return
  }
  let exact = sp.startUtf16 >= 0 &&
    sp.endUtf16 <= group.full_text.length() &&
    group.full_text[sp.startUtf16:sp.endUtf16].to_owned() == text
  if !exact {
    emit_styled_text(
      ctx,
      out,
      first_covering_run(group.runs, sp.startUtf16),
      text,
      loc,
      sp,
    )
    return
  }
  for run in group.runs {
    let a = sp.startUtf16.max(run.start_utf16) - run.start_utf16
    let b = sp.endUtf16.min(run.end_utf16) - run.start_utf16
    if a < b {
      emit_styled_text(ctx, out, run, run.text[a:b].to_owned(), loc, sp)
    }
  }
}

///|
fn handle_tpl_missing(
  ctx : @template.TemplateContext,
  field : String,
  message : String,
  loc : TplLoc,
  sp : @template.TemplateSpan,
) -> Unit raise @failure.Failure {
  match ctx.missing {
    Error =>
      reject_tpl(
        "missing-field",
        message,
        loc,
        start=Some(sp.startUtf16),
        end=Some(sp.endUtf16),
      )
    Empty =>
      ctx.diagnostics.push({
        code: "missing-field",
        severity: "warning",
        field,
        message,
        startUtf16: sp.startUtf16,
        endUtf16: sp.endUtf16,
      })
  }
}

///|
fn render_tpl_nodes(
  ctx : @template.TemplateContext,
  nodes : Array[PptxTplNode],
  group : TemplateParagraphGroup,
  out : StringBuilder,
  depth : Int32,
  loc : TplLoc,
) -> Unit raise @failure.Failure {
  guard depth <= ctx.limits.maxDepth else {
    reject_tpl("limit-exceeded", "Max depth \{ctx.limits.maxDepth}", loc)
  }
  for node in nodes {
    match node {
      TplText(text, sp) => emit_literal_span(ctx, out, group, text, sp, loc)
      TplInterp(path, fmt, sp) => {
        let field = if path.is_empty() { "." } else { path.join(".") }
        match ctx.resolve(path) {
          None =>
            handle_tpl_missing(ctx, field, "Missing field '\{field}'", loc, sp)
          Some(v) => {
            let s = ctx.format_value(v, fmt, sp) catch {
              @failure.Failure(code~, message~, ..) =>
                reject_tpl(
                  code,
                  message,
                  loc,
                  start=Some(sp.startUtf16),
                  end=Some(sp.endUtf16),
                )
            }
            emit_styled_text(
              ctx,
              out,
              first_covering_run(group.runs, sp.startUtf16),
              s,
              loc,
              sp,
            )
          }
        }
      }
      TplImage => ()
      TplIf(expr, t_nodes, f_nodes, sp) => {
        let cond = ctx.eval_bool(expr, sp) catch {
          @failure.Failure(code~, message~, ..) =>
            reject_tpl(
              code,
              message,
              loc,
              start=Some(sp.startUtf16),
              end=Some(sp.endUtf16),
            )
        }
        render_tpl_nodes(
          ctx,
          if cond {
            t_nodes
          } else {
            f_nodes
          },
          group,
          out,
          depth + 1,
          loc,
        )
      }
      TplEach(path, body, sp) => {
        let field = if path.is_empty() { "." } else { path.join(".") }
        match ctx.resolve(path) {
          None =>
            handle_tpl_missing(ctx, field, "Missing array '\{field}'", loc, sp)
          Some(Null) => ()
          Some(Array(items)) =>
            for item in items {
              ctx.spend_unit() catch {
                @failure.Failure(code~, message~, ..) =>
                  reject_tpl(code, message, loc, start=Some(sp.startUtf16))
              }
              ctx.scopes.push(item)
              defer ignore(ctx.scopes.pop())
              render_tpl_nodes(ctx, body, group, out, depth + 1, loc)
            }
          Some(_) =>
            reject_tpl(
              "invalid-type",
              "Expected array for '\{field}'",
              loc,
              start=Some(sp.startUtf16),
            )
        }
      }
    }
  }
}

///|
fn expand_document_paragraphs(
  doc : @xml.Document,
  ctx : @template.TemplateContext,
  slide_part : String,
  slide_index : Int32,
  skip_ids : Set[String],
  check_overflow : Bool,
) -> @xml.Document raise @failure.Failure {
  let tree = Tree::new(doc.part(), doc)
  let changes : Array[@xml.SourceChange] = []
  let touched : Set[String] = Set([])
  for p_node in doc.nodes() {
    if p_node.uri != drawing_uri || p_node.name != "p" {
      continue
    }
    let obj_id = find_cnvpr_for_node(tree, p_node)
      .bind(c => c.attribute("id"))
      .unwrap_or("")
    if !obj_id.is_empty() && skip_ids.contains(obj_id) {
      continue
    }
    let path = if !obj_id.is_empty() {
      obj_id
    } else if doc.nodes().length() > 0 && doc.nodes()[0].name == "notes" {
      "notes"
    } else {
      "slide"
    }
    let loc : TplLoc = { part: slide_part, index: slide_index, path, }
    for group in collect_paragraph_run_groups(tree, p_node) {
      if !@template.has_template_syntax(group.full_text) {
        continue
      }
      let nodes = parse_tpl_nodes(group.full_text, ctx.limits, loc)
      let out = StringBuilder()
      render_tpl_nodes(ctx, nodes, group, out, 0, loc)
      let first = group.children[0]
      let last = group.children[group.children.length() - 1]
      changes.push({
        node: p_node.id,
        offset: first.start - p_node.start,
        length: last.end - first.start,
        xml: out.to_string(),
      })
      if check_overflow && !obj_id.is_empty() {
        touched.insert(obj_id)
      }
    }
  }
  if changes.is_empty() {
    return doc
  }
  let (updated, _) = doc.edit_source(changes)
  if check_overflow && !touched.is_empty() {
    let utree = Tree::new(updated.part(), updated)
    for node in updated.nodes() {
      if node.uri == presentation_uri && node.name == "sp" {
        if find_cnvpr_for_node(utree, node).bind(c => c.attribute("id"))
          is Some(id) &&
          touched.contains(id) {
          check_shape_text_overflow(utree, node, ctx, {
            part: slide_part,
            index: slide_index,
            path: id,
          })
        }
      }
    }
  }
  updated
}

///|
/// Generates a fresh PPTX byte stream from this immutable compiled template
/// plan and the provided JSON data/images without mutating the plan.
pub fn PptxTemplatePlan::generate(
  self : PptxTemplatePlan,
  data : Json,
  images~ : Map[String, Bytes] = Map([]),
  budget? : @archive.Budget,
  missing? : @template.MissingPolicy,
  timezone_offset_minutes~ : Int32 = 0,
  default_date~ : String = "",
) -> (Bytes, Array[@template.TemplateDiagnostic]) raise @failure.Failure {
  let eff_budget = budget.unwrap_or(@archive.Budget::default())
  let eff_missing = missing.unwrap_or(self.missing)
  let max_output = eff_budget.output_bytes
    .min(self.output_budget)
    .min(self.limits.maxOutputBytes.to_int64())
  guard max_output >= 1L else {
    @failure.reject("invalid-limit", "Output byte budget must be positive")
  }
  let ctx = @template.TemplateContext::new(
    data,
    missing=eff_missing,
    timezone_offset_minutes~,
    default_date~,
    limits=self.limits,
  )
  let opc = @opc.Package::open(self.source_bytes, eff_budget)
  defer opc.close()
  let main_part = relation(opc, "", "officeDocument").unwrap_or_error(
    @failure.Failure(
      code="malformed-pptx",
      part="",
      offset=-1,
      message="Missing presentation relationship",
    ),
  )
  let main_doc = opc.xml(main_part)
  let main_tree = Tree::new(main_part, main_doc)
  let sld_list = main_tree.required(
    main_tree.root("presentation").id,
    "sldIdLst",
    uri=presentation_uri,
  )
  let sld_nodes = main_tree.all(sld_list.id, "sldId", uri=presentation_uri)
  let pres_rels_part = relationship_part(main_part)
  let orig_pres_rels = opc.xml(pres_rels_part)
  let orig_types = opc.xml("[Content_Types].xml")
  let mut pres_rels_doc = orig_pres_rels
  let mut types_doc = orig_types
  let all_links = opc.relationships()
  let slide_kind = relationship_uri + "/slide"
  let notes_kind = relationship_uri + "/notesSlide"
  let used_parts : Set[String] = Set([])
  for name in opc.names.keys() {
    used_parts.insert(name)
  }
  let used_sld_ids : Set[Int64] = Set([])
  for node in sld_nodes {
    used_sld_ids.insert(
      @string.parse_int64(
        source_identity(node.attribute("id").unwrap_or("0")),
        radix=10,
      ) catch {
        _ => 0L
      },
    )
  }
  let used_pres_rids = collect_rel_ids(pres_rels_doc)
  let loop_by_idx : Map[Int32, String] = Map([])
  for b in self.slide_bindings {
    loop_by_idx[b.slideIndex] = b.path
  }
  let imgs_by_idx : Map[Int32, Array[PptxTemplateImageBinding]] = Map([])
  for img in self.image_bindings {
    match imgs_by_idx.get(img.slideIndex) {
      Some(list) => list.push(img)
      None => imgs_by_idx[img.slideIndex] = [img]
    }
  }
  let replacements : Map[String, Bytes] = Map([])
  let removed_parts : Array[String] = []
  let removed_lower : Set[String] = Set([])
  let removed_rids : Set[String] = Set([])
  let new_pres_rels = StringBuilder()
  let new_types = StringBuilder()
  let final_sld_xml = StringBuilder()
  let sld_id_remap : Map[String, Array[String]] = Map([])
  let mut final_count : Int32 = 0
  let mut next_slide_num : Int32 = 1
  let mut next_notes_num : Int32 = 1
  let mut next_sld_id : Int64 = 256L
  let mut next_rid : Int32 = 1
  let media_seq : RefInt = { val: 1, }
  let empty_rels_xml = b"<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"/>"
  let alloc_sld_id = () => {
    while used_sld_ids.contains(next_sld_id) {
      next_sld_id += 1L
    }
    let id = next_sld_id
    used_sld_ids.insert(id)
    next_sld_id += 1L
    id
  }
  let removed_slide_parts : Set[String] = Set([])
  for idx0, sld_node in sld_nodes {
    let slide_idx = idx0 + 1
    if loop_by_idx.contains(slide_idx) {
      let orig_rid = sld_node
        .attribute("id", uri=relationship_uri)
        .unwrap_or("")
      if all_links
        .iter()
        .find_first(r => {
          r.owner == main_part && r.id == orig_rid && r.kind == slide_kind
        })
        is Some(rel) {
        removed_slide_parts.insert(rel.target.to_lower())
      }
    }
  }
  for idx0, sld_node in sld_nodes {
    let slide_idx = idx0 + 1
    let orig_sld_id = source_identity(sld_node.attribute("id").unwrap_or("0"))
    let orig_rid = sld_node.attribute("id", uri=relationship_uri).unwrap_or("")
    let slide_part = all_links
      .iter()
      .find_first(r => {
        r.owner == main_part && r.id == orig_rid && r.kind == slide_kind
      })
      .unwrap().target
    let orig_doc = opc.xml(slide_part)
    let orig_rels_part = relationship_part(slide_part)
    let orig_rels = if opc.names.contains(orig_rels_part.to_lower()) {
      opc.xml(orig_rels_part)
    } else {
      @xml.Document::parse(
        empty_rels_xml,
        orig_rels_part,
        eff_budget.xml_depth,
        eff_budget.entry_bytes,
      )
    }
    let notes_rel = all_links
      .iter()
      .find_first(r => {
        r.owner == slide_part && !r.external && r.kind == notes_kind
      })
    let slide_imgs = imgs_by_idx.get(slide_idx).unwrap_or([])
    let skip_ids : Set[String] = Set([])
    for b in slide_imgs {
      skip_ids.insert(b.objectId)
    }
    match loop_by_idx.get(slide_idx) {
      None => {
        let s0 = expand_document_paragraphs(
          orig_doc, ctx, slide_part, slide_idx, skip_ids, true,
        )
        let (s1, r1) = replace_slide_images(
          s0, orig_rels, slide_imgs, images, ctx, slide_part, slide_idx, used_parts,
          media_seq, replacements, new_types,
        )
        if !physical_equal(s1, orig_doc) {
          replacements[slide_part] = s1.bytes()
        }
        if !physical_equal(r1, orig_rels) {
          replacements[orig_rels_part] = r1.bytes()
        }
        if notes_rel is Some(nr) {
          let nd = opc.xml(nr.target)
          let nd1 = expand_document_paragraphs(
            nd,
            ctx,
            slide_part,
            slide_idx,
            Set([]),
            false,
          )
          if !physical_equal(nd1, nd) {
            replacements[nr.target] = nd1.bytes()
          }
        }
        final_sld_xml.write_string(
          main_doc.source_view(sld_node.start, sld_node.end).to_owned(),
        )
        final_count += 1
      }
      Some(loop_path) => {
        let loc : TplLoc = {
          part: slide_part,
          index: slide_idx,
          path: "slide",
        }
        let items : Array[Json] = match
          ctx.resolve(loop_path.split(".").map(s => s.to_owned()).to_array()) {
          None => {
            handle_tpl_missing(
              ctx,
              loop_path,
              "Missing loop array '\{loop_path}'",
              loc,
              { startUtf16: 0, endUtf16: 0, },
            )
            []
          }
          Some(Null) => []
          Some(Array(arr)) => arr
          Some(_) =>
            reject_tpl("invalid-type", "Loop '\{loop_path}' expects array", loc)
        }
        removed_parts.push(slide_part)
        removed_lower.insert(slide_part.to_lower())
        if opc.names.contains(orig_rels_part.to_lower()) {
          removed_parts.push(orig_rels_part)
          removed_lower.insert(orig_rels_part.to_lower())
        }
        removed_rids.insert(orig_rid)
        if notes_rel is Some(nr) {
          let target_lower = nr.target.to_lower()
          let retained_ref = all_links
            .iter()
            .find_first(r => {
              !r.external &&
              r.target.to_lower() == target_lower &&
              !removed_slide_parts.contains(r.owner.to_lower())
            })
          let nrp = relationship_part(nr.target)
          match retained_ref {
            Some(owner_rel) => {
              let has_dangling_backlink = all_links
                .iter()
                .any(r => {
                  !r.external &&
                  r.owner.to_lower() == target_lower &&
                  r.kind == slide_kind &&
                  removed_slide_parts.contains(r.target.to_lower())
                })
              if has_dangling_backlink && opc.names.contains(nrp.to_lower()) {
                replacements[nrp] = rewrite_rels_target(
                  opc.xml(nrp),
                  slide_kind,
                  owner_rel.owner,
                ).bytes()
              }
            }
            None =>
              if !removed_lower.contains(target_lower) {
                removed_parts.push(nr.target)
                removed_lower.insert(target_lower)
                if opc.names.contains(nrp.to_lower()) {
                  removed_parts.push(nrp)
                  removed_lower.insert(nrp.to_lower())
                }
              }
          }
        }
        let mapped_ids : Array[String] = []
        for item in items {
          ctx.spend_unit() catch {
            @failure.Failure(code~, message~, ..) =>
              reject_tpl(code, message, loc)
          }
          guard final_count < SlideCountLimit else {
            reject_tpl(
              "limit-exceeded",
              "Expanded slides exceed \{SlideCountLimit}",
              loc,
            )
          }
          let (ns_part, nsn) = alloc_part(
            "ppt/slides/slide", ".xml", used_parts, next_slide_num,
          )
          next_slide_num = nsn
          let ns_id = alloc_sld_id()
          let (nrid, nrn) = alloc_rid("odTplSlide", used_pres_rids, next_rid)
          next_rid = nrn
          let didx = final_count + 1
          ctx.scopes.push(item)
          defer ignore(ctx.scopes.pop())
          let s0 = expand_document_paragraphs(
            orig_doc, ctx, ns_part, didx, skip_ids, true,
          )
          let (s1, r1_init) = replace_slide_images(
            s0, orig_rels, slide_imgs, images, ctx, ns_part, didx, used_parts, media_seq,
            replacements, new_types,
          )
          let mut r1 = r1_init
          if notes_rel is Some(nr) {
            let (nn_part, nnn) = alloc_part(
              "ppt/notesSlides/notesSlide", ".xml", used_parts, next_notes_num,
            )
            next_notes_num = nnn
            replacements[nn_part] = expand_document_paragraphs(
              opc.xml(nr.target),
              ctx,
              ns_part,
              didx,
              Set([]),
              false,
            ).bytes()
            new_types.write_string(
              "<Override xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\" PartName=\"/\{xml_attribute(nn_part)}\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.notesSlide+xml\"/>",
            )
            r1 = rewrite_rels_target(r1, notes_kind, nn_part)
            let onrp = relationship_part(nr.target)
            if opc.names.contains(onrp.to_lower()) {
              replacements[relationship_part(nn_part)] = rewrite_rels_target(
                opc.xml(onrp),
                slide_kind,
                ns_part,
              ).bytes()
            }
          }
          replacements[ns_part] = s1.bytes()
          replacements[relationship_part(ns_part)] = r1.bytes()
          let target = if ns_part.has_prefix("ppt/") {
            ns_part[4:].to_owned()
          } else {
            "/" + ns_part
          }
          new_pres_rels.write_string(
            "<Relationship xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\" Id=\"\{nrid}\" Type=\"\{slide_kind}\" Target=\"\{xml_attribute(target)}\"/>",
          )
          new_types.write_string(
            "<Override xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\" PartName=\"/\{xml_attribute(ns_part)}\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slide+xml\"/>",
          )
          final_sld_xml.write_string(
            "<p:sldId xmlns:p=\"\{presentation_uri}\" xmlns:r=\"\{relationship_uri}\" id=\"\{ns_id}\" r:id=\"\{nrid}\"/>",
          )
          mapped_ids.push(ns_id.to_string())
          final_count += 1
        }
        sld_id_remap[orig_sld_id] = mapped_ids
      }
    }
  }
  guard final_count > 0 else {
    @failure.reject(
      "invalid-slide",
      "Template generation must retain at least one slide",
      part=main_part,
      offset=0,
    )
  }
  if !sld_id_remap.is_empty() {
    let mc : Array[@xml.SourceChange] = []
    if !sld_nodes.is_empty() {
      mc.push({
        node: sld_list.id,
        offset: sld_nodes[0].start - sld_list.start,
        length: sld_nodes[sld_nodes.length() - 1].end - sld_nodes[0].start,
        xml: final_sld_xml.to_string(),
      })
    }
    for node in main_doc.nodes() {
      if node.parent >= 0 && node.name == "sldId" && node.uri == creation_uri {
        if sld_id_remap.get(source_identity(node.attribute("id").unwrap_or("")))
          is Some(ids) {
          let p = main_doc.nodes()[node.parent]
          mc.push({
            node: p.id,
            offset: node.start - p.start,
            length: node.end - node.start,
            xml: ids
            .map(id => "<p14:sldId xmlns:p14=\"\{creation_uri}\" id=\"\{id}\"/>")
            .join(""),
          })
        }
      } else if node.parent >= 0 &&
        node.name == "sld" &&
        node.uri == presentation_uri &&
        main_tree.slide_reference(node) {
        if sld_id_remap.get(source_identity(node.attribute("id").unwrap_or("")))
          is Some(ids) {
          let p = main_doc.nodes()[node.parent]
          mc.push({
            node: p.id,
            offset: node.start - p.start,
            length: node.end - node.start,
            xml: ids
            .map(id => "<p:sld xmlns:p=\"\{presentation_uri}\" id=\"\{id}\"/>")
            .join(""),
          })
        }
      }
    }
    replacements[main_part] = main_doc.edit_source(mc).0.bytes()
  }
  if !removed_rids.is_empty() {
    pres_rels_doc = drop_nodes_where(pres_rels_doc, n => {
      n.attribute("Id").map(id => removed_rids.contains(id)).unwrap_or(false)
    })
  }
  pres_rels_doc = append_rels(pres_rels_doc, new_pres_rels.to_string())
  if !physical_equal(pres_rels_doc, orig_pres_rels) {
    replacements[pres_rels_part] = pres_rels_doc.bytes()
  }
  if !removed_lower.is_empty() {
    types_doc = drop_nodes_where(types_doc, n => {
      n.name == "Override" &&
      n
      .attribute("PartName")
      .map(pn => {
        pn.has_prefix("/") &&
        removed_lower.contains(pn[1:].to_owned().to_lower())
      })
      .unwrap_or(false)
    })
  }
  types_doc = append_rels(types_doc, new_types.to_string())
  if !physical_equal(types_doc, orig_types) {
    replacements["[Content_Types].xml"] = types_doc.bytes()
  }
  let out = opc.save(replacements, removed=removed_parts)
  guard out.length().to_int64() <= max_output else {
    @failure.reject(
      "limit-exceeded",
      "Output exceeds limit \{max_output}",
      part=main_part,
      offset=0,
    )
  }
  let checked = @opc.Package::open(out, eff_budget)
  checked.close()
  (out, ctx.diagnostics)
}
