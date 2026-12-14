///|
const PdfRecoveryTail : Int32 = 65536

///|
fn pdf_space(byte : Byte) -> Bool {
  @pdfcore.pdf_is_whitespace_byte(byte.to_int())
}

///|
fn pdf_trim_tail(data : BytesView, end : Int32, floor : Int32) -> Int32 {
  for i = end; i > floor && pdf_space(data[i - 1]); i = i - 1 {
    continue
  } nobreak {
    i
  }
}

///|
fn pdf_final_pointer(bytes : BytesView, end : Int32, floor : Int32) -> Int32? {
  let end = pdf_trim_tail(bytes, end, floor)
  let start = for i = end
                  i > floor && @pdfcore.pdf_is_digit_byte(bytes[i - 1].to_int())
                  i = i - 1 {
    continue
  } nobreak {
    i
  }
  let keyword_end = pdf_trim_tail(bytes, start, floor)
  let keyword_start = keyword_end - 9
  guard start < end &&
    start > keyword_end &&
    keyword_start > floor &&
    pdf_space(bytes[keyword_start - 1]) &&
    bytes[keyword_start:keyword_end] == b"startxref" else {
    return None
  }
  Some(@pdfcore.pdf_parse_ascii_int_view(bytes[start:end])) catch {
    _ => None
  }
}

///|
fn pdf_tail_eof(bytes : BytesView, end : Int32, floor : Int32) -> Int32 {
  if end - floor >= 5 && bytes[end - 5:end] == b"%%EOF" {
    return end - 5
  }
  let candidate = @pdfcore.pdf_find_last_ascii(bytes[floor:end], [
    37, 37, 69, 79, 70,
  ])
  if candidate < 0 {
    -1
  } else {
    floor + candidate
  }
}

///|
fn open_pdf_read_source(
  bytes : BytesView,
  budget : PdfBudget,
  user_password : BytesView?,
  diagnostics : Array[String],
) -> (@pdflite.PdfDocument, Bool) raise {
  let header = @pdfcore.byte_cursor_of_view(bytes)
  let version = @pdfreader.pdf_read_header_from_cursor(header)
  let after_header = header.absolute_position()
  if after_header > 8 {
    @pdfcore.sdk_check(after_header)
    diagnostics.push("Recovered PDF header at byte \{after_header - 8}")
  }
  let floor = (bytes.length() - PdfRecoveryTail).max(0)
  let end = pdf_trim_tail(bytes, bytes.length(), floor)
  @pdfcore.sdk_check(bytes.length() - end)
  if end - floor < 5 || bytes[end - 5:end] != b"%%EOF" {
    @pdfcore.sdk_check(end - floor)
  }
  let eof = pdf_tail_eof(bytes, end, floor)
  guard after_header >= 8 else {
    if eof < 0 || pdf_final_pointer(bytes, eof, floor) is None {
      raise @pdfcore.PdfError::StartXRefExpected
    }
    @failure.reject("invalid-pdf", "Missing PDF header")
  }
  let mut source = bytes
  if eof >= 0 {
    if eof + 5 < end {
      let trailing = bytes[eof + 5:]
      @pdfcore.sdk_check(trailing.length())
      guard @pdfcore.pdf_find_ascii_from(trailing, 0, [
          115, 116, 97, 114, 116, 120, 114, 101, 102,
        ]) <
        0 &&
        @pdfcore.pdf_find_ascii_from(trailing, 0, [
          116, 114, 97, 105, 108, 101, 114,
        ]) <
        0 else {
        @failure.reject("invalid-pdf", "Ambiguous PDF data after EOF")
      }
      diagnostics.push("Ignored PDF data after EOF at byte \{eof + 5}")
      source = bytes[:eof + 5]
    }
  }
  if eof >= 0 && pdf_final_pointer(source, eof, floor) is Some(_) {
    try
      @pdflite.pdf_read_classic_document_from_view(source, user_password~)
    catch {
      @pdfcore.PdfError::CryptoKeyExpected => {
        if user_password is Some(_) {
          let owner = @pdflite.pdf_read_document_revision_from_view_with_passwords(
            source,
            1,
            owner_password=user_password,
          ) catch {
            @pdfcore.PdfError::CryptoKeyExpected => None
            error => raise error
          }
          if owner is Some(result) {
            return (result.document, true)
          }
        }
        @failure.reject(
          "pdf-password-required", "PDF password is required or incorrect",
        )
      }
      @pdfcore.PdfError::EncryptionMethodExpected =>
        @failure.reject("unsupported-pdf", "Unsupported PDF encryption method")
      @pdfcore.PdfError::XRefExpected
      | @pdfcore.PdfError::XRefEntryExpected
      | @pdfcore.PdfError::InvalidCursorPosition(_)
      | @pdfcore.PdfError::ParseIndirectObjectExpected
      | @pdfcore.PdfError::ParseStreamExpected
      | @pdfcore.PdfError::ParseEndStreamExpected
      | @pdfcore.PdfError::ParseEndObjectExpected
      | @pdfcore.PdfError::StreamLengthExpected
      | @pdfcore.PdfError::TrailerExpected
      | @pdfcore.PdfError::RootExpected
      | @pdfcore.PdfError::NumberExpected
      | @pdfcore.PdfError::EndOfInput as error => {
        guard !@pdfcore.sdk_exhausted() else { raise error }
        let recovered = recover_classic_xref(source) catch {
          error if @pdfcore.sdk_exhausted() => raise error
          _ => None
        }
        if recovered is Some(document) {
          diagnostics.push(PdfRecoveredXrefReason)
          return (document, false)
        }
      }
      error => raise error
    } noraise {
      document => return (document, false)
    }
  }
  (
    recover_pdf_objects(source, after_header, version, budget, diagnostics),
    false,
  )
}
