///|
priv struct PdfLinearizedHint {
  first : Int32
  end : Int32
  pages : Int32
  table_offset : Int32
  table_length : Int32
  main_xref : Int32
}

///|
fn read_linearized_dictionary(
  cursor : @pdfcore.ByteCursor,
  bytes : BytesView,
  size : Int32,
  page_limit : Int32,
) -> PdfLinearizedHint? raise @pdfcore.PdfError {
  @syntax.pdf_cursor_drop_whitespace(cursor)
  let offset = cursor.absolute_position()
  guard offset < bytes.length() else { return None }
  let (object, start, _) = range_object_prefix(bytes[offset:])
  let dict = object.object
  guard start is None &&
    object.generation == 0 &&
    raw(dict, "Linearized") is (@syntax.PdfInteger(1) | @syntax.PdfReal(1.0)) &&
    raw(dict, "L") is @syntax.PdfInteger(length) &&
    length == size &&
    raw(dict, "O") is @syntax.PdfInteger(first) &&
    first > 0 &&
    raw(dict, "E") is @syntax.PdfInteger(end) &&
    end > offset &&
    end < size &&
    raw(dict, "N") is @syntax.PdfInteger(pages) &&
    pages > 0 &&
    pages <= page_limit &&
    raw(dict, "T") is @syntax.PdfInteger(main_xref) &&
    main_xref >= end &&
    main_xref < size &&
    raw(dict, "P") is (@syntax.PdfNull | @syntax.PdfInteger(0)) &&
    raw(dict, "H")
    is @syntax.PdfArray(
      [@syntax.PdfInteger(table_offset), @syntax.PdfInteger(table_length)],
    ) &&
    table_offset > offset &&
    table_length > 0 &&
    table_offset < end &&
    table_length <= end - table_offset else {
    return None
  }
  Some({ first, end, pages, table_offset, table_length, main_xref, })
}

///|
fn PdfRangeReader::prepare_linearized_page(
  self : PdfRangeReader,
) -> Unit raise @failure.Failure {
  if self.hint_checked {
    return
  }
  if self.hint is Some(hint) {
    self.check_linearized_page(hint) catch {
      @failure.Failure(code="source-range-required", ..) as error => raise error
      _ => {
        self.hint = None
        self.first_window = None
      }
    }
  }
  self.hint_checked = true
}

///|
fn PdfRangeReader::check_linearized_page(
  self : PdfRangeReader,
  hint : PdfLinearizedHint,
) -> Unit raise @failure.Failure {
  guard self.revisions == 2 &&
    self.start_xref < hint.table_offset &&
    self.sections
    .keys()
    .any(offset => offset >= hint.end && offset <= hint.main_xref) &&
    self.entries.get(hint.first)
    is Some({ in_use: true, object_stream: None, generation: 0, .. } as first) &&
    first.offset > self.start_xref &&
    first.offset < hint.end &&
    hint.table_length <= self.budget.streamBytes &&
    hint.table_length <= 262144 else {
    @failure.reject("invalid-pdf", "Inconsistent PDF first-page hints")
  }
  let bytes = self.read(hint.table_offset, hint.table_length)
  pdf_bound(self.budget, () => {
    let (object, start, _) = range_object_prefix(bytes)
    guard start is Some(start) &&
      raw(object.object, "Length") is @syntax.PdfInteger(length) &&
      length > 0 &&
      length < bytes.length() - start &&
      raw(object.object, "S") is @syntax.PdfInteger(shared) else {
      @failure.reject("invalid-pdf", "Invalid PDF hint stream")
    }
    check_range_stream_footer(bytes[start + length:])
    let source = @syntax.pdf_stream(
      object.object,
      @syntax.StreamGot(bytes[start:start + length].to_owned()),
    )
    guard @pdflite.pdf_decode_stream(source) is @syntax.PdfStreamObject(stream) else {
      @failure.reject("invalid-pdf", "Invalid PDF hint stream")
    }
    let table = @syntax.pdf_stream_data_view(stream.data)
    // The hint table uses offsets with its own object removed from the file.
    guard shared >= 36 && shared <= table.length() - 24 else {
      @failure.reject("invalid-pdf", "Truncated PDF hint tables")
    }
    let hint_offset = read_hint_unsigned(table, 4, 4)
    let page_offset = if hint_offset >= hint.table_offset.to_int64() {
      hint_offset + hint.table_length.to_int64()
    } else {
      hint_offset
    }
    guard page_offset == first.offset.to_int64() &&
      read_hint_unsigned(table, 0, 4) > 0 &&
      [8, 14, 20, 26, 28, 30, 32].all(at => {
        read_hint_unsigned(table, at, 2) <= 32
      }) else {
      @failure.reject(
        "invalid-pdf", "PDF hint table disagrees with the page index",
      )
    }
  })
  let length = hint.end - first.offset
  if length <= 262144 {
    let bytes = self.read(first.offset, length)
    self.first_window = Some((first.offset, bytes))
  }
  let page = pdf_bound(self.budget, () => self.page_index_object(hint.first))
  guard is_name(raw(page, "Type"), "Page") else {
    @failure.reject(
      "invalid-pdf", "PDF first-page hint does not point to a page",
    )
  }
}

///|
pub fn PdfRangeReader::uses_linearized_hint(self : PdfRangeReader) -> Bool {
  self.hint_checked && self.hint is Some(_)
}

///|
fn read_hint_unsigned(bytes : BytesView, offset : Int32, size : Int32) -> Int64 {
  let mut value : Int64 = 0
  for i in offset..<(offset + size) {
    value = (value << 8) | bytes[i].to_int64()
  }
  value
}
