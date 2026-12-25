///|
fn[T] tpl_reject(
  code : String,
  message : String,
  part : String,
  path : Array[Int32],
  start_utf16 : Int32,
  end_utf16 : Int32,
) -> T raise @failure.Failure {
  let path_str = path.map(i => i.to_string()).join("/")
  @failure.reject(
    code,
    "\{message} [part=\{part}, path=\{path_str}, startUtf16=\{start_utf16}, endUtf16=\{end_utf16}]",
    part~,
    offset=start_utf16,
  )
}

///|
fn tpl_token_span(tok : @template.TemplateToken) -> @template.TemplateSpan {
  match tok {
    Text(_, s)
    | Value(_, _, s)
    | Image(_, s)
    | IfOpen(_, s)
    | Else(s)
    | IfClose(s)
    | EachOpen(_, s)
    | EachClose(s) => s
  }
}

///|
fn tpl_child_index(tree : WordTree) -> Map[Int32, Int32] {
  let index : Map[Int32, Int32] = Map([])
  for _, kids in tree.children {
    for i, kid in kids {
      index[kid] = i
    }
  }
  index
}

///|
fn tpl_node_path(
  tree : WordTree,
  child_index : Map[Int32, Int32],
  id : Int32,
) -> Array[Int32] {
  let rev : Array[Int32] = []
  let mut cur = id
  while cur > 0 {
    rev.push(child_index.get(cur).unwrap_or(0))
    cur = tree.nodes[cur].parent
  }
  rev.rev()
}

///|
fn tpl_t_open_preserve(source : String, node : @xml.Node) -> String {
  let end = if node.empty { node.opening_end - 2 } else { node.opening_end - 1 }
  let raw = source[node.start:end].to_owned()
  if raw.contains("xml:space=") {
    raw + ">"
  } else {
    raw + " xml:space=\"preserve\">"
  }
}

///|
fn tpl_extract_rpr(tree : WordTree, source : String, run_id : Int32) -> String {
  tree
  .child(run_id, "rPr")
  .map(id => source[tree.nodes[id].start:tree.nodes[id].end].to_owned())
  .unwrap_or("")
}

///|
fn tpl_single_control_token(
  tokens : Array[@template.TemplateToken],
) -> @template.TemplateToken? {
  let mut found : @template.TemplateToken? = None
  for tok in tokens {
    match tok {
      Text(t, _) => if !t.trim().is_empty() { return None }
      IfOpen(_, _) | Else(_) | IfClose(_) | EachOpen(_, _) | EachClose(_) =>
        if found is Some(_) {
          return None
        } else {
          found = Some(tok)
        }
      Value(_, _, _) | Image(_, _) => return None
    }
  }
  found
}

///|
fn tpl_has_non_text_structure(tree : WordTree, p_id : Int32) -> Bool {
  tree
  .descendants(p_id)
  .any(kid => {
    let n = tree.nodes[kid]
    n.uri == word_uri &&
    [
      "sectPr", "drawing", "pict", "object", "tbl", "footnoteReference", "endnoteReference",
      "fldSimple",
    ].contains(n.name)
  })
}

///|
fn tpl_push_block(
  stack : Array[TplOpenFrame],
  root : Array[TplBlock],
  block : TplBlock,
) -> Unit {
  if stack.is_empty() {
    root.push(block)
    return
  }
  match stack[stack.length() - 1] {
    OpenIf(_, then_b, else_b, in_else, _, _, _) =>
      if in_else {
        else_b.push(block)
      } else {
        then_b.push(block)
      }
    OpenEach(_, body_b, _, _, _) => body_b.push(block)
  }
}

///|
fn tpl_first_seg_for(segs : Array[TplSeg], offset : Int32) -> Int32 {
  for i, seg in segs {
    if offset >= seg.start_utf16 && offset < seg.end_utf16 {
      return i
    }
  }
  0
}

///|
fn tpl_check_span_guards(
  part : String,
  path : Array[Int32],
  segs : Array[TplSeg],
  field_markers : Array[Int32],
  prot_markers : Array[Int32],
  span : @template.TemplateSpan,
) -> Unit raise @failure.Failure {
  for m in field_markers {
    if m > span.startUtf16 && m < span.endUtf16 {
      tpl_reject(
        "protected-content",
        "Template tag crosses Word field boundary",
        part,
        path,
        span.startUtf16,
        span.endUtf16,
      )
    }
  }
  for m in prot_markers {
    if m > span.startUtf16 && m < span.endUtf16 {
      tpl_reject(
        "protected-content",
        "Template tag crosses protected region boundary",
        part,
        path,
        span.startUtf16,
        span.endUtf16,
      )
    }
  }
  for seg in segs {
    if seg.end_utf16 <= span.startUtf16 || seg.start_utf16 >= span.endUtf16 {
      continue
    }
    if seg.in_field {
      tpl_reject(
        "protected-content",
        "Template tag inside Word field",
        part,
        path,
        span.startUtf16,
        span.endUtf16,
      )
    }
    if !seg.protected_reason.is_empty() {
      tpl_reject(
        "protected-content",
        "Template tag inside " + seg.protected_reason,
        part,
        path,
        span.startUtf16,
        span.endUtf16,
      )
    }
  }
}

///|
fn TplCompileCtx::sdt_lock_reason(
  self : TplCompileCtx,
  sdt_id : Int32,
) -> String {
  match self.tree.content_control(sdt_id) {
    Some(ctrl) if !ctrl.can_fill() => "locked content control"
    _ =>
      match
        self.tree.child(sdt_id, "sdtPr").bind(pr => self.tree.value(pr, "lock")) {
        Some("contentLocked") | Some("sdtContentLocked") =>
          "locked content control"
        _ => ""
      }
  }
}

///|
fn tpl_parse_missing_policy(
  raw : String,
) -> @template.MissingPolicy raise @failure.Failure {
  match raw {
    "error" => @template.MissingPolicy::Error
    "empty" => @template.MissingPolicy::Empty
    _ =>
      @failure.reject(
        "invalid-option", "Template missing policy must be 'error' or 'empty'",
      )
  }
}

///|
/// Bridge-friendly wrapper around `Session::compile_template` using scalar options
/// so callers outside `wasmoffice/formats` do not depend on internal template types.
pub fn Session::compile_template_options(
  self : Session,
  missing? : String,
  max_depth? : Int32,
  max_expanded_units? : Int32,
  max_decoded_image_bytes? : Int32,
  max_output_bytes? : Int32,
  bindings? : Json,
) -> DocxTemplatePlan raise @failure.Failure {
  let policy = match missing {
    Some(raw) => tpl_parse_missing_policy(raw)
    None => @template.MissingPolicy::Error
  }
  let defaults = @template.TemplateLimits::default()
  let limits : @template.TemplateLimits = {
    maxDepth: max_depth.unwrap_or(defaults.maxDepth),
    maxExpandedUnits: max_expanded_units.unwrap_or(defaults.maxExpandedUnits),
    maxDecodedImageBytes: max_decoded_image_bytes.unwrap_or(
      defaults.maxDecodedImageBytes,
    ),
    maxOutputBytes: max_output_bytes.unwrap_or(defaults.maxOutputBytes),
  }
  self.compile_template(missing=policy, limits~, bindings?)
}

///|
/// Bridge-friendly wrapper around `DocxTemplatePlan::generate` returning JSON diagnostics
/// so callers outside `wasmoffice/formats` do not depend on internal template types.
pub fn DocxTemplatePlan::generate_options(
  self : DocxTemplatePlan,
  data : Json,
  images~ : Map[String, Bytes] = Map([]),
  budget? : @archive.Budget,
  missing? : String,
  timezone_offset_minutes~ : Int32 = 0,
  default_date~ : String = "",
) -> (Bytes, Json) raise @failure.Failure {
  let policy : @template.MissingPolicy? = match missing {
    Some(raw) => Some(tpl_parse_missing_policy(raw))
    None => None
  }
  let (bytes, diagnostics) = self.generate(
    data,
    images~,
    budget?,
    missing?=policy,
    timezone_offset_minutes~,
    default_date~,
  )
  (bytes, ToJson::to_json(diagnostics))
}
