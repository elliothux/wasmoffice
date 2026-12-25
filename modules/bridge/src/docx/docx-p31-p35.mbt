///|
const MaxDocxTemplates : Int32 = 8

///|
const MaxDocxDiffs : Int32 = 4

///|
fn infer_markup_kind(
  explicit : String?,
  filename : String?,
) -> String raise @failure.Failure {
  if explicit is Some(kind) && !kind.is_empty() {
    return kind
  }
  if filename is Some(name) {
    let lower = name.to_lower()
    if lower.has_suffix(".md") || lower.has_suffix(".markdown") {
      return "markdown"
    }
    if lower.has_suffix(".html") || lower.has_suffix(".htm") {
      return "html"
    }
  }
  @failure.reject(
    "invalid-operation", "Markup import kind (markdown or html) is required",
  )
}

///|
fn Context::import_docx_markup(
  self : Context,
  input : Json,
) -> Json raise @failure.Failure {
  ignore(self.require_unopened(input))
  let command : @proto.ImportDocxMarkupRequest = @common.request(input)
  let budget : @archive.Budget = @common.archive_budget_value(command.budget)
  let defaults = @model.MarkupImportLimits::default()
  let limits : @model.MarkupImportLimits = {
    maxBytes: command.maxBytes.map(v => v.value).unwrap_or(defaults.maxBytes),
    maxChars: command.maxChars.map(v => v.value).unwrap_or(defaults.maxChars),
    maxDepth: command.maxDepth.map(v => v.value).unwrap_or(defaults.maxDepth),
    maxNodes: command.maxNodes.map(v => v.value).unwrap_or(defaults.maxNodes),
    maxParagraphs: command.maxParagraphs
    .map(v => v.value)
    .unwrap_or(defaults.maxParagraphs),
    maxImages: command.maxImages.map(v => v.value).unwrap_or(defaults.maxImages),
    maxImageBytes: command.maxImageBytes
    .map(v => v.value)
    .unwrap_or(defaults.maxImageBytes),
  }
  guard limits.maxBytes > 0 else {
    @failure.reject(
      "invalid-operation", "Markup import maxBytes must be positive",
    )
  }
  let kind = infer_markup_kind(command.kind, command.filename)
  let read_cap = @archive.fit_budget_i32(
    limits.maxBytes
    .to_int64()
    .min(budget.file_bytes)
    .min(budget.retained_bytes.to_int64()),
  )
  let bytes = self.inputs.read(command.bytes.slot, read_cap)
  let (session, diagnostics) = @model.Session::import_markup(
    bytes,
    kind,
    budget,
    limits~,
  )
  let host = @sdk_host.DocxHost::from_model(session, self.probe)
  let query = self.accept_docx(host)
  {
    "query": query,
    "diagnostics": ToJson::to_json(diagnostics),
    "imported": true,
  }
}

///|
fn Context::find_template(
  self : Context,
  template_id : String,
) -> @model.DocxTemplatePlan raise @failure.Failure {
  for entry in self.templates {
    if entry.0 == template_id {
      return entry.1
    }
  }
  @failure.reject("stale-template", "Template plan expired or does not exist")
}

///|
fn Context::find_diff(
  self : Context,
  diff_id : String,
) -> @model.DocxDiffSession raise @failure.Failure {
  for diff in self.diffs {
    if diff.diff_id == diff_id {
      return diff
    }
  }
  @failure.reject("stale-diff", "Diff session expired or does not exist")
}

///|
let p31_p35_handlers : Map[
  String,
  (Context, @model.Session, Json) -> Json raise @failure.Failure,
] = {
  "docxPageGeometryIndex": (context, session, input) => {
    let command : @proto.DocxPageGeometryIndexRequest = @common.request(input)
    let revision = command.revision.value
    guard session.current_revision() == revision else {
      @failure.reject(
        "stale-revision", "Document changed since requested revision",
      )
    }
    guard command.layoutId.value == context.layout_id &&
      context.layout is Some(layout) &&
      layout.revision == revision else {
      @failure.reject(
        "stale-layout", "Page geometry index requires the current displayed layout",
      )
    }
    ToJson::to_json(
      layout.page_geometry_index(context.layout_id, command.page.value),
    )
  },
  "compileDocxTemplate": (context, session, input) => {
    let command : @proto.CompileDocxTemplateRequest = @common.request(input)
    let revision = command.revision.value
    guard session.current_revision() == revision else {
      @failure.reject(
        "stale-revision", "Document changed since requested revision",
      )
    }
    let lim = command.limits
    let plan = session.compile_template_options(
      missing?=command.missing,
      max_depth?=lim.bind(l => l.maxDepth).map(v => v.value),
      max_expanded_units?=lim.bind(l => l.maxExpandedUnits).map(v => v.value),
      max_decoded_image_bytes?=lim
        .bind(l => l.maxDecodedImageBytes)
        .map(v => v.value),
      max_output_bytes?=lim.bind(l => l.maxOutputBytes).map(v => v.value),
      bindings?=command.bindings,
    )
    let template_id = "tpl-" + context.next_template_id.to_string()
    context.next_template_id += 1
    if context.templates.length() >= MaxDocxTemplates {
      ignore(context.templates.remove(0))
    }
    context.templates.push((template_id, plan))
    {
      "templateId": template_id,
      "revision": revision,
      "schema": plan.schema_json(),
      "diagnostics": plan.diagnostics_json(),
    }
  },
  "generateDocxTemplate": (context, _session, input) => {
    let command : @proto.GenerateDocxTemplateRequest = @common.request(input)
    let plan = context.find_template(command.templateId)
    let images : Map[String, Bytes] = match command.images {
      Some(slot) =>
        @common.unpack_named_attachments(
          context.inputs.read(slot.slot, @common.MaxPackedTotalBytes),
        )
      None => Map([])
    }
    let (bytes, diagnostics) = plan.generate_options(
      command.data,
      images~,
      missing?=command.missing,
      timezone_offset_minutes=command.timezoneOffsetMinutes.unwrap_or(0),
      default_date=command.defaultDate.unwrap_or(""),
    )
    { "bytes": context.output.add(bytes), "diagnostics": diagnostics }
  },
  "executeBatchDocx": (context, session, input) => {
    let command : @proto.ExecuteBatchDocxRequest = @common.request(input)
    let dry_run = command.dryRun.unwrap_or(false)
    let revision = command.revision.value
    let attachments : Array[Bytes] = match command.attachments {
      Some(slot) =>
        @common.unpack_indexed_attachments(
          context.inputs.read(slot.slot, @common.MaxPackedTotalBytes),
        )
      None => []
    }
    let profile = command.profile.map(p => p.value).unwrap_or(Map([]))
    let options : Json = {
      "label": Json(command.label),
      "profile": @common.profile_to_json(profile),
      "trackingAuthor": command.trackingAuthor
      .map(Json::string)
      .unwrap_or(Json::null()),
      "trackingDate": command.trackingDate
      .map(Json::string)
      .unwrap_or(Json::null()),
    }
    let fingerprint = @common.candidate_fingerprint(
      command.commands,
      attachments,
      options,
    )
    if !dry_run && command.candidateId is Some(cid) {
      let cached = context.candidates.verify(cid, revision, fingerprint)
      let recheck = session.execute_batch(
        revision,
        command.label,
        command.commands,
        context.probe,
        profile,
        images=Some(context.images),
        attachments~,
        dry_run=true,
        tracking_author=command.trackingAuthor,
        tracking_date=command.trackingDate,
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
      context.candidates.remove(cid)
    }
    let result = session.execute_batch(
      revision,
      command.label,
      command.commands,
      context.probe,
      profile,
      images=Some(context.images),
      attachments~,
      dry_run~,
      tracking_author=command.trackingAuthor,
      tracking_date=command.trackingDate,
    )
    let out : Map[String, Json] = {
      "committed": Json(result.committed),
      "dryRun": Json(result.dryRun),
      "changed": Json(result.changed),
      "revision": Json(result.revision),
      "contentRevision": Json(result.contentRevision),
      "appliedSteps": Json(result.appliedSteps),
      "summary": result.summary,
      "state": result.state,
    }
    if dry_run {
      if result.error is None && result.candidateBytes is Some(cand_bytes) {
        out["candidateId"] = Json(
          context.candidates.store(
            revision,
            cand_bytes,
            result.summary,
            fingerprint,
            result.changed,
          ),
        )
      }
    } else if result.committed {
      context.candidates.clear()
      if result.changed {
        context.layout = None
      }
    }
    if result.error is Some(err) {
      out["error"] = ToJson::to_json(err)
    }
    Json::object(out)
  },
  "compareDocx": (context, session, input) => {
    let command : @proto.CompareDocxRequest = @common.request(input)
    let revision = command.revision.value
    guard session.current_revision() == revision else {
      @failure.reject(
        "stale-revision", "Document changed since requested revision",
      )
    }
    let budget = @archive.Budget::default()
    let right_bytes : Bytes = match (command.rightBytes, command.candidateId) {
      (Some(slot), None) =>
        context.inputs.read(
          slot.slot,
          @archive.fit_budget_i32(
            budget.file_bytes.min(budget.retained_bytes.to_int64()),
          ),
        )
      (None, Some(cid)) =>
        match context.candidates.get(cid) {
          Some(entry) => {
            guard entry.base_revision == revision else {
              @failure.reject(
                "stale-revision", "Document changed since preview; preview again",
              )
            }
            entry.bytes
          }
          None =>
            @failure.reject(
              "stale-candidate", "Preview candidate expired or does not exist; preview again",
            )
        }
      _ =>
        @failure.reject(
          "invalid-operation", "Provide exactly one of rightBytes or candidateId",
        )
    }
    let defaults = @model.DocxDiffBudget::default()
    let diff_budget : @model.DocxDiffBudget = {
      max_blocks: command.maxBlocks
      .map(v => v.value)
      .unwrap_or(defaults.max_blocks),
      max_gap_lcs: command.maxGapLcs
      .map(v => v.value)
      .unwrap_or(defaults.max_gap_lcs),
      max_diffs: command.maxDiffs
      .map(v => v.value)
      .unwrap_or(defaults.max_diffs),
    }
    let diff_id = "diff-" + context.next_diff_id.to_string()
    context.next_diff_id += 1
    let diff = session.compare_docx(
      right_bytes,
      budget,
      review_view=command.reviewView.unwrap_or("final"),
      diff_budget~,
      diff_id~,
    )
    while context.diffs.length() >= MaxDocxDiffs {
      context.diffs.remove(0).close()
    }
    context.diffs.push(diff)
    {
      "diffId": diff.diff_id,
      "total": diff.total,
      "truncated": diff.truncated,
      "unrefinedRanges": Json::array(diff.unrefined_ranges),
      "leftRevision": diff.left_revision,
      "rightRevision": diff.right_revision,
    }
  },
  "getDocxDiffPage": (context, session, input) => {
    let command : @proto.GetDocxDiffPageRequest = @common.request(input)
    let diff = context.find_diff(command.diffId)
    guard diff.left_revision == session.current_revision() else {
      @failure.reject(
        "stale-diff", "Document changed since diff was created; compare again",
      )
    }
    diff.page(command.offset.value, command.limit.value)
  },
  "docxDiffGeometry": (context, session, input) => {
    let command : @proto.DocxDiffGeometryRequest = @common.request(input)
    let revision = command.revision.value
    guard session.current_revision() == revision else {
      @failure.reject(
        "stale-revision", "Document changed since requested revision",
      )
    }
    guard command.layoutId.value == context.layout_id &&
      context.layout is Some(layout) &&
      layout.revision == revision else {
      @failure.reject(
        "stale-layout", "Diff geometry requires the current displayed layout",
      )
    }
    let diff = context.find_diff(command.diffId)
    guard diff.left_revision == revision else {
      @failure.reject(
        "stale-diff", "Document changed since diff was created; compare again",
      )
    }
    diff.diff_geometry(
      command.itemId,
      session,
      layout,
      context.probe,
      layout.profile,
    )
  },
  "closeDocxDiff": (context, _session, input) => {
    let command : @proto.CloseDocxDiffRequest = @common.request(input)
    if context.diffs.search_by(d => d.diff_id == command.diffId) is Some(index) {
      context.diffs.remove(index).close()
    }
    { "closed": true }
  },
}
