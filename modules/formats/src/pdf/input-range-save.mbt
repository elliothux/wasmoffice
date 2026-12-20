///|
pub struct PdfRangeSave {
  priv source : PdfRangeReader
  priv suffix : Bytes
  priv mut offset : Int32
}

///|
fn pdf_xref_offset(offset : Int32) -> String {
  let digits = offset.to_string()
  "0000000000"[digits.length():].to_owned() + digits
}

///|
fn append_pdf_bytes(output : Array[Byte], bytes : BytesView) -> Unit {
  for byte in bytes {
    output.push(byte)
  }
}

///|
fn PdfRangeDocument::save_suffix(
  self : PdfRangeDocument,
) -> Bytes raise @failure.Failure {
  if self.rotations.is_empty() {
    return b""
  }
  let reader = self.reader
  guard self.validated &&
    self.protection.is_empty() &&
    reader.trailer is Some(trailer) &&
    reader.start_xref > 0 else {
    @failure.reject(
      "protected-content", "PDF source failed range write validation",
    )
  }
  pdf_bound(reader.budget, () => {
    let numbers : Array[Int32] = []
    for number, _ in self.rotations {
      numbers.push(number)
    }
    numbers.sort()
    let suffix : Array[Byte] = [10]
    let xref = StringBuilder()
    xref.write_string("xref\n")
    for number in numbers {
      let offset = reader.size + suffix.length()
      xref.write_string("\{number} 1\n\{pdf_xref_offset(offset)} 00000 n \n")
      append_pdf_bytes(suffix, @utf8.encode("\{number} 0 obj\n"))
      let object = self.rotations[number]
      ignore(
        object_size(object, 0, (reader.budget.outputBytes - offset).to_int64()),
      )
      append_pdf_bytes(suffix, @pdflite.pdf_write_object(object))
      append_pdf_bytes(suffix, b"\nendobj\n")
    }
    let start = reader.size + suffix.length()
    append_pdf_bytes(suffix, @utf8.encode(xref.to_string()))
    let mut trailer = trailer.deep_copy()
    for
      key in [
        "XRefStm", "W", "Index", "Type", "Length", "Filter", "DecodeParms",
      ] {
      trailer = trailer.remove_dict_entry(pdf_name(key))
    }
    trailer = trailer.with_entry(
      pdf_name("Prev"),
      @syntax.PdfInteger(reader.start_xref),
    )
    append_pdf_bytes(suffix, b"trailer\n")
    append_pdf_bytes(suffix, @pdflite.pdf_write_object(trailer))
    append_pdf_bytes(suffix, @utf8.encode("\nstartxref\n\{start}\n%%EOF\n"))
    Bytes::from_array(suffix)
  })
}

///|
/// Prepare and budget the complete ranged output before exposing the first byte.
pub fn PdfSession::begin_range_save(
  self : PdfSession,
  revision : Int32,
) -> PdfRangeSave raise @failure.Failure {
  self.check(revision)
  guard self.ranged is Some(source) else {
    @failure.reject("invalid-operation", "PDF is not range-backed")
  }
  guard source.reader.size <= self.budget.outputBytes else {
    @failure.reject("limit-exceeded", "PDF output exceeds budget")
  }
  let suffix = source.save_suffix()
  guard suffix.length() <= self.budget.outputBytes - source.reader.size else {
    @failure.reject("limit-exceeded", "PDF output exceeds budget")
  }
  { source: source.reader, suffix, offset: 0, }
}

///|
/// Return the output offset, one bounded block, and whether more blocks follow.
pub fn PdfRangeSave::pull(
  self : PdfRangeSave,
) -> (Int32, Bytes, Bool) raise @failure.Failure {
  let offset = self.offset
  let total = self.source.size + self.suffix.length()
  guard offset < total else {
    @failure.reject("invalid-operation", "PDF save stream is complete")
  }
  let bytes = if offset < self.source.size {
    self.source.read(offset, (self.source.size - offset).min(262144)).to_owned()
  } else {
    let start = offset - self.source.size
    self.suffix[start:(start + 262144).min(self.suffix.length())].to_owned()
  }
  self.offset += bytes.length()
  (offset, bytes, self.offset < total)
}
