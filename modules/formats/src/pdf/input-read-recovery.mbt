///|
const PdfRecoveryScan : Int32 = 8388608

///|
const PdfRecoveryCandidates : Int32 = 65536

///|
const PdfRecoveryStreamSearch : Int32 = 65536

///|
priv struct PdfRecoveredStream {
  data_end : Int32
  object_end : Int32
}

///|
fn pdf_recovered_footer(
  source : BytesView,
  marker : Int32,
  end : Int32,
  data_end : Int32,
) -> PdfRecoveredStream? {
  guard marker + 9 < end && source[marker:marker + 9] == b"endstream" else {
    return None
  }
  let endobj = for i = marker + 9; i < end && pdf_space(source[i]); i = i + 1 {
    continue
  } nobreak {
    i
  }
  let finish = endobj + 6
  guard endobj > marker + 9 &&
    finish <= end &&
    source[endobj:finish] == b"endobj" &&
    (
      finish == source.length() ||
      pdf_space(source[finish]) ||
      source[finish] == b'%'
    ) else {
    return None
  }
  Some({ data_end, object_end: finish, })
}

///|
fn pdf_exact_recovered_stream(
  source : BytesView,
  data_start : Int32,
  declared : Int32,
) -> PdfRecoveredStream? {
  guard declared >= 0 && declared <= source.length() - data_start else {
    return None
  }
  let data_end = data_start + declared
  let end = (data_end + 64).min(source.length())
  let marker = for i = data_end; i < end && pdf_space(source[i]); i = i + 1 {
    continue
  } nobreak {
    i
  }
  pdf_recovered_footer(source, marker, end, data_end)
}

///|
fn pdf_find_recovered_stream(
  source : BytesView,
  data_start : Int32,
  declared : Int32?,
  scanned : Ref[Int32],
) -> PdfRecoveredStream raise {
  let center = data_start.to_int64() + declared.unwrap_or(0).to_int64()
  let start = (center - PdfRecoveryStreamSearch.to_int64())
    .max(data_start.to_int64())
    .min(source.length().to_int64())
    .to_int()
  let end = (center + PdfRecoveryStreamSearch.to_int64())
    .min(source.length().to_int64())
    .to_int()
  let work = end - start
  guard work > 0 && work <= 1048576 - scanned.val else {
    @failure.reject(
      "limit-exceeded", "PDF stream recovery search exceeds budget",
    )
  }
  scanned.val += work
  @pdfcore.sdk_check(work)
  let mut found : PdfRecoveredStream? = None
  for i in start..<end {
    if source[i] != b'e' || i == data_start {
      continue
    }
    let data_end = if source[i - 1] == b'\n' {
      if i - 2 >= data_start && source[i - 2] == b'\r' {
        i - 2
      } else {
        i - 1
      }
    } else if source[i - 1] == b'\r' {
      i - 1
    } else {
      continue
    }
    if pdf_recovered_footer(source, i, (i + 64).min(source.length()), data_end)
      is Some(candidate) {
      if declared is Some(length) &&
        (length.to_int64() - (data_end - data_start).to_int64()).abs() >
        PdfRecoveryStreamSearch.to_int64() {
        continue
      }
      guard found is None else {
        @failure.reject(
          "invalid-pdf", "Ambiguous PDF stream end during recovery",
        )
      }
      found = Some(candidate)
    }
  }
  guard found is Some(candidate) else {
    @failure.reject("invalid-pdf", "Missing bounded PDF stream end")
  }
  candidate
}

///|
fn pdf_recovery_trailer(
  bytes : BytesView,
  end_of_objects : Int32,
) -> @syntax.PdfObject raise {
  let tail = bytes[end_of_objects:]
  guard tail.length() <= PdfRecoveryTail else {
    @failure.reject("limit-exceeded", "PDF recovery trailer exceeds budget")
  }
  @pdfcore.sdk_check(tail.length())
  let mut eof_markers = 0
  let mut pointer_markers = 0
  for i in 0..<tail.length() {
    if i > 0 && !(tail[i - 1] is (b'\r' | b'\n')) {
      continue
    }
    if tail[i:].has_prefix(b"%%EOF") {
      eof_markers += 1
    }
    if tail[i:].has_prefix(b"startxref") {
      pointer_markers += 1
    }
  }
  guard eof_markers <= 1 && pointer_markers <= 1 else {
    @failure.reject("invalid-pdf", "Ambiguous PDF revisions during recovery")
  }
  for name in [b"/Prev", b"/XRefStm", b"/Encrypt"] {
    guard @pdfcore.pdf_find_last_ascii(tail, name.to_array().map(Byte::to_int)) <
      0 else {
      @failure.reject(
        "invalid-pdf", "PDF recovery requires an unambiguous revision",
      )
    }
  }
  let marker = @pdfcore.pdf_find_last_ascii(tail, [
    116, 114, 97, 105, 108, 101, 114,
  ])
  if marker < 0 {
    return @syntax.PdfDictionary([])
  }
  let cursor = @pdfcore.byte_cursor_of_view(tail[marker:])
  let trailer = @pdfreader.pdf_cursor_read_trailer_dictionary(cursor) catch {
    error if @pdfcore.sdk_exhausted() => raise error
    _ => return @syntax.PdfDictionary([])
  }
  guard ["Prev", "XRefStm", "Encrypt"].all(key => {
    raw(trailer, key) == @syntax.PdfNull
  }) else {
    @failure.reject(
      "invalid-pdf", "PDF recovery requires an unambiguous revision",
    )
  }
  trailer
}

///|
fn recover_pdf_objects(
  source : BytesView,
  after_header : Int32,
  version : @pdfreader.PdfVersion,
  budget : PdfBudget,
  diagnostics : Array[String],
) -> @pdflite.PdfDocument raise {
  guard source.length() <= PdfRecoveryScan else {
    @failure.reject("limit-exceeded", "PDF recovery file exceeds scan budget")
  }
  @pdfcore.sdk_check(source.length())
  let document = @pdflite.pdf_document_empty()
  document.set_version(version.major, version.minor)
  let numbers : Set[Int32] = Set([])
  let forward_lengths : Array[(Int32, Int32, Int32)] = []
  let boundary_work = Ref(0)
  let mut root = 0
  let mut offset = after_header
  while offset < source.length() {
    let rest = source[offset:]
    if rest.has_prefix(b"%%EOF") ||
      rest.has_prefix(b"xref") ||
      rest.has_prefix(b"trailer") ||
      rest.has_prefix(b"startxref") {
      break
    }
    if pdf_space(source[offset]) {
      offset += 1
      continue
    }
    if source[offset] == b'%' {
      while offset < source.length() && !(source[offset] is (b'\r' | b'\n')) {
        offset += 1
      }
      continue
    }
    guard @pdfcore.pdf_is_digit_byte(source[offset].to_int()) else {
      @failure.reject("invalid-pdf", "Malformed PDF object header", offset~)
    }
    guard numbers.length() < budget.objects.min(PdfRecoveryCandidates) else {
      @failure.reject(
        "limit-exceeded", "PDF recovery object count exceeds budget",
      )
    }
    let (parsed, start, parsed_end) = range_object_prefix(rest)
    let id = parsed.number
    @pdfcore.sdk_xref(numbers.length() + 1, id, 1)
    guard id > 0 && !numbers.contains(id) else {
      @failure.reject("invalid-pdf", "Ambiguous PDF object identity", offset~)
    }
    numbers.insert(id)
    let mut value = parsed.object
    let mut next = offset + parsed_end
    guard !is_name(raw(value, "Type"), "ObjStm") &&
      !is_name(raw(value, "Type"), "XRef") else {
      @failure.reject(
        "invalid-pdf", "PDF recovery requires classic indirect objects",
      )
    }
    if start is Some(start) {
      let data_start = offset + start
      let length_reference = raw(value, "Length")
      let length = match resolve(document, length_reference) {
        PdfInteger(length) if length >= 0 => Some(length)
        _ => None
      }
      let boundary = match
        length.bind(length => {
          pdf_exact_recovered_stream(source, data_start, length)
        }) {
        Some(boundary) => boundary
        None => {
          let boundary = pdf_find_recovered_stream(
            source, data_start, length, boundary_work,
          )
          if length_reference is PdfIndirect(number) && length is None {
            forward_lengths.push(
              (number, boundary.data_end - data_start, offset),
            )
          } else {
            guard length is Some(_) else {
              @failure.reject(
                "invalid-pdf",
                "PDF stream requires a declared length",
                offset~,
              )
            }
            diagnostics.push(
              "Recovered PDF stream \{id} length at byte \{offset}",
            )
          }
          boundary
        }
      }
      let size = boundary.data_end - data_start
      @pdfcore.sdk_decoded(size)
      let dictionary = value.with_entry(
        pdf_name("Length"),
        @syntax.PdfInteger(size),
      )
      value = @syntax.pdf_stream(
        dictionary,
        @syntax.StreamGot(source[data_start:boundary.data_end].to_owned()),
      )
      next = boundary.object_end
    }
    if is_name(raw(value, "Type"), "Catalog") {
      guard root == 0 else {
        @failure.reject("invalid-pdf", "Ambiguous PDF Catalog during recovery")
      }
      root = id
    }
    document.add_object_given_number(id, value, generation=parsed.generation)
    offset = next
  }
  guard !numbers.is_empty() else { raise @pdfcore.PdfError::StartXRefExpected }
  guard root != 0 else {
    @failure.reject("invalid-pdf", "Missing PDF Catalog during recovery")
  }
  for (id, size, offset) in forward_lengths {
    guard document.lookup_object_or_null(id) is PdfInteger(length) &&
      length >= 0 &&
      (size.to_int64() - length.to_int64()).abs() <=
      PdfRecoveryStreamSearch.to_int64() else {
      @failure.reject(
        "invalid-pdf",
        "Unverified indirect PDF stream length",
        offset~,
      )
    }
    if size != length {
      diagnostics.push("Recovered indirect PDF stream length at byte \{offset}")
    }
  }
  let trailer = pdf_recovery_trailer(source, offset)
  guard raw(trailer, "Root") is (PdfNull | PdfIndirect(_)) &&
    (
      raw(trailer, "Root") == @syntax.PdfNull ||
      raw(trailer, "Root") == @syntax.PdfIndirect(root)
    ) else {
    @failure.reject(
      "invalid-pdf", "PDF trailer conflicts with recovered Catalog",
    )
  }
  document.set_root(root)
  document.set_trailer_dict(
    trailer.with_entry(pdf_name("Root"), @syntax.PdfIndirect(root)),
  )
  document.sdk_clear_events()
  diagnostics.push(
    "Rebuilt PDF cross-reference from \{numbers.length()} indirect objects",
  )
  document
}
