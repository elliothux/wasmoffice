///|
#derive(ToJson, Debug)
pub(all) struct DocxBatchStepError {
  stepIndex : Int32
  operation : String
  code : String
  message : String
  part : String
  offset : Int32
}

///|
pub extend DocxBatchStepError with ToJson::{to_json}

///|
pub extend DocxBatchStepError with Debug::{to_repr}

///|
#derive(ToJson, Debug)
priv struct DocxBatchResultMeta {
  committed : Bool
  dryRun : Bool
  changed : Bool
  revision : Int32
  contentRevision : Int32
  appliedSteps : Int32
  candidateByteLength : Int32?
  summary : Json
  state : Json
  error : DocxBatchStepError?
}

///|
pub(all) struct DocxBatchResult {
  committed : Bool
  dryRun : Bool
  changed : Bool
  revision : Int32
  contentRevision : Int32
  appliedSteps : Int32
  candidateBytes : Bytes?
  summary : Json
  state : Json
  error : DocxBatchStepError?
}

///|
fn DocxBatchResult::meta(self : DocxBatchResult) -> DocxBatchResultMeta {
  {
    committed: self.committed,
    dryRun: self.dryRun,
    changed: self.changed,
    revision: self.revision,
    contentRevision: self.contentRevision,
    appliedSteps: self.appliedSteps,
    candidateByteLength: self.candidateBytes.map(b => b.length()),
    summary: self.summary,
    state: self.state,
    error: self.error,
  }
}

///|
pub impl ToJson for DocxBatchResult with fn to_json(self) -> Json {
  ToJson::to_json(self.meta())
}

///|
pub extend DocxBatchResult with ToJson::{to_json}

///|
pub impl Debug for DocxBatchResult with fn to_repr(self) {
  Debug::to_repr(self.meta())
}

///|
pub extend DocxBatchResult with Debug::{to_repr}

///|
/// Creates an isolated candidate Session with no shared mutable state with the live session.
pub fn Session::clone_candidate(
  self : Session,
) -> Session raise @failure.Failure {
  self.check_idle()
  self.check_encrypted_edit()
  let document = self.document()
  let snapshot = self.opc.save(
    self.replacements(document, self.parts),
    removed=self.removed,
  )
  let opc = @opc.Package::open(snapshot, self.opc.budget)
  {
    opc,
    encrypted_source: None,
    main: self.main,
    document: Some(document),
    parts: self.parts.copy(),
    media: self.media.copy(),
    removed: self.removed.copy(),
    texts: self.texts.copy(),
    main_story: None,
    selection: self.selection,
    typing_text: self.typing_text,
    typing_format: self.typing_format,
    input_group: None,
    vertical_x: self.vertical_x,
    navigation_layout: -1,
    history: [],
    redo: [],
    history_bytes: 0,
    revision: self.revision,
    content_revision: self.content_revision,
    flow_cache: None,
    extracted_blocks_cache: None,
    composition: None,
    composition_id: self.composition_id,
    drawing_gesture: None,
    drawing_gesture_id: self.drawing_gesture_id,
    tracking_context: self.tracking_context,
    review_mode: self.review_mode,
    closed: false,
    diagnostics: self.diagnostics.copy(),
  }
}

///|
fn batch_obj(
  value : Json,
  label : String,
) -> Map[String, Json] raise @failure.Failure {
  guard value is Object(map) else {
    @failure.reject("invalid-operation", "Expected JSON object for \{label}")
  }
  map
}

///|
fn batch_req_str(
  map : Map[String, Json],
  key : String,
) -> String raise @failure.Failure {
  match map.get(key) {
    Some(String(s)) => s
    _ =>
      @failure.reject(
        "invalid-operation",
        "Missing or invalid string field '\{key}'",
      )
  }
}

///|
fn batch_opt_str(
  map : Map[String, Json],
  key : String,
) -> String? raise @failure.Failure {
  match map.get(key) {
    None | Some(Null) => None
    Some(String(s)) => Some(s)
    Some(_) =>
      @failure.reject("invalid-operation", "Expected string field '\{key}'")
  }
}

///|
fn batch_req_i32(
  map : Map[String, Json],
  key : String,
) -> Int32 raise @failure.Failure {
  match map.get(key) {
    Some(Number(n, ..)) if !n.is_nan() &&
      !n.is_inf() &&
      n.floor() == n &&
      n >= -2147483648.0 &&
      n <= 2147483647.0 => n.to_int()
    _ =>
      @failure.reject(
        "invalid-operation",
        "Missing or invalid integer field '\{key}'",
      )
  }
}

///|
fn batch_req_num(
  map : Map[String, Json],
  key : String,
) -> Double raise @failure.Failure {
  match map.get(key) {
    Some(Number(n, ..)) if !n.is_nan() && !n.is_inf() => n
    _ =>
      @failure.reject(
        "invalid-operation",
        "Missing or invalid number field '\{key}'",
      )
  }
}

///|
fn batch_opt_bool(
  map : Map[String, Json],
  key : String,
  fallback : Bool,
) -> Bool raise @failure.Failure {
  match map.get(key) {
    None => fallback
    Some(True) => true
    Some(False) => false
    Some(_) =>
      @failure.reject("invalid-operation", "Expected boolean field '\{key}'")
  }
}

///|
fn batch_change_str(
  map : Map[String, Json],
  key : String,
) -> FormatChange[String] raise @failure.Failure {
  match map.get(key) {
    None => Keep
    Some(Null) => Clear
    Some(String(s)) => Set(s)
    Some(_) =>
      @failure.reject(
        "invalid-operation",
        "Invalid string format field '\{key}'",
      )
  }
}

///|
fn batch_change_num(
  map : Map[String, Json],
  key : String,
) -> FormatChange[Double] raise @failure.Failure {
  match map.get(key) {
    None => Keep
    Some(Null) => Clear
    Some(Number(n, ..)) if !n.is_nan() && !n.is_inf() => Set(n)
    Some(_) =>
      @failure.reject(
        "invalid-operation",
        "Invalid numeric format field '\{key}'",
      )
  }
}

///|
fn batch_change_bool(
  map : Map[String, Json],
  key : String,
) -> FormatChange[Bool] raise @failure.Failure {
  match map.get(key) {
    None => Keep
    Some(Null) => Clear
    Some(True) => Set(true)
    Some(False) => Set(false)
    Some(_) =>
      @failure.reject(
        "invalid-operation",
        "Invalid boolean format field '\{key}'",
      )
  }
}

///|
fn batch_parse_position(value : Json) -> Position raise @failure.Failure {
  let map = batch_obj(value, "position")
  let paragraph = batch_req_i32(map, "paragraph")
  let offset = batch_req_i32(map, "offset")
  let affinity = match map.get("affinity") {
    None | Some(Null) => "after"
    Some(String(a)) => a
    Some(_) => @failure.reject("invalid-position", "Invalid position affinity")
  }
  let bidiLevel = match map.get("bidiLevel") {
    None | Some(Null) => None
    Some(Number(n, ..)) if n.floor() == n && n >= 0.0 && n <= 126.0 =>
      Some(n.to_int())
    Some(_) => @failure.reject("invalid-position", "Invalid bidiLevel")
  }
  let frameStart = match map.get("frameStart") {
    None | Some(Null) => None
    Some(Number(n, ..)) if n.floor() == n && n >= 0.0 && n <= 2147483647.0 =>
      Some(n.to_int())
    Some(_) => @failure.reject("invalid-position", "Invalid frameStart")
  }
  { paragraph, offset, affinity, bidiLevel, frameStart, }
}

///|
fn batch_parse_selection(value : Json) -> Selection raise @failure.Failure {
  let map = batch_obj(value, "selection")
  guard map.get("anchor") is Some(a) && map.get("focus") is Some(f) else {
    @failure.reject("invalid-position", "Selection requires anchor and focus")
  }
  { anchor: batch_parse_position(a), focus: batch_parse_position(f), }
}

///|
fn batch_step_selection(
  candidate : Session,
  map : Map[String, Json],
) -> Selection raise @failure.Failure {
  match map.get("selection") {
    Some(sel) => batch_parse_selection(sel)
    None =>
      match candidate.selection {
        Some(sel) => sel
        None =>
          @failure.reject(
            "invalid-position", "Select a document position first",
          )
      }
  }
}

///|
fn batch_parse_char_format(
  value : Json,
) -> CharacterFormat raise @failure.Failure {
  let map = batch_obj(value, "character format")
  let allowed = [
    "style", "family", "size", "spacing", "color", "bold", "italic", "underline",
    "strike", "highlight", "vertAlign",
  ]
  guard map.keys().all(k => allowed.contains(k)) else {
    @failure.reject("invalid-operation", "Unknown character format property")
  }
  CharacterFormat::new(
    style=batch_change_str(map, "style"),
    family=batch_change_str(map, "family"),
    size=batch_change_num(map, "size"),
    spacing=batch_change_num(map, "spacing"),
    color=batch_change_str(map, "color"),
    bold=batch_change_bool(map, "bold"),
    italic=batch_change_bool(map, "italic"),
    underline=batch_change_bool(map, "underline"),
    strike=batch_change_bool(map, "strike"),
    highlight=batch_change_str(map, "highlight"),
    vertAlign=batch_change_str(map, "vertAlign"),
  )
}

///|
fn batch_parse_para_format(
  value : Json,
) -> ParagraphFormat raise @failure.Failure {
  let map = batch_obj(value, "paragraph format")
  let allowed = [
    "style", "align", "rtl", "before", "after", "left", "right", "first", "line",
    "pageBreakBefore", "keepLines", "keepNext", "widowControl", "autoSpaceDE", "autoSpaceDN",
  ]
  guard map.keys().all(k => allowed.contains(k)) else {
    @failure.reject("invalid-operation", "Unknown paragraph format property")
  }
  let line : FormatChange[@layout.LineSpacing] = match map.get("line") {
    None => Keep
    Some(Null) => Clear
    Some(Object(lm)) => {
      let rule = batch_req_str(lm, "rule")
      let amount = batch_req_num(lm, "value")
      match rule {
        "auto" => Set(@layout.Auto(amount))
        "exact" => Set(@layout.Exact(amount))
        "atLeast" => Set(@layout.AtLeast(amount))
        _ => @failure.reject("invalid-operation", "Unknown line spacing rule")
      }
    }
    Some(_) => @failure.reject("invalid-operation", "Invalid line spacing")
  }
  ParagraphFormat::new(
    style=batch_change_str(map, "style"),
    align=batch_change_str(map, "align"),
    rtl=batch_change_bool(map, "rtl"),
    before=batch_change_num(map, "before"),
    after=batch_change_num(map, "after"),
    left=batch_change_num(map, "left"),
    right=batch_change_num(map, "right"),
    first=batch_change_num(map, "first"),
    line~,
    pageBreakBefore=batch_change_bool(map, "pageBreakBefore"),
    keepLines=batch_change_bool(map, "keepLines"),
    keepNext=batch_change_bool(map, "keepNext"),
    widowControl=batch_change_bool(map, "widowControl"),
    autoSpaceDE=batch_change_bool(map, "autoSpaceDE"),
    autoSpaceDN=batch_change_bool(map, "autoSpaceDN"),
  )
}

///|
fn batch_parse_list_edit(
  map : Map[String, Json],
) -> ListEdit raise @failure.Failure {
  match batch_req_str(map, "action") {
    "create" => Create(batch_req_str(map, "format"))
    "apply" => Apply(batch_req_i32(map, "id"), batch_req_i32(map, "level"))
    "remove" => Remove
    "restart" => Restart(batch_req_i32(map, "start"))
    "level" => Level(batch_opt_bool(map, "increase", true))
    other =>
      @failure.reject("invalid-operation", "Unknown list action '\{other}'")
  }
}

///|
fn batch_parse_table_edit(
  map : Map[String, Json],
) -> TableEdit raise @failure.Failure {
  match batch_req_str(map, "action") {
    "rowBefore" => RowBefore
    "rowAfter" => RowAfter
    "deleteRow" => DeleteRow
    "columnBefore" => ColumnBefore
    "columnAfter" => ColumnAfter
    "deleteColumn" => DeleteColumn
    "mergeCells" =>
      MergeCells(batch_req_i32(map, "rows"), batch_req_i32(map, "columns"))
    "unmergeCell" => UnmergeCell
    "splitCell" =>
      SplitCell(batch_req_i32(map, "rows"), batch_req_i32(map, "columns"))
    "splitTable" => SplitTable
    "pasteCells" => PasteCells(batch_req_str(map, "text"))
    "autoFit" => AutoFit(batch_req_str(map, "mode"))
    "tableWidth" => TableWidth(batch_req_num(map, "value"))
    "columnWidth" =>
      ColumnWidth(batch_req_i32(map, "column"), batch_req_num(map, "value"))
    "rowHeight" =>
      RowHeight(batch_req_num(map, "value"), batch_req_str(map, "rule"))
    "cellFill" =>
      CellFill(batch_opt_str(map, "value"), batch_opt_str(map, "themeColor"))
    "cellVerticalAlign" => CellVerticalAlign(batch_opt_str(map, "value"))
    "tableAlign" => TableAlign(batch_req_str(map, "value"))
    "headerRows" => HeaderRows(batch_req_i32(map, "value"))
    "rowSplit" => RowSplit(batch_opt_bool(map, "value", true))
    other =>
      @failure.reject(
        "invalid-operation",
        "Unknown table cell action '\{other}'",
      )
  }
}

///|
fn Session::execute_batch_step(
  self : Session,
  op : String,
  map : Map[String, Json],
  probe : @layout.TextProbe,
  profile : Map[String, String],
  images : @layout.Images?,
) -> Unit raise @failure.Failure {
  let rev = self.revision
  match op {
    "executeBatchDocx" | "executeBatch" =>
      @failure.reject(
        "forbidden-operation", "Nested batch execution is forbidden",
      )
    "selectDocx" => {
      guard map.get("selection") is Some(sel) else {
        @failure.reject("invalid-position", "selectDocx requires selection")
      }
      ignore(self.select(rev, batch_parse_selection(sel)))
    }
    "replaceRange" => {
      let sel = batch_step_selection(self, map)
      let text = batch_req_str(map, "text")
      ignore(self.replace_range(rev, sel, text))
    }
    "insertText" => {
      let sel = batch_step_selection(self, map)
      let text = batch_req_str(map, "text")
      ignore(self.replace_range(rev, sel, text))
    }
    "deleteSelection" => {
      let direction = batch_opt_str(map, "direction").unwrap_or("backward")
      ignore(self.delete(rev, direction))
    }
    "formatCharacter" => {
      let sel = batch_step_selection(self, map)
      let fmt = match map.get("format") {
        Some(f) => batch_parse_char_format(f)
        None =>
          @failure.reject(
            "invalid-operation", "formatCharacter requires format",
          )
      }
      ignore(
        self.set_character_format(rev, sel, fmt, probe~, profile~, images?),
      )
    }
    "formatParagraph" => {
      let sel = batch_step_selection(self, map)
      let fmt = match map.get("format") {
        Some(f) => batch_parse_para_format(f)
        None =>
          @failure.reject(
            "invalid-operation", "formatParagraph requires format",
          )
      }
      ignore(
        self.set_paragraph_format(rev, sel, fmt, probe~, profile~, images?),
      )
    }
    "setStyle" => {
      let sel = batch_step_selection(self, map)
      let style_id = match map.get("styleId") {
        Some(String(s)) => s
        _ => batch_req_str(map, "style")
      }
      let kind = batch_opt_str(map, "kind").unwrap_or("paragraph")
      match kind {
        "paragraph" =>
          ignore(
            self.set_paragraph_format(
              rev,
              sel,
              ParagraphFormat::new(style=Set(style_id)),
              probe~,
              profile~,
              images?,
            ),
          )
        "character" =>
          ignore(
            self.set_character_format(
              rev,
              sel,
              CharacterFormat::new(style=Set(style_id)),
              probe~,
              profile~,
              images?,
            ),
          )
        _ =>
          @failure.reject(
            "invalid-operation",
            "Unsupported style kind '\{kind}'",
          )
      }
    }
    "setList" => {
      let sel = batch_step_selection(self, map)
      ignore(self.edit_list(rev, sel, batch_parse_list_edit(map)))
    }
    "setHyperlink" => {
      let sel = batch_step_selection(self, map)
      let target = batch_opt_str(map, "target")
      let text = batch_opt_str(map, "text")
      ignore(self.set_hyperlink(rev, sel, target, text~))
    }
    "replaceMatches" => {
      let text = batch_req_str(map, "text")
      match map.get("matches") {
        Some(Array(items)) => {
          let sels = items.map(batch_parse_selection)
          ignore(self.replace_matches(rev, sels, text))
        }
        None | Some(Null) => {
          let query = batch_req_str(map, "query")
          let opts = FindOptions::new(
            matchCase=batch_opt_bool(map, "matchCase", false),
            wholeWord=batch_opt_bool(map, "wholeWord", false),
          )
          ignore(self.replace_all(rev, query, opts, text))
        }
        Some(_) => @failure.reject("invalid-operation", "Invalid matches array")
      }
    }
    "insertTable" => {
      let sel = batch_step_selection(self, map)
      let rows = batch_req_i32(map, "rows")
      let cols = batch_req_i32(map, "columns")
      ignore(self.insert_table(rev, sel, rows, cols, probe~, profile~, images?))
    }
    "editTableCell" => {
      let sel = batch_step_selection(self, map)
      let edit = batch_parse_table_edit(map)
      ignore(self.edit_table(rev, sel, edit, probe~, profile~, images?))
    }
    _ =>
      @failure.reject(
        "forbidden-operation",
        "Operation '\{op}' is not allowed in executeBatch",
      )
  }
}

///|
fn Session::candidate_changed(
  self : Session,
  candidate : Session,
) -> Bool raise @failure.Failure {
  if candidate.document().source() != self.document().source() {
    return true
  }
  if candidate.parts.length() != self.parts.length() {
    return true
  }
  for name, doc in candidate.parts {
    match self.parts.get(name) {
      Some(orig) if orig.source() == doc.source() => ()
      _ => return true
    }
  }
  if candidate.media.length() != self.media.length() {
    return true
  }
  for name, bytes in candidate.media {
    match self.media.get(name) {
      Some(orig) if orig == bytes => ()
      _ => return true
    }
  }
  false
}

///|
fn Session::build_compound_edit(
  self : Session,
  candidate : Session,
) -> Edit raise @failure.Failure {
  let xml : Array[@xml.Edit] = []
  let parts : Map[String, Array[@xml.Edit]] = Map([])
  let created : Map[String, @xml.Document] = Map([])
  let created_media : Map[String, Bytes] = Map([])
  let paragraphs : Array[Int32] = []
  let created_names : Set[String] = Set([])
  for entry in candidate.history {
    let e = entry.edit
    xml.append(e.xml)
    for name, _ in e.created {
      if !self.parts.contains(name) && !self.opc.names.contains(name.to_lower()) {
        created_names.insert(name)
      }
    }
    for name, steps in e.parts {
      if !created_names.contains(name) {
        parts.get_or_init(name, () => []).append(steps)
      }
    }
    for name, bytes in e.created_media {
      created_media[name] = bytes
    }
    for p in e.paragraphs {
      if !paragraphs.contains(p) {
        paragraphs.push(p)
      }
    }
  }
  // Store final document state for newly-created parts so apply_edit redo/undo stays exact.
  for name in created_names {
    if candidate.parts.get(name) is Some(final_doc) {
      created[name] = final_doc
    }
  }
  let mut bytes = xml_part_edit_bytes(parts, created)
  for step in xml {
    let count = edit_bytes(step)
    guard count <= history_byte_limit - bytes else {
      @failure.reject("limit-exceeded", "Batch edit exceeds history byte limit")
    }
    bytes += count
  }
  {
    xml,
    parts,
    created,
    created_media,
    before: self.selection,
    after: candidate.selection,
    paragraphs,
    bytes,
  }
}

///|
/// Executes up to 64 allowlisted DOCX edit commands atomically against an isolated candidate.
pub fn Session::execute_batch(
  self : Session,
  revision : Int32,
  label : String,
  commands : Array[Json],
  probe : @layout.TextProbe,
  profile : Map[String, String],
  images~ : @layout.Images? = None,
  attachments~ : Array[Bytes] = [],
  dry_run~ : Bool = false,
  tracking_author~ : String? = None,
  tracking_date~ : String? = None,
) -> DocxBatchResult raise @failure.Failure {
  ignore(attachments)
  self.check_revision(revision)
  guard !commands.is_empty() && commands.length() <= 64 else {
    @failure.reject(
      "invalid-operation", "Batch requires between 1 and 64 commands",
    )
  }
  guard label.length() <= 256 else {
    @failure.reject("limit-exceeded", "Batch label exceeds 256 UTF-16 units")
  }
  let override_tracking : (String, String)? = match tracking_author {
    Some(author) => {
      let date = tracking_date.unwrap_or("2026-01-01T00:00:00Z")
      revision_author(author, date)
      self.check_document_protection()
      Some((author, date))
    }
    None => None
  }
  let candidate = self.clone_candidate()
  defer candidate.close()
  if override_tracking is Some(ctx) {
    candidate.tracking_context = Some(ctx)
  }
  for i, raw_cmd in commands {
    let mut op_name = ""
    try {
      let map = batch_obj(raw_cmd, "batch command")
      op_name = match map.get("operation") {
        Some(String(s)) if !s.is_empty() => s
        _ => batch_req_str(map, "op")
      }
      candidate.execute_batch_step(op_name, map, probe, profile, images)
    } catch {
      @failure.Failure(code~, message~, part~, offset~) =>
        return {
          committed: false,
          dryRun: dry_run,
          changed: false,
          revision: self.revision,
          contentRevision: self.content_revision,
          appliedSteps: i,
          candidateBytes: None,
          summary: {
            "label": label,
            "totalSteps": commands.length(),
            "failedStep": i,
            "affectedParagraphs": 0,
            "byteDelta": 0,
          },
          state: self.edit_state(),
          error: Some({
            stepIndex: i,
            operation: op_name,
            code,
            message,
            part,
            offset,
          }),
        }
    }
  }
  let changed = self.candidate_changed(candidate)
  let byte_delta = candidate.document().serialized_size() -
    self.document().serialized_size()
  let affected : Array[Int32] = []
  for entry in candidate.history {
    for p in entry.edit.paragraphs {
      if !affected.contains(p) {
        affected.push(p)
      }
    }
  }
  if dry_run {
    let cand_bytes = if changed { Some(candidate.save()) } else { None }
    return {
      committed: false,
      dryRun: true,
      changed,
      revision: self.revision,
      contentRevision: self.content_revision,
      appliedSteps: commands.length(),
      candidateBytes: cand_bytes,
      summary: {
        "label": label,
        "totalSteps": commands.length(),
        "affectedParagraphs": affected.length(),
        "byteDelta": byte_delta.to_double(),
      },
      state: self.edit_state(),
      error: None,
    }
  }
  self.check_revision(revision)
  if !changed {
    if candidate.selection != self.selection {
      self.selection = candidate.selection
    }
    return {
      committed: true,
      dryRun: false,
      changed: false,
      revision: self.revision,
      contentRevision: self.content_revision,
      appliedSteps: commands.length(),
      candidateBytes: None,
      summary: {
        "label": label,
        "totalSteps": commands.length(),
        "affectedParagraphs": 0,
        "byteDelta": 0,
      },
      state: self.edit_state(),
      error: None,
    }
  }
  let compound = self.build_compound_edit(candidate)
  self.commit_edit(
    compound,
    candidate.document(),
    parts=candidate.parts.copy(),
    media=candidate.media.copy(),
    tracking_edit=true,
  )
  {
    committed: true,
    dryRun: false,
    changed: true,
    revision: self.revision,
    contentRevision: self.content_revision,
    appliedSteps: commands.length(),
    candidateBytes: None,
    summary: {
      "label": label,
      "totalSteps": commands.length(),
      "affectedParagraphs": compound.paragraphs.length(),
      "byteDelta": byte_delta.to_double(),
    },
    state: self.edit_result(compound.paragraphs),
    error: None,
  }
}
