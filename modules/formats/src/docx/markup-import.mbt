///|
const MaxImportDiagnostics : Int32 = 256

///|
const DefaultMarkupPageWidthPt : Double = 468.0

///|
const DefaultMarkupTableWidthDxa : Int32 = 9360

///|
#derive(ToJson, Debug)
pub(all) struct MarkupImportLimits {
  maxBytes : Int32
  maxChars : Int32
  maxDepth : Int32
  maxNodes : Int32
  maxParagraphs : Int32
  maxImages : Int32
  maxImageBytes : Int32
}

///|
pub fn MarkupImportLimits::default() -> MarkupImportLimits {
  {
    maxBytes: 4 * 1024 * 1024,
    maxChars: 512000,
    maxDepth: 32,
    maxNodes: 16384,
    maxParagraphs: 4096,
    maxImages: 64,
    maxImageBytes: 8 * 1024 * 1024,
  }
}

///|
#derive(ToJson, Debug)
pub(all) struct MarkupImportDiagnostic {
  code : String
  severity : String
  message : String
  offsetUtf16 : Int32
  line : Int32
  column : Int32
  action : String
}

///|
priv struct MarkupImporter {
  output : MarkupInput
  limits : MarkupImportLimits
  diagnostics : Array[MarkupImportDiagnostic]
  mut open : Bool
  mut open_link : Bool
  mut pendingSpace : Bool
  mut textStarted : Bool
  mut active_link : (String, String)?
  mut pending_link : (String, String)?
  mut in_table : Bool
  mut images_count : Int32
  mut image_bytes : Int32
  mut displayable_items : Int32
  mut skip_raw_close : String?
}

///|
fn MarkupImporter::new(
  limit : Int32,
  limits : MarkupImportLimits,
  defs~ : Map[String, @cmark.LabelDef] = Map([]),
) -> MarkupImporter raise @failure.Failure {
  let output = MarkupInput::new(limit, defs~, mode="source", available=() => {
    (DefaultMarkupPageWidthPt, 0.0)
  })
  {
    output,
    limits,
    diagnostics: [],
    open: false,
    open_link: false,
    pendingSpace: false,
    textStarted: false,
    active_link: None,
    pending_link: None,
    in_table: false,
    images_count: 0,
    image_bytes: 0,
    displayable_items: 0,
    skip_raw_close: None,
  }
}

///|
fn MarkupImporter::diag(
  self : MarkupImporter,
  code : String,
  severity : String,
  message : String,
  action : String,
  loc~ : @cmark_base.TextLoc = @cmark_base.TextLoc::none(),
) -> Unit {
  if self.diagnostics.length() < MaxImportDiagnostics {
    let ok = !loc.is_none()
    self.diagnostics.push({
      code,
      severity,
      message,
      action,
      offsetUtf16: if ok {
        loc.first_ccode.max(0)
      } else {
        0
      },
      line: if ok {
        loc.first_line.0.max(0)
      } else {
        0
      },
      column: if ok {
        loc.first_line.1.max(0)
      } else {
        0
      },
    })
  }
}

///|
fn MarkupImporter::visit(
  self : MarkupImporter,
  depth : Int32,
) -> Unit raise @failure.Failure {
  self.output.nodes += 1
  guard depth <= self.limits.maxDepth &&
    self.output.nodes <= self.limits.maxNodes else {
    @failure.reject("limit-exceeded", "Markup exceeds nesting or node budget")
  }
}

///|
fn MarkupImporter::close_link(
  self : MarkupImporter,
) -> Unit raise @failure.Failure {
  if self.open_link {
    self.output.add("</od:hyperlink>")
    self.open_link = false
    self.active_link = None
  }
}

///|
fn MarkupImporter::close_paragraph(
  self : MarkupImporter,
) -> Unit raise @failure.Failure {
  self.close_link()
  if self.open {
    self.output.add("</od:p>")
    self.open = false
  }
  self.pendingSpace = false
  self.textStarted = false
  self.skip_raw_close = None
}

///|
fn MarkupImporter::open_paragraph(
  self : MarkupImporter,
  align~ : String = "left",
  rtl~ : Bool = false,
  quote~ : Int32 = 0,
  list~ : (Int32, Int32)? = None,
  first~ : Bool = false,
  heading~ : Int32 = 0,
  keepNext~ : Bool = false,
) -> Unit raise @failure.Failure {
  if self.open {
    return
  }
  self.output.afterRule = false
  self.output.paragraphs += 1
  guard self.output.paragraphs <= self.limits.maxParagraphs else {
    @failure.reject("limit-exceeded", "Markup exceeds paragraph budget")
  }
  let number = if first { list } else { None }
  let left = quote * 360 + list.map(p => (p.1 + 1) * 720).unwrap_or(0)
  let ppr = StringBuilder()
  ppr.write_string("<od:p><od:pPr>")
  if heading > 0 || keepNext {
    ppr.write_string("<od:keepNext/>")
  }
  ppr.write_string(
    number.map(p => list_properties(p.0, p.1)).unwrap_or(list_properties(0, 0)),
  )
  if rtl {
    ppr.write_string("<od:bidi od:val=\"1\"/>")
  }
  if left > 0 {
    ppr.write_string(
      "<od:ind od:left=\"\{left}\"\{if number is Some(_) { " od:hanging=\"360\"" } else { "" }}/>",
    )
  }
  if align != "left" {
    ppr.write_string("<od:jc od:val=\"\{align}\"/>")
  }
  if heading > 0 {
    ppr.write_string("<od:outlineLvl od:val=\"\{heading - 1}\"/>")
  }
  ppr.write_string("</od:pPr>")
  self.output.add(ppr.to_string())
  self.open = true
}

///|
fn sanitize_markup_text(text : String) -> String {
  let out = StringBuilder()
  for ch in text {
    let code = ch.to_int()
    if code == 0x0B || code == 0x0C {
      out.write_char(' ')
    } else if code == 0x09 ||
      code == 0x0A ||
      code == 0x2028 ||
      (code >= 0x20 && code != 0xFFFE && code != 0xFFFF) {
      out.write_char(ch)
    }
  }
  out.to_string()
}

///|
fn truncate_utf16(value : String, max_units : Int32) -> String {
  if value.length() <= max_units {
    return value
  }
  let prev = if max_units > 0 { value[max_units - 1].to_int() } else { 0 }
  let end = if prev >= 0xD800 && prev <= 0xDBFF {
    max_units - 1
  } else {
    max_units
  }
  value[:end].to_owned()
}

///|
fn MarkupImporter::emit_text(
  self : MarkupImporter,
  raw : String,
  format : CharacterFormat,
  link~ : (String, String)? = self.pending_link,
  ctx? : HtmlContext,
) -> Unit raise @failure.Failure {
  let text = sanitize_markup_text(raw)
  if text.is_empty() {
    return
  }
  if !self.open {
    match ctx {
      Some(c) => {
        self.open_paragraph(
          align=c.align,
          rtl=c.rtl,
          quote=c.quote,
          list=c.list,
          first=c.first.val,
          heading=c.heading,
          keepNext=c.keepNext,
        )
        c.first.val = false
      }
      None => self.open_paragraph()
    }
  }
  if self.active_link != link {
    self.close_link()
    if link is Some((target, title)) {
      self.output.add(
        "<od:hyperlink xmlns:odClip=\"\{table_fragment_uri}\" odClip:target=\"\{property_attribute(target)}\" od:tooltip=\"\{property_attribute(title)}\">",
      )
      self.open_link = true
      self.active_link = link
    }
  }
  if text.iter().any(ch => !ch.is_whitespace() && ch != '\u2028') {
    self.displayable_items += 1
  }
  self.output.text(text, format)
}

///|
fn MarkupImporter::drop_with_alt(
  self : MarkupImporter,
  code : String,
  message : String,
  alt : String,
  loc~ : @cmark_base.TextLoc = @cmark_base.TextLoc::none(),
) -> Unit raise @failure.Failure {
  self.diag(code, "warning", message, "dropped", loc~)
  if !alt.is_empty() {
    self.emit_text(alt, CharacterFormat::new())
  }
}

///|
fn has_import_binary_magic(bytes : BytesView) -> Bool {
  let len = bytes.length()
  (len >= 5 && bytes[:5] == b"%PDF-") ||
  (
    len >= 4 &&
    (
      bytes[:4] == b"PK\x03\x04" ||
      bytes[:4] == b"PK\x05\x06" ||
      bytes[:4] == b"PK\x07\x08" ||
      bytes[:4] == b"\xd0\xcf\x11\xe0" ||
      bytes[:4] == b"\x7fELF"
    )
  ) ||
  (len >= 8 && bytes[:8] == b"\x89PNG\r\n\x1a\n") ||
  (len >= 3 && bytes[:3] == b"\xff\xd8\xff") ||
  (len >= 6 && (bytes[:6] == b"GIF87a" || bytes[:6] == b"GIF89a"))
}

///|
fn decode_cont(bytes : Bytes, idx : Int32) -> Int32 raise @failure.Failure {
  guard idx < bytes.length() else {
    @failure.reject("invalid-utf8", "Truncated UTF-8 sequence at offset \{idx}")
  }
  let b = bytes[idx].to_int()
  guard b >= 0x80 && b <= 0xBF else {
    @failure.reject(
      "invalid-utf8",
      "Invalid UTF-8 continuation byte at offset \{idx}",
    )
  }
  b
}

///|
fn decode_import_utf8_strict(bytes : Bytes) -> String raise @failure.Failure {
  let len = bytes.length()
  guard !has_import_binary_magic(bytes[:]) else {
    @failure.reject(
      "unsupported-input", "Binary content conflicts with declared markup format",
    )
  }
  for i = 0; i < len; i = i + 1 {
    if bytes[i] == b'\x00' {
      @failure.reject(
        "unsupported-input", "NUL byte conflicts with declared markup format",
      )
    }
  }
  let mut i = if len >= 3 &&
    bytes[0] == b'\xef' &&
    bytes[1] == b'\xbb' &&
    bytes[2] == b'\xbf' {
    3
  } else {
    0
  }
  let buf = StringBuilder()
  while i < len {
    let b0 = bytes[i].to_int()
    if b0 < 0x80 {
      buf.write_char(b0.to_char().unwrap())
      i += 1
    } else if b0 >= 0xC2 && b0 <= 0xDF {
      let b1 = decode_cont(bytes, i + 1)
      buf.write_char((((b0 & 0x1F) << 6) | (b1 & 0x3F)).to_char().unwrap())
      i += 2
    } else if b0 >= 0xE0 && b0 <= 0xEF {
      let b1 = decode_cont(bytes, i + 1)
      let b2 = decode_cont(bytes, i + 2)
      let lo = if b0 == 0xE0 { 0xA0 } else { 0x80 }
      let hi = if b0 == 0xED { 0x9F } else { 0xBF }
      guard b1 >= lo && b1 <= hi else {
        @failure.reject(
          "invalid-utf8",
          "Overlong or surrogate UTF-8 sequence at offset \{i}",
        )
      }
      buf.write_char(
        (((b0 & 0x0F) << 12) | ((b1 & 0x3F) << 6) | (b2 & 0x3F))
        .to_char()
        .unwrap(),
      )
      i += 3
    } else if b0 >= 0xF0 && b0 <= 0xF4 {
      let b1 = decode_cont(bytes, i + 1)
      let b2 = decode_cont(bytes, i + 2)
      let b3 = decode_cont(bytes, i + 3)
      let lo = if b0 == 0xF0 { 0x90 } else { 0x80 }
      let hi = if b0 == 0xF4 { 0x8F } else { 0xBF }
      guard b1 >= lo && b1 <= hi else {
        @failure.reject(
          "invalid-utf8",
          "Overlong or out-of-range UTF-8 sequence at offset \{i}",
        )
      }
      buf.write_char(
        (((b0 & 0x07) << 18) |
        ((b1 & 0x3F) << 12) |
        ((b2 & 0x3F) << 6) |
        (b3 & 0x3F))
        .to_char()
        .unwrap(),
      )
      i += 4
    } else {
      @failure.reject("invalid-utf8", "Invalid UTF-8 byte at offset \{i}")
    }
  }
  buf.to_string()
}

///|
fn MarkupImporter::classify_link(
  self : MarkupImporter,
  raw : String,
  loc~ : @cmark_base.TextLoc = @cmark_base.TextLoc::none(),
) -> String? {
  let target = raw.trim().to_owned()
  if target.is_empty() {
    self.diag(
      "unsafe-link-stripped",
      "warning",
      "Removed empty link destination",
      "dropped",
      loc~,
    )
    return None
  }
  if target.has_prefix("#") {
    self.diag(
      "local-link-unwrapped",
      "info",
      "Unwrapped local anchor link without imported bookmark",
      "unwrapped",
      loc~,
    )
    return None
  }
  let lower = target.to_lower()
  if lower.has_prefix("javascript:") ||
    lower.has_prefix("vbscript:") ||
    lower.has_prefix("data:") {
    self.diag(
      "unsafe-link-stripped",
      "warning",
      "Stripped unsafe link scheme from markup",
      "dropped",
      loc~,
    )
    return None
  }
  if lower.has_prefix("file:") || target.has_prefix("\\\\") {
    self.diag(
      "external-resource-blocked",
      "warning",
      "Blocked local file or UNC link target",
      "dropped",
      loc~,
    )
    return None
  }
  let ok = try {
    check_hyperlink_target(target)
    true
  } catch {
    _ => false
  }
  if !ok {
    self.diag(
      "unsafe-link-stripped",
      "warning",
      "Stripped unsupported or malformed link target",
      "dropped",
      loc~,
    )
    return None
  }
  Some(target)
}

///|
fn MarkupImporter::import_image(
  self : MarkupImporter,
  raw_source : String,
  raw_alt : String,
  raw_title : String,
  width~ : Double? = None,
  height~ : Double? = None,
  loc~ : @cmark_base.TextLoc = @cmark_base.TextLoc::none(),
) -> Unit raise @failure.Failure {
  let source = raw_source.trim().to_owned()
  let alt = truncate_utf16(raw_alt, 1024)
  let title = truncate_utf16(raw_title, 1024)
  let lower = source.to_lower()
  if ["javascript:", "vbscript:", "data:text/html", "data:image/svg+xml"].any(p => {
      lower.has_prefix(p)
    }) {
    self.drop_with_alt(
      "active-content-stripped",
      "Stripped active content image URI",
      alt,
      loc~,
    )
    return
  }
  guard source.find(",") is Some(comma) else {
    self.drop_with_alt(
      "external-resource-blocked",
      "Blocked external or local image source",
      alt,
      loc~,
    )
    return
  }
  let header = source[:comma].to_owned().to_lower()
  if header != "data:image/png;base64" && header != "data:image/jpeg;base64" {
    self.drop_with_alt(
      "external-resource-blocked",
      "Blocked non-PNG/JPEG or external image source",
      alt,
      loc~,
    )
    return
  }
  guard self.images_count < self.limits.maxImages else {
    @failure.reject("limit-exceeded", "Markup exceeds maximum image count")
  }
  let payload = source[comma + 1:]
  let remaining = (self.limits.maxImageBytes - self.image_bytes).max(0)
  guard payload.length().to_int64() * 3L / 4L <= remaining.to_int64() else {
    @failure.reject(
      "limit-exceeded", "Markup exceeds embedded image byte budget",
    )
  }
  let decoded = match
    (try @base64.decode(payload) catch {
      _ => None
    } noraise {
      b => Some(b)
    }) {
    Some(b) => b
    None => {
      self.drop_with_alt(
        "invalid-image",
        "Skipped malformed base64 image data",
        alt,
        loc~,
      )
      return
    }
  }
  guard decoded.length() <= remaining else {
    @failure.reject(
      "limit-exceeded", "Markup exceeds embedded image byte budget",
    )
  }
  let info = match
    (try @image.type_info(decoded) catch {
      _ => None
    } noraise {
      v => Some(v)
    }) {
    Some(v) => v
    None => {
      self.drop_with_alt(
        "invalid-image",
        "Skipped unrecognized embedded image payload",
        alt,
        loc~,
      )
      return
    }
  }
  let (_, mime, px, py) = info
  if header != "data:" + mime + ";base64" || px <= 0 || py <= 0 {
    self.drop_with_alt(
      "invalid-image",
      "Skipped embedded image with mismatched MIME type",
      alt,
      loc~,
    )
    return
  }
  let (nat_w, nat_h) = (px.to_double() * 0.75, py.to_double() * 0.75)
  let mut w = width.unwrap_or_else(() => {
    height.map(h => h * px.to_double() / py.to_double()).unwrap_or(nat_w)
  })
  let mut h = height.unwrap_or(w * py.to_double() / px.to_double())
  if w.is_nan() ||
    w.is_inf() ||
    h.is_nan() ||
    h.is_inf() ||
    w < 0.1 ||
    h < 0.1 ||
    w > 14400.0 ||
    h > 14400.0 {
    w = nat_w.max(0.1).min(14400.0)
    h = nat_h.max(0.1).min(14400.0)
  }
  self.open_paragraph()
  self.close_link()
  self.output.drawings += 1
  self.images_count += 1
  self.image_bytes += decoded.length()
  self.displayable_items += 1
  self.output.add(
    "<od:r>" +
    picture_markup(
      self.output.drawings,
      "image",
      w,
      h,
      alt~,
      title~,
      bytes=Some(@base64.encode(decoded)),
    ) +
    "</od:r>",
  )
}

///|
fn MarkupImporter::emit_table_open(
  self : MarkupImporter,
  col_count : Int32,
) -> Array[Int32] raise @failure.Failure {
  let base_w = (DefaultMarkupTableWidthDxa / col_count).max(360)
  let rem = (DefaultMarkupTableWidthDxa - base_w * col_count).max(0)
  let widths = Array::makei(col_count, i => {
    base_w + (if i < rem { 1 } else { 0 })
  })
  guard widths.fold(init=0, (s, w) => s + w) <= 288000 else {
    @failure.reject("limit-exceeded", "Table exceeds width budget")
  }
  self.output.add(
    "<od:tbl><od:tblPr><od:tblW od:type=\"pct\" od:w=\"5000\"/><od:tblLayout od:type=\"fixed\"/></od:tblPr><od:tblGrid>",
  )
  for w in widths {
    self.output.add("<od:gridCol od:w=\"\{w}\"/>")
  }
  self.output.add("</od:tblGrid>")
  widths
}

///|
fn check_imported_relationships(
  session : Session,
) -> Unit raise @failure.Failure {
  for rel in session.relationships() {
    if rel.external {
      let lower = rel.target.to_lower()
      guard !["javascript:", "vbscript:", "file:", "data:"].any(p => {
          lower.has_prefix(p)
        }) &&
        !rel.target.has_prefix("\\\\") &&
        !rel.kind.has_suffix("/image") else {
        @failure.reject(
          "unsafe-link-stripped", "Unsafe external relationship detected after markup import",
        )
      }
    }
  }
}

///|
/// Imports a UTF-8 Markdown or HTML file into a fresh DOCX Session with a clean revision-0 baseline.
pub fn Session::import_markup(
  bytes : Bytes,
  kind : String,
  budget : @archive.Budget,
  limits~ : MarkupImportLimits = MarkupImportLimits::default(),
) -> (Session, Array[MarkupImportDiagnostic]) raise @failure.Failure {
  guard kind == "markdown" || kind == "html" else {
    @failure.reject(
      "invalid-operation", "Markup import kind must be markdown or html",
    )
  }
  guard limits.maxBytes > 0 &&
    limits.maxChars > 0 &&
    limits.maxDepth > 0 &&
    limits.maxNodes > 0 &&
    limits.maxParagraphs > 0 &&
    limits.maxImages >= 0 &&
    limits.maxImageBytes >= 0 else {
    @failure.reject(
      "invalid-operation", "Markup import limits must be positive",
    )
  }
  guard bytes.length().to_int64() <=
    limits.maxBytes.to_int64().min(budget.file_bytes) else {
    @failure.reject("limit-exceeded", "Markup file exceeds byte budget")
  }
  guard !bytes.is_empty() else {
    @failure.reject("unsupported-input", "Markup has no editable content")
  }
  let text = decode_import_utf8_strict(bytes)
  guard text.length() <= limits.maxChars else {
    @failure.reject("limit-exceeded", "Markup file exceeds character budget")
  }
  guard !text.trim().is_empty() else {
    @failure.reject("unsupported-input", "Markup has no editable content")
  }
  let session = Session::create(budget)
  errdefer session.close()
  let fragment_limit = session.opc.budget.entry_limit(ClipboardFragmentUnits)
  let importer = if kind == "markdown" {
    let doc = @cmark.Doc::from_string(text, strict=false, locs=true)
    let imp = MarkupImporter::new(fragment_limit, limits, defs=doc.defs)
    imp.md_block(doc.block, 0, 0, 0, None, Ref(false))
    imp.close_paragraph()
    imp
  } else {
    let html_doc = @html5.parse(text)
    guard html_doc.nodes.length() <= limits.maxNodes else {
      @failure.reject("limit-exceeded", "HTML exceeds node budget")
    }
    let imp = MarkupImporter::new(fragment_limit, limits)
    let ctx : HtmlContext = {
      format: CharacterFormat::new(),
      align: "left",
      rtl: false,
      preserve: false,
      hidden: false,
      quote: 0,
      level: 0,
      list: None,
      first: Ref(false),
      heading: 0,
      keepNext: false,
      link: None,
      cellWidth: None,
    }
    imp.html_walk(html_doc, html_doc.document_element, ctx, 0)
    imp.close_paragraph()
    imp
  }
  guard importer.displayable_items > 0 else {
    @failure.reject("unsupported-input", "Markup has no editable content")
  }
  let parts = session.parts.copy()
  let created : Map[String, @xml.Document] = Map([])
  let media = session.media.copy()
  let incoming = session.read_body_fragment(
    importer.output.finish(),
    parts,
    Map([]),
    created,
    media,
    Map([]),
  )
  let source = WordTree::new(incoming)
  let blocks = source.children[source.child(0, "body").unwrap()]
  let trailing = if blocks
    .last()
    .map(id => source.nodes[id].name == "tbl")
    .unwrap_or(false) {
    "<w:p/>"
  } else {
    ""
  }
  let markup = blocks.map(id => source.standalone_markup(incoming, id)).join("") +
    trailing
  let original = session.document()
  let otree = WordTree::new(original)
  let p_node = otree.nodes[otree.children[otree.child(0, "body").unwrap()][0]]
  let parent = otree.nodes[p_node.parent]
  let (candidate, _) = original.edit_source([
    {
      node: p_node.parent,
      offset: p_node.start - parent.start,
      length: p_node.end - p_node.start,
      xml: markup,
    },
  ])
  session.accept_document(candidate, None, parts~, media~, content_revision=0)
  check_imported_relationships(session)
  // Reset revision and history so the imported document is the immutable baseline for undo.
  session.revision = 0
  session.content_revision = 0
  session.history.clear()
  session.redo.clear()
  session.history_bytes = 0
  session.flow_cache = None
  session.extracted_blocks_cache = None
  session.selection = None
  session.typing_text = None
  session.typing_format = None
  session.input_group = None
  session.vertical_x = None
  session.navigation_layout = -1
  (session, importer.diagnostics)
}
