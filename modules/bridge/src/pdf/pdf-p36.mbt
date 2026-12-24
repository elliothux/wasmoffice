///|
let p36_handlers : Map[
  String,
  (Context, @model.PdfSession, Json) -> String raise @failure.Failure,
] = {
  "outlinePdf": (_context, session, input) => {
    let command : @proto.OutlinePdfRequest = @common.request(input)
    let max_entries = command.maxEntries.map(v => v.value).unwrap_or(256)
    session.outline(command.revision.value, max_entries~).stringify()
  },
  "readPdfScope": (_context, session, input) => {
    let command : @proto.ReadPdfScopeRequest = @common.request(input)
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
    session
    .read_scope(
      command.revision.value,
      page=command.page.map(v => v.value),
      page_id=command.pageId,
      max_objects~,
      max_bytes~,
      cursor~,
    )
    .stringify()
  },
  "auditPdf": (_context, session, input) => {
    let command : @proto.AuditPdfRequest = @common.request(input)
    let budget = command.budget
    let max_findings = budget
      .bind(b => b.maxFindings)
      .map(v => v.value)
      .unwrap_or(256)
    let max_objects = budget
      .bind(b => b.maxObjects)
      .map(v => v.value)
      .unwrap_or(256)
    let max_bytes = budget
      .bind(b => b.maxBytes)
      .map(v => v.value)
      .unwrap_or(524288)
    session
    .audit(
      command.revision.value,
      page=command.page.map(v => v.value),
      max_findings~,
      max_objects~,
      max_bytes~,
    )
    .stringify()
  },
}
