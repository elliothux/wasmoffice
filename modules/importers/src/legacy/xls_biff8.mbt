///|
priv struct Biff8SheetMeta {
  name : String
  offset : Int32
  kind : Int32
}

///|
priv struct Biff8Font {
  bold : Bool
  italic : Bool
}

///|
priv struct Biff8Xf {
  font_idx : Int32
  fmt_idx : Int32
}

///|
priv struct Biff8Reader {
  chunks : Array[BytesView]
  mut chunk_idx : Int32
  mut pos : Int32
}

///|
fn Biff8Reader::remaining(self : Biff8Reader) -> Int32 {
  if self.chunk_idx >= self.chunks.length() {
    0
  } else {
    self.chunks[self.chunk_idx].length() - self.pos
  }
}

///|
fn Biff8Reader::advance_chunk(self : Biff8Reader) -> Bool {
  if self.chunk_idx + 1 >= self.chunks.length() {
    return false
  }
  self.chunk_idx += 1
  self.pos = 0
  true
}

///|
fn Biff8Reader::read_byte(self : Biff8Reader) -> Int32? {
  while self.chunk_idx < self.chunks.length() {
    let ch = self.chunks[self.chunk_idx]
    if self.pos < ch.length() {
      let b = ch[self.pos].to_int()
      self.pos += 1
      return Some(b)
    }
    if !self.advance_chunk() {
      break
    }
  }
  None
}

///|
fn Biff8Reader::read_u16(self : Biff8Reader) -> Int32? {
  guard self.read_byte() is Some(lo) && self.read_byte() is Some(hi) else {
    return None
  }
  Some(lo | (hi << 8))
}

///|
fn Biff8Reader::read_i32(self : Biff8Reader) -> Int32? {
  guard self.read_byte() is Some(b0) &&
    self.read_byte() is Some(b1) &&
    self.read_byte() is Some(b2) &&
    self.read_byte() is Some(b3) else {
    return None
  }
  let u = b0.reinterpret_as_uint() |
    (b1.reinterpret_as_uint() << 8) |
    (b2.reinterpret_as_uint() << 16) |
    (b3.reinterpret_as_uint() << 24)
  Some(u.reinterpret_as_int())
}

///|
fn Biff8Reader::skip(self : Biff8Reader, count : Int32) -> Bool {
  let mut left = count
  while left > 0 {
    let rem = self.remaining()
    if rem == 0 {
      if !self.advance_chunk() {
        return false
      }
      continue
    }
    let step = rem.min(left)
    self.pos += step
    left -= step
  }
  true
}

///|
fn Biff8Reader::read_xl_string(
  self : Biff8Reader,
  budget : @common.ImportBudget,
) -> String raise @failure.Failure {
  guard self.read_u16() is Some(cch) && self.read_byte() is Some(flags) else {
    @failure.reject("malformed-package", "Truncated BIFF8 SST string header")
  }
  let mut high_byte = (flags & 0x01) != 0
  let has_ext = (flags & 0x04) != 0
  let has_rich = (flags & 0x08) != 0
  let rich_runs = if has_rich { self.read_u16().unwrap_or(0) } else { 0 }
  let ext_len = if has_ext { self.read_i32().unwrap_or(0) } else { 0 }
  let out = StringBuilder()
  let mut chars_left = cch
  while chars_left > 0 {
    if self.remaining() == 0 {
      guard self.advance_chunk() else {
        @failure.reject("malformed-package", "Truncated BIFF8 SST continuation")
      }
      // Every CONTINUE boundary inside string character data starts with a 1-byte grbit.
      guard self.read_byte() is Some(cont_flags) else {
        @failure.reject(
          "malformed-package", "Truncated BIFF8 SST CONTINUE flag",
        )
      }
      high_byte = (cont_flags & 0x01) != 0
    }
    let rem = self.remaining()
    if high_byte {
      let avail_chars = rem / 2
      if avail_chars == 0 {
        let lo = self.read_byte().unwrap_or(0)
        let hi = self.read_byte().unwrap_or(0)
        let u = lo | (hi << 8)
        out.write_char(u.to_char().unwrap_or('\u{FFFD}'))
        chars_left -= 1
      } else {
        let take = avail_chars.min(chars_left)
        let slice = self.chunks[self.chunk_idx][self.pos:self.pos + take * 2]
        self.pos += take * 2
        budget.charge_inflate((take * 2).to_int64(), part="xls-sst")
        out.write_string(decode_utf16le(slice, budget, "xls-sst"))
        chars_left -= take
      }
    } else {
      let take = rem.min(chars_left)
      let slice = self.chunks[self.chunk_idx][self.pos:self.pos + take]
      self.pos += take
      budget.charge_inflate(take.to_int64(), part="xls-sst")
      out.write_string(decode_cp1252(slice))
      chars_left -= take
    }
  }
  if rich_runs > 0 {
    ignore(self.skip(rich_runs * 4))
  }
  if ext_len > 0 {
    ignore(self.skip(ext_len))
  }
  out.to_string()
}

///|
fn decode_rk(rk : UInt32) -> Double {
  let div100 = (rk & 0x01U) != 0U
  let is_int = (rk & 0x02U) != 0U
  let base = if is_int {
    let signed = rk.reinterpret_as_int() >> 2
    signed.to_double()
  } else {
    let bits = (rk & 0xFFFFFFFCU).to_uint64() << 32
    bits.reinterpret_as_double()
  }
  if div100 {
    base / 100.0
  } else {
    base
  }
}

///|
fn parse_biff8_short_unicode(
  data : BytesView,
  off : Int32,
  budget : @common.ImportBudget,
) -> (String, Int32) raise @failure.Failure {
  guard off + 2 <= data.length() else { return ("", off) }
  let cch = data[off].to_int()
  let flags = data[off + 1].to_int()
  let start = off + 2
  if (flags & 0x01) != 0 {
    let byte_len = cch * 2
    guard start + byte_len <= data.length() else { return ("", data.length()) }
    (
      decode_utf16le(data[start:start + byte_len], budget, "xls-name"),
      start + byte_len,
    )
  } else {
    guard start + cch <= data.length() else { return ("", data.length()) }
    (decode_cp1252(data[start:start + cch]), start + cch)
  }
}

///|
fn parse_biff8_unicode_string(
  data : BytesView,
  off : Int32,
  budget : @common.ImportBudget,
) -> (String, Int32) raise @failure.Failure {
  guard off + 3 <= data.length() else { return ("", off) }
  let cch = le_u16(data, off)
  let flags = data[off + 2].to_int()
  let mut p = off + 3
  let high = (flags & 0x01) != 0
  let has_ext = (flags & 0x04) != 0
  let has_rich = (flags & 0x08) != 0
  let rich_runs = if has_rich && p + 2 <= data.length() {
    let v = le_u16(data, p)
    p += 2
    v
  } else {
    0
  }
  let ext_len = if has_ext && p + 4 <= data.length() {
    let v = le_i32(data, p)
    p += 4
    v
  } else {
    0
  }
  let byte_len = if high { cch * 2 } else { cch }
  guard p + byte_len <= data.length() else { return ("", data.length()) }
  let s = if high {
    decode_utf16le(data[p:p + byte_len], budget, "xls-str")
  } else {
    decode_cp1252(data[p:p + byte_len])
  }
  p += byte_len + rich_runs * 4 + ext_len
  (s, p.min(data.length()))
}

///|
fn parse_biff8_sst(
  chunks : Array[BytesView],
  budget : @common.ImportBudget,
) -> Array[String] raise @failure.Failure {
  let reader : Biff8Reader = { chunks, chunk_idx: 0, pos: 0, }
  guard reader.read_i32() is Some(_cst_total) &&
    reader.read_i32() is Some(cst_unique) else {
    return []
  }
  guard cst_unique >= 0 && cst_unique <= budget.max_objects else {
    @failure.reject(
      "limit-exceeded", "BIFF8 SST unique count exceeds object budget",
    )
  }
  let out : Array[String] = []
  for _ in 0..<cst_unique {
    budget.charge_objects(1, part="xls-sst")
    out.push(reader.read_xl_string(budget))
  }
  out
}

///|
fn builtin_xls_num_fmt(id : Int32) -> String? {
  match id {
    0 => None
    1 => Some("0")
    2 => Some("0.00")
    3 => Some("#,##0")
    4 => Some("#,##0.00")
    9 => Some("0%")
    10 => Some("0.00%")
    14 => Some("m/d/yyyy")
    _ => None
  }
}

///|
fn lookup_xf_style(
  xf_idx : Int32,
  xfs : Array[Biff8Xf],
  fonts : Array[Biff8Font],
  formats : Map[Int32, String],
) -> (String?, Bool, Bool) {
  if xf_idx < 0 || xf_idx >= xfs.length() {
    return (None, false, false)
  }
  let xf = xfs[xf_idx]
  let fmt = match formats.get(xf.fmt_idx) {
    Some(f) => Some(f)
    None => builtin_xls_num_fmt(xf.fmt_idx)
  }
  let (bold, italic) = if xf.font_idx >= 0 && xf.font_idx < fonts.length() {
    (fonts[xf.font_idx].bold, fonts[xf.font_idx].italic)
  } else {
    (false, false)
  }
  (fmt, bold, italic)
}

///|
/// Converts a legacy Excel 97-2003 OLE2 BIFF8 XLS binary into XLSX.
pub fn import_xls(
  bytes : Bytes,
  budget~ : @common.ImportBudget = @common.ImportBudget::default(),
) -> @common.ImportResult raise @failure.Failure {
  let doc = open_ole2_unchecked(bytes, budget, "XLS")
  let wb_entry = match doc.find_ci("Workbook") {
    Some(e) => e
    None =>
      match doc.find_ci("Book") {
        Some(e) => e
        None =>
          @failure.reject(
            "malformed-package", "Missing XLS Workbook/Book stream",
          )
      }
  }
  let stream = charge_ole2_read(doc, wb_entry, budget)
  let collector = @common.ImportCollector::new()
  detect_ole2_macros(doc, collector, "XLS", "xl/workbook.xml")
  let view = stream[:]
  let sheets : Array[Biff8SheetMeta] = []
  let sst : Array[String] = []
  let extern_sheets : Array[ExternSheetRef] = []
  let formats : Map[Int32, String] = Map([])
  let fonts : Array[Biff8Font] = []
  let xfs : Array[Biff8Xf] = []
  let mut sup_idx = 0
  let mut pos = 0
  let mut depth = 0
  while pos + 4 <= view.length() {
    budget.charge_steps(1, part="xls-globals")
    let rec_id = le_u16(view, pos)
    let rec_len = le_u16(view, pos + 2)
    let data_start = pos + 4
    let data_end = data_start + rec_len
    guard data_end <= view.length() else {
      @failure.reject("malformed-package", "Truncated BIFF8 global record")
    }
    let payload = view[data_start:data_end]
    pos = data_end
    if rec_id == 0x0809 {
      depth += 1
      continue
    }
    if rec_id == 0x002F {
      @failure.reject(
        "encrypted-package",
        "XLS workbook is password-protected or encrypted",
        part=wb_entry.path,
      )
    }
    if rec_id == 0x000A {
      depth -= 1
      if depth <= 0 {
        break
      }
      continue
    }
    if rec_id == 0x0085 && payload.length() >= 8 {
      let lb_ply_pos = le_i32(payload, 0)
      let dt = payload[5].to_int()
      let (name, _) = parse_biff8_short_unicode(payload, 6, budget)
      sheets.push({ name, offset: lb_ply_pos, kind: dt, })
    } else if rec_id == 0x01AE {
      sup_idx += 1
    } else if rec_id == 0x0017 && payload.length() >= 2 {
      let c_xti = le_u16(payload, 0)
      for i = 0; i < c_xti; i = i + 1 {
        let xoff = 2 + i * 6
        if xoff + 6 <= payload.length() {
          extern_sheets.push({
            sup_book: le_u16(payload, xoff),
            itab_first: le_i16(payload, xoff + 2),
            itab_last: le_i16(payload, xoff + 4),
          })
        }
      }
      ignore(sup_idx)
    } else if rec_id == 0x001E && payload.length() >= 5 {
      let fmt_idx = le_u16(payload, 0)
      let (fmt_str, _) = parse_biff8_unicode_string(payload, 2, budget)
      formats[fmt_idx] = fmt_str
    } else if rec_id == 0x0031 && payload.length() >= 10 {
      let grbit = le_u16(payload, 2)
      let bls = le_u16(payload, 6)
      fonts.push({ bold: bls >= 700, italic: (grbit & 0x02) != 0, })
    } else if rec_id == 0x00E0 && payload.length() >= 4 {
      xfs.push({ font_idx: le_u16(payload, 0), fmt_idx: le_u16(payload, 2), })
    } else if rec_id == 0x00FC {
      let chunks : Array[BytesView] = [payload]
      while pos + 4 <= view.length() && le_u16(view, pos) == 0x003C {
        let cont_len = le_u16(view, pos + 2)
        let c_start = pos + 4
        let c_end = c_start + cont_len
        guard c_end <= view.length() else {
          @failure.reject(
            "malformed-package", "Truncated BIFF8 CONTINUE record",
          )
        }
        chunks.push(view[c_start:c_end])
        pos = c_end
      }
      for s in parse_biff8_sst(chunks, budget) {
        sst.push(s)
      }
    }
  }
  let sheet_names = sheets.map(s => s.name)
  let builder = @common.XlsxBuilder::new()
  let visited : Set[Int32] = Set([])
  for meta in sheets {
    if meta.kind != 0x00 {
      collector.loss(
        "xls-non-worksheet-skipped",
        meta.name,
        "xl/workbook.xml",
        "Skipped non-worksheet BIFF8 bound sheet (type \{meta.kind})",
        severity="info",
      )
      continue
    }
    guard meta.offset >= 0 &&
      meta.offset + 4 <= view.length() &&
      !visited.contains(meta.offset) else {
      collector.loss(
        "xls-sheet-offset-invalid",
        meta.name,
        "xl/worksheets",
        "Invalid or duplicate BOUNDSHEET stream offset",
      )
      continue
    }
    visited.insert(meta.offset)
    let sheet = builder.add_sheet(meta.name)
    let mut sp = meta.offset
    let mut sdepth = 0
    let mut pending_fmla : (Int32, Int32, Int32, String)? = None
    while sp + 4 <= view.length() {
      budget.charge_steps(1, part="xls-sheet")
      let rec_id = le_u16(view, sp)
      let rec_len = le_u16(view, sp + 2)
      let d_start = sp + 4
      let d_end = d_start + rec_len
      guard d_end <= view.length() else {
        @failure.reject("malformed-package", "Truncated BIFF8 sheet record")
      }
      let p = view[d_start:d_end]
      sp = d_end
      if rec_id == 0x0809 {
        sdepth += 1
        continue
      }
      if rec_id == 0x000A {
        sdepth -= 1
        if sdepth <= 0 {
          break
        }
        continue
      }
      if rec_id == 0x0207 {
        if pending_fmla is Some((fr, fc, fxf, expr)) {
          let (s, _) = parse_biff8_unicode_string(p, 0, budget)
          let (fmt, bold, italic) = lookup_xf_style(fxf, xfs, fonts, formats)
          sheet.set_cell(
            fr,
            fc,
            Formula(
              expr~,
              cached_num=None,
              cached_str=Some(s),
              cached_bool=None,
              cached_err=None,
            ),
            num_fmt?=fmt,
            bold~,
            italic~,
          )
          pending_fmla = None
        }
        continue
      }
      if pending_fmla is Some((fr, fc, fxf, expr)) {
        let (fmt, bold, italic) = lookup_xf_style(fxf, xfs, fonts, formats)
        sheet.set_cell(
          fr,
          fc,
          Formula(
            expr~,
            cached_num=None,
            cached_str=None,
            cached_bool=None,
            cached_err=None,
          ),
          num_fmt?=fmt,
          bold~,
          italic~,
        )
        pending_fmla = None
      }
      match rec_id {
        0x00FD =>
          if p.length() >= 10 {
            budget.charge_objects(1, part="xls-cell")
            let r = le_u16(p, 0)
            let c = le_u16(p, 2)
            let xf = le_u16(p, 4)
            let isst = le_i32(p, 6)
            if isst >= 0 && isst < sst.length() {
              let (fmt, bold, italic) = lookup_xf_style(xf, xfs, fonts, formats)
              sheet.set_cell(
                r,
                c,
                Text(sst[isst]),
                num_fmt?=fmt,
                bold~,
                italic~,
              )
            }
          }
        0x0204 =>
          if p.length() >= 9 {
            budget.charge_objects(1, part="xls-cell")
            let r = le_u16(p, 0)
            let c = le_u16(p, 2)
            let xf = le_u16(p, 4)
            let (s, _) = parse_biff8_unicode_string(p, 6, budget)
            let (fmt, bold, italic) = lookup_xf_style(xf, xfs, fonts, formats)
            sheet.set_cell(r, c, Text(s), num_fmt?=fmt, bold~, italic~)
          }
        0x0203 =>
          if p.length() >= 14 {
            budget.charge_objects(1, part="xls-cell")
            let r = le_u16(p, 0)
            let c = le_u16(p, 2)
            let xf = le_u16(p, 4)
            let v = le_f64(p, 6)
            let (fmt, bold, italic) = lookup_xf_style(xf, xfs, fonts, formats)
            sheet.set_cell(r, c, Number(v), num_fmt?=fmt, bold~, italic~)
          }
        0x027E =>
          if p.length() >= 10 {
            budget.charge_objects(1, part="xls-cell")
            let r = le_u16(p, 0)
            let c = le_u16(p, 2)
            let xf = le_u16(p, 4)
            let v = decode_rk(le_u32(p, 6))
            let (fmt, bold, italic) = lookup_xf_style(xf, xfs, fonts, formats)
            sheet.set_cell(r, c, Number(v), num_fmt?=fmt, bold~, italic~)
          }
        0x00BD =>
          if p.length() >= 6 {
            let r = le_u16(p, 0)
            let col_first = le_u16(p, 2)
            let count = (p.length() - 6) / 6
            for i = 0; i < count; i = i + 1 {
              budget.charge_objects(1, part="xls-cell")
              let off = 4 + i * 6
              let xf = le_u16(p, off)
              let v = decode_rk(le_u32(p, off + 2))
              let (fmt, bold, italic) = lookup_xf_style(xf, xfs, fonts, formats)
              sheet.set_cell(
                r,
                col_first + i,
                Number(v),
                num_fmt?=fmt,
                bold~,
                italic~,
              )
            }
          }
        0x0205 =>
          if p.length() >= 8 {
            budget.charge_objects(1, part="xls-cell")
            let r = le_u16(p, 0)
            let c = le_u16(p, 2)
            let xf = le_u16(p, 4)
            let val = p[6].to_int()
            let is_err = p[7] != b'\x00'
            let (fmt, bold, italic) = lookup_xf_style(xf, xfs, fonts, formats)
            sheet.set_cell(
              r,
              c,
              if is_err {
                Error(excel_err_text(val))
              } else {
                Bool(val != 0)
              },
              num_fmt?=fmt,
              bold~,
              italic~,
            )
          }
        0x0006 =>
          if p.length() >= 22 {
            budget.charge_objects(1, part="xls-formula")
            let r = le_u16(p, 0)
            let c = le_u16(p, 2)
            let xf = le_u16(p, 4)
            let cce = le_u16(p, 20)
            let rgce_end = (22 + cce).min(p.length())
            let (expr_opt, err_opt) = decompile_biff_formula(
              p[22:rgce_end],
              r,
              c,
              extern_sheets,
              sheet_names,
              false,
              budget,
            )
            let is_special = p[12] == b'\xff' && p[13] == b'\xff'
            let (fmt, bold, italic) = lookup_xf_style(xf, xfs, fonts, formats)
            match expr_opt {
              Some(expr) =>
                if is_special {
                  let kind_b = p[6].to_int()
                  if kind_b == 0 {
                    pending_fmla = Some((r, c, xf, expr))
                  } else if kind_b == 1 {
                    sheet.set_cell(
                      r,
                      c,
                      Formula(
                        expr~,
                        cached_num=None,
                        cached_str=None,
                        cached_bool=Some(p[8] != b'\x00'),
                        cached_err=None,
                      ),
                      num_fmt?=fmt,
                      bold~,
                      italic~,
                    )
                  } else if kind_b == 2 {
                    sheet.set_cell(
                      r,
                      c,
                      Formula(
                        expr~,
                        cached_num=None,
                        cached_str=None,
                        cached_bool=None,
                        cached_err=Some(excel_err_text(p[8].to_int())),
                      ),
                      num_fmt?=fmt,
                      bold~,
                      italic~,
                    )
                  } else {
                    sheet.set_cell(
                      r,
                      c,
                      Formula(
                        expr~,
                        cached_num=None,
                        cached_str=None,
                        cached_bool=None,
                        cached_err=None,
                      ),
                      num_fmt?=fmt,
                      bold~,
                      italic~,
                    )
                  }
                } else {
                  let cached_num = le_f64(p, 6)
                  sheet.set_cell(
                    r,
                    c,
                    Formula(
                      expr~,
                      cached_num=Some(cached_num),
                      cached_str=None,
                      cached_bool=None,
                      cached_err=None,
                    ),
                    num_fmt?=fmt,
                    bold~,
                    italic~,
                  )
                }
              None => {
                let reason = err_opt.unwrap_or("unknown")
                collector.loss(
                  "formula-decompile-failed",
                  "\{meta.name}!\{@common.xlsx_cell_ref(r, c)}",
                  "xl/worksheets",
                  "Kept cached value only; could not decompile BIFF8 formula (\{reason})",
                )
                if !is_special {
                  sheet.set_cell(
                    r,
                    c,
                    Number(le_f64(p, 6)),
                    num_fmt?=fmt,
                    bold~,
                    italic~,
                  )
                } else if p[6] == b'\x01' {
                  sheet.set_cell(
                    r,
                    c,
                    Bool(p[8] != b'\x00'),
                    num_fmt?=fmt,
                    bold~,
                    italic~,
                  )
                } else if p[6] == b'\x02' {
                  sheet.set_cell(
                    r,
                    c,
                    Error(excel_err_text(p[8].to_int())),
                    num_fmt?=fmt,
                    bold~,
                    italic~,
                  )
                }
              }
            }
          }
        0x00E5 =>
          if p.length() >= 2 {
            let cmcs = le_u16(p, 0)
            for i = 0; i < cmcs; i = i + 1 {
              let off = 2 + i * 8
              if off + 8 <= p.length() {
                sheet.add_merge(
                  le_u16(p, off),
                  le_u16(p, off + 4),
                  le_u16(p, off + 2),
                  le_u16(p, off + 6),
                )
              }
            }
          }
        0x0208 =>
          if p.length() >= 8 {
            let r = le_u16(p, 0)
            let miy_rw = le_u16(p, 6)
            if miy_rw > 0 && (miy_rw & 0x8000) == 0 {
              sheet.set_row_height(r, (miy_rw & 0x7FFF).to_double() / 20.0)
            }
          }
        0x007D =>
          if p.length() >= 6 {
            let c1 = le_u16(p, 0)
            let c2 = le_u16(p, 2)
            let col_dx = le_u16(p, 4)
            for c = c1; c <= c2 && c < c1 + 256; c = c + 1 {
              sheet.set_col_width(c, col_dx.to_double() / 256.0)
            }
          }
        _ => ()
      }
    }
  }
  if builder.sheets.is_empty() {
    ignore(builder.add_sheet("Sheet1"))
  }
  let out = builder.build(budget)
  collector.finish("xlsx", out)
}
