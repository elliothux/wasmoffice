///|
fn read_biff12_header(data : BytesView, pos : Ref[Int32]) -> (Int32, Int32)? {
  let len = data.length()
  let mut p = pos.val
  if p >= len {
    return None
  }
  let b0 = data[p].to_int()
  p += 1
  let rec_id = if (b0 & 0x80) != 0 {
    guard p < len else { return None }
    let b1 = data[p].to_int()
    p += 1
    (b0 & 0x7F) | ((b1 & 0x7F) << 7)
  } else {
    b0
  }
  let mut rec_len = 0
  let mut shift = 0
  for i = 0; i < 4; i = i + 1 {
    guard p < len else { return None }
    let lb = data[p].to_int()
    p += 1
    rec_len = rec_len | ((lb & 0x7F) << shift)
    if (lb & 0x80) == 0 {
      pos.val = p
      return Some((rec_id, rec_len))
    }
    shift += 7
  }
  None
}

///|
fn read_biff12_wide_string(
  data : BytesView,
  off : Int32,
  budget : @common.ImportBudget,
) -> (String, Int32) raise @failure.Failure {
  guard off + 4 <= data.length() else {
    @failure.reject("malformed-package", "Truncated BIFF12 string length")
  }
  let cch = le_i32(data, off)
  guard cch >= 0 && off + 4 + cch * 2 <= data.length() else {
    @failure.reject("malformed-package", "Invalid BIFF12 string byte length")
  }
  let s = decode_utf16le(data[off + 4:off + 4 + cch * 2], budget, "xlsb-str")
  (s, off + 4 + cch * 2)
}

///|
priv struct XlsbSheetMeta {
  name : String
  rel_id : String
}

///|
fn parse_xlsb_workbook(
  data : Bytes,
  budget : @common.ImportBudget,
) -> (Array[XlsbSheetMeta], Array[ExternSheetRef]) raise @failure.Failure {
  let sheets : Array[XlsbSheetMeta] = []
  let extern_sheets : Array[ExternSheetRef] = []
  let view = data[:]
  let pos : Ref[Int32] = { val: 0, }
  while read_biff12_header(view, pos) is Some((rec_id, rec_len)) {
    budget.charge_steps(1, part="xlsb-wb")
    let start = pos.val
    let end = start + rec_len
    guard rec_len >= 0 && end <= view.length() else {
      @failure.reject("malformed-package", "Truncated BIFF12 workbook record")
    }
    let p = view[start:end]
    pos.val = end
    if rec_id == 0x009C && p.length() >= 12 {
      let (rel_id, next) = read_biff12_wide_string(p, 8, budget)
      let (name, _) = read_biff12_wide_string(p, next, budget)
      sheets.push({ name, rel_id, })
    } else if rec_id == 0x016A && p.length() >= 4 {
      let c_xti = le_i32(p, 0)
      for i = 0; i < c_xti; i = i + 1 {
        let off = 4 + i * 12
        if off + 12 <= p.length() {
          extern_sheets.push({
            sup_book: le_i32(p, off),
            itab_first: le_i32(p, off + 4),
            itab_last: le_i32(p, off + 8),
          })
        }
      }
    }
  }
  (sheets, extern_sheets)
}

///|
fn parse_xlsb_sst(
  data : Bytes,
  budget : @common.ImportBudget,
) -> Array[String] raise @failure.Failure {
  let out : Array[String] = []
  let view = data[:]
  let pos : Ref[Int32] = { val: 0, }
  while read_biff12_header(view, pos) is Some((rec_id, rec_len)) {
    budget.charge_steps(1, part="xlsb-sst")
    let start = pos.val
    let end = start + rec_len
    guard rec_len >= 0 && end <= view.length() else {
      @failure.reject("malformed-package", "Truncated BIFF12 SST record")
    }
    let p = view[start:end]
    pos.val = end
    if rec_id == 0x0013 && p.length() >= 5 {
      budget.charge_objects(1, part="xlsb-sst")
      let (s, _) = read_biff12_wide_string(p, 1, budget)
      out.push(s)
    }
  }
  out
}

///|
fn parse_rels_map(
  zip : @common.SafeZip,
  path : String,
) -> Map[String, String] raise @failure.Failure {
  let map : Map[String, String] = Map([])
  guard zip.read_xml_ci(path) is Some(doc) else { return map }
  let base_dir = @common.zip_parent_dir(@common.zip_parent_dir(path))
  for node in doc.nodes() {
    if node.name == "Relationship" {
      if @common.xml_attr(node, "Id") is Some(id) &&
        @common.xml_attr(node, "Target") is Some(target) {
        if @common.resolve_zip_path(base_dir, target) is Some(resolved) {
          map[id] = resolved
        }
      }
    }
  }
  map
}

///|
/// Converts an Excel Binary Workbook (XLSB / BIFF12 ZIP) into XLSX.
pub fn import_xlsb(
  bytes : Bytes,
  budget~ : @common.ImportBudget = @common.ImportBudget::default(),
) -> @common.ImportResult raise @failure.Failure {
  let zip = @common.SafeZip::open(bytes, budget)
  defer zip.close()
  if zip.find_ci("EncryptionInfo") is Some(_) ||
    zip.find_ci("EncryptedPackage") is Some(_) {
    @failure.reject("encrypted-package", "XLSB package is encrypted")
  }
  let collector = @common.ImportCollector::new()
  if zip.find_ci("xl/vbaProject.bin") is Some(vba) {
    collector.warn(
      "macro-detected", vba, "Detected VBA macro project in XLSB; macros were not imported or executed",
    )
    collector.loss(
      "macro-not-executed", vba, "xl/workbook.xml", "Macros are diagnostic-only and never executed or copied into XLSX output",
    )
  }
  guard zip.read_ci("xl/workbook.bin") is Some(wb_bytes) else {
    @failure.reject("malformed-package", "Missing xl/workbook.bin in XLSB")
  }
  let (sheet_metas, extern_sheets) = parse_xlsb_workbook(wb_bytes, budget)
  let rels = parse_rels_map(zip, "xl/_rels/workbook.bin.rels")
  let sst = match zip.read_ci("xl/sharedStrings.bin") {
    Some(sst_bytes) => parse_xlsb_sst(sst_bytes, budget)
    None => []
  }
  let sheet_names = sheet_metas.map(s => s.name)
  let builder = @common.XlsxBuilder::new()
  for idx = 0; idx < sheet_metas.length(); idx = idx + 1 {
    let meta = sheet_metas[idx]
    let target = match rels.get(meta.rel_id) {
      Some(path) => path
      None => "xl/worksheets/sheet\{idx + 1}.bin"
    }
    guard zip.read_ci(target) is Some(sbytes) else {
      collector.loss(
        "xlsb-sheet-missing", target, "xl/worksheets", "Referenced XLSB worksheet stream was missing",
      )
      continue
    }
    let sheet = builder.add_sheet(meta.name)
    let view = sbytes[:]
    let pos : Ref[Int32] = { val: 0, }
    let mut cur_row = 0
    while read_biff12_header(view, pos) is Some((rec_id, rec_len)) {
      budget.charge_steps(1, part=target)
      let start = pos.val
      let end = start + rec_len
      guard rec_len >= 0 && end <= view.length() else {
        @failure.reject(
          "malformed-package",
          "Truncated BIFF12 worksheet record",
          part=target,
        )
      }
      let p = view[start:end]
      pos.val = end
      match rec_id {
        0x0000 =>
          if p.length() >= 4 {
            cur_row = le_i32(p, 0)
            if p.length() >= 13 {
              let miy_rw = le_u16(p, 8)
              if miy_rw > 0 {
                sheet.set_row_height(cur_row, miy_rw.to_double() / 20.0)
              }
            }
          }
        0x0002 =>
          if p.length() >= 12 {
            budget.charge_objects(1, part=target)
            let col = le_i32(p, 0)
            sheet.set_cell(cur_row, col, Number(decode_rk(le_u32(p, 8))))
          }
        0x0003 =>
          if p.length() >= 9 {
            budget.charge_objects(1, part=target)
            let col = le_i32(p, 0)
            sheet.set_cell(cur_row, col, Error(excel_err_text(p[8].to_int())))
          }
        0x0004 =>
          if p.length() >= 9 {
            budget.charge_objects(1, part=target)
            let col = le_i32(p, 0)
            sheet.set_cell(cur_row, col, Bool(p[8] != b'\x00'))
          }
        0x0005 =>
          if p.length() >= 16 {
            budget.charge_objects(1, part=target)
            let col = le_i32(p, 0)
            sheet.set_cell(cur_row, col, Number(le_f64(p, 8)))
          }
        0x0006 =>
          if p.length() >= 12 {
            budget.charge_objects(1, part=target)
            let col = le_i32(p, 0)
            let (s, _) = read_biff12_wide_string(p, 8, budget)
            sheet.set_cell(cur_row, col, Text(s))
          }
        0x0007 =>
          if p.length() >= 12 {
            budget.charge_objects(1, part=target)
            let col = le_i32(p, 0)
            let isst = le_i32(p, 8)
            if isst >= 0 && isst < sst.length() {
              sheet.set_cell(cur_row, col, Text(sst[isst]))
            }
          }
        0x0008 =>
          if p.length() >= 18 {
            budget.charge_objects(1, part=target)
            let col = le_i32(p, 0)
            let (cached, next) = read_biff12_wide_string(p, 8, budget)
            if next + 6 <= p.length() {
              let cce = le_i32(p, next + 2)
              let rgce_start = next + 6
              let rgce_end = (rgce_start + cce).min(p.length())
              let (expr_opt, err_opt) = decompile_biff_formula(
                p[rgce_start:rgce_end],
                cur_row,
                col,
                extern_sheets,
                sheet_names,
                true,
                budget,
              )
              match expr_opt {
                Some(expr) =>
                  sheet.set_cell(
                    cur_row,
                    col,
                    Formula(
                      expr~,
                      cached_num=None,
                      cached_str=Some(cached),
                      cached_bool=None,
                      cached_err=None,
                    ),
                  )
                None => {
                  let reason = err_opt.unwrap_or("unknown")
                  collector.loss(
                    "formula-decompile-failed",
                    "\{meta.name}!\{@common.xlsx_cell_ref(cur_row, col)}",
                    target,
                    "Kept cached string only; could not decompile BIFF12 formula (\{reason})",
                  )
                  sheet.set_cell(cur_row, col, Text(cached))
                }
              }
            } else {
              sheet.set_cell(cur_row, col, Text(cached))
            }
          }
        0x0009 =>
          if p.length() >= 22 {
            budget.charge_objects(1, part=target)
            let col = le_i32(p, 0)
            let cached = le_f64(p, 8)
            let cce = le_i32(p, 18)
            let rgce_start = 22
            let rgce_end = (rgce_start + cce).min(p.length())
            let (expr_opt, err_opt) = decompile_biff_formula(
              p[rgce_start:rgce_end],
              cur_row,
              col,
              extern_sheets,
              sheet_names,
              true,
              budget,
            )
            match expr_opt {
              Some(expr) =>
                sheet.set_cell(
                  cur_row,
                  col,
                  Formula(
                    expr~,
                    cached_num=Some(cached),
                    cached_str=None,
                    cached_bool=None,
                    cached_err=None,
                  ),
                )
              None => {
                let reason = err_opt.unwrap_or("unknown")
                collector.loss(
                  "formula-decompile-failed",
                  "\{meta.name}!\{@common.xlsx_cell_ref(cur_row, col)}",
                  target,
                  "Kept cached number only; could not decompile BIFF12 formula (\{reason})",
                )
                sheet.set_cell(cur_row, col, Number(cached))
              }
            }
          }
        0x000A =>
          if p.length() >= 15 {
            budget.charge_objects(1, part=target)
            let col = le_i32(p, 0)
            let cached = p[8] != b'\x00'
            let cce = le_i32(p, 11)
            let rgce_start = 15
            let rgce_end = (rgce_start + cce).min(p.length())
            let (expr_opt, _) = decompile_biff_formula(
              p[rgce_start:rgce_end],
              cur_row,
              col,
              extern_sheets,
              sheet_names,
              true,
              budget,
            )
            match expr_opt {
              Some(expr) =>
                sheet.set_cell(
                  cur_row,
                  col,
                  Formula(
                    expr~,
                    cached_num=None,
                    cached_str=None,
                    cached_bool=Some(cached),
                    cached_err=None,
                  ),
                )
              None => sheet.set_cell(cur_row, col, Bool(cached))
            }
          }
        0x000B =>
          if p.length() >= 15 {
            budget.charge_objects(1, part=target)
            let col = le_i32(p, 0)
            let cached = excel_err_text(p[8].to_int())
            let cce = le_i32(p, 11)
            let rgce_start = 15
            let rgce_end = (rgce_start + cce).min(p.length())
            let (expr_opt, _) = decompile_biff_formula(
              p[rgce_start:rgce_end],
              cur_row,
              col,
              extern_sheets,
              sheet_names,
              true,
              budget,
            )
            match expr_opt {
              Some(expr) =>
                sheet.set_cell(
                  cur_row,
                  col,
                  Formula(
                    expr~,
                    cached_num=None,
                    cached_str=None,
                    cached_bool=None,
                    cached_err=Some(cached),
                  ),
                )
              None => sheet.set_cell(cur_row, col, Error(cached))
            }
          }
        0x00B0 =>
          if p.length() >= 16 {
            sheet.add_merge(
              le_i32(p, 0),
              le_i32(p, 8),
              le_i32(p, 4),
              le_i32(p, 12),
            )
          }
        0x003C =>
          if p.length() >= 12 {
            let c1 = le_i32(p, 0)
            let c2 = le_i32(p, 4)
            let coldx = le_i32(p, 8)
            for c = c1; c <= c2 && c < c1 + 256; c = c + 1 {
              sheet.set_col_width(c, coldx.to_double() / 256.0)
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
