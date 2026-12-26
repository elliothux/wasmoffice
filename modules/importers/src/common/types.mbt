///|
const MaxImportDiagnostics : Int32 = 256

///|
/// Shared cumulative resource budget enforced across nested reads, inflation,
/// object creation, image pixels, loop steps, and output bytes.
#derive(Eq, Debug)
pub(all) struct ImportBudget {
  file_bytes : Int64
  entry_bytes : Int64
  total_inflate_bytes : Int64
  retained_bytes : Int32
  entries : Int32
  xml_depth : Int32
  max_objects : Int32
  max_pixels : Int64
  max_steps : Int32
  max_output_bytes : Int64
  max_attachments : Int32
  max_attachment_bytes : Int64
  mut inflated_used : Int64
  mut objects_used : Int32
  mut pixels_used : Int64
  mut steps_used : Int32
  mut output_used : Int64
}

///|
/// Creates the default bounded budget for external format imports.
pub fn ImportBudget::default() -> ImportBudget {
  {
    file_bytes: 33_554_432L,
    entry_bytes: 16_777_216L,
    total_inflate_bytes: 67_108_864L,
    retained_bytes: 33_554_432,
    entries: 4096,
    xml_depth: 128,
    max_objects: 100_000,
    max_pixels: 40_000_000L,
    max_steps: 2_000_000,
    max_output_bytes: 33_554_432L,
    max_attachments: 32,
    max_attachment_bytes: 10_485_760L,
    inflated_used: 0L,
    objects_used: 0,
    pixels_used: 0L,
    steps_used: 0,
    output_used: 0L,
  }
}

///|
/// Converts this import budget into a matching `@archive.Budget`.
pub fn ImportBudget::to_archive_budget(self : ImportBudget) -> @archive.Budget {
  {
    file_bytes: self.file_bytes,
    entry_bytes: self.entry_bytes,
    total_bytes: self.total_inflate_bytes,
    retained_bytes: self.retained_bytes,
    entries: self.entries,
    xml_depth: self.xml_depth,
    output_bytes: self.max_output_bytes,
  }
}

///|
/// Charges inflated bytes against the cumulative budget.
pub fn ImportBudget::charge_inflate(
  self : ImportBudget,
  amount : Int64,
  part~ : String = "",
) -> Unit raise @failure.Failure {
  guard amount >= 0L && amount <= self.total_inflate_bytes - self.inflated_used else {
    @failure.reject(
      "limit-exceeded",
      "Cumulative inflate budget exceeded",
      part~,
    )
  }
  self.inflated_used += amount
}

///|
/// Charges created semantic objects (paragraphs, cells, shapes, MIME parts).
pub fn ImportBudget::charge_objects(
  self : ImportBudget,
  count : Int32,
  part~ : String = "",
) -> Unit raise @failure.Failure {
  guard count >= 0 && count <= self.max_objects - self.objects_used else {
    @failure.reject(
      "limit-exceeded",
      "Cumulative import object budget exceeded",
      part~,
    )
  }
  self.objects_used += count
}

///|
/// Charges validated image pixel dimensions against the cumulative pixel budget.
pub fn ImportBudget::charge_pixels(
  self : ImportBudget,
  width : Int32,
  height : Int32,
  part~ : String = "",
) -> Unit raise @failure.Failure {
  guard width > 0 && height > 0 else {
    @failure.reject(
      "malformed-image",
      "Image dimensions must be positive",
      part~,
    )
  }
  let pixels = width.to_int64() * height.to_int64()
  guard pixels > 0L && pixels <= self.max_pixels - self.pixels_used else {
    @failure.reject(
      "limit-exceeded",
      "Cumulative import pixel budget exceeded",
      part~,
    )
  }
  self.pixels_used += pixels
}

///|
/// Charges parser/expansion work steps against the cumulative step budget.
pub fn ImportBudget::charge_steps(
  self : ImportBudget,
  steps : Int32,
  part~ : String = "",
) -> Unit raise @failure.Failure {
  guard steps >= 0 && steps <= self.max_steps - self.steps_used else {
    @failure.reject(
      "limit-exceeded",
      "Cumulative import step budget exceeded",
      part~,
    )
  }
  self.steps_used += steps
}

///|
/// Charges serialized output bytes against the cumulative output budget.
pub fn ImportBudget::charge_output(
  self : ImportBudget,
  amount : Int64,
  part~ : String = "",
) -> Unit raise @failure.Failure {
  guard amount >= 0L && amount <= self.max_output_bytes - self.output_used else {
    @failure.reject(
      "limit-exceeded",
      "Cumulative import output budget exceeded",
      part~,
    )
  }
  self.output_used += amount
}

///|
/// Remaining inflate capacity for nested XML or stream reads.
pub fn ImportBudget::remaining_inflate(self : ImportBudget) -> Int64 {
  let rem = self.total_inflate_bytes - self.inflated_used
  if rem < 0L {
    0L
  } else {
    rem
  }
}

///|
/// Structured importer diagnostic entry.
#derive(Eq, Debug, ToJson)
pub(all) struct ImportDiagnostic {
  code : String
  severity : String
  part : String
  message : String
}

///|
/// Structured fidelity-loss record pointing back to the source object locator.
#derive(Eq, Debug, ToJson)
pub(all) struct ImportLossItem {
  code : String
  source_object : String
  target_part : String
  reason : String
  severity : String
}

///|
/// Unified output contract returned by all external format importers.
pub(all) struct ImportResult {
  target_format : String
  package_bytes : Bytes
  preview_pdf_bytes : Bytes?
  template : Bool
  preview_only : Bool
  diagnostics : Array[ImportDiagnostic]
  loss_report : Array[ImportLossItem]
}

///|
/// Bounded collector for diagnostics and fidelity-loss items.
pub struct ImportCollector {
  diagnostics : Array[ImportDiagnostic]
  loss_report : Array[ImportLossItem]
  mut truncated : Bool
}

///|
pub fn ImportCollector::new() -> ImportCollector {
  { diagnostics: [], loss_report: [], truncated: false, }
}

///|
pub fn ImportCollector::warn(
  self : ImportCollector,
  code : String,
  part : String,
  message : String,
) -> Unit {
  if self.diagnostics.length() >= MaxImportDiagnostics {
    self.truncated = true
    return
  }
  self.diagnostics.push({ code, severity: "warning", part, message, })
}

///|
pub fn ImportCollector::info(
  self : ImportCollector,
  code : String,
  part : String,
  message : String,
) -> Unit {
  if self.diagnostics.length() >= MaxImportDiagnostics {
    self.truncated = true
    return
  }
  self.diagnostics.push({ code, severity: "info", part, message, })
}

///|
pub fn ImportCollector::loss(
  self : ImportCollector,
  code : String,
  source_object : String,
  target_part : String,
  reason : String,
  severity~ : String = "warning",
) -> Unit {
  if self.loss_report.length() >= MaxImportDiagnostics {
    self.truncated = true
    return
  }
  self.loss_report.push({ code, source_object, target_part, reason, severity, })
}

///|
pub fn ImportCollector::finish(
  self : ImportCollector,
  target_format : String,
  package_bytes : Bytes,
  template~ : Bool = false,
  preview_only~ : Bool = false,
  preview_pdf_bytes? : Bytes,
) -> ImportResult {
  if self.truncated && self.diagnostics.length() < MaxImportDiagnostics {
    self.diagnostics.push({
      code: "diagnostics-truncated",
      severity: "warning",
      part: "",
      message: "Diagnostic or loss report list reached maximum capacity",
    })
  }
  {
    target_format,
    package_bytes,
    preview_pdf_bytes,
    template,
    preview_only,
    diagnostics: self.diagnostics,
    loss_report: self.loss_report,
  }
}
