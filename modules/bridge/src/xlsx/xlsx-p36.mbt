///|
let p36_handlers : Map[
  String,
  (Context, @model.Session, Json) -> Json raise @failure.Failure,
] = {
  "outlineXlsx": (_context, session, input) => {
    let command : @proto.OutlineXlsxRequest = @common.request(input)
    let max_entries = command.maxEntries.map(v => v.value).unwrap_or(256)
    session.outline(command.revision.value, max_entries~)
  },
  "readXlsxScope": (context, session, input) => {
    let command : @proto.ReadXlsxScopeRequest = @common.request(input)
    let pag = command.pagination
    let max_objects = pag
      .bind(p => p.maxObjects)
      .map(v => v.value)
      .unwrap_or(128)
    let max_bytes = pag
      .bind(p => p.maxBytes)
      .map(v => v.value)
      .unwrap_or(262144)
    let cursor = pag.bind(p => p.cursor)
    let profile = command.profile.map(p => p.value).unwrap_or(Map([]))
    session.read_scope(
      command.revision.value,
      sheet_selector=command.sheet,
      range_text=command.range,
      use_selection=command.selection.unwrap_or(false),
      include_hidden=command.includeHidden.unwrap_or(true),
      probe=Some(context.probe),
      profile~,
      max_objects~,
      max_bytes~,
      cursor~,
    )
  },
  "auditXlsx": (_context, session, input) => {
    let command : @proto.AuditXlsxRequest = @common.request(input)
    let budget = command.budget
    let max_findings = budget
      .bind(b => b.maxFindings)
      .map(v => v.value)
      .unwrap_or(256)
    let max_objects = budget
      .bind(b => b.maxObjects)
      .map(v => v.value)
      .unwrap_or(16384)
    let max_bytes = budget
      .bind(b => b.maxBytes)
      .map(v => v.value)
      .unwrap_or(524288)
    session.audit(
      command.revision.value,
      sheet_selector=command.sheet,
      max_findings~,
      max_objects~,
      max_bytes~,
    )
  },
}
