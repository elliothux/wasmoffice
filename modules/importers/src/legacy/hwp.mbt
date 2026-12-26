///|
fn hwp_inflate_if_needed(
  raw : Bytes,
  compressed : Bool,
  budget : @common.ImportBudget,
  part : String,
) -> Bytes raise @failure.Failure {
  if !compressed {
    return raw
  }
  let rem = budget.remaining_inflate().min(budget.entry_bytes)
  guard rem > 0L else {
    @failure.reject(
      "limit-exceeded",
      "Inflate budget exhausted before HWP stream",
      part~,
    )
  }
  let cap = rem.min(2_147_483_647L).to_int()
  let out = @flate.inflate_exact(raw[:], max_output_bytes=cap) catch {
    @flate.InflateError(kind, msg) =>
      match kind {
        @flate.OutputLimitExceeded(..) =>
          @failure.reject(
            "limit-exceeded",
            "HWP stream exceeded inflate budget: \{msg}",
            part~,
          )
        _ =>
          @failure.reject(
            "malformed-package",
            "Corrupt HWP deflate stream: \{msg}",
            part~,
          )
      }
  }
  budget.charge_inflate(out.length().to_int64(), part~)
  out
}

///|
fn decode_hwp_para_text(
  payload : BytesView,
  budget : @common.ImportBudget,
  part : String,
) -> String raise @failure.Failure {
  let units = payload.length() / 2
  let out = StringBuilder()
  let mut i = 0
  while i < units {
    if (i & 127) == 0 {
      budget.charge_steps(1, part~)
    }
    let ch = le_u16(payload, i * 2)
    match ch {
      0 => i += 1
      // HWP 5.0 extended/inline controls occupy 8 UTF-16LE code units (16 bytes).
      1
      | 2
      | 3
      | 4
      | 5
      | 6
      | 7
      | 8
      | 11
      | 12
      | 14
      | 15
      | 16
      | 17
      | 18
      | 19
      | 20
      | 21
      | 22
      | 23 => i = (i + 8).min(units)
      9 => {
        out.write_char('\t')
        i = (i + 8).min(units)
      }
      10 => {
        out.write_char('\n')
        i += 1
      }
      13 => i += 1
      24 => {
        out.write_char('-')
        i += 1
      }
      30 | 31 => {
        out.write_char('\u{00A0}')
        i += 1
      }
      _ =>
        if ch >= 0xD800 && ch <= 0xDBFF && i + 1 < units {
          let lo = le_u16(payload, (i + 1) * 2)
          if lo >= 0xDC00 && lo <= 0xDFFF {
            let cp = 0x10000 + ((ch - 0xD800) << 10) + (lo - 0xDC00)
            out.write_char(cp.to_char().unwrap_or('\u{FFFD}'))
            i += 2
          } else {
            out.write_char('\u{FFFD}')
            i += 1
          }
        } else {
          out.write_char(ch.to_char().unwrap_or('\u{FFFD}'))
          i += 1
        }
    }
  }
  out.to_string()
}

///|
fn parse_hwp_section(
  data : Bytes,
  builder : @common.DocxBuilder,
  budget : @common.ImportBudget,
  part : String,
) -> Unit raise @failure.Failure {
  let view = data[:]
  let mut pos = 0
  let mut in_table = false
  let mut table_level = 0
  let mut table_cols = 0
  let mut table_cells : Array[(Int32, Int32, String)] = []
  let mut pending_cell_rc : (Int32, Int32)? = None
  let flush_table = () => {
    if !table_cells.is_empty() {
      let mut max_r = 0
      let mut max_c = (table_cols - 1).max(0)
      for cell in table_cells {
        if cell.0 > max_r {
          max_r = cell.0
        }
        if cell.1 > max_c {
          max_c = cell.1
        }
      }
      let rows : Array[@common.DocxTableRow] = []
      for r = 0; r <= max_r; r = r + 1 {
        let row_cells : Array[@common.DocxTableCell] = []
        for c = 0; c <= max_c; c = c + 1 {
          let mut txt = ""
          for entry in table_cells {
            if entry.0 == r && entry.1 == c {
              txt = if txt.is_empty() { entry.2 } else { txt + "\n" + entry.2 }
            }
          }
          row_cells.push({
            row_span: 1,
            col_span: 1,
            paragraphs: [
              if txt.is_empty() {
                []
              } else {
                [@common.DocxRun::plain(txt)]
              },
            ],
            fill: None,
          })
        }
        rows.push({ cells: row_cells, })
      }
      builder.add_table(rows)
    }
    in_table = false
    table_cols = 0
    table_cells = []
    pending_cell_rc = None
  }
  while pos + 4 <= view.length() {
    budget.charge_steps(1, part~)
    let header = le_u32(view, pos)
    pos += 4
    let tag_id = (header & 0x3FFU).reinterpret_as_int()
    let level = ((header >> 10) & 0x3FFU).reinterpret_as_int()
    let mut rec_size = ((header >> 20) & 0xFFFU).reinterpret_as_int()
    if rec_size == 0xFFF {
      guard pos + 4 <= view.length() else {
        @failure.reject(
          "malformed-package",
          "Truncated HWP extended record size",
          part~,
        )
      }
      rec_size = le_i32(view, pos)
      pos += 4
    }
    guard rec_size >= 0 && pos + rec_size <= view.length() else {
      @failure.reject(
        "malformed-package",
        "HWP record exceeds section stream bounds",
        part~,
      )
    }
    let payload = view[pos:pos + rec_size]
    pos += rec_size
    if in_table &&
      level <= table_level &&
      tag_id != 72 &&
      tag_id != 77 &&
      tag_id != 67 {
      flush_table()
    }
    match tag_id {
      // HWPTAG_TABLE (77)
      77 =>
        if payload.length() >= 8 {
          flush_table()
          in_table = true
          table_level = level
          table_cols = le_u16(payload, 6).max(1)
        }
      // HWPTAG_LIST_HEADER (72) for table cells carries col(u16) at +8, row(u16) at +10
      72 =>
        if in_table && payload.length() >= 12 {
          let col = le_u16(payload, 8)
          let row = le_u16(payload, 10)
          pending_cell_rc = Some((row, col))
        }
      // HWPTAG_PARA_TEXT (67)
      67 => {
        let text = decode_hwp_para_text(payload, budget, part)
        if !text.is_empty() {
          budget.charge_objects(1, part~)
          if in_table && pending_cell_rc is Some((r, c)) {
            table_cells.push((r, c, text))
          } else {
            builder.add_paragraph([@common.DocxRun::plain(text)])
          }
        }
      }
      _ => ()
    }
  }
  flush_table()
}

///|
fn parse_section_index(path : String) -> Int32? {
  let lower = path.to_lower()
  guard lower.has_prefix("bodytext/section") else { return None }
  let suffix = path[16:].to_owned()
  @common.parse_dec_u32(suffix[:])
}

///|
/// Converts a Hancom HWP v5 OLE2 binary document into DOCX.
pub fn import_hwp(
  bytes : Bytes,
  budget~ : @common.ImportBudget = @common.ImportBudget::default(),
) -> @common.ImportResult raise @failure.Failure {
  let doc = open_ole2_unchecked(bytes, budget, "HWP")
  guard doc.find_ci("FileHeader") is Some(hdr_entry) else {
    @failure.reject("malformed-package", "Missing HWP FileHeader stream")
  }
  let hdr = charge_ole2_read(doc, hdr_entry, budget)
  guard hdr.length() >= 256 && hdr[:17] == b"HWP Document File" else {
    @failure.reject("malformed-package", "Invalid HWP v5 FileHeader signature")
  }
  let props = le_u32(hdr[:], 36)
  let compressed = (props & 0x01U) != 0U
  let encrypted = (props & 0x02U) != 0U || (props & 0x10U) != 0U
  let distributed = (props & 0x04U) != 0U
  if encrypted || distributed {
    @failure.reject(
      "encrypted-package",
      "HWP document is encrypted or distribution-protected",
      part="FileHeader",
    )
  }
  let collector = @common.ImportCollector::new()
  if doc.find_ci("DocInfo") is Some(di_entry) {
    let di_raw = charge_ole2_read(doc, di_entry, budget)
    ignore(hwp_inflate_if_needed(di_raw, compressed, budget, di_entry.path))
  }
  let sections : Array[(Int32, @archive.CompoundEntry)] = []
  let bindata : Array[@archive.CompoundEntry] = []
  for entry in doc.entries() {
    if entry.kind != @archive.Stream {
      continue
    }
    if parse_section_index(entry.path) is Some(idx) {
      sections.push((idx, entry))
    } else if entry.path.to_lower().has_prefix("bindata/") {
      bindata.push(entry)
    }
  }
  sections.sort_by((a, b) => a.0.compare(b.0))
  let builder = @common.DocxBuilder::new()
  for pair in sections {
    let entry = pair.1
    let raw = charge_ole2_read(doc, entry, budget)
    let data = hwp_inflate_if_needed(raw, compressed, budget, entry.path)
    parse_hwp_section(data, builder, budget, entry.path)
  }
  for entry in bindata {
    let raw = charge_ole2_read(doc, entry, budget)
    let data = if compressed &&
      !(raw.length() >= 8 && raw[:8] == b"\x89PNG\r\n\x1a\n") &&
      !(raw.length() >= 2 && raw[0] == b'\xff' && raw[1] == b'\xd8') {
      hwp_inflate_if_needed(raw, true, budget, entry.path) catch {
        _ => raw
      }
    } else {
      raw
    }
    if !builder.add_image(data, budget, alt=entry.name, part=entry.path) {
      collector.loss(
        "image-skipped",
        entry.path,
        "word/media",
        "HWP BinData resource was unsupported, corrupt, or exceeded pixel budget",
      )
    }
  }
  if sections.is_empty() {
    collector.warn(
      "empty-hwp", "BodyText", "No BodyText/Section* streams were found in HWP document",
    )
  }
  collector.loss(
    "hwp-layout-simplified",
    "DocInfo/BodyText",
    "word/document.xml",
    "HWP v5 advanced styling, shapes, and scripts were simplified",
    severity="info",
  )
  let out = builder.build(budget)
  collector.finish("docx", out)
}
