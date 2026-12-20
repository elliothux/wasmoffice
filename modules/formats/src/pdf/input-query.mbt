///|
#derive(ToJson)
priv struct PdfQueryPage {
  id : String
  object : Int32
  generation : Int32
  width : Double
  height : Double
  rotate : Int32
}

///|
fn SourcePage::query_page(self : SourcePage) -> PdfQueryPage {
  {
    id: self.id,
    object: self.number,
    generation: self.generation,
    width: self.width,
    height: self.height,
    rotate: self.rotate,
  }
}

///|
#derive(ToJson)
priv struct PdfQueryAnnotation {
  id : String
  page : String
  kind : String
  text : String
  readOnlyReason : String
}

///|
#derive(ToJson)
priv struct PdfQueryState {
  revision : Int32
  contentRevision : Int32
  page : String
  pages : Json
  annotations : Json
  fields : Json
  readOnlyReason : String
  pageOrderReason : String
  canRotatePages : Bool
  linearized : Bool
  rangeBacked : Bool
  canUndo : Bool
  canRedo : Bool
  historyBytes : Int32
  modified : Bool
  diagnostics : Array[String]
}

///|
priv struct PageAnnotationSummary {
  dependencies : Set[Int32]
  items : Array[Json]
}

///|
priv struct WidgetPlacementSummary {
  value : PdfPlacement?
  dependencies : Set[Int32]
}

///|
fn PdfSession::annotation_summary(
  self : PdfSession,
  page : SourcePage,
  count : Int32,
) -> Array[Json] raise @failure.Failure {
  if self.overlayIndex.summaries.get(page.id) is Some(summary) {
    guard summary.items.length() <= 4096 - count else {
      @failure.reject("limit-exceeded", "PDF annotations exceed budget")
    }
    return summary.items
  }
  let document = self.document
  let dependencies = Set([page.number])
  let page_object = document.lookup_object_or_null(page.number)
  ignore(get(document, page_object, "Annots", dependencies~))
  let items : Array[Json] = []
  for index, reference in self.page_annotation_index(page).references {
    let object = resolve(document, reference, dependencies~)
    if is_name(raw(object, "Subtype"), "Popup") {
      continue
    }
    let contents = get(document, object, "Contents", dependencies~)
    let id = self.annotation_identity(page, reference, index)
    let subtype = match get(document, object, "Subtype", dependencies~) {
      PdfNameObject(name) => @utf8.decode_lossy(name.bytes())[1:].to_owned()
      _ => "Unknown"
    }
    check_pdf_text(subtype)
    let text = if contents == @syntax.PdfNull {
      ""
    } else {
      pdf_text_string(contents)
    }
    check_pdf_text(text)
    let reason = if reference is PdfIndirect(_) {
      annotation_reason(document, object, dependencies~)
    } else {
      "Direct annotation is protected"
    }
    guard items.length() < 4096 - count else {
      @failure.reject("limit-exceeded", "PDF annotations exceed budget")
    }
    let annotation : PdfQueryAnnotation = {
      id,
      page: page.id,
      kind: subtype,
      text,
      readOnlyReason: reason,
    }
    items.push(ToJson::to_json(annotation))
  }
  self.overlayIndex.summaries[page.id] = { dependencies, items, }
  items
}

///|
pub fn PdfSession::current_revision(
  self : PdfSession,
) -> Int32 raise @failure.Failure {
  self.check(self.revision)
  self.revision
}

///|
pub fn PdfSession::query(self : PdfSession) -> Json raise @failure.Failure {
  self.check(self.revision)
  pdf_bound(self.budget, () => {
    let annotations : Array[Json] = []
    for page in (if self.ranged is None { self.pages } else { [] }) {
      annotations.append(self.annotation_summary(page, annotations.length()))
    }
    let order_reason = if self.ranged is None {
      self.page_order_reason()
    } else {
      self.readOnlyReason
    }
    let pages = self.overlayIndex.query_pages.unwrap_or_else(() => {
      let pages = ToJson::to_json(self.pages.map(SourcePage::query_page))
      self.overlayIndex.query_pages = Some(pages)
      pages
    })
    let fields = if self.ranged is None {
      let fields = self.fields()
      let widget_pages : Map[String, SourcePage] = Map([])
      if !fields.is_empty() {
        for page in self.pages {
          widget_pages[page.id] = page
        }
      }
      fields.map(field => ToJson::to_json(self.field_query(field, widget_pages)))
    } else {
      []
    }
    let state : PdfQueryState = {
      revision: self.revision,
      contentRevision: self.stateId,
      page: self.current,
      pages,
      annotations: Json::array(annotations),
      fields: Json::array(fields),
      readOnlyReason: self.readOnlyReason,
      pageOrderReason: order_reason,
      canRotatePages: if self.ranged is Some(source) {
        source.protection.is_empty()
      } else {
        self.readOnlyReason.is_empty()
      },
      rangeBacked: self.ranged is Some(_),
      linearized: match self.ranged {
        Some(source) => source.reader.uses_linearized_hint()
        None => false
      },
      canUndo: !self.undo.is_empty(),
      canRedo: !self.redo.is_empty(),
      historyBytes: self.historyBytes,
      modified: self.stateId != 0,
      diagnostics: if self.readOnlyReason.is_empty() {
        []
      } else {
        let source_diagnostics = match self.ranged {
          Some(source) if !source.protection.is_empty() => [source.protection]
          _ => []
        }
        [self.readOnlyReason, ..self.recoveryDiagnostics, ..source_diagnostics]
      },
    }
    ToJson::to_json(state)
  })
}
