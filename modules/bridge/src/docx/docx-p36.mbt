///|
let p36_handlers : Map[
  String,
  (Context, @model.Session, Json) -> Json raise @failure.Failure,
] = {
  "outlineDocx": (_context, session, input) => {
    let command : @proto.OutlineDocxRequest = @common.request(input)
    let max_entries = command.maxEntries.map(v => v.value).unwrap_or(256)
    session.outline(command.revision.value, max_entries~)
  },
  "readDocxScope": (_context, session, input) => {
    let command : @proto.ReadDocxScopeRequest = @common.request(input)
    let pag = command.pagination
    let max_objects = pag
      .bind(p => p.maxObjects)
      .map(v => v.value)
      .unwrap_or(64)
    let max_bytes = pag
      .bind(p => p.maxBytes)
      .map(v => v.value)
      .unwrap_or(262144)
    let cursor = pag.bind(p => p.cursor)
    session.read_scope(
      command.revision.value,
      use_selection=command.selection.unwrap_or(false),
      story=command.story,
      block_start=command.blockStart.map(v => v.value),
      block_end=command.blockEnd.map(v => v.value),
      bookmark=command.bookmark,
      max_objects~,
      max_bytes~,
      cursor~,
    )
  },
  "auditDocx": (_context, session, input) => {
    let command : @proto.AuditDocxRequest = @common.request(input)
    let budget = command.budget
    let max_findings = budget
      .bind(b => b.maxFindings)
      .map(v => v.value)
      .unwrap_or(256)
    let max_objects = budget
      .bind(b => b.maxObjects)
      .map(v => v.value)
      .unwrap_or(8192)
    let max_bytes = budget
      .bind(b => b.maxBytes)
      .map(v => v.value)
      .unwrap_or(524288)
    session.audit(
      command.revision.value,
      max_findings~,
      max_objects~,
      max_bytes~,
    )
  },
}
