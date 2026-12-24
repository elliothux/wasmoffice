///|
#derive(ToJson, Debug)
pub(all) struct PdfTemplateBinding {
  field : String
  fieldId : String
  path : String
  segments : Array[String]
  kind : String
  required : Bool
  page : String
  widget : Int32
}

///|
pub extend PdfTemplateBinding with ToJson::{to_json}

///|
pub extend PdfTemplateBinding with Debug::{to_repr}

///|
#derive(ToJson, Debug)
pub(all) struct PdfTemplatePlan {
  sourceBytes : Bytes
  bindings : Array[PdfTemplateBinding]
  schema : Array[@template.TemplateSchemaField]
  diagnostics : Array[@template.TemplateDiagnostic]
  missing : @template.MissingPolicy
  limits : @template.TemplateLimits
}

///|
pub extend PdfTemplatePlan with ToJson::{to_json}

///|
pub extend PdfTemplatePlan with Debug::{to_repr}

///|
fn pdf_template_anchor_json(
  part : String,
  page_1based : Int32,
  page_id : String,
  field : String,
  widget : String,
) -> String {
  let obj : Map[String, Json] = Map([])
  obj["part"] = Json::string(part)
  obj["page"] = Json::number(page_1based.to_double())
  obj["pageId"] = Json::string(page_id)
  obj["field"] = Json::string(field)
  obj["widget"] = Json::string(widget)
  Json::object(obj).stringify()
}

///|
fn[T] pdf_template_reject(
  code : String,
  message : String,
  part : String,
  offset~ : Int32 = 0,
  anchor~ : String = "",
) -> T raise @failure.Failure {
  let detail = if anchor.is_empty() {
    message
  } else {
    "\{message} [anchor=\{anchor}]"
  }
  @failure.reject(code, detail, part~, offset~)
}

///|
fn pdf_page_number_1based(pages : Array[SourcePage], page_id : String) -> Int32 {
  for index, page in pages {
    if page.id == page_id {
      return index + 1
    }
  }
  0
}

///|
fn pdf_field_anchor(
  pages : Array[SourcePage],
  field : FormField,
) -> (String, Int32, String, String) {
  let (widget_num, page_id) = if field.widgets.is_empty() {
    (0, "")
  } else {
    field.widgets[0]
  }
  let page_1based = pdf_page_number_1based(pages, page_id)
  let widget = if widget_num > 0 { "\{widget_num}:0" } else { "" }
  let part = if page_1based > 0 {
    "page:\{page_1based}/field:\{field.name}"
  } else {
    "field:\{field.name}"
  }
  (part, page_1based, page_id, widget)
}

///|
fn check_pdf_template_writable(
  session : PdfSession,
) -> Unit raise @failure.Failure {
  let doc_anchor = pdf_template_anchor_json("document", 0, "", "", "")
  guard !session.closed else {
    pdf_template_reject(
      "closed-session",
      "PDF template session is closed",
      "document",
      anchor=doc_anchor,
    )
  }
  guard session.ranged is None else {
    pdf_template_reject(
      "protected-content",
      "Range-backed PDF cannot be used as a form template",
      "document",
      anchor=doc_anchor,
    )
  }
  guard !session.permissions.signed else {
    pdf_template_reject(
      "protected-content",
      "Signed PDF cannot be compiled or filled as a template",
      "document",
      anchor=doc_anchor,
    )
  }
  guard !session.permissions.certified else {
    pdf_template_reject(
      "protected-content",
      "Certified PDF cannot be compiled or filled as a template",
      "document",
      anchor=doc_anchor,
    )
  }
  guard session.readOnlyReason.is_empty() else {
    pdf_template_reject(
      "protected-content",
      session.readOnlyReason,
      "document",
      anchor=doc_anchor,
    )
  }
  guard session.permissions.can_fill_forms else {
    pdf_template_reject(
      "permission-denied",
      "PDF permissions forbid filling forms",
      "document",
      anchor=doc_anchor,
    )
  }
}

///|
fn parse_pdf_template_path(
  raw : String,
  limits : @template.TemplateLimits,
  part : String,
  offset : Int32,
  anchor : String,
) -> (String, Array[String]) raise @failure.Failure {
  let trimmed = raw.trim().to_owned()
  guard !trimmed.is_empty() else {
    pdf_template_reject(
      "invalid-path",
      "Template binding path must not be empty",
      part,
      offset~,
      anchor~,
    )
  }
  if trimmed.contains("{{") ||
    trimmed.contains("}}") ||
    trimmed.contains("|") ||
    trimmed.contains("#") ||
    trimmed.contains("@") ||
    trimmed.contains("/") ||
    trimmed.contains("\n") ||
    trimmed.contains("\r") {
    pdf_template_reject(
      "forbidden-expression",
      "Template binding path contains forbidden directive syntax: '\{trimmed}'",
      part,
      offset~,
      anchor~,
    )
  }
  let tokens = @template.parse_tokens("{{" + trimmed + "}}", limits~) catch {
    @failure.Failure(code~, message~, ..) =>
      pdf_template_reject(code, message, part, offset~, anchor~)
  }
  guard tokens is [Value(segments, None, _)] && !segments.is_empty() else {
    pdf_template_reject(
      "invalid-path",
      "Template binding path must resolve to a named property: '\{trimmed}'",
      part,
      offset~,
      anchor~,
    )
  }
  guard segments.length() <= limits.maxDepth else {
    pdf_template_reject(
      "limit-exceeded",
      "Template binding path depth exceeds maxDepth \{limits.maxDepth}",
      part,
      offset~,
      anchor~,
    )
  }
  for seg in segments {
    guard seg != "__proto__" && seg != "constructor" && seg != "prototype" else {
      pdf_template_reject(
        "forbidden-path",
        "Forbidden template path segment '\{seg}'",
        part,
        offset~,
        anchor~,
      )
    }
  }
  (segments.join("."), segments)
}

///|
fn is_disallowed_pdf_template_key(key : String) -> Bool {
  match key {
    "pageLoop"
    | "pageLoops"
    | "loop"
    | "loops"
    | "each"
    | "text"
    | "textReplacements"
    | "replacements"
    | "body" => true
    _ => false
  }
}

///|
fn index_pdf_fields_by_name(
  fields : Array[FormField],
) -> (Map[String, FormField], Set[String]) {
  let by_name : Map[String, FormField] = Map([])
  let duplicates : Set[String] = Set([])
  for field in fields {
    if by_name.contains(field.name) {
      duplicates.insert(field.name)
    } else {
      by_name[field.name] = field
    }
  }
  (by_name, duplicates)
}

///|
fn check_supported_pdf_template_field(
  pages : Array[SourcePage],
  field : FormField,
  offset : Int32,
) -> Unit raise @failure.Failure {
  let (part, page_1based, page_id, widget) = pdf_field_anchor(pages, field)
  let anchor = pdf_template_anchor_json(
    part,
    page_1based,
    page_id,
    field.name,
    widget,
  )
  guard field.kind == "text" || field.kind == "checkbox" else {
    pdf_template_reject(
      "unsupported-template",
      "Unsupported PDF AcroForm field kind '\{field.kind}' for field '\{field.name}'",
      part,
      offset~,
      anchor~,
    )
  }
  guard field.reason.is_empty() else {
    pdf_template_reject(
      "protected-content",
      "PDF field '\{field.name}' cannot be filled: \{field.reason}",
      part,
      offset~,
      anchor~,
    )
  }
}

///|
fn build_pdf_template_schema(
  bindings : Array[PdfTemplateBinding],
) -> Array[@template.TemplateSchemaField] {
  let fields : Array[@template.TemplateSchemaField] = []
  let index_by_path : Map[String, Int32] = Map([])
  let zero_span : @template.TemplateSpan = { startUtf16: 0, endUtf16: 0, }
  fn record(path : String, kind : String, required : Bool) -> Unit {
    match index_by_path.get(path) {
      Some(idx) => {
        let existing = fields[idx]
        let merged_kind = if existing.kind == kind {
          kind
        } else if existing.kind == "object" || kind == "object" {
          "object"
        } else {
          "value"
        }
        fields[idx] = {
          path,
          kind: merged_kind,
          required: existing.required || required,
          spans: existing.spans,
        }
      }
      None => {
        index_by_path[path] = fields.length()
        fields.push({ path, kind, required, spans: [zero_span], })
      }
    }
  }
  for binding in bindings {
    let mut prefix = ""
    for i = 0; i + 1 < binding.segments.length(); i = i + 1 {
      prefix = if prefix.is_empty() {
        binding.segments[i]
      } else {
        "\{prefix}.\{binding.segments[i]}"
      }
      record(prefix, "object", binding.required)
    }
    record(binding.path, binding.kind, binding.required)
  }
  fields
}

///|
fn compile_explicit_pdf_bindings(
  pages : Array[SourcePage],
  fields : Array[FormField],
  raw_bindings : Json,
  limits : @template.TemplateLimits,
) -> Array[PdfTemplateBinding] raise @failure.Failure {
  guard raw_bindings is Object(root) else {
    pdf_template_reject(
      "invalid-template",
      "PDF template bindings must be a JSON object",
      "bindings",
      anchor=pdf_template_anchor_json("bindings", 0, "", "", ""),
    )
  }
  for key, _ in root {
    if is_disallowed_pdf_template_key(key) {
      let part = "bindings.\{key}"
      pdf_template_reject(
        "unsupported-template",
        "PDF templates support AcroForm fields only; '\{key}' is forbidden",
        part,
        anchor=pdf_template_anchor_json(part, 0, "", key, ""),
      )
    }
    guard key == "fields" else {
      let part = "bindings.\{key}"
      pdf_template_reject(
        "invalid-template",
        "Unknown PDF template binding property '\{key}'",
        part,
        anchor=pdf_template_anchor_json(part, 0, "", key, ""),
      )
    }
  }
  guard root.get("fields") is Some(Array(items)) else {
    pdf_template_reject(
      "invalid-template",
      "PDF template bindings require a 'fields' array",
      "bindings.fields",
      anchor=pdf_template_anchor_json("bindings.fields", 0, "", "", ""),
    )
  }
  guard items.length() <= limits.maxExpandedUnits else {
    pdf_template_reject(
      "limit-exceeded",
      "PDF template bindings exceed maxExpandedUnits \{limits.maxExpandedUnits}",
      "bindings.fields",
      anchor=pdf_template_anchor_json("bindings.fields", 0, "", "", ""),
    )
  }
  let (by_name, duplicates) = index_pdf_fields_by_name(fields)
  let bound_fields : Set[String] = Set([])
  let result : Array[PdfTemplateBinding] = []
  for idx, item in items {
    let entry_part = "bindings.fields[\{idx}]"
    guard item is Object(entry) else {
      pdf_template_reject(
        "invalid-template",
        "Each PDF template field binding must be an object",
        entry_part,
        offset=idx,
        anchor=pdf_template_anchor_json(entry_part, 0, "", "", ""),
      )
    }
    for key, _ in entry {
      if is_disallowed_pdf_template_key(key) || key == "replace" {
        let part = "\{entry_part}.\{key}"
        pdf_template_reject(
          "unsupported-template",
          "PDF field binding property '\{key}' is forbidden",
          part,
          offset=idx,
          anchor=pdf_template_anchor_json(part, 0, "", key, ""),
        )
      }
      guard key == "field" ||
        key == "path" ||
        key == "kind" ||
        key == "required" else {
        let part = "\{entry_part}.\{key}"
        pdf_template_reject(
          "invalid-template",
          "Unknown PDF field binding property '\{key}'",
          part,
          offset=idx,
          anchor=pdf_template_anchor_json(part, 0, "", key, ""),
        )
      }
    }
    guard entry.get("field") is Some(String(field_name)) &&
      !field_name.is_empty() else {
      pdf_template_reject(
        "invalid-template",
        "PDF field binding requires a non-empty 'field' string",
        "\{entry_part}.field",
        offset=idx,
        anchor=pdf_template_anchor_json(entry_part, 0, "", "", ""),
      )
    }
    guard !bound_fields.contains(field_name) else {
      pdf_template_reject(
        "invalid-template",
        "Duplicate PDF template binding for field '\{field_name}'",
        "\{entry_part}.field",
        offset=idx,
        anchor=pdf_template_anchor_json(entry_part, 0, "", field_name, ""),
      )
    }
    guard entry.get("path") is Some(String(raw_path)) else {
      pdf_template_reject(
        "invalid-template",
        "PDF field binding requires a 'path' string",
        "\{entry_part}.path",
        offset=idx,
        anchor=pdf_template_anchor_json(entry_part, 0, "", field_name, ""),
      )
    }
    guard entry.get("kind") is Some(String(kind)) else {
      pdf_template_reject(
        "invalid-template",
        "PDF field binding requires a 'kind' string ('text' or 'checkbox')",
        "\{entry_part}.kind",
        offset=idx,
        anchor=pdf_template_anchor_json(entry_part, 0, "", field_name, ""),
      )
    }
    guard kind == "text" || kind == "checkbox" else {
      pdf_template_reject(
        "unsupported-template",
        "Unsupported PDF template binding kind '\{kind}'",
        "\{entry_part}.kind",
        offset=idx,
        anchor=pdf_template_anchor_json(entry_part, 0, "", field_name, ""),
      )
    }
    let required = match entry.get("required") {
      None => true
      Some(True) => true
      Some(False) => false
      Some(_) =>
        pdf_template_reject(
          "invalid-template",
          "PDF field binding 'required' must be a boolean",
          "\{entry_part}.required",
          offset=idx,
          anchor=pdf_template_anchor_json(entry_part, 0, "", field_name, ""),
        )
    }
    let path_anchor = pdf_template_anchor_json(
      "\{entry_part}.path",
      0,
      "",
      field_name,
      "",
    )
    let (norm_path, segments) = parse_pdf_template_path(
      raw_path,
      limits,
      "\{entry_part}.path",
      idx,
      path_anchor,
    )
    guard !duplicates.contains(field_name) else {
      pdf_template_reject(
        "invalid-template",
        "Ambiguous duplicate AcroForm field name '\{field_name}'",
        "\{entry_part}.field",
        offset=idx,
        anchor=pdf_template_anchor_json(entry_part, 0, "", field_name, ""),
      )
    }
    guard by_name.get(field_name) is Some(field) else {
      pdf_template_reject(
        "invalid-template",
        "PDF template field '\{field_name}' does not exist",
        "\{entry_part}.field",
        offset=idx,
        anchor=pdf_template_anchor_json(entry_part, 0, "", field_name, ""),
      )
    }
    check_supported_pdf_template_field(pages, field, idx)
    let (field_part, page_1based, page_id, widget_str) = pdf_field_anchor(
      pages, field,
    )
    guard field.kind == kind else {
      pdf_template_reject(
        "invalid-template",
        "Binding kind '\{kind}' does not match PDF field '\{field_name}' kind '\{field.kind}'",
        field_part,
        offset=idx,
        anchor=pdf_template_anchor_json(
          field_part, page_1based, page_id, field_name, widget_str,
        ),
      )
    }
    bound_fields.insert(field_name)
    let (widget_num, widget_page) = field.widgets[0]
    result.push({
      field: field.name,
      fieldId: field.id,
      path: norm_path,
      segments,
      kind,
      required,
      page: widget_page,
      widget: widget_num,
    })
  }
  result
}

///|
fn auto_match_pdf_bindings(
  pages : Array[SourcePage],
  fields : Array[FormField],
  limits : @template.TemplateLimits,
  diagnostics : Array[@template.TemplateDiagnostic],
) -> Array[PdfTemplateBinding] raise @failure.Failure {
  let (_, duplicates) = index_pdf_fields_by_name(fields)
  let result : Array[PdfTemplateBinding] = []
  for idx, field in fields {
    let (part, page_1based, page_id, widget_str) = pdf_field_anchor(
      pages, field,
    )
    if duplicates.contains(field.name) {
      diagnostics.push({
        code: "skipped-duplicate-field",
        severity: "warning",
        field: field.name,
        message: "Skipped duplicate AcroForm field name '\{field.name}'",
        startUtf16: 0,
        endUtf16: 0,
      })
      continue
    }
    if field.kind != "text" && field.kind != "checkbox" {
      diagnostics.push({
        code: "skipped-unsupported-field",
        severity: "warning",
        field: field.name,
        message: "Skipped unsupported AcroForm field '\{field.name}' of kind '\{field.kind}'",
        startUtf16: 0,
        endUtf16: 0,
      })
      continue
    }
    if !field.reason.is_empty() {
      diagnostics.push({
        code: "skipped-readonly-field",
        severity: "warning",
        field: field.name,
        message: "Skipped protected AcroForm field '\{field.name}': \{field.reason}",
        startUtf16: 0,
        endUtf16: 0,
      })
      continue
    }
    let anchor = pdf_template_anchor_json(
      part,
      page_1based,
      page_id,
      field.name,
      widget_str,
    )
    let parsed : (String, Array[String])? = Some(
      parse_pdf_template_path(field.name, limits, part, idx, anchor),
    ) catch {
      @failure.Failure(code="limit-exceeded", ..) as err => raise err
      @failure.Failure(message~, ..) => {
        diagnostics.push({
          code: "skipped-invalid-field-name",
          severity: "warning",
          field: field.name,
          message: "Skipped AcroForm field '\{field.name}': \{message}",
          startUtf16: 0,
          endUtf16: 0,
        })
        None
      }
    }
    guard parsed is Some((norm_path, segments)) else { continue }
    guard result.length() < limits.maxExpandedUnits else {
      pdf_template_reject(
        "limit-exceeded",
        "Auto-matched PDF template fields exceed maxExpandedUnits \{limits.maxExpandedUnits}",
        part,
        offset=idx,
        anchor~,
      )
    }
    let (widget_num, widget_page) = field.widgets[0]
    result.push({
      field: field.name,
      fieldId: field.id,
      path: norm_path,
      segments,
      kind: field.kind,
      required: true,
      page: widget_page,
      widget: widget_num,
    })
  }
  result
}

///|
/// Compile a read-only PDF AcroForm template plan without mutating `self`.
pub fn PdfSession::compile_template(
  self : PdfSession,
  missing~ : @template.MissingPolicy = @template.MissingPolicy::Error,
  limits~ : @template.TemplateLimits = @template.TemplateLimits::default(),
  bindings? : Json,
) -> PdfTemplatePlan raise @failure.Failure {
  limits.validate()
  check_pdf_template_writable(self)
  let source_bytes = if self.stateId == 0 {
    guard self.original.length() <= self.budget.fileBytes else {
      pdf_template_reject(
        "limit-exceeded",
        "PDF template input exceeds fileBytes budget",
        "document",
        anchor=pdf_template_anchor_json("document", 0, "", "", ""),
      )
    }
    self.original
  } else {
    pdf_bound(self.budget, () => {
      let damage = self.find_content_recovery()
      guard damage is None else {
        pdf_template_reject(
          "protected-content",
          damage.unwrap_or("PDF content requires recovery"),
          "document",
          anchor=pdf_template_anchor_json("document", 0, "", "", ""),
        )
      }
      let saved = write_source_pdf(
        self.source_write_view(),
        self.budget,
        self.nextObject,
      )
      guard saved.length() <= self.budget.fileBytes else {
        pdf_template_reject(
          "limit-exceeded",
          "PDF template snapshot exceeds fileBytes budget",
          "document",
          anchor=pdf_template_anchor_json("document", 0, "", "", ""),
        )
      }
      saved
    })
  }
  let snapshot = PdfSession::open(source_bytes, self.budget)
  defer snapshot.close()
  check_pdf_template_writable(snapshot)
  let recovery = pdf_bound(self.budget, () => snapshot.find_content_recovery())
  guard recovery is None else {
    pdf_template_reject(
      "protected-content",
      recovery.unwrap_or("PDF content requires recovery"),
      "document",
      anchor=pdf_template_anchor_json("document", 0, "", "", ""),
    )
  }
  let fields = pdf_bound(self.budget, () => snapshot.read_fields())
  let diagnostics : Array[@template.TemplateDiagnostic] = []
  let compiled = match bindings {
    Some(spec) =>
      compile_explicit_pdf_bindings(snapshot.pages, fields, spec, limits)
    None => auto_match_pdf_bindings(snapshot.pages, fields, limits, diagnostics)
  }
  let schema = build_pdf_template_schema(compiled)
  {
    sourceBytes: source_bytes,
    bindings: compiled,
    schema,
    diagnostics,
    missing,
    limits,
  }
}
