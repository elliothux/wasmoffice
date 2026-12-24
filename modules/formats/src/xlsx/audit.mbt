///|
fn xlsx_has_placeholder(text : String) -> Bool {
  let upper = text.to_upper()
  upper.contains("TODO") ||
  upper.contains("TBD") ||
  upper.contains("FIXME") ||
  upper.contains("[PLACEHOLDER]") ||
  (text.contains("{{") && text.contains("}}"))
}

///|
fn xlsx_formula_has_broken_ref(formula : String) -> Bool {
  formula.contains("#REF!") || formula.contains("#NAME?")
}

///|
fn xlsx_finding_json(
  id : String,
  code : String,
  severity : String,
  classification : String,
  object_id : String,
  location : Json,
  reason : String,
  evidence : Json,
  hidden_tainted : Bool,
  tainted_sources : Array[String],
  suggested_batch~ : Json = Json::null(),
) -> Json {
  let obj : Map[String, Json] = {
    "id": Json(id),
    "code": Json(code),
    "severity": Json(severity),
    "classification": Json(classification),
    "objectId": Json(object_id),
    "location": location,
    "unit": Json("cell"),
    "reason": Json(reason),
    "evidence": evidence,
    "hiddenTainted": Json(hidden_tainted),
    "taintedSources": Json::array(tainted_sources.map(Json::string)),
  }
  if suggested_batch != Json::null() {
    obj["suggestedBatch"] = suggested_batch
  }
  Json::object(obj)
}

///|
/// Deterministic, model-free, raster-free XLSX audit across formula errors,
/// broken references, display truncation, and placeholder text.
pub fn Session::audit(
  self : Session,
  revision : Int32,
  sheet_selector~ : String? = None,
  max_findings~ : Int32 = 256,
  max_objects~ : Int32 = 16384,
  max_bytes~ : Int32 = 524288,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  if self.calculation is None {
    self.calculate_loaded() catch {
      _ => ()
    }
  }
  let finding_limit = max_findings.max(1).min(1024)
  let object_limit = max_objects.max(1).min(131072)
  let byte_limit = max_bytes.max(512).min(1048576)

  let sheet_indices : Array[Int32] = match sheet_selector {
    Some(sel) if !sel.is_empty() => [xlsx_resolve_sheet_index(self, sel)]
    _ => {
      let all : Array[Int32] = []
      for i in 0..<self.sheets.length() {
        all.push(i)
      }
      all
    }
  }

  let taint_map = self.hidden_taint_map()
  let raw_findings : Array[(Int32, Int32, Int32, String, String, Json)] = []
  let mut scanned = 0
  let mut truncated = false

  for s_idx in sheet_indices {
    let sheet = self.sheets[s_idx]
    if sheet.deferred {
      self.load_deferred_sheet(s_idx)
    }
    let sheet = self.sheets[s_idx]
    let coords : Array[(Int32, Int32)] = []
    for _, cell in sheet.cells.iter2() {
      coords.push((cell.address.row, cell.address.column))
    }
    coords.sort_by((a, b) => {
      let r = a.0.compare(b.0)
      if r != 0 {
        r
      } else {
        a.1.compare(b.1)
      }
    })

    for coord in coords {
      if scanned >= object_limit {
        truncated = true
        break
      }
      scanned += 1
      let (row, col) = coord
      let addr = Address::{ row, column: col, }
      let a1 = addr.name()
      let cell = sheet.cells.at(a1)
      let style = self.styles[sheet.style_at(addr)]
      let calc_val = self.calculation.bind(c => c.values.get((s_idx, addr)))
      let effective_val = calc_val.unwrap_or(cell.value)
      let uncomputed_reason = self.calculation
        .bind(c => c.uncomputed.get((s_idx, addr)))
        .unwrap_or("")
      let hidden = self.is_cell_hidden(s_idx, row, col)
      let tainted_sources = taint_map.get((s_idx, row, col)).unwrap_or([])
      let is_tainted = hidden || !tainted_sources.is_empty()
      let all_sources = if hidden && tainted_sources.is_empty() {
        ["\{sheet.name}!\{a1}"]
      } else {
        tainted_sources
      }
      let object_id = "\{sheet.id}!\{a1}"
      let loc : Json = {
        "protocolVersion": Json(1),
        "format": Json("xlsx"),
        "revision": Json(self.revision),
        "sheetId": Json(sheet.id),
        "sheetName": Json(sheet.name),
        "range": Json(a1),
        "row": Json(row),
        "col": Json(col),
      }
      let push_finding = (
        code : String,
        severity : String,
        classification : String,
        reason : String,
        evidence : Json,
        suggested : Json,
      ) => {
        let id = "xlsx:\{sheet.id}:\{a1}:\{code}"
        let safe_evidence : Json = if is_tainted {
          { "redacted": Json(true) }
        } else {
          evidence
        }
        let f = xlsx_finding_json(
          id,
          code,
          severity,
          classification,
          object_id,
          loc,
          reason,
          safe_evidence,
          is_tainted,
          all_sources,
          suggested_batch=suggested,
        )
        raw_findings.push((s_idx, row, col, object_id, code, f))
      }

      // 1. Formula errors and broken references.
      if effective_val is Error(err_code) {
        let code = if err_code == "#REF!" {
          "broken-reference"
        } else {
          "formula-error"
        }
        let evidence : Json = {
          "error": Json(err_code),
          "formula": cell.formula.map(Json::string).unwrap_or(Json::null()),
        }
        let reason = match err_code {
          "#DIV/0!" => "Formula evaluates to division by zero (#DIV/0!)"
          "#REF!" => "Formula references a missing or deleted cell (#REF!)"
          "#NAME?" => "Formula references an unknown name or function (#NAME?)"
          _ => "Formula evaluates to error \{err_code}"
        }
        push_finding(
          code,
          "error",
          "definite-error",
          reason,
          evidence,
          Json::null(),
        )
      } else if cell.formula is Some(src) && xlsx_formula_has_broken_ref(src) {
        push_finding(
          "broken-reference",
          "error",
          "definite-error",
          "Formula text contains a broken reference token",
          { "formula": Json(src) },
          Json::null(),
        )
      } else if cell.formula is Some(_) && !uncomputed_reason.is_empty() {
        push_finding(
          "uncomputable-formula",
          "warning",
          "uncomputable",
          "Formula cannot be computed deterministically: \{uncomputed_reason}",
          { "reason": Json(uncomputed_reason) },
          Json::null(),
        )
      }

      // 2. Display truncation check on visible columns.
      if !hidden && !style.wrap && !style.shrink {
        let display_str = sheet.view.display(
          cell.formula,
          effective_val,
          style.format,
          self.date1904,
          hidden=style.formula_hidden && sheet.locked,
        )
        let col_width = sheet.dimensions.columns.size(col)
        let right_occupied = sheet.cells
          .get(Address::{ row, column: col + 1, }.name())
          .map(c => c.value != Blank || c.formula is Some(_))
          .unwrap_or(false)
        let char_need = display_str.length().to_double() *
          (style.size / 11.0).max(0.8) +
          1.0
        let numeric_overflow = effective_val is Number(_) &&
          char_need > col_width
        let text_clipped = effective_val is Text(_) &&
          right_occupied &&
          char_need > col_width &&
          display_str.length() > 3
        if numeric_overflow || text_clipped {
          let target_width = char_need.ceil().min(255.0).max(col_width + 2.0)
          let suggested : Json = Json::array([
            {
              "op": Json("setXlsxColumnWidth"),
              "sheet": Json(sheet.id),
              "first": Json(col),
              "last": Json(col),
              "width": Json(target_width),
            },
          ])
          push_finding(
            "display-truncation",
            "warning",
            "definite-error",
            "Column width (\{col_width}) may truncate displayed value",
            {
              "columnWidth": Json(col_width),
              "suggestedWidth": Json(target_width),
              "length": Json(display_str.length()),
            },
            suggested,
          )
        }
      }

      // 3. Placeholder value check.
      if effective_val is Text(text) && xlsx_has_placeholder(text) {
        push_finding(
          "placeholder-text",
          "warning",
          "definite-error",
          "Cell contains placeholder text",
          { "preview": Json(text[:text.length().min(64)].to_owned()) },
          Json::null(),
        )
      }
    }
    if truncated {
      break
    }
  }

  raw_findings.sort_by((a, b) => {
    let c0 = a.0.compare(b.0)
    if c0 != 0 {
      return c0
    }
    let c1 = a.1.compare(b.1)
    if c1 != 0 {
      return c1
    }
    let c2 = a.2.compare(b.2)
    if c2 != 0 {
      return c2
    }
    let c3 = a.3.compare(b.3)
    if c3 != 0 {
      return c3
    }
    a.4.compare(b.4)
  })

  let findings : Array[Json] = []
  let mut bytes_used = 0
  for item in raw_findings {
    let len = @utf8.encode(item.5.stringify()).length()
    if findings.length() >= finding_limit ||
      (!findings.is_empty() && bytes_used + len > byte_limit) {
      truncated = true
      break
    }
    findings.push(item.5)
    bytes_used += len
  }
  {
    "revision": Json(self.revision),
    "unit": Json("cell"),
    "findings": Json::array(findings),
    "truncated": Json(truncated),
    "scannedObjects": Json(scanned),
  }
}
