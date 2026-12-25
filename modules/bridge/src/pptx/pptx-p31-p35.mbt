///|
const MaxCachedTemplates : Int32 = 8

///|
const MaxCachedDiffs : Int32 = 4

///|
fn Context::store_template(
  self : Context,
  plan : @model.PptxTemplatePlan,
) -> String {
  let id = "tpl-" + self.next_template_id.to_string()
  self.next_template_id += 1
  if self.template_order.length() >= MaxCachedTemplates {
    let oldest = self.template_order.remove(0)
    self.templates.remove(oldest)
  }
  self.template_order.push(id)
  self.templates[id] = plan
  id
}

///|
fn Context::store_diff(self : Context, diff : @model.PptxDiffSession) -> String {
  let id = "diff-" + self.next_diff_id.to_string()
  self.next_diff_id += 1
  if self.diff_order.length() >= MaxCachedDiffs {
    let oldest = self.diff_order.remove(0)
    self.diffs.remove(oldest)
  }
  self.diff_order.push(id)
  self.diffs[id] = diff
  id
}

///|
fn Context::remove_diff(self : Context, id : String) -> Unit {
  self.diffs.remove(id)
  if self.diff_order.search_by(entry => entry == id) is Some(index) {
    ignore(self.diff_order.remove(index))
  }
}

///|
let p31_p35_handlers : Map[
  String,
  (Context, @model.Session, Json) -> Json raise @failure.Failure,
] = {
  "pptxPinnedImages": (_context, session, _input) => {
    let result : @proto.PptxPinnedImagesResult = {
      keys: session.pinned_image_keys(),
    }
    ToJson::to_json(result)
  },
  "pptxPageGeometryIndex": (_context, session, input) => {
    let command : @proto.PptxPageGeometryIndexRequest = @common.request(input)
    let index = session.page_geometry_index(
      command.revision.value,
      slide=command.slide,
      page=command.page.map(v => v.value),
    )
    ToJson::to_json(index)
  },
  "compilePptxTemplate": (context, session, input) => {
    let command : @proto.CompilePptxTemplateRequest = @common.request(input)
    let rev = command.revision.value
    guard rev == session.current_revision() else {
      @failure.reject("revision-conflict", "Presentation revision changed")
    }
    let limits = command.limits
    let plan = session.compile_template_options(
      missing?=command.missing,
      max_depth?=limits.bind(l => l.maxDepth.map(v => v.value)),
      max_expanded_units?=limits.bind(l => l.maxExpandedUnits.map(v => v.value)),
      max_decoded_image_bytes?=limits.bind(l => {
        l.maxDecodedImageBytes.map(v => v.value)
      }),
      max_output_bytes?=limits.bind(l => l.maxOutputBytes.map(v => v.value)),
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
  "generatePptxTemplate": (context, _session, input) => {
    let command : @proto.GeneratePptxTemplateRequest = @common.request(input)
    guard context.templates.get(command.templateId) is Some(plan) else {
      @failure.reject(
        "stale-template", "Compiled template expired or does not exist",
      )
    }
    let images = match command.images {
      Some(slot) =>
        @common.unpack_named_attachments(
          context.inputs.read(slot.slot, @common.MaxPackedTotalBytes),
        )
      None => Map([])
    }
    let budget = command.budget.map(b => @common.archive_budget_value(b))
    let (bytes, diagnostics) = plan.generate_json(
      command.data,
      images~,
      budget?,
      missing?=command.missing,
      timezone_offset_minutes=command.timezoneOffsetMinutes.unwrap_or(0),
      default_date=command.defaultDate.unwrap_or(""),
    )
    let slot = context.output.add(bytes)
    { "bytes": Json(slot), "diagnostics": diagnostics }
  },
  "executeBatchPptx": (context, session, input) => {
    let command : @proto.ExecuteBatchPptxRequest = @common.request(input)
    let rev = command.revision.value
    let dry_run = command.dryRun.unwrap_or(false)
    if dry_run && command.candidateId is Some(_) {
      @failure.reject(
        "invalid-operation", "Cannot combine dryRun with candidateId",
      )
    }
    let attachments = match command.attachments {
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
    }
    let fingerprint = @common.candidate_fingerprint(
      command.commands,
      attachments,
      options,
    )
    if !dry_run && command.candidateId is Some(cid) {
      guard rev == session.current_revision() else {
        @failure.reject("revision-conflict", "Presentation revision changed")
      }
      let cached = context.candidates.verify(cid, rev, fingerprint)
      let recheck = session.execute_batch(
        rev,
        command.label,
        command.commands,
        probe=Some(context.probe),
        profile~,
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
      context.candidates.remove(cid)
    }
    let res = session.execute_batch(
      rev,
      command.label,
      command.commands,
      probe=Some(context.probe),
      profile~,
      attachments~,
      dry_run~,
    )
    let out : Map[String, Json] = {
      "committed": Json(res.committed),
      "dryRun": Json(res.dryRun),
      "changed": Json(res.changed),
      "revision": Json(res.revision),
      "contentRevision": Json(res.contentRevision),
      "appliedSteps": Json(res.appliedSteps),
      "summary": res.summary,
      "state": res.state,
    }
    if dry_run {
      if res.candidateBytes is Some(bytes) {
        let cid = context.candidates.store(
          rev,
          bytes,
          res.summary,
          fingerprint,
          res.changed,
        )
        out["candidateId"] = Json(cid)
      }
    } else if res.committed && res.error is None && res.changed {
      context.candidates.clear()
    }
    if res.error is Some(err) {
      out["error"] = ToJson::to_json(err)
    }
    Json::object(out)
  },
  "comparePptx": (context, session, input) => {
    let command : @proto.ComparePptxRequest = @common.request(input)
    let rev = command.revision.value
    guard rev == session.current_revision() else {
      @failure.reject("revision-conflict", "Presentation revision changed")
    }
    let budget = @sdk_common.default_pptx_archive_budget()
    let right_bytes = match (command.rightBytes, command.candidateId) {
      (Some(_), Some(_)) | (None, None) =>
        @failure.reject(
          "invalid-operation", "Specify exactly one of rightBytes or candidateId",
        )
      (Some(slot), None) =>
        context.inputs.read(
          slot.slot,
          @archive.fit_budget_i32(
            budget.file_bytes.min(budget.retained_bytes.to_int64()),
          ),
        )
      (None, Some(cid)) => {
        guard context.candidates.get(cid) is Some(cached) else {
          @failure.reject(
            "stale-candidate", "Preview candidate expired or does not exist; preview again",
          )
        }
        guard cached.base_revision == rev else {
          @failure.reject(
            "stale-revision", "Document changed since preview; preview again",
          )
        }
        cached.bytes
      }
    }
    let diff_budget = @model.PptxDiffBudget::new(
      max_objects=command.maxObjects.map(v => v.value).unwrap_or(5000),
      max_diffs=command.maxDiffs.map(v => v.value).unwrap_or(2000),
    )
    let diff = session.compare_pptx(
      right_bytes,
      budget,
      diff_budget~,
      same_origin=command.sameOrigin.unwrap_or(true),
    )
    let diff_id = context.store_diff(diff)
    let result : @proto.ComparePptxResult = {
      diffId: diff_id,
      total: diff.total(),
      truncated: diff.is_truncated(),
      unrefinedRanges: diff.unrefined_ranges(),
      leftRevision: diff.left_revision(),
      rightRevision: diff.right_revision(),
    }
    ToJson::to_json(result)
  },
  "getPptxDiffPage": (context, _session, input) => {
    let command : @proto.GetPptxDiffPageRequest = @common.request(input)
    guard context.diffs.get(command.diffId) is Some(diff) else {
      @failure.reject("stale-diff", "Diff session expired or does not exist")
    }
    let page = diff.page(
      command.offset.value,
      command.limit.value,
      diff_id=command.diffId,
    )
    ToJson::to_json(page)
  },
  "closePptxDiff": (context, _session, input) => {
    let command : @proto.ClosePptxDiffRequest = @common.request(input)
    context.remove_diff(command.diffId)
    let result : @proto.ClosePptxDiffResult = { closed: true, }
    ToJson::to_json(result)
  },
}
