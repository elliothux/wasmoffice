///|
const MaxCachedXlsxTemplates : Int32 = 8

///|
const MaxCachedXlsxDiffs : Int32 = 4

///|
fn Context::store_template(
  self : Context,
  plan : @model.XlsxTemplatePlan,
) -> String {
  let id = "tmpl-" + self.next_template_id.to_string()
  self.next_template_id += 1
  if self.templates.length() >= MaxCachedXlsxTemplates {
    ignore(self.templates.remove(0))
  }
  self.templates.push((id, plan))
  id
}

///|
fn Context::get_template(
  self : Context,
  id : String,
) -> @model.XlsxTemplatePlan? {
  self.templates.iter().find_first(pair => pair.0 == id).map(pair => pair.1)
}

///|
fn Context::store_diff(self : Context, diff : @model.XlsxDiffSession) -> String {
  let id = "diff-" + self.next_diff_id.to_string()
  self.next_diff_id += 1
  if self.diffs.length() >= MaxCachedXlsxDiffs {
    let evicted = self.diffs.remove(0)
    evicted.1.close()
  }
  self.diffs.push((id, diff))
  id
}

///|
fn Context::get_diff(self : Context, id : String) -> @model.XlsxDiffSession? {
  self.diffs.iter().find_first(pair => pair.0 == id).map(pair => pair.1)
}

///|
fn Context::close_diff(self : Context, id : String) -> Unit {
  if self.diffs.search_by(pair => pair.0 == id) is Some(index) {
    let removed = self.diffs.remove(index)
    removed.1.close()
  }
}

///|
let p31_p35_handlers : Map[
  String,
  (Context, @model.Session, Json) -> Json raise @failure.Failure,
] = {
  "xlsxPageGeometryIndex": (context, session, input) => {
    let command : @proto.XlsxPageGeometryIndexRequest = @common.request(input)
    let rev = command.revision.value
    let page = command.page.map(v => v.value).unwrap_or(0)
    match command.layoutId {
      Some(req_id) if req_id.value > 0 => {
        guard context.xlsx_print is Some((doc, print_rev, id)) &&
          id == req_id.value &&
          print_rev == rev else {
          @failure.reject(
            "stale-layout", "Create a current print layout before querying geometry",
          )
        }
        session.page_geometry_index(
          rev,
          layout_id=id,
          sheet_id?=command.sheet,
          page~,
          print_doc=doc,
        )
      }
      _ => session.page_geometry_index(rev, sheet_id?=command.sheet, page~)
    }
  },
  "compileXlsxTemplate": (context, session, input) => {
    let command : @proto.CompileXlsxTemplateRequest = @common.request(input)
    let rev = command.revision.value
    guard session.current_revision() == rev else {
      @failure.reject("revision-conflict", "Workbook revision changed")
    }
    let missing = command.missing.unwrap_or("error")
    let plan = session.compile_template_opts(
      missing~,
      max_depth?=command.limits.bind(l => l.maxDepth.map(v => v.value)),
      max_expanded_units?=command.limits.bind(l => {
        l.maxExpandedUnits.map(v => v.value)
      }),
      max_decoded_image_bytes?=command.limits.bind(l => {
        l.maxDecodedImageBytes.map(v => v.value)
      }),
      max_output_bytes?=command.limits.bind(l => {
        l.maxOutputBytes.map(v => v.value)
      }),
      bindings?=command.bindings,
    )
    let template_id = context.store_template(plan)
    {
      "templateId": Json(template_id),
      "revision": Json(rev),
      "schema": plan.schema_json(),
      "diagnostics": plan.diagnostics_json(),
    }
  },
  "generateXlsxTemplate": (context, _session, input) => {
    let command : @proto.GenerateXlsxTemplateRequest = @common.request(input)
    guard context.get_template(command.templateId) is Some(plan) else {
      @failure.reject(
        "stale-template",
        "Compiled template expired or does not exist; compile again",
        part="templateId",
      )
    }
    let images : Map[String, Bytes] = match command.images {
      Some(slot) =>
        @common.unpack_named_attachments(
          context.inputs.read(slot.slot, @model.ImageInputBytes),
        )
      None => Map([])
    }
    let tz_offset : Int32 = match command.timezoneOffsetMinutes {
      Some(num) => {
        let v = num.value
        guard v.floor() == v && v >= -840.0 && v <= 840.0 else {
          @failure.reject(
            "invalid-operation",
            "timezoneOffsetMinutes must be an integer between -840 and 840",
            part="timezoneOffsetMinutes",
          )
        }
        v.to_int()
      }
      None => 0
    }
    let (bytes, diagnostics) = plan.generate_opts(
      command.data,
      images~,
      missing?=command.missing,
      timezone_offset_minutes=tz_offset,
      default_date=command.defaultDate.unwrap_or(""),
    )
    let out_slot = context.output.add(bytes)
    { "bytes": Json(out_slot), "diagnostics": diagnostics }
  },
  "executeBatchXlsx": (context, session, input) => {
    let command : @proto.ExecuteBatchXlsxRequest = @common.request(input)
    let rev = command.revision.value
    let dry_run = command.dryRun.unwrap_or(false)
    if dry_run && command.candidateId is Some(_) {
      @failure.reject(
        "invalid-operation",
        "candidateId cannot be combined with dryRun",
        part="candidateId",
      )
    }
    let attachments : Array[Bytes] = match command.attachments {
      Some(slot) =>
        @common.unpack_indexed_attachments(
          context.inputs.read(slot.slot, @model.ImageInputBytes),
        )
      None => []
    }
    let options : Json = { "label": Json(command.label) }
    let fingerprint = @common.candidate_fingerprint(
      command.commands,
      attachments,
      options,
    )
    if !dry_run && command.candidateId is Some(cand_id) {
      guard session.current_revision() == rev else {
        @failure.reject("revision-conflict", "Workbook revision changed")
      }
      let cached = context.candidates.verify(cand_id, rev, fingerprint)
      let recheck = session.execute_batch(
        rev,
        command.label,
        command.commands,
        attachments~,
        dry_run=true,
      )
      let digest_ok = match recheck.candidateBytes {
        Some(bytes) => @common.bytes_digest(bytes) == cached.output_digest
        None => !cached.changed
      }
      guard recheck.error is None &&
        recheck.changed == cached.changed &&
        digest_ok else {
        @failure.reject(
          "candidate-mismatch", "Execution output diverges from previewed candidate; preview again",
        )
      }
      context.candidates.remove(cand_id)
    }
    let result = session.execute_batch(
      rev,
      command.label,
      command.commands,
      attachments~,
      dry_run~,
    )
    let candidate_id : Json = if dry_run {
      match result.candidateBytes {
        Some(bytes) =>
          Json(
            context.candidates.store(
              rev,
              bytes,
              result.summary,
              fingerprint,
              result.changed,
            ),
          )
        None => Json::null()
      }
    } else {
      if result.committed {
        context.candidates.clear()
        if result.changed {
          context.xlsx_print = None
        }
      }
      Json::null()
    }
    let error_json : Json = match result.error {
      Some(err) => err.to_json()
      None => Json::null()
    }
    {
      "committed": Json(result.committed),
      "dryRun": Json(result.dryRun),
      "changed": Json(result.changed),
      "revision": Json(result.revision),
      "contentRevision": Json(result.contentRevision),
      "appliedSteps": Json(result.appliedSteps),
      "candidateId": candidate_id,
      "summary": result.summary,
      "state": result.state,
      "error": error_json,
    }
  },
  "compareXlsx": (context, session, input) => {
    let command : @proto.CompareXlsxRequest = @common.request(input)
    let rev = command.revision.value
    guard session.current_revision() == rev else {
      @failure.reject("revision-conflict", "Workbook revision changed")
    }
    let diff_budget = @model.XlsxDiffBudget::new(
      max_cells=command.maxCells.map(v => v.value).unwrap_or(50000),
      max_diffs=command.maxDiffs.map(v => v.value).unwrap_or(2000),
    )
    let base_budget = session.archive_budget()
    let diff = match (command.rightBytes, command.candidateId) {
      (Some(slot), None) => {
        let read_cap = @archive.fit_budget_i32(
          base_budget.file_bytes.min(base_budget.retained_bytes.to_int64()),
        )
        let right_bytes = context.inputs.read(slot.slot, read_cap)
        session.compare_xlsx(right_bytes, base_budget, diff_budget~)
      }
      (None, Some(cand_id)) => {
        guard context.candidates.get(cand_id) is Some(cached) else {
          @failure.reject(
            "stale-candidate",
            "Preview candidate expired or does not exist; preview again",
            part="candidateId",
          )
        }
        let open_budget : @archive.Budget = {
          ..base_budget,
          file_bytes: base_budget.output_bytes,
          retained_bytes: @archive.fit_budget_i32(base_budget.output_bytes),
        }
        session.compare_xlsx(
          cached.bytes,
          open_budget,
          diff_budget~,
          right_revision=cached.base_revision,
        )
      }
      (Some(_), Some(_)) =>
        @failure.reject(
          "invalid-operation", "compareXlsx accepts either rightBytes or candidateId, not both",
        )
      (None, None) =>
        @failure.reject(
          "invalid-operation", "compareXlsx requires exactly one of rightBytes or candidateId",
        )
    }
    let diff_id = context.store_diff(diff)
    diff.summary_json(diff_id~)
  },
  "getXlsxDiffPage": (context, _session, input) => {
    let command : @proto.GetXlsxDiffPageRequest = @common.request(input)
    guard context.get_diff(command.diffId) is Some(diff) else {
      @failure.reject(
        "invalid-operation",
        "Diff session not found or already closed",
        part="diffId",
      )
    }
    diff.page(command.offset.value, command.limit.value, diff_id=command.diffId)
  },
  "closeXlsxDiff": (context, _session, input) => {
    let command : @proto.CloseXlsxDiffRequest = @common.request(input)
    context.close_diff(command.diffId)
    { "closed": Json(true) }
  },
}
