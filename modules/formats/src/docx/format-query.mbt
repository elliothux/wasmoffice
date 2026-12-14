///|
priv enum FormatSummary {
  FormatUnavailable(String)
  FormatMixed
  FormatUniform(Json)
}

///|
impl ToJson for FormatSummary with fn to_json(self) {
  match self {
    FormatUnavailable(reason) => { "kind": "unavailable", "reason": reason }
    FormatMixed => { "kind": "mixed" }
    FormatUniform(value) => { "kind": "value", "value": value }
  }
}

///|
fn[T : Eq + ToJson] format_summary(
  values : Array[T],
  reason : String,
) -> FormatSummary {
  guard values.get(0) is Some(value) else { return FormatUnavailable(reason) }
  if values.iter().any(item => item != value) {
    FormatMixed
  } else {
    FormatUniform(ToJson::to_json(value))
  }
}

///|
fn Styles::inherited_character(
  self : Styles,
  tree : WordTree,
  paragraph : Int32,
  run : Int32?,
  style~ : FormatChange[String] = Keep,
) -> RunStyle raise @failure.Failure {
  let layers = self.character_layers(tree, paragraph, run, [], style~)
  if run is Some(run) && tree.child(run, "rPr") is Some(_) {
    ignore(layers.pop())
  }
  let mut style = self.defaults
  for (tree, id, inherited) in layers {
    style = run_properties(tree, id, style, self.themes, inherited~)
  }
  style
}

///|
fn Session::formatting_styles(
  self : Session,
  tree : WordTree,
  range : ParagraphRange,
) -> (Array[RunStyle], Array[String]) raise @failure.Failure {
  let styles = self.styles([])
  let result : Array[RunStyle] = []
  let identifiers : Array[String] = []
  let collapsed = range.start.paragraph == range.end.paragraph &&
    range.start.offset == range.end.offset
  let pending = if self.selection ==
    Some({ anchor: range.start, focus: range.end, }) {
    self.typing_format
  } else {
    None
  }
  for paragraph in range.paragraphs {
    let texts = tree.paragraph_texts(paragraph)
    let mut cursor = 0
    let mut selected = false
    let first = if paragraph == range.start.paragraph {
      range.start.offset
    } else {
      0
    }
    let last = if paragraph == range.end.paragraph {
      range.end.offset
    } else {
      0x7fffffff
    }
    for index, item in texts {
      let end = cursor + inline_text(tree.nodes[item.id]).length()
      let hit = if collapsed {
        first < end ||
        (first == end && range.start.affinity == "before") ||
        index == texts.length() - 1
      } else {
        first < end && last > cursor
      }
      if hit {
        if !collapsed && tree.nodes[item.id].uri == math_uri {
          let style = self.selected_math_style(tree, item.id)
          let (value, key) = styles.queried_character(
            tree,
            paragraph,
            None,
            None,
          )
          result.push({
            ..value,
            family: style.font,
            size: style.size,
            color: style.color,
          })
          identifiers.push(key)
          selected = true
          cursor = end
          continue
        }
        let patch = if collapsed && note_reference(tree.nodes[item.id]) {
          Some(
            CharacterFormat::new(style=Clear, vertAlign=Set("baseline")).merge(
              pending.unwrap_or(CharacterFormat::new()),
            ),
          )
        } else if collapsed {
          pending
        } else {
          None
        }
        let (value, key) = styles.queried_character(
          tree,
          paragraph,
          Some(item.run),
          patch,
        )
        let text = inline_text(tree.nodes[item.id])
        if collapsed {
          result.push(
            value.caret_font(
              text,
              (first - cursor).clamp(min=0, max=text.length()),
              range.start.affinity == "before",
              styles.themes,
            ),
          )
          identifiers.push(key)
        } else {
          let selected_text = text[(first - cursor).max(0):(last - cursor).min(
            text.length(),
          )].to_owned()
          for (style, _) in value.font_runs(selected_text, styles.themes) {
            result.push(style)
            identifiers.push(key)
          }
        }
        selected = true
        if collapsed {
          break
        }
      }
      cursor = end
    }
    if !selected && texts.is_empty() {
      let patch = if collapsed { pending } else { None }
      let run = match tree.paragraph_runs(paragraph).get(0) {
        Some(run) => Some(run)
        None => tree.child(paragraph, "pPr")
      }
      let (value, key) = styles.queried_character(tree, paragraph, run, patch)
      result.push(value.caret_font("", 0, false, styles.themes))
      identifiers.push(key)
    }
  }
  (result, identifiers)
}

///|
fn Styles::queried_character(
  self : Styles,
  tree : WordTree,
  paragraph : Int32,
  run : Int32?,
  pending : CharacterFormat?,
) -> (RunStyle, String) raise @failure.Failure {
  let patch = pending.unwrap_or(CharacterFormat::new())
  let value = self.character_style(tree, paragraph, run, [], style=patch.style)
  let key = format_value(
    run
    .bind(id => tree.child(id, "rPr"))
    .bind(id => tree.value(id, "rStyle"))
    .unwrap_or(""),
    "",
    patch.style,
  )
  (
    if pending is Some(_) {
      value.formatted(
        self.inherited_character(tree, paragraph, run, style=patch.style),
        patch,
      )
    } else {
      value
    },
    key,
  )
}

///|
fn Session::formatting_range(
  self : Session,
  document : @xml.Document,
  selection : Selection,
  whole_cells~ : Bool = false,
  fields~ : Bool = false,
  notes~ : Bool = false,
  math~ : Bool = false,
) -> ParagraphRange raise @failure.Failure {
  let tree = self.tree_for(document)
  if self.tracking_context is Some(_) ||
    tree.has_review_markup(selection.anchor.paragraph) ||
    tree.has_review_markup(selection.focus.paragraph) {
    return self.review_format_range(document, selection)
  }
  let cells = if whole_cells {
    self.table_format_range(tree, selection, fields~, notes~, math~)
  } else {
    None
  }
  let range = cells.unwrap_or_else(() => {
    self.paragraph_range_in(
      document,
      tree,
      selection,
      structural=true,
      sectionBoundary=true,
      fields~,
      math=true,
      tables=true,
      notes~,
      check_layout=false,
    )
  })
  for p in self.formatting_paragraphs(document, range.paragraphs) {
    guard p.readOnlyReason.is_empty() else {
      @failure.reject("protected-content", p.readOnlyReason)
    }
  }
  if !math && !range.math_roots(tree).is_empty() {
    @failure.reject(
      "protected-content", "Formula selections support font family, size, text color and paragraph properties",
    )
  }
  range
}

///|
pub struct FormattingQuery {
  priv revision : Int32
  priv reason : String
  priv fontReason : String
  priv paragraphReason : String
  priv inputReason : String
  priv cellSelection : TableCellSelectionQuery
  priv hyperlink : Json
  priv table : TableDimensions?
  priv list : FormatSummary
  priv character : Map[String, FormatSummary]
  priv paragraph : Map[String, FormatSummary]
}

///|
pub impl ToJson for FormattingQuery with fn to_json(self) {
  {
    "revision": self.revision,
    "reason": self.reason,
    "fontReason": self.fontReason,
    "paragraphReason": self.paragraphReason,
    "inputReason": self.inputReason,
    "cellSelection": self.cellSelection,
    "hyperlink": self.hyperlink,
    "table": self.table.map(table => Json(table.value)).unwrap_or(Json::null()),
    "list": self.list,
    "character": self.character,
    "paragraph": self.paragraph,
  }
}

///|
pub extend FormattingQuery with ToJson::{to_json}

///|
pub fn FormattingQuery::has_table_cells(self : FormattingQuery) -> Bool {
  self.cellSelection.value is Some(_)
}

///|
pub fn FormattingQuery::has_table(self : FormattingQuery) -> Bool {
  self.table is Some(_)
}

///|
pub fn Session::formatting_on_layout(
  self : Session,
  formatting : FormattingQuery,
  layout : @layout.Layout,
) -> FormattingQuery raise @failure.Failure {
  self.check_revision(formatting.revision)
  guard formatting.table is Some(table) else { return formatting }
  let width = column_width_in(self.flow(), layout, table.start).min(14400)
  {
    ..formatting,
    table: Some({ ..table, value: { ..table.value, maxWidth: width, }, }),
  }
}

///|
pub fn Session::query_formatting(
  self : Session,
  revision : Int32,
  selection : Selection,
  layout? : @layout.Layout,
) -> Json raise @failure.Failure {
  Json(self.formatting_query(revision, selection, layout?))
}

///|
/// Queries all effective values in the range; mixed values never use its first character.
pub fn Session::formatting_query(
  self : Session,
  revision : Int32,
  selection : Selection,
  layout? : @layout.Layout,
) -> FormattingQuery raise @failure.Failure {
  self.check_revision(revision)
  let tree = self.tree_for(self.document())
  let mut reason = ""
  let range = try {
    let range = self.formatting_range(
      self.document(),
      selection,
      whole_cells=true,
      fields=true,
      notes=true,
    )
    self.check_document_protection()
    range
  } catch {
    @failure.Failure(
      code="invalid-position"
      | "stale-revision"
      | "closed-session"
      | "busy",
      ..
    ) as error => raise error
    @failure.Failure(message~, ..) => {
      reason = message
      None
    }
  } noraise {
    value => Some(value)
  }
  let font_range = if range is Some(_) {
    range
  } else {
    try {
      let range = self.formatting_range(
        self.document(),
        selection,
        whole_cells=true,
        fields=true,
        notes=true,
        math=true,
      )
      self.check_document_protection()
      Some(range)
    } catch {
      @failure.Failure(..) => None
    }
  }
  let (characters, character_styles) = match font_range {
    Some(range) => self.formatting_styles(tree, range)
    None => ([], [])
  }
  let paragraphs = match font_range {
    Some(range) => self.formatting_paragraphs(self.document(), range.paragraphs)
    None => []
  }
  let multiple_cells = range is Some(selected) &&
    tree.nodes[selected.start.paragraph].parent !=
    tree.nodes[selected.end.paragraph].parent
  let text_range = if multiple_cells { None } else { range }
  {
    revision,
    reason,
    fontReason: if font_range is Some(_) {
      ""
    } else {
      reason
    },
    paragraphReason: if font_range is Some(_) {
      ""
    } else {
      reason
    },
    inputReason: if reason.is_empty() {
      ""
    } else if tree.selected_control_range(selection) is Some(range) {
      try {
        self.check_document_protection()
        self.check_control_typing(tree, range)
        ""
      } catch {
        @failure.Failure(message~, ..) => message
      }
    } else if tree.control_paragraph(selection.anchor.paragraph) {
      try {
        self.check_adjacent_control_input(tree, selection)
        ""
      } catch {
        @failure.Failure(message~, ..) => message
      }
    } else if selection.anchor.paragraph == selection.focus.paragraph &&
      tree.has_review_markup(selection.anchor.paragraph) {
      try {
        self.check_document_protection()
        self.check_position(selection.anchor)
        self.check_position(selection.focus)
        ""
      } catch {
        @failure.Failure(message~, ..) => message
      }
    } else {
      try {
        self.check_document_protection()
        if self.table_format_range(
            tree,
            selection,
            fields=true,
            math=true,
            notes=true,
          )
          is None {
          ignore(
            self.paragraph_range(
              tree,
              selection,
              structural=selection.anchor.paragraph != selection.focus.paragraph,
              fields=true,
              math=true,
              notes=true,
            ),
          )
        }
        ""
      } catch {
        @failure.Failure(message~, ..) => message
      }
    },
    cellSelection: self.table_cell_selection(tree, selection) catch {
      @failure.Failure(message~, ..) => { value: None, reason: message, }
    },
    hyperlink: self.hyperlink_summary(
      tree,
      text_range,
      if multiple_cells {
        "Select one table cell to edit a hyperlink"
      } else {
        reason
      },
    ),
    table: self.table_dimensions(tree, text_range, layout),
    list: format_summary(
      match range {
        None => []
        Some(range) => {
          let styles = self.styles([])
          range.paragraphs.map(id => {
            match styles.numbering_reference(tree, id) {
              None => Json::null()
              Some((id, level)) => { "id": id, "level": level }
            }
          })
        }
      },
      reason,
    ),
    character: {
      "style": format_summary(character_styles, reason),
      "family": format_summary(characters.map(style => style.family), reason),
      "size": format_summary(characters.map(style => style.size), reason),
      "spacing": format_summary(characters.map(style => style.spacing), reason),
      "color": format_summary(characters.map(style => style.color), reason),
      "bold": format_summary(characters.map(style => style.bold), reason),
      "italic": format_summary(characters.map(style => style.italic), reason),
      "underline": format_summary(
        characters.map(style => style.underline),
        reason,
      ),
      "strike": format_summary(characters.map(style => style.strike), reason),
      "highlight": format_summary(
        characters.map(style => style.highlight),
        reason,
      ),
      "vertAlign": format_summary(
        characters.map(style => style.vertAlign),
        reason,
      ),
    },
    paragraph: {
      "style": format_summary(
        match range {
          Some(range) => {
            let default_style = self.styles([]).default_paragraph.unwrap_or("")
            range.paragraphs.map(id => {
              tree
              .child(id, "pPr")
              .bind(p => tree.value(p, "pStyle"))
              .unwrap_or(default_style)
            })
          }
          None => []
        },
        reason,
      ),
      "align": format_summary(paragraphs.map(p => p.align), reason),
      "rtl": format_summary(paragraphs.map(p => p.rtl), reason),
      "before": format_summary(paragraphs.map(p => p.before), reason),
      "after": format_summary(paragraphs.map(p => p.after), reason),
      "left": format_summary(paragraphs.map(p => p.left), reason),
      "right": format_summary(paragraphs.map(p => p.right), reason),
      "first": format_summary(paragraphs.map(p => p.first), reason),
      "line": format_summary(paragraphs.map(p => p.line.to_json()), reason),
      "tabs": format_summary(paragraphs.map(p => Json(p.tabs)), reason),
      "pageBreakBefore": format_summary(
        paragraphs.map(p => p.pageBreakBefore),
        reason,
      ),
      "keepLines": format_summary(paragraphs.map(p => p.keepLines), reason),
      "keepNext": format_summary(paragraphs.map(p => p.keepNext), reason),
      "autoSpaceDE": format_summary(
        paragraphs.map(p => {
          p.eastAsian.bind(t => t.spaceLetters).unwrap_or(true)
        }),
        reason,
      ),
      "autoSpaceDN": format_summary(
        paragraphs.map(p => {
          p.eastAsian.bind(t => t.spaceNumbers).unwrap_or(true)
        }),
        reason,
      ),
      "widowControl": format_summary(
        paragraphs.map(p => p.widowControl),
        reason,
      ),
    },
  }
}
