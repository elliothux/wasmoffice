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
fn Session::inspect_sheet_locked(self : Session, sheet : Sheet) -> Bool {
  if sheet.locked {
    return true
  }
  if self.is_sparse_sheet(sheet.id) &&
    self.row_blocks is Some(blocks) &&
    blocks.complete {
    let has_prot = try {
      if blocks.ensure_meta_doc(self.budget.xml_depth, self.budget.entry_bytes)
        is Some(doc) {
        let tree = Tree::new(doc)
        let root = tree.sheet_root()
        tree
        .one(root.id, "sheetProtection")
        .map(node => flag(node, "sheet"))
        .unwrap_or(false)
      } else {
        false
      }
    } catch {
      _ => false
    }
    return has_prot
  }
  false
}

///|
pub fn Session::inspect_full(self : Session) -> Json {
  if self.closed {
    return {
      "format": Json("xlsx"),
      "closed": Json(true),
      "revision": Json(self.revision),
      "contentRevision": Json(self.content_revision),
      "mainPart": Json(self.main),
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
  let mut any_sheet_locked = false
  let mut all_visible_locked = true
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
    let is_locked = self.inspect_sheet_locked(sheet)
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
      if !is_locked {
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
  let mut diagnostics_truncated = false
  let max_diagnostics = 256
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
    "closed": Json(false),
    "revision": Json(self.revision),
    "contentRevision": Json(self.content_revision),
    "mainPart": Json(self.main),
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
