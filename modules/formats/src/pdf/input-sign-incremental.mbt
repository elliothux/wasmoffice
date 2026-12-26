///|
pub const SignMinReservedContentsBytes : Int32 = 64

///|
pub const SignDefaultReservedContentsBytes : Int32 = 8192

///|
pub const SignMaxReservedContentsBytes : Int32 = 262144

///|
priv struct PdfTailXrefInfo {
  isXrefStream : Bool
  startXref : Int32
  trailer : @syntax.PdfObject
  size : Int32
}

///|
priv struct PdfPendingSign {
  requestId : String
  sourceDigest : String
  revision : Int32
  sourceLen : Int32
  candidateBytes : Bytes
  contentsHexStart : Int32
  reservedContentsBytes : Int32
  byteRange : Array[Int32]
}

///|
pub(all) struct PdfPrepareSignResult {
  requestId : String
  sourceDigest : String
  revision : Int32
  byteRange : Array[Int32]
  reservedContentsBytes : Int32
  digestSha256 : String
  signedData : Bytes
}

///|
pub(all) struct PdfCommitSignResult {
  requestId : String
  sourceDigest : String
  revision : Int32
  byteRange : Array[Int32]
  contentsLength : Int32
  bytes : Bytes
}

///|
fn inspect_pdf_tail_xref(
  bytes : Bytes,
  budget : PdfBudget,
) -> PdfTailXrefInfo raise @failure.Failure {
  guard bytes.length() >= 8 else {
    @failure.reject("invalid-pdf", "PDF input is too short for xref inspection")
  }
  let tail_len = bytes.length().min(65536)
  let tail = bytes[bytes.length() - tail_len:]
  let start_xref = @pdfreader.pdf_read_startxref_position(tail) catch {
    _ => @failure.reject("invalid-pdf", "Missing or invalid PDF startxref")
  }
  guard start_xref > 0 && start_xref < bytes.length() else {
    @failure.reject("invalid-pdf", "PDF startxref offset is out of bounds")
  }
  let slice = bytes[start_xref:]
  let (section, _) = parse_range_xref(slice) catch {
    _ =>
      @failure.reject("invalid-pdf", "Failed to parse latest PDF xref section")
  }
  let _ = budget
  let is_xref_stream = section.stream_object_number is Some(_)
  let mut max_size = match raw(section.trailer, "Size") {
    @syntax.PdfInteger(s) if s > 0 => s
    _ => 1
  }
  for entry in section.entries {
    if entry.object_number + 1 > max_size {
      max_size = entry.object_number + 1
    }
  }
  if section.stream_object_number is Some(num) && num + 1 > max_size {
    max_size = num + 1
  }
  {
    isXrefStream: is_xref_stream,
    startXref: start_xref,
    trailer: section.trailer.deep_copy(),
    size: max_size,
  }
}

///|
fn push_be_int(output : Array[Byte], value : Int32, width : Int32) -> Unit {
  for i in 0..<width {
    let shift = width - 1 - i
    output.push(((value >> (shift * 8)) & 0xff).to_byte())
  }
}

///|
fn clean_incremental_trailer(
  base_trailer : @syntax.PdfObject,
  prev_xref : Int32,
  size : Int32,
) -> @syntax.PdfObject raise {
  let mut trailer = base_trailer.deep_copy()
  for
    key in ["XRefStm", "W", "Index", "Type", "Length", "Filter", "DecodeParms"] {
    trailer = trailer.remove_dict_entry(pdf_name(key))
  }
  trailer = trailer.with_entry(pdf_name("Size"), @syntax.PdfInteger(size))
  trailer.with_entry(pdf_name("Prev"), @syntax.PdfInteger(prev_xref))
}

///|
fn build_xref_index_runs(
  sorted_entries : Array[(Int32, Int32)],
) -> (Array[@syntax.PdfObject], Bytes) {
  let index_arr : Array[@syntax.PdfObject] = []
  let data : Array[Byte] = Array(capacity=sorted_entries.length() * 7)
  let mut i = 0
  while i < sorted_entries.length() {
    let start = sorted_entries[i].0
    let mut end = i + 1
    while end < sorted_entries.length() &&
          sorted_entries[end].0 == sorted_entries[end - 1].0 + 1 {
      end += 1
    }
    index_arr.push(@syntax.PdfInteger(start))
    index_arr.push(@syntax.PdfInteger(end - i))
    for k in i..<end {
      // Type 1: uncompressed in-use object at byte offset, generation 0.
      data.push(b'\x01')
      push_be_int(data, sorted_entries[k].1, 4)
      push_be_int(data, 0, 2)
    }
    i = end
  }
  (index_arr, Bytes::from_array(data))
}

///|
fn append_xref_section_to_suffix(
  suffix : Array[Byte],
  base_len : Int32,
  xref_info : PdfTailXrefInfo,
  offsets : Array[(Int32, Int32)],
  next_obj : Int32,
) -> Unit raise {
  let start = base_len + suffix.length()
  if xref_info.isXrefStream {
    let xref_num = next_obj
    let final_size = xref_num + 1
    let all_entries = offsets.copy()
    all_entries.push((xref_num, start))
    all_entries.sort_by((a, b) => a.0.compare(b.0))
    let (index_arr, stream_data) = build_xref_index_runs(all_entries)
    let xref_dict = clean_incremental_trailer(
        xref_info.trailer,
        xref_info.startXref,
        final_size,
      )
      .with_entry(pdf_name("Type"), tag("XRef"))
      .with_entry(
        pdf_name("W"),
        @syntax.PdfArray([
          @syntax.PdfInteger(1),
          @syntax.PdfInteger(4),
          @syntax.PdfInteger(2),
        ]),
      )
      .with_entry(pdf_name("Index"), @syntax.PdfArray(index_arr))
      .with_entry(pdf_name("Length"), @syntax.PdfInteger(stream_data.length()))
    let xref_obj = @syntax.pdf_stream(xref_dict, @syntax.StreamGot(stream_data))
    append_pdf_bytes(suffix, @utf8.encode("\{xref_num} 0 obj\n"))
    append_pdf_bytes(suffix, @pdflite.pdf_write_object(xref_obj))
    append_pdf_bytes(
      suffix,
      @utf8.encode("\nendobj\nstartxref\n\{start}\n%%EOF\n"),
    )
  } else {
    let sorted = offsets.copy()
    sorted.sort_by((a, b) => a.0.compare(b.0))
    let xref_sb = StringBuilder()
    xref_sb.write_string("xref\n")
    let mut i = 0
    while i < sorted.length() {
      let run_start = sorted[i].0
      let mut end = i + 1
      while end < sorted.length() && sorted[end].0 == sorted[end - 1].0 + 1 {
        end += 1
      }
      xref_sb.write_string("\{run_start} \{end - i}\n")
      for k in i..<end {
        xref_sb.write_string("\{pdf_xref_offset(sorted[k].1)} 00000 n \n")
      }
      i = end
    }
    append_pdf_bytes(suffix, @utf8.encode(xref_sb.to_string()))
    let trailer = clean_incremental_trailer(
      xref_info.trailer,
      xref_info.startXref,
      next_obj,
    )
    append_pdf_bytes(suffix, b"trailer\n")
    append_pdf_bytes(suffix, @pdflite.pdf_write_object(trailer))
    append_pdf_bytes(suffix, @utf8.encode("\nstartxref\n\{start}\n%%EOF\n"))
  }
}

///|
fn build_incremental_pdf_bytes(
  base_bytes : Bytes,
  xref_info : PdfTailXrefInfo,
  updates : Array[(Int32, @syntax.PdfObject)],
  next_obj : Int32,
  budget : PdfBudget,
) -> Bytes raise {
  let suffix : Array[Byte] = []
  if base_bytes.is_empty() || base_bytes[base_bytes.length() - 1] != b'\n' {
    suffix.push(b'\n')
  }
  let offsets : Array[(Int32, Int32)] = []
  for pair in updates {
    let (num, obj) = pair
    let offset = base_bytes.length() + suffix.length()
    guard offset <= budget.outputBytes else {
      @failure.reject("limit-exceeded", "Incremental PDF output exceeds budget")
    }
    ignore(object_size(obj, 0, (budget.outputBytes - offset).to_int64()))
    offsets.push((num, offset))
    append_pdf_bytes(suffix, @utf8.encode("\{num} 0 obj\n"))
    append_pdf_bytes(suffix, @pdflite.pdf_write_object(obj))
    append_pdf_bytes(suffix, b"\nendobj\n")
  }
  append_xref_section_to_suffix(
    suffix,
    base_bytes.length(),
    xref_info,
    offsets,
    next_obj,
  )
  guard base_bytes.length().to_int64() + suffix.length().to_int64() <=
    budget.outputBytes.to_int64() else {
    @failure.reject("limit-exceeded", "Incremental PDF output exceeds budget")
  }
  base_bytes + Bytes::from_array(suffix)
}

///|
fn sign_write_fixed_10(
  target : Array[Byte],
  offset : Int32,
  value : Int32,
) -> Unit {
  let digits = pdf_xref_offset(value)
  for i in 0..<10 {
    target[offset + i] = digits.code_unit_at(i).to_byte()
  }
}

///|
fn sign_unique_field_name(existing_names : Set[String]) -> String {
  for i in 1..<10000 {
    let candidate = "Signature\{i}"
    if !existing_names.contains(candidate) {
      return candidate
    }
  }
  "Signature"
}

///|
fn sign_encode_ascii_bytes(text : String) -> Bytes {
  @utf8.encode(text)
}

///|
fn sign_safe_name_token(
  value : String,
  label : String,
) -> String raise @failure.Failure {
  guard !value.is_empty() && value.length() <= 128 else {
    @failure.reject(
      "invalid-operation",
      "PDF signature \{label} name length is invalid",
    )
  }
  for ch in value {
    let c = ch.to_int()
    guard c >= 33 && c <= 126 && !"/()<>[]{}%#".contains(ch.to_string()) else {
      @failure.reject(
        "invalid-operation",
        "PDF signature \{label} contains unsupported characters",
      )
    }
  }
  value
}

///|
/// Prepare an incremental PDF signing candidate without mutating the session.
/// Returns the frozen request identity, byte range, SHA-256 digest, and the
/// exact concatenated byte ranges to be signed by the host signer.
pub fn PdfSession::prepare_incremental_sign(
  self : PdfSession,
  revision : Int32,
  field_name~ : String? = None,
  page_id~ : String? = None,
  rect~ : Array[Double]? = None,
  reason~ : String? = None,
  location~ : String? = None,
  signer_name~ : String? = None,
  signing_time~ : String? = None,
  filter~ : String? = None,
  sub_filter~ : String? = None,
  doc_mdp_p~ : Int32? = None,
  reserved_contents_bytes~ : Int32 = SignDefaultReservedContentsBytes,
  request_id~ : String? = None,
) -> PdfPrepareSignResult raise @failure.Failure {
  self.check(revision)
  guard self.ranged is None else {
    @failure.reject(
      "unsupported-pdf", "Range-backed PDF incremental signing is not supported in memory",
    )
  }
  if self.permissions.encrypted {
    @failure.reject(
      "protected-content", "Encrypted PDF cannot be incrementally signed",
    )
  }
  if self.stateId != 0 {
    @failure.reject(
      "protected-content", "Save unsaved in-memory edits as a verified baseline before signing",
    )
  }
  if !self.recoveryDiagnostics.is_empty() {
    @failure.reject(
      "protected-content", "Structurally recovered PDF cannot be incrementally signed",
    )
  }
  if self.generations.values().any(g => g != 0) {
    @failure.reject(
      "protected-content", "PDF with nonzero object generations cannot be incrementally signed",
    )
  }
  if !self.readOnlyReason.is_empty() &&
    !self.permissions.signed &&
    !self.permissions.certified {
    @failure.reject("protected-content", self.readOnlyReason)
  }
  guard reserved_contents_bytes >= SignMinReservedContentsBytes &&
    reserved_contents_bytes <= SignMaxReservedContentsBytes else {
    @failure.reject(
      "limit-exceeded",
      "reservedContentsBytes must be between \{SignMinReservedContentsBytes} and \{SignMaxReservedContentsBytes}",
    )
  }
  if doc_mdp_p is Some(p) {
    guard p >= 1 && p <= 3 else {
      @failure.reject("invalid-operation", "docMdpP must be 1, 2, or 3")
    }
  }
  let filter_name = sign_safe_name_token(
    filter.unwrap_or("Adobe.PPKLite"),
    "Filter",
  )
  let sub_filter_name = sign_safe_name_token(
    sub_filter.unwrap_or("adbe.pkcs7.detached"),
    "SubFilter",
  )
  let req_id = match request_id {
    Some(id) => {
      guard !id.is_empty() && id.length() <= 128 else {
        @failure.reject(
          "invalid-operation", "requestId must be 1..128 UTF-16 units",
        )
      }
      id
    }
    None => {
      let id = "sign-req-\{self.nextSignRequest}"
      self.nextSignRequest += 1
      id
    }
  }
  if reason is Some(r) {
    guard r.length() <= 1024 else {
      @failure.reject(
        "limit-exceeded", "Signature reason exceeds 1024 UTF-16 units",
      )
    }
  }
  if location is Some(l) {
    guard l.length() <= 1024 else {
      @failure.reject(
        "limit-exceeded", "Signature location exceeds 1024 UTF-16 units",
      )
    }
  }
  if signer_name is Some(n) {
    guard n.length() <= 256 else {
      @failure.reject(
        "limit-exceeded", "Signature signerName exceeds 256 UTF-16 units",
      )
    }
  }
  if signing_time is Some(t) {
    guard t.length() <= 64 else {
      @failure.reject(
        "limit-exceeded", "Signature signingTime exceeds 64 UTF-16 units",
      )
    }
  }
  let source_bytes = self.original
  guard !source_bytes.is_empty() else {
    @failure.reject("invalid-pdf", "Source PDF bytes are unavailable")
  }
  pdf_bound(self.budget, () => {
    let (report, _) = self.inspect_signatures_internal()
    for entry in report.signatures {
      if entry.kind == "digital-signature" {
        if entry.permissionLevel == "no-changes" {
          @failure.reject(
            "protected-content", "Document certification (/DocMDP /P 1) forbids additional signatures",
          )
        }
        if entry.structureStatus == "invalid" {
          @failure.reject(
            "protected-content", "Existing signature structure is invalid; cannot append another signature",
          )
        }
      }
    }
    if doc_mdp_p is Some(_) && report.hasSignature {
      @failure.reject(
        "protected-content", "Certification (/DocMDP) is only allowed on an unsigned document",
      )
    }
    let existing_names : Set[String] = Set([])
    let mut target_empty : PdfSignatureEntry? = None
    for entry in report.signatures {
      if !entry.fieldName.is_empty() {
        existing_names.insert(entry.fieldName)
      }
      if field_name is Some(requested) && entry.fieldName == requested {
        if entry.kind == "digital-signature" {
          @failure.reject(
            "invalid-operation",
            "Signature field \{requested} is already signed",
          )
        }
        if entry.kind == "empty-field" && entry.objectNumber > 0 {
          target_empty = Some(entry)
        }
      }
    }
    let resolved_name = field_name.unwrap_or_else(() => {
      sign_unique_field_name(existing_names)
    })
    let target_page = match page_id {
      Some(id) => self.page(id)
      None => self.pages[0]
    }
    let user_rect = match rect {
      Some(r) => {
        guard r.length() == 4 &&
          r.all(v => !v.is_nan() && !v.is_inf()) &&
          r[2] >= 0.0 &&
          r[3] >= 0.0 &&
          r[0] >= -1.0e-3 &&
          r[1] >= -1.0e-3 &&
          r[0] + r[2] <= target_page.width + 1.0e-3 &&
          r[1] + r[3] <= target_page.height + 1.0e-3 else {
          @failure.reject(
            "invalid-position", "Signature widget rect is invalid or out of page bounds",
          )
        }
        let inv = target_page.matrix.inverse()
        let (x0, y0) = inv.point(r[0], r[1])
        let (x1, y1) = inv.point(r[0] + r[2], r[1] + r[3])
        @syntax.PdfArray([
          @syntax.PdfReal(x0.min(x1)),
          @syntax.PdfReal(y0.min(y1)),
          @syntax.PdfReal(x0.max(x1)),
          @syntax.PdfReal(y0.max(y1)),
        ])
      }
      None =>
        @syntax.PdfArray([
          @syntax.PdfInteger(0),
          @syntax.PdfInteger(0),
          @syntax.PdfInteger(0),
          @syntax.PdfInteger(0),
        ])
    }
    let xref_info = inspect_pdf_tail_xref(source_bytes, self.budget)
    let mut next_obj = xref_info.size
    for id, _ in self.generations {
      if id >= next_obj {
        next_obj = id + 1
      }
    }
    fn alloc() -> Int32 raise @failure.Failure {
      guard next_obj <= self.budget.objectNumber else {
        @failure.reject("limit-exceeded", "PDF object number budget exceeded")
      }
      let id = next_obj
      next_obj += 1
      id
    }
    let sig_val_num = alloc()
    let regular_updates : Array[(Int32, @syntax.PdfObject)] = []
    let catalog_num = self.document.root()
    let mut catalog = resolve(self.document, @syntax.PdfIndirect(catalog_num)).deep_copy()
    let mut catalog_changed = false
    if target_empty is Some(existing) {
      let field_obj = resolve(
        self.document,
        @syntax.PdfIndirect(existing.objectNumber),
      ).deep_copy()
      guard field_obj is PdfDictionary(_) else {
        @failure.reject(
          "invalid-pdf", "Target signature field is not a dictionary",
        )
      }
      regular_updates.push(
        (
          existing.objectNumber,
          field_obj.with_entry(pdf_name("V"), @syntax.PdfIndirect(sig_val_num)),
        ),
      )
      let form_ref = raw(catalog, "AcroForm")
      let form_obj = resolve(self.document, form_ref).deep_copy()
      if form_obj is PdfDictionary(_) {
        let updated_form = form_obj.with_entry(
          pdf_name("SigFlags"),
          @syntax.PdfInteger(3),
        )
        if form_ref is PdfIndirect(form_num) {
          regular_updates.push((form_num, updated_form))
        } else {
          catalog = catalog.with_entry(pdf_name("AcroForm"), updated_form)
          catalog_changed = true
        }
      }
    } else {
      let widget_num = alloc()
      let widget_obj = dict([
        ("Type", tag("Annot")),
        ("Subtype", tag("Widget")),
        ("FT", tag("Sig")),
        ("T", pdf_string(resolved_name)),
        ("V", @syntax.PdfIndirect(sig_val_num)),
        ("P", @syntax.PdfIndirect(target_page.number)),
        ("Rect", user_rect),
        ("F", @syntax.PdfInteger(132)),
      ])
      regular_updates.push((widget_num, widget_obj))
      let page_obj = resolve(
        self.document,
        @syntax.PdfIndirect(target_page.number),
      ).deep_copy()
      let annots_ref = raw(page_obj, "Annots")
      let existing_annots = match resolve(self.document, annots_ref) {
        PdfArray(items) => items.copy()
        PdfNull => []
        _ => @failure.reject("invalid-pdf", "Page /Annots must be an array")
      }
      existing_annots.push(@syntax.PdfIndirect(widget_num))
      regular_updates.push(
        (
          target_page.number,
          page_obj.with_entry(
            pdf_name("Annots"),
            @syntax.PdfArray(existing_annots),
          ),
        ),
      )
      let form_ref = raw(catalog, "AcroForm")
      let existing_form = resolve(self.document, form_ref)
      let form_obj = if existing_form is PdfDictionary(_) {
        existing_form.deep_copy()
      } else {
        dict([])
      }
      let existing_fields = match get(self.document, form_obj, "Fields") {
        PdfArray(items) => items.copy()
        PdfNull => []
        _ => @failure.reject("invalid-pdf", "AcroForm /Fields must be an array")
      }
      existing_fields.push(@syntax.PdfIndirect(widget_num))
      let updated_form = form_obj
        .with_entry(pdf_name("Fields"), @syntax.PdfArray(existing_fields))
        .with_entry(pdf_name("SigFlags"), @syntax.PdfInteger(3))
      if form_ref is PdfIndirect(form_num) {
        regular_updates.push((form_num, updated_form))
      } else {
        catalog = catalog.with_entry(pdf_name("AcroForm"), updated_form)
        catalog_changed = true
      }
    }
    if doc_mdp_p is Some(_) {
      let existing_perms = resolve(self.document, raw(catalog, "Perms"))
      let perms = if existing_perms is PdfDictionary(_) {
        existing_perms.deep_copy()
      } else {
        dict([])
      }
      catalog = catalog.with_entry(
        pdf_name("Perms"),
        perms.with_entry(pdf_name("DocMDP"), @syntax.PdfIndirect(sig_val_num)),
      )
      catalog_changed = true
    }
    if catalog_changed {
      regular_updates.push((catalog_num, catalog))
    }
    let suffix : Array[Byte] = []
    if source_bytes[source_bytes.length() - 1] != b'\n' {
      suffix.push(b'\n')
    }
    let offsets : Array[(Int32, Int32)] = []
    for pair in regular_updates {
      let (num, obj) = pair
      let offset = source_bytes.length() + suffix.length()
      offsets.push((num, offset))
      append_pdf_bytes(suffix, @utf8.encode("\{num} 0 obj\n"))
      append_pdf_bytes(suffix, @pdflite.pdf_write_object(obj))
      append_pdf_bytes(suffix, b"\nendobj\n")
    }
    let sig_val_offset = source_bytes.length() + suffix.length()
    offsets.push((sig_val_num, sig_val_offset))
    append_pdf_bytes(
      suffix,
      @utf8.encode(
        "\{sig_val_num} 0 obj\n<</Type /Sig /Filter /\{filter_name} /SubFilter /\{sub_filter_name} /ByteRange [",
      ),
    )
    let br_slot_0 = suffix.length()
    append_pdf_bytes(suffix, b"0000000000 ")
    let br_slot_1 = suffix.length()
    append_pdf_bytes(suffix, b"0000000000 ")
    let br_slot_2 = suffix.length()
    append_pdf_bytes(suffix, b"0000000000 ")
    let br_slot_3 = suffix.length()
    append_pdf_bytes(suffix, b"0000000000] /Contents ")
    let contents_open_rel = suffix.length()
    suffix.push(b'<')
    let contents_hex_start_rel = suffix.length()
    let hex_len = reserved_contents_bytes * 2
    for _ in 0..<hex_len {
      suffix.push(b'0')
    }
    suffix.push(b'>')
    let contents_close_rel = suffix.length()
    if signer_name is Some(n) {
      append_pdf_bytes(suffix, b" /Name ")
      append_pdf_bytes(suffix, @pdflite.pdf_write_object(pdf_string(n)))
    }
    if reason is Some(r) {
      append_pdf_bytes(suffix, b" /Reason ")
      append_pdf_bytes(suffix, @pdflite.pdf_write_object(pdf_string(r)))
    }
    if location is Some(l) {
      append_pdf_bytes(suffix, b" /Location ")
      append_pdf_bytes(suffix, @pdflite.pdf_write_object(pdf_string(l)))
    }
    if signing_time is Some(t) {
      append_pdf_bytes(suffix, b" /M ")
      append_pdf_bytes(
        suffix,
        @pdflite.pdf_write_object(@syntax.PdfString(sign_encode_ascii_bytes(t))),
      )
    }
    if doc_mdp_p is Some(p) {
      let ref_arr = @syntax.PdfArray([
        dict([
          ("Type", tag("SigRef")),
          ("TransformMethod", tag("DocMDP")),
          (
            "TransformParams",
            dict([
              ("Type", tag("TransformParams")),
              ("P", @syntax.PdfInteger(p)),
              ("V", tag("1.2")),
            ]),
          ),
        ]),
      ])
      append_pdf_bytes(suffix, b" /Reference ")
      append_pdf_bytes(suffix, @pdflite.pdf_write_object(ref_arr))
    }
    append_pdf_bytes(suffix, b">>\nendobj\n")
    append_xref_section_to_suffix(
      suffix,
      source_bytes.length(),
      xref_info,
      offsets,
      next_obj,
    )
    let total_len_i64 = source_bytes.length().to_int64() +
      suffix.length().to_int64()
    guard total_len_i64 <= self.budget.outputBytes.to_int64() else {
      @failure.reject(
        "limit-exceeded", "Incremental signing output exceeds budget",
      )
    }
    let total_len = total_len_i64.to_int()
    let a = 0
    let b = source_bytes.length() + contents_open_rel
    let c = source_bytes.length() + contents_close_rel
    let d = total_len - c
    guard b > 0 && c > b && d > 0 else {
      @failure.reject("invalid-pdf", "Computed signing ByteRange is invalid")
    }
    sign_write_fixed_10(suffix, br_slot_0, a)
    sign_write_fixed_10(suffix, br_slot_1, b)
    sign_write_fixed_10(suffix, br_slot_2, c)
    sign_write_fixed_10(suffix, br_slot_3, d)
    let candidate = source_bytes + Bytes::from_array(suffix)
    let signed_buf : Array[Byte] = Array(capacity=b + d)
    append_pdf_bytes(signed_buf, candidate[a:a + b])
    append_pdf_bytes(signed_buf, candidate[c:c + d])
    let signed_data = Bytes::from_array(signed_buf)
    let digest_hex = sig_sha256_hex(signed_data)
    let source_digest = sig_sha256_hex(source_bytes)
    let byte_range = [a, b, c, d]
    self.pendingSign = Some({
      requestId: req_id,
      sourceDigest: source_digest,
      revision: self.revision,
      sourceLen: source_bytes.length(),
      candidateBytes: candidate,
      contentsHexStart: source_bytes.length() + contents_hex_start_rel,
      reservedContentsBytes: reserved_contents_bytes,
      byteRange: byte_range,
    })
    {
      requestId: req_id,
      sourceDigest: source_digest,
      revision: self.revision,
      byteRange: byte_range,
      reservedContentsBytes: reserved_contents_bytes,
      digestSha256: digest_hex,
      signedData: signed_data,
    }
  })
}

///|
/// Commit a host-produced DER signature into the reserved incremental candidate,
/// verify source-prefix byte identity and ByteRange structure on the reopened
/// copy, and return the signed PDF copy without mutating the session.
pub fn PdfSession::commit_incremental_sign(
  self : PdfSession,
  revision : Int32,
  request_id : String,
  source_digest : String,
  signature_der : Bytes,
) -> PdfCommitSignResult raise @failure.Failure {
  let pending_opt = self.pendingSign
  // Always consume pendingSign on commit attempt so failures discard the candidate.
  self.pendingSign = None
  self.check(revision)
  guard pending_opt is Some(pending) else {
    @failure.reject(
      "invalid-operation", "No pending incremental signing request",
    )
  }
  guard pending.requestId == request_id else {
    @failure.reject(
      "stale-revision", "Signing requestId does not match pending request",
    )
  }
  guard pending.revision == self.revision && self.stateId == 0 else {
    @failure.reject(
      "stale-revision", "PDF revision changed before signing commit",
    )
  }
  guard pending.sourceDigest == source_digest &&
    self.original.length() == pending.sourceLen &&
    sig_sha256_hex(self.original) == pending.sourceDigest else {
    @failure.reject(
      "stale-revision", "Source PDF digest mismatch before signing commit",
    )
  }
  guard signature_der.length() > 0 else {
    @failure.reject(
      "invalid-operation", "Signature DER payload cannot be empty",
    )
  }
  guard signature_der.length() <= pending.reservedContentsBytes else {
    @failure.reject(
      "limit-exceeded",
      "Signature DER payload (\{signature_der.length()} bytes) exceeds reserved slot (\{pending.reservedContentsBytes} bytes)",
    )
  }
  pdf_bound(self.budget, () => {
    let out = pending.candidateBytes.to_array()
    let hex = sig_bytes_to_hex_upper(signature_der[:])
    for i in 0..<hex.length() {
      out[pending.contentsHexStart + i] = hex.code_unit_at(i).to_byte()
    }
    let signed_bytes = Bytes::from_array(out)
    guard signed_bytes.length() > pending.sourceLen &&
      signed_bytes[:pending.sourceLen] == self.original[:] else {
      @failure.reject(
        "invalid-pdf", "Signed candidate prefix does not match source PDF byte-for-byte",
      )
    }
    let verify_session = PdfSession::open(signed_bytes, self.budget)
    defer verify_session.close()
    let verify_report = verify_session.inspect_signatures(0)
    let ok = verify_report.signatures.any(entry => {
      entry.kind == "digital-signature" &&
      entry.structureStatus == "valid" &&
      entry.coversFullDocument &&
      entry.byteRange == Some(pending.byteRange)
    })
    guard ok else {
      @failure.reject(
        "invalid-pdf", "Signed candidate failed post-commit signature structure verification",
      )
    }
    {
      requestId: pending.requestId,
      sourceDigest: pending.sourceDigest,
      revision: self.revision,
      byteRange: pending.byteRange,
      contentsLength: signature_der.length(),
      bytes: signed_bytes,
    }
  })
}

///|
/// Cancel and discard any pending incremental signing candidate.
pub fn PdfSession::cancel_incremental_sign(
  self : PdfSession,
  request_id~ : String? = None,
) -> Bool {
  match self.pendingSign {
    None => false
    Some(pending) =>
      match request_id {
        None => {
          self.pendingSign = None
          true
        }
        Some(id) if pending.requestId == id => {
          self.pendingSign = None
          true
        }
        _ => false
      }
  }
}
