///|
const MaxProbeDiagnostics : Int32 = 64

///|
#derive(Eq, ToJson, Debug)
pub(all) struct ProbeBudget {
  max_read_bytes : Int64
  max_range_requests : Int32
  max_metadata_inflate_bytes : Int32
}

///|
pub fn ProbeBudget::default() -> ProbeBudget {
  {
    max_read_bytes: 1_048_576L,
    max_range_requests: 32,
    max_metadata_inflate_bytes: 262_144,
  }
}

///|
#derive(Eq, ToJson, Debug)
pub(all) struct ProbeHint {
  filename : String?
  mime : String?
}

///|
pub fn ProbeHint::default() -> ProbeHint {
  { filename: None, mime: None, }
}

///|
#derive(Eq, ToJson, Debug)
pub(all) enum ProbeFormat {
  Docx
  Xlsx
  Pptx
  Pdf
  Markdown
  Html
  Odt
  Ott
  Ods
  Ots
  Odp
  Otp
  Hwpx
  Vsdx
  Epub
  Mhtml
  Eml
  Doc
  Xls
  Xlsb
  Ppt
  Rtf
  Word2003Xml
  Excel2003Xml
  Hwp
  Msg
  Pages
  Numbers
  Keynote
  Unknown
}

///|
pub fn ProbeFormat::as_string(self : ProbeFormat) -> String {
  match self {
    Docx => "docx"
    Xlsx => "xlsx"
    Pptx => "pptx"
    Pdf => "pdf"
    Markdown => "markdown"
    Html => "html"
    Odt => "odt"
    Ott => "ott"
    Ods => "ods"
    Ots => "ots"
    Odp => "odp"
    Otp => "otp"
    Hwpx => "hwpx"
    Vsdx => "vsdx"
    Epub => "epub"
    Mhtml => "mhtml"
    Eml => "eml"
    Doc => "doc"
    Xls => "xls"
    Xlsb => "xlsb"
    Ppt => "ppt"
    Rtf => "rtf"
    Word2003Xml => "word2003xml"
    Excel2003Xml => "excel2003xml"
    Hwp => "hwp"
    Msg => "msg"
    Pages => "pages"
    Numbers => "numbers"
    Keynote => "keynote"
    Unknown => "unknown"
  }
}

///|
/// Importer module family responsible for converting an external format.
pub fn ProbeFormat::importer_family(self : ProbeFormat) -> String? {
  match self {
    Odt | Ott | Ods | Ots | Odp | Otp => Some("odf")
    Hwpx | Vsdx => Some("xml-packages")
    Epub | Mhtml | Eml => Some("publication")
    Doc | Xls | Xlsb | Ppt | Rtf | Word2003Xml | Excel2003Xml | Hwp | Msg =>
      Some("legacy")
    Pages | Numbers | Keynote => Some("iwork")
    _ => None
  }
}

///|
/// Editable native target format produced when importing this format.
pub fn ProbeFormat::target_format(self : ProbeFormat) -> String? {
  match self {
    Odt
    | Ott
    | Hwpx
    | Epub
    | Mhtml
    | Eml
    | Doc
    | Rtf
    | Word2003Xml
    | Hwp
    | Msg
    | Pages => Some("docx")
    Ods | Ots | Xls | Xlsb | Excel2003Xml | Numbers => Some("xlsx")
    Odp | Otp | Vsdx | Ppt | Keynote => Some("pptx")
    _ => None
  }
}

///|
fn is_iwork_format(format : ProbeFormat) -> Bool {
  match format {
    Pages | Numbers | Keynote => true
    _ => false
  }
}

///|
#derive(Eq, ToJson, Debug)
pub(all) enum ProbeStatus {
  Ok
  Incomplete
  Encrypted
  Corrupt
  Conflict
  Unsupported
}

///|
#derive(Eq, ToJson, Debug)
pub(all) struct MetadataField {
  value : String
  source : String
}

///|
#derive(Eq, ToJson, Debug)
pub(all) struct ProbeMetadata {
  title : MetadataField?
  author : MetadataField?
  subject : MetadataField?
  creator : MetadataField?
  created : MetadataField?
  modified : MetadataField?
  reported_pages : MetadataField?
  reported_slides : MetadataField?
  application : MetadataField?
}

///|
pub fn ProbeMetadata::empty() -> ProbeMetadata {
  {
    title: None,
    author: None,
    subject: None,
    creator: None,
    created: None,
    modified: None,
    reported_pages: None,
    reported_slides: None,
    application: None,
  }
}

///|
#derive(Eq, ToJson, Debug)
pub(all) struct ProbeDiagnostic {
  code : String
  severity : String
  part : String
  message : String
  action : String
}

///|
#derive(Eq, ToJson, Debug)
pub(all) struct ProbeCapability {
  action : String
  status : String
  reason : String?
  scope : String?
  required_resources : Array[String]
}

///|
#derive(Eq, ToJson, Debug)
pub(all) struct ProbeRisk {
  kind : String
  part : String
  message : String
}

///|
#derive(Eq, ToJson, Debug)
pub(all) struct ProbeMetrics {
  bytes_read : Int64
  range_requests : Int32
  metadata_inflated_bytes : Int32
  source_size : Int64
}

///|
#derive(Eq, ToJson, Debug)
pub(all) struct ProbeReport {
  mode : String
  format : ProbeFormat
  status : ProbeStatus
  encrypted : Bool?
  container : String
  importer_family : String?
  target_format : String?
  metadata : ProbeMetadata
  capabilities : Array[ProbeCapability]
  risks : Array[ProbeRisk]
  diagnostics : Array[ProbeDiagnostic]
  diagnostics_truncated : Bool
  missing : Array[String]
  metrics : ProbeMetrics
}

///|
pub extend ProbeReport with @json.ToJson::{to_json}

///|
priv enum ProbeRead {
  Ok(BytesView)
  BudgetExceeded
  Truncated
}

///|
/// Reusable cache of inflated ZIP metadata entries and cumulative read totals across ranged probe retries.
pub struct ProbeCache {
  mut metadata_inflated_bytes : Int32
  inflated_entries : Map[String, Bytes]
  mut bytes_read : Int64
  mut range_requests : Int32
  fetched_ranges : Set[(Int64, Int32)]
}

///|
pub fn ProbeCache::new() -> ProbeCache {
  {
    metadata_inflated_bytes: 0,
    inflated_entries: Map([]),
    bytes_read: 0L,
    range_requests: 0,
    fetched_ranges: Set([]),
  }
}

///|
pub fn ProbeCache::clear(self : ProbeCache) -> Unit {
  self.metadata_inflated_bytes = 0
  self.inflated_entries.clear()
  self.bytes_read = 0L
  self.range_requests = 0
  self.fetched_ranges.clear()
}

///|
priv struct ProbeReader {
  size : Int64
  read_at : (Int64, Int32) -> BytesView raise @failure.Failure
  budget : ProbeBudget
  cache : ProbeCache?
  mut bytes_read : Int64
  mut range_requests : Int32
  mut metadata_inflated_bytes : Int32
  mut header : BytesView?
  missing : Array[String]
  diagnostics : Array[ProbeDiagnostic]
  mut diagnostics_truncated : Bool
  risks : Array[ProbeRisk]
}

///|
fn ProbeReader::new(
  size : Int64,
  read_at : (Int64, Int32) -> BytesView raise @failure.Failure,
  budget : ProbeBudget,
  cache? : ProbeCache,
) -> ProbeReader {
  let (initial_bytes, initial_requests, initial_inflated) = match cache {
    Some(c) => (c.bytes_read, c.range_requests, c.metadata_inflated_bytes)
    None => (0L, 0, 0)
  }
  {
    size,
    read_at,
    budget,
    cache,
    bytes_read: initial_bytes,
    range_requests: initial_requests,
    metadata_inflated_bytes: initial_inflated,
    header: None,
    missing: [],
    diagnostics: [],
    diagnostics_truncated: false,
    risks: [],
  }
}

///|
fn ProbeReader::add_missing(self : ProbeReader, item : String) -> Unit {
  if !item.is_empty() && !self.missing.contains(item) {
    self.missing.push(item)
  }
}

///|
fn ProbeReader::add_diagnostic(
  self : ProbeReader,
  code : String,
  severity : String,
  part : String,
  message : String,
  action : String,
) -> Unit {
  if self.diagnostics.length() >= MaxProbeDiagnostics {
    self.diagnostics_truncated = true
    return
  }
  self.diagnostics.push({ code, severity, part, message, action, })
}

///|
fn ProbeReader::add_risk(
  self : ProbeReader,
  kind : String,
  part : String,
  message : String,
) -> Unit {
  self.risks.push({ kind, part, message, })
}

///|
fn ProbeReader::read(
  self : ProbeReader,
  offset : Int64,
  length : Int32,
  item : String,
) -> ProbeRead raise @failure.Failure {
  if offset < 0L ||
    length < 0 ||
    offset > self.size ||
    length.to_int64() > self.size - offset {
    return Truncated
  }
  if length == 0 {
    return Ok(b""[:])
  }
  if self.header is Some(hdr) &&
    offset + length.to_int64() <= hdr.length().to_int64() {
    let start = offset.to_int()
    return Ok(hdr[start:start + length])
  }
  let already_fetched = match self.cache {
    Some(c) => c.fetched_ranges.contains((offset, length))
    None => false
  }
  if !already_fetched &&
    (
      self.range_requests >= self.budget.max_range_requests ||
      length.to_int64() > self.budget.max_read_bytes - self.bytes_read
    ) {
    self.add_missing(item)
    return BudgetExceeded
  }
  let bytes = (self.read_at)(offset, length)
  // Charge each distinct host range read once after it succeeds so retries
  // neither lose prior charges nor double-count replayed cached ranges.
  if !already_fetched {
    self.range_requests += 1
    self.bytes_read += length.to_int64()
    if self.cache is Some(c) {
      c.range_requests = self.range_requests
      c.bytes_read = self.bytes_read
      c.fetched_ranges.insert((offset, length))
    }
  }
  guard bytes.length() == length else {
    @failure.reject(
      "truncated-source",
      "Source returned an incomplete range",
      offset=fit_offset_i32(offset),
    )
  }
  Ok(bytes)
}

///|
fn ProbeReader::read_window(
  self : ProbeReader,
  start : Int64,
  length : Int32,
  item : String,
) -> ProbeRead raise @failure.Failure {
  if start < 0L ||
    length < 0 ||
    start > self.size ||
    length.to_int64() > self.size - start {
    return Truncated
  }
  if length == 0 {
    return Ok(b""[:])
  }
  if self.header is Some(hdr) && start < hdr.length().to_int64() {
    let hdr_len = hdr.length().to_int64()
    if start + length.to_int64() <= hdr_len {
      let s = start.to_int()
      return Ok(hdr[s:s + length])
    }
    let prefix = hdr[start.to_int():]
    let rest_len = (start + length.to_int64() - hdr_len).to_int()
    match self.read(hdr_len, rest_len, item) {
      Ok(rest) => {
        let out = FixedArray::make(length, b'\x00')
        out.blit_from_bytesview(0, prefix)
        out.blit_from_bytesview(prefix.length(), rest)
        return Ok(Bytes::from_array(out)[:])
      }
      BudgetExceeded => return BudgetExceeded
      Truncated => return Truncated
    }
  }
  self.read(start, length, item)
}

///|
fn ProbeReader::remaining_inflate(self : ProbeReader) -> Int32 {
  self.budget.max_metadata_inflate_bytes - self.metadata_inflated_bytes
}

///|
fn ProbeReader::metrics(self : ProbeReader) -> ProbeMetrics {
  {
    bytes_read: self.bytes_read,
    range_requests: self.range_requests,
    metadata_inflated_bytes: self.metadata_inflated_bytes,
    source_size: self.size,
  }
}

///|
fn p42_capabilities(
  format : ProbeFormat,
  status : ProbeStatus,
  has_preview : Bool,
) -> Array[ProbeCapability] {
  let identify : ProbeCapability = {
    action: "identify",
    status: if status == Incomplete {
      "unknown"
    } else if format != Unknown {
      "supported"
    } else {
      "limited"
    },
    reason: if format == Unknown {
      Some("unrecognized-format")
    } else {
      None
    },
    scope: Some("container"),
    required_resources: [],
  }
  let embedded_preview : ProbeCapability = if status == Ok &&
    has_preview &&
    is_iwork_format(format) {
    {
      action: "embedded-preview",
      status: "supported",
      reason: None,
      scope: Some("preview"),
      required_resources: [],
    }
  } else {
    {
      action: "embedded-preview",
      status: "denied",
      reason: Some(
        if status == Encrypted {
          "encrypted-source"
        } else if is_iwork_format(format) {
          "no-embedded-preview"
        } else {
          "not-applicable"
        },
      ),
      scope: Some("preview"),
      required_resources: [],
    }
  }
  let semantic_import : ProbeCapability = match status {
    Ok if format.importer_family() is Some(family) =>
      {
        action: "semantic-import",
        status: "limited",
        reason: Some("external-importer-required"),
        scope: Some("document"),
        required_resources: ["\{family}-import.wasm"],
      }
    Ok if format == Markdown || format == Html =>
      {
        action: "semantic-import",
        status: "limited",
        reason: Some("markup-import-required"),
        scope: Some("document"),
        required_resources: ["import-as-docx"],
      }
    Ok =>
      {
        action: "semantic-import",
        status: "denied",
        reason: Some("native-format"),
        scope: Some("document"),
        required_resources: [],
      }
    Encrypted =>
      {
        action: "semantic-import",
        status: "denied",
        reason: Some("encrypted-source"),
        scope: Some("document"),
        required_resources: ["decryption-credential"],
      }
    Incomplete =>
      {
        action: "semantic-import",
        status: "unknown",
        reason: Some("probe-budget-exceeded"),
        scope: Some("container"),
        required_resources: ["more-bytes"],
      }
    _ =>
      {
        action: "semantic-import",
        status: "denied",
        reason: Some("unsupported-or-invalid-source"),
        scope: Some("document"),
        required_resources: [],
      }
  }
  let save_as_target : ProbeCapability = match status {
    Ok if format.importer_family() is Some(family) =>
      {
        action: "save-as-target",
        status: "limited",
        reason: Some("external-importer-required"),
        scope: Some("document"),
        required_resources: ["\{family}-import.wasm"],
      }
    Ok if format == Markdown || format == Html =>
      {
        action: "save-as-target",
        status: "supported",
        reason: None,
        scope: Some("document"),
        required_resources: ["import-as-docx"],
      }
    Ok =>
      {
        action: "save-as-target",
        status: "supported",
        reason: None,
        scope: None,
        required_resources: [],
      }
    Encrypted =>
      {
        action: "save-as-target",
        status: "denied",
        reason: Some("encrypted-source"),
        scope: Some("document"),
        required_resources: ["decryption-credential"],
      }
    Incomplete =>
      {
        action: "save-as-target",
        status: "unknown",
        reason: Some("probe-budget-exceeded"),
        scope: Some("container"),
        required_resources: ["more-bytes"],
      }
    _ =>
      {
        action: "save-as-target",
        status: "denied",
        reason: Some("unsupported-or-invalid-source"),
        scope: Some("document"),
        required_resources: [],
      }
  }
  [identify, embedded_preview, semantic_import, save_as_target]
}

///|
fn quick_capabilities(
  format : ProbeFormat,
  status : ProbeStatus,
  macro_enabled : Bool,
  has_preview : Bool,
) -> Array[ProbeCapability] {
  let actions = ["view", "edit", "save", "extract", "render", "export"]
  let base = match status {
    Ok if format == Markdown || format == Html =>
      actions.map(action => {
        match action {
          "save" =>
            {
              action,
              status: "denied",
              reason: Some("cannot-overwrite-source-format"),
              scope: Some("document"),
              required_resources: [],
            }
          "export" =>
            {
              action,
              status: "supported",
              reason: None,
              scope: None,
              required_resources: [],
            }
          _ =>
            {
              action,
              status: "limited",
              reason: Some("markup-import-required"),
              scope: Some("document"),
              required_resources: ["import-as-docx"],
            }
        }
      })
    Ok if format.importer_family() is Some(family) =>
      actions.map(action => {
        match action {
          "save" =>
            {
              action,
              status: "denied",
              reason: Some("cannot-overwrite-source-format"),
              scope: Some("document"),
              required_resources: [],
            }
          "view" if has_preview && is_iwork_format(format) =>
            {
              action,
              status: "supported",
              reason: Some("embedded-preview-only"),
              scope: Some("preview"),
              required_resources: [],
            }
          _ =>
            {
              action,
              status: "limited",
              reason: Some("external-importer-required"),
              scope: Some("document"),
              required_resources: ["\{family}-import.wasm"],
            }
        }
      })
    Ok =>
      actions.map(action => {
        if macro_enabled && (action == "edit" || action == "save") {
          {
            action,
            status: "limited",
            reason: Some("macro-preservation-required"),
            scope: Some("macros"),
            required_resources: ["full-session"],
          }
        } else {
          {
            action,
            status: "supported",
            reason: None,
            scope: None,
            required_resources: [],
          }
        }
      })
    Incomplete =>
      actions.map(action => {
        action,
        status: "unknown",
        reason: Some("probe-budget-exceeded"),
        scope: Some("container"),
        required_resources: ["more-bytes"],
      })
    Encrypted =>
      actions.map(action => {
        action,
        status: "denied",
        reason: Some("encrypted-source"),
        scope: Some("document"),
        required_resources: ["decryption-credential"],
      })
    Corrupt =>
      actions.map(action => {
        action,
        status: "denied",
        reason: Some("corrupt-container"),
        scope: Some("document"),
        required_resources: [],
      })
    Conflict =>
      actions.map(action => {
        action,
        status: "denied",
        reason: Some("conflicting-main-parts"),
        scope: Some("package"),
        required_resources: [],
      })
    Unsupported =>
      actions.map(action => {
        action,
        status: "denied",
        reason: Some("unsupported-format"),
        scope: Some("document"),
        required_resources: [],
      })
  }
  base.append(p42_capabilities(format, status, has_preview))
  base
}

///|
fn ProbeReader::report(
  self : ProbeReader,
  format : ProbeFormat,
  status : ProbeStatus,
  encrypted : Bool?,
  container : String,
  metadata : ProbeMetadata,
  macro_enabled~ : Bool = false,
  has_preview~ : Bool = false,
) -> ProbeReport {
  {
    mode: "quick",
    format,
    status,
    encrypted,
    container,
    importer_family: format.importer_family(),
    target_format: format.target_format(),
    metadata,
    capabilities: quick_capabilities(format, status, macro_enabled, has_preview),
    risks: self.risks,
    diagnostics: self.diagnostics,
    diagnostics_truncated: self.diagnostics_truncated,
    missing: self.missing,
    metrics: self.metrics(),
  }
}

///|
fn fit_offset_i32(value : Int64) -> Int32 {
  if value >= 0L && value <= 2147483647L {
    @archive.fit_budget_i32(value)
  } else {
    -1
  }
}

///|
fn u16_le(data : BytesView, offset : Int32) -> Int32 {
  data[offset].to_int() | (data[offset + 1].to_int() << 8)
}

///|
fn u32_le(data : BytesView, offset : Int32) -> UInt32 {
  data[offset].to_uint() |
  (data[offset + 1].to_uint() << 8) |
  (data[offset + 2].to_uint() << 16) |
  (data[offset + 3].to_uint() << 24)
}

///|
fn i32_le(data : BytesView, offset : Int32) -> Int32 {
  u32_le(data, offset).reinterpret_as_int()
}

///|
fn u64_le_nonneg(data : BytesView, offset : Int32) -> Int64? {
  let mut value = 0L
  for i in 0..<8 {
    value = value | (data[offset + i].to_int64() << (i * 8))
  }
  if value >= 0L {
    Some(value)
  } else {
    None
  }
}

///|
fn find_bytes(
  haystack : BytesView,
  needle : BytesView,
  start~ : Int32 = 0,
) -> Int32? {
  let nlen = needle.length()
  if nlen == 0 {
    return Some(start)
  }
  if start < 0 || haystack.length() - start < nlen {
    return None
  }
  let limit = haystack.length() - nlen
  for i = start; i <= limit; i = i + 1 {
    if haystack[i:i + nlen] == needle {
      return Some(i)
    }
  }
  None
}

///|
fn rfind_bytes(haystack : BytesView, needle : BytesView) -> Int32? {
  let nlen = needle.length()
  if nlen == 0 {
    return Some(haystack.length())
  }
  if haystack.length() < nlen {
    return None
  }
  for i = haystack.length() - nlen; i >= 0; i = i - 1 {
    if haystack[i:i + nlen] == needle {
      return Some(i)
    }
  }
  None
}
