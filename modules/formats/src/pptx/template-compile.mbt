///|
#derive(Eq, ToJson, Debug)
pub(all) struct PptxTemplateSlideBinding {
  slideIndex : Int32
  slidePart : String
  path : String
}

///|
pub extend PptxTemplateSlideBinding with Eq::{equal, not_equal}

///|
pub extend PptxTemplateSlideBinding with ToJson::{to_json}

///|
pub extend PptxTemplateSlideBinding with Debug::{to_repr}

///|
#derive(Eq, ToJson, Debug)
pub(all) struct PptxTemplateImageBinding {
  name : String
  slideIndex : Int32
  slidePart : String
  objectId : String
  objectPath : String
  altText : String
}

///|
pub extend PptxTemplateImageBinding with Eq::{equal, not_equal}

///|
pub extend PptxTemplateImageBinding with ToJson::{to_json}

///|
pub extend PptxTemplateImageBinding with Debug::{to_repr}

///|
#derive(Eq, ToJson, Debug)
pub(all) struct PptxTemplateAnchor {
  slidePart : String
  slideIndex : Int32
  objectPath : String
  paragraphIndex : Int32
  startUtf16 : Int32
  endUtf16 : Int32
  kind : String
}

///|
pub extend PptxTemplateAnchor with Eq::{equal, not_equal}

///|
pub extend PptxTemplateAnchor with ToJson::{to_json}

///|
pub extend PptxTemplateAnchor with Debug::{to_repr}

///|
#derive(ToJson, Debug)
pub(all) struct PptxTemplatePlan {
  source_bytes : Bytes
  schema : Array[@template.TemplateSchemaField]
  slide_bindings : Array[PptxTemplateSlideBinding]
  image_bindings : Array[PptxTemplateImageBinding]
  anchors : Array[PptxTemplateAnchor]
  diagnostics : Array[@template.TemplateDiagnostic]
  missing : @template.MissingPolicy
  limits : @template.TemplateLimits
  output_budget : Int64
}

///|
pub extend PptxTemplatePlan with ToJson::{to_json}

///|
pub extend PptxTemplatePlan with Debug::{to_repr}

///|
priv struct TplLoc {
  part : String
  index : Int32
  path : String
}

///|
priv struct TemplateSchemaAcc {
  fields : Array[@template.TemplateSchemaField]
  index_by_path : Map[String, Int32]
}

///|
priv struct TemplateParagraphGroup {
  children : Array[@xml.Node]
  runs : Array[TemplateRunPiece]
  full_text : String
}

///|
priv struct TemplateRunPiece {
  node : @xml.Node
  rpr_xml : String
  text : String
  start_utf16 : Int32
  end_utf16 : Int32
}

///|
priv struct OpenControlMarker {
  kind : String
  loc : TplLoc
  span : @template.TemplateSpan
}

///|
fn[T] reject_tpl(
  code : String,
  message : String,
  loc : TplLoc,
  start~ : Int32? = None,
  end~ : Int32? = None,
) -> T raise @failure.Failure {
  let anchor = make_pptx_anchor(
    loc.part,
    loc.index,
    loc.path,
    start_utf16=start,
    end_utf16=end,
  )
  @failure.reject(
    code,
    "\{message} \{anchor.stringify()}",
    part=loc.part,
    offset=start.unwrap_or(-1),
  )
}

///|
fn tpl_json_int(value : Json, field : String) -> Int32 raise @failure.Failure {
  match value {
    Number(n, ..) if !n.is_nan() &&
      !n.is_inf() &&
      n.floor() == n &&
      n >= -2147483648.0 &&
      n <= 2147483647.0 => n.to_int()
    _ =>
      @failure.reject(
        "invalid-binding",
        "\{field} must be a 32-bit integer",
        part=field,
        offset=0,
      )
  }
}

///|
fn tpl_validate_loop_path(
  path : String,
  limits : @template.TemplateLimits,
  loc : TplLoc,
) -> Array[String] raise @failure.Failure {
  let trimmed = path.trim().to_owned()
  guard !trimmed.is_empty() && trimmed != "." && trimmed != "this" else {
    reject_tpl("invalid-binding", "Loop requires a named array path", loc)
  }
  let tokens = @template.parse_tokens("{{#each \{trimmed}}}{{/each}}", limits~) catch {
    @failure.Failure(code~, message~, offset~, ..) =>
      reject_tpl(code, message, loc, start=Some(offset))
  }
  match tokens {
    [EachOpen(segments, _), EachClose(_)] if !segments.is_empty() => segments
    _ => reject_tpl("invalid-binding", "Invalid loop path '\{trimmed}'", loc)
  }
}

///|
fn parse_template_bindings(
  bindings : Json?,
  slides : Array[Slide],
  limits : @template.TemplateLimits,
) -> (Array[PptxTemplateSlideBinding], Array[(Int32, String, String)]) raise @failure.Failure {
  let slide_bindings : Array[PptxTemplateSlideBinding] = []
  let raw_images : Array[(Int32, String, String)] = []
  guard bindings is Some(value) else { return (slide_bindings, raw_images) }
  guard value is Object(fields) else {
    @failure.reject(
      "invalid-binding",
      "Template bindings must be a JSON object",
      part="bindings",
      offset=0,
    )
  }
  for key in fields.keys() {
    guard key == "slides" || key == "images" else {
      @failure.reject(
        "invalid-binding",
        "Unknown template bindings key '\{key}'",
        part="bindings.\{key}",
        offset=0,
      )
    }
  }
  if fields.get("slides") is Some(slides_json) {
    guard slides_json is Array(items) else {
      @failure.reject(
        "invalid-binding",
        "bindings.slides must be an array",
        part="bindings.slides",
        offset=0,
      )
    }
    let seen : Set[Int32] = Set([])
    for i, item in items {
      guard item is Object(e) &&
        e.get("slideIndex") is Some(ij) &&
        e.get("path") is Some(String(path)) else {
        @failure.reject(
          "invalid-binding",
          "bindings.slides[\{i}] requires slideIndex and path",
          part="bindings.slides",
          offset=i,
        )
      }
      let idx = tpl_json_int(ij, "bindings.slides[\{i}].slideIndex")
      guard idx >= 1 && idx <= slides.length() else {
        @failure.reject(
          "invalid-slide",
          "bindings.slides[\{i}].slideIndex \{idx} out of range",
          part="bindings.slides",
          offset=idx,
        )
      }
      guard !seen.contains(idx) else {
        @failure.reject(
          "invalid-binding",
          "Duplicate slide loop binding for slideIndex \{idx}",
          part="bindings.slides",
          offset=idx,
        )
      }
      seen.insert(idx)
      let part = slides[idx - 1].tree.part
      let segs = tpl_validate_loop_path(path, limits, {
        part,
        index: idx,
        path: "slide",
      })
      slide_bindings.push({
        slideIndex: idx,
        slidePart: part,
        path: segs.join("."),
      })
    }
  }
  if fields.get("images") is Some(images_json) {
    guard images_json is Array(items) else {
      @failure.reject(
        "invalid-binding",
        "bindings.images must be an array",
        part="bindings.images",
        offset=0,
      )
    }
    for i, item in items {
      guard item is Object(e) &&
        e.get("slideIndex") is Some(ij) &&
        e.get("objectPath") is Some(String(obj_path)) &&
        e.get("name") is Some(String(name)) else {
        @failure.reject(
          "invalid-binding",
          "bindings.images[\{i}] requires slideIndex, objectPath, and name",
          part="bindings.images",
          offset=i,
        )
      }
      let idx = tpl_json_int(ij, "bindings.images[\{i}].slideIndex")
      guard idx >= 1 && idx <= slides.length() else {
        @failure.reject(
          "invalid-slide",
          "bindings.images[\{i}].slideIndex \{idx} out of range",
          part="bindings.images",
          offset=idx,
        )
      }
      let loc : TplLoc = {
        part: slides[idx - 1].tree.part,
        index: idx,
        path: obj_path,
      }
      let tokens = @template.parse_tokens(
        "{{@image \{name.trim().to_owned()}}}",
        limits~,
      ) catch {
        @failure.Failure(code~, message~, offset~, ..) =>
          reject_tpl(code, message, loc, start=Some(offset))
      }
      guard tokens is [Image(validated, _)] else {
        reject_tpl("invalid-binding", "Invalid image name '\{name}'", loc)
      }
      raw_images.push((idx, obj_path, validated))
    }
  }
  (slide_bindings, raw_images)
}

///|
fn tpl_merge_kind(existing : String, incoming : String) -> String {
  for kind in ["image", "array", "object", "bool"] {
    if existing == kind || incoming == kind {
      return kind
    }
  }
  "value"
}

///|
fn TemplateSchemaAcc::add(
  self : TemplateSchemaAcc,
  path : String,
  kind : String,
  required : Bool,
  span : @template.TemplateSpan,
) -> Unit {
  if path.is_empty() {
    return
  }
  match self.index_by_path.get(path) {
    Some(idx) => {
      let existing = self.fields[idx]
      let spans = existing.spans.copy()
      spans.push(span)
      self.fields[idx] = {
        path,
        kind: tpl_merge_kind(existing.kind, kind),
        required: existing.required || required,
        spans,
      }
    }
    None => {
      self.index_by_path[path] = self.fields.length()
      self.fields.push({ path, kind, required, spans: [span], })
    }
  }
}

///|
fn TemplateSchemaAcc::merge_tokens(
  self : TemplateSchemaAcc,
  tokens : Array[@template.TemplateToken],
  scope_prefix : String,
) -> Unit {
  for field in @template.extract_schema(tokens) {
    let full = if scope_prefix.is_empty() {
      field.path
    } else if field.path.is_empty() {
      scope_prefix
    } else {
      "\{scope_prefix}.\{field.path}"
    }
    let fallback = field.spans.get(0).unwrap_or({ startUtf16: 0, endUtf16: 0, })
    let parts = full.split(".").map(s => s.to_owned()).to_array()
    let mut prefix = ""
    for i = 0; i + 1 < parts.length(); i = i + 1 {
      prefix = if prefix.is_empty() {
        parts[i]
      } else {
        "\{prefix}.\{parts[i]}"
      }
      self.add(prefix, "object", field.required, fallback)
    }
    for sp in field.spans {
      self.add(full, field.kind, field.required, sp)
    }
  }
}

///|
fn collect_paragraph_run_groups(
  tree : Tree,
  p_node : @xml.Node,
) -> Array[TemplateParagraphGroup] raise @failure.Failure {
  let groups : Array[TemplateParagraphGroup] = []
  let mut cur_nodes : Array[@xml.Node] = []
  let mut cur_runs : Array[TemplateRunPiece] = []
  let mut cur_buf = StringBuilder()
  let mut cur_offset : Int32 = 0
  let flush = () => {
    if !cur_runs.is_empty() {
      groups.push({
        children: cur_nodes,
        runs: cur_runs,
        full_text: cur_buf.to_string(),
      })
      cur_nodes = []
      cur_runs = []
      cur_buf = StringBuilder()
      cur_offset = 0
    }
  }
  for child in tree.children.get(p_node.id).unwrap_or([]) {
    if child.uri == drawing_uri && child.name == "r" {
      if tree.one(child.id, "t", uri=drawing_uri) is Some(t_node) {
        let rpr_xml = match tree.one(child.id, "rPr", uri=drawing_uri) {
          Some(rpr) => tree.document.source_view(rpr.start, rpr.end).to_owned()
          None => ""
        }
        let text = t_node.text
        let end_utf16 = cur_offset + text.length()
        cur_nodes.push(child)
        cur_runs.push({
          node: child,
          rpr_xml,
          text,
          start_utf16: cur_offset,
          end_utf16,
        })
        cur_buf.write_string(text)
        cur_offset = end_utf16
      } else {
        flush()
      }
    } else if child.uri == drawing_uri &&
      (child.name == "pPr" || child.name == "endParaRPr") {
      continue
    } else {
      flush()
    }
  }
  flush()
  groups
}

///|
fn find_cnvpr_for_node(
  tree : Tree,
  node : @xml.Node,
) -> @xml.Node? raise @failure.Failure {
  let mut cur = node
  let shape_tags = ["sp", "pic", "cxnSp", "grpSp", "graphicFrame"]
  let nv_tags = [
    "nvSpPr", "nvPicPr", "nvCxnSpPr", "nvGrpSpPr", "nvGraphicFramePr",
  ]
  for _ in 0..<64 {
    if cur.uri == presentation_uri && shape_tags.contains(cur.name) {
      for nv_name in nv_tags {
        if tree
          .one(cur.id, nv_name, uri=presentation_uri)
          .bind(nv => tree.one(nv.id, "cNvPr", uri=presentation_uri))
          is Some(cnv) {
          return Some(cnv)
        }
      }
    }
    if cur.parent < 0 {
      break
    }
    cur = tree.nodes[cur.parent]
  }
  None
}

///|
fn node_object_path(
  tree : Tree,
  node : @xml.Node,
  slide_part : String,
  object_paths : Map[String, String],
) -> String raise @failure.Failure {
  match find_cnvpr_for_node(tree, node) {
    Some(cnv) => {
      let id = cnv.attribute("id").unwrap_or("")
      object_paths
      .get("\{slide_part}#\{id}")
      .unwrap_or(if id.is_empty() { "slide" } else { id })
    }
    None =>
      if tree.document.nodes().length() > 0 &&
        tree.document.nodes()[0].name == "notes" {
        "notes"
      } else {
        "slide"
      }
  }
}

///|
fn local_shape_ids(tree : Tree) -> Set[String] {
  let ids : Set[String] = Set([])
  for node in tree.document.nodes() {
    if node.uri == presentation_uri && node.name == "cNvPr" {
      if node.attribute("id") is Some(id) {
        ids.insert(source_identity(id) catch { _ => id })
      }
    }
  }
  ids
}

///|
fn check_slide_timing(
  tree : Tree,
  slide_part : String,
  slide_index : Int32,
  is_looped : Bool,
  object_paths : Map[String, String],
) -> Unit raise @failure.Failure {
  let ids = local_shape_ids(tree)
  let target_attrs = ["spid", "spId", "shapeId", "shapeIdRef"]
  for
    timing in tree.document
    .nodes()
    .filter(n => n.uri == presentation_uri && n.name == "timing") {
    for node in tree.document.subtree(timing.id) {
      for attr in node.attributes {
        if attr.uri.is_empty() && target_attrs.contains(attr.name) {
          let norm = source_identity(attr.value) catch { _ => attr.value }
          let path = object_paths
            .get("\{slide_part}#\{norm}")
            .unwrap_or("timing:\{norm}")
          let loc : TplLoc = { part: slide_part, index: slide_index, path, }
          if is_looped {
            reject_tpl(
              "unremappable-animation",
              "Animation timing targets shape '\{norm}' on looped slide",
              loc,
            )
          }
          if !ids.contains(norm) {
            reject_tpl(
              "unremappable-animation",
              "Animation timing targets missing '\{norm}'",
              loc,
            )
          }
        }
      }
    }
  }
}

///|
fn check_slide_jump_links(
  tree : Tree,
  slide_part : String,
  slide_index : Int32,
  links : ReadOnlyArray[@opc.Relationship],
  all_slide_parts : Set[String],
  looped_slide_parts : Set[String],
  object_paths : Map[String, String],
) -> Unit raise @failure.Failure {
  for node in tree.document.nodes() {
    if node.uri != drawing_uri ||
      !["hlinkClick", "hlinkMouseOver"].contains(node.name) {
      continue
    }
    if !node
      .attribute("action")
      .unwrap_or("")
      .to_lower()
      .contains("hlinksldjump") {
      continue
    }
    let path = node_object_path(tree, node, slide_part, object_paths)
    let loc : TplLoc = { part: slide_part, index: slide_index, path, }
    let rid = node.attribute("id", uri=relationship_uri).unwrap_or("")
    guard !rid.is_empty() else {
      reject_tpl(
        "unresolved-slide-jump", "Slide jump hyperlink lacks r:id", loc,
      )
    }
    match
      links.iter().find_first(rel => rel.owner == tree.part && rel.id == rid) {
      Some(rel) if !rel.external &&
        all_slide_parts.contains(rel.target) &&
        !looped_slide_parts.contains(rel.target) => ()
      Some(rel) =>
        reject_tpl(
          "unresolved-slide-jump",
          "Slide jump target '\{rel.target}' unresolved",
          loc,
        )
      None =>
        reject_tpl(
          "unresolved-slide-jump",
          "Slide jump relationship '\{rid}' missing",
          loc,
        )
    }
  }
}

///|
fn record_image_binding(
  loc : TplLoc,
  obj_id : String,
  name : String,
  alt_text : String,
  paragraph_index : Int32,
  span : @template.TemplateSpan,
  seen : Set[String],
  out_imgs : Array[PptxTemplateImageBinding],
  out_anchors : Array[PptxTemplateAnchor],
) -> Unit {
  let key = "\{loc.part}#\{obj_id}:\{name}"
  if !seen.contains(key) {
    seen.insert(key)
    out_imgs.push({
      name,
      slideIndex: loc.index,
      slidePart: loc.part,
      objectId: obj_id,
      objectPath: loc.path,
      altText: alt_text,
    })
    out_anchors.push({
      slidePart: loc.part,
      slideIndex: loc.index,
      objectPath: loc.path,
      paragraphIndex: paragraph_index,
      startUtf16: span.startUtf16,
      endUtf16: span.endUtf16,
      kind: "image",
    })
  }
}

///|
fn reject_unmatched_close(
  kind : String,
  pending : Array[OpenControlMarker],
  loc : TplLoc,
  span : @template.TemplateSpan,
) -> Unit raise @failure.Failure {
  let tag = if kind == "else" { "{{else}}" } else { "{{/\{kind}}}" }
  let want = if kind == "else" { "if" } else { kind }
  match pending.last() {
    Some(open) if open.kind == want && open.loc.part != loc.part =>
      reject_tpl(
        "cross-slide-block",
        "Template \{tag} spans from slide \{open.loc.index} to slide \{loc.index}",
        open.loc,
        start=Some(open.span.startUtf16),
        end=Some(open.span.endUtf16),
      )
    Some(open) if open.kind == want =>
      reject_tpl(
        "cross-paragraph-block",
        "Template \{tag} crosses paragraph boundary",
        open.loc,
        start=Some(open.span.startUtf16),
        end=Some(open.span.endUtf16),
      )
    _ =>
      reject_tpl(
        "invalid-template",
        "Unmatched \{tag}",
        loc,
        start=Some(span.startUtf16),
        end=Some(span.endUtf16),
      )
  }
}

///|
fn scan_tree_paragraphs(
  tree : Tree,
  slide_part : String,
  slide_index : Int32,
  scope_prefix : String,
  limits : @template.TemplateLimits,
  object_paths : Map[String, String],
  schema_acc : TemplateSchemaAcc,
  anchors : Array[PptxTemplateAnchor],
  image_bindings : Array[PptxTemplateImageBinding],
  seen_images : Set[String],
  pending_opens : Array[OpenControlMarker],
) -> Unit raise @failure.Failure {
  let mut p_idx : Int32 = 0
  for node in tree.document.nodes() {
    if node.uri != drawing_uri || node.name != "p" {
      continue
    }
    let loc : TplLoc = {
      part: slide_part,
      index: slide_index,
      path: node_object_path(tree, node, slide_part, object_paths),
    }
    for group in collect_paragraph_run_groups(tree, node) {
      if !@template.has_template_syntax(group.full_text) {
        continue
      }
      let tokens = @template.parse_tokens(group.full_text, limits~) catch {
        @failure.Failure(code~, message~, offset~, ..) =>
          reject_tpl(code, message, loc, start=Some(offset))
      }
      let local_stack : Array[OpenControlMarker] = []
      for token in tokens {
        match token {
          IfOpen(_, span) => local_stack.push({ kind: "if", loc, span, })
          EachOpen(_, span) => local_stack.push({ kind: "each", loc, span, })
          Else(span) =>
            if local_stack.is_empty() ||
              local_stack[local_stack.length() - 1].kind != "if" {
              reject_unmatched_close("else", pending_opens, loc, span)
            }
          IfClose(span) =>
            if !local_stack.is_empty() &&
              local_stack[local_stack.length() - 1].kind == "if" {
              ignore(local_stack.pop())
            } else {
              reject_unmatched_close("if", pending_opens, loc, span)
            }
          EachClose(span) =>
            if !local_stack.is_empty() &&
              local_stack[local_stack.length() - 1].kind == "each" {
              ignore(local_stack.pop())
            } else {
              reject_unmatched_close("each", pending_opens, loc, span)
            }
          Image(name, span) =>
            if find_cnvpr_for_node(tree, node) is Some(cnv) {
              let id = cnv.attribute("id").unwrap_or("")
              record_image_binding(
                loc,
                id,
                name,
                "{{@image \{name}}}",
                p_idx,
                span,
                seen_images,
                image_bindings,
                anchors,
              )
            }
          _ => ()
        }
      }
      if !local_stack.is_empty() {
        pending_opens.append(local_stack)
        continue
      }
      ignore(
        @template.parse_template(group.full_text, limits~) catch {
          @failure.Failure(code~, message~, offset~, ..) =>
            reject_tpl(code, message, loc, start=Some(offset))
        },
      )
      schema_acc.merge_tokens(tokens, scope_prefix)
      anchors.push({
        slidePart: slide_part,
        slideIndex: slide_index,
        objectPath: loc.path,
        paragraphIndex: p_idx,
        startUtf16: 0,
        endUtf16: group.full_text.length(),
        kind: "text",
      })
    }
    p_idx += 1
  }
}

///|
fn scan_shape_image_attributes(
  tree : Tree,
  slide_part : String,
  slide_index : Int32,
  scope_prefix : String,
  limits : @template.TemplateLimits,
  object_paths : Map[String, String],
  schema_acc : TemplateSchemaAcc,
  anchors : Array[PptxTemplateAnchor],
  image_bindings : Array[PptxTemplateImageBinding],
  seen_images : Set[String],
) -> Unit raise @failure.Failure {
  for node in tree.document.nodes() {
    if node.uri != presentation_uri || node.name != "cNvPr" {
      continue
    }
    let obj_id = node.attribute("id").unwrap_or("")
    let loc : TplLoc = {
      part: slide_part,
      index: slide_index,
      path: object_paths.get("\{slide_part}#\{obj_id}").unwrap_or(obj_id),
    }
    for attr_name in ["descr", "title", "name"] {
      if node.attribute(attr_name) is Some(attr_val) &&
        @template.has_template_syntax(attr_val) {
        let tokens = @template.parse_tokens(attr_val, limits~) catch {
          @failure.Failure(code~, message~, offset~, ..) =>
            reject_tpl(code, message, loc, start=Some(offset))
        }
        schema_acc.merge_tokens(tokens, scope_prefix)
        for token in tokens {
          if token is Image(name, span) {
            record_image_binding(
              loc, obj_id, name, attr_val, -1, span, seen_images, image_bindings,
              anchors,
            )
          }
        }
      }
    }
  }
}

///|
/// Compiles a read-only PPTX template `Session` into an immutable
/// `PptxTemplatePlan` without mutating the session.
///
/// `bindings.slides` uses 1-based `slideIndex` values matching `extract_blocks`
/// and `render_target`. `bindings.images` accepts
/// `{ slideIndex, objectPath, name }` entries matching an object's P28 path,
/// `id`, or `cNvPr/@name`.
pub fn Session::compile_template(
  self : Session,
  missing~ : @template.MissingPolicy = @template.MissingPolicy::Error,
  limits~ : @template.TemplateLimits = @template.TemplateLimits::default(),
  bindings? : Json,
) -> PptxTemplatePlan raise @failure.Failure {
  self.check()
  self.check_idle()
  limits.validate()
  let saved_input_group = self.input_group
  defer {
    self.input_group = saved_input_group
  }
  let source_bytes = self.save(self.revision)
  let (slide_bindings, raw_images) = parse_template_bindings(
    bindings,
    self.slides,
    limits,
  )
  let loop_path_by_index : Map[Int32, String] = Map([])
  let looped_slide_parts : Set[String] = Set([])
  let anchors : Array[PptxTemplateAnchor] = []
  let schema_acc : TemplateSchemaAcc = { fields: [], index_by_path: Map([]), }
  for b in slide_bindings {
    loop_path_by_index[b.slideIndex] = b.path
    looped_slide_parts.insert(b.slidePart)
    schema_acc.add(b.path, "array", true, {
      startUtf16: 0,
      endUtf16: b.path.length(),
    })
    anchors.push({
      slidePart: b.slidePart,
      slideIndex: b.slideIndex,
      objectPath: "slide",
      paragraphIndex: -1,
      startUtf16: 0,
      endUtf16: 0,
      kind: "slide-loop",
    })
  }
  let all_slide_parts : Set[String] = Set([])
  for slide in self.slides {
    all_slide_parts.insert(slide.tree.part)
  }
  let links = self.relationships()
  let image_bindings : Array[PptxTemplateImageBinding] = []
  let seen_images : Set[String] = Set([])
  let pending_opens : Array[OpenControlMarker] = []
  let notes_kind = relationship_uri + "/notesSlide"
  for i, slide in self.slides {
    let idx = i + 1
    let part = slide.tree.part
    let scope = loop_path_by_index.get(idx).unwrap_or("")
    let paths = slide_object_paths(slide)
    check_slide_timing(
      slide.tree,
      part,
      idx,
      loop_path_by_index.contains(idx),
      paths,
    )
    check_slide_jump_links(
      slide.tree,
      part,
      idx,
      links,
      all_slide_parts,
      looped_slide_parts,
      paths,
    )
    scan_shape_image_attributes(
      slide.tree,
      part,
      idx,
      scope,
      limits,
      paths,
      schema_acc,
      anchors,
      image_bindings,
      seen_images,
    )
    scan_tree_paragraphs(
      slide.tree,
      part,
      idx,
      scope,
      limits,
      paths,
      schema_acc,
      anchors,
      image_bindings,
      seen_images,
      pending_opens,
    )
    for rel in links {
      if rel.owner == part && !rel.external && rel.kind == notes_kind {
        let notes_tree = Tree::new(rel.target, self.part_document(rel.target))
        check_slide_jump_links(
          notes_tree, part, idx, links, all_slide_parts, looped_slide_parts, paths,
        )
        scan_tree_paragraphs(
          notes_tree, part, idx, scope, limits, paths, schema_acc, anchors, image_bindings,
          seen_images, pending_opens,
        )
      }
    }
  }
  if !pending_opens.is_empty() {
    let first = pending_opens[0]
    reject_tpl(
      "invalid-template",
      "Unclosed template block '{{#\{first.kind}}}'",
      first.loc,
      start=Some(first.span.startUtf16),
      end=Some(first.span.endUtf16),
    )
  }
  for (idx, target_ref, name) in raw_images {
    let slide = self.slides[idx - 1]
    let part = slide.tree.part
    let paths = slide_object_paths(slide)
    let matched = slide.objects
      .iter()
      .find_first(obj => {
        obj.source.tree.part == part &&
        (
          paths.get(obj.id) == Some(target_ref) ||
          obj.id == target_ref ||
          obj.name == target_ref
        )
      })
    guard matched is Some(obj) else {
      reject_tpl("invalid-binding", "Image target '\{target_ref}' not found", {
        part,
        index: idx,
        path: target_ref,
      })
    }
    let obj_id = object_local_id(obj)
    let loc : TplLoc = {
      part,
      index: idx,
      path: paths.get(obj.id).unwrap_or(obj_id),
    }
    record_image_binding(
      loc,
      obj_id,
      name,
      obj.name,
      -1,
      { startUtf16: 0, endUtf16: 0, },
      seen_images,
      image_bindings,
      anchors,
    )
    let full = match loop_path_by_index.get(idx) {
      Some(scope) if !scope.is_empty() => "\{scope}.\{name}"
      _ => name
    }
    schema_acc.add(full, "image", true, {
      startUtf16: 0,
      endUtf16: name.length(),
    })
  }
  {
    source_bytes,
    schema: schema_acc.fields,
    slide_bindings,
    image_bindings,
    anchors,
    diagnostics: [],
    missing,
    limits,
    output_budget: self.budget.output_bytes.min(
      limits.maxOutputBytes.to_int64(),
    ),
  }
}
