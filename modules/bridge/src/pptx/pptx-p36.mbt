///|
let p36_handlers : Map[
  String,
  (Context, @model.Session, Json) -> Json raise @failure.Failure,
] = {
  "outlinePptx": (_context, session, input) => {
    let command : @proto.OutlinePptxRequest = @common.request(input)
    let max_entries = command.maxEntries.map(v => v.value).unwrap_or(256)
    session.outline(command.revision.value, max_entries~)
  },
  "readPptxScope": (_context, session, input) => {
    let command : @proto.ReadPptxScopeRequest = @common.request(input)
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
      slide_id=command.slide,
      slide_index=command.slideIndex.map(v => v.value),
      object_id=command.objectId,
      use_selection=command.selection.unwrap_or(false),
      include_hidden=command.includeHidden.unwrap_or(true),
      max_objects~,
      max_bytes~,
      cursor~,
    )
  },
  "auditPptx": (context, session, input) => {
    let command : @proto.AuditPptxRequest = @common.request(input)
    let budget = command.budget
    let max_findings = budget
      .bind(b => b.maxFindings)
      .map(v => v.value)
      .unwrap_or(256)
    let max_objects = budget
      .bind(b => b.maxObjects)
      .map(v => v.value)
      .unwrap_or(4096)
    let max_bytes = budget
      .bind(b => b.maxBytes)
      .map(v => v.value)
      .unwrap_or(524288)
    let profile = command.profile.map(p => p.value).unwrap_or(Map([]))
    session.audit(
      command.revision.value,
      slide_id=command.slide,
      probe=Some(context.probe),
      profile~,
      max_findings~,
      max_objects~,
      max_bytes~,
    )
  },
}
