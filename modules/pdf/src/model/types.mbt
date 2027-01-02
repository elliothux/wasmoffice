///|
/// Core PDF value types, errors, limits, security metadata, and metrics.
///
/// Zero OOXML, Office, font, layout, view, canvas, or color manager dependencies.

///|
/// Structured errors across PDF parsing, editing, and incremental writeback.
#derive(Eq, Debug)
pub(all) suberror PdfError {
  InvalidHeader(reason~ : String)
  InvalidSyntax(reason~ : String, offset~ : Int32)
  InvalidXref(reason~ : String)
  InvalidObject(obj_num~ : Int32, gen_num~ : Int32, reason~ : String)
  UnsupportedFilter(name~ : String)
  UnsupportedConstruct(reason~ : String)
  PermissionDenied(detail~ : String)
  InvalidTarget(reason~ : String)
  VersionMismatch(expected~ : UInt64, actual~ : UInt64)
  StaleSnapshot(reason~ : String)
  BudgetExceeded(kind~ : String, actual~ : Int32, limit~ : Int32)
  Cancelled(reason~ : String)
  ReplayMismatch(reason~ : String)
  RedactionResidueDetected(reason~ : String)
  IoError(reason~ : String)
  ClosedSession(reason~ : String)
}

///|
/// Format a human-readable diagnostic message for `PdfError`.
pub fn PdfError::message(self : PdfError) -> String {
  match self {
    InvalidHeader(reason~) => "invalid PDF header: \{reason}"
    InvalidSyntax(reason~, offset~) =>
      "PDF syntax error at offset \{offset}: \{reason}"
    InvalidXref(reason~) => "invalid PDF xref: \{reason}"
    InvalidObject(obj_num~, gen_num~, reason~) =>
      "invalid PDF object \{obj_num} \{gen_num} R: \{reason}"
    UnsupportedFilter(name~) => "unsupported PDF stream filter: \{name}"
    UnsupportedConstruct(reason~) => "unsupported PDF construct: \{reason}"
    PermissionDenied(detail~) => "permission denied: \{detail}"
    InvalidTarget(reason~) => "invalid PDF target: \{reason}"
    VersionMismatch(expected~, actual~) =>
      "source version mismatch: expected \{expected}, actual \{actual}"
    StaleSnapshot(reason~) => "stale snapshot: \{reason}"
    BudgetExceeded(kind~, actual~, limit~) =>
      "budget exceeded (\{kind}): \{actual} > \{limit}"
    Cancelled(reason~) => "cancelled: \{reason}"
    ReplayMismatch(reason~) => "replay mismatch: \{reason}"
    RedactionResidueDetected(reason~) => "redaction residue detected: \{reason}"
    IoError(reason~) => "PDF I/O error: \{reason}"
    ClosedSession(reason~) => reason
  }
}

///|
/// Convert a `CoreError` raised by `core/base` or `core/transaction` into `PdfError`.
pub fn core_error_to_pdf(err : @base.CoreError) -> PdfError {
  match err {
    @base.Cancelled(reason~) => Cancelled(reason~)
    @base.PermissionDenied(detail~, ..) => PermissionDenied(detail~)
    @base.BudgetExceeded(kind~, actual~, limit~) =>
      BudgetExceeded(kind~, actual~, limit~)
    @base.InvalidTarget(reason~) => InvalidTarget(reason~)
    @base.InvalidAnchor(reason~, ..) => InvalidTarget(reason~)
    @base.OutOfBounds(index~, len~) =>
      InvalidTarget(reason="index \{index} out of bounds for length \{len}")
    @base.CandidateConflict(reason~, ..) => StaleSnapshot(reason~)
    @base.ReplayMismatch(reason~) => ReplayMismatch(reason~)
    @base.ResourceViolation(reason~, ..) => UnsupportedConstruct(reason~)
    @base.CorruptFormat(part~, reason~) =>
      InvalidSyntax(reason="\{part}: \{reason}", offset=0)
    @base.UnsupportedConstruct(reason~) => UnsupportedConstruct(reason~)
    @base.ClosedSession(reason~) => ClosedSession(reason~)
    @base.VersionMismatch(expected~, actual~, ..) =>
      VersionMismatch(expected~, actual~)
    @base.IoError(reason~) => IoError(reason~)
  }
}

///|
/// Convert a `PdfError` into `@base.CoreError` for `DomainSession` closures.
pub fn pdf_error_to_core(err : PdfError) -> @base.CoreError {
  match err {
    Cancelled(reason~) => @base.Cancelled(reason~)
    PermissionDenied(detail~) =>
      @base.PermissionDenied(
        permission=@base.Permission::EditStructure,
        detail~,
      )
    BudgetExceeded(kind~, actual~, limit~) =>
      @base.BudgetExceeded(kind~, actual~, limit~)
    InvalidTarget(reason~) => @base.InvalidTarget(reason~)
    VersionMismatch(expected~, actual~) =>
      @base.VersionMismatch(
        expected~,
        actual~,
        reason="source version mismatch: expected \{expected}, actual \{actual}",
      )
    StaleSnapshot(reason~) =>
      @base.CandidateConflict(
        reason~,
        target=None,
        expected_rev=None,
        actual_rev=None,
      )
    ReplayMismatch(reason~) => @base.ReplayMismatch(reason~)
    RedactionResidueDetected(reason~) =>
      @base.CorruptFormat(part="pdf-redaction", reason~)
    IoError(reason~) => @base.IoError(reason~)
    UnsupportedConstruct(reason~) => @base.UnsupportedConstruct(reason~)
    UnsupportedFilter(name~) =>
      @base.UnsupportedConstruct(
        reason="unsupported PDF stream filter: \{name}",
      )
    InvalidHeader(reason~) =>
      @base.CorruptFormat(part="pdf", reason="invalid PDF header: \{reason}")
    InvalidSyntax(reason~, offset~) =>
      @base.CorruptFormat(
        part="pdf",
        reason="PDF syntax error at offset \{offset}: \{reason}",
      )
    InvalidXref(reason~) =>
      @base.CorruptFormat(part="pdf", reason="invalid PDF xref: \{reason}")
    InvalidObject(obj_num~, gen_num~, reason~) =>
      @base.CorruptFormat(
        part="pdf",
        reason="PDF object \{obj_num} \{gen_num} R: \{reason}",
      )
    ClosedSession(reason~) => @base.ClosedSession(reason~)
  }
}

///|
/// Indirect object reference `obj_num gen_num R`.
#derive(Compare, Eq, Hash, Debug)
pub(all) struct PdfObjRef {
  obj_num : Int32
  gen_num : Int32
}

///|
/// Construct a validated indirect object reference (`obj_num > 0`, `gen_num >= 0`).
pub fn PdfObjRef::new(
  obj_num : Int32,
  gen_num : Int32,
) -> PdfObjRef raise PdfError {
  guard obj_num > 0 && gen_num >= 0 else {
    raise InvalidObject(
      obj_num~,
      gen_num~,
      reason="indirect object reference must have obj_num > 0 and gen_num >= 0",
    )
  }
  { obj_num, gen_num, }
}

///|
/// Format as canonical PDF indirect reference syntax `N G R`.
pub fn PdfObjRef::to_pdf_string(self : PdfObjRef) -> String {
  "\{self.obj_num} \{self.gen_num} R"
}

///|
/// PDF rectangle `[llx lly urx ury]` in user space units (1/72 inch).
#derive(Eq, Debug)
pub(all) struct PdfRect {
  llx : Double
  lly : Double
  urx : Double
  ury : Double
}

///|
/// Construct a normalized PDF rectangle where `llx <= urx` and `lly <= ury`.
pub fn PdfRect::normalized(self : PdfRect) -> PdfRect {
  let (llx, urx) = if self.llx <= self.urx {
    (self.llx, self.urx)
  } else {
    (self.urx, self.llx)
  }
  let (lly, ury) = if self.lly <= self.ury {
    (self.lly, self.ury)
  } else {
    (self.ury, self.lly)
  }
  { llx, lly, urx, ury, }
}

///|
/// Width of the rectangle.
pub fn PdfRect::width(self : PdfRect) -> Double {
  let r = self.normalized()
  r.urx - r.llx
}

///|
/// Height of the rectangle.
pub fn PdfRect::height(self : PdfRect) -> Double {
  let r = self.normalized()
  r.ury - r.lly
}

///|
/// Return whether `b` is a PDF whitespace byte (ISO 32000-1 §7.2.2).
pub fn is_pdf_ws(b : Byte) -> Bool {
  match b {
    0x00 | 0x09 | 0x0A | 0x0C | 0x0D | 0x20 => true
    _ => false
  }
}

///|
/// Return whether `b` is a PDF delimiter byte (ISO 32000-1 §7.2.2).
pub fn is_pdf_delim(b : Byte) -> Bool {
  match b {
    b'(' | b')' | b'<' | b'>' | b'[' | b']' | b'{' | b'}' | b'/' | b'%' => true
    _ => false
  }
}

///|
/// Decode a single ASCII hex digit byte into `0..15`, or `None`.
pub fn pdf_hex_nibble(b : Byte) -> Int32? {
  if b >= b'0' && b <= b'9' {
    Some((b - b'0').to_int())
  } else if b >= b'a' && b <= b'f' {
    Some((b - b'a').to_int() + 10)
  } else if b >= b'A' && b <= b'F' {
    Some((b - b'A').to_int() + 10)
  } else {
    None
  }
}

///|
/// Raise `Cancelled` if `cancel` has been triggered.
pub fn check_pdf_cancel(
  cancel : @base.CancellationToken,
) -> Unit raise PdfError {
  if cancel.is_cancelled() {
    raise Cancelled(
      reason=match cancel.reason() {
        Some(r) => r
        None => "cancelled"
      },
    )
  }
}

///|
/// Parsed PDF object value.
/// For lazy `Stream` objects opened by `reader`, `raw_bytes` may be empty while
/// `byte_start` and `byte_len` locate the compressed stream bytes in the source buffer.
#derive(Eq, Debug)
pub(all) enum PdfValue {
  Null
  Bool(Bool)
  Int(Int64)
  Real(Double)
  Str(Bytes)
  Name(String)
  Array(ReadOnlyArray[PdfValue])
  Dict(Array[(String, PdfValue)])
  Stream(
    dict~ : Array[(String, PdfValue)],
    raw_bytes~ : Bytes,
    byte_start~ : Int32,
    byte_len~ : Int32,
  )
  Ref(PdfObjRef)
}

///|
/// Look up the last matching entry for `key` in a PDF dictionary entry list.
pub fn dict_entries_get(
  entries : Array[(String, PdfValue)],
  key : String,
) -> PdfValue? {
  let mut i = entries.length() - 1
  while i >= 0 {
    let (k, v) = entries[i]
    if k == key {
      return Some(v)
    }
    i -= 1
  }
  None
}

///|
/// Look up `key` when `self` is a `Dict` or `Stream`.
pub fn PdfValue::dict_get(self : PdfValue, key : String) -> PdfValue? {
  match self {
    Dict(entries) => dict_entries_get(entries, key)
    Stream(dict~, ..) => dict_entries_get(dict, key)
    _ => None
  }
}

///|
/// Extract an integer value if `self` is `Int`.
pub fn PdfValue::as_int(self : PdfValue) -> Int64? {
  match self {
    Int(v) => Some(v)
    _ => None
  }
}

///|
/// Extract a numeric value as `Double` if `self` is `Int` or `Real`.
pub fn PdfValue::as_number(self : PdfValue) -> Double? {
  match self {
    Int(v) => Some(v.to_double())
    Real(v) => Some(v)
    _ => None
  }
}

///|
/// Extract a name string if `self` is `Name`.
pub fn PdfValue::as_name(self : PdfValue) -> String? {
  match self {
    Name(s) => Some(s)
    _ => None
  }
}

///|
/// Extract a byte string if `self` is `Str`.
pub fn PdfValue::as_str_bytes(self : PdfValue) -> Bytes? {
  match self {
    Str(b) => Some(b)
    _ => None
  }
}

///|
/// Extract an indirect object reference if `self` is `Ref`.
pub fn PdfValue::as_ref(self : PdfValue) -> PdfObjRef? {
  match self {
    Ref(r) => Some(r)
    _ => None
  }
}

///|
/// Extract array elements if `self` is `Array`.
pub fn PdfValue::as_array(self : PdfValue) -> ReadOnlyArray[PdfValue]? {
  match self {
    Array(items) => Some(items)
    _ => None
  }
}

///|
/// Extract dictionary entries if `self` is `Dict` or `Stream`.
pub fn PdfValue::as_dict(self : PdfValue) -> Array[(String, PdfValue)]? {
  match self {
    Dict(entries) => Some(entries)
    Stream(dict~, ..) => Some(dict)
    _ => None
  }
}

///|
/// Parse a 4-number PDF rectangle array `[llx lly urx ury]`.
pub fn PdfValue::as_rect(self : PdfValue) -> PdfRect? {
  match self {
    Array(items) if items.length() == 4 =>
      match
        (
          items[0].as_number(),
          items[1].as_number(),
          items[2].as_number(),
          items[3].as_number(),
        ) {
        (Some(llx), Some(lly), Some(urx), Some(ury)) =>
          Some({ llx, lly, urx, ury, })
        _ => None
      }
    _ => None
  }
}

///|
/// Normalize a PDF page rotation angle to `0 | 90 | 180 | 270`.
/// Rejects any angle that is not an exact multiple of 90 degrees.
pub fn normalize_rotation(degrees : Int32) -> Int32 raise PdfError {
  let rem = degrees % 90
  if rem != 0 {
    raise InvalidTarget(
      reason="PDF page rotation must be a multiple of 90 degrees, got \{degrees}",
    )
  }
  let m = degrees % 360
  if m < 0 {
    m + 360
  } else {
    m
  }
}

///|
/// Cross-reference structure of the latest PDF revision.
#derive(Eq, Debug)
pub(all) enum PdfXrefStyle {
  ClassicTable
  XRefStream
}

///|
/// Resource bounds enforced across parsing, decoding, and tree traversal.
#derive(Eq, Debug)
pub(all) struct PdfLimits {
  max_objects : Int32
  max_tree_depth : Int32
  max_stream_bytes : Int32
  max_header_scan : Int32
  max_xref_sections : Int32
  max_objstm_objects : Int32
}

///|
/// Safe default resource limits for in-memory PDF processing.
pub fn PdfLimits::default() -> PdfLimits {
  {
    max_objects: 200000,
    max_tree_depth: 64,
    max_stream_bytes: 64 * 1024 * 1024,
    max_header_scan: 1024,
    max_xref_sections: 1024,
    max_objstm_objects: 50000,
  }
}

///|
/// Security, encryption, and digital-signature summary detected on open.
#derive(Eq, Debug)
pub(all) struct PdfSecurityInfo {
  is_encrypted : Bool
  encryption_detail : String?
  has_signatures : Bool
  signature_count : Int32
  doc_mdp_perm : Int32?
  can_modify_pages : Bool
}

///|
/// Construct a clean, unrestricted `PdfSecurityInfo`.
pub fn PdfSecurityInfo::unrestricted() -> PdfSecurityInfo {
  {
    is_encrypted: false,
    encryption_detail: None,
    has_signatures: false,
    signature_count: 0,
    doc_mdp_perm: None,
    can_modify_pages: true,
  }
}

///|
/// Live operational telemetry recorded during PDF open and on-demand decoding.
#derive(Eq, Debug)
pub struct PdfOpenMetrics {
  mut bytes_read : Int32
  mut parsed_objects_count : Int32
  mut decoded_content_streams : Int32
  mut decoded_image_streams : Int32
  mut xref_sections_parsed : Int32
}

///|
/// Create zero-initialized open metrics.
pub fn PdfOpenMetrics::new() -> PdfOpenMetrics {
  {
    bytes_read: 0,
    parsed_objects_count: 0,
    decoded_content_streams: 0,
    decoded_image_streams: 0,
    xref_sections_parsed: 0,
  }
}

///|
/// Return an immutable value snapshot of current metrics.
pub fn PdfOpenMetrics::snapshot(self : PdfOpenMetrics) -> PdfOpenMetrics {
  {
    bytes_read: self.bytes_read,
    parsed_objects_count: self.parsed_objects_count,
    decoded_content_streams: self.decoded_content_streams,
    decoded_image_streams: self.decoded_image_streams,
    xref_sections_parsed: self.xref_sections_parsed,
  }
}

///|
/// Increment recorded bytes read.
pub fn PdfOpenMetrics::add_bytes_read(self : PdfOpenMetrics, n : Int32) -> Unit {
  if n > 0 {
    self.bytes_read += n
  }
}

///|
/// Increment parsed indirect/compressed object count.
pub fn PdfOpenMetrics::inc_parsed_objects(self : PdfOpenMetrics) -> Unit {
  self.parsed_objects_count += 1
}

///|
/// Increment decoded `/Contents` stream count.
pub fn PdfOpenMetrics::inc_decoded_content_streams(
  self : PdfOpenMetrics,
) -> Unit {
  self.decoded_content_streams += 1
}

///|
/// Increment decoded image stream count.
pub fn PdfOpenMetrics::inc_decoded_image_streams(self : PdfOpenMetrics) -> Unit {
  self.decoded_image_streams += 1
}

///|
/// Increment parsed xref table / stream section count.
pub fn PdfOpenMetrics::inc_xref_sections_parsed(self : PdfOpenMetrics) -> Unit {
  self.xref_sections_parsed += 1
}

///|
/// Telemetry describing an incremental PDF writeback result.
#derive(Eq, Debug)
pub(all) struct PdfSaveMetrics {
  original_bytes_len : Int32
  appended_suffix_len : Int32
  output_bytes_len : Int32
  rewritten_objects : Int32
  prefix_preserved : Bool
}

///|
/// Trailer metadata required for byte-preserving incremental writeback.
#derive(Eq, Debug)
pub(all) struct PdfTrailerMeta {
  root_ref : PdfObjRef
  info_ref : PdfObjRef?
  id_raw : Bytes?
  size : Int32
  last_startxref : Int32
  xref_style : PdfXrefStyle
  is_hybrid : Bool
  pdf_offset : Int32
  header_version : String
}

///|
/// Result of fetching the raw dictionary bytes of an indirect object for patching.
#derive(Eq, Debug)
pub(all) enum PdfRawDictResult {
  Found(Bytes)
  Missing
  Corrupt(String)
}

///|
/// Decoupled source handle passed to `wasmoffice/pdf/writer` so `writer` never depends on `reader`.
pub(all) struct PdfIncrementalSource {
  original_bytes : Bytes
  trailer : PdfTrailerMeta
  security : PdfSecurityInfo
  source_version : @base.VersionId
  resolve_raw_dict : (PdfObjRef) -> PdfRawDictResult
}
