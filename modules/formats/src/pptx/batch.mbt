///|
const BatchCommandLimit : Int32 = 1024

///|
const BatchLabelLimit : Int32 = 256

///|
#derive(ToJson, Debug)
pub(all) struct PptxBatchStepError {
  stepIndex : Int32
  operation : String
  code : String
  message : String
  part : String
  offset : Int32
}

///|
pub extend PptxBatchStepError with ToJson::{to_json}

///|
pub extend PptxBatchStepError with Debug::{to_repr}

///|
#derive(ToJson, Debug)
pub(all) struct PptxBatchResult {
  committed : Bool
  dryRun : Bool
  changed : Bool
  revision : Int32
  contentRevision : Int32
  appliedSteps : Int32
  candidateBytes : Bytes?
  summary : Json
  state : Json
  error : PptxBatchStepError?
}

///|
pub extend PptxBatchResult with ToJson::{to_json}

///|
pub extend PptxBatchResult with Debug::{to_repr}

///|
/// Creates an isolated candidate `Session` with zero shared mutable state while
/// preserving live XML document node identities for compound batch commit/undo.
pub fn Session::clone_candidate(
  self : Session,
) -> Session raise @failure.Failure {
  self.check()
  self.check_idle()
  guard self.external_media.length() == 0 else {
    @failure.reject(
      "limit-exceeded", "Cannot clone session with external media in memory",
    )
  }
  let saved_input_group = self.input_group
  defer {
    self.input_group = saved_input_group
  }
  let bytes = self.save(self.revision)
  let opc = @opc.Package::open(bytes, self.budget)
  let slides = self.slides.map(slide => {
    let approx : Set[String] = Set([])
    for item in slide.approximations {
      approx.insert(item)
    }
    {
      tree: Tree::new(slide.tree.part, slide.tree.document),
      date_time: slide.date_time,
      hidden: slide.hidden,
      objects: slide.objects.copy(),
      reused_objects: Map([]),
      object_index: None,
      background: slide.background,
      diagnostics: slide.diagnostics.copy(),
      approximations: approx,
      read_only: slide.read_only,
    }
  })
  {
    opc,
    source_checkpoint: () => (),
    defer_query: false,
    main: Tree::new(self.main.part, self.main.document),
    parts: self.parts.copy(),
    media: self.media.copy(),
    external_media: self.external_media.copy(),
    removed: self.removed.copy(),
    slide_sequence: self.slide_sequence,
    layout_sequence: self.layout_sequence,
    master_sequence: self.master_sequence,
    cache: SourceCache::new(),
    budget: self.budget,
    width: self.width,
    height: self.height,
    slides,
    last_slide: self.last_slide,
    source_view: None,
    selection: { ..self.selection, objects: self.selection.objects.copy(), },
    revision: self.revision,
    content_revision: self.content_revision,
    history: [],
    redo: [],
    history_bytes: 0,
    capture_batch_history: true,
    input_group: None,
    candidate: None,
    relationship_snapshot: None,
    slide_stats: Map([]),
    paint_cache: None,
    object_queries: None,
    theme_query: None,
    view: None,
    sequence: self.sequence,
    media_sequence: self.media_sequence,
    object_sequence: self.object_sequence,
    closed: false,
    date_time: self.date_time,
    showing: None,
    show_drawing: None,
  }
}

///|
fn merge_batch_history(
  before_selection : Selection,
  after_selection : Selection,
  before_content_revision : Int32,
  after_content_revision : Int32,
  entries : Array[History],
) -> History {
  let created_parts_set : Set[String] = Set([])
  let deleted_parts_set : Set[String] = Set([])
  for e in entries {
    for (s, _) in e.created {
      created_parts_set.insert(s.tree.part)
    }
    for s in e.deleted {
      deleted_parts_set.insert(s.tree.part)
    }
  }
  let cancelled : Set[String] = Set([])
  for part in created_parts_set {
    if deleted_parts_set.contains(part) {
      cancelled.insert(part)
      cancelled.insert(relationship_part(part))
    }
  }
  let edits : Array[(String, @xml.Edit)] = []
  let created : Array[(Slide, @xml.Document)] = []
  let created_parts : Map[String, @xml.Document] = Map([])
  let created_media : Map[String, Bytes] = Map([])
  let created_external : Map[String, ExternalMedia] = Map([])
  let changed_workbooks : Map[String, (Bytes?, Bytes)] = Map([])
  let deleted : Array[Slide] = []
  let removed : Map[String, @xml.Document] = Map([])
  let mut total_bytes : Int64 = 0L
  let mut total_media_bytes : Int64 = 0L
  for e in entries {
    for (part, edit) in e.edits {
      if !cancelled.contains(part) {
        edits.push((part, edit))
      }
    }
    for pair in e.created {
      if !cancelled.contains(pair.0.tree.part) {
        created.push(pair)
      }
    }
    for name, doc in e.created_parts {
      if !cancelled.contains(name) {
        created_parts[name] = doc
      }
    }
    for name, bytes in e.created_media {
      created_media[name] = bytes
    }
    for name, ext in e.created_external {
      created_external[name] = ext
    }
    for name, change in e.changed_workbooks {
      match changed_workbooks.get(name) {
        Some((orig_before, _)) =>
          if orig_before == Some(change.1) {
            changed_workbooks.remove(name)
          } else {
            changed_workbooks[name] = (orig_before, change.1)
          }
        None => changed_workbooks[name] = change
      }
    }
    for s in e.deleted {
      if !cancelled.contains(s.tree.part) {
        deleted.push(s)
      }
    }
    for name, doc in e.removed {
      if !cancelled.contains(name) {
        removed[name] = doc
      }
    }
    total_bytes += e.bytes.to_int64()
    total_media_bytes += e.media_bytes.to_int64()
  }
  let removed_media : Map[String, Bytes] = Map([])
  for e in entries {
    for name, bytes in e.removed_media {
      if !created_media.contains(name) {
        removed_media[name] = bytes
      }
    }
  }
  let before_removed = entries[0].before_removed.copy()
  let after_removed = entries[entries.length() - 1].after_removed.copy()
  {
    before_content_revision,
    after_content_revision,
    edits,
    created,
    created_parts,
    created_media,
    created_external,
    changed_workbooks,
    deleted,
    removed,
    removed_media,
    before_removed,
    after_removed,
    before: before_selection,
    after: after_selection,
    bytes: total_bytes.min(2147483647L).to_int(),
    media_bytes: total_media_bytes.min(2147483647L).to_int(),
  }
}

///|
fn Session::validate_batch_history(
  self : Session,
  entry : History,
) -> Unit raise @failure.Failure {
  guard self.revision < 2147483647 else {
    @failure.reject("limit-exceeded", "Presentation revision exhausted")
  }
  guard entry.bytes <= HistoryByteLimit && entry.media_bytes <= ImageInputBytes else {
    @failure.reject("limit-exceeded", "Batch exceeds history budget")
  }
}

///|
fn Session::commit_compound_history(
  self : Session,
  entry : History,
  cloned : Session,
) -> Unit raise @failure.Failure {
  self.validate_batch_history(entry)
  let main = Tree::new(cloned.main.part, cloned.main.document)
  let parts = cloned.parts.copy()
  let media = cloned.media.copy()
  let removed_parts = cloned.removed.copy()
  self.add_external(entry.created_external)
  errdefer self.drop_external(entry.created_external)
  let slides = cloned.slides.mapi((idx, slide) => {
    read_slide(
      self.opc,
      main,
      self.cache,
      Tree::new(slide.tree.part, slide.tree.document),
      index=idx,
      parts~,
      date_time=self.date_time,
      media~,
    )
  })
  let slides = self.ordered_slides(
    main,
    slides,
    parts~,
    media~,
    removed=removed_parts,
  )
  let (width, height) = presentation_size(main)
  self.validate_slides(main, slides, parts~, media~, removed=removed_parts)
  (self.source_checkpoint)()
  self.record_history(entry, None)
  self.main = main
  self.width = width
  self.height = height
  self.parts = parts
  self.source_view = None
  self.media = media
  self.removed = removed_parts
  self.slides = slides
  self.selection = entry.after
  if self.slides.any(slide => slide.tree.part == entry.after.slide) {
    self.last_slide = entry.after.slide
  }
  self.slide_sequence = self.slide_sequence.max(cloned.slide_sequence)
  self.layout_sequence = self.layout_sequence.max(cloned.layout_sequence)
  self.master_sequence = self.master_sequence.max(cloned.master_sequence)
  self.object_sequence = self.object_sequence.max(cloned.object_sequence)
  self.media_sequence = self.media_sequence.max(cloned.media_sequence)
  self.sequence = self.sequence.max(cloned.sequence)
  self.revision += 1
  self.content_revision = self.revision
  self.paint_cache = None
  self.object_queries = None
  self.theme_query = None
  self.view = None
}

///|
/// Atomically executes a bounded sequence of allowlisted PPTX commands on an
/// isolated candidate clone. On any step failure, the candidate is discarded
/// and the live session remains unchanged.
pub fn Session::execute_batch(
  self : Session,
  revision : Int32,
  label : String,
  commands : Array[Json],
  probe~ : @layout.TextProbe? = None,
  profile~ : Map[String, String] = Map([]),
  attachments~ : Array[Bytes] = [],
  dry_run~ : Bool = false,
) -> PptxBatchResult raise @failure.Failure {
  self.check_revision(revision)
  self.check_idle()
  guard label.length() <= BatchLabelLimit else {
    @failure.reject(
      "invalid-operation",
      "Batch label exceeds \{BatchLabelLimit} UTF-16 units",
    )
  }
  guard commands.length() <= BatchCommandLimit else {
    @failure.reject(
      "limit-exceeded",
      "Batch exceeds \{BatchCommandLimit} commands",
    )
  }
  let own_probe = if probe is None {
    Some(@layout.TextProbe::new())
  } else {
    None
  }
  defer (if own_probe is Some(p) { p.close() })
  let eff_probe = probe.unwrap_or_else(() => own_probe.unwrap())
  let cloned = self.clone_candidate()
  defer cloned.close()
  let ops : Array[String] = []
  let fail_result = (
    idx : Int32,
    op : String,
    code : String,
    message : String,
    part : String,
    offset : Int32,
  ) => {
    let summary : Json = {
      "label": label,
      "stepCount": commands.length(),
      "appliedSteps": idx,
      "operations": ops,
      "changed": false,
    }
    PptxBatchResult::{
      committed: false,
      dryRun: dry_run,
      changed: false,
      revision: self.revision,
      contentRevision: self.content_revision,
      appliedSteps: idx,
      candidateBytes: None,
      summary,
      state: self.query(),
      error: Some({
        stepIndex: idx,
        operation: op,
        code,
        message,
        part,
        offset,
      }),
    }
  }
  let mut accumulated_media_bytes : Int64 = 0L
  for i, command in commands {
    guard command is Object(fields) else {
      return fail_result(
        i, "", "invalid-operation", "Batch command must be a JSON object", "", -1,
      )
    }
    let op = match fields.get("operation") {
      Some(String(s)) => s
      _ =>
        return fail_result(
          i, "", "invalid-operation", "Batch command requires string 'operation'",
          "", -1,
        )
    }
    ops.push(op)
    let prev_history = cloned.history.length()
    batch_apply_step(cloned, op, fields, eff_probe, profile, attachments) catch {
      @failure.Failure(code~, message~, part~, offset~) =>
        return fail_result(i, op, code, message, part, offset)
    }
    for h_idx = prev_history; h_idx < cloned.history.length(); h_idx = h_idx + 1 {
      accumulated_media_bytes += cloned.history[h_idx].media_bytes.to_int64()
    }
    if cloned.history_bytes > HistoryByteLimit ||
      accumulated_media_bytes > ImageInputBytes.to_int64() {
      return fail_result(
        i, op, "limit-exceeded", "Batch exceeds history budget", "", -1,
      )
    }
  }
  let has_changes = !cloned.history.is_empty()
  let compound = if has_changes {
    let entry = merge_batch_history(
      self.selection,
      cloned.selection,
      self.content_revision,
      self.revision + 1,
      cloned.history,
    )
    self.validate_batch_history(entry) catch {
      @failure.Failure(code~, message~, part~, offset~) =>
        return fail_result(
          commands.length(),
          "commit",
          code,
          message,
          part,
          offset,
        )
    }
    Some(entry)
  } else {
    None
  }
  if dry_run {
    let candidate_bytes = if has_changes {
      Some(cloned.save(cloned.revision))
    } else {
      None
    }
    let summary : Json = {
      "label": label,
      "stepCount": commands.length(),
      "appliedSteps": commands.length(),
      "operations": ops,
      "changed": has_changes,
      "slideCount": cloned.slides.length(),
      "candidateByteLength": candidate_bytes
      .map(b => Json(b.length()))
      .unwrap_or(Json::null()),
    }
    return {
      committed: false,
      dryRun: true,
      changed: has_changes,
      revision: self.revision,
      contentRevision: self.content_revision,
      appliedSteps: commands.length(),
      candidateBytes: candidate_bytes,
      summary,
      state: cloned.query(),
      error: None,
    }
  }
  guard compound is Some(compound) else {
    if cloned.selection != self.selection {
      self.selection = cloned.selection
      if self.slides.any(slide => slide.tree.part == cloned.selection.slide) {
        self.last_slide = cloned.selection.slide
      }
      self.view = None
    }
    let summary : Json = {
      "label": label,
      "stepCount": commands.length(),
      "appliedSteps": commands.length(),
      "operations": ops,
      "changed": false,
      "slideCount": self.slides.length(),
    }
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
  self.commit_compound_history(compound, cloned) catch {
    @failure.Failure(code~, message~, part~, offset~) =>
      return fail_result(
        commands.length(),
        "commit",
        code,
        message,
        part,
        offset,
      )
  }
  let summary : Json = {
    "label": label,
    "stepCount": commands.length(),
    "appliedSteps": commands.length(),
    "operations": ops,
    "changed": true,
    "slideCount": self.slides.length(),
  }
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
