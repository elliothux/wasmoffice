///|
priv struct TplGenState {
  ctx : @template.TemplateContext
  images : Map[String, Bytes]
  opc : @opc.Package
  max_out : Int64
  mut total_out : Int64
  mut next_doc_pr_id : Int32
  image_cache : Map[String, (String, Int32, Int32)]
  new_media : Map[String, Bytes]
  new_rels : Map[String, Array[(String, String)]]
  new_ext_types : Map[String, String]
  replacements : Map[String, Bytes]
  mut cur_part : String
  mut cur_source : String
}

///|
fn tpl_xml_escape(text : String) -> String {
  let out = StringBuilder()
  for i = 0; i < text.length(); i = i + 1 {
    match text[i].to_int() {
      38 => out.write_string("&amp;")
      60 => out.write_string("&lt;")
      62 => out.write_string("&gt;")
      34 => out.write_string("&quot;")
      39 => out.write_string("&apos;")
      _ => out.write_stringview(text[i:i + 1])
    }
  }
  out.to_string()
}

///|
fn TplGenState::append_raw(
  self : TplGenState,
  out : StringBuilder,
  text : String,
  path : Array[Int32],
  span : @template.TemplateSpan,
) -> Unit raise @failure.Failure {
  let next = self.total_out + text.length().to_int64() * 2L
  if next > self.max_out * 2L {
    tpl_reject(
      "limit-exceeded",
      "Output exceeds byte limit",
      self.cur_part,
      path,
      span.startUtf16,
      span.endUtf16,
    )
  }
  self.total_out = next
  out.write_string(text)
}

///|
fn TplGenState::write_value_xml(
  self : TplGenState,
  out : StringBuilder,
  text : String,
  t_open : String,
  t_close : String,
  br_xml : String,
  path : Array[Int32],
  span : @template.TemplateSpan,
) -> Unit raise @failure.Failure {
  guard @xml.valid_text(text) else {
    tpl_reject(
      "invalid-data",
      "Invalid XML char in value",
      self.cur_part,
      path,
      span.startUtf16,
      span.endUtf16,
    )
  }
  let lines = text.split("\n").to_array()
  for i, lv in lines {
    if i > 0 {
      self.append_raw(out, t_close + br_xml + t_open, path, span)
    }
    let line = lv.to_owned()
    let clean = if line.has_suffix("\r") {
      line[:line.length() - 1].to_owned()
    } else {
      line
    }
    self.append_raw(out, tpl_xml_escape(clean), path, span)
  }
}

///|
fn TplGenState::warn_or_reject_missing(
  self : TplGenState,
  code : String,
  field : String,
  msg : String,
  path : Array[Int32],
  span : @template.TemplateSpan,
) -> Unit raise @failure.Failure {
  match self.ctx.missing {
    Error =>
      tpl_reject(
        code,
        "\{msg} '\{field}'",
        self.cur_part,
        path,
        span.startUtf16,
        span.endUtf16,
      )
    Empty =>
      self.ctx.diagnostics.push({
        code,
        severity: "warning",
        field,
        message: "\{msg}: '\{field}'",
        startUtf16: span.startUtf16,
        endUtf16: span.endUtf16,
      })
  }
}

///|
fn TplGenState::resolve_str(
  self : TplGenState,
  vpath : Array[String],
  fmt : @template.TemplateFormatSpec?,
  path : Array[Int32],
  span : @template.TemplateSpan,
) -> String raise @failure.Failure {
  if vpath.any(s => s == "__proto__" || s == "constructor" || s == "prototype") {
    tpl_reject(
      "forbidden-path",
      "Forbidden template path",
      self.cur_part,
      path,
      span.startUtf16,
      span.endUtf16,
    )
  }
  match self.ctx.resolve(vpath) {
    None => {
      self.warn_or_reject_missing(
        "missing-field",
        if vpath.is_empty() {
          "."
        } else {
          vpath.join(".")
        },
        "Missing template field",
        path,
        span,
      )
      ""
    }
    Some(val) =>
      self.ctx.format_value(val, fmt, span) catch {
        err => tpl_fail(err, self.cur_part, path, span)
      }
  }
}

///|
fn TplGenState::allocate_image(
  self : TplGenState,
  name : String,
  path : Array[Int32],
  span : @template.TemplateSpan,
) -> (String, Int32, Int32)? raise @failure.Failure {
  guard self.images.get(name) is Some(bytes) else {
    self.warn_or_reject_missing(
      "missing-image", name, "Missing template image", path, span,
    )
    return None
  }
  let (ext, ctype, iw, ih) = @image.type_info(bytes) catch {
    err => tpl_fail(err, self.cur_part, path, span)
  }
  @image.check_decoded_byte_budget(
    bytes,
    self.ctx.limits.maxDecodedImageBytes,
    name,
  ) catch {
    err => tpl_fail(err, self.cur_part, path, span)
  }
  if bytes.length().to_int64() > self.max_out {
    tpl_reject(
      "limit-exceeded",
      "Image exceeds output budget",
      self.cur_part,
      path,
      span.startUtf16,
      span.endUtf16,
    )
  }
  let key = self.cur_part + "\u0000" + name
  if self.image_cache.get(key) is Some(cached) {
    return Some(cached)
  }
  let existing : ReadOnlyArray[@opc.Relationship] = self.opc.relationships_for(
    self.cur_part,
  ) catch {
    _ => []
  }
  let pending = self.new_rels.get(self.cur_part).unwrap_or([])
  for seq = 1; seq <= 16384; seq = seq + 1 {
    let rid = "tplImg\{seq}"
    let mpath = "word/media/tpl_image_\{seq}.\{ext}"
    if !existing.iter().any(r => r.id == rid) &&
      !pending.any(p => p.0 == rid) &&
      !self.opc.names.contains(mpath.to_lower()) &&
      !self.new_media.contains(mpath) {
      self.new_media[mpath] = bytes
      self.new_rels.get_or_init(self.cur_part, () => []).push((rid, mpath))
      self.new_ext_types[ext] = ctype
      self.image_cache[key] = (rid, iw, ih)
      return Some((rid, iw, ih))
    }
  }
  tpl_reject(
    "limit-exceeded",
    "Image identities exhausted",
    self.cur_part,
    path,
    span.startUtf16,
    span.endUtf16,
  )
}

///|
fn TplGenState::render_drawing_patch(
  self : TplGenState,
  dp : TplDrawingPatch,
) -> String raise @failure.Failure {
  guard self.allocate_image(dp.image_name, dp.path, dp.span)
    is Some((rid, iw, ih)) else {
    return self.cur_source[dp.start:dp.end].to_owned()
  }
  let (ir, br) = (
    iw.to_double() / ih.to_double(),
    dp.box_cx.to_double() / dp.box_cy.to_double(),
  )
  let (cx, cy) = if ir >= br {
    (dp.box_cx, (dp.box_cx.to_double() / ir).round().to_int64().max(1L))
  } else {
    ((dp.box_cy.to_double() * ir).round().to_int64().max(1L), dp.box_cy)
  }
  let sorted = dp.edits.copy()
  sorted.sort_by((a, b) => a.0.compare(b.0))
  let out = StringBuilder()
  let mut cur = dp.start
  for (s, e, kind) in sorted {
    if s > cur {
      out.write_stringview(self.cur_source[cur:s])
    }
    match kind {
      0 => ()
      1 => out.write_string(cx.to_string())
      2 => out.write_string(cy.to_string())
      _ => out.write_string(tpl_xml_escape(rid))
    }
    cur = e
  }
  if dp.end > cur {
    out.write_stringview(self.cur_source[cur:dp.end])
  }
  out.to_string()
}

///|
priv struct PendingTplRun {
  seg : TplSeg
  buf : StringBuilder
}

///|
fn TplGenState::flush_pending_run(
  self : TplGenState,
  out : StringBuilder,
  pending : Ref[PendingTplRun?],
  path : Array[Int32],
  span : @template.TemplateSpan,
) -> Unit raise @failure.Failure {
  if pending.val is Some(run) {
    pending.val = None
    self.emit_run_value(out, run.seg, run.buf.to_string(), path, span)
  }
}

///|
fn TplGenState::push_pending_run(
  self : TplGenState,
  out : StringBuilder,
  pending : Ref[PendingTplRun?],
  seg : TplSeg,
  value : String,
  path : Array[Int32],
  span : @template.TemplateSpan,
) -> Unit raise @failure.Failure {
  if value.is_empty() {
    return
  }
  match pending.val {
    Some(cur) if cur.seg.r_qualified == seg.r_qualified &&
      cur.seg.rpr_xml == seg.rpr_xml &&
      cur.seg.t_qualified == seg.t_qualified &&
      cur.seg.t_open_preserve == seg.t_open_preserve =>
      cur.buf.write_string(value)
    _ => {
      self.flush_pending_run(out, pending, path, span)
      let buf = StringBuilder()
      buf.write_string(value)
      pending.val = Some({ seg, buf, })
    }
  }
}

///|
fn TplGenState::emit_run_value(
  self : TplGenState,
  out : StringBuilder,
  seg : TplSeg,
  value : String,
  path : Array[Int32],
  span : @template.TemplateSpan,
) -> Unit raise @failure.Failure {
  let br_xml = "<" +
    seg.t_qualified[:seg.t_qualified.length() - 1].to_owned() +
    "br/>"
  self.append_raw(
    out,
    "<\{seg.r_qualified}>\{seg.rpr_xml}\{seg.t_open_preserve}",
    path,
    span,
  )
  self.write_value_xml(
    out,
    value,
    seg.t_open_preserve,
    "</\{seg.t_qualified}>",
    br_xml,
    path,
    span,
  )
  self.append_raw(out, "</\{seg.t_qualified}></\{seg.r_qualified}>", path, span)
}

///|
fn TplGenState::render_inline_items(
  self : TplGenState,
  out : StringBuilder,
  pending : Ref[PendingTplRun?],
  p : TplParagraphData,
  items : Array[TplInlineItem],
  depth : Int32,
) -> Unit raise @failure.Failure {
  for item in items {
    match item {
      InlineSlice(s, e) =>
        for seg in p.segs {
          if seg.end_utf16 <= s || seg.start_utf16 >= e {
            continue
          }
          let ls = (s - seg.start_utf16).max(0)
          let le = (e - seg.start_utf16).min(seg.text.length())
          if ls < le {
            self.push_pending_run(
              out,
              pending,
              seg,
              seg.text[ls:le].to_owned(),
              p.path,
              { startUtf16: s, endUtf16: e, },
            )
          }
        }
      InlineEscaped(text, sp, first) =>
        self.push_pending_run(out, pending, p.segs[first], text, p.path, sp)
      InlineValue(vp, fmt, sp, first) =>
        self.push_pending_run(
          out,
          pending,
          p.segs[first],
          self.resolve_str(vp, fmt, p.path, sp),
          p.path,
          sp,
        )
      InlineImage(name, sp, first) => {
        self.flush_pending_run(out, pending, p.path, sp)
        self.ctx.spend_unit() catch {
          err => tpl_fail(err, self.cur_part, p.path, sp)
        }
        if self.allocate_image(name, p.path, sp) is Some((rid, iw, ih)) {
          let (nw, nh) = (iw.to_double() * 0.75, ih.to_double() * 0.75)
          let sc = (144.0 / nw).min(144.0 / nh).min(1.0)
          let id = self.next_doc_pr_id
          self.next_doc_pr_id += 1
          let rq = p.segs[first].r_qualified
          self.append_raw(
            out,
            "<\{rq}>\{picture_markup(id, rid, (nw * sc).max(0.1), (nh * sc).max(0.1))}</\{rq}>",
            p.path,
            sp,
          )
        }
      }
      InlineIf(expr, th, el, sp) => {
        if depth + 1 > self.ctx.limits.maxDepth {
          tpl_reject(
            "limit-exceeded",
            "Max depth exceeded",
            self.cur_part,
            p.path,
            sp.startUtf16,
            sp.endUtf16,
          )
        }
        let cond = self.ctx.eval_bool(expr, sp) catch {
          err => tpl_fail(err, self.cur_part, p.path, sp)
        }
        self.render_inline_items(
          out,
          pending,
          p,
          if cond {
            th
          } else {
            el
          },
          depth + 1,
        )
      }
      InlineEach(ep, body, sp) => {
        if depth + 1 > self.ctx.limits.maxDepth {
          tpl_reject(
            "limit-exceeded",
            "Max depth exceeded",
            self.cur_part,
            p.path,
            sp.startUtf16,
            sp.endUtf16,
          )
        }
        self.render_each(ep, p.path, sp, () => {
          self.render_inline_items(out, pending, p, body, depth + 1)
        })
      }
    }
  }
}

///|
fn TplGenState::render_each(
  self : TplGenState,
  epath : Array[String],
  path : Array[Int32],
  span : @template.TemplateSpan,
  units~ : Int32 = 1,
  body : () -> Unit raise @failure.Failure,
) -> Unit raise @failure.Failure {
  if epath.any(s => s == "__proto__" || s == "constructor" || s == "prototype") {
    tpl_reject(
      "forbidden-path",
      "Forbidden template path",
      self.cur_part,
      path,
      span.startUtf16,
      span.endUtf16,
    )
  }
  match self.ctx.resolve(epath) {
    None =>
      self.warn_or_reject_missing(
        "missing-field",
        if epath.is_empty() {
          "."
        } else {
          epath.join(".")
        },
        "Missing array field",
        path,
        span,
      )
    Some(Null) => ()
    Some(Array(items)) =>
      for item in items {
        self.ctx.spend_unit(count=units) catch {
          err => tpl_fail(err, self.cur_part, path, span)
        }
        self.ctx.scopes.push(item)
        defer ignore(self.ctx.scopes.pop())
        body()
      }
    Some(_) =>
      tpl_reject(
        "invalid-type",
        "Expected array for #each",
        self.cur_part,
        path,
        span.startUtf16,
        span.endUtf16,
      )
  }
}

///|
fn TplGenState::render_paragraph(
  self : TplGenState,
  out : StringBuilder,
  p : TplParagraphData,
  depth : Int32,
) -> Unit raise @failure.Failure {
  let z : @template.TemplateSpan = { startUtf16: 0, endUtf16: 0, }
  if p.rebuild_runs {
    self.append_raw(out, p.p_open + p.ppr_xml, p.path, z)
    let pending : Ref[PendingTplRun?] = { val: None, }
    self.render_inline_items(out, pending, p, p.items, depth)
    self.flush_pending_run(out, pending, p.path, z)
    self.append_raw(out, p.p_close, p.path, z)
    return
  }
  let seg_edits : Array[Array[(Int32, Int32, String)]] = Array::makei(
    p.segs.length(),
    _ => [],
  )
  for item in p.items {
    let (sp, repl) = match item {
      InlineValue(vp, fmt, sp, _) => (sp, self.resolve_str(vp, fmt, p.path, sp))
      InlineEscaped(text, sp, _) => (sp, text)
      _ => continue
    }
    let mut inserted = false
    for i, seg in p.segs {
      if seg.end_utf16 <= sp.startUtf16 || seg.start_utf16 >= sp.endUtf16 {
        continue
      }
      seg_edits[i].push(
        (
          (sp.startUtf16 - seg.start_utf16).max(0),
          (sp.endUtf16 - seg.start_utf16).min(seg.text.length()),
          if !inserted {
            repl
          } else {
            ""
          },
        ),
      )
      inserted = true
    }
  }
  let patches : Array[(Int32, Int32, String)] = []
  for i, edits in seg_edits {
    if edits.is_empty() {
      continue
    }
    let seg = p.segs[i]
    let br_xml = "<" +
      seg.t_qualified[:seg.t_qualified.length() - 1].to_owned() +
      "br/>"
    let t_close = "</\{seg.t_qualified}>"
    let tb = StringBuilder()
    tb.write_string(seg.t_open_preserve)
    let mut pos = 0
    for (ls, le, repl) in edits {
      if ls > pos {
        tb.write_string(tpl_xml_escape(seg.text[pos:ls].to_owned()))
      }
      self.write_value_xml(
        tb,
        repl,
        seg.t_open_preserve,
        t_close,
        br_xml,
        p.path,
        { startUtf16: ls, endUtf16: le, },
      )
      pos = le
    }
    if pos < seg.text.length() {
      tb.write_string(tpl_xml_escape(seg.text[pos:].to_owned()))
    }
    tb.write_string(t_close)
    patches.push((seg.t_start, seg.t_end, tb.to_string()))
  }
  for dp in p.drawing_patches {
    patches.push((dp.start, dp.end, self.render_drawing_patch(dp)))
  }
  for (s, e, sub) in p.sub_patches {
    let sb = StringBuilder()
    self.render_blocks(sb, sub, 0)
    patches.push((s, e, sb.to_string()))
  }
  patches.sort_by((a, b) => a.0.compare(b.0))
  let mut cur = p.start
  for (s, e, xml) in patches {
    if s > cur {
      self.append_raw(out, self.cur_source[cur:s].to_owned(), p.path, z)
    }
    self.append_raw(out, xml, p.path, z)
    cur = e
  }
  if p.end > cur {
    self.append_raw(out, self.cur_source[cur:p.end].to_owned(), p.path, z)
  }
}

///|
fn TplGenState::render_blocks(
  self : TplGenState,
  out : StringBuilder,
  blocks : Array[TplBlock],
  depth : Int32,
) -> Unit raise @failure.Failure {
  let z : @template.TemplateSpan = { startUtf16: 0, endUtf16: 0, }
  for block in blocks {
    match block {
      RawSlice(s, e) =>
        self.append_raw(out, self.cur_source[s:e].to_owned(), [], z)
      Paragraph(p) => self.render_paragraph(out, p, depth)
      Container(open, inner, close) => {
        self.append_raw(out, open, [], z)
        self.render_blocks(out, inner, depth)
        self.append_raw(out, close, [], z)
      }
      IfBlock(expr, th, el, sp, path) => {
        if depth + 1 > self.ctx.limits.maxDepth {
          tpl_reject(
            "limit-exceeded",
            "Max depth exceeded",
            self.cur_part,
            path,
            sp.startUtf16,
            sp.endUtf16,
          )
        }
        let cond = self.ctx.eval_bool(expr, sp) catch {
          err => tpl_fail(err, self.cur_part, path, sp)
        }
        self.render_blocks(out, if cond { th } else { el }, depth + 1)
      }
      EachBlock(ep, body, sp, path) => {
        if depth + 1 > self.ctx.limits.maxDepth {
          tpl_reject(
            "limit-exceeded",
            "Max depth exceeded",
            self.cur_part,
            path,
            sp.startUtf16,
            sp.endUtf16,
          )
        }
        let units = body
          .filter(b => {
            match b {
              RawSlice(s, e) => !self.cur_source[s:e].trim().is_empty()
              _ => true
            }
          })
          .length()
          .max(1)
        self.render_each(ep, path, sp, units~, () => {
          self.render_blocks(out, body, depth + 1)
        })
      }
    }
  }
}

///|
fn TplGenState::apply_image_package_updates(
  self : TplGenState,
  budget : @archive.Budget,
) -> Unit raise @failure.Failure {
  let rel_uri = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
  let mut created_rels = false
  for owner, additions in self.new_rels {
    let segs = owner.split("/").to_array()
    let dir = segs[:segs.length() - 1].map(s => s.to_owned()).join("/")
    let raw = (if dir.is_empty() { "" } else { dir + "/" }) +
      "_rels/" +
      segs.last().unwrap().to_owned() +
      ".rels"
    let rpath = self.opc.names.get(raw.to_lower()).unwrap_or(raw)
    let add = additions
      .map(p => {
        let target = if dir == "word" && p.1.has_prefix("word/") {
          p.1[5:].to_owned()
        } else {
          "/\{p.1}"
        }
        "<Relationship xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\" Id=\"\{tpl_xml_escape(p.0)}\" Type=\"\{rel_uri}/image\" Target=\"\{tpl_xml_escape(target)}\"/>"
      })
      .join("")
    let updated = if self.opc.names.contains(rpath.to_lower()) {
      append_part_xml(self.opc.xml(rpath), add).0
    } else {
      created_rels = true
      @xml.Document::parse(
        @utf8.encode(
          "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">\{add}</Relationships>",
        ),
        rpath,
        budget.xml_depth,
        budget.entry_bytes,
      )
    }
    self.replacements[rpath] = updated.bytes()
  }
  if !self.new_ext_types.is_empty() || created_rels {
    let ct_path = self.opc.names["[content_types].xml"]
    let ct_doc = self.opc.xml(ct_path)
    let nodes = ct_doc.nodes()
    let add = StringBuilder()
    for ext, ctype in self.new_ext_types {
      if !nodes.any(n => {
          n.name == "Default" &&
          n.attribute("Extension").map(e => e.to_lower()) ==
          Some(ext.to_lower())
        }) {
        add.write_string(
          "<Default xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\" Extension=\"\{ext}\" ContentType=\"\{ctype}\"/>",
        )
      }
    }
    if created_rels &&
      !nodes.any(n => {
        n.name == "Default" &&
        n.attribute("Extension").map(e => e.to_lower()) == Some("rels")
      }) {
      add.write_string(
        "<Default xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\" Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>",
      )
    }
    let ax = add.to_string()
    if !ax.is_empty() {
      self.replacements[ct_path] = append_part_xml(ct_doc, ax).0.bytes()
    }
  }
  for mpath, bytes in self.new_media {
    self.replacements[mpath] = bytes
  }
}

///|
/// Generates a new DOCX package from an immutable compiled template plan.
pub fn DocxTemplatePlan::generate(
  self : DocxTemplatePlan,
  data : Json,
  images~ : Map[String, Bytes] = Map([]),
  budget? : @archive.Budget,
  missing? : @template.MissingPolicy,
  timezone_offset_minutes~ : Int32 = 0,
  default_date~ : String = "",
) -> (Bytes, Array[@template.TemplateDiagnostic]) raise @failure.Failure {
  let eff_budget = budget.unwrap_or(self.default_budget)
  let max_out = self.limits.maxOutputBytes
    .to_int64()
    .min(eff_budget.output_bytes)
  let ctx = @template.TemplateContext::new(
    data,
    missing=missing.unwrap_or(self.missing),
    timezone_offset_minutes~,
    default_date~,
    limits=self.limits,
  )
  let opc = @opc.Package::open(self.source_bytes, eff_budget)
  defer opc.close()
  let state : TplGenState = {
    ctx,
    images,
    opc,
    max_out,
    total_out: 0L,
    next_doc_pr_id: self.max_doc_pr_id + 1,
    image_cache: Map([]),
    new_media: Map([]),
    new_rels: Map([]),
    new_ext_types: Map([]),
    replacements: Map([]),
    cur_part: "",
    cur_source: "",
  }
  for story in self.stories {
    if !story.has_changes {
      continue
    }
    state.cur_part = story.part
    state.cur_source = opc.xml(story.part).source()
    let out = StringBuilder()
    state.render_blocks(out, story.blocks, 0)
    let encoded = @utf8.encode(out.to_string())
    if encoded.length().to_int64() > max_out {
      tpl_reject(
        "limit-exceeded",
        "Generated story exceeds output budget",
        story.part,
        [],
        0,
        0,
      )
    }
    ignore(
      @xml.Document::parse(
        encoded,
        story.part,
        eff_budget.xml_depth,
        eff_budget.entry_bytes,
      ),
    )
    state.replacements[story.part] = encoded
  }
  state.apply_image_package_updates(eff_budget)
  let output = opc.save(state.replacements)
  if output.length().to_int64() > max_out {
    @failure.reject(
      "limit-exceeded",
      "Generated DOCX exceeds output budget",
      part="output",
      offset=0,
    )
  }
  (output, ctx.diagnostics)
}
