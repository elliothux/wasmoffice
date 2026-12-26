///|
const MaxRtfDepth : Int32 = 128

///|
priv struct RtfStyle {
  bold : Bool
  italic : Bool
  underline : Bool
  strike : Bool
  size_pt : Double?
  color_idx : Int32
  codepage : Int32
  uc_skip : Int32
  in_skip : Bool
  dest : RtfDest
}

///|
priv enum RtfDest {
  Body
  Skip
  ColorTbl
  PictPng
  PictJpeg
  PictOther
}

///|
priv struct RtfColor {
  mut r : Int32
  mut g : Int32
  mut b : Int32
}

///|
fn rtf_default_style() -> RtfStyle {
  {
    bold: false,
    italic: false,
    underline: false,
    strike: false,
    size_pt: None,
    color_idx: 0,
    codepage: 1252,
    uc_skip: 1,
    in_skip: false,
    dest: Body,
  }
}

///|
fn rtf_color_hex(colors : Array[RtfColor], idx : Int32) -> String? {
  if idx <= 0 || idx >= colors.length() {
    return None
  }
  let c = colors[idx]
  let hex = (v : Int32) => {
    let clamped = v.max(0).min(255)
    let digits = "0123456789ABCDEF"
    digits[(clamped >> 4) & 0xF].to_int().to_char().unwrap().to_string() +
    digits[clamped & 0xF].to_int().to_char().unwrap().to_string()
  }
  Some(hex(c.r) + hex(c.g) + hex(c.b))
}

///|
fn rtf_charset_for_codepage(cp : Int32) -> String {
  match cp {
    65001 => "utf-8"
    1252 => "windows-1252"
    28591 => "iso-8859-1"
    _ => "windows-1252"
  }
}

///|
fn rtf_decode_byte_buf(
  buf : Array[Byte],
  codepage : Int32,
  collector : @common.ImportCollector,
  warned_cp : Ref[Bool],
) -> String {
  if buf.is_empty() {
    return ""
  }
  let bytes = Bytes::from_array(buf)
  buf.clear()
  let cs = rtf_charset_for_codepage(codepage)
  let (text, fallback) = @common.decode_charset(bytes, cs)
  if (fallback || (codepage != 1252 && codepage != 65001 && codepage != 28591)) &&
    !warned_cp.val {
    warned_cp.val = true
    collector.warn(
      "codepage-fallback",
      "rtf",
      "Codepage \{codepage} decoded via fallback charset \{cs}",
    )
  }
  text
}

///|
fn is_ascii_alpha(b : Int32) -> Bool {
  (b >= 'a'.to_int() && b <= 'z'.to_int()) ||
  (b >= 'A'.to_int() && b <= 'Z'.to_int())
}

///|
fn is_ascii_digit(b : Int32) -> Bool {
  b >= '0'.to_int() && b <= '9'.to_int()
}

///|
/// Converts a bounded RTF document into a sanitized OOXML DOCX package.
pub fn import_rtf(
  bytes : Bytes,
  budget~ : @common.ImportBudget = @common.ImportBudget::default(),
) -> @common.ImportResult raise @failure.Failure {
  guard bytes.length().to_int64() <= budget.file_bytes else {
    @failure.reject("limit-exceeded", "RTF input exceeds file budget")
  }
  let mut start = 0
  while start < bytes.length() &&
        (
          bytes[start] == b' ' ||
          bytes[start] == b'\t' ||
          bytes[start] == b'\r' ||
          bytes[start] == b'\n'
        ) {
    start += 1
  }
  guard start + 5 <= bytes.length() && bytes[start:start + 5] == b"{\\rtf" else {
    @failure.reject("malformed-package", "Input does not start with {\\rtf")
  }
  let collector = @common.ImportCollector::new()
  let builder = @common.DocxBuilder::new()
  let stack : Array[RtfStyle] = [rtf_default_style()]
  let colors : Array[RtfColor] = [{ r: 0, g: 0, b: 0, }]
  let mut color_cur : RtfColor = { r: 0, g: 0, b: 0, }
  let pict_hex = StringBuilder()
  let mut pict_hex_len = 0
  let mut pict_is_png = false
  let mut pict_is_jpeg = false
  let mut pict_active = false
  let mut pending_runs : Array[@common.DocxRun] = []
  let mut pending_align : String? = None
  let mut pending_page_break = false
  let mut in_table = false
  let mut table_rows : Array[@common.DocxTableRow] = []
  let mut current_row : Array[@common.DocxTableCell] = []
  let mut current_cell_paras : Array[Array[@common.DocxRun]] = []
  let byte_buf : Array[Byte] = []
  let warned_cp : Ref[Bool] = { val: false, }
  let mut skip_chars = 0
  let mut pending_high_surrogate : Int32? = None
  let mut star_pending = false
  let mut cur_dest_depth = -1
  let cur_style = () => stack[stack.length() - 1]
  let set_style = (s : RtfStyle) => stack[stack.length() - 1] = s
  let push_run_text = (text : String) => {
    if text.is_empty() {
      return
    }
    let st = cur_style()
    let color = rtf_color_hex(colors, st.color_idx)
    pending_runs.push({
      text,
      bold: st.bold,
      italic: st.italic,
      underline: st.underline,
      strike: st.strike,
      size_pt: st.size_pt,
      color,
      font: None,
    })
  }
  let flush_bytes = () => {
    if !byte_buf.is_empty() {
      let st = cur_style()
      if st.dest is Body && !st.in_skip {
        let decoded = rtf_decode_byte_buf(
          byte_buf,
          st.codepage,
          collector,
          warned_cp,
        )
        push_run_text(decoded)
      } else {
        byte_buf.clear()
      }
    }
  }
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
  let emit_paragraph = () => {
    flush_bytes()
    if in_table {
      if !pending_runs.is_empty() {
        current_cell_paras.push(pending_runs)
        pending_runs = []
      }
      return
    }
    flush_table()
    if !pending_runs.is_empty() || pending_page_break {
      budget.charge_objects(1, part="rtf-paragraph")
      builder.add_paragraph(
        pending_runs,
        align?=pending_align,
        page_break=pending_page_break,
      )
      pending_runs = []
      pending_page_break = false
    }
  }
  let flush_pict = () => {
    if !pict_active {
      return
    }
    pict_active = false
    let raw_hex = pict_hex.to_string()
    pict_hex.reset()
    pict_hex_len = 0
    if !pict_is_png && !pict_is_jpeg {
      collector.loss(
        "unsupported-pict-format", "\\pict", "word/media", "Skipped non-PNG/JPEG RTF picture format (e.g. WMF/EMF/DIB)",
      )
      return
    }
    let img = decode_hex_bytes(raw_hex, budget, "rtf-pict")
    if !builder.add_image(
        img,
        budget,
        alt="RTF Image",
        page_break=pending_page_break,
        part="rtf-pict",
      ) {
      collector.loss(
        "image-skipped", "\\pict", "word/media", "RTF picture payload was invalid or exceeded pixel budget",
      )
    } else {
      pending_page_break = false
    }
    pict_is_png = false
    pict_is_jpeg = false
  }
  let len = bytes.length()
  let mut i = start
  while i < len {
    budget.charge_steps(1, part="rtf")
    let b = bytes[i].to_int()
    if b == '{'.to_int() {
      flush_bytes()
      guard stack.length() < MaxRtfDepth else {
        @failure.reject("limit-exceeded", "RTF group nesting depth exceeded")
      }
      let top = cur_style()
      stack.push(top)
      star_pending = false
      i += 1
      continue
    }
    if b == '}'.to_int() {
      flush_bytes()
      let exiting = cur_style()
      if exiting.dest is PictPng ||
        exiting.dest is PictJpeg ||
        exiting.dest is PictOther {
        if stack.length() == cur_dest_depth {
          flush_pict()
          cur_dest_depth = -1
        }
      }
      if exiting.dest is ColorTbl && stack.length() == cur_dest_depth {
        cur_dest_depth = -1
      }
      if stack.length() > 1 {
        ignore(stack.pop())
      } else {
        break
      }
      star_pending = false
      i += 1
      continue
    }
    if b == '\r'.to_int() || b == '\n'.to_int() {
      i += 1
      continue
    }
    if b == '\\'.to_int() {
      i += 1
      if i >= len {
        break
      }
      let next = bytes[i].to_int()
      if next == '*'.to_int() {
        star_pending = true
        set_style({ ..cur_style(), in_skip: true, dest: Skip, })
        i += 1
        continue
      }
      if next == '\''.to_int() {
        if i + 2 < len {
          let hi = hex_byte_to_int(bytes[i + 1].to_int())
          let lo = hex_byte_to_int(bytes[i + 2].to_int())
          i += 3
          if skip_chars > 0 {
            skip_chars -= 1
            continue
          }
          if hi >= 0 && lo >= 0 {
            let st = cur_style()
            if st.dest is Body && !st.in_skip {
              byte_buf.push(((hi << 4) | lo).to_byte())
            }
          }
        } else {
          i = len
        }
        continue
      }
      if next == '\\'.to_int() || next == '{'.to_int() || next == '}'.to_int() {
        flush_bytes()
        if skip_chars > 0 {
          skip_chars -= 1
        } else if cur_style().dest is Body && !cur_style().in_skip {
          push_run_text(next.to_char().unwrap().to_string())
        }
        i += 1
        continue
      }
      if next == '~'.to_int() {
        flush_bytes()
        if cur_style().dest is Body && !cur_style().in_skip {
          push_run_text("\u{00A0}")
        }
        i += 1
        continue
      }
      if next == '-'.to_int() || next == '_'.to_int() {
        i += 1
        continue
      }
      if next == '\r'.to_int() || next == '\n'.to_int() {
        emit_paragraph()
        i += 1
        continue
      }
      if !is_ascii_alpha(next) {
        i += 1
        continue
      }
      let w_start = i
      while i < len && is_ascii_alpha(bytes[i].to_int()) {
        i += 1
      }
      let word_buf = StringBuilder()
      for k = w_start; k < i; k = k + 1 {
        word_buf.write_char(bytes[k].to_int().to_char().unwrap())
      }
      let word = word_buf.to_string()
      let mut has_param = false
      let mut param = 0
      let mut neg = false
      if i < len && bytes[i] == b'-' {
        neg = true
        i += 1
      }
      while i < len && is_ascii_digit(bytes[i].to_int()) {
        has_param = true
        let d = bytes[i].to_int() - '0'.to_int()
        if param < 200_000_000 {
          param = param * 10 + d
        }
        i += 1
      }
      if neg {
        param = -param
      }
      if i < len && bytes[i] == b' ' {
        i += 1
      }
      let st = cur_style()
      if star_pending {
        star_pending = false
        if word == "objdata" || word == "macro" || word == "vba" {
          collector.loss(
            "macro-or-ole-skipped",
            "\\*\\\{word}",
            "word/document.xml",
            "Skipped embedded RTF object/macro destination without execution",
          )
        }
        continue
      }
      if word == "fonttbl" {
        set_style({ ..st, dest: Skip, in_skip: true, })
        continue
      }
      if word == "colortbl" {
        set_style({ ..st, dest: ColorTbl, in_skip: true, })
        cur_dest_depth = stack.length()
        colors.clear()
        color_cur = { r: 0, g: 0, b: 0, }
        continue
      }
      if word == "stylesheet" ||
        word == "info" ||
        word == "header" ||
        word == "footer" ||
        word == "headerl" ||
        word == "headerr" ||
        word == "footerl" ||
        word == "footerr" ||
        word == "footnote" ||
        word == "fldinst" ||
        word == "object" ||
        word == "objdata" {
        if word == "header" ||
          word == "footer" ||
          word == "footnote" ||
          word == "object" ||
          word == "objdata" {
          collector.loss(
            "rtf-destination-skipped",
            "\\\{word}",
            "word/document.xml",
            "Skipped secondary RTF destination \\\{word}",
            severity="info",
          )
        }
        set_style({ ..st, dest: Skip, in_skip: true, })
        continue
      }
      if word == "pict" {
        flush_bytes()
        set_style({ ..st, dest: PictOther, in_skip: false, })
        cur_dest_depth = stack.length()
        pict_hex.reset()
        pict_hex_len = 0
        pict_is_png = false
        pict_is_jpeg = false
        pict_active = true
        continue
      }
      if st.dest is ColorTbl {
        match word {
          "red" => if has_param { color_cur.r = param }
          "green" => if has_param { color_cur.g = param }
          "blue" => if has_param { color_cur.b = param }
          _ => ()
        }
        continue
      }
      if pict_active &&
        (st.dest is PictOther || st.dest is PictPng || st.dest is PictJpeg) {
        if word == "pngblip" {
          pict_is_png = true
          set_style({ ..st, dest: PictPng, in_skip: false, })
        } else if word == "jpegblip" {
          pict_is_jpeg = true
          set_style({ ..st, dest: PictJpeg, in_skip: false, })
        }
        continue
      }
      if st.in_skip || st.dest is Skip || !(st.dest is Body) {
        continue
      }
      match word {
        "ansicpg" =>
          if has_param {
            flush_bytes()
            set_style({ ..st, codepage: param, })
          }
        "uc" =>
          if has_param && param >= 0 {
            set_style({ ..st, uc_skip: param, })
          }
        "u" =>
          if has_param {
            flush_bytes()
            let u16_val = if param < 0 { param + 65536 } else { param }
            if u16_val >= 0xD800 && u16_val <= 0xDBFF {
              pending_high_surrogate = Some(u16_val)
            } else if u16_val >= 0xDC00 && u16_val <= 0xDFFF {
              if pending_high_surrogate is Some(hi) {
                let cp = 0x10000 + ((hi - 0xD800) << 10) + (u16_val - 0xDC00)
                push_run_text(cp.to_char().unwrap_or('\u{FFFD}').to_string())
              } else {
                push_run_text("\u{FFFD}")
              }
              pending_high_surrogate = None
            } else {
              pending_high_surrogate = None
              push_run_text(u16_val.to_char().unwrap_or('\u{FFFD}').to_string())
            }
            skip_chars = st.uc_skip
          }
        "b" => {
          flush_bytes()
          set_style({ ..st, bold: !has_param || param != 0, })
        }
        "i" => {
          flush_bytes()
          set_style({ ..st, italic: !has_param || param != 0, })
        }
        "ul" => {
          flush_bytes()
          set_style({ ..st, underline: !has_param || param != 0, })
        }
        "ulnone" => {
          flush_bytes()
          set_style({ ..st, underline: false, })
        }
        "strike" => {
          flush_bytes()
          set_style({ ..st, strike: !has_param || param != 0, })
        }
        "fs" =>
          if has_param && param > 0 {
            flush_bytes()
            set_style({ ..st, size_pt: Some(param.to_double() / 2.0), })
          }
        "cf" =>
          if has_param {
            flush_bytes()
            set_style({ ..st, color_idx: param, })
          }
        "plain" => {
          flush_bytes()
          set_style({
            ..st,
            bold: false,
            italic: false,
            underline: false,
            strike: false,
            size_pt: None,
            color_idx: 0,
          })
        }
        "pard" => {
          flush_bytes()
          pending_align = None
          if in_table && current_row.is_empty() && current_cell_paras.is_empty() {
            in_table = false
            flush_table()
          }
        }
        "ql" => pending_align = Some("left")
        "qc" => pending_align = Some("center")
        "qr" => pending_align = Some("right")
        "qj" => pending_align = Some("both")
        "par" => emit_paragraph()
        "line" => {
          flush_bytes()
          push_run_text("\n")
        }
        "tab" => {
          flush_bytes()
          push_run_text("\t")
        }
        "page" => {
          emit_paragraph()
          pending_page_break = true
        }
        "trowd" => {
          if !in_table {
            emit_paragraph()
            in_table = true
          }
          current_row = []
          current_cell_paras = []
        }
        "intbl" => in_table = true
        "cell" => {
          flush_bytes()
          if !pending_runs.is_empty() {
            current_cell_paras.push(pending_runs)
            pending_runs = []
          }
          if current_cell_paras.is_empty() {
            current_cell_paras.push([])
          }
          budget.charge_objects(1, part="rtf-cell")
          current_row.push({
            row_span: 1,
            col_span: 1,
            paragraphs: current_cell_paras,
            fill: None,
          })
          current_cell_paras = []
        }
        "row" => {
          flush_bytes()
          if !current_row.is_empty() {
            table_rows.push({ cells: current_row, })
            current_row = []
          }
          current_cell_paras = []
          in_table = false
        }
        _ => ()
      }
      continue
    }
    star_pending = false
    let st = cur_style()
    if st.dest is ColorTbl {
      if b == ';'.to_int() {
        colors.push(color_cur)
        color_cur = { r: 0, g: 0, b: 0, }
      }
      i += 1
      continue
    }
    if pict_active && (st.dest is PictPng || st.dest is PictJpeg) {
      if pict_hex_len.to_int64() < budget.entry_bytes * 2L {
        let ch = b.to_char().unwrap_or(' ')
        if hex_byte_to_int(b) >= 0 {
          pict_hex.write_char(ch)
          pict_hex_len += 1
        }
      }
      i += 1
      continue
    }
    if st.dest is Body && !st.in_skip {
      if skip_chars > 0 {
        skip_chars -= 1
      } else {
        byte_buf.push(bytes[i])
      }
    }
    i += 1
  }
  flush_bytes()
  flush_pict()
  flush_table()
  if !pending_runs.is_empty() {
    builder.add_paragraph(
      pending_runs,
      align?=pending_align,
      page_break=pending_page_break,
    )
  }
  let out = builder.build(budget)
  collector.finish("docx", out)
}
