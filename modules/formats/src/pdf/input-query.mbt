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

///|
#derive(ToJson)
priv struct PdfCapability {
  action : String
  status : String
  reason : String
  scope : String
  requiredResources : Array[String]
}

///|
#derive(ToJson)
priv struct PdfFidelityRisk {
  kind : String
  severity : String
  reason : String
  scope : String
}

///|
#derive(ToJson)
priv struct PdfInspectDiagnostic {
  code : String
  part : String
  message : String
  action : String
}

///|
fn PdfSession::inspect_metadata(
  self : PdfSession,
) -> (Map[String, Json], PdfInspectDiagnostic?) {
  let metadata : Map[String, Json] = Map([])
  if self.closed {
    return (metadata, None)
  }
  let mut diag : PdfInspectDiagnostic? = None
  self.read_source("inspect-metadata", () => {
    let info = get(self.document, self.document.trailer_dict(), "Info")
    let xmp = self.xmp_metadata() catch { _ => None }
    for
      key in [
        "Title", "Author", "Subject", "Keywords", "Creator", "Producer", "CreationDate",
        "ModDate",
      ] {
      let value = get(self.document, info, key)
      let text = if value == @syntax.PdfNull {
        match xmp {
          Some((_, _, leaves)) =>
            leaves.get(key).map(node => node.text).unwrap_or("")
          None => ""
        }
      } else {
        pdf_text_string(value) catch {
          _ => ""
        }
      }
      if !text.is_empty() {
        metadata[key] = Json::string(text)
      }
    }
  }) catch {
    @failure.Failure(code="source-range-required", message~, ..) => {
      if self.ranged is Some(source) &&
        source.operation == Some("inspect-metadata") {
        self.document.sdk_clear_loaded_objects()
        source.operation = None
      }
      diag = Some({
        code: "metadata-unavailable",
        part: "trailer-info",
        message: "PDF metadata requires additional byte range: " + message,
        action: "supply-range",
      })
    }
    @failure.Failure(code~, message~, ..) =>
      diag = Some({
        code: "metadata-unavailable",
        part: "trailer-info",
        message: code + ": " + message,
        action: "inspect-full-source",
      })
  }
  (metadata, diag)
}

///|
fn PdfSession::inspect_capabilities(self : PdfSession) -> Array[PdfCapability] {
  if self.closed {
    return ["view", "edit", "save", "extract", "render", "export"].map(action => {
      action,
      status: "denied",
      reason: "PDF session is closed",
      scope: "document",
      requiredResources: [],
    })
  }
  let edit_cap : PdfCapability = match self.ranged {
    Some(source) =>
      if source.protection.is_empty() {
        {
          action: "edit",
          status: "restricted",
          reason: self.readOnlyReason,
          scope: "page-rotation",
          requiredResources: [],
        }
      } else {
        {
          action: "edit",
          status: "denied",
          reason: source.protection,
          scope: "document",
          requiredResources: [],
        }
      }
    None =>
      if !self.readOnlyReason.is_empty() {
        {
          action: "edit",
          status: "denied",
          reason: self.readOnlyReason,
          scope: "document",
          requiredResources: [],
        }
      } else if !self.permissions.can_edit {
        {
          action: "edit",
          status: "denied",
          reason: "PDF /P permissions forbid content modification",
          scope: "document",
          requiredResources: [],
        }
      } else if !self.permissions.can_annotate ||
        !self.permissions.can_fill_forms ||
        !self.permissions.can_assemble {
        {
          action: "edit",
          status: "restricted",
          reason: "PDF /P permissions restrict annotations, form filling, or page assembly",
          scope: "document",
          requiredResources: ["fonts"],
        }
      } else {
        {
          action: "edit",
          status: "supported",
          reason: "",
          scope: "document",
          requiredResources: ["fonts"],
        }
      }
  }
  let save_cap : PdfCapability = match self.ranged {
    Some(source) =>
      if source.protection.is_empty() {
        {
          action: "save",
          status: "restricted",
          reason: "Range-backed PDF supports incremental save of page rotations only",
          scope: "page-rotation",
          requiredResources: [],
        }
      } else {
        {
          action: "save",
          status: "denied",
          reason: source.protection,
          scope: "document",
          requiredResources: [],
        }
      }
    None =>
      if !self.readOnlyReason.is_empty() {
        {
          action: "save",
          status: "restricted",
          reason: self.readOnlyReason,
          scope: "source-passthrough",
          requiredResources: [],
        }
      } else {
        {
          action: "save",
          status: "supported",
          reason: "",
          scope: "document",
          requiredResources: [],
        }
      }
  }
  let extract_cap : PdfCapability = if !self.can_extract_content() {
    {
      action: "extract",
      status: "denied",
      reason: "PDF encryption permissions forbid text and content extraction",
      scope: "document",
      requiredResources: [],
    }
  } else if !self.permissions.can_copy {
    {
      action: "extract",
      status: "restricted",
      reason: "PDF permissions forbid copying; accessibility extraction is permitted",
      scope: "text",
      requiredResources: ["fonts"],
    }
  } else {
    {
      action: "extract",
      status: "supported",
      reason: "",
      scope: "document",
      requiredResources: ["fonts"],
    }
  }
  let export_cap : PdfCapability = if !self.can_extract_content() {
    {
      action: "export",
      status: "denied",
      reason: "PDF encryption permissions forbid extraction for export",
      scope: "document",
      requiredResources: [],
    }
  } else if !self.readOnlyReason.is_empty() {
    {
      action: "export",
      status: "restricted",
      reason: self.readOnlyReason,
      scope: "text-export",
      requiredResources: ["fonts"],
    }
  } else {
    {
      action: "export",
      status: "supported",
      reason: "",
      scope: "document",
      requiredResources: ["fonts"],
    }
  }
  [
    {
      action: "view",
      status: "supported",
      reason: "",
      scope: "document",
      requiredResources: ["fonts"],
    },
    edit_cap,
    save_cap,
    extract_cap,
    {
      action: "render",
      status: "supported",
      reason: "",
      scope: "page",
      requiredResources: ["fonts", "host-raster"],
    },
    export_cap,
  ]
}

///|
pub fn PdfSession::inspect_full(self : PdfSession) -> Json {
  let pages : Array[Json] = []
  for index, page in self.pages {
    pages.push({
      "page": index + 1,
      "id": page.id,
      "width": page.width,
      "height": page.height,
      "rotate": page.rotate,
    })
  }
  let (metadata, metadata_diag) = self.inspect_metadata()
  let capabilities = self.inspect_capabilities()
  let risks : Array[PdfFidelityRisk] = []
  if !self.readOnlyReason.is_empty() {
    risks.push({
      kind: "write-prohibited",
      severity: "high",
      reason: self.readOnlyReason,
      scope: "document",
    })
    risks.push({
      kind: "source-only-preserved",
      severity: "medium",
      reason: "Original PDF source bytes are preserved without clean rewrite",
      scope: "document",
    })
  }
  if self.permissions.signed {
    risks.push({
      kind: "signature-unverified",
      severity: "high",
      reason: "Signed PDF signatures have not been verified",
      scope: "document",
    })
  }
  if self.permissions.certified {
    risks.push({
      kind: "certified-document",
      severity: "high",
      reason: "Certified PDF /Perms restricts modifications",
      scope: "document",
    })
  }
  if !self.recoveryDiagnostics.is_empty() {
    risks.push({
      kind: "display-degradation",
      severity: "medium",
      reason: "Source PDF required structural recovery",
      scope: "document",
    })
  }
  let mut font_risk = false
  let mut loss_risk = false
  for _, view in self.views {
    if !view.textComplete || !view.displayComplete {
      loss_risk = true
    }
    for diag in view.diagnostics {
      if diag.has_prefix("Explicit font substitution:") ||
        diag.has_prefix("Font cannot be displayed") {
        font_risk = true
      }
    }
  }
  if font_risk {
    risks.push({
      kind: "font-substitution",
      severity: "medium",
      reason: "One or more PDF fonts required substitution or were missing",
      scope: "page",
    })
  }
  if loss_risk {
    risks.push({
      kind: "possible-loss",
      severity: "medium",
      reason: "Cached page view reported incomplete text mapping or display rendering",
      scope: "page",
    })
  }
  let all_diagnostics : Array[PdfInspectDiagnostic] = []
  if self.closed {
    all_diagnostics.push({
      code: "closed-session",
      part: "session",
      message: "PDF session is closed",
      action: "reopen-document",
    })
  }
  if !self.readOnlyReason.is_empty() {
    all_diagnostics.push({
      code: if self.permissions.signed {
        "signed-pdf"
      } else if self.permissions.certified {
        "certified-pdf"
      } else if self.permissions.encrypted {
        "encrypted-pdf"
      } else {
        "read-only"
      },
      part: "document",
      message: self.readOnlyReason,
      action: "open-read-only",
    })
  }
  if !self.can_extract_content() {
    all_diagnostics.push({
      code: "permission-denied",
      part: "encrypt",
      message: "Extraction and copying are forbidden by PDF /P permissions",
      action: "unlock-with-owner-password",
    })
  }
  for diag in self.recoveryDiagnostics {
    all_diagnostics.push({
      code: "source-recovery",
      part: "xref-or-stream",
      message: diag,
      action: "preserve-source",
    })
  }
  if metadata_diag is Some(d) {
    all_diagnostics.push(d)
  }
  if self.ranged is Some(source) && !source.protection.is_empty() {
    all_diagnostics.push({
      code: "range-protection",
      part: "range-source",
      message: source.protection,
      action: "preserve-source",
    })
  }
  let max_diagnostics = 64
  let truncated = all_diagnostics.length() > max_diagnostics
  let diagnostics = if truncated {
    all_diagnostics[:max_diagnostics].to_owned()
  } else {
    all_diagnostics
  }
  {
    "format": "pdf",
    "status": if self.closed {
      "closed"
    } else {
      "ok"
    },
    "depth": "full",
    "revision": self.revision,
    "contentRevision": self.stateId,
    "modified": self.stateId != 0,
    "rangeBacked": self.ranged is Some(_),
    "linearized": match self.ranged {
      Some(source) => source.reader.uses_linearized_hint()
      None => false
    },
    "pageCount": { "value": self.pages.length(), "source": "measured" },
    "pages": pages,
    "metadata": Json::object(metadata),
    "permissions": ToJson::to_json(self.permissions),
    "capabilities": capabilities.map(ToJson::to_json),
    "fidelityRisks": risks.map(ToJson::to_json),
    "diagnostics": diagnostics.map(ToJson::to_json),
    "diagnosticsTruncated": truncated,
  }
}
