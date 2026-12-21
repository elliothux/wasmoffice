///|
/// Default byte budget (64 MiB) for headless PDF exports.
pub const DefaultExportPdfBytes : Int32 = 67_108_864

///|
pub fn archive_budget_from_protocol(
  budget : @proto.ArchiveBudget,
) -> @archive.Budget {
  {
    file_bytes: budget.fileBytes.value,
    entry_bytes: budget.entryBytes.value,
    total_bytes: budget.totalBytes.value,
    retained_bytes: budget.retainedBytes.value,
    entries: budget.entries.value,
    xml_depth: budget.xmlDepth.value,
    output_bytes: budget.outputBytes.value,
  }
}

///|
pub fn default_archive_budget() -> @archive.Budget {
  @archive.Budget::default()
}

///|
pub fn default_range_archive_budget() -> @archive.Budget {
  @archive.Budget::range_file()
}

///|
pub fn default_pptx_archive_budget() -> @archive.Budget {
  let input = @archive.Budget::default()
  {
    ..@archive.Budget::range_file(),
    file_bytes: input.file_bytes,
    retained_bytes: input.retained_bytes,
  }
}

///|
pub fn ensure_open(closed : Bool) -> Unit raise @failure.Failure {
  guard !closed else { @failure.reject("closed-session", "Session is closed") }
}
