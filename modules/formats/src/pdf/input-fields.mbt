///|
pub const FieldWidgetCount : Int32 = 4096

///|
priv struct FormField {
  number : Int32
  id : String
  name : String
  kind : String
  value : Json
  widgets : Array[(Int32, String)]
  attributes : Map[String, @syntax.PdfObject]
  reason : String
  multiline : Bool
  maxLength : Int32
  onState : String
  options : Array[(String, String)]
  exportStates : Map[Int32, String]
  needAppearances : Bool
}

///|
fn PdfSession::read_fields(
  self : PdfSession,
) -> Array[FormField] raise @failure.Failure {
  let document = self.document
  let catalog = resolve(document, @syntax.PdfIndirect(document.root()))
  let form = get(document, catalog, "AcroForm")
  let roots = get(document, form, "Fields")
  if roots == @syntax.PdfNull {
    return []
  }
  guard roots is PdfArray(roots) else {
    @failure.reject("invalid-pdf", "AcroForm Fields must be an array")
  }
  let page_widgets : Map[Int32, String] = Map([])
  for page in self.pages {
    for reference in self.page_annotation_index(page).references {
      if reference is PdfIndirect(id) &&
        is_name(raw(resolve(document, reference), "Subtype"), "Widget") {
        guard !page_widgets.contains(id) &&
          page_widgets.length() < FieldWidgetCount else {
          @failure.reject("invalid-pdf", "Duplicate or excessive PDF widget")
        }
        page_widgets[id] = page.id
      }
    }
  }
  let need_appearances = get(document, form, "NeedAppearances") ==
    @syntax.PdfBoolean(true)
  let base_reason = if raw(form, "XFA") != @syntax.PdfNull {
    "XFA forms are protected"
  } else if raw(form, "CO") != @syntax.PdfNull {
    "Calculated forms are protected"
  } else {
    ""
  }
  let fields : Array[FormField] = []
  let visited : Map[Int32, Bool] = Map([])
  let widget_owners : Set[Int32] = Set([])
  fn walk(
    reference : @syntax.PdfObject,
    parent : Map[String, @syntax.PdfObject],
    prefix : String,
    depth : Int32,
    parent_number : Int32,
  ) -> Unit raise @failure.Failure {
    guard depth < 64 &&
      reference is PdfIndirect(id) &&
      !visited.contains(id) &&
      visited.length() < 4096 else {
      @failure.reject(
        "invalid-pdf", "Cyclic, direct, or excessive PDF field tree",
      )
    }
    visited[id] = true
    let object = resolve(document, reference)
    let claimed_parent = raw(object, "Parent")
    guard claimed_parent == @syntax.PdfNull ||
      (
        parent_number > 0 &&
        claimed_parent == @syntax.PdfIndirect(parent_number)
      ) else {
      @failure.reject(
        "invalid-pdf", "PDF field tree has an inconsistent parent",
      )
    }
    let attributes = parent.copy()
    for
      key in [
        "FT", "Ff", "V", "DV", "DA", "Q", "MaxLen", "AA", "A", "RV", "DS", "Opt",
        "ODFont",
      ] {
      let value = get(document, object, key)
      if value != @syntax.PdfNull {
        attributes[key] = value
      }
    }
    let partial = get(document, object, "T")
    let name = if partial == @syntax.PdfNull {
      prefix
    } else {
      (if prefix.is_empty() { "" } else { prefix + "." }) +
      pdf_text_string(partial)
    }
    guard name.length() <= TextUnits else {
      @failure.reject("limit-exceeded", "PDF field name exceeds budget")
    }
    let kids = get(document, object, "Kids")
    let kids = match kids {
      PdfNull => []
      PdfArray(items) => items
      _ => @failure.reject("invalid-pdf", "PDF field Kids must be an array")
    }
    let terminal = kids.is_empty() ||
      kids.all(kid => {
        is_name(raw(resolve(document, kid), "Subtype"), "Widget") &&
        raw(resolve(document, kid), "T") == @syntax.PdfNull &&
        raw(resolve(document, kid), "FT") == @syntax.PdfNull
      })
    if !terminal {
      for child in kids {
        walk(child, attributes, name, depth + 1, id)
      }
      return
    }
    let widget_refs = if kids.is_empty() &&
      is_name(raw(object, "Subtype"), "Widget") {
      [reference]
    } else {
      kids
    }
    let widgets : Array[(Int32, String)] = []
    let mut reason = ""
    for widget in widget_refs {
      guard widget is PdfIndirect(number) else {
        @failure.reject("invalid-pdf", "PDF widget must be indirect")
      }
      let page = page_widgets.get(number).unwrap_or("")
      if page.is_empty() {
        reason = "Widget is not attached to a supported page"
      }
      let source = resolve(document, widget)
      guard !widget_owners.contains(number) &&
        (
          number == id ||
          raw(source, "Parent") == @syntax.PdfNull ||
          raw(source, "Parent") == reference
        ) else {
        @failure.reject(
          "invalid-pdf", "PDF widget has inconsistent or duplicate field ownership",
        )
      }
      widget_owners.insert(number)
      try {
        let flags = get(document, source, "F")
        if flags != @syntax.PdfNull && (integer(flags) & (64 | 128 | 512)) != 0 {
          reason = "Locked PDF widget"
        }
      } catch {
        _ => reason = "Malformed PDF widget flags"
      }
      for key in ["A", "AA", "StructParent"] {
        if raw(source, key) != @syntax.PdfNull {
          reason = "Widget relationship is protected: " + key
        }
      }
      widgets.push((number, page))
    }
    if widgets.is_empty() {
      reason = "Field has no supported widget"
    }
    let flags = attributes.get("Ff").map(integer).unwrap_or(0)
    if (flags & 1) != 0 && reason.is_empty() {
      reason = "Read-only PDF field"
    }
    for key in ["A", "AA", "RV", "DS"] {
      if attributes.contains(key) {
        reason = "Field action or rich text is protected: " + key
      }
    }
    let field_type = attributes.get("FT").unwrap_or(@syntax.PdfNull)
    let kind = if is_name(field_type, "Tx") {
      "text"
    } else if is_name(field_type, "Btn") && (flags & (32768 | 65536)) == 0 {
      "checkbox"
    } else if is_name(field_type, "Btn") &&
      (flags & 32768) != 0 &&
      (flags & 65536) == 0 {
      "radio"
    } else if is_name(field_type, "Ch") &&
      (flags & 131072) != 0 &&
      (flags & (262144 | 2097152)) == 0 {
      "choice"
    } else if is_name(field_type, "Ch") && (flags & 131072) == 0 {
      "list"
    } else {
      "unsupported"
    }
    let multiline = (flags & 4096) != 0 || kind == "list"
    if kind == "unsupported" ||
      (kind == "text" && (flags & (8192 | 1048576 | 16777216 | 33554432)) != 0) {
      reason = "Unsupported PDF field type or flags"
    }
    let max_length = attributes.get("MaxLen").map(integer).unwrap_or(TextUnits)
    guard max_length >= 0 else {
      @failure.reject("invalid-pdf", "Negative PDF field MaxLen")
    }
    let source_value = attributes.get("V").unwrap_or(@syntax.PdfNull)
    let mut on_state = ""
    let options : Array[(String, String)] = []
    let exportStates : Map[Int32, String] = Map([])
    if kind == "choice" || kind == "list" {
      options.append(
        choice_options(attributes.get("Opt").unwrap_or(@syntax.PdfNull)),
      ) catch {
        @failure.Failure(message~, ..) => reason = message
      }
    }
    if kind == "checkbox" || kind == "radio" {
      for (number, _) in widgets {
        let widget = document.lookup_object_or_null(number)
        let normal = widget_normal(document, widget)
        let state = if normal is PdfDictionary(states) {
          let on = states.filter(pair => pair.0 != pdf_name("Off"))
          if on.length() != 1 || get(document, normal, "Off") == @syntax.PdfNull {
            reason = "Checkbox requires Off and one actual export state"
            ""
          } else if !(resolve(document, on[0].1) is PdfStreamObject(_)) ||
            !(get(document, normal, "Off") is PdfStreamObject(_)) {
            reason = "Checkbox normal appearances are unsupported"
            ""
          } else {
            @utf8.decode_lossy(on[0].0.bytes())[1:].to_owned()
          }
        } else if need_appearances && normal == @syntax.PdfNull {
          missing_button_export(document, widget, kind, source_value)
        } else {
          reason = "Checkbox has no state appearances"
          ""
        }
        if state.is_empty() {
          if reason.is_empty() {
            reason = "Button export state cannot be determined"
          }
          continue
        }
        if kind == "checkbox" && !on_state.is_empty() && on_state != state {
          reason = "Checkbox widgets have different export states"
        }
        on_state = state
        exportStates[number] = state
        if !options.any(option => option.0 == state) {
          let tooltip = get(document, widget, "TU")
          let label = if kind == "radio" && tooltip != @syntax.PdfNull {
            pdf_text_string(tooltip)
          } else {
            state
          }
          check_pdf_text(label)
          options.push((state, label))
        }
      }
    }
    let value : Json = if kind == "text" {
      let text = if source_value == @syntax.PdfNull {
        ""
      } else {
        pdf_text_string(source_value)
      }
      check_pdf_text(text)
      Json(text)
    } else if kind == "checkbox" {
      Json(is_name(source_value, on_state) && !on_state.is_empty())
    } else if kind == "radio" {
      let chosen = options.filter(option => is_name(source_value, option.0))
      if chosen.is_empty() {
        Json("")
      } else {
        Json(chosen[0].0)
      }
    } else if kind == "choice" {
      let chosen = if source_value == @syntax.PdfNull {
        ""
      } else {
        pdf_text_string(source_value)
      }
      if !chosen.is_empty() && !options.any(option => option.0 == chosen) {
        reason = "Choice value is not in its option list"
      }
      Json(chosen)
    } else if kind == "list" {
      let selected = match source_value {
        PdfNull => []
        PdfString(_) => {
          let text = pdf_text_string(source_value)
          if text.is_empty() {
            []
          } else {
            [text]
          }
        }
        PdfArray(items) => items.map(pdf_text_string)
        _ => {
          reason = "Unsupported list field value"
          []
        }
      }
      if selected.any(value => !options.any(option => option.0 == value)) ||
        ((flags & 2097152) == 0 && selected.length() > 1) {
        reason = "List values do not match the field options"
      }
      Json(selected)
    } else {
      Json::null()
    }
    fields.push({
      number: id,
      id: "\{id}:\{self.generations.get(id).unwrap_or(0)}",
      name,
      kind,
      value,
      widgets,
      attributes,
      reason: if base_reason.is_empty() {
        reason
      } else {
        base_reason
      },
      multiline,
      maxLength: max_length.min(TextUnits),
      onState: on_state,
      options,
      exportStates,
      needAppearances: need_appearances,
    })
  }
  let inherited : Map[String, @syntax.PdfObject] = Map([])
  for key in ["DA", "Q"] {
    let value = get(document, form, key)
    if value != @syntax.PdfNull {
      inherited[key] = value
    }
  }
  for reference in roots {
    walk(reference, inherited, "", 0, 0)
  }
  fields
}

///|
#derive(ToJson)
priv struct PdfQueryFieldOption {
  value : String
  label : String
}

///|
priv struct PdfQueryFieldWidget {
  id : String
  page : String
  placement : PdfPlacement?
  exportValue : String
}

///|
impl ToJson for PdfQueryFieldWidget with fn to_json(widget) {
  {
    "id": widget.id,
    "page": widget.page,
    "placement": match widget.placement {
      Some(placement) => Json(placement)
      None => Json::null()
    },
    "exportValue": widget.exportValue,
  }
}

///|
#derive(ToJson)
priv struct PdfQueryField {
  id : String
  name : String
  kind : String
  value : Json
  readOnlyReason : String
  multiline : Bool
  maxLength : Int32
  options : Array[PdfQueryFieldOption]
  multiSelect : Bool
  widgets : Array[PdfQueryFieldWidget]
}

///|
fn FormField::radio_export_value(self : FormField, widget : Int32) -> String {
  if self.kind == "radio" {
    self.exportStates.get(widget).unwrap_or("")
  } else {
    ""
  }
}

///|
fn PdfSession::query_widget_placement(
  self : PdfSession,
  widget : Int32,
  page : SourcePage?,
) -> PdfPlacement? {
  guard page is Some(page) else { return None }
  let placements = self.overlayIndex.widget_placements
  let key = (widget, page.id)
  if placements.get(key) is Some(summary) {
    return summary.value
  }
  let dependencies = Set([widget, page.number])
  let document = self.document
  let value = try {
    let object = document.lookup_object_or_null(widget)
    let flags = get(document, object, "F", dependencies~)
    if flags != @syntax.PdfNull && (integer(flags) & (1 | 2 | 32)) != 0 {
      None
    } else {
      let placement = field_widget_placement(
        document,
        object,
        page,
        dependencies~,
      )
      if placement.width > 0 && placement.height > 0 {
        Some(placement)
      } else {
        None
      }
    }
  } catch {
    _ => None
  }
  if placements.length() < FieldWidgetCount {
    placements[key] = { value, dependencies, }
  }
  value
}

///|
fn PdfSession::field_query(
  self : PdfSession,
  field : FormField,
  pages : Map[String, SourcePage],
) -> PdfQueryField raise @failure.Failure {
  {
    id: field.id,
    name: field.name,
    kind: field.kind,
    value: field.value,
    readOnlyReason: field.reason,
    multiline: field.multiline,
    maxLength: field.maxLength,
    options: field.options.map(option => { value: option.0, label: option.1, }),
    multiSelect: field.kind == "list" &&
    (field.attributes.get("Ff").map(integer).unwrap_or(0) & 2097152) != 0,
    widgets: field.widgets.map(widget => {
      id: widget.0.to_string(),
      page: widget.1,
      placement: self.query_widget_placement(widget.0, pages.get(widget.1)),
      exportValue: field.radio_export_value(widget.0),
    }),
  }
}

///|
pub fn PdfSession::set_field(
  self : PdfSession,
  revision : Int32,
  id : String,
  value : Json,
  supplied : @layout.TextProbe,
  profile : Map[String, String],
) -> Json raise @failure.Failure {
  let tx = self.transaction(revision)
  pdf_bound(self.budget, () => {
    guard self.field_index().1.get(id) is Some(field) else {
      @failure.reject("invalid-operation", "Unknown PDF field")
    }
    guard field.reason.is_empty() else {
      @failure.reject("protected-content", field.reason)
    }
    if field.kind == "radio" || field.kind == "choice" || field.kind == "list" {
      tx.fill_option_field(field, value, supplied, profile)
    } else if field.kind == "checkbox" {
      guard value is (True | False) else {
        @failure.reject("invalid-operation", "Checkbox requires a boolean")
      }
      let state = if value is True { field.onState } else { "Off" }
      tx.objects[field.number] = tx
        .object(field.number)
        .with_entry(pdf_name("V"), tag(state))
      for (number, _) in field.widgets {
        tx.set_button_appearance(field, number, state)
      }
    } else {
      guard value is String(text) else {
        @failure.reject("invalid-operation", "Text field requires a string")
      }
      check_pdf_text(text)
      guard text.length() <= field.maxLength &&
        (field.multiline || (!text.contains("\n") && !text.contains("\r"))) else {
        @failure.reject(
          "invalid-text", "Text field exceeds MaxLen or single-line constraints",
        )
      }
      if value == field.value &&
        (
          !field.needAppearances ||
          field.widgets.all(widget => {
            widget_normal(self.document, tx.object(widget.0)) != @syntax.PdfNull
          })
        ) {
        return self.query()
      }
      for (number, page) in field.widgets {
        let appearance = field_appearance(
          tx,
          field,
          number,
          self.page(page),
          text,
          supplied,
          profile,
        )
        tx.objects[number] = tx
          .object(number)
          .with_entry(pdf_name("AP"), dict([("N", appearance)]))
      }
      tx.objects[field.number] = tx
        .object(field.number)
        .with_entry(pdf_name("V"), pdf_string(text))
    }
    tx.commit(self.current, overlay_only=true)
  })
}
