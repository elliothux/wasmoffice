///|
const MaxPdfBatchCommands : Int32 = 64

///|
const MaxPdfBatchLabelUnits : Int32 = 256

///|
const MaxPdfBatchAttachments : Int32 = 16

///|
#derive(ToJson, Debug)
pub(all) struct PdfBatchStepError {
  stepIndex : Int32
  operation : String
  code : String
  message : String
  part : String
  offset : Int32
}

///|
pub extend PdfBatchStepError with ToJson::{to_json}

///|
pub extend PdfBatchStepError with Debug::{to_repr}

///|
#derive(ToJson, Debug)
pub(all) struct PdfBatchResult {
  committed : Bool
  dryRun : Bool
  changed : Bool
  revision : Int32
  appliedSteps : Int32
  candidateBytes : Bytes?
  summary : Json
  state : Json
  error : PdfBatchStepError?
}

///|
pub extend PdfBatchResult with ToJson::{to_json}

///|
pub extend PdfBatchResult with Debug::{to_repr}

///|
fn is_batchable_pdf_operation(op : String) -> Bool {
  match op {
    "addPdfAnnotation"
    | "updatePdfAnnotation"
    | "deletePdfAnnotation"
    | "setPdfFieldValue"
    | "setPdfCheckbox"
    | "rotatePdfPages"
    | "reorderPdfPages"
    | "deletePdfPages" => true
    _ => false
  }
}

///|
fn batch_require_string(
  obj : Map[String, Json],
  key : String,
  part : String,
) -> String raise @failure.Failure {
  guard obj.get(key) is Some(String(value)) else {
    @failure.reject(
      "invalid-operation",
      "Expected string field '\{key}'",
      part="\{part}.\{key}",
    )
  }
  value
}

///|
fn batch_optional_string(
  obj : Map[String, Json],
  key : String,
  default : String,
  part : String,
) -> String raise @failure.Failure {
  match obj.get(key) {
    None | Some(Null) => default
    Some(String(value)) => value
    Some(_) =>
      @failure.reject(
        "invalid-operation",
        "Expected string field '\{key}'",
        part="\{part}.\{key}",
      )
  }
}

///|
fn batch_require_number(
  obj : Map[String, Json],
  key : String,
  part : String,
) -> Double raise @failure.Failure {
  guard obj.get(key) is Some(Number(value, ..)) &&
    !value.is_nan() &&
    !value.is_inf() else {
    @failure.reject(
      "invalid-operation",
      "Expected finite numeric field '\{key}'",
      part="\{part}.\{key}",
    )
  }
  value
}

///|
fn batch_optional_number(
  obj : Map[String, Json],
  key : String,
  default : Double,
  part : String,
) -> Double raise @failure.Failure {
  match obj.get(key) {
    None | Some(Null) => default
    Some(Number(value, ..)) if !value.is_nan() && !value.is_inf() => value
    Some(_) =>
      @failure.reject(
        "invalid-operation",
        "Expected finite numeric field '\{key}'",
        part="\{part}.\{key}",
      )
  }
}

///|
fn batch_require_int(
  obj : Map[String, Json],
  key : String,
  part : String,
) -> Int32 raise @failure.Failure {
  let num = batch_require_number(obj, key, part)
  guard num >= -2147483648.0 &&
    num <= 2147483647.0 &&
    num.to_int().to_double() == num else {
    @failure.reject(
      "invalid-operation",
      "Expected integer field '\{key}'",
      part="\{part}.\{key}",
    )
  }
  num.to_int()
}

///|
fn batch_optional_bool(
  obj : Map[String, Json],
  key : String,
  default : Bool,
  part : String,
) -> Bool raise @failure.Failure {
  match obj.get(key) {
    None | Some(Null) => default
    Some(True) => true
    Some(False) => false
    Some(_) =>
      @failure.reject(
        "invalid-operation",
        "Expected boolean field '\{key}'",
        part="\{part}.\{key}",
      )
  }
}

///|
fn batch_require_string_array(
  obj : Map[String, Json],
  key : String,
  part : String,
) -> Array[String] raise @failure.Failure {
  guard obj.get(key) is Some(Array(items)) else {
    @failure.reject(
      "invalid-operation",
      "Expected string array field '\{key}'",
      part="\{part}.\{key}",
    )
  }
  let result : Array[String] = []
  for item in items {
    guard item is String(value) else {
      @failure.reject(
        "invalid-operation",
        "Expected string item in '\{key}'",
        part="\{part}.\{key}",
      )
    }
    result.push(value)
  }
  result
}

///|
fn batch_parse_number_array(
  value : Json,
  part : String,
) -> Array[Double] raise @failure.Failure {
  guard value is Array(items) && items.length() <= AnnotationCoordinates else {
    @failure.reject("invalid-operation", "Expected bounded number array", part~)
  }
  let result : Array[Double] = []
  for item in items {
    guard item is Number(num, ..) && !num.is_nan() && !num.is_inf() else {
      @failure.reject(
        "invalid-operation",
        "Expected finite number in array",
        part~,
      )
    }
    result.push(num)
  }
  result
}

///|
fn batch_parse_placement(
  value : Json,
  part : String,
) -> PdfPlacement raise @failure.Failure {
  guard value is Object(obj) else {
    @failure.reject("invalid-operation", "Expected placement object", part~)
  }
  {
    x: batch_require_number(obj, "x", part),
    y: batch_require_number(obj, "y", part),
    width: batch_require_number(obj, "width", part),
    height: batch_require_number(obj, "height", part),
    rotation: batch_optional_number(obj, "rotation", 0.0, part),
  }
}

///|
fn resolve_pdf_batch_field(
  session : PdfSession,
  field_ref : String,
) -> FormField raise @failure.Failure {
  let (fields, by_id) = session.field_index()
  if by_id.get(field_ref) is Some(field) {
    return field
  }
  let matched = fields.filter(field => field.name == field_ref)
  guard matched.length() == 1 else {
    @failure.reject(
      "invalid-operation",
      if matched.is_empty() {
        "Unknown PDF field: \{field_ref}"
      } else {
        "Ambiguous PDF field name: \{field_ref}"
      },
    )
  }
  matched[0]
}

///|
fn apply_pdf_batch_add_annotation(
  candidate : PdfSession,
  obj : Map[String, Json],
  part : String,
) -> Unit raise @failure.Failure {
  let page = batch_require_string(obj, "page", part)
  let kind = batch_optional_string(obj, "kind", "Text", part)
  if kind == "Text" || kind == "Note" {
    let x = batch_require_number(obj, "x", part)
    let y = batch_require_number(obj, "y", part)
    let text = batch_require_string(obj, "text", part)
    ignore(candidate.add_note(candidate.revision, page, x, y, text))
    return
  }
  guard ["Square", "Circle", "Line", "Ink", "FreeText"].contains(kind) else {
    @failure.reject(
      "invalid-operation",
      "Unsupported PDF annotation kind in batch: \{kind}",
      part="\{part}.kind",
    )
  }
  guard obj.get("placement") is Some(placement_json) else {
    @failure.reject(
      "invalid-operation",
      "Drawing annotation requires 'placement'",
      part="\{part}.placement",
    )
  }
  let spec : PdfDrawingAnnotation = {
    kind,
    placement: batch_parse_placement(placement_json, "\{part}.placement"),
    points: match obj.get("points") {
      None | Some(Null) => []
      Some(value) => batch_parse_number_array(value, "\{part}.points")
    },
    color: batch_optional_string(obj, "color", "000000", part),
    opacity: batch_optional_number(obj, "opacity", 1.0, part),
    border: batch_optional_number(obj, "border", 1.0, part),
    author: batch_optional_string(obj, "author", "", part),
    text: batch_optional_string(obj, "text", "", part),
    arrow: batch_optional_bool(obj, "arrow", false, part),
  }
  let strokes : Array[Array[Double]] = match obj.get("strokes") {
    None | Some(Null) => []
    Some(Array(items)) => {
      guard items.length() <= InkStrokeCount else {
        @failure.reject(
          "limit-exceeded",
          "Ink stroke count exceeds budget",
          part="\{part}.strokes",
        )
      }
      items.map(item => batch_parse_number_array(item, "\{part}.strokes"))
    }
    Some(_) =>
      @failure.reject(
        "invalid-operation",
        "Expected strokes array",
        part="\{part}.strokes",
      )
  }
  let signature = batch_optional_bool(obj, "signature", false, part)
  let appearance : PdfAnnotationAppearance? = match obj.get("appearance") {
    None | Some(Null) => None
    Some(value) =>
      Some(
        @json.from_json(value) catch {
          _ =>
            @failure.reject(
              "invalid-operation",
              "Invalid PDF annotation appearance options",
              part="\{part}.appearance",
            )
        },
      )
  }
  ignore(
    candidate.add_drawing_annotation(
      candidate.revision,
      page,
      spec,
      strokes~,
      signature~,
      appearance?,
    ),
  )
}

///|
fn apply_pdf_batch_step(
  candidate : PdfSession,
  op : String,
  obj : Map[String, Json],
  part : String,
  probe : @layout.TextProbe,
  profile : Map[String, String],
) -> Unit raise @failure.Failure {
  match op {
    "addPdfAnnotation" => apply_pdf_batch_add_annotation(candidate, obj, part)
    "updatePdfAnnotation" => {
      let page = batch_require_string(obj, "page", part)
      let annotation = batch_require_string(obj, "annotation", part)
      let text = batch_require_string(obj, "text", part)
      ignore(
        candidate.change_annotation(
          candidate.revision,
          page,
          annotation,
          text,
          false,
        ),
      )
    }
    "deletePdfAnnotation" => {
      let page = batch_require_string(obj, "page", part)
      let annotation = batch_require_string(obj, "annotation", part)
      ignore(
        candidate.change_annotation(
          candidate.revision,
          page,
          annotation,
          "",
          true,
        ),
      )
    }
    "setPdfFieldValue" => {
      let field_ref = batch_require_string(obj, "field", part)
      guard obj.get("value") is Some(value) else {
        @failure.reject(
          "invalid-operation",
          "Expected field 'value'",
          part="\{part}.value",
        )
      }
      apply_pdf_field_value(
        candidate,
        resolve_pdf_batch_field(candidate, field_ref),
        value,
        probe,
        profile,
      )
    }
    "setPdfCheckbox" => {
      let field_ref = batch_require_string(obj, "field", part)
      let checked = match obj.get("checked") {
        Some(True) => true
        Some(False) => false
        Some(_) =>
          @failure.reject(
            "invalid-operation",
            "Checkbox 'checked' must be a boolean",
            part="\{part}.checked",
          )
        None =>
          match obj.get("value") {
            Some(True) => true
            Some(False) => false
            _ =>
              @failure.reject(
                "invalid-operation",
                "Expected boolean field 'checked' or 'value'",
                part="\{part}.checked",
              )
          }
      }
      let field = resolve_pdf_batch_field(candidate, field_ref)
      guard field.kind == "checkbox" else {
        @failure.reject(
          "invalid-operation",
          "PDF field '\{field.name}' is not a checkbox",
          part="\{part}.field",
        )
      }
      apply_pdf_field_value(
        candidate,
        field,
        Json::boolean(checked),
        probe,
        profile,
      )
    }
    "rotatePdfPages" => {
      let pages = batch_require_string_array(obj, "pages", part)
      let degrees = batch_require_int(obj, "degrees", part)
      ignore(candidate.rotate_pages(candidate.revision, pages, degrees))
    }
    "reorderPdfPages" =>
      ignore(
        candidate.reorder(
          candidate.revision,
          batch_require_string_array(obj, "pages", part),
        ),
      )
    "deletePdfPages" =>
      ignore(
        candidate.delete_pages(
          candidate.revision,
          batch_require_string_array(obj, "pages", part),
        ),
      )
    _ =>
      @failure.reject(
        "forbidden-operation",
        "PDF batch operation is not allowed: \{op}",
        part="\{part}.operation",
      )
  }
}

///|
fn build_batch_summary(
  label : String,
  command_count : Int32,
  applied_steps : Int32,
  changed : Bool,
  changed_objects : Int32,
  operations : Array[Json],
  failed_step~ : Int32 = -1,
) -> Json {
  let map : Map[String, Json] = Map([])
  map["label"] = Json::string(label)
  map["commandCount"] = Json::number(command_count.to_double())
  map["appliedSteps"] = Json::number(applied_steps.to_double())
  map["changed"] = Json::boolean(changed)
  map["changedObjects"] = Json::number(changed_objects.to_double())
  map["operations"] = Json::array(operations)
  if failed_step >= 0 {
    map["failedStep"] = Json::number(failed_step.to_double())
  }
  Json::object(map)
}

///|
fn fold_candidate_batch_diff(
  live : PdfSession,
  candidate : PdfSession,
) -> (Array[ObjectChange], @syntax.PdfObject, @syntax.PdfObject, Int64, Bool) raise @failure.Failure {
  let before_trailer = live.document.trailer_dict().deep_copy()
  let mut trailer_changed = false
  let mut after_trailer = before_trailer
  let touched_order : Array[Int32] = []
  let touched_set : Set[Int32] = Set([])
  let generations : Map[Int32, Int32] = Map([])
  let after_objects : Map[Int32, @syntax.PdfObject] = Map([])
  let mut overlay_only = true
  for entry in candidate.undo {
    if !entry.overlay_only {
      overlay_only = false
    }
    if entry.afterTrailer != entry.beforeTrailer {
      trailer_changed = true
      after_trailer = entry.afterTrailer.deep_copy()
    }
    for change in entry.changes {
      if !touched_set.contains(change.number) {
        touched_set.insert(change.number)
        touched_order.push(change.number)
      }
      generations[change.number] = change.generation
      after_objects[change.number] = change.after.deep_copy()
    }
  }
  if !trailer_changed {
    after_trailer = before_trailer
  }
  let changes : Array[ObjectChange] = []
  let mut size : Int64 = 0L
  for number in touched_order {
    let before = if live.generations.contains(number) {
      Some(live.edit_original(number).deep_copy())
    } else {
      None
    }
    let after = after_objects[number]
    if before is Some(original) && original == after {
      continue
    }
    size += object_size(after, 0, 8388608L - size)
    if before is Some(original) {
      size += object_size(original, 0, 8388608L - size)
    }
    changes.push({
      number,
      generation: live.generations
      .get(number)
      .unwrap_or(generations.get(number).unwrap_or(0)),
      before,
      after,
    })
  }
  (changes, before_trailer, after_trailer, size, overlay_only)
}

///|
/// Clone an isolated writable candidate `PdfSession` preserving budget and revision.
pub fn PdfSession::clone_candidate(
  self : PdfSession,
) -> PdfSession raise @failure.Failure {
  self.check(self.revision)
  guard self.ranged is None else {
    @failure.reject(
      "protected-content", "Range-backed PDF cannot be cloned for batch editing",
    )
  }
  guard self.readOnlyReason.is_empty() else {
    @failure.reject("protected-content", self.readOnlyReason)
  }
  let candidate = PdfSession::open(self.save(self.revision), self.budget)
  guard candidate.readOnlyReason.is_empty() else {
    let reason = candidate.readOnlyReason
    candidate.close()
    @failure.reject("protected-content", reason)
  }
  candidate.revision = self.revision
  if candidate.pages.any(page => page.id == self.current) {
    candidate.current = self.current
  }
  if candidate.nextObject < self.nextObject {
    candidate.nextObject = self.nextObject
  }
  candidate
}

///|
fn PdfSession::batch_error_result(
  self : PdfSession,
  dry_run : Bool,
  label : String,
  command_count : Int32,
  step_index : Int32,
  operation : String,
  code : String,
  message : String,
  part : String,
  offset : Int32,
) -> PdfBatchResult raise @failure.Failure {
  {
    committed: false,
    dryRun: dry_run,
    changed: false,
    revision: self.revision,
    appliedSteps: 0,
    candidateBytes: None,
    summary: build_batch_summary(
      label,
      command_count,
      0,
      false,
      0,
      [],
      failed_step=step_index,
    ),
    state: self.query(),
    error: Some({
      stepIndex: step_index,
      operation,
      code,
      message,
      part,
      offset,
    }),
  }
}

///|
/// Execute an atomic batch of allowlisted PDF edits as a single revision and undo entry.
pub fn PdfSession::execute_batch(
  self : PdfSession,
  revision : Int32,
  label : String,
  commands : Array[Json],
  attachments~ : Array[Bytes] = [],
  dry_run~ : Bool = false,
) -> PdfBatchResult raise @failure.Failure {
  self.check(revision)
  guard !commands.is_empty() && commands.length() <= MaxPdfBatchCommands else {
    @failure.reject(
      "invalid-batch",
      "PDF batch requires between 1 and \{MaxPdfBatchCommands} commands",
      part="commands",
      offset=0,
    )
  }
  guard label.length() <= MaxPdfBatchLabelUnits else {
    @failure.reject(
      "invalid-batch",
      "PDF batch label exceeds \{MaxPdfBatchLabelUnits} UTF-16 units",
      part="label",
      offset=0,
    )
  }
  guard attachments.length() <= MaxPdfBatchAttachments else {
    @failure.reject(
      "limit-exceeded",
      "PDF batch attachment count exceeds \{MaxPdfBatchAttachments}",
      part="attachments",
      offset=0,
    )
  }
  let mut attachment_bytes : Int64 = 0L
  for chunk in attachments {
    attachment_bytes += chunk.length().to_int64()
    guard attachment_bytes <= self.budget.fileBytes.to_int64() else {
      @failure.reject(
        "limit-exceeded",
        "PDF batch attachments exceed fileBytes budget",
        part="attachments",
        offset=0,
      )
    }
  }
  let parsed_steps : Array[(String, Map[String, Json])] = []
  let ops_summary : Array[Json] = []
  for idx, command in commands {
    let part = "commands[\{idx}]"
    guard command is Object(obj) else {
      return self.batch_error_result(
        dry_run,
        label,
        commands.length(),
        idx,
        "",
        "invalid-operation",
        "Each PDF batch command must be a JSON object",
        part,
        idx,
      )
    }
    guard obj.get("operation") is Some(String(op)) && !op.is_empty() else {
      return self.batch_error_result(
        dry_run,
        label,
        commands.length(),
        idx,
        "",
        "invalid-operation",
        "Each PDF batch command requires a non-empty 'operation' string",
        "\{part}.operation",
        idx,
      )
    }
    guard is_batchable_pdf_operation(op) else {
      return self.batch_error_result(
        dry_run,
        label,
        commands.length(),
        idx,
        op,
        "forbidden-operation",
        "PDF batch operation is not allowed: \{op}",
        "\{part}.operation",
        idx,
      )
    }
    parsed_steps.push((op, obj))
    ops_summary.push(Json::string(op))
  }
  let candidate = self.clone_candidate()
  defer candidate.close()
  let probe = @layout.TextProbe::new()
  defer probe.close()
  let profile : Map[String, String] = Map([])
  for idx, step in parsed_steps {
    let (op, obj) = step
    let part = "commands[\{idx}]"
    apply_pdf_batch_step(candidate, op, obj, part, probe, profile) catch {
      @failure.Failure(code~, message~, part=err_part, offset=err_offset) =>
        return self.batch_error_result(
          dry_run,
          label,
          commands.length(),
          idx,
          op,
          code,
          message,
          if err_part.is_empty() {
            part
          } else {
            err_part
          },
          if err_offset < 0 {
            idx
          } else {
            err_offset
          },
        )
    }
  }
  let (changes, before_trailer, after_trailer, size, overlay_only) = pdf_bound(
    self.budget,
    () => fold_candidate_batch_diff(self, candidate),
  )
  let changed = !changes.is_empty() || after_trailer != before_trailer
  let summary = build_batch_summary(
    label,
    commands.length(),
    commands.length(),
    changed,
    changes.length(),
    ops_summary,
  )
  if dry_run {
    let candidate_bytes = if changed {
      Some(candidate.save(candidate.revision))
    } else {
      None
    }
    return {
      committed: false,
      dryRun: true,
      changed,
      revision: self.revision,
      appliedSteps: commands.length(),
      candidateBytes: candidate_bytes,
      summary,
      state: self.query(),
      error: None,
    }
  }
  if !changed {
    return {
      committed: true,
      dryRun: false,
      changed: false,
      revision: self.revision,
      appliedSteps: commands.length(),
      candidateBytes: None,
      summary,
      state: self.query(),
      error: None,
    }
  }
  let result = pdf_bound(self.budget, () => {
    let changed_numbers : Set[Int32] = Set([])
    for change in changes {
      changed_numbers.insert(change.number)
    }
    let exists = number => {
      self.generations.contains(number) || changed_numbers.contains(number)
    }
    let view = self.edit_view()
    apply_object_patch(view, changes, after_trailer, true)
    errdefer apply_object_patch(view, changes, before_trailer, false)
    for change in changes {
      validate_value(exists, change.after, 0)
    }
    validate_value(exists, after_trailer, 0)
    let (pages, page_dependencies) = self.candidate_pages(
      view, changes, overlay_only,
    )
    let after_page = if pages.any(page => page.id == candidate.current) {
      candidate.current
    } else {
      pages[0].id
    }
    let preview : PdfSession = {
      ..self,
      document: view,
      pages,
      revision: self.revision + 1,
      current: after_page,
      stateId: self.nextState,
      display: None,
      overlayIndex: self.candidate_overlay_index(pages, changes),
    }
    let state = preview.query()
    guard state is Object(fields) else {
      @failure.reject("invalid-pdf", "Invalid PDF batch candidate state")
    }
    self.apply_edit(changes, after_trailer, true)
    for change in changes {
      self.generations[change.number] = change.generation
    }
    for entry in self.redo {
      self.historyBytes -= entry.bytes
    }
    self.redo.clear()
    while self.undo.length() >= 100 ||
          self.historyBytes + size.to_int() > 8388608 {
      self.historyBytes -= self.undo.remove(0).bytes
    }
    self.undo.push({
      beforeTrailer: before_trailer,
      afterTrailer: after_trailer,
      changes,
      bytes: size.to_int(),
      beforePage: self.current,
      afterPage: after_page,
      beforeSelection: self.selection,
      beforeState: self.stateId,
      afterState: self.nextState,
      overlay_only,
    })
    self.historyBytes += size.to_int()
    self.stateId = self.nextState
    self.nextState += 1
    if candidate.nextObject > self.nextObject {
      self.nextObject = candidate.nextObject
    }
    self.pages = pages
    self.page_dependencies = page_dependencies
    self.overlayIndex = preview.overlayIndex
    self.current = after_page
    self.selection = (0, 0)
    self.revision += 1
    self.invalidate_after_edit(changes, overlay_only)
    fields["canUndo"] = Json::boolean(true)
    fields["canRedo"] = Json::boolean(false)
    fields["historyBytes"] = Json::number(self.historyBytes.to_double())
    state
  })
  {
    committed: true,
    dryRun: false,
    changed: true,
    revision: self.revision,
    appliedSteps: commands.length(),
    candidateBytes: None,
    summary,
    state: result,
    error: None,
  }
}
