///|
const MaxXlsxBatchCommands : Int32 = 64

///|
const MaxXlsxBatchLabelUnits : Int32 = 256

///|
const MaxXlsxBatchSummaryCells : Int32 = 64

///|
const MaxXlsxBatchHistoryPayloadBytes : Int64 = 4194304L

///|
#derive(ToJson, Debug)
pub(all) struct XlsxBatchStepError {
  stepIndex : Int32
  operation : String
  code : String
  message : String
  part : String
  offset : Int32
}

///|
pub extend XlsxBatchStepError with ToJson::{to_json}

///|
pub extend XlsxBatchStepError with Debug::{to_repr}

///|
#derive(ToJson, Debug)
pub(all) struct XlsxBatchResult {
  committed : Bool
  dryRun : Bool
  changed : Bool
  revision : Int32
  contentRevision : Int32
  appliedSteps : Int32
  candidateBytes : Bytes?
  summary : Json
  state : Json
  error : XlsxBatchStepError?
}

///|
pub extend XlsxBatchResult with ToJson::{to_json}

///|
pub extend XlsxBatchResult with Debug::{to_repr}

///|
fn xlsx_batch_format_date_opt(date : (Int32, Int32, Int32)?) -> String? {
  date.map(d => {
    let y = d.0.to_string().pad_start(4, '0')
    let m = d.1.to_string().pad_start(2, '0')
    let day = d.2.to_string().pad_start(2, '0')
    "\{y}-\{m}-\{day}"
  })
}

///|
fn xlsx_batch_clone_sheet(sheet : Sheet) -> Sheet {
  let cell_columns : Map[Int32, Array[Int32]] = Map([])
  for row, cols in sheet.cell_columns {
    cell_columns[row] = cols.copy()
  }
  {
    ..sheet,
    cell_columns,
    rows: sheet.rows.copy(),
    merges: sheet.merges.copy(),
    row_styles: sheet.row_styles.copy(),
    column_styles: sheet.column_styles.copy(),
  }
}

///|
/// Creates a fully isolated Session snapshot preserving revision, contentRevision, and selection.
pub fn Session::clone_candidate(
  self : Session,
) -> Session raise @failure.Failure {
  self.check()
  let bytes = self.save()
  let budget : @archive.Budget = {
    ..self.budget,
    file_bytes: self.budget.output_bytes,
    retained_bytes: @archive.fit_budget_i32(self.budget.output_bytes),
  }
  let candidate = Session::open(
    bytes,
    budget,
    date=xlsx_batch_format_date_opt(self.calendar_date),
  )
  candidate.calendar_time = self.calendar_time
  candidate.font_context = self.font_context
  candidate.external_bindings = self.external_bindings.copy()
  candidate.drawing_selection = self.drawing_selection
  candidate.revision = self.revision
  candidate.content_revision = self.content_revision
  if candidate.sheets.iter().any(s => s.id == self.selection.0) {
    candidate.restore_selection({
      active: self.selection,
      prior_areas: self.prior_areas.copy(),
      prior_endpoints: self.prior_endpoints.copy(),
      anchor: self.anchor,
      focus: self.focus,
    })
  }
  candidate
}

///|
// Internal fork sharing immutable opc and XML Documents so compound History edits stay valid on live self.
fn Session::fork_batch_candidate(
  self : Session,
  font_context : (@layout.TextProbe, Map[String, String])?,
) -> Session raise @failure.Failure {
  self.finish_row_blocks()
  let measured_rows : Map[String, MeasuredRows] = Map([])
  for k, v in self.measured_rows {
    measured_rows[k] = v
  }
  let protection_cache : Map[String, (Int32, Bool, Bool, String?)] = Map([])
  for k, v in self.protection_cache {
    protection_cache[k] = v
  }
  let protection_scans : Map[String, ProtectionScanState] = Map([])
  for k, v in self.protection_scans {
    protection_scans[k] = v
  }
  let slicer_scrolls : Map[(String, String), Int32] = Map([])
  for k, v in self.slicer_scrolls {
    slicer_scrolls[k] = v
  }
  let materialized_sparse_sheets : Set[String] = Set([])
  for k in self.materialized_sparse_sheets {
    materialized_sparse_sheets.insert(k)
  }
  {
    opc: self.opc,
    main: self.main,
    workbook: self.workbook,
    parts: self.parts.copy(),
    media: self.media.copy(),
    removed: self.removed.copy(),
    next_sheet: self.next_sheet,
    budget: self.budget,
    strings: self.strings.copy(),
    strings_part: self.strings_part,
    original_font_count: self.original_font_count,
    styles: self.styles.copy(),
    theme: self.theme.copy(),
    normal_font: self.normal_font,
    normal_size: self.normal_size,
    font_context: if font_context is Some(_) {
      font_context
    } else {
      self.font_context
    },
    date1904: self.date1904,
    random: None,
    calendar_date: self.calendar_date,
    calendar_time: self.calendar_time,
    sheets: self.sheets.map(xlsx_batch_clone_sheet),
    selection: self.selection,
    prior_areas: self.prior_areas.copy(),
    prior_endpoints: self.prior_endpoints.copy(),
    drawing_selection: self.drawing_selection,
    slicer_scrolls,
    anchor: self.anchor,
    focus: self.focus,
    grid: None,
    grid_id: self.grid_id,
    revision: self.revision,
    content_revision: self.content_revision,
    read_cache: None,
    measured_rows,
    history: [],
    redo: [],
    history_bytes: 0,
    capture_batch_history: true,
    read_only: self.read_only,
    calculation: self.calculation,
    chart_bindings: None,
    closed: false,
    diagnostics: self.diagnostics.copy(),
    external_links: self.external_links.copy(),
    external_bindings: self.external_bindings.copy(),
    dynamic_metadata: self.dynamic_metadata,
    materialized_sparse_sheets,
    row_blocks: None,
    materialize: None,
    xml_load: None,
    save_compare_cache: (-1, Map([])),
    protection_cache,
    protection_scans,
    udf: self.udf.clone_for_candidate(),
  }
}

///|
fn xlsx_batch_net_changed(before : Session, after : Session) -> Bool {
  if before.workbook.source() != after.workbook.source() ||
    before.sheets.length() != after.sheets.length() ||
    before.parts.length() != after.parts.length() ||
    before.media.length() != after.media.length() {
    return true
  }
  for i, sheet in before.sheets {
    let next = after.sheets[i]
    if sheet.id != next.id ||
      sheet.name != next.name ||
      sheet.state != next.state ||
      sheet.document.source() != next.document.source() {
      return true
    }
  }
  for name, doc in before.parts {
    if after.parts.get(name).map(d => d.source()) != Some(doc.source()) {
      return true
    }
  }
  for name, bytes in before.media {
    if after.media.get(name) != Some(bytes) {
      return true
    }
  }
  let b_rem = before.removed.copy()
  let a_rem = after.removed.copy()
  b_rem.sort()
  a_rem.sort()
  b_rem != a_rem
}

///|
fn xlsx_batch_build_summary(
  label : String,
  total_steps : Int32,
  applied_steps : Int32,
  changed : Bool,
  before : Session,
  after : Session,
) -> Json {
  let cell_items : Array[Json] = []
  let mut changed_cells = 0
  let mut truncated = false
  for i, b_sheet in before.sheets {
    if i >= after.sheets.length() {
      break
    }
    let a_sheet = after.sheets[i]
    if b_sheet.id != a_sheet.id || b_sheet.is_chart() || a_sheet.is_chart() {
      continue
    }
    let keys : Set[String] = Set([])
    for key in b_sheet.cells.keys() {
      keys.insert(key)
    }
    for key in a_sheet.cells.keys() {
      keys.insert(key)
    }
    let sorted = keys.to_array()
    sorted.sort()
    for key in sorted {
      let bc = b_sheet.cells.get(key)
      let ac = a_sheet.cells.get(key)
      let bv = bc.map(c => c.value).unwrap_or(Blank)
      let av = ac.map(c => c.value).unwrap_or(Blank)
      let bf = bc.bind(c => c.formula)
      let af = ac.bind(c => c.formula)
      let formula_changed = bf != af
      if bv != av ||
        formula_changed ||
        bc.map(c => c.style).unwrap_or(0) != ac.map(c => c.style).unwrap_or(0) {
        changed_cells += 1
        if cell_items.length() < MaxXlsxBatchSummaryCells {
          let entry : Map[String, Json] = Map([
            ("sheetId", Json(a_sheet.id)),
            ("address", Json(key)),
            ("before", bv.to_json()),
            ("after", av.to_json()),
          ])
          if formula_changed {
            entry["beforeFormula"] = match bf {
              Some(f) => Json(if f.has_prefix("=") { f } else { "=" + f })
              None => Json::null()
            }
            entry["afterFormula"] = match af {
              Some(f) => Json(if f.has_prefix("=") { f } else { "=" + f })
              None => Json::null()
            }
          }
          cell_items.push(Json::object(entry))
        } else {
          truncated = true
        }
      }
    }
  }
  {
    "label": label,
    "totalSteps": total_steps,
    "appliedSteps": applied_steps,
    "changed": changed,
    "changedCells": changed_cells,
    "truncated": truncated,
    "cells": Json::array(cell_items),
  }
}

///|
fn xlsx_batch_error_result(
  session : Session,
  dry_run : Bool,
  label : String,
  total_steps : Int32,
  step_index : Int32,
  operation : String,
  code : String,
  message : String,
  part : String,
  offset : Int32,
) -> XlsxBatchResult raise @failure.Failure {
  {
    committed: false,
    dryRun: dry_run,
    changed: false,
    revision: session.revision,
    contentRevision: session.content_revision,
    appliedSteps: step_index,
    candidateBytes: None,
    summary: {
      "label": label,
      "totalSteps": total_steps,
      "appliedSteps": step_index,
      "changed": false,
      "changedCells": 0,
      "truncated": false,
      "cells": Json::array([]),
    },
    state: session.query(),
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
fn xlsx_batch_entry_bytes(entry : History) -> (Int64, Int64) {
  let payload = entry.edits
    .iter()
    .fold(init=0L, (s, e) => s + e.1.payload_bytes()) +
    entry.created_parts
    .values()
    .fold(init=0L, (s, d) => s + d.source().length().to_int64() * 2L) +
    entry.removed
    .values()
    .fold(init=0L, (s, d) => s + d.source().length().to_int64() * 2L)
  let media = entry.added_media
    .values()
    .fold(init=0L, (s, b) => s + b.length().to_int64())
  (payload, media)
}

///|
fn xlsx_batch_merge_history(
  before : Session,
  candidate : Session,
  before_selection : SelectionSnapshot,
  after_selection : SelectionSnapshot,
) -> History raise @failure.Failure {
  let edits : Array[(String, @xml.Edit)] = []
  let created_parts : Map[String, @xml.Document] = Map([])
  let removed : Map[String, @xml.Document] = Map([])
  let added_media : Map[String, Bytes] = Map([])
  for step in candidate.history {
    guard step.sparse_deltas.is_empty() &&
      step.created is None &&
      step.deleted is None else {
      @failure.reject(
        "invalid-operation", "Unsupported non-compoundable history entry inside batch",
      )
    }
    edits.append(step.edits)
    for name, doc in step.created_parts {
      guard !created_parts.contains(name) && !removed.contains(name) else {
        @failure.reject(
          "invalid-operation",
          "Part '\{name}' cannot be created multiple times in one batch",
        )
      }
      created_parts[name] = doc
    }
    for name, doc in step.removed {
      guard !removed.contains(name) else {
        @failure.reject(
          "invalid-operation",
          "Part '\{name}' cannot be removed multiple times in one batch",
        )
      }
      removed[name] = doc
    }
    for name, bytes in step.added_media {
      guard !added_media.contains(name) else {
        @failure.reject(
          "invalid-operation",
          "Media '\{name}' cannot be added multiple times in one batch",
        )
      }
      added_media[name] = bytes
    }
  }
  let before_volatile = before.calculation
    .map(c => c.volatile_values(before.sheets))
    .unwrap_or(Map([]))
  let after_volatile = candidate.calculation
    .map(c => c.volatile_values(candidate.sheets))
    .unwrap_or(Map([]))
  let payload = edits.iter().fold(init=0L, (s, e) => s + e.1.payload_bytes()) +
    created_parts
    .values()
    .fold(init=0L, (s, d) => s + d.source().length().to_int64() * 2L) +
    removed
    .values()
    .fold(init=0L, (s, d) => s + d.source().length().to_int64() * 2L) +
    volatile_history_bytes(before_volatile) +
    volatile_history_bytes(after_volatile) +
    before_selection.history_bytes() +
    after_selection.history_bytes()
  guard payload <= MaxXlsxBatchHistoryPayloadBytes else {
    @failure.reject(
      "limit-exceeded", "Batch edit exceeds history payload budget",
    )
  }
  let media_bytes = added_media
    .values()
    .fold(init=0L, (s, b) => s + b.length().to_int64())
  let retained = payload + media_bytes
  guard retained <= MaxXlsxBatchHistoryPayloadBytes + ImageInputBytes.to_int64() else {
    @failure.reject("limit-exceeded", "Batch edit exceeds media history budget")
  }
  {
    before_content_revision: before.content_revision,
    after_content_revision: before.revision + 1,
    view_only: false,
    before_volatile,
    after_volatile,
    before_external: before.external_bindings,
    after_external: candidate.external_bindings,
    edits,
    created: None,
    created_parts,
    deleted: None,
    removed,
    removed_media: Map([]),
    before_removed: before.removed.copy(),
    after_removed: candidate.removed.copy(),
    added_media,
    bytes: retained.to_int(),
    before: before_selection,
    after: after_selection,
    before_picture: before.drawing_selection,
    after_picture: candidate.drawing_selection,
    sparse_deltas: [],
    sparse_cache_deltas: [],
    before_dimension: None,
    after_dimension: None,
    materialized_edits: None,
  }
}

///|
/// Atomically runs an allowlisted sequence of XLSX edit commands against an isolated candidate session.
pub fn Session::execute_batch(
  self : Session,
  revision : Int32,
  label : String,
  commands : Array[Json],
  font_context~ : (@layout.TextProbe, Map[String, String])? = None,
  attachments~ : Array[Bytes] = [],
  dry_run~ : Bool = false,
) -> XlsxBatchResult raise @failure.Failure {
  ignore(attachments)
  self.check_revision(revision)
  guard !commands.is_empty() && commands.length() <= MaxXlsxBatchCommands else {
    @failure.reject(
      "invalid-operation",
      "XLSX batch requires between 1 and \{MaxXlsxBatchCommands} commands",
      part="commands",
      offset=0,
    )
  }
  guard label.length() <= MaxXlsxBatchLabelUnits else {
    @failure.reject(
      "invalid-operation",
      "XLSX batch label exceeds \{MaxXlsxBatchLabelUnits} UTF-16 units",
      part="label",
      offset=0,
    )
  }
  let parsed : Array[(String, Map[String, Json])] = []
  for idx, command in commands {
    let part = "commands[\{idx}]"
    guard command is Object(obj) else {
      return xlsx_batch_error_result(
        self,
        dry_run,
        label,
        commands.length(),
        idx,
        "",
        "invalid-operation",
        "Each XLSX batch command must be a JSON object",
        part,
        idx,
      )
    }
    guard obj.get("operation") is Some(String(op)) && !op.is_empty() else {
      return xlsx_batch_error_result(
        self,
        dry_run,
        label,
        commands.length(),
        idx,
        "",
        "invalid-operation",
        "Each XLSX batch command requires a non-empty 'operation' string",
        "\{part}.operation",
        idx,
      )
    }
    guard xlsx_batch_is_allowed_op(op) else {
      return xlsx_batch_error_result(
        self,
        dry_run,
        label,
        commands.length(),
        idx,
        op,
        "disallowed-operation",
        "Operation '\{op}' is not allowed inside execute_batch",
        "\{part}.operation",
        idx,
      )
    }
    parsed.push((op, obj))
  }
  let before_selection = self.selection_snapshot()
  let candidate = self.fork_batch_candidate(font_context)
  let media_limit = MaxXlsxBatchHistoryPayloadBytes + ImageInputBytes.to_int64()
  let mut accumulated_payload : Int64 = 0L
  let mut accumulated_media : Int64 = 0L
  for idx, step in parsed {
    let (op, obj) = step
    let part = "commands[\{idx}]"
    let prev_history = candidate.history.length()
    xlsx_batch_apply_step(candidate, op, obj, part) catch {
      @failure.Failure(code~, message~, part=err_part, offset~) =>
        return xlsx_batch_error_result(
          self,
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
          if offset < 0 {
            idx
          } else {
            offset
          },
        )
    }
    for h_idx = prev_history
        h_idx < candidate.history.length()
        h_idx = h_idx + 1 {
      let (step_payload, step_media) = xlsx_batch_entry_bytes(
        candidate.history[h_idx],
      )
      accumulated_payload += step_payload
      accumulated_media += step_media
    }
    if accumulated_payload > MaxXlsxBatchHistoryPayloadBytes {
      return xlsx_batch_error_result(
        self,
        dry_run,
        label,
        commands.length(),
        idx,
        op,
        "limit-exceeded",
        "Batch edit exceeds history payload budget",
        part,
        idx,
      )
    }
    if accumulated_payload + accumulated_media > media_limit {
      return xlsx_batch_error_result(
        self,
        dry_run,
        label,
        commands.length(),
        idx,
        op,
        "limit-exceeded",
        "Batch edit exceeds media history budget",
        part,
        idx,
      )
    }
  }
  let changed = xlsx_batch_net_changed(self, candidate)
  let after_selection = candidate.selection_snapshot()
  let merged_entry = if changed {
    Some(
      xlsx_batch_merge_history(
        self, candidate, before_selection, after_selection,
      ) catch {
        @failure.Failure(code~, message~, part=err_part, offset~) =>
          return xlsx_batch_error_result(
            self,
            dry_run,
            label,
            commands.length(),
            0,
            "",
            code,
            message,
            err_part,
            if offset < 0 {
              0
            } else {
              offset
            },
          )
      },
    )
  } else {
    None
  }
  let summary = xlsx_batch_build_summary(
    label,
    commands.length(),
    commands.length(),
    changed,
    self,
    candidate,
  )
  if dry_run {
    return {
      committed: false,
      dryRun: true,
      changed,
      revision: self.revision,
      contentRevision: self.content_revision,
      appliedSteps: commands.length(),
      candidateBytes: if changed {
        Some(candidate.save())
      } else {
        None
      },
      summary,
      state: self.query(),
      error: None,
    }
  }
  self.check_revision(revision)
  guard merged_entry is Some(entry) else {
    return {
      committed: true,
      dryRun: false,
      changed: false,
      revision: self.revision,
      contentRevision: self.content_revision,
      appliedSteps: commands.length(),
      candidateBytes: None,
      summary,
      state: self.query(),
      error: None,
    }
  }
  guard self.revision < 2147483647 else {
    @failure.reject("limit-exceeded", "Workbook revision exhausted")
  }
  self.validate(
    candidate.sheets,
    workbook=candidate.workbook,
    parts=candidate.parts,
    removed=candidate.removed,
    media=candidate.media,
  )
  self.record_history(entry)
  self.workbook = candidate.workbook
  self.parts = candidate.parts
  self.media = candidate.media
  self.removed = candidate.removed
  self.next_sheet = candidate.next_sheet
  self.sheets = candidate.sheets
  self.styles = candidate.styles
  self.calculation = candidate.calculation
  self.external_bindings = candidate.external_bindings
  self.measured_rows = candidate.measured_rows
  self.chart_bindings = candidate.chart_bindings
  self.font_context = candidate.font_context
  self.restore_selection(after_selection)
  self.drawing_selection = candidate.drawing_selection
  self.grid = None
  self.read_cache = None
  self.save_compare_cache = (-1, Map([]))
  self.protection_cache.clear()
  self.protection_scans.clear()
  self.revision += 1
  self.content_revision = self.revision
  {
    committed: true,
    dryRun: false,
    changed: true,
    revision: self.revision,
    contentRevision: self.content_revision,
    appliedSteps: commands.length(),
    candidateBytes: None,
    summary,
    state: self.query(),
    error: None,
  }
}
