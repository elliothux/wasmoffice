///|
fn render_standard_widget_appearance(
  tx : PdfTransaction,
  field : FormField,
  widget : @syntax.PdfObject,
  page : SourcePage,
  text : String,
  supplied : @layout.TextProbe,
  profile : Map[String, String],
) -> @syntax.PdfObject raise {
  let probe = @layout.TextProbe::new(embedded_faces=true)
  defer probe.close()
  let result = dynamic_variable_appearance(
    tx.session.document,
    field,
    widget,
    page,
    text,
    probe,
    supplied,
    profile,
    strict=true,
  )
  tx.add(result)
}

///|
fn PdfSession::set_standard_text_field(
  self : PdfSession,
  field : FormField,
  value : Json,
  supplied : @layout.TextProbe,
  profile : Map[String, String],
) -> Unit raise @failure.Failure {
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
  let tx = self.transaction(self.revision)
  pdf_bound(self.budget, () => {
    for (number, page_id) in field.widgets {
      let widget = tx.object(number)
      let appearance = render_standard_widget_appearance(
        tx,
        field,
        widget,
        self.page(page_id),
        text,
        supplied,
        profile,
      )
      tx.objects[number] = widget.with_entry(
        pdf_name("AP"),
        dict([("N", appearance)]),
      )
    }
    tx.objects[field.number] = tx
      .object(field.number)
      .with_entry(pdf_name("V"), pdf_string(text))
    ignore(tx.commit(self.current, overlay_only=true))
  })
}

///|
fn apply_pdf_field_value(
  session : PdfSession,
  field : FormField,
  value : Json,
  supplied : @layout.TextProbe,
  profile : Map[String, String],
) -> Unit raise @failure.Failure {
  guard field.reason.is_empty() else {
    @failure.reject("protected-content", field.reason)
  }
  if field.kind == "text" {
    ignore(
      session.set_field(session.revision, field.id, value, supplied, profile),
    ) catch {
      @failure.Failure(code="missing-font", ..) =>
        session.set_standard_text_field(field, value, supplied, profile)
      error => raise error
    }
  } else {
    ignore(
      session.set_field(session.revision, field.id, value, supplied, profile),
    )
  }
}

///|
fn validate_pdf_template_images(
  images : Map[String, Bytes],
  limits : @template.TemplateLimits,
  diagnostics : Array[@template.TemplateDiagnostic],
) -> Unit raise @failure.Failure {
  let mut total_bytes : Int64 = 0L
  for name, bytes in images {
    guard !name.contains("__proto__") &&
      !name.contains("constructor") &&
      !name.contains("prototype") &&
      !name.contains("[") &&
      !name.contains("]") else {
      pdf_template_reject(
        "forbidden-path",
        "Forbidden image key '\{name}'",
        "images.\{name}",
        anchor=pdf_template_anchor_json("images.\{name}", 0, "", name, ""),
      )
    }
    total_bytes += bytes.length().to_int64()
    guard total_bytes <= limits.maxDecodedImageBytes.to_int64() else {
      pdf_template_reject(
        "limit-exceeded",
        "Template images exceed maxDecodedImageBytes \{limits.maxDecodedImageBytes}",
        "images",
        anchor=pdf_template_anchor_json("images", 0, "", name, ""),
      )
    }
  }
  if !images.is_empty() {
    diagnostics.push({
      code: "unused-images",
      severity: "warning",
      field: "images",
      message: "PDF form-field templates do not insert arbitrary images onto pages",
      startUtf16: 0,
      endUtf16: 0,
    })
  }
}

///|
fn resolve_pdf_template_field_value(
  ctx : @template.TemplateContext,
  binding : PdfTemplateBinding,
  pages : Array[SourcePage],
  effective_missing : @template.MissingPolicy,
) -> Json raise @failure.Failure {
  let page_1based = pdf_page_number_1based(pages, binding.page)
  let widget_str = if binding.widget > 0 { "\{binding.widget}:0" } else { "" }
  let part = if page_1based > 0 {
    "page:\{page_1based}/field:\{binding.field}"
  } else {
    "field:\{binding.field}"
  }
  let anchor = pdf_template_anchor_json(
    part,
    page_1based,
    binding.page,
    binding.field,
    widget_str,
  )
  match ctx.resolve(binding.segments) {
    None =>
      match effective_missing {
        Error if binding.required =>
          pdf_template_reject(
            "missing-field",
            "Missing required template field '\{binding.path}' for PDF field '\{binding.field}'",
            part,
            anchor~,
          )
        _ => {
          ctx.diagnostics.push({
            code: "missing-field",
            severity: "warning",
            field: binding.path,
            message: "Missing template field '\{binding.path}' for PDF field '\{binding.field}'",
            startUtf16: 0,
            endUtf16: 0,
          })
          if binding.kind == "checkbox" {
            Json::boolean(false)
          } else {
            Json::string("")
          }
        }
      }
    Some(value) =>
      if binding.kind == "checkbox" {
        match value {
          True => Json::boolean(true)
          False => Json::boolean(false)
          _ =>
            pdf_template_reject(
              "invalid-type",
              "Checkbox PDF field '\{binding.field}' requires a boolean value for '\{binding.path}'",
              part,
              anchor~,
            )
        }
      } else {
        let formatted = ctx.format_value(value, None, {
          startUtf16: 0,
          endUtf16: 0,
        }) catch {
          @failure.Failure(code~, message~, ..) =>
            pdf_template_reject(code, message, part, anchor~)
        }
        Json::string(formatted)
      }
  }
}

///|
fn verify_generated_pdf_fields(
  bytes : Bytes,
  budget : PdfBudget,
  expected : Array[(String, String, String, Json)],
) -> Unit raise @failure.Failure {
  let reopened = PdfSession::open(bytes, budget)
  defer reopened.close()
  let reopened_fields = pdf_bound(budget, () => reopened.read_fields())
  let (by_name, duplicates) = index_pdf_fields_by_name(reopened_fields)
  for (field_name, path, kind, expected_value) in expected {
    guard !duplicates.contains(field_name) &&
      by_name.get(field_name) is Some(field) else {
      pdf_template_reject(
        "template-verify-failed",
        "Generated PDF is missing expected field '\{field_name}'",
        "field:\{field_name}",
        anchor=pdf_template_anchor_json(
          "field:\{field_name}",
          0,
          "",
          field_name,
          "",
        ),
      )
    }
    let (part, page_1based, page_id, widget_str) = pdf_field_anchor(
      reopened.pages,
      field,
    )
    let anchor = pdf_template_anchor_json(
      part, page_1based, page_id, field_name, widget_str,
    )
    guard field.kind == kind && field.value == expected_value else {
      pdf_template_reject(
        "template-verify-failed",
        "Generated PDF field '\{field_name}' ('\{path}') failed value verification",
        part,
        anchor~,
      )
    }
    for (widget_id, _) in field.widgets {
      let widget = reopened.document.lookup_object_or_null(widget_id)
      let normal = widget_normal(reopened.document, widget)
      if kind == "text" {
        guard normal is PdfStreamObject(_) else {
          pdf_template_reject(
            "template-verify-failed",
            "Generated PDF text field '\{field_name}' is missing /AP /N stream",
            part,
            anchor~,
          )
        }
      } else {
        let target_state = if expected_value is True {
          field.onState
        } else {
          "Off"
        }
        guard normal is PdfDictionary(_) &&
          get(reopened.document, normal, "Off") is PdfStreamObject(_) &&
          get(reopened.document, normal, field.onState) is PdfStreamObject(_) &&
          raw(widget, "AS") == tag(target_state) else {
          pdf_template_reject(
            "template-verify-failed",
            "Generated PDF checkbox field '\{field_name}' is missing valid /AP /N or /AS state",
            part,
            anchor~,
          )
        }
      }
    }
  }
}

///|
/// Generate a filled PDF from an immutable compiled template plan and verify all field values and appearances.
pub fn PdfTemplatePlan::generate(
  self : PdfTemplatePlan,
  data : Json,
  images~ : Map[String, Bytes] = Map([]),
  budget? : PdfBudget,
  missing? : @template.MissingPolicy,
  timezone_offset_minutes~ : Int32 = 0,
  default_date~ : String = "",
) -> (Bytes, Array[@template.TemplateDiagnostic]) raise @failure.Failure {
  self.limits.validate()
  let effective_missing = missing.unwrap_or(self.missing)
  let effective_budget = match budget {
    Some(custom) => {
      custom.validate(PdfBudget::default())
      custom
    }
    None => PdfBudget::default()
  }
  let max_output = self.limits.maxOutputBytes.min(effective_budget.outputBytes)
  guard self.sourceBytes.length() <= effective_budget.fileBytes else {
    pdf_template_reject(
      "limit-exceeded",
      "PDF template source exceeds fileBytes budget",
      "document",
      anchor=pdf_template_anchor_json("document", 0, "", "", ""),
    )
  }
  let ctx = @template.TemplateContext::new(
    data,
    missing=effective_missing,
    timezone_offset_minutes~,
    default_date~,
    limits=self.limits,
  )
  validate_pdf_template_images(images, self.limits, ctx.diagnostics)
  let session = PdfSession::open(self.sourceBytes, effective_budget)
  defer session.close()
  check_pdf_template_writable(session)
  let probe = @layout.TextProbe::new()
  defer probe.close()
  let profile : Map[String, String] = Map([])
  let expected : Array[(String, String, String, Json)] = []
  for idx, binding in self.bindings {
    ctx.spend_unit()
    let page_1based = pdf_page_number_1based(session.pages, binding.page)
    let widget_str = if binding.widget > 0 { "\{binding.widget}:0" } else { "" }
    let part = if page_1based > 0 {
      "page:\{page_1based}/field:\{binding.field}"
    } else {
      "field:\{binding.field}"
    }
    let anchor = pdf_template_anchor_json(
      part,
      page_1based,
      binding.page,
      binding.field,
      widget_str,
    )
    guard binding.kind == "text" || binding.kind == "checkbox" else {
      pdf_template_reject(
        "unsupported-template",
        "Unsupported PDF template binding kind '\{binding.kind}'",
        part,
        offset=idx,
        anchor~,
      )
    }
    ignore(
      parse_pdf_template_path(binding.path, self.limits, part, idx, anchor),
    )
    let (_, fields_by_id) = session.field_index()
    guard fields_by_id.get(binding.fieldId) is Some(field) &&
      field.name == binding.field else {
      pdf_template_reject(
        "invalid-template",
        "Compiled PDF template field '\{binding.field}' no longer exists",
        part,
        offset=idx,
        anchor~,
      )
    }
    check_supported_pdf_template_field(session.pages, field, idx)
    guard field.kind == binding.kind else {
      pdf_template_reject(
        "invalid-template",
        "Compiled binding kind mismatch for field '\{binding.field}'",
        part,
        offset=idx,
        anchor~,
      )
    }
    let target_value = resolve_pdf_template_field_value(
      ctx,
      binding,
      session.pages,
      effective_missing,
    )
    apply_pdf_field_value(session, field, target_value, probe, profile) catch {
      @failure.Failure(code~, message~, ..) =>
        pdf_template_reject(code, message, part, offset=idx, anchor~)
    }
    expected.push((field.name, binding.path, binding.kind, target_value))
  }
  let output_bytes = session.save(
    session.revision,
    max_bytes=effective_budget.outputBytes,
  )
  guard output_bytes.length() <= max_output else {
    pdf_template_reject(
      "limit-exceeded",
      "Generated PDF exceeds output limit \{max_output}",
      "document",
      anchor=pdf_template_anchor_json("document", 0, "", "", ""),
    )
  }
  verify_generated_pdf_fields(output_bytes, effective_budget, expected)
  (output_bytes, ctx.diagnostics)
}

///|
fn parse_pdf_missing_policy(
  missing : String?,
) -> @template.MissingPolicy? raise @failure.Failure {
  match missing {
    None => None
    Some("error") => Some(Error)
    Some("empty") => Some(Empty)
    Some(other) =>
      @failure.reject(
        "invalid-operation",
        "Invalid missing policy '\{other}'",
        part="missing",
      )
  }
}

///|
/// Compiles a PDF form template plan from scalar bridge options.
pub fn PdfSession::compile_template_opts(
  self : PdfSession,
  missing? : String,
  max_depth? : Int32,
  max_expanded_units? : Int32,
  max_decoded_image_bytes? : Int32,
  max_output_bytes? : Int32,
  bindings? : Json,
) -> PdfTemplatePlan raise @failure.Failure {
  let defaults = @template.TemplateLimits::default()
  let limits : @template.TemplateLimits = {
    maxDepth: max_depth.unwrap_or(defaults.maxDepth),
    maxExpandedUnits: max_expanded_units.unwrap_or(defaults.maxExpandedUnits),
    maxDecodedImageBytes: max_decoded_image_bytes.unwrap_or(
      defaults.maxDecodedImageBytes,
    ),
    maxOutputBytes: max_output_bytes.unwrap_or(defaults.maxOutputBytes),
  }
  self.compile_template(
    missing?=parse_pdf_missing_policy(missing),
    limits~,
    bindings?,
  )
}

///|
/// Serializes compiled PDF template schema fields for bridge callers.
pub fn PdfTemplatePlan::schema_json(self : PdfTemplatePlan) -> Json {
  Json::array(self.schema.map(field => field.to_json()))
}

///|
/// Serializes compiled PDF template diagnostics for bridge callers.
pub fn PdfTemplatePlan::diagnostics_json(self : PdfTemplatePlan) -> Json {
  Json::array(self.diagnostics.map(diag => diag.to_json()))
}

///|
/// Generates a filled PDF copy from scalar bridge options without exposing internal template types.
pub fn PdfTemplatePlan::generate_opts(
  self : PdfTemplatePlan,
  data : Json,
  missing? : String,
  max_depth? : Int32,
  max_expanded_units? : Int32,
  max_decoded_image_bytes? : Int32,
  max_output_bytes? : Int32,
  timezone_offset_minutes~ : Int32 = 0,
  default_date~ : String = "",
) -> (Bytes, Json) raise @failure.Failure {
  let effective_limits : @template.TemplateLimits = {
    maxDepth: max_depth.unwrap_or(self.limits.maxDepth),
    maxExpandedUnits: max_expanded_units.unwrap_or(self.limits.maxExpandedUnits),
    maxDecodedImageBytes: max_decoded_image_bytes.unwrap_or(
      self.limits.maxDecodedImageBytes,
    ),
    maxOutputBytes: max_output_bytes.unwrap_or(self.limits.maxOutputBytes),
  }
  let effective_plan : PdfTemplatePlan = { ..self, limits: effective_limits, }
  let (bytes, diagnostics) = effective_plan.generate(
    data,
    missing?=parse_pdf_missing_policy(missing),
    timezone_offset_minutes~,
    default_date~,
  )
  (bytes, Json::array(diagnostics.map(diag => diag.to_json())))
}
