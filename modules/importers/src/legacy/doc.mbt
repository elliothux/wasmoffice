///|
fn extract_doc_text_from_clx(
  word_stream : Bytes,
  table_stream : Bytes,
  fc_clx : Int32,
  lcb_clx : Int32,
  ccp_text : Int32,
  budget : @common.ImportBudget,
) -> String raise @failure.Failure {
  guard fc_clx >= 0 && lcb_clx > 0 && fc_clx + lcb_clx <= table_stream.length() else {
    @failure.reject("malformed-package", "Invalid DOC CLX offset or length")
  }
  let clx = table_stream[fc_clx:fc_clx + lcb_clx]
  let mut pos = 0
  while pos < clx.length() {
    budget.charge_steps(1, part="doc-clx")
    let clxt = clx[pos].to_int()
    pos += 1
    if clxt == 0x01 {
      guard pos + 2 <= clx.length() else {
        @failure.reject("malformed-package", "Truncated DOC CLX Prc record")
      }
      let cb_grpprl = le_u16(clx, pos)
      pos += 2 + cb_grpprl
      guard pos <= clx.length() else {
        @failure.reject("malformed-package", "DOC CLX Prc exceeds stream")
      }
      continue
    }
    if clxt == 0x02 {
      guard pos + 4 <= clx.length() else {
        @failure.reject("malformed-package", "Truncated DOC CLX Pcdt header")
      }
      let lcb = le_i32(clx, pos)
      pos += 4
      guard lcb >= 16 && (lcb - 4) % 12 == 0 && pos + lcb <= clx.length() else {
        @failure.reject("malformed-package", "Invalid DOC PlcPcd size")
      }
      let n = (lcb - 4) / 12
      let out = StringBuilder()
      let mut emitted_chars = 0
      for i = 0; i < n; i = i + 1 {
        budget.charge_steps(1, part="doc-piece")
        let cp_start = le_i32(clx, pos + i * 4)
        let cp_end = le_i32(clx, pos + (i + 1) * 4)
        guard cp_end >= cp_start else {
          @failure.reject(
            "malformed-package", "Non-monotonic DOC piece table CP",
          )
        }
        let char_count = cp_end - cp_start
        if char_count == 0 {
          continue
        }
        let pcd_off = pos + (n + 1) * 4 + i * 8
        let fc_raw = le_u32(clx, pcd_off + 2)
        let compressed = (fc_raw & 0x40000000U) != 0U
        let fc = (fc_raw & 0x3FFFFFFFU).reinterpret_as_int()
        let take_chars = if ccp_text > 0 {
          let remain = ccp_text - emitted_chars
          if remain <= 0 {
            break
          }
          char_count.min(remain)
        } else {
          char_count
        }
        if compressed {
          let byte_off = fc / 2
          guard byte_off >= 0 && byte_off + take_chars <= word_stream.length() else {
            @failure.reject(
              "malformed-package", "Compressed DOC piece out of WordDocument bounds",
            )
          }
          budget.charge_inflate(take_chars.to_int64(), part="doc-piece")
          out.write_string(
            decode_cp1252(word_stream[byte_off:byte_off + take_chars]),
          )
        } else {
          let byte_len = take_chars * 2
          guard fc >= 0 && fc + byte_len <= word_stream.length() else {
            @failure.reject(
              "malformed-package", "UTF-16LE DOC piece out of WordDocument bounds",
            )
          }
          budget.charge_inflate(byte_len.to_int64(), part="doc-piece")
          out.write_string(
            decode_utf16le(word_stream[fc:fc + byte_len], budget, "doc-piece"),
          )
        }
        emitted_chars += take_chars
      }
      return out.to_string()
    }
    @failure.reject("malformed-package", "Unknown DOC CLX record tag")
  }
  @failure.reject("malformed-package", "Missing DOC CLX Pcdt piece table")
}

///|
fn append_doc_text(
  raw_text : String,
  builder : @common.DocxBuilder,
  budget : @common.ImportBudget,
  collector : @common.ImportCollector,
) -> Unit raise @failure.Failure {
  let (clean, saw_field) = strip_office_field_markers(raw_text)
  if saw_field {
    collector.loss(
      "doc-field-flattened",
      "WordDocument",
      "word/document.xml",
      "Legacy DOC fields were flattened to display text where present",
      severity="info",
    )
  }
  let para_buf = StringBuilder()
  let mut table_rows : Array[@common.DocxTableRow] = []
  let mut current_row : Array[@common.DocxTableCell] = []
  let mut cell_paras : Array[Array[@common.DocxRun]] = []
  let mut pending_page_break = false
  let flush_table = () => {
    if !current_row.is_empty() {
      table_rows.push({ cells: current_row, })
      current_row = []
    }
    if !table_rows.is_empty() {
      builder.add_table(table_rows)
      table_rows = []
    }
  }
  for ch in clean {
    budget.charge_steps(1, part="doc-text")
    let cp = ch.to_int()
    if cp == 0x0007 {
      let text = para_buf.to_string()
      para_buf.reset()
      if text.is_empty() && cell_paras.is_empty() && !current_row.is_empty() {
        table_rows.push({ cells: current_row, })
        current_row = []
      } else {
        if !text.is_empty() {
          cell_paras.push([@common.DocxRun::plain(text)])
        }
        if cell_paras.is_empty() {
          cell_paras.push([])
        }
        budget.charge_objects(1, part="doc-cell")
        current_row.push({
          row_span: 1,
          col_span: 1,
          paragraphs: cell_paras,
          fill: None,
        })
        cell_paras = []
      }
      continue
    }
    if cp == 0x000D || cp == 0x000A {
      let text = para_buf.to_string()
      para_buf.reset()
      if !current_row.is_empty() {
        if !text.is_empty() {
          cell_paras.push([@common.DocxRun::plain(text)])
        } else {
          flush_table()
        }
      } else {
        flush_table()
        if !text.is_empty() || pending_page_break {
          budget.charge_objects(1, part="doc-paragraph")
          builder.add_paragraph(
            if text.is_empty() {
              []
            } else {
              [@common.DocxRun::plain(text)]
            },
            page_break=pending_page_break,
          )
          pending_page_break = false
        }
      }
      continue
    }
    if cp == 0x000C {
      let text = para_buf.to_string()
      para_buf.reset()
      if !text.is_empty() {
        flush_table()
        budget.charge_objects(1, part="doc-paragraph")
        builder.add_paragraph(
          [@common.DocxRun::plain(text)],
          page_break=pending_page_break,
        )
      }
      pending_page_break = true
      continue
    }
    if cp == 0x000B {
      para_buf.write_char('\n')
      continue
    }
    if cp == 0x0009 {
      para_buf.write_char('\t')
      continue
    }
    if cp >= 0x0020 || cp == 0x0009 {
      para_buf.write_char(ch)
    }
  }
  let tail = para_buf.to_string()
  if !current_row.is_empty() || !cell_paras.is_empty() {
    if !tail.is_empty() {
      cell_paras.push([@common.DocxRun::plain(tail)])
      current_row.push({
        row_span: 1,
        col_span: 1,
        paragraphs: cell_paras,
        fill: None,
      })
    }
    flush_table()
  } else {
    flush_table()
    if !tail.is_empty() {
      budget.charge_objects(1, part="doc-paragraph")
      builder.add_paragraph(
        [@common.DocxRun::plain(tail)],
        page_break=pending_page_break,
      )
    }
  }
}

///|
/// Converts a legacy Word 97-2003 OLE2 DOC binary into DOCX.
pub fn import_doc(
  bytes : Bytes,
  budget~ : @common.ImportBudget = @common.ImportBudget::default(),
) -> @common.ImportResult raise @failure.Failure {
  let doc = open_ole2_unchecked(bytes, budget, "DOC")
  guard doc.find_ci("WordDocument") is Some(wd_entry) else {
    @failure.reject("malformed-package", "Missing DOC WordDocument stream")
  }
  let word_stream = charge_ole2_read(doc, wd_entry, budget)
  guard word_stream.length() >= 0x009A else {
    @failure.reject("malformed-package", "Truncated DOC File Information Block")
  }
  let w_ident = le_u16(word_stream[:], 0)
  guard w_ident == 0xA5EC else {
    @failure.reject("malformed-package", "Invalid DOC FIB signature")
  }
  let flags = le_u16(word_stream[:], 0x000A)
  if (flags & 0x0100) != 0 || (flags & 0x8000) != 0 {
    @failure.reject(
      "encrypted-package",
      "DOC file is encrypted or obfuscated",
      part="WordDocument",
    )
  }
  let use_1table = (flags & 0x0200) != 0
  let table_name = if use_1table { "1Table" } else { "0Table" }
  let collector = @common.ImportCollector::new()
  detect_ole2_macros(doc, collector, "DOC", "word/document.xml")
  let ccp_text = le_i32(word_stream[:], 0x004C)
  let cb_rg_fc_lcb = le_u16(word_stream[:], 0x0098)
  let raw_text = if cb_rg_fc_lcb >= 34 &&
    word_stream.length() >= 0x01AA &&
    doc.find_ci(table_name) is Some(tbl_entry) {
    let table_stream = charge_ole2_read(doc, tbl_entry, budget)
    let fc_clx = le_i32(word_stream[:], 0x01A2)
    let lcb_clx = le_i32(word_stream[:], 0x01A6)
    if lcb_clx > 0 {
      extract_doc_text_from_clx(
        word_stream, table_stream, fc_clx, lcb_clx, ccp_text, budget,
      )
    } else {
      let fc_min = le_i32(word_stream[:], 0x0018)
      let fc_mac = le_i32(word_stream[:], 0x001C)
      guard fc_min >= 0 && fc_mac >= fc_min && fc_mac <= word_stream.length() else {
        @failure.reject("malformed-package", "Invalid DOC fallback text range")
      }
      collector.loss(
        "doc-clx-missing", "WordDocument", "word/document.xml", "DOC had empty CLX piece table; fell back to raw fcMin..fcMac CP1252 range",
      )
      decode_cp1252(word_stream[fc_min:fc_mac])
    }
  } else {
    let fc_min = le_i32(word_stream[:], 0x0018)
    let fc_mac = le_i32(word_stream[:], 0x001C)
    guard fc_min >= 0 && fc_mac >= fc_min && fc_mac <= word_stream.length() else {
      @failure.reject(
        "malformed-package", "Missing DOC table stream and invalid text range",
      )
    }
    collector.loss(
      "doc-table-missing", table_name, "word/document.xml", "DOC table stream missing; fell back to raw fcMin..fcMac CP1252 range",
    )
    decode_cp1252(word_stream[fc_min:fc_mac])
  }
  let builder = @common.DocxBuilder::new()
  append_doc_text(raw_text, builder, budget, collector)
  collector.loss(
    "doc-layout-simplified",
    "WordDocument",
    "word/document.xml",
    "Legacy DOC character formatting, headers, footers, and floating objects are simplified",
    severity="info",
  )
  let out = builder.build(budget)
  collector.finish("docx", out)
}
