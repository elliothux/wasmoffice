///|
fn inspect_capability(
  action : String,
  status : String,
  reason : String,
  scope : String,
  required_resources : Array[String],
) -> Json {
  {
    "action": Json(action),
    "status": Json(status),
    "reason": Json(reason),
    "scope": Json(scope),
    "requiredResources": Json(required_resources),
  }
}

///|
fn inspect_risk(
  kind : String,
  part : String,
  severity : String,
  message : String,
) -> Json {
  {
    "kind": Json(kind),
    "part": Json(part),
    "severity": Json(severity),
    "message": Json(message),
  }
}

///|
fn inspect_diagnostic_entry(raw : String, main_part : String) -> Json {
  let parts = raw.split(":").map(v => v.to_owned()).to_array()
  if parts.length() >= 3 {
    {
      "code": Json(parts[0]),
      "part": Json(parts[1]),
      "message": Json(parts[2:].join(":")),
    }
  } else {
    {
      "code": Json("diagnostic"),
      "part": Json(main_part),
      "message": Json(raw),
    }
  }
}

///|
const XlsxCorePropsRel : String = "http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties"

///|
const XlsxExtPropsRel : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties"

///|
const XlsxDcUri : String = "http://purl.org/dc/elements/1.1/"

///|
const XlsxDcTermsUri : String = "http://purl.org/dc/terms/"

///|
const XlsxCpUri : String = "http://schemas.openxmlformats.org/package/2006/metadata/core-properties"

///|
fn empty_xlsx_doc_props_metadata() -> Json {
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
const QuickMaxMetadataInflateBytes : Int64 = 262_144L

///|
const QuickMaxReadBytes : Int64 = 1_048_576L

///|
fn Session::collect_doc_props_metadata(
  self : Session,
  diagnostics : Array[Json],
  truncated : Ref[Bool],
  inflate_limit : Int64?,
  read_limit : Int64?,
) -> (Json, Int64, Array[String]) raise @failure.Failure {
  let mut inflated_bytes = 0L
  let mut read_bytes = 0L
  let missing : Array[String] = []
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
  let links = self.relationships() catch {
    @failure.Failure(code="source-range-required", ..) as err => raise err
    @failure.Failure(code~, message~, part~, ..) => {
      if diagnostics.length() < 256 {
        diagnostics.push({
          "code": Json(code),
          "part": Json(part),
          "message": Json(message),
        })
      } else {
        truncated.val = true
      }
      return (empty_xlsx_doc_props_metadata(), inflated_bytes, missing)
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
  let read_prop_xml = fn(
    target : String,
  ) -> @xml.Document? raise @failure.Failure {
    if self.parts.contains(target) {
      return Some(self.part_xml(target))
    }
    let identity = self.opc.entry_identity(target)
    let over_inflate = match inflate_limit {
      Some(lim) => identity.decoded > lim - inflated_bytes
      None => false
    }
    let over_read = match read_limit {
      Some(lim) => identity.compressed > lim - read_bytes
      None => false
    }
    if over_inflate || over_read {
      if !missing.contains(target) {
        missing.push(target)
      }
      return None
    }
    let doc = self.part_xml(target)
    inflated_bytes += identity.decoded
    read_bytes += identity.compressed
    Some(doc)
  }
  for rel in links {
    if rel.owner.is_empty() && !rel.external && rel.kind == XlsxCorePropsRel {
      try {
        guard read_prop_xml(rel.target) is Some(doc) else { continue }
        sources.push(rel.target)
        for node in doc.nodes() {
          if node.parent != 0 {
            continue
          }
          if node.uri == XlsxDcUri {
            match node.name {
              "title" => title = non_empty(node)
              "creator" => author = non_empty(node)
              "subject" => subject = non_empty(node)
              "description" => description = non_empty(node)
              "language" => language = non_empty(node)
              _ => ()
            }
          } else if node.uri == XlsxCpUri {
            match node.name {
              "keywords" => keywords = non_empty(node)
              "lastModifiedBy" => last_modified_by = non_empty(node)
              "category" => category = non_empty(node)
              "contentStatus" => content_status = non_empty(node)
              _ => ()
            }
          } else if node.uri == XlsxDcTermsUri {
            match node.name {
              "created" => created = non_empty(node)
              "modified" => modified = non_empty(node)
              _ => ()
            }
          }
        }
      } catch {
        @failure.Failure(code="source-range-required", ..) as err => raise err
        @failure.Failure(code~, message~, ..) =>
          if diagnostics.length() < 256 {
            diagnostics.push({
              "code": Json(code),
              "part": Json(rel.target),
              "message": Json(message),
            })
          } else {
            truncated.val = true
          }
      }
    }
    if rel.owner.is_empty() && !rel.external && rel.kind == XlsxExtPropsRel {
      try {
        guard read_prop_xml(rel.target) is Some(doc) else { continue }
        sources.push(rel.target)
        for node in doc.nodes() {
          if node.parent != 0 {
            continue
          }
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
        @failure.Failure(code="source-range-required", ..) as err => raise err
        @failure.Failure(code~, message~, ..) =>
          if diagnostics.length() < 256 {
            diagnostics.push({
              "code": Json(code),
              "part": Json(rel.target),
              "message": Json(message),
            })
          } else {
            truncated.val = true
          }
      }
    }
  }
  fn opt(value : String?) -> Json {
    match value {
      Some(s) => Json(s)
      None => Json::null()
    }
  }
  let metadata : Json = {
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
  (metadata, inflated_bytes, missing)
}

///|
pub fn Session::inspect_full(
  self : Session,
  quick_only~ : Bool = false,
  max_metadata_inflate_bytes? : Int32,
  max_read_bytes? : Int32,
) -> Json raise @failure.Failure {
  if max_metadata_inflate_bytes is Some(limit) && limit < 0 {
    @failure.reject(
      "invalid-operation", "maxMetadataInflateBytes must be non-negative",
    )
  }
  if max_read_bytes is Some(limit) && limit < 0 {
    @failure.reject("invalid-operation", "maxReadBytes must be non-negative")
  }
  let inflate_limit : Int64? = match max_metadata_inflate_bytes {
    Some(v) => Some(v.to_int64())
    None => if quick_only { Some(QuickMaxMetadataInflateBytes) } else { None }
  }
  let read_limit : Int64? = match max_read_bytes {
    Some(v) => Some(v.to_int64())
    None => if quick_only { Some(QuickMaxReadBytes) } else { None }
  }
  if self.closed {
    return {
      "format": Json("xlsx"),
      "status": Json("ok"),
      "closed": Json(true),
      "revision": Json(self.revision),
      "contentRevision": Json(self.content_revision),
      "mainPart": Json(self.main),
      "metadata": empty_xlsx_doc_props_metadata(),
      "metadataInflatedBytes": Json(0),
      "missing": Json::array([]),
      "sheets": Json::array([]),
      "workbookProtection": {
        "protected": Json(false),
        "passwordRequired": Json(false),
        "reason": Json("XLSX session is closed"),
      },
      "sparseState": {
        "activeSparseSheet": Json::null(),
        "rowBlocksComplete": Json(true),
        "indexedRows": Json(0),
        "maxIndexedRow": Json(0),
        "deferredSheets": Json::array([]),
        "materializedSheets": Json::array([]),
        "hasSparseEdits": Json(false),
      },
      "capabilities": Json::array([
        inspect_capability(
          "view",
          "denied",
          "XLSX session is closed",
          "workbook",
          [],
        ),
        inspect_capability(
          "edit",
          "denied",
          "XLSX session is closed",
          "workbook",
          [],
        ),
        inspect_capability(
          "save",
          "denied",
          "XLSX session is closed",
          "workbook",
          [],
        ),
        inspect_capability(
          "extract",
          "denied",
          "XLSX session is closed",
          "workbook",
          [],
        ),
        inspect_capability(
          "render",
          "denied",
          "XLSX session is closed",
          "workbook",
          [],
        ),
        inspect_capability(
          "export",
          "denied",
          "XLSX session is closed",
          "workbook",
          [],
        ),
      ]),
      "fidelityRisks": Json::array([]),
      "diagnostics": Json::array([
        {
          "code": Json("closed-session"),
          "part": Json(self.main),
          "message": Json("XLSX session is closed"),
        },
      ]),
      "diagnosticsTruncated": Json(false),
    }
  }
  let font_keys = self.font_keys() catch { _ => [] }
  let wp = self.workbook_protection_query() catch {
    _ =>
      {
        locked: false,
        passwordRequired: false,
        reason: if self.read_only.is_empty() {
          "Unable to inspect workbook protection"
        } else {
          self.read_only
        },
      }
  }
  let sheets_json : Array[Json] = []
  let deferred_sheets : Array[String] = []
  let protection_diags : Array[(String, String)] = []
  let mut any_sheet_locked = false
  let mut all_visible_locked = true
  let mut any_visible_protection_unknown = false
  let mut any_visible = false
  let mut any_hidden = false
  let mut any_sparse_edits = false
  let mut any_conditional_markup = false
  let mut any_validation_markup = false
  let mut any_reference_markup = false
  for sheet in self.sheets {
    let is_sparse = self.is_sparse_sheet(sheet.id)
    let is_materialized = self.materialized_sparse_sheets.contains(sheet.id) ||
      (!sheet.deferred && !is_sparse)
    let (is_locked, protection_known, protection_diag) = if quick_only {
      if sheet.locked {
        (true, true, None)
      } else if self.protection_cache.get(sheet.id)
        is Some((rev, locked, known, diag)) &&
        rev == self.revision {
        (locked, known, diag)
      } else if !sheet.deferred && !is_sparse {
        (false, true, None)
      } else {
        (false, false, None)
      }
    } else {
      self.inspect_sheet_locked(sheet)
    }
    if !protection_known && !quick_only {
      protection_diags.push(
        (
          sheet.id,
          protection_diag.unwrap_or(
            "Unable to inspect worksheet protection metadata",
          ),
        ),
      )
    }
    if sheet.deferred {
      deferred_sheets.push(sheet.id)
    }
    if sheet.has_sparse_changes() {
      any_sparse_edits = true
    }
    if is_locked {
      any_sheet_locked = true
    }
    if sheet.state == "visible" {
      any_visible = true
      if !protection_known {
        any_visible_protection_unknown = true
        all_visible_locked = false
      } else if !is_locked {
        all_visible_locked = false
      }
    } else {
      any_hidden = true
    }
    if sheet.has_conditional_markup {
      any_conditional_markup = true
    }
    if sheet.has_validation_markup {
      any_validation_markup = true
    }
    if sheet.has_reference_markup {
      any_reference_markup = true
    }
    sheets_json.push({
      "id": Json(sheet.id),
      "name": Json(sheet.name),
      "visibility": Json(sheet.state),
      "protected": Json(is_locked),
      "protectionKnown": Json(protection_known),
      "kind": Json(if sheet.is_chart() { "chartsheet" } else { "worksheet" }),
      "deferred": Json(sheet.deferred),
      "sparse": Json(is_sparse),
      "materialized": Json(is_materialized),
    })
  }
  let active_sparse_sheet = match self.row_blocks {
    Some(blocks) => Json(blocks.part)
    None => Json::null()
  }
  let row_blocks_complete = self.row_blocks_complete()
  let indexed_rows = self.indexed_row_count()
  let max_indexed_row = match self.row_blocks {
    Some(blocks) => blocks.max_row
    None => 0
  }
  let has_unrendered = self.diagnostics.any(d => d.has_prefix("unrendered:"))
  let has_uncomputed = match self.calculation {
    Some(calc) => !calc.uncomputed.is_empty()
    None => !self.read_only.is_empty()
  }
  let view_cap = if any_visible {
    inspect_capability("view", "supported", "", "workbook", ["fonts"])
  } else {
    inspect_capability(
      "view",
      "restricted",
      "Workbook has no visible worksheets",
      "workbook",
      ["fonts"],
    )
  }
  let edit_cap = if !self.read_only.is_empty() {
    inspect_capability("edit", "denied", self.read_only, "workbook", [])
  } else if any_visible && all_visible_locked && wp.locked {
    inspect_capability(
      "edit",
      "denied",
      "Workbook structure and visible worksheets are protected",
      "workbook",
      [],
    )
  } else if wp.locked {
    inspect_capability(
      "edit",
      "restricted",
      "Workbook structure is protected",
      "workbook",
      [],
    )
  } else if any_sheet_locked {
    inspect_capability(
      "edit",
      "restricted",
      "One or more worksheets are protected",
      "sheet",
      [],
    )
  } else if any_visible_protection_unknown {
    inspect_capability(
      "edit",
      "unknown",
      "One or more visible worksheet protection states could not be verified",
      "sheet",
      [],
    )
  } else if has_uncomputed {
    inspect_capability(
      "edit",
      "restricted",
      "Uncalculated formulas protect dependent cells",
      "cell",
      [],
    )
  } else {
    inspect_capability("edit", "supported", "", "workbook", [])
  }
  let save_cap = if !self.read_only.is_empty() {
    inspect_capability("save", "denied", self.read_only, "workbook", [])
  } else {
    inspect_capability("save", "supported", "", "workbook", [])
  }
  let extract_cap = if any_hidden {
    inspect_capability(
      "extract",
      "supported",
      "Hidden worksheets require allowHidden to extract",
      "visible-sheets",
      [],
    )
  } else {
    inspect_capability("extract", "supported", "", "workbook", [])
  }
  let render_cap = if has_unrendered {
    inspect_capability(
      "render",
      "restricted",
      "Some worksheet content has unrendered diagnostics",
      "workbook",
      ["fonts"],
    )
  } else {
    inspect_capability("render", "supported", "", "workbook", ["fonts"])
  }
  let export_cap = if has_unrendered || has_uncomputed {
    inspect_capability(
      "export",
      "restricted",
      "Print export requires calculated formulas and supported content",
      "workbook",
      ["fonts", "print-setup"],
    )
  } else {
    inspect_capability("export", "supported", "", "workbook", [
      "fonts", "print-setup",
    ])
  }
  let risks : Array[Json] = []
  if self.font_context is None && !font_keys.is_empty() {
    risks.push(
      inspect_risk(
        "font-substitution",
        self.main,
        "info",
        "Rendering without a loaded font profile will substitute missing fonts",
      ),
    )
  }
  if !self.read_only.is_empty() {
    risks.push(
      inspect_risk("write-blocked", self.main, "warning", self.read_only),
    )
  }
  if has_unrendered {
    risks.push(
      inspect_risk(
        "source-preserved",
        self.main,
        "warning",
        "Unrendered OOXML elements are preserved from source without full rendering",
      ),
    )
  }
  if has_uncomputed {
    risks.push(
      inspect_risk(
        "display-degradation",
        self.main,
        "warning",
        "Workbook contains uncalculated formulas",
      ),
    )
  }
  if !self.external_links.is_empty() {
    let external = self.external_status()
    for item in external {
      if item.status != "bound" {
        risks.push(
          inspect_risk(
            "display-degradation",
            item.name,
            "warning",
            "External workbook link is " + item.status,
          ),
        )
      }
    }
  }
  if any_conditional_markup || any_validation_markup || any_reference_markup {
    risks.push(
      inspect_risk(
        "source-preserved",
        self.main,
        "info",
        "Advanced worksheet markup is preserved in XML source",
      ),
    )
  }
  if any_hidden {
    risks.push(
      inspect_risk(
        "hidden-content",
        self.main,
        "info",
        "Workbook contains hidden or veryHidden worksheets",
      ),
    )
  }
  let diagnostics : Array[Json] = []
  let diagnostics_truncated_ref = Ref(false)
  let max_diagnostics = 256
  for (part, msg) in protection_diags {
    risks.push(inspect_risk("protection-unknown", part, "warning", msg))
    if diagnostics.length() >= max_diagnostics {
      diagnostics_truncated_ref.val = true
      break
    }
    diagnostics.push({
      "code": Json("protection-unknown"),
      "part": Json(part),
      "message": Json(msg),
    })
  }
  let (metadata, metadata_inflated_bytes, missing_parts) = self.collect_doc_props_metadata(
    diagnostics, diagnostics_truncated_ref, inflate_limit, read_limit,
  )
  let mut diagnostics_truncated = diagnostics_truncated_ref.val
  for d in self.diagnostics {
    if diagnostics.length() >= max_diagnostics {
      diagnostics_truncated = true
      break
    }
    diagnostics.push(inspect_diagnostic_entry(d, self.main))
  }
  if !diagnostics_truncated && !self.read_only.is_empty() {
    diagnostics.push({
      "code": Json("read-only"),
      "part": Json(self.main),
      "message": Json(self.read_only),
    })
  }
  if !diagnostics_truncated {
    for item in self.external_status() {
      if item.status != "bound" {
        if diagnostics.length() >= max_diagnostics {
          diagnostics_truncated = true
          break
        }
        diagnostics.push({
          "code": Json("external-workbook"),
          "part": Json(item.name),
          "message": Json("External workbook status: " + item.status),
        })
      }
    }
  }
  if !diagnostics_truncated && self.calculation is Some(calc) {
    for entry in calc.iteration_exhausted {
      if diagnostics.length() >= max_diagnostics {
        diagnostics_truncated = true
        break
      }
      let (s_idx, addr) = entry
      let part = if s_idx >= 0 && s_idx < self.sheets.length() {
        self.sheets[s_idx].id
      } else {
        self.main
      }
      diagnostics.push({
        "code": Json("iteration-limit"),
        "part": Json(part),
        "message": Json(
          "Iterative calculation exhausted at " +
          (addr.name() catch { _ => "?" }),
        ),
      })
    }
  }
  {
    "format": Json("xlsx"),
    "status": Json(if missing_parts.is_empty() { "ok" } else { "incomplete" }),
    "closed": Json(false),
    "revision": Json(self.revision),
    "contentRevision": Json(self.content_revision),
    "mainPart": Json(self.main),
    "metadata": metadata,
    "metadataInflatedBytes": Json(
      metadata_inflated_bytes.min(2147483647L).to_int(),
    ),
    "missing": Json(missing_parts),
    "date1904": Json(self.date1904),
    "normalFont": Json(self.normal_font),
    "fontKeys": Json(font_keys),
    "sheets": Json::array(sheets_json),
    "workbookProtection": {
      "protected": Json(wp.locked),
      "passwordRequired": Json(wp.passwordRequired),
      "reason": Json(wp.reason),
    },
    "sparseState": {
      "activeSparseSheet": active_sparse_sheet,
      "rowBlocksComplete": Json(row_blocks_complete),
      "indexedRows": Json(indexed_rows),
      "maxIndexedRow": Json(max_indexed_row),
      "deferredSheets": Json(deferred_sheets),
      "materializedSheets": Json(self.materialized_sparse_sheets.to_array()),
      "hasSparseEdits": Json(any_sparse_edits),
    },
    "capabilities": Json::array([
      view_cap, edit_cap, save_cap, extract_cap, render_cap, export_cap,
    ]),
    "fidelityRisks": Json::array(risks),
    "diagnostics": Json::array(diagnostics),
    "diagnosticsTruncated": Json(diagnostics_truncated),
  }
}
