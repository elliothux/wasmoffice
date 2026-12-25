///|
#derive(ToJson, Debug)
priv struct DocxTemplatePlanMeta {
  format : String
  version : Int32
  schema : Array[@template.TemplateSchemaField]
  diagnostics : Array[@template.TemplateDiagnostic]
  missing : @template.MissingPolicy
  limits : @template.TemplateLimits
}

///|
pub struct DocxTemplatePlan {
  format : String
  version : Int32
  schema : Array[@template.TemplateSchemaField]
  diagnostics : Array[@template.TemplateDiagnostic]
  missing : @template.MissingPolicy
  limits : @template.TemplateLimits
  priv source_bytes : Bytes
  priv stories : Array[CompiledStory]
  priv default_budget : @archive.Budget
  priv max_doc_pr_id : Int32
}

///|
fn DocxTemplatePlan::meta(self : DocxTemplatePlan) -> DocxTemplatePlanMeta {
  {
    format: self.format,
    version: self.version,
    schema: self.schema,
    diagnostics: self.diagnostics,
    missing: self.missing,
    limits: self.limits,
  }
}

///|
pub impl ToJson for DocxTemplatePlan with fn to_json(self) -> Json {
  ToJson::to_json(self.meta())
}

///|
pub extend DocxTemplatePlan with ToJson::{to_json}

///|
pub impl Debug for DocxTemplatePlan with fn to_repr(self) {
  Debug::to_repr(self.meta())
}

///|
pub extend DocxTemplatePlan with Debug::{to_repr}

///|
pub fn DocxTemplatePlan::schema_json(self : DocxTemplatePlan) -> Json {
  ToJson::to_json(self.schema)
}

///|
pub fn DocxTemplatePlan::diagnostics_json(self : DocxTemplatePlan) -> Json {
  ToJson::to_json(self.diagnostics)
}

///|
priv struct CompiledStory {
  part : String
  has_changes : Bool
  blocks : Array[TplBlock]
}

///|
priv struct TplSeg {
  r_qualified : String
  t_start : Int32
  t_end : Int32
  t_open_preserve : String
  t_qualified : String
  rpr_xml : String
  text : String
  start_utf16 : Int32
  end_utf16 : Int32
  in_field : Bool
  protected_reason : String
}

///|
priv enum TplInlineItem {
  InlineSlice(Int32, Int32)
  InlineEscaped(String, @template.TemplateSpan, Int32)
  InlineValue(
    Array[String],
    @template.TemplateFormatSpec?,
    @template.TemplateSpan,
    Int32,
  )
  InlineImage(String, @template.TemplateSpan, Int32)
  InlineIf(
    @template.TemplateExpr,
    Array[TplInlineItem],
    Array[TplInlineItem],
    @template.TemplateSpan,
  )
  InlineEach(Array[String], Array[TplInlineItem], @template.TemplateSpan)
}

///|
// Edit kinds: 0=clear docPr attr, 1=cx, 2=cy, 3=blip r:embed
priv struct TplDrawingPatch {
  start : Int32
  end : Int32
  image_name : String
  span : @template.TemplateSpan
  path : Array[Int32]
  box_cx : Int64
  box_cy : Int64
  edits : Array[(Int32, Int32, Int32)]
}

///|
priv struct TplParagraphData {
  path : Array[Int32]
  start : Int32
  end : Int32
  p_open : String
  ppr_xml : String
  p_close : String
  segs : Array[TplSeg]
  items : Array[TplInlineItem]
  rebuild_runs : Bool
  drawing_patches : Array[TplDrawingPatch]
  sub_patches : Array[(Int32, Int32, Array[TplBlock])]
}

///|
priv enum TplBlock {
  RawSlice(Int32, Int32)
  Paragraph(TplParagraphData)
  Container(String, Array[TplBlock], String)
  IfBlock(
    @template.TemplateExpr,
    Array[TplBlock],
    Array[TplBlock],
    @template.TemplateSpan,
    Array[Int32],
  )
  EachBlock(
    Array[String],
    Array[TplBlock],
    @template.TemplateSpan,
    Array[Int32],
  )
}

///|
priv enum TplOpenFrame {
  OpenIf(
    @template.TemplateExpr,
    Array[TplBlock],
    Array[TplBlock],
    Bool,
    @template.TemplateSpan,
    Array[Int32],
    Int32,
  )
  OpenEach(
    Array[String],
    Array[TplBlock],
    @template.TemplateSpan,
    Array[Int32],
    Int32,
  )
}

///|
priv struct TplCompileCtx {
  session : Session
  part : String
  tree : WordTree
  child_index : Map[Int32, Int32]
  limits : @template.TemplateLimits
  schema_tokens : Array[@template.TemplateToken]
  mut field_depth : Int32
  mut each_depth : Int32
  mut sdt_lock_depth : Int32
  perm_ids : Set[String]
  mut max_doc_pr_id : Int32
  numbering_loaded : Ref[Bool]
  numbering_valid : Map[Int32, Bool]
  has_numbering_part : Ref[Bool]
  mut has_changes : Bool
  next_frame_id : Ref[Int32]
}

///|
fn TplCompileCtx::collect_paragraph_segs(
  self : TplCompileCtx,
  p_id : Int32,
  source : String,
) -> (
  Array[TplSeg],
  Array[Int32],
  Array[Int32],
  Array[TplDrawingPatch],
  Array[(Int32, Int32, Array[TplBlock])],
) raise @failure.Failure {
  let segs : Array[TplSeg] = []
  let field_markers : Array[Int32] = []
  let prot_markers : Array[Int32] = []
  let drawing_patches : Array[TplDrawingPatch] = []
  let sub_patches : Array[(Int32, Int32, Array[TplBlock])] = []
  let mut cursor : Int32 = 0
  let p_path = tpl_node_path(self.tree, self.child_index, p_id)
  fn walk(
    node_id : Int32,
    in_fld_simple : Bool,
    prot_reason : String,
  ) -> Unit raise @failure.Failure {
    for kid in self.tree.children[node_id] {
      let node = self.tree.nodes[kid]
      if node.uri != word_uri {
        continue
      }
      match node.name {
        "pPr" => ()
        "permStart" => {
          self.perm_ids.insert(
            node.attribute("id", uri=word_uri).unwrap_or("default"),
          )
          prot_markers.push(cursor)
        }
        "permEnd" => {
          self.perm_ids.remove(
            node.attribute("id", uri=word_uri).unwrap_or("default"),
          )
          prot_markers.push(cursor)
        }
        "del" => {
          prot_markers.push(cursor)
          walk(kid, in_fld_simple, "deleted tracked change")
          prot_markers.push(cursor)
        }
        "fldSimple" => {
          field_markers.push(cursor)
          walk(kid, true, prot_reason)
          field_markers.push(cursor)
        }
        "sdt" => {
          let lock = self.sdt_lock_reason(kid)
          if !lock.is_empty() {
            prot_markers.push(cursor)
          }
          if self.tree.child(kid, "sdtContent") is Some(cid) {
            let next_prot = if !prot_reason.is_empty() {
              prot_reason
            } else {
              lock
            }
            walk(cid, in_fld_simple, next_prot)
          }
          if !lock.is_empty() {
            prot_markers.push(cursor)
          }
        }
        "hyperlink" | "ins" | "smartTag" =>
          walk(kid, in_fld_simple, prot_reason)
        "r" => {
          let rpr_xml = tpl_extract_rpr(self.tree, source, kid)
          for r_kid in self.tree.children[kid] {
            let rn = self.tree.nodes[r_kid]
            if rn.uri != word_uri {
              continue
            }
            match rn.name {
              "fldChar" => {
                field_markers.push(cursor)
                match rn.attribute("fldCharType", uri=word_uri).unwrap_or("") {
                  "begin" => self.field_depth += 1
                  "end" => if self.field_depth > 0 { self.field_depth -= 1 }
                  _ => ()
                }
              }
              "instrText" => {
                field_markers.push(cursor)
                if rn.text.contains("{{") || rn.text.contains("}}") {
                  tpl_reject(
                    "protected-content",
                    "Template tag inside Word field instruction",
                    self.part,
                    p_path,
                    cursor,
                    cursor + rn.text.length(),
                  )
                }
              }
              "t" => {
                let len = rn.text.length()
                if len > 0 {
                  let eff_prot = if !prot_reason.is_empty() {
                    prot_reason
                  } else if self.sdt_lock_depth > 0 {
                    "locked content control"
                  } else if !self.perm_ids.is_empty() {
                    "protected permission range"
                  } else {
                    ""
                  }
                  segs.push({
                    r_qualified: node.qualified,
                    t_start: rn.start,
                    t_end: rn.end,
                    t_open_preserve: tpl_t_open_preserve(source, rn),
                    t_qualified: rn.qualified,
                    rpr_xml,
                    text: rn.text,
                    start_utf16: cursor,
                    end_utf16: cursor + len,
                    in_field: in_fld_simple || self.field_depth > 0,
                    protected_reason: eff_prot,
                  })
                  cursor += len
                }
              }
              "drawing" => {
                if self.inspect_drawing_placeholder(r_kid) is Some(patch) {
                  drawing_patches.push(patch)
                }
                for desc in self.tree.descendants(r_kid) {
                  let dn = self.tree.nodes[desc]
                  if dn.uri == word_uri && dn.name == "txbxContent" {
                    let saved_field = self.field_depth
                    let saved_each = self.each_depth
                    self.field_depth = 0
                    self.each_depth = 0
                    let sub = self.compile_container_children(desc, source, 0)
                    self.field_depth = saved_field
                    self.each_depth = saved_each
                    if sub.any(b => !(b is RawSlice(_, _))) {
                      sub_patches.push((dn.opening_end, dn.closing_start, sub))
                    }
                  }
                }
              }
              _ => ()
            }
          }
        }
        _ => ()
      }
    }
  }
  walk(p_id, false, "")
  (segs, field_markers, prot_markers, drawing_patches, sub_patches)
}

///|
fn TplCompileCtx::handle_control_token(
  self : TplCompileCtx,
  token : @template.TemplateToken,
  stack : Array[TplOpenFrame],
  root : Array[TplBlock],
  path : Array[Int32],
  base_depth : Int32,
) -> Unit raise @failure.Failure {
  self.has_changes = true
  self.schema_tokens.push(token)
  match token {
    IfOpen(expr, span) => {
      if self.field_depth > 0 {
        tpl_reject(
          "protected-content",
          "Control block opens inside Word field",
          self.part,
          path,
          span.startUtf16,
          span.endUtf16,
        )
      }
      if base_depth + stack.length() + 1 > self.limits.maxDepth {
        tpl_reject(
          "limit-exceeded",
          "Template nesting depth exceeds limit \{self.limits.maxDepth}",
          self.part,
          path,
          span.startUtf16,
          span.endUtf16,
        )
      }
      let fid = self.next_frame_id.val
      self.next_frame_id.val += 1
      stack.push(OpenIf(expr, [], [], false, span, path, fid))
    }
    Else(span) => {
      guard !stack.is_empty() else {
        tpl_reject(
          "invalid-template",
          "Unexpected {{else}}",
          self.part,
          path,
          span.startUtf16,
          span.endUtf16,
        )
      }
      let top = stack.length() - 1
      match stack[top] {
        OpenIf(expr, then_b, else_b, in_else, open_span, open_path, _) => {
          guard !in_else else {
            tpl_reject(
              "invalid-template",
              "Duplicate {{else}}",
              self.part,
              path,
              span.startUtf16,
              span.endUtf16,
            )
          }
          let fid = self.next_frame_id.val
          self.next_frame_id.val += 1
          stack[top] = OpenIf(
            expr, then_b, else_b, true, open_span, open_path, fid,
          )
        }
        OpenEach(_, _, _, _, _) =>
          tpl_reject(
            "invalid-template",
            "{{else}} inside #each",
            self.part,
            path,
            span.startUtf16,
            span.endUtf16,
          )
      }
    }
    IfClose(span) =>
      match stack.pop() {
        Some(OpenIf(expr, then_b, else_b, _, open_span, open_path, _)) =>
          tpl_push_block(
            stack,
            root,
            IfBlock(expr, then_b, else_b, open_span, open_path),
          )
        _ =>
          tpl_reject(
            "invalid-template",
            "Unmatched {{/if}}",
            self.part,
            path,
            span.startUtf16,
            span.endUtf16,
          )
      }
    EachOpen(epath, span) => {
      if self.field_depth > 0 {
        tpl_reject(
          "protected-content",
          "Control block opens inside Word field",
          self.part,
          path,
          span.startUtf16,
          span.endUtf16,
        )
      }
      if base_depth + stack.length() + 1 > self.limits.maxDepth {
        tpl_reject(
          "limit-exceeded",
          "Template nesting depth exceeds limit \{self.limits.maxDepth}",
          self.part,
          path,
          span.startUtf16,
          span.endUtf16,
        )
      }
      let fid = self.next_frame_id.val
      self.next_frame_id.val += 1
      self.each_depth += 1
      stack.push(OpenEach(epath, [], span, path, fid))
    }
    EachClose(span) =>
      match stack.pop() {
        Some(OpenEach(epath, body_b, open_span, open_path, _)) => {
          if self.each_depth > 0 {
            self.each_depth -= 1
          }
          tpl_push_block(
            stack,
            root,
            EachBlock(epath, body_b, open_span, open_path),
          )
        }
        _ =>
          tpl_reject(
            "invalid-template",
            "Unmatched {{/each}}",
            self.part,
            path,
            span.startUtf16,
            span.endUtf16,
          )
      }
    _ => ()
  }
}

///|
fn TplCompileCtx::compile_container_children(
  self : TplCompileCtx,
  container_id : Int32,
  source : String,
  base_depth : Int32,
) -> Array[TplBlock] raise @failure.Failure {
  let container = self.tree.nodes[container_id]
  if container.empty {
    return []
  }
  let root : Array[TplBlock] = []
  let stack : Array[TplOpenFrame] = []
  let mut cursor = container.opening_end
  for kid in self.tree.children[container_id] {
    let kn = self.tree.nodes[kid]
    if kn.start > cursor {
      tpl_push_block(stack, root, RawSlice(cursor, kn.start))
    }
    cursor = kn.end
    if kn.uri == word_uri && kn.name == "permStart" {
      self.perm_ids.insert(
        kn.attribute("id", uri=word_uri).unwrap_or("default"),
      )
      tpl_push_block(stack, root, RawSlice(kn.start, kn.end))
      continue
    }
    if kn.uri == word_uri && kn.name == "permEnd" {
      self.perm_ids.remove(
        kn.attribute("id", uri=word_uri).unwrap_or("default"),
      )
      tpl_push_block(stack, root, RawSlice(kn.start, kn.end))
      continue
    }
    if kn.uri == word_uri && kn.name == "tbl" {
      let tbl = self.compile_table(kid, source, base_depth + stack.length())
      tpl_push_block(stack, root, tbl)
      continue
    }
    if kn.uri == word_uri && kn.name == "sdt" {
      if self.tree.child(kid, "sdtContent") is Some(cid) {
        let cn = self.tree.nodes[cid]
        let saved = self.has_changes
        self.has_changes = false
        let locked = !self.sdt_lock_reason(kid).is_empty()
        if locked {
          self.sdt_lock_depth += 1
        }
        let inner = self.compile_container_children(
          cid,
          source,
          base_depth + stack.length(),
        )
        if locked {
          self.sdt_lock_depth -= 1
        }
        if self.has_changes {
          let open = source[kn.start:cn.opening_end].to_owned()
          let close = source[cn.closing_start:kn.end].to_owned()
          tpl_push_block(stack, root, Container(open, inner, close))
          self.has_changes = true
        } else {
          tpl_push_block(stack, root, RawSlice(kn.start, kn.end))
          self.has_changes = saved
        }
      } else {
        tpl_push_block(stack, root, RawSlice(kn.start, kn.end))
      }
      continue
    }
    if kn.uri == word_uri && kn.name == "p" {
      let block = self.compile_paragraph_block(
        kid, kn, source, stack, root, base_depth,
      )
      if block is Some(b) {
        tpl_push_block(stack, root, b)
      }
      continue
    }
    tpl_push_block(stack, root, RawSlice(kn.start, kn.end))
  }
  guard stack.is_empty() else {
    let s = match stack[stack.length() - 1] {
      OpenIf(_, _, _, _, s, _, _) | OpenEach(_, _, s, _, _) => s
    }
    let path = tpl_node_path(self.tree, self.child_index, container_id)
    tpl_reject(
      "invalid-template",
      "Unclosed template control block in story container",
      self.part,
      path,
      s.startUtf16,
      s.endUtf16,
    )
  }
  if container.closing_start > cursor {
    root.push(RawSlice(cursor, container.closing_start))
  }
  root
}

///|
fn Session::collect_template_story_parts(
  self : Session,
) -> Array[String] raise @failure.Failure {
  let parts : Array[String] = [self.main]
  let allowed = [
    "http://schemas.openxmlformats.org/officeDocument/2006/relationships/header",
    "http://schemas.openxmlformats.org/officeDocument/2006/relationships/footer",
    "http://schemas.openxmlformats.org/officeDocument/2006/relationships/footnotes",
    "http://schemas.openxmlformats.org/officeDocument/2006/relationships/endnotes",
  ]
  let extra : Array[String] = []
  for rel in self.relationships() {
    if rel.owner == self.main &&
      !rel.external &&
      allowed.contains(rel.kind) &&
      self.opc.names.contains(rel.target.to_lower()) &&
      !extra.contains(rel.target) {
      extra.push(rel.target)
    }
  }
  extra.sort()
  parts.append(extra)
  parts
}

///|
fn validate_template_bindings(bindings : Json?) -> Unit raise @failure.Failure {
  guard bindings is Some(value) else { return }
  guard value is Object(map) else {
    @failure.reject(
      "invalid-option",
      "Template bindings must be a JSON object",
      part="bindings",
      offset=0,
    )
  }
  for key, _ in map {
    for seg in key.split(".") {
      if seg == "__proto__" || seg == "constructor" || seg == "prototype" {
        @failure.reject(
          "forbidden-path",
          "Forbidden segment in template binding '\{key}'",
          part="bindings",
          offset=0,
        )
      }
    }
  }
}

///|
fn wrap_root_blocks(
  source : String,
  root : @xml.Node,
  inner : Array[TplBlock],
) -> Array[TplBlock] {
  let blocks : Array[TplBlock] = []
  if root.start > 0 {
    blocks.push(RawSlice(0, root.start))
  }
  blocks.push(
    Container(
      source[root.start:root.opening_end].to_owned(),
      inner,
      source[root.closing_start:root.end].to_owned(),
    ),
  )
  if source.length() > root.end {
    blocks.push(RawSlice(root.end, source.length()))
  }
  blocks
}

///|
/// Compiles a DOCX session into an immutable template plan without mutating the session.
pub fn Session::compile_template(
  self : Session,
  missing~ : @template.MissingPolicy = @template.MissingPolicy::Error,
  limits~ : @template.TemplateLimits = @template.TemplateLimits::default(),
  bindings? : Json,
) -> DocxTemplatePlan raise @failure.Failure {
  self.check_idle()
  self.check_document_protection()
  limits.validate()
  validate_template_bindings(bindings)
  let document = self.document()
  let source_bytes = self.opc.save(self.replacements(document, self.parts))
  let schema_tokens : Array[@template.TemplateToken] = []
  let stories : Array[CompiledStory] = []
  let mut max_doc_pr_id : Int32 = 0
  let numbering_loaded : Ref[Bool] = { val: false, }
  let numbering_valid : Map[Int32, Bool] = Map([])
  let has_numbering_part : Ref[Bool] = { val: false, }
  let next_frame_id : Ref[Int32] = { val: 1, }
  for part in self.collect_template_story_parts() {
    let part_doc = if part == self.main {
      document
    } else {
      self.part_xml(part)
    }
    let source = part_doc.source()
    let tree = WordTree::new(part_doc)
    let ctx : TplCompileCtx = {
      session: self,
      part,
      tree,
      child_index: tpl_child_index(tree),
      limits,
      schema_tokens,
      field_depth: 0,
      each_depth: 0,
      sdt_lock_depth: 0,
      perm_ids: Set([]),
      max_doc_pr_id,
      numbering_loaded,
      numbering_valid,
      has_numbering_part,
      has_changes: false,
      next_frame_id,
    }
    let root = tree.nodes[0]
    let mut blocks : Array[TplBlock] = []
    if root.uri == word_uri && root.name == "document" {
      if tree.child(0, "body") is Some(body_id) {
        let body = tree.nodes[body_id]
        let inner = ctx.compile_container_children(body_id, source, 0)
        if ctx.has_changes {
          blocks = wrap_root_blocks(source, body, inner)
        }
      }
    } else if root.uri == word_uri &&
      (root.name == "footnotes" || root.name == "endnotes") {
      let entry_name = if root.name == "footnotes" {
        "footnote"
      } else {
        "endnote"
      }
      let mut prev = root.opening_end
      let inner_blocks : Array[TplBlock] = []
      for kid in tree.children[0] {
        let kn = tree.nodes[kid]
        if kn.uri == word_uri &&
          kn.name == entry_name &&
          !["separator", "continuationSeparator"].contains(
            kn.attribute("type", uri=word_uri).unwrap_or(""),
          ) {
          if kn.start > prev {
            inner_blocks.push(RawSlice(prev, kn.start))
          }
          prev = kn.end
          ctx.field_depth = 0
          ctx.each_depth = 0
          ctx.perm_ids.clear()
          let saved = ctx.has_changes
          ctx.has_changes = false
          let entry_inner = ctx.compile_container_children(kid, source, 0)
          if ctx.has_changes {
            let open = source[kn.start:kn.opening_end].to_owned()
            let close = source[kn.closing_start:kn.end].to_owned()
            inner_blocks.push(Container(open, entry_inner, close))
            ctx.has_changes = true
          } else {
            inner_blocks.push(RawSlice(kn.start, kn.end))
            ctx.has_changes = saved
          }
        }
      }
      if ctx.has_changes {
        if root.closing_start > prev {
          inner_blocks.push(RawSlice(prev, root.closing_start))
        }
        blocks = wrap_root_blocks(source, root, inner_blocks)
      }
    } else if root.uri == word_uri && (root.name == "hdr" || root.name == "ftr") {
      let inner = ctx.compile_container_children(0, source, 0)
      if ctx.has_changes {
        blocks = wrap_root_blocks(source, root, inner)
      }
    }
    if ctx.max_doc_pr_id > max_doc_pr_id {
      max_doc_pr_id = ctx.max_doc_pr_id
    }
    stories.push({ part, has_changes: ctx.has_changes, blocks, })
  }
  {
    format: "docx",
    version: 1,
    schema: @template.extract_schema(schema_tokens),
    diagnostics: [],
    missing,
    limits,
    source_bytes,
    stories,
    default_budget: self.opc.budget,
    max_doc_pr_id,
  }
}
