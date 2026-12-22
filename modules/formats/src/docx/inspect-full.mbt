///|
let core_props_rel = "http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties"

///|
let extended_props_rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties"

///|
let dc_uri = "http://purl.org/dc/elements/1.1/"

///|
let dcterms_uri = "http://purl.org/dc/terms/"

///|
let cp_uri = "http://schemas.openxmlformats.org/package/2006/metadata/core-properties"

///|
let inspect_diagnostic_limit : Int32 = 256

///|
#derive(ToJson)
priv struct InspectCapability {
  action : String
  status : String
  reason : String
  scope : String
  requiredResources : Array[String]
}

///|
#derive(ToJson)
priv struct InspectRisk {
  kind : String
  severity : String
  part : String
  message : String
}

///|
#derive(ToJson)
priv struct InspectDiagnostic {
  code : String
  part : String
  action : String
  message : String
}

///|
fn push_inspect_diagnostic(
  diagnostics : Array[InspectDiagnostic],
  truncated : Ref[Bool],
  code : String,
  part : String,
  action : String,
  message : String,
) -> Unit {
  if diagnostics
    .iter()
    .any(d => d.code == code && d.part == part && d.message == message) {
    return
  }
  if diagnostics.length() >= inspect_diagnostic_limit {
    truncated.val = true
    return
  }
  diagnostics.push({ code, part, action, message, })
}

///|
fn push_inspect_risk(
  risks : Array[InspectRisk],
  kind : String,
  severity : String,
  part : String,
  message : String,
) -> Unit {
  if risks
    .iter()
    .any(r => r.kind == kind && r.part == part && r.message == message) {
    return
  }
  risks.push({ kind, severity, part, message, })
}

///|
fn empty_doc_props_metadata() -> Json {
  {
    "title": Json::null(),
    "author": Json::null(),
    "subject": Json::null(),
    "description": Json::null(),
    "keywords": Json::null(),
    "lastModifiedBy": Json::null(),
    "created": Json::null(),
    "modified": Json::null(),
    "category": Json::null(),
    "contentStatus": Json::null(),
    "language": Json::null(),
    "application": Json::null(),
    "appVersion": Json::null(),
    "company": Json::null(),
    "manager": Json::null(),
    "template": Json::null(),
    "sources": Json::array([]),
  }
}

///|
fn collect_doc_props_metadata(
  session : Session,
  diagnostics : Array[InspectDiagnostic],
  truncated : Ref[Bool],
) -> Json {
  let mut title : String? = None
  let mut author : String? = None
  let mut subject : String? = None
  let mut description : String? = None
  let mut keywords : String? = None
  let mut last_modified_by : String? = None
  let mut created : String? = None
  let mut modified : String? = None
  let mut category : String? = None
  let mut content_status : String? = None
  let mut language : String? = None
  let mut application : String? = None
  let mut app_version : String? = None
  let mut company : String? = None
  let mut manager : String? = None
  let mut template : String? = None
  let sources : Array[String] = []
  let links = session.relationships() catch {
    @failure.Failure(code~, message~, part~, ..) => {
      push_inspect_diagnostic(
        diagnostics, truncated, code, part, "check-package", message,
      )
      return empty_doc_props_metadata()
    }
  }
  fn non_empty(node : @xml.Node) -> String? {
    let text = node.text.trim().to_owned()
    if text.is_empty() {
      None
    } else {
      Some(text)
    }
  }
  for rel in links {
    if rel.owner.is_empty() && !rel.external && rel.kind == core_props_rel {
      try {
        let doc = session.part_xml(rel.target)
        sources.push(rel.target)
        for node in doc.nodes() {
          if node.parent != 0 {
            continue
          }
          if node.uri == dc_uri {
            match node.name {
              "title" => title = non_empty(node)
              "creator" => author = non_empty(node)
              "subject" => subject = non_empty(node)
              "description" => description = non_empty(node)
              "language" => language = non_empty(node)
              _ => ()
            }
          } else if node.uri == cp_uri {
            match node.name {
              "keywords" => keywords = non_empty(node)
              "lastModifiedBy" => last_modified_by = non_empty(node)
              "category" => category = non_empty(node)
              "contentStatus" => content_status = non_empty(node)
              _ => ()
            }
          } else if node.uri == dcterms_uri {
            match node.name {
              "created" => created = non_empty(node)
              "modified" => modified = non_empty(node)
              _ => ()
            }
          }
        }
      } catch {
        @failure.Failure(code~, message~, ..) =>
          push_inspect_diagnostic(
            diagnostics,
            truncated,
            code,
            rel.target,
            "check-metadata",
            message,
          )
      }
    }
    if rel.owner.is_empty() && !rel.external && rel.kind == extended_props_rel {
      try {
        let doc = session.part_xml(rel.target)
        sources.push(rel.target)
        for node in doc.nodes() {
          if node.parent != 0 {
            continue
          }
          // Never read package-reported Pages/Words/Characters/Paragraphs/Lines counts.
          match node.name {
            "Application" => application = non_empty(node)
            "AppVersion" => app_version = non_empty(node)
            "Company" => company = non_empty(node)
            "Manager" => manager = non_empty(node)
            "Template" => template = non_empty(node)
            _ => ()
          }
        }
      } catch {
        @failure.Failure(code~, message~, ..) =>
          push_inspect_diagnostic(
            diagnostics,
            truncated,
            code,
            rel.target,
            "check-metadata",
            message,
          )
      }
    }
  }
  fn opt(value : String?) -> Json {
    match value {
      Some(s) => Json(s)
      None => Json::null()
    }
  }
  {
    "title": opt(title),
    "author": opt(author),
    "subject": opt(subject),
    "description": opt(description),
    "keywords": opt(keywords),
    "lastModifiedBy": opt(last_modified_by),
    "created": opt(created),
    "modified": opt(modified),
    "category": opt(category),
    "contentStatus": opt(content_status),
    "language": opt(language),
    "application": opt(application),
    "appVersion": opt(app_version),
    "company": opt(company),
    "manager": opt(manager),
    "template": opt(template),
    "sources": sources,
  }
}

///|
fn for_each_flow_paragraph(
  flow : @layout.Flow,
  visit : (@layout.Paragraph) -> Unit,
) -> Unit {
  fn scan(paragraph : @layout.Paragraph) {
    visit(paragraph)
    for span in paragraph.spans {
      if span.drawing is Some({ content: @layout.TextBox(_, box), .. }) {
        for nested in box.paragraphs {
          scan(nested)
        }
      }
    }
  }
  for p in flow.paragraphs {
    scan(p)
  }
  for table in flow.tables {
    for p in table.paragraphs() {
      scan(p)
    }
  }
  for
    story in flow.headers.values().to_array() + flow.footers.values().to_array() {
    for p in story.all_paragraphs() {
      scan(p)
    }
  }
  for section in flow.sectionBreaks {
    for
      story in section.headers.values().to_array() +
      section.footers.values().to_array() {
      for p in story.all_paragraphs() {
        scan(p)
      }
    }
  }
  for note in flow.notes {
    for p in note.content {
      scan(p)
    }
  }
}

///|
fn collect_flow_fonts(flow : @layout.Flow) -> Array[String] {
  let seen : Set[String] = Set([])
  let fonts : Array[String] = []
  fn add_font(font : String) {
    if !font.is_empty() && !seen.contains(font) {
      seen.insert(font)
      fonts.push(font)
    }
  }
  for_each_flow_paragraph(flow, paragraph => {
    if paragraph.marker is Some(marker) {
      add_font(marker.style.font)
    }
    for span in paragraph.spans {
      if span.drawing is None || span.drawing is Some({ anchor: Some(_), .. }) {
        add_font(span.style.font)
      }
    }
  })
  fonts
}

///|
fn collect_flow_image_keys(
  session : Session,
  flow : @layout.Flow,
) -> Array[String] {
  let keys : Array[String] = []
  fn push_key(key : String) {
    if !key.is_empty() && !keys.contains(key) {
      keys.push(key)
    }
  }
  for_each_flow_paragraph(flow, paragraph => {
    for span in paragraph.spans {
      if span.drawing is Some({ content: @layout.Metafile(file), .. }) {
        for key in file.image_keys() {
          push_key(key)
        }
      }
      if span.drawing is Some({ content: @layout.Picture(key, _), .. }) {
        push_key(key)
      }
    }
  })
  let watermarks = session.watermark_images() catch { _ => [] }
  for key in watermarks {
    push_key(key)
  }
  keys
}

///|
fn inspect_protection_state(
  session : Session,
  diagnostics : Array[InspectDiagnostic],
  truncated : Ref[Bool],
) -> (Bool, Bool, Bool, Bool, String?, String) {
  let encrypted = session.encrypted_source is Some(_)
  let signed = session.opc.signed
  if encrypted {
    return (true, signed, false, false, Some("readOnly"), encrypted_docx_reason)
  }
  let mut doc_protected = false
  let mut password_required = false
  let mut edit_restriction : String? = None
  let mut reason = if signed { "Signed packages are read-only" } else { "" }
  let settings = session.settings_part() catch {
    @failure.Failure(code~, message~, part~, ..) => {
      push_inspect_diagnostic(
        diagnostics, truncated, code, part, "check-protection", message,
      )
      None
    }
  }
  if settings is Some(part) {
    try {
      let tree = WordTree::new(session.part_xml(part))
      let nodes = tree.protection_nodes()
      doc_protected = nodes.any(id => tree.protection_enabled(id))
      password_required = doc_protected &&
        nodes.any(id => {
          tree.nodes[id].attributes.any(a => {
            ["algorithmName", "cryptAlgorithmSid", "hash", "hashValue"].contains(
              a.name,
            )
          })
        })
      if doc_protected {
        edit_restriction = nodes
          .iter()
          .find_first(id => tree.protection_enabled(id))
          .bind(id => tree.nodes[id].attribute("edit", uri=word_uri))
        if reason.is_empty() {
          reason = "Document editing is protected"
        }
      }
      if nodes.length() > 1 {
        push_inspect_diagnostic(
          diagnostics, truncated, "protected-content", part, "inspect-protection",
          "Duplicate document protection settings",
        )
      }
      for id in nodes {
        tree.check_protection_node(id)
      }
    } catch {
      @failure.Failure(code~, message~, ..) => {
        if reason.is_empty() {
          reason = message
        }
        push_inspect_diagnostic(
          diagnostics, truncated, code, part, "check-protection", message,
        )
      }
    }
  }
  (
    encrypted, signed, doc_protected, password_required, edit_restriction, reason,
  )
}

///|
fn closed_inspect_report(
  revision : Int32,
  main : String,
  profile : Map[String, String],
) -> Json {
  let capabilities : Array[InspectCapability] = [
    "view", "edit", "save", "extract", "render", "export",
  ].map(action => {
    action,
    status: "denied",
    reason: "DOCX session is closed",
    scope: "none",
    requiredResources: [],
  })
  let diagnostics : Array[InspectDiagnostic] = [
    {
      code: "closed-session",
      part: main,
      action: "reopen",
      message: "DOCX session is closed",
    },
  ]
  {
    "format": "docx",
    "status": "closed",
    "depth": "full",
    "revision": revision,
    "mainPart": main,
    "metadata": empty_doc_props_metadata(),
    "counts": {
      "paragraphs": { "value": Json::null(), "source": "uncomputed" },
      "tables": { "value": Json::null(), "source": "uncomputed" },
      "headings": { "value": Json::null(), "source": "uncomputed" },
      "comments": { "value": Json::null(), "source": "uncomputed" },
      "footnotes": { "value": Json::null(), "source": "uncomputed" },
      "endnotes": { "value": Json::null(), "source": "uncomputed" },
    },
    "pageCount": {
      "value": Json::null(),
      "state": "uncomputed",
      "source": "uncomputed",
      "profile": ToJson::to_json(profile),
      "reason": "DOCX session is closed",
    },
    "protection": {
      "encrypted": false,
      "signed": false,
      "documentProtection": false,
      "passwordRequired": false,
      "editRestriction": Json::null(),
      "readOnly": true,
      "reason": "DOCX session is closed",
    },
    "capabilities": capabilities,
    "risks": Json::array([]),
    "diagnostics": diagnostics,
    "diagnosticsTruncated": false,
  }
}

///|
/// Inspects the open DOCX session without mutating revision, history, or selection.
pub fn Session::inspect_full(
  self : Session,
  profile~ : Map[String, String] = Map([]),
) -> Json {
  if self.closed || self.document is None {
    return closed_inspect_report(self.revision, self.main, profile)
  }
  let diagnostics : Array[InspectDiagnostic] = []
  let truncated = Ref(false)
  let risks : Array[InspectRisk] = []
  let document = self.display_document() catch {
    @failure.Failure(code~, message~, part~, ..) => {
      push_inspect_diagnostic(
        diagnostics, truncated, code, part, "reopen", message,
      )
      return closed_inspect_report(self.revision, self.main, profile)
    }
  }
  let base_tree = self.tree_for(document)
  let tree = base_tree.review_projection(self.review_mode)
  let body = tree.child(0, "body").unwrap_or(-1)
  let styles_res : Result[Styles, @failure.Failure] = Ok(self.styles([])) catch {
    error => Err(error)
  }
  if styles_res is Err(@failure.Failure(code~, message~, part~, ..)) {
    push_inspect_diagnostic(
      diagnostics,
      truncated,
      code,
      if part.is_empty() {
        self.main
      } else {
        part
      },
      "check-styles",
      message,
    )
  }
  let mut paragraph_count = 0
  let mut table_count = 0
  let mut heading_count = 0
  let mut has_revisions = false
  let mut has_controls = false
  let mut has_legacy_drawings = false
  let mut has_embedded_objects = false
  for id in tree.order {
    let node = tree.nodes[id]
    if node.uri != word_uri {
      continue
    }
    if revision_element(node.name) {
      has_revisions = true
    }
    if node.name == "sdt" {
      has_controls = true
    }
    if node.name == "pict" {
      has_legacy_drawings = true
    }
    if node.name == "object" {
      has_embedded_objects = true
    }
    if body >= 0 {
      let in_body = for ancestor = node.parent
                        ancestor >= 0
                        ancestor = tree.nodes[ancestor].parent {
        if ancestor == body {
          break true
        }
      } nobreak {
        false
      }
      if in_body {
        if node.name == "tbl" {
          table_count += 1
        } else if node.name == "p" && tree.text_box_drawing(id) is None {
          paragraph_count += 1
          if styles_res is Ok(styles) {
            let level = styles.outline_level(tree, id) catch { _ => None }
            if level is Some(_) {
              heading_count += 1
            }
          }
        }
      }
    }
  }
  let mut comment_count = 0
  let mut comment_source_kind = "measured"
  try {
    if self.comment_source() is Some(source) {
      comment_count = source.entries.length()
    }
  } catch {
    @failure.Failure(code~, message~, part~, ..) => {
      comment_source_kind = "error"
      push_inspect_diagnostic(
        diagnostics,
        truncated,
        code,
        if part.is_empty() {
          self.main
        } else {
          part
        },
        "check-comments",
        message,
      )
    }
  }
  let mut footnote_count = 0
  let mut footnote_source_kind = "measured"
  try {
    if self.note_source("footnote") is Some(source) {
      footnote_count = source.entries.length()
    }
  } catch {
    @failure.Failure(code~, message~, part~, ..) => {
      footnote_source_kind = "error"
      push_inspect_diagnostic(
        diagnostics,
        truncated,
        code,
        if part.is_empty() {
          self.main
        } else {
          part
        },
        "check-footnotes",
        message,
      )
    }
  }
  let mut endnote_count = 0
  let mut endnote_source_kind = "measured"
  try {
    if self.note_source("endnote") is Some(source) {
      endnote_count = source.entries.length()
    }
  } catch {
    @failure.Failure(code~, message~, part~, ..) => {
      endnote_source_kind = "error"
      push_inspect_diagnostic(
        diagnostics,
        truncated,
        code,
        if part.is_empty() {
          self.main
        } else {
          part
        },
        "check-endnotes",
        message,
      )
    }
  }
  let metadata = collect_doc_props_metadata(self, diagnostics, truncated)
  let (
    encrypted,
    signed,
    doc_protected,
    password_required,
    edit_restriction,
    protection_reason,
  ) = inspect_protection_state(self, diagnostics, truncated)
  let read_only = encrypted || signed || doc_protected
  for item in self.diagnostics {
    if item.has_prefix("preserved-structure:") {
      push_inspect_risk(
        risks,
        "preserved-original",
        "medium",
        self.main,
        "Document contains preserved XML structures not directly editable: " +
        item[20:].to_owned(),
      )
      push_inspect_diagnostic(
        diagnostics,
        truncated,
        "preserved-structure",
        self.main,
        "preserve-original",
        "Preserved non-editable top-level structure: " + item[20:].to_owned(),
      )
    } else {
      push_inspect_diagnostic(
        diagnostics,
        truncated,
        "document-diagnostic",
        self.main,
        "review",
        item,
      )
    }
  }
  if has_legacy_drawings {
    push_inspect_risk(
      risks,
      "preserved-original",
      "medium",
      self.main,
      "Legacy VML drawings (w:pict) are preserved in original form",
    )
  }
  if has_embedded_objects {
    push_inspect_risk(
      risks,
      "preserved-original",
      "medium",
      self.main,
      "Embedded OLE objects (w:object) are preserved in original form",
    )
  }
  if has_revisions {
    push_inspect_risk(
      risks,
      "potential-loss",
      "low",
      self.main,
      "Document contains tracked revisions; unreviewed changes require review before structural edits",
    )
  }
  if has_controls {
    push_inspect_risk(
      risks,
      "potential-loss",
      "low",
      self.main,
      "Document contains content controls (w:sdt) with restricted structural editing",
    )
  }
  if read_only {
    push_inspect_risk(
      risks,
      "write-blocked",
      "high",
      self.main,
      if protection_reason.is_empty() {
        "Document protection blocks editing"
      } else {
        protection_reason
      },
    )
  }
  let flow_res : Result[@layout.Flow, @failure.Failure] = try {
    let (parts, _, _) = self.note_transition(document, self.parts)
    Ok({ ..self, parts, }.flow_from(document, review=true))
  } catch {
    error => Err(error)
  }
  let mut flow_ok = false
  let mut flow_diag_count = 0
  let mut read_only_paragraphs = 0
  let mut total_flow_paragraphs = 0
  let missing_fonts : Array[String] = []
  let substituted_fonts : Array[String] = []
  let mut image_keys : Array[String] = []
  match flow_res {
    Ok(flow) => {
      flow_ok = true
      for diag in flow.diagnostics {
        flow_diag_count += 1
        push_inspect_diagnostic(
          diagnostics,
          truncated,
          "unsupported-layout",
          self.main,
          "review-layout",
          diag,
        )
        push_inspect_risk(
          risks,
          "display-degradation",
          "medium",
          self.main,
          diag,
        )
      }
      let all_p = flow.paragraphs.copy()
      for table in flow.tables {
        all_p.append(table.paragraphs())
      }
      total_flow_paragraphs = all_p.length()
      for p in all_p {
        if !p.readOnlyReason.is_empty() {
          read_only_paragraphs += 1
        }
      }
      let required_fonts = collect_flow_fonts(flow)
      for font_key in required_fonts {
        match @layout.font_profile_identity(profile, font_key) {
          None => missing_fonts.push(font_key)
          Some(_) =>
            if profile.get(font_key) is None {
              substituted_fonts.push(font_key)
            }
        }
      }
      if !missing_fonts.is_empty() {
        push_inspect_risk(
          risks,
          "font-substitution",
          "high",
          self.main,
          "Missing font profile mappings for document fonts: " +
          missing_fonts.join(", "),
        )
      }
      if !substituted_fonts.is_empty() {
        push_inspect_risk(
          risks,
          "font-substitution",
          "medium",
          self.main,
          "Document fonts rely on fallback substitution in profile: " +
          substituted_fonts.join(", "),
        )
      }
      image_keys = collect_flow_image_keys(self, flow)
    }
    Err(@failure.Failure(code~, message~, part~, ..)) => {
      push_inspect_diagnostic(
        diagnostics,
        truncated,
        code,
        if part.is_empty() {
          self.main
        } else {
          part
        },
        "check-layout",
        message,
      )
      push_inspect_risk(
        risks,
        "display-degradation",
        "high",
        if part.is_empty() {
          self.main
        } else {
          part
        },
        message,
      )
    }
  }
  fn cap(
    action : String,
    status : String,
    reason : String,
    scope : String,
    requiredResources : Array[String],
  ) -> InspectCapability {
    { action, status, reason, scope, requiredResources, }
  }
  let view_cap = if !flow_ok {
    cap(
      "view",
      "restricted",
      "Layout flow reported unsupported document structures",
      "partial",
      [],
    )
  } else if flow_diag_count > 0 {
    cap(
      "view",
      "restricted",
      "Document contains unsupported layout features that may degrade display",
      "partial",
      [],
    )
  } else {
    cap("view", "supported", "", "document", [])
  }
  let edit_cap = if encrypted {
    cap("edit", "denied", encrypted_docx_reason, "none", ["unencrypted-source"])
  } else if signed {
    cap("edit", "denied", "Signed packages are read-only", "none", [
      "unsigned-source",
    ])
  } else if doc_protected {
    cap(
      "edit",
      "denied",
      if protection_reason.is_empty() {
        "Document editing is protected"
      } else {
        protection_reason
      },
      "none",
      if password_required {
        ["password"]
      } else {
        ["unprotect"]
      },
    )
  } else if read_only_paragraphs > 0 {
    cap(
      "edit",
      "restricted",
      "\{read_only_paragraphs} of \{total_flow_paragraphs} paragraphs have restricted editing",
      "partial",
      [],
    )
  } else {
    cap("edit", "supported", "", "document", [])
  }
  let save_cap = if encrypted {
    cap(
      "save",
      "restricted",
      "Encrypted DOCX only supports unmodified byte pass-through",
      "original-only",
      [],
    )
  } else if signed {
    cap(
      "save",
      "denied",
      "Signed packages cannot be re-saved with modifications",
      "none",
      [],
    )
  } else {
    cap("save", "supported", "", "document", [])
  }
  let extract_cap = cap("extract", "supported", "", "document", [])
  let render_resources : Array[String] = ["fonts"]
  if !image_keys.is_empty() {
    render_resources.push("images")
  }
  let render_cap = if !flow_ok {
    cap(
      "render", "denied", "Layout flow failed; page rendering is unavailable", "none",
      render_resources,
    )
  } else if profile.is_empty() || !missing_fonts.is_empty() {
    cap(
      "render", "restricted", "Host font resources and profile mappings are required for rendering",
      "document", render_resources,
    )
  } else if flow_diag_count > 0 || !substituted_fonts.is_empty() {
    cap(
      "render",
      "restricted",
      if !substituted_fonts.is_empty() {
        "Rendering uses substituted fallback fonts"
      } else {
        "Rendering has unsupported layout degradations"
      },
      "partial",
      render_resources,
    )
  } else {
    cap("render", "supported", "", "document", render_resources)
  }
  let export_cap = { ..render_cap, action: "export", }
  let capabilities : Array[InspectCapability] = [
    view_cap, edit_cap, save_cap, extract_cap, render_cap, export_cap,
  ]
  {
    "format": "docx",
    "status": "ok",
    "depth": "full",
    "revision": self.revision,
    "mainPart": self.main,
    "metadata": metadata,
    "counts": {
      "paragraphs": { "value": paragraph_count, "source": "measured" },
      "tables": { "value": table_count, "source": "measured" },
      "headings": { "value": heading_count, "source": "measured" },
      "comments": { "value": comment_count, "source": comment_source_kind },
      "footnotes": { "value": footnote_count, "source": footnote_source_kind },
      "endnotes": { "value": endnote_count, "source": endnote_source_kind },
    },
    "pageCount": {
      "value": Json::null(),
      "state": "uncomputed",
      "source": "uncomputed",
      "profile": ToJson::to_json(profile),
      "reason": "Layout pagination has not been executed in inspect_full",
    },
    "protection": {
      "encrypted": encrypted,
      "signed": signed,
      "documentProtection": doc_protected,
      "passwordRequired": password_required,
      "editRestriction": match edit_restriction {
        Some(v) => Json(v)
        None => Json::null()
      },
      "readOnly": read_only,
      "reason": protection_reason,
    },
    "capabilities": capabilities,
    "risks": risks,
    "diagnostics": diagnostics,
    "diagnosticsTruncated": truncated.val,
  }
}
