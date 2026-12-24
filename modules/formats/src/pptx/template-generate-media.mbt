///|
priv struct RefInt {
  mut val : Int32
}

///|
fn parse_emu_attr(node : @xml.Node, name : String, fallback : Int64) -> Int64 {
  match node.attribute(name) {
    Some(raw) =>
      @string.parse_int64(raw.trim(), radix=10) catch {
        _ => fallback
      }
    None => fallback
  }
}

///|
fn shape_font_pt(tree : Tree, shape : @xml.Node) -> Double {
  for node in (tree.document.subtree(shape.id) catch { _ => [] }) {
    if node.uri == drawing_uri &&
      ["rPr", "defRPr", "endParaRPr"].contains(node.name) {
      if node.attribute("sz") is Some(raw) {
        let h = @string.parse_int(raw.trim(), radix=10) catch { _ => 0 }
        if h > 0 {
          return h.to_double() / 100.0
        }
      }
    }
  }
  18.0
}

///|
fn check_shape_text_overflow(
  tree : Tree,
  shape : @xml.Node,
  ctx : @template.TemplateContext,
  loc : TplLoc,
) -> Unit raise @failure.Failure {
  guard tree.one(shape.id, "spPr", uri=presentation_uri) is Some(sp_pr) &&
    tree.one(sp_pr.id, "xfrm", uri=drawing_uri) is Some(xfrm) &&
    tree.one(xfrm.id, "ext", uri=drawing_uri) is Some(ext) &&
    tree.one(shape.id, "txBody", uri=presentation_uri) is Some(tx_body) else {
    return
  }
  let cx = parse_emu_attr(ext, "cx", 0L)
  let cy = parse_emu_attr(ext, "cy", 0L)
  if cx <= 0L || cy <= 0L {
    return
  }
  let (li, ri, ti, bi) = match tree.one(tx_body.id, "bodyPr", uri=drawing_uri) {
    Some(bp) =>
      (
        parse_emu_attr(bp, "lIns", 91440L),
        parse_emu_attr(bp, "rIns", 91440L),
        parse_emu_attr(bp, "tIns", 45720L),
        parse_emu_attr(bp, "bIns", 45720L),
      )
    None => (91440L, 91440L, 45720L, 45720L)
  }
  let inner_w = ((cx - li - ri).to_double() / 12700.0).max(1.0)
  let inner_h = ((cy - ti - bi).to_double() / 12700.0).max(1.0)
  let font_pt = shape_font_pt(tree, shape)
  let max_lines = (inner_h / (font_pt * 1.2)).floor().max(1.0).to_int()
  let mut total_lines : Int32 = 0
  let mut total_chars : Int32 = 0
  for p_node in tree.all(tx_body.id, "p", uri=drawing_uri) {
    let mut line_w = 0.0
    let mut p_lines : Int32 = 1
    for child in tree.children.get(p_node.id).unwrap_or([]) {
      if child.uri == drawing_uri && child.name == "br" {
        p_lines += 1
        line_w = 0.0
      } else if child.uri == drawing_uri && child.name == "r" {
        if tree.one(child.id, "t", uri=drawing_uri) is Some(t_node) {
          total_chars += t_node.text.length()
          for ch in t_node.text.iter() {
            let w = if ch.to_int() >= 0x2e80 { font_pt } else { font_pt * 0.55 }
            if line_w + w > inner_w && line_w > 0.0 {
              p_lines += 1
              line_w = w
            } else {
              line_w += w
            }
          }
        }
      }
    }
    total_lines += p_lines
  }
  if total_lines > max_lines || inner_w < font_pt * 0.55 {
    let anchor = make_pptx_anchor(
      loc.part,
      loc.index,
      loc.path,
      start_utf16=Some(0),
      end_utf16=Some(total_chars),
    )
    ctx.diagnostics.push({
      code: "text-overflow",
      severity: "warning",
      field: "\{loc.part}#\{loc.path}",
      message: "Text overflows frame (\{total_lines} > \{max_lines} lines) \{anchor.stringify()}",
      startUtf16: 0,
      endUtf16: total_chars,
    })
  }
}

///|
fn fit_image_frame_emu(
  x : Int64,
  y : Int64,
  cx : Int64,
  cy : Int64,
  pw : Int32,
  ph : Int32,
) -> (Int64, Int64, Int64, Int64) {
  if cx <= 0L || cy <= 0L || pw <= 0 || ph <= 0 {
    return (x, y, cx, cy)
  }
  let scale = (cx.to_double() / pw.to_double()).min(
    cy.to_double() / ph.to_double(),
  )
  let fw = (pw.to_double() * scale).round().to_int64().max(1L)
  let fh = (ph.to_double() * scale).round().to_int64().max(1L)
  (x + (cx - fw) / 2L, y + (cy - fh) / 2L, fw, fh)
}

///|
fn strip_image_markers(value : String) -> String {
  let parts : Array[String] = []
  let tokens = @template.parse_tokens(value) catch { _ => return value }
  for tok in tokens {
    if tok is Text(t, _) {
      parts.push(t)
    }
  }
  parts.join("").trim().to_owned()
}

///|
fn read_shape_xfrm_emu(
  tree : Tree,
  shape : @xml.Node,
) -> (Int64, Int64, Int64, Int64)? raise @failure.Failure {
  guard tree.one(shape.id, "spPr", uri=presentation_uri) is Some(sp_pr) &&
    tree.one(sp_pr.id, "xfrm", uri=drawing_uri) is Some(xfrm) &&
    tree.one(xfrm.id, "off", uri=drawing_uri) is Some(off) &&
    tree.one(xfrm.id, "ext", uri=drawing_uri) is Some(ext) else {
    return None
  }
  Some(
    (
      parse_emu_attr(off, "x", 0L),
      parse_emu_attr(off, "y", 0L),
      parse_emu_attr(ext, "cx", 0L),
      parse_emu_attr(ext, "cy", 0L),
    ),
  )
}

///|
fn find_shape_by_cnvpr_id(
  tree : Tree,
  target_id : String,
) -> (@xml.Node, @xml.Node)? {
  for node in tree.document.nodes() {
    if node.uri != presentation_uri ||
      node.name != "cNvPr" ||
      node.attribute("id").unwrap_or("") != target_id ||
      node.parent < 0 {
      continue
    }
    let nv = tree.nodes[node.parent]
    if nv.parent >= 0 {
      let shape = tree.nodes[nv.parent]
      if shape.uri == presentation_uri &&
        (shape.name == "sp" || shape.name == "pic") {
        return Some((shape, node))
      }
    }
  }
  None
}

///|
fn append_rels(
  doc : @xml.Document,
  xml : String,
) -> @xml.Document raise @failure.Failure {
  if xml.is_empty() {
    doc
  } else {
    doc.edit_source([insertion(doc.nodes()[0], xml)]).0
  }
}

///|
fn alloc_part(
  prefix : String,
  suffix : String,
  used : Set[String],
  start : Int32,
) -> (String, Int32) {
  let mut seq = start
  while used.contains("\{prefix}\{seq}\{suffix}".to_lower()) {
    seq += 1
  }
  let name = "\{prefix}\{seq}\{suffix}"
  used.insert(name.to_lower())
  (name, seq + 1)
}

///|
fn alloc_rid(
  prefix : String,
  used : Set[String],
  start : Int32,
) -> (String, Int32) {
  let mut seq = start
  while used.contains("\{prefix}\{seq}") {
    seq += 1
  }
  let rid = "\{prefix}\{seq}"
  used.insert(rid)
  (rid, seq + 1)
}

///|
fn collect_rel_ids(doc : @xml.Document) -> Set[String] {
  let ids : Set[String] = Set([])
  let root = doc.nodes()[0]
  for node in doc.nodes() {
    if node.parent == root.id && node.attribute("Id") is Some(id) {
      ids.insert(id)
    }
  }
  ids
}

///|
fn validate_tpl_image(
  bytes : Bytes,
  name : String,
  max_bytes : Int32,
  loc : TplLoc,
) -> (String, String, Int32, Int32) raise @failure.Failure {
  guard bytes.length().to_int64() <= max_bytes.to_int64() else {
    reject_tpl("limit-exceeded", "Image '\{name}' exceeds byte limit", loc)
  }
  let (ext, ct, pw, ph) = @image.type_info(bytes) catch {
    @failure.Failure(code~, message~, ..) =>
      reject_tpl(code, "Image '\{name}': \{message}", loc)
  }
  guard ext == "png" || ext == "jpg" else {
    reject_tpl("invalid-image", "Image '\{name}' must be PNG or JPEG", loc)
  }
  @image.check_decoded_byte_budget(bytes, max_bytes, name) catch {
    @failure.Failure(code~, message~, ..) => reject_tpl(code, message, loc)
  }
  (ext, ct, pw, ph)
}

///|
fn replace_slide_images(
  doc : @xml.Document,
  rels_doc : @xml.Document,
  bindings : Array[PptxTemplateImageBinding],
  images : Map[String, Bytes],
  ctx : @template.TemplateContext,
  slide_part : String,
  slide_index : Int32,
  used_parts : Set[String],
  media_seq : RefInt,
  new_media : Map[String, Bytes],
  types_xml : StringBuilder,
) -> (@xml.Document, @xml.Document) raise @failure.Failure {
  if bindings.is_empty() {
    return (doc, rels_doc)
  }
  let tree = Tree::new(doc.part(), doc)
  let used_rids = collect_rel_ids(rels_doc)
  let mut rid_seq : Int32 = 1
  let changes : Array[@xml.SourceChange] = []
  let rels_xml = StringBuilder()
  let zero_sp : @template.TemplateSpan = { startUtf16: 0, endUtf16: 0, }
  for b in bindings {
    let loc : TplLoc = {
      part: slide_part,
      index: slide_index,
      path: b.objectPath,
    }
    guard images.get(b.name) is Some(img_bytes) else {
      handle_tpl_missing(ctx, b.name, "Missing image '\{b.name}'", loc, zero_sp)
      continue
    }
    let (ext, ct, pw, ph) = validate_tpl_image(
      img_bytes,
      b.name,
      ctx.limits.maxDecodedImageBytes,
      loc,
    )
    guard find_shape_by_cnvpr_id(tree, b.objectId) is Some((shape, cnv)) else {
      continue
    }
    let (media_part, nm) = alloc_part(
      "ppt/media/tplImage",
      ".\{ext}",
      used_parts,
      media_seq.val,
    )
    media_seq.val = nm
    let (rid, nr) = alloc_rid("odTplImg", used_rids, rid_seq)
    rid_seq = nr
    new_media[media_part] = img_bytes
    rels_xml.write_string(
      "<Relationship xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\" Id=\"\{rid}\" Type=\"\{relationship_uri}/image\" Target=\"/\{xml_attribute(media_part)}\"/>",
    )
    types_xml.write_string(
      "<Override xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\" PartName=\"/\{xml_attribute(media_part)}\" ContentType=\"\{ct}\"/>",
    )
    let clean_name = strip_image_markers(
      cnv.attribute("name").unwrap_or("Picture \{b.objectId}"),
    )
    let clean_descr = strip_image_markers(cnv.attribute("descr").unwrap_or(""))
    let fitted = read_shape_xfrm_emu(tree, shape).map(box => {
      fit_image_frame_emu(box.0, box.1, box.2, box.3, pw, ph)
    })
    if shape.name == "pic" {
      if tree
        .one(shape.id, "blipFill", uri=presentation_uri)
        .bind(bf => tree.one(bf.id, "blip", uri=drawing_uri))
        is Some(blip) {
        match
          blip.attributes
          .iter()
          .find_first(a => a.uri == relationship_uri && a.name == "embed") {
          Some(em) =>
            changes.push({
              node: blip.id,
              offset: em.start - blip.start,
              length: em.end - em.start,
              xml: rid,
            })
          None =>
            changes.push({
              node: blip.id,
              offset: blip.opening_end -
              blip.start -
              (if blip.empty { 2 } else { 1 }),
              length: 0,
              xml: " r:embed=\"\{rid}\"",
            })
        }
        if tree.one(blip.id, "extLst", uri=drawing_uri) is Some(el) {
          for en in tree.children.get(el.id).unwrap_or([]) {
            if tree.children
              .get(en.id)
              .unwrap_or([])
              .any(c => ["svgBlip", "imgProps"].contains(c.name)) {
              changes.push({
                node: el.id,
                offset: en.start - el.start,
                length: en.end - el.start,
                xml: "",
              })
            }
          }
        }
      }
      if fitted is Some((fx, fy, fw, fh)) &&
        tree
        .one(shape.id, "spPr", uri=presentation_uri)
        .bind(sp => tree.one(sp.id, "xfrm", uri=drawing_uri))
        is Some(xfrm) {
        if tree.one(xfrm.id, "off", uri=drawing_uri) is Some(off) {
          changes.push(
            attribute_change({ tree, node: off, }, "x", fx.to_string()),
          )
          changes.push(
            attribute_change({ tree, node: off, }, "y", fy.to_string()),
          )
        }
        if tree.one(xfrm.id, "ext", uri=drawing_uri) is Some(ext_n) {
          changes.push(
            attribute_change({ tree, node: ext_n, }, "cx", fw.to_string()),
          )
          changes.push(
            attribute_change({ tree, node: ext_n, }, "cy", fh.to_string()),
          )
        }
      }
      if cnv.attribute("descr") is Some(d) && @template.has_template_syntax(d) {
        changes.push(
          attribute_change(
            { tree, node: cnv, },
            "descr",
            xml_attribute(clean_descr),
          ),
        )
      }
      if cnv.attribute("name") is Some(n) && @template.has_template_syntax(n) {
        changes.push(
          attribute_change(
            { tree, node: cnv, },
            "name",
            xml_attribute(clean_name),
          ),
        )
      }
    } else {
      let (fx, fy, fw, fh) = fitted.unwrap_or((0L, 0L, 1270000L, 1270000L))
      let descr_attr = if clean_descr.is_empty() {
        ""
      } else {
        " descr=\"\{xml_attribute(clean_descr)}\""
      }
      let safe_name = if clean_name.is_empty() {
        "Picture \{b.objectId}"
      } else {
        clean_name
      }
      let pic_xml = "<p:pic xmlns:p=\"\{presentation_uri}\" xmlns:a=\"\{drawing_uri}\" xmlns:r=\"\{relationship_uri}\"><p:nvPicPr><p:cNvPr id=\"\{xml_attribute(b.objectId)}\" name=\"\{xml_attribute(safe_name)}\"\{descr_attr}/><p:cNvPicPr><a:picLocks noChangeAspect=\"1\"/></p:cNvPicPr><p:nvPr/></p:nvPicPr><p:blipFill><a:blip r:embed=\"\{rid}\"/><a:stretch><a:fillRect/></a:stretch></p:blipFill><p:spPr><a:xfrm><a:off x=\"\{fx}\" y=\"\{fy}\"/><a:ext cx=\"\{fw}\" cy=\"\{fh}\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></p:spPr></p:pic>"
      let parent = tree.nodes[shape.parent]
      changes.push({
        node: parent.id,
        offset: shape.start - parent.start,
        length: shape.end - shape.start,
        xml: pic_xml,
      })
    }
  }
  (
    if changes.is_empty() {
      doc
    } else {
      doc.edit_source(changes).0
    },
    append_rels(rels_doc, rels_xml.to_string()),
  )
}

///|
fn rewrite_rels_target(
  doc : @xml.Document,
  kind : String,
  target : String,
) -> @xml.Document raise @failure.Failure {
  let tree = Tree::new(doc.part(), doc)
  let root = doc.nodes()[0]
  let changes : Array[@xml.SourceChange] = []
  for node in doc.nodes() {
    if node.parent == root.id &&
      node.attribute("Type") == Some(kind) &&
      node.attribute("TargetMode") != Some("External") {
      changes.push(
        attribute_change({ tree, node, }, "Target", "/\{xml_attribute(target)}"),
      )
    }
  }
  if changes.is_empty() {
    doc
  } else {
    doc.edit_source(changes).0
  }
}

///|
fn drop_nodes_where(
  doc : @xml.Document,
  pred : (@xml.Node) -> Bool,
) -> @xml.Document raise @failure.Failure {
  let changes : Array[@xml.SourceChange] = []
  for node in doc.nodes() {
    if node.parent >= 0 && pred(node) {
      let parent = doc.nodes()[node.parent]
      changes.push({
        node: parent.id,
        offset: node.start - parent.start,
        length: node.end - node.start,
        xml: "",
      })
    }
  }
  if changes.is_empty() {
    doc
  } else {
    doc.edit_source(changes).0
  }
}

///|
fn parse_template_missing_policy(
  missing : String?,
) -> @template.MissingPolicy raise @failure.Failure {
  match missing {
    None | Some("error") => @template.MissingPolicy::Error
    Some("empty") => @template.MissingPolicy::Empty
    Some(other) =>
      @failure.reject(
        "invalid-operation",
        "Unknown template missing policy '\{other}'",
      )
  }
}

///|
/// Compiles a template plan from primitive/JSON bridge options without requiring
/// bridge packages to import `wasmoffice/formats/internal/template`.
pub fn Session::compile_template_options(
  self : Session,
  missing? : String,
  max_depth? : Int32,
  max_expanded_units? : Int32,
  max_decoded_image_bytes? : Int32,
  max_output_bytes? : Int32,
  bindings? : Json,
) -> PptxTemplatePlan raise @failure.Failure {
  let eff_missing = parse_template_missing_policy(missing)
  let defaults = @template.TemplateLimits::default()
  let limits : @template.TemplateLimits = {
    maxDepth: max_depth.unwrap_or(defaults.maxDepth),
    maxExpandedUnits: max_expanded_units.unwrap_or(defaults.maxExpandedUnits),
    maxDecodedImageBytes: max_decoded_image_bytes.unwrap_or(
      defaults.maxDecodedImageBytes,
    ),
    maxOutputBytes: max_output_bytes.unwrap_or(defaults.maxOutputBytes),
  }
  self.compile_template(missing=eff_missing, limits~, bindings?)
}

///|
pub fn PptxTemplatePlan::schema_json(self : PptxTemplatePlan) -> Json {
  ToJson::to_json(self.schema)
}

///|
pub fn PptxTemplatePlan::diagnostics_json(self : PptxTemplatePlan) -> Json {
  ToJson::to_json(self.diagnostics)
}

///|
/// Generates PPTX bytes and JSON diagnostics from primitive/JSON bridge options.
pub fn PptxTemplatePlan::generate_json(
  self : PptxTemplatePlan,
  data : Json,
  images~ : Map[String, Bytes] = Map([]),
  budget? : @archive.Budget,
  missing? : String,
  timezone_offset_minutes~ : Int32 = 0,
  default_date~ : String = "",
) -> (Bytes, Json) raise @failure.Failure {
  let eff_missing = match missing {
    Some(_) => Some(parse_template_missing_policy(missing))
    None => None
  }
  let (bytes, diags) = self.generate(
    data,
    images~,
    budget?,
    missing?=eff_missing,
    timezone_offset_minutes~,
    default_date~,
  )
  (bytes, ToJson::to_json(diags))
}
