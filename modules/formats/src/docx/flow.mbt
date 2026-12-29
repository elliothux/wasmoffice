///|
priv struct FlowCache {
  document : @xml.Document
  parts : Map[String, @xml.Document]
  media : Map[String, Bytes]
  flow : @layout.Flow
  blocks : FlowBlocks?
}

///|
pub fn Session::flow(
  self : Session,
  retain_text~ : Bool = false,
) -> @layout.Flow raise @failure.Failure {
  let document = self.display_document()
  // Previews and transaction candidates can change without advancing revision.
  if self.flow_cache is Some(cache) &&
    cache.flow.revision == self.revision &&
    physical_equal(cache.document, document) &&
    physical_equal(cache.parts, self.parts) &&
    physical_equal(cache.media, self.media) {
    return cache.flow
  }
  let blocks = Ref(self.flow_cache.bind(cache => cache.blocks))
  let refreshed = if retain_text {
    self.refresh_text_flow(document)
  } else {
    None
  }
  let flow = if refreshed is Some(flow) {
    blocks.val = None
    flow
  } else {
    let (parts, _, _) = self.note_transition(document, self.parts)
    { ..self, parts, }.flow_from(document, blocks=Some(blocks), review=true)
  }
  self.flow_cache = Some({
    document,
    parts: self.parts,
    media: self.media,
    flow,
    blocks: blocks.val,
  })
  flow
}

///|
fn Session::refresh_text_flow(
  self : Session,
  document : @xml.Document,
) -> @layout.Flow? raise @failure.Failure {
  guard self.review_mode == "allMarkup" &&
    self.flow_cache is Some(cache) &&
    cache.flow.diagnostics.is_empty() &&
    physical_equal(cache.parts, self.parts) &&
    physical_equal(cache.media, self.media) &&
    self.main_story is Some(story) &&
    physical_equal(story.document, document) &&
    story.text_edit is Some((before, changed)) &&
    physical_equal(cache.document, before) else {
    return None
  }
  // The certified edit keeps story structure and all paragraph properties.
  let diagnostics = []
  let styles = self.styles(diagnostics)
  let paragraphs = cache.flow.paragraphs.copy()
  let mut updated = 0
  for index, old in paragraphs {
    if changed.contains(old.id) {
      let paragraph = self.paragraph(
        story.tree,
        styles,
        old.id,
        diagnostics,
        background=cache.flow.background,
      )
      guard diagnostics.is_empty() &&
        paragraph.readOnlyReason == old.readOnlyReason else {
        return None
      }
      paragraphs[index] = {
        ..old,
        spans: paragraph.spans,
        eastAsian: old.eastAsian.map(typography => {
          ..typography,
          runLanguages: paragraph.eastAsian
          .map(value => value.runLanguages)
          .unwrap_or([]),
        }),
      }
      updated += 1
    }
  }
  if updated != changed.length() || !diagnostics.is_empty() {
    return None
  }
  Some({ ..cache.flow, revision: self.revision, paragraphs, })
}

///|
fn Session::flow_from(
  self : Session,
  document : @xml.Document,
  blocks~ : Ref[FlowBlocks?]? = None,
  review~ : Bool = false,
) -> @layout.Flow raise @failure.Failure {
  let self = if review { self } else { { ..self, review_mode: "allMarkup", } }
  let tree = self.tree_for(document).review_projection(self.review_mode)
  let paragraphs : Array[@layout.Paragraph] = []
  let tables : Array[@layout.Table] = []
  let diagnostics : Array[String] = []
  let background = tree.page_background().unwrap_or("ffffff") catch {
      @failure.Failure(message~, ..) => {
        diagnostics.push("unsupported-layout:page-background:" + message)
        "ffffff"
      }
    }
  let mut styles = self.styles(diagnostics)
  let (note_refs, notes, endnotes_at) = self.layout_notes(
    tree, styles, background,
  ) catch {
    @failure.Failure(code="limit-exceeded", ..) as error => raise error
    @failure.Failure(message~, ..) => {
      diagnostics.push("unsupported-layout:notes:" + message)
      (Map([]), [], "docEnd")
    }
  }
  let (sections, grids) = self.flow_sections(
    tree, styles, diagnostics, background,
  )
  let first = sections[0]
  if diagnostics.get(0) is Some(reason) {
    styles = {
      ..styles,
      paragraph: { ..styles.paragraph, readOnlyReason: reason, },
    }
  }
  let body = tree.child(0, "body").unwrap()
  let reuse = self.flow_block_reuse(
    tree,
    body,
    background,
    styles.paragraph.readOnlyReason,
    note_refs,
    blocks,
  )
  for id in tree.body_flow_nodes(body) {
    let node = tree.nodes[id]
    if node.uri != word_uri {
      diagnostics.push("unsupported-layout:" + node.qualified)
      continue
    }
    match node.name {
      "p" | "tbl" =>
        self.append_flow_block(
          tree, styles, id, paragraphs, tables, diagnostics, background, note_refs,
          reuse,
        )
      "sectPr" => ()
      "bookmarkStart" | "bookmarkEnd" =>
        tree.check_bookmark_marker(id) catch {
          @failure.Failure(message~, ..) =>
            diagnostics.push("unsupported-layout:" + message)
        }
      "sdt" => {
        let toc = tree.contents
          .values()
          .iter()
          .find_first(toc => toc.control == Some(id) && toc.reason.is_empty())
        if toc is Some(toc) {
          self.append_flow_block(
            tree,
            styles,
            id,
            paragraphs,
            tables,
            diagnostics,
            background,
            note_refs,
            reuse,
            toc=Some(toc),
          )
        } else {
          diagnostics.push("unsupported-layout:" + node.qualified)
        }
      }
      _ => diagnostics.push("unsupported-layout:" + node.qualified)
    }
  }
  tree.flow_property_diagnostics(self.main, diagnostics, reuse.next)
  let numbered : Map[Int32, @layout.Paragraph] = Map(
    [],
    capacity=paragraphs.length(),
  )
  let backgrounds : Map[Int32, String] = Map([])
  for p in paragraphs {
    numbered[p.id] = p
  }
  fn collect(table : @layout.Table, inherited : String) -> Unit {
    for row, cells in table.rows {
      for column, cell in cells {
        let color = table.fills[row][column]
        let color = if color.is_empty() { inherited } else { color }
        for p in cell {
          numbered[p.id] = p
          if color != background {
            backgrounds[p.id] = color
          }
        }
        for child in table.nestedTables {
          if child.row == row && child.column == column {
            collect(child.table, color)
          }
        }
      }
    }
  }
  for table in tables {
    collect(table, background)
  }
  self.apply_numbering(
    tree,
    styles,
    numbered,
    background,
    backgrounds~,
    blocks=reuse.next,
    ordered=tables.is_empty(),
  )
  styles.apply_contextual_spacing(tree, numbered, blocks=reuse.next)
  let mut section = 0
  for index, body_paragraph in paragraphs {
    while section + 1 < sections.length() &&
          sections[section + 1].beforeParagraph <= index {
      section += 1
    }
    let paragraph = numbered[body_paragraph.id]
    if grids[section].linePitch > 0 && paragraph.lineGrid is Some(_) {
      numbered[paragraph.id] = grids[section].apply(paragraph)
    }
  }
  let outline_levels : Map[Int32, Int32] = Map([])
  for id, _ in numbered {
    let block = reuse.next.get(id)
    let level = if block is Some(entry) && entry.outline_level is Some(level) {
      level
    } else {
      let level = Ok(styles.outline_level(tree, id)) catch {
        @failure.Failure(message~, ..) => Err(message)
      }
      if block is Some(entry) {
        entry.outline_level = Some(level)
      }
      level
    }
    match level {
      Ok(Some(level)) => outline_levels[id] = level
      Ok(None) => ()
      Err(message) =>
        diagnostics.push("unsupported-layout:outline-level:" + message)
    }
  }
  let flow : @layout.Flow = {
    revision: self.revision,
    background,
    pageBorders: first.pageBorders,
    sectionBreaks: sections[1:].to_owned(),
    endnotesAt: endnotes_at,
    footnotesAt: first.footnotesAt,
    page: first.page,
    pageNumbering: first.pageNumbering,
    lineNumbering: first.lineNumbering,
    outlineLevels: outline_levels,
    bookmarks: Map::from_array(
      tree
      .bookmarks()
      .filter(b => b.reason.is_empty())
      .map(b => {
        let selection = b.selection.unwrap()
        (
          @layout.bookmark_name_key(b.name),
          (
            selection.anchor.paragraph,
            selection.anchor.offset,
            selection.focus.paragraph,
            selection.focus.offset,
          ),
        )
      }),
    ),
    columns: first.columns,
    paragraphs: paragraphs.map(p => numbered[p.id]),
    diagnostics,
    tables: tables.map(table => table.map_paragraphs(p => numbered[p.id])),
    headers: first.headers,
    headerDistance: first.headerDistance,
    footers: first.footers,
    footerDistance: first.footerDistance,
    notes,
    differentFirst: first.differentFirst,
    differentEven: first.differentEven,
    additiveSpacing: self.additive_spacing(),
  }
  if blocks is Some(blocks) {
    blocks.val = Some({
      source: tree.source,
      order: tree.order,
      namespaces: flow_block_namespaces(tree, body),
      parts: self.parts,
      media: self.media,
      background,
      style_reason: styles.paragraph.readOnlyReason,
      note_refs,
      field_spans: tree.field_spans,
      review_mode: self.review_mode,
      entries: reuse.next,
    })
  }
  flow
}

///|
fn Session::paragraph(
  self : Session,
  tree : WordTree,
  styles : Styles,
  id : Int32,
  document_diagnostics : Array[String],
  background~ : String = "ffffff",
  running~ : Bool = false,
  note_refs~ : Map[Int32, (String, String)] = Map([]),
) -> @layout.Paragraph raise @failure.Failure {
  let diagnostics : Array[String] = []
  let has_fields = running ||
    tree
    .descendants(id)
    .any(item => {
      tree.nodes[item].uri == word_uri &&
      ["fldSimple", "fldChar", "instrText"].contains(tree.nodes[item].name)
    })
  let cache : Map[Int32, String] = Map([])
  let fields = if has_fields {
    tree.running_fields(
      id,
      cache~,
      allowOrphanEnd=!running && tree.part == self.main,
    ) catch {
      @failure.Failure(message~, ..) => {
        cache.clear()
        if running {
          @failure.reject("unsupported-layout", message)
        }
        diagnostics.push("unsupported-layout:" + message)
        Map([])
      }
    }
  } else {
    Map([])
  }
  guard running || !fields.values().any(code => code == "STYLEREF:stored") else {
    @failure.reject(
      "unsupported-layout", "Named style references require a running area",
    )
  }
  guard !has_fields ||
    (!running && tree.nodes[tree.nodes[id].parent].name == "tc") ||
    !fields.values().any(code => code.has_prefix("TABLEFORMULA:")) else {
    @failure.reject("unsupported-layout", "Table formulas require a body cell")
  }
  guard !running ||
    !fields
    .values()
    .any(code => {
      code.has_prefix("PAGEREF:") ||
      code.has_prefix("SEQ:") ||
      code.has_prefix("REF:") ||
      code.has_prefix("CITATION:") ||
      code.has_prefix("NOTEREF:")
    }) else {
    @failure.reject(
      "unsupported-layout", "This field requires the main document story",
    )
  }
  for item in tree.descendants(id) {
    tree.diagnose_properties(item, self.main, diagnostics)
  }
  let props = tree.child(id, "pPr")
  let mut paragraph = styles.paragraph_style(tree, id, diagnostics)
  let mut run_style = styles.character_style(tree, id, None, diagnostics)
  let mark_owner = tree.review_ends.get(id).unwrap_or(id)
  let mark_base = if mark_owner == id {
    run_style
  } else {
    styles.character_style(tree, mark_owner, None, diagnostics)
  }
  let mark_props = tree.child(mark_owner, "pPr")
  let nominal_size = if mark_props is Some(props) {
    styles.run_character_style(tree, props, mark_base, diagnostics).size
  } else {
    mark_base.size
  }
  if props is Some(props) {
    paragraph = paragraph_properties(tree, props, paragraph)
  }
  let language = run_style.fonts.breakLanguage
  let run_languages = []
  let has_language_rules = paragraph.eastAsian
    is Some({ before: Some(_), .. } | { after: Some(_), .. })
  if paragraph.eastAsian is Some(typography) && has_language_rules {
    paragraph = {
      ..paragraph,
      eastAsian: Some({ ..typography, language, runLanguages: run_languages, }),
    }
  }
  let spans : Array[@layout.Span] = []
  for child in tree.children[id] {
    let node = tree.nodes[child]
    if node.uri == math_uri && ["oMath", "oMathPara"].contains(node.name) {
      ()
    } else if node.uri == word_uri && node.name == "hyperlink" {
      tree.check_hyperlink(child) catch {
        @failure.Failure(message~, ..) =>
          diagnostics.push("unsupported-layout:" + message)
      }
    } else if tree.is_bookmark(child) {
      tree.check_bookmark_marker(child) catch {
        @failure.Failure(message~, ..) =>
          diagnostics.push("unsupported-layout:" + message)
      }
    } else if tree.is_comment_marker(child) {
      tree.check_comment_marker(child) catch {
        @failure.Failure(message~, ..) =>
          diagnostics.push("unsupported-layout:" + message)
      }
    } else if node.uri == word_uri && node.name == "proofErr" {
      tree.check_proofing_marker(child) catch {
        @failure.Failure(message~, ..) =>
          diagnostics.push("unsupported-layout:" + message)
      }
    } else if node.uri == word_uri && node.name == "sdt" {
      if tree.inline_control_content(child) is None {
        diagnostics.push("unsupported-layout:" + node.qualified)
      }
    } else if has_fields && node.uri == word_uri && node.name == "fldSimple" {
      ()
    } else if !running &&
      node.uri == word_uri &&
      ["ins", "del"].contains(node.name) {
      try tree.check_text_revision(child) catch {
        @failure.Failure(..) =>
          diagnostics.push("unsupported-layout:" + node.qualified)
      } noraise {
        _ => ()
      }
    } else if Some(child) != props && (node.uri != word_uri || node.name != "r") {
      diagnostics.push("unsupported-layout:" + node.qualified)
    }
  }
  let controlled = tree.control_paragraph(id)
  for
    run in tree.paragraph_runs(
      id,
      running=has_fields,
      review=!running,
      math=true,
    ) {
    if tree.index_markers.contains(run) {
      continue
    }
    if tree.nodes[run].uri == math_uri {
      let style : @layout.TextStyle = {
        font: run_style.key(),
        size: run_style.size,
        color: run_style.text_color(background),
        underline: false,
        strike: false,
        caps: false,
        highlight: "",
        script: "baseline",
        spacing: 0,
        kerning: run_style.kerning_mode(),
        fontLeading: true,
        language: run_style.language,
      }
      try self.read_inline_math(tree, run, style) catch {
        @failure.Failure(code="limit-exceeded", ..) as error => raise error
        @failure.Failure(message~, ..) =>
          diagnostics.push("unsupported-layout:math:" + message)
      } noraise {
        frame =>
          spans.push({
            node: run,
            text: "\ufffc",
            style,
            drawing: Some(frame),
            field: "",
          })
      }
      continue
    }
    let inherited = match tree.review_run_origin(id, run) {
      Some(origin) => styles.character_style(tree, origin, None, diagnostics)
      None => run_style
    }
    let base = styles.run_character_style(tree, run, inherited, diagnostics)
    let base = if controlled &&
      tree.owning_control(run) is Some(control) &&
      control.kind == "checkbox" &&
      tree.control_checkbox_font(control, tree.control_checked(control))
      is Some(font) {
      let slots = Map::from_array(
        [
          for slot in checkbox_font_slots => (slot, (font, false))
        ],
      )
      { ..base, family: font, fonts: { ..base.fonts, slots, }, }
    } else {
      base
    }
    let row_mark = tree.nodes
      .get(tree.nodes[id].parent)
      .filter(node => node.uri == word_uri && node.name == "tc")
      .bind(node => tree.row_revision(node.parent))
    let base = if row_mark is Some(mark) {
      if tree.nodes[mark].name == "ins" {
        { ..base, underline: true, }
      } else {
        { ..base, strike: true, }
      }
    } else {
      base
    }
    let review = tree.nodes[tree.nodes[run].parent]
    let style = if self.review_mode == "allMarkup" &&
      review.uri == word_uri &&
      review.name == "ins" {
      { ..base, underline: true, }
    } else if self.review_mode == "allMarkup" &&
      review.uri == word_uri &&
      review.name == "del" {
      { ..base, strike: true, }
    } else {
      base
    }
    for content in tree.children[run] {
      let item = tree.nodes[content]
      if has_fields && ["fldChar", "instrText"].contains(item.name) {
        continue
      }
      if fields.get(content)
        is Some("" | "TABLEFORMULA-RESULT" | "FIELD-INSTRUCTION-RESULT") {
        continue
      }
      if item.uri != word_uri {
        diagnostics.push("unsupported-layout:" + item.qualified)
        continue
      }
      let image = if item.name == "drawing" {
        Some(self.drawing_frame(tree, content))
      } else if item.name == "pict" {
        let frame = self.vml_frame(tree, content)
        guard running || frame.content is @layout.Shape(_) else {
          @failure.reject(
            "unsupported-layout", "Body VML text boxes require editing isolation",
          )
        }
        Some(frame)
      } else if item.name == "object" {
        Some(self.ole_preview(tree, content))
      } else {
        None
      }
      let sym_style = if item.name == "sym" {
        let sym_font = item.attribute("font", uri=word_uri).unwrap_or("")
        let sym_char = item.attribute("char", uri=word_uri).unwrap_or("")
        let valid_hex = !sym_char.is_empty() &&
          sym_char.length() <= 6 &&
          sym_char.iter().all(ch => ch.is_ascii_hexdigit())
        let code = if valid_hex {
          @string.parse_int(sym_char[:], radix=16) catch {
            _ => 0
          }
        } else {
          0
        }
        if !sym_font.is_empty() &&
          sym_font.length() <= 200 &&
          code > 0 &&
          code <= 0x10ffff &&
          !(code >= 0xd800 && code <= 0xdfff) {
          Some((sym_font, code.unsafe_to_char().to_string()))
        } else {
          None
        }
      } else {
        None
      }
      let text = match item.name {
        "t" => cache.get(content).unwrap_or(item.text)
        "delText" if review.uri == word_uri && review.name == "del" => item.text
        "br" => inline_text(item).replace_all(old="\u2028", new="\n")
        "cr" => "\n"
        "tab" => "\t"
        "sym" =>
          match sym_style {
            Some((_, sym_text)) => sym_text
            None => {
              diagnostics.push("unsupported-layout:" + item.qualified)
              continue
            }
          }
        "drawing" | "object" | "pict" => "\ufffc"
        "footnoteReference"
        | "endnoteReference"
        | "footnoteRef"
        | "endnoteRef" if note_refs.contains(content) => note_refs[content].0
        "rPr" | "lastRenderedPageBreak" => continue
        "commentReference" => {
          tree.check_comment_marker(content) catch {
            @failure.Failure(message~, ..) =>
              diagnostics.push("unsupported-layout:" + message)
          }
          continue
        }
        _ => {
          diagnostics.push("unsupported-layout:" + item.qualified)
          continue
        }
      }
      let field = note_refs
        .get(content)
        .map(pair => pair.1)
        .unwrap_or_else(() => fields.get(content).unwrap_or(""))
      // shortcut: Named running STYLEREF retains each cached run until field recalculation is implemented.
      let field = if field == "STYLEREF:stored" { "" } else { field }
      if has_language_rules && style.fonts.breakLanguage != language {
        run_languages.push((content, style.fonts.breakLanguage))
      }
      let runs = match sym_style {
        Some((sym_font, sym_text)) =>
          [
            (
              {
                ..style,
                family: sym_font,
                language: style.fonts.slot_language("ascii"),
              },
              sym_text,
            ),
          ]
        None =>
          if field.is_empty() {
            style.font_runs(text, styles.themes)
          } else {
            style.font_runs("0", styles.themes).map(pair => (pair.0, text))
          }
      }
      for (style, text) in runs {
        spans.push({
          node: content,
          text,
          style: {
            font: style.key(),
            size: style.size,
            color: style.text_color(background),
            underline: style.underline,
            strike: style.strike,
            caps: style.caps,
            highlight: highlight_color(style.highlight),
            script: style.vertAlign,
            spacing: style.spacing,
            kerning: style.kerning_mode(),
            fontLeading: true,
            language: style.language,
          },
          drawing: image,
          field,
        })
      }
    }
  }
  if spans.is_empty() {
    let run = match tree.paragraph_runs(id).get(0) {
      Some(run) => Some(run)
      None => props
    }
    if run is Some(run) {
      run_style = styles.run_character_style(tree, run, run_style, diagnostics)
    }
    run_style = run_style.font_runs("", styles.themes)[0].0
    spans.push({
      node: id,
      text: "",
      style: {
        font: run_style.key(),
        size: run_style.size,
        color: run_style.text_color(background),
        underline: run_style.underline,
        strike: run_style.strike,
        caps: run_style.caps,
        highlight: highlight_color(run_style.highlight),
        script: run_style.vertAlign,
        spacing: run_style.spacing,
        kerning: run_style.kerning_mode(),
        fontLeading: true,
        language: run_style.language,
      },
      drawing: None,
      field: "",
    })
  }
  if spans.any(span => tree.nodes[span.node].name == "oMathPara") &&
    spans.any(span => {
      span.text.iter().any(ch => ['\u2028', '\u000b', '\u000c'].contains(ch))
    }) {
    diagnostics.push(
      "unsupported-layout:math:Display math line breaks require block-line layout",
    )
  }
  let display = spans.filter(span => !span.text.is_empty()) is [span] &&
    tree.nodes[span.node].name == "oMathPara" &&
    styles.numbering_reference(tree, id) is None
  let control = tree.children[id]
    .iter()
    .find_first(child => {
      tree.nodes[child].uri == word_uri && tree.nodes[child].name == "sdt"
    })
  if control is Some(control) && styles.numbering_reference(tree, id) is None {
    let inside = Set::from_array(tree.descendants(control))
    // ONLYOFFICE omits first-line indentation for a standalone inline content control.
    if spans.any(span => !span.text.is_empty()) &&
      spans.all(span => span.text.is_empty() || inside.contains(span.node)) {
      paragraph = { ..paragraph, first: 0, }
    }
  }
  for i, span in spans {
    if span.drawing is Some(frame) && frame.content is Math(formula) {
      spans[i] = {
        ..span,
        drawing: Some({
          ..frame,
          content: Math(
            @layout.MathFormula::new(
              formula.expression,
              formula.style,
              display~,
            ),
          ),
        }),
      }
    }
  }
  if spans.filter(span => !span.text.is_empty()) is [span] &&
    tree.nodes[span.node].name == "oMathPara" &&
    styles.numbering_reference(tree, id) is None {
    try self.math_display_alignment(tree, span.node) catch {
      @failure.Failure(message~, ..) =>
        diagnostics.push("unsupported-layout:math:" + message)
    } noraise {
      align => if align is Some(align) { paragraph = { ..paragraph, align, } }
    }
  }
  if paragraph.align != "left" &&
    paragraph.align != "center" &&
    paragraph.align != "right" &&
    paragraph.align != "both" {
    let message = "unsupported-layout:alignment-" + paragraph.align
    if !diagnostics.contains(message) {
      diagnostics.push(message)
    }
  }
  for message in diagnostics {
    if !document_diagnostics.contains(message) {
      document_diagnostics.push(message)
    }
  }
  let picture_reason = if spans.any(span => span.drawing is Some(_)) {
    try {
      self.check_native_drawings(tree, id)
      paragraph.readOnlyReason
    } catch {
      @failure.Failure(message~, ..) => message
    }
  } else {
    paragraph.readOnlyReason
  }
  {
    ..paragraph,
    nominalSize: nominal_size,
    frame: tree.paragraph_frame(id) catch {
      @failure.Failure(..) => None
    },
    spans,
    container: if tree.nodes[id].parent >= 0 &&
      tree.nodes[tree.nodes[id].parent].name == "tc" &&
      tree.nodes[tree.nodes[id].parent].uri == word_uri {
      tree.nodes[id].parent
    } else {
      0
    },
    readOnlyReason: diagnostics
    .get(0)
    .unwrap_or(
      if tree
        .descendants(id)
        .any(item => {
          tree.nodes[item].uri == word_uri &&
          revision_element(tree.nodes[item].name)
        }) {
        try {
          ignore(tree.review_text_parts(id))
          ""
        } catch {
          @failure.Failure(..) =>
            "Tracked revisions require review before editing"
        }
      } else if tree.contents.get(id) is Some(contents) {
        contents.edit_reason()
      } else if tree.field_spans.contains(id) {
        "Cross-paragraph field results require field editing"
      } else if tree.children[id].any(child => {
          tree.nodes[child].uri == word_uri &&
          tree.nodes[child].name == "sdt" &&
          tree.content_control(child) is None
        }) {
        "Citation content controls require citation editing"
      } else if !running && has_fields {
        try {
          tree.check_editable_paragraph(
            id,
            part=self.main,
            pictures=true,
            fields=true,
            math=true,
            notes=true,
          )
          picture_reason
        } catch {
          @failure.Failure(..) => "Page fields require field editing"
        }
      } else {
        picture_reason
      },
    ),
  }
}
