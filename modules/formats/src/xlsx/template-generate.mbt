///|
fn tmpl_is_date_binding(bindings : Json?, scope_path : String) -> Bool {
  match bindings {
    Some(Object(map)) =>
      match map.get(scope_path) {
        Some(String("date")) => true
        Some(Object(s)) =>
          s.get("type") is Some(String("date")) ||
          s.get("format") is Some(String("date"))
        _ => false
      }
    _ => false
  }
}

///|
fn tmpl_collect_image_refs(
  nodes : Array[@template.TemplateNode],
  anchor : XlsxAnchor,
  out : Array[(String, XlsxAnchor, @template.TemplateSpan)],
) -> Unit {
  for node in nodes {
    match node {
      ImageRef(name, span) => out.push((name, anchor, span))
      If(_, t, e, _) => {
        tmpl_collect_image_refs(t, anchor, out)
        tmpl_collect_image_refs(e, anchor, out)
      }
      Each(_, body, _) => tmpl_collect_image_refs(body, anchor, out)
      _ => ()
    }
  }
}

///|
fn tmpl_validate_images(
  images : Map[String, Bytes],
  plan : XlsxTemplatePlan,
  missing : @template.MissingPolicy,
  diagnostics : Array[@template.TemplateDiagnostic],
) -> Unit raise @failure.Failure {
  let max_img = plan.limits.maxDecodedImageBytes.to_int64()
  for name, bytes in images {
    guard bytes.length().to_int64() <= max_img else {
      @failure.reject(
        "limit-exceeded",
        "Image '\{name}' exceeds maxDecodedImageBytes",
        part="images.\{name}",
        offset=0,
      )
    }
  }
  let refs : Array[(String, XlsxAnchor, @template.TemplateSpan)] = []
  for sheet in plan.sheets {
    for cell in sheet.cells {
      tmpl_collect_image_refs(cell.nodes, cell.anchor, refs)
    }
  }
  for (name, anchor, span) in refs {
    if !images.contains(name) {
      match missing {
        Error =>
          tmpl_reject_anchor(
            "missing-image",
            anchor,
            "Missing template image '\{name}'",
            offset=span.startUtf16,
          )
        Empty =>
          diagnostics.push({
            code: "missing-image",
            severity: "warning",
            field: name,
            message: "Missing template image '\{name}' at \{anchor.a1}",
            startUtf16: span.startUtf16,
            endUtf16: span.endUtf16,
          })
      }
    }
  }
}

///|
fn tmpl_check_cell_text(
  text : String,
  anchor : XlsxAnchor,
  offset~ : Int32 = 0,
) -> Unit raise @failure.Failure {
  guard text.length() <= CellTextUnits && @xml.valid_text(text) else {
    tmpl_reject_anchor(
      "limit-exceeded",
      anchor,
      "Cell text is invalid or exceeds 32767 UTF-16 units",
      offset~,
    )
  }
}

///|
fn tmpl_format_or_reject(
  ctx : @template.TemplateContext,
  val : Json,
  fmt : @template.TemplateFormatSpec?,
  span : @template.TemplateSpan,
  anchor : XlsxAnchor,
) -> String raise @failure.Failure {
  let text = ctx.format_value(val, fmt, span) catch {
    @failure.Failure(code~, message~, offset~, ..) =>
      tmpl_reject_anchor(code, anchor, message, offset~)
  }
  tmpl_check_cell_text(text, anchor, offset=span.startUtf16)
  text
}

///|
fn tmpl_eval_cell(
  tc : XlsxTemplateCell,
  ctx : @template.TemplateContext,
  plan : XlsxTemplatePlan,
  missing : @template.MissingPolicy,
  tz_offset : Int32,
  out_row : Int32,
) -> (Value, Bool) raise @failure.Failure {
  let anchor = tmpl_anchor(tc.anchor.sheetId, out_row, tc.anchor.col)
  if !tc.isWholeCellValue {
    let rendered = ctx.render_nodes(tc.nodes) catch {
      @failure.Failure(code~, message~, offset~, ..) =>
        tmpl_reject_anchor(code, anchor, message, offset~)
    }
    tmpl_check_cell_text(rendered, anchor)
    return (Text(rendered), false)
  }
  let span = tc.wholeSpan.unwrap()
  let fmt = tc.wholeFormat
  match ctx.resolve(tc.wholePath) {
    None => {
      let field = tc.wholePath.join(".")
      match missing {
        Error =>
          tmpl_reject_anchor(
            "missing-field",
            anchor,
            "Missing template field '\{field}'",
            offset=span.startUtf16,
          )
        Empty => {
          ctx.diagnostics.push({
            code: "missing-field",
            severity: "warning",
            field,
            message: "Missing template field: '\{field}'",
            startUtf16: span.startUtf16,
            endUtf16: span.endUtf16,
          })
          (Blank, false)
        }
      }
    }
    Some(Null) =>
      match (fmt, ctx.default_date) {
        (Some({ name: "date", arg: None, }), Some(fb)) =>
          (
            Number(
              tmpl_iso_excel_serial(fb, tz_offset, plan.date1904, anchor, span),
            ),
            true,
          )
        (Some({ name: "date", .. }), Some(_)) =>
          (
            Text(tmpl_format_or_reject(ctx, Json::null(), fmt, span, anchor)),
            false,
          )
        _ => (Blank, false)
      }
    Some(True) if fmt is None => (Boolean(true), false)
    Some(False) if fmt is None => (Boolean(false), false)
    Some(Number(n, ..)) => {
      guard !n.is_nan() && !n.is_inf() else {
        tmpl_reject_anchor(
          "invalid-format",
          anchor,
          "Non-finite numeric value",
          offset=span.startUtf16,
        )
      }
      if fmt is None {
        (Number(n), false)
      } else {
        (
          Text(tmpl_format_or_reject(ctx, Json::number(n), fmt, span, anchor)),
          false,
        )
      }
    }
    Some(String(s)) => {
      if s.has_prefix("=") && fmt is None {
        tmpl_check_cell_text(s, anchor, offset=span.startUtf16)
        return (Text(s), false)
      }
      let wants_serial = match fmt {
        Some({ name: "date", arg: None, }) => true
        None => tmpl_is_date_binding(plan.bindings, tc.wholeScopePath)
        _ => false
      }
      if wants_serial {
        let raw = match ctx.default_date {
          Some(fb) if s.is_empty() => fb
          _ => s
        }
        return (
          Number(
            tmpl_iso_excel_serial(raw, tz_offset, plan.date1904, anchor, span),
          ),
          true,
        )
      }
      let text = if fmt is None {
        tmpl_check_cell_text(s, anchor, offset=span.startUtf16)
        s
      } else {
        tmpl_format_or_reject(ctx, Json::string(s), fmt, span, anchor)
      }
      (Text(text), false)
    }
    Some(other) =>
      (Text(tmpl_format_or_reject(ctx, other, fmt, span, anchor)), false)
  }
}

///|
fn tmpl_apply_date_formats(
  session : Session,
  sheet_idx : Int32,
  addresses : Array[String],
) -> Unit raise @failure.Failure {
  if addresses.is_empty() {
    return
  }
  let sheet = session.sheets[sheet_idx]
  let originals : Map[String, (Int32, Int32)] = Map([])
  for name in addresses {
    let style = sheet.style_at(Address::parse(name))
    if session.styles[style].format == "General" && !sheet.locked {
      originals[name] = (style, 0)
    }
  }
  if originals.is_empty() {
    return
  }
  let style_plan = session.derive_formats(originals, [
    CellFormat::new(numberFormat=Some("yyyy-mm-dd")),
  ])
  let updates : Map[String, CellContent] = Map([])
  for name in originals.keys() {
    updates[name] = { value: Blank, formula: None, keep_shared: true, }
  }
  let (next_doc, _) = sheet.prepare(
    updates,
    styles=style_plan.indices,
    preserve_values=true,
  )
  session.styles = style_plan.styles
  session.parts = style_plan.parts
  session.sheets[sheet_idx] = Sheet::read(
    sheet.id,
    sheet.name,
    sheet.state,
    next_doc,
    session.strings,
    session.styles.length(),
  )
}

///|
fn tmpl_parse_missing_policy(
  raw : String,
) -> @template.MissingPolicy raise @failure.Failure {
  match raw {
    "error" => @template.MissingPolicy::Error
    "empty" => @template.MissingPolicy::Empty
    _ =>
      @failure.reject(
        "invalid-operation",
        "Unknown template missing policy '\{raw}'; expected 'error' or 'empty'",
        part="missing",
      )
  }
}

///|
/// Compiles a read-only XLSX template using scalar options suitable for bridge callers.
pub fn Session::compile_template_opts(
  self : Session,
  missing~ : String = "error",
  max_depth? : Int32,
  max_expanded_units? : Int32,
  max_decoded_image_bytes? : Int32,
  max_output_bytes? : Int32,
  bindings? : Json,
) -> XlsxTemplatePlan raise @failure.Failure {
  let policy = tmpl_parse_missing_policy(missing)
  let base = @template.TemplateLimits::default()
  let limits : @template.TemplateLimits = {
    maxDepth: max_depth.unwrap_or(base.maxDepth),
    maxExpandedUnits: max_expanded_units.unwrap_or(base.maxExpandedUnits),
    maxDecodedImageBytes: max_decoded_image_bytes.unwrap_or(
      base.maxDecodedImageBytes,
    ),
    maxOutputBytes: max_output_bytes.unwrap_or(base.maxOutputBytes),
  }
  self.compile_template(missing=policy, limits~, bindings?)
}

///|
/// Generates a recalculated XLSX package using scalar options suitable for bridge callers.
pub fn XlsxTemplatePlan::generate_opts(
  self : XlsxTemplatePlan,
  data : Json,
  images~ : Map[String, Bytes] = Map([]),
  missing? : String,
  timezone_offset_minutes~ : Int32 = 0,
  default_date~ : String = "",
) -> (Bytes, Json) raise @failure.Failure {
  let policy : @template.MissingPolicy? = match missing {
    Some(raw) => Some(tmpl_parse_missing_policy(raw))
    None => None
  }
  let (bytes, diags) = self.generate(
    data,
    images~,
    missing?=policy,
    timezone_offset_minutes~,
    default_date~,
  )
  let diag_json = Json::array(diags.map(d => d.to_json()))
  (bytes, diag_json)
}

///|
/// Serializes compiled template schema fields to JSON for bridge callers.
pub fn XlsxTemplatePlan::schema_json(self : XlsxTemplatePlan) -> Json {
  Json::array(self.schema.map(f => f.to_json()))
}

///|
/// Serializes compile-time template diagnostics to JSON for bridge callers.
pub fn XlsxTemplatePlan::diagnostics_json(self : XlsxTemplatePlan) -> Json {
  Json::array(self.diagnostics.map(d => d.to_json()))
}

///|
/// Generates a recalculated XLSX package from an immutable compiled template plan.
pub fn XlsxTemplatePlan::generate(
  self : XlsxTemplatePlan,
  data : Json,
  images~ : Map[String, Bytes] = Map([]),
  budget? : @archive.Budget,
  missing? : @template.MissingPolicy,
  timezone_offset_minutes~ : Int32 = 0,
  default_date~ : String = "",
) -> (Bytes, Array[@template.TemplateDiagnostic]) raise @failure.Failure {
  self.limits.validate()
  let policy = missing.unwrap_or(self.missing)
  let ctx = @template.TemplateContext::new(
    data,
    missing=policy,
    timezone_offset_minutes~,
    default_date~,
    limits=self.limits,
  )
  tmpl_validate_images(images, self, policy, ctx.diagnostics)
  let base_budget : @archive.Budget = budget.unwrap_or({
    file_bytes: self.budgetFileBytes,
    entry_bytes: self.budgetEntryBytes,
    total_bytes: self.budgetTotalBytes,
    retained_bytes: self.budgetRetainedBytes,
    entries: self.budgetEntries,
    xml_depth: self.budgetXmlDepth,
    output_bytes: self.budgetOutputBytes,
  })
  let output_limit = self.limits.maxOutputBytes
    .to_int64()
    .min(base_budget.output_bytes)
  let eff_budget : @archive.Budget = {
    ..base_budget,
    file_bytes: base_budget.file_bytes.max(self.sourceBytes.length().to_int64()),
    output_bytes: output_limit,
  }
  let session = Session::open(self.sourceBytes, eff_budget)
  defer session.close()
  let tmpl_by_id : Map[String, XlsxTemplateSheet] = Map([])
  for ts in self.sheets {
    tmpl_by_id[ts.sheetId] = ts
  }
  let row_maps : Map[String, TmplSheetRowMap] = Map([])
  let expanded_data : Map[
    Int32,
    (Array[TmplEmittedRow], Array[Range], TmplSheetRowMap),
  ] = Map([])
  let static_updates : Map[Int32, Map[String, CellContent]] = Map([])
  let static_date_cells : Map[Int32, Array[String]] = Map([])
  for sheet_idx, sheet in session.sheets {
    if sheet.is_chart() {
      continue
    }
    match tmpl_by_id.get(sheet.id) {
      Some(ts) if !ts.loops.is_empty() => {
        let expanded = tmpl_expand_sheet(
          sheet, ts, self, ctx, policy, timezone_offset_minutes,
        )
        row_maps[sheet.name.to_lower()] = expanded.2
        expanded_data[sheet_idx] = expanded
      }
      Some(ts) if !ts.cells.is_empty() => {
        let updates : Map[String, CellContent] = Map([])
        let dates : Array[String] = []
        for tc in ts.cells {
          let (val, needs_date) = tmpl_eval_cell(
            tc,
            ctx,
            self,
            policy,
            timezone_offset_minutes,
            tc.anchor.row,
          )
          updates[tc.anchor.a1] = {
            value: val,
            formula: None,
            keep_shared: false,
          }
          if needs_date {
            dates.push(tc.anchor.a1)
          }
        }
        static_updates[sheet_idx] = updates
        static_date_cells[sheet_idx] = dates
      }
      _ => ()
    }
  }
  let any_loops = !row_maps.is_empty()
  let date_cells_by_sheet : Map[Int32, Array[String]] = Map([])
  for sheet_idx, sheet in session.sheets {
    if sheet.is_chart() {
      continue
    }
    match expanded_data.get(sheet_idx) {
      Some((em_rows, em_merges, row_map)) => {
        let (doc, date_cells) = tmpl_rebuild_sheet_xml(
          sheet, em_rows, em_merges, row_map, row_maps,
        )
        session.sheets[sheet_idx] = Sheet::read(
          sheet.id,
          sheet.name,
          sheet.state,
          doc,
          session.strings,
          session.styles.length(),
        )
        date_cells_by_sheet[sheet_idx] = date_cells
      }
      None => {
        let updates = static_updates.get(sheet_idx).unwrap_or(Map([]))
        if any_loops {
          let owner_lower = sheet.name.to_lower()
          for key, cell in sheet.cells {
            if cell.formula is Some(formula) && !updates.contains(key) {
              let rewritten = tmpl_rewrite_formula(
                formula,
                owner_lower,
                [],
                row_maps,
              )
              if rewritten != formula {
                updates[key] = {
                  value: Blank,
                  formula: Some(rewritten),
                  keep_shared: false,
                }
              }
            }
          }
        }
        if !updates.is_empty() {
          let (doc, _) = sheet.prepare(updates)
          session.sheets[sheet_idx] = Sheet::read(
            sheet.id,
            sheet.name,
            sheet.state,
            doc,
            session.strings,
            session.styles.length(),
          )
        }
        if static_date_cells.get(sheet_idx) is Some(dates) {
          date_cells_by_sheet[sheet_idx] = dates
        }
      }
    }
  }
  for sheet_idx, dates in date_cells_by_sheet {
    tmpl_apply_date_formats(session, sheet_idx, dates)
  }
  session.calculation = None
  let recalc_date : String? = if default_date.length() == 10 ||
    default_date.length() == 19 {
    Some(default_date)
  } else {
    None
  }
  ignore(session.recalculate(session.current_revision(), date=recalc_date))
  let output = session.save()
  guard output.length().to_int64() <= output_limit else {
    @failure.reject(
      "limit-exceeded",
      "Generated workbook exceeds maxOutputBytes limit \{output_limit}",
      part="limits.maxOutputBytes",
      offset=0,
    )
  }
  (output, ctx.diagnostics)
}
