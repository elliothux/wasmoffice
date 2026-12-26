///|
/// Cell value representation emitted by `XlsxBuilder`.
pub(all) enum XlsxCellKind {
  Empty
  Number(Double)
  Text(String)
  Bool(Bool)
  Error(String)
  Formula(
    expr~ : String,
    cached_num~ : Double?,
    cached_str~ : String?,
    cached_bool~ : Bool?,
    cached_err~ : String?,
  )
}

///|
pub(all) struct XlsxCell {
  row : Int32
  col : Int32
  kind : XlsxCellKind
  num_fmt : String?
  bold : Bool
  italic : Bool
  fill : String?
  color : String?
}

///|
pub(all) struct XlsxMerge {
  r1 : Int32
  c1 : Int32
  r2 : Int32
  c2 : Int32
}

///|
/// One worksheet inside an `XlsxBuilder`.
pub struct XlsxSheetBuilder {
  name : String
  cells : Array[XlsxCell]
  merges : Array[XlsxMerge]
  col_widths : Map[Int32, Double]
  row_heights : Map[Int32, Double]
}

///|
pub fn XlsxSheetBuilder::set_cell(
  self : XlsxSheetBuilder,
  row : Int32,
  col : Int32,
  kind : XlsxCellKind,
  num_fmt? : String,
  bold~ : Bool = false,
  italic~ : Bool = false,
  fill? : String,
  color? : String,
) -> Unit {
  if row < 0 || col < 0 {
    return
  }
  self.cells.push({ row, col, kind, num_fmt, bold, italic, fill, color, })
}

///|
pub fn XlsxSheetBuilder::add_merge(
  self : XlsxSheetBuilder,
  r1 : Int32,
  c1 : Int32,
  r2 : Int32,
  c2 : Int32,
) -> Unit {
  if r1 >= 0 && c1 >= 0 && r2 >= r1 && c2 >= c1 && (r2 > r1 || c2 > c1) {
    self.merges.push({ r1, c1, r2, c2, })
  }
}

///|
pub fn XlsxSheetBuilder::set_col_width(
  self : XlsxSheetBuilder,
  col : Int32,
  width_chars : Double,
) -> Unit {
  if col >= 0 &&
    width_chars > 0.0 &&
    !width_chars.is_nan() &&
    !width_chars.is_inf() {
    self.col_widths[col] = width_chars.min(255.0)
  }
}

///|
pub fn XlsxSheetBuilder::set_row_height(
  self : XlsxSheetBuilder,
  row : Int32,
  height_pt : Double,
) -> Unit {
  if row >= 0 && height_pt > 0.0 && !height_pt.is_nan() && !height_pt.is_inf() {
    self.row_heights[row] = height_pt.min(409.5)
  }
}

///|
/// Minimal valid OOXML XLSX workbook builder with shared strings, formulas,
/// cached values, custom number formats, styles, and merged cells.
pub struct XlsxBuilder {
  sheets : Array[XlsxSheetBuilder]
  used_names : Set[String]
}

///|
pub fn XlsxBuilder::new() -> XlsxBuilder {
  { sheets: [], used_names: Set([]), }
}

///|
fn sanitize_sheet_name(
  raw : String,
  used : Set[String],
  index : Int32,
) -> String {
  let buf = StringBuilder()
  let mut count = 0
  for ch in raw {
    if count >= 31 {
      break
    }
    let bad = ch == '\\' ||
      ch == '/' ||
      ch == '?' ||
      ch == '*' ||
      ch == '[' ||
      ch == ']' ||
      ch == ':'
    if !bad {
      buf.write_char(ch)
      count += 1
    }
  }
  let base = buf.to_string().trim(chars=" \t\r\n'").to_owned()
  let stem = if base.is_empty() { "Sheet\{index}" } else { base }
  let mut candidate = stem
  let mut suffix = 1
  while used.contains(candidate.to_lower()) {
    let tail = "_\{suffix}"
    let keep = (31 - tail.length()).max(1)
    let cut = if stem.length() > keep { stem[:keep].to_owned() } else { stem }
    candidate = cut + tail
    suffix += 1
  }
  used.insert(candidate.to_lower())
  candidate
}

///|
pub fn XlsxBuilder::add_sheet(
  self : XlsxBuilder,
  name : String,
) -> XlsxSheetBuilder {
  let safe = sanitize_sheet_name(
    name,
    self.used_names,
    self.sheets.length() + 1,
  )
  let sheet : XlsxSheetBuilder = {
    name: safe,
    cells: [],
    merges: [],
    col_widths: Map([]),
    row_heights: Map([]),
  }
  self.sheets.push(sheet)
  sheet
}

///|
/// Converts a 0-based column index to Excel letters (`0` -> `A`, `26` -> `AA`).
pub fn xlsx_col_letters(col : Int32) -> String {
  let chars : Array[Char] = []
  let mut n = col + 1
  while n > 0 {
    let rem = (n - 1) % 26
    chars.push(('A'.to_int() + rem).to_char().unwrap())
    n = (n - 1) / 26
  }
  let out = StringBuilder()
  for i = chars.length() - 1; i >= 0; i = i - 1 {
    out.write_char(chars[i])
  }
  out.to_string()
}

///|
/// Formats a 0-based `(row, col)` address into Excel A1 notation.
pub fn xlsx_cell_ref(row : Int32, col : Int32) -> String {
  "\{xlsx_col_letters(col)}\{row + 1}"
}

///|
priv struct StyleTable {
  num_fmts : Array[String]
  num_fmt_ids : Map[String, Int32]
  fonts : Array[(Bool, Bool, String)]
  font_ids : Map[String, Int32]
  fills : Array[String]
  fill_ids : Map[String, Int32]
  xfs : Array[(Int32, Int32, Int32)]
  xf_ids : Map[String, Int32]
}

///|
fn StyleTable::new() -> StyleTable {
  {
    num_fmts: [],
    num_fmt_ids: Map([]),
    fonts: [(false, false, "000000")],
    font_ids: Map([("0|0|000000", 0)]),
    fills: ["", "gray125"],
    fill_ids: Map([("", 0), ("gray125", 1)]),
    xfs: [(0, 0, 0)],
    xf_ids: Map([("0|0|0", 0)]),
  }
}

///|
fn StyleTable::intern(
  self : StyleTable,
  num_fmt : String?,
  bold : Bool,
  italic : Bool,
  color : String?,
  fill : String?,
) -> Int32 {
  let nf_id = match num_fmt {
    None | Some("") | Some("General") => 0
    Some("@") => 49
    Some(code) =>
      match self.num_fmt_ids.get(code) {
        Some(id) => id
        None => {
          let id = 164 + self.num_fmts.length()
          self.num_fmts.push(code)
          self.num_fmt_ids[code] = id
          id
        }
      }
  }
  let clr = color.unwrap_or("000000")
  let fkey = "\{if bold { 1 } else { 0 }}|\{if italic { 1 } else { 0 }}|\{clr}"
  let font_id = match self.font_ids.get(fkey) {
    Some(id) => id
    None => {
      let id = self.fonts.length()
      self.fonts.push((bold, italic, clr))
      self.font_ids[fkey] = id
      id
    }
  }
  let fill_id = match fill {
    None | Some("") => 0
    Some(hex) =>
      match self.fill_ids.get(hex) {
        Some(id) => id
        None => {
          let id = self.fills.length()
          self.fills.push(hex)
          self.fill_ids[hex] = id
          id
        }
      }
  }
  let xkey = "\{nf_id}|\{font_id}|\{fill_id}"
  match self.xf_ids.get(xkey) {
    Some(id) => id
    None => {
      let id = self.xfs.length()
      self.xfs.push((nf_id, font_id, fill_id))
      self.xf_ids[xkey] = id
      id
    }
  }
}

///|
fn StyleTable::to_xml(self : StyleTable) -> String {
  let out = StringBuilder()
  out.write_string(
    "<styleSheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">",
  )
  if !self.num_fmts.is_empty() {
    out.write_string("<numFmts count=\"\{self.num_fmts.length()}\">")
    for i, code in self.num_fmts {
      out.write_string(
        "<numFmt numFmtId=\"\{164 + i}\" formatCode=\"\{escape_xml(code)}\"/>",
      )
    }
    out.write_string("</numFmts>")
  }
  out.write_string("<fonts count=\"\{self.fonts.length()}\">")
  for font in self.fonts {
    let (b, it, clr) = font
    out.write_string("<font>")
    if b {
      out.write_string("<b/>")
    }
    if it {
      out.write_string("<i/>")
    }
    out.write_string(
      "<sz val=\"11\"/><color rgb=\"FF\{escape_xml(clr)}\"/><name val=\"Calibri\"/></font>",
    )
  }
  out.write_string("</fonts><fills count=\"\{self.fills.length()}\">")
  for i, f in self.fills {
    if i == 0 {
      out.write_string("<fill><patternFill patternType=\"none\"/></fill>")
    } else if i == 1 {
      out.write_string("<fill><patternFill patternType=\"gray125\"/></fill>")
    } else {
      out.write_string(
        "<fill><patternFill patternType=\"solid\"><fgColor rgb=\"FF\{escape_xml(f)}\"/><bgColor indexed=\"64\"/></patternFill></fill>",
      )
    }
  }
  out.write_string(
    "</fills><borders count=\"1\"><border><left/><right/><top/><bottom/><diagonal/></border></borders><cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs><cellXfs count=\"\{self.xfs.length()}\">",
  )
  for xf in self.xfs {
    let (nf_id, font_id, fill_id) = xf
    out.write_string(
      "<xf numFmtId=\"\{nf_id}\" fontId=\"\{font_id}\" fillId=\"\{fill_id}\" borderId=\"0\" xfId=\"0\"",
    )
    if nf_id != 0 {
      out.write_string(" applyNumberFormat=\"1\"")
    }
    if font_id != 0 {
      out.write_string(" applyFont=\"1\"")
    }
    if fill_id != 0 {
      out.write_string(" applyFill=\"1\"")
    }
    out.write_string("/>")
  }
  out.write_string(
    "</cellXfs><cellStyles count=\"1\"><cellStyle name=\"Normal\" xfId=\"0\" builtinId=\"0\"/></cellStyles></styleSheet>",
  )
  out.to_string()
}

///|
/// Serializes all worksheets into valid OOXML XLSX package bytes.
pub fn XlsxBuilder::build(
  self : XlsxBuilder,
  budget : ImportBudget,
) -> Bytes raise @failure.Failure {
  if self.sheets.is_empty() {
    ignore(self.add_sheet("Sheet1"))
  }
  let styles = StyleTable::new()
  let sst : Array[String] = []
  let sst_index : Map[String, Int32] = Map([])
  let intern_string = (text : String) => {
    match sst_index.get(text) {
      Some(id) => id
      None => {
        let id = sst.length()
        sst.push(text)
        sst_index[text] = id
        id
      }
    }
  }
  let parts : Map[String, Bytes] = Map([])
  let types = StringBuilder()
  types.write_string(
    "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml\"/>",
  )
  let wb_sheets = StringBuilder()
  let wb_rels = StringBuilder()
  wb_rels.write_string(
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"styles\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/>",
  )
  for idx, sheet in self.sheets {
    let sheet_num = idx + 1
    let rel_id = "sheet\{sheet_num}"
    wb_sheets.write_string(
      "<sheet name=\"\{escape_xml(sheet.name)}\" sheetId=\"\{sheet_num}\" r:id=\"\{rel_id}\"/>",
    )
    wb_rels.write_string(
      "<Relationship Id=\"\{rel_id}\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet\{sheet_num}.xml\"/>",
    )
    types.write_string(
      "<Override PartName=\"/xl/worksheets/sheet\{sheet_num}.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>",
    )
    let sorted = sheet.cells.copy()
    sorted.sort_by((a, b) => {
      let rc = a.row.compare(b.row)
      if rc != 0 {
        rc
      } else {
        a.col.compare(b.col)
      }
    })
    let mut max_row = 0
    let mut max_col = 0
    for c in sorted {
      if c.row > max_row {
        max_row = c.row
      }
      if c.col > max_col {
        max_col = c.col
      }
    }
    let sx = StringBuilder()
    let tab_attr = if idx == 0 { " tabSelected=\"1\"" } else { "" }
    sx.write_string(
      "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><dimension ref=\"A1:\{xlsx_cell_ref(max_row, max_col)}\"/><sheetViews><sheetView workbookViewId=\"0\"\{tab_attr}><selection activeCell=\"A1\" sqref=\"A1\"/></sheetView></sheetViews><sheetFormatPr defaultRowHeight=\"15\"/>",
    )
    if !sheet.col_widths.is_empty() {
      let col_keys = sheet.col_widths.keys().collect()
      col_keys.sort()
      sx.write_string("<cols>")
      for col in col_keys {
        let w = sheet.col_widths[col]
        sx.write_string(
          "<col min=\"\{col + 1}\" max=\"\{col + 1}\" width=\"\{w}\" customWidth=\"1\"/>",
        )
      }
      sx.write_string("</cols>")
    }
    sx.write_string("<sheetData>")
    let mut i = 0
    while i < sorted.length() {
      let cur_row = sorted[i].row
      sx.write_string("<row r=\"\{cur_row + 1}\"")
      if sheet.row_heights.get(cur_row) is Some(ht) {
        sx.write_string(" ht=\"\{ht}\" customHeight=\"1\"")
      }
      sx.write_string(">")
      while i < sorted.length() && sorted[i].row == cur_row {
        let cell = sorted[i]
        // Deduplicate last-wins if caller wrote the same coordinate twice.
        if i + 1 < sorted.length() &&
          sorted[i + 1].row == cur_row &&
          sorted[i + 1].col == cell.col {
          i += 1
          continue
        }
        let s_id = styles.intern(
          cell.num_fmt,
          cell.bold,
          cell.italic,
          cell.color,
          cell.fill,
        )
        let ref_str = xlsx_cell_ref(cell.row, cell.col)
        let s_attr = if s_id > 0 { " s=\"\{s_id}\"" } else { "" }
        match cell.kind {
          Empty => sx.write_string("<c r=\"\{ref_str}\"\{s_attr}/>")
          Number(v) =>
            if v.is_nan() || v.is_inf() {
              sx.write_string(
                "<c r=\"\{ref_str}\"\{s_attr} t=\"e\"><v>#NUM!</v></c>",
              )
            } else {
              sx.write_string("<c r=\"\{ref_str}\"\{s_attr}><v>\{v}</v></c>")
            }
          Text(t) => {
            let sid = intern_string(t)
            sx.write_string(
              "<c r=\"\{ref_str}\"\{s_attr} t=\"s\"><v>\{sid}</v></c>",
            )
          }
          Bool(b) =>
            sx.write_string(
              "<c r=\"\{ref_str}\"\{s_attr} t=\"b\"><v>\{if b { 1 } else { 0 }}</v></c>",
            )
          Error(e) =>
            sx.write_string(
              "<c r=\"\{ref_str}\"\{s_attr} t=\"e\"><v>\{escape_xml(e)}</v></c>",
            )
          Formula(expr~, cached_num~, cached_str~, cached_bool~, cached_err~) => {
            let f_xml = "<f>\{escape_xml(expr)}</f>"
            match (cached_num, cached_str, cached_bool, cached_err) {
              (Some(n), _, _, _) if !n.is_nan() && !n.is_inf() =>
                sx.write_string(
                  "<c r=\"\{ref_str}\"\{s_attr}>\{f_xml}<v>\{n}</v></c>",
                )
              (_, Some(s), _, _) =>
                sx.write_string(
                  "<c r=\"\{ref_str}\"\{s_attr} t=\"str\">\{f_xml}<v>\{escape_xml(s)}</v></c>",
                )
              (_, _, Some(b), _) =>
                sx.write_string(
                  "<c r=\"\{ref_str}\"\{s_attr} t=\"b\">\{f_xml}<v>\{if b { 1 } else { 0 }}</v></c>",
                )
              (_, _, _, Some(e)) =>
                sx.write_string(
                  "<c r=\"\{ref_str}\"\{s_attr} t=\"e\">\{f_xml}<v>\{escape_xml(e)}</v></c>",
                )
              _ => sx.write_string("<c r=\"\{ref_str}\"\{s_attr}>\{f_xml}</c>")
            }
          }
        }
        i += 1
      }
      sx.write_string("</row>")
    }
    sx.write_string("</sheetData>")
    if !sheet.merges.is_empty() {
      sx.write_string("<mergeCells count=\"\{sheet.merges.length()}\">")
      for m in sheet.merges {
        sx.write_string(
          "<mergeCell ref=\"\{xlsx_cell_ref(m.r1, m.c1)}:\{xlsx_cell_ref(m.r2, m.c2)}\"/>",
        )
      }
      sx.write_string("</mergeCells>")
    }
    sx.write_string("</worksheet>")
    parts["xl/worksheets/sheet\{sheet_num}.xml"] = @utf8.encode(sx.to_string())
  }
  if !sst.is_empty() {
    let sst_xml = StringBuilder()
    sst_xml.write_string(
      "<sst xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" count=\"\{sst.length()}\" uniqueCount=\"\{sst.length()}\">",
    )
    for s in sst {
      sst_xml.write_string(
        "<si><t xml:space=\"preserve\">\{escape_xml(s)}</t></si>",
      )
    }
    sst_xml.write_string("</sst>")
    parts["xl/sharedStrings.xml"] = @utf8.encode(sst_xml.to_string())
    wb_rels.write_string(
      "<Relationship Id=\"sharedStrings\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/sharedStrings\" Target=\"sharedStrings.xml\"/>",
    )
    types.write_string(
      "<Override PartName=\"/xl/sharedStrings.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sharedStrings+xml\"/>",
    )
  }
  wb_rels.write_string("</Relationships>")
  types.write_string("</Types>")
  parts["[Content_Types].xml"] = @utf8.encode(types.to_string())
  parts["_rels/.rels"] = b"<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"officeDocument\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"
  parts["xl/workbook.xml"] = @utf8.encode(
    "<workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><bookViews><workbookView activeTab=\"0\"/></bookViews><sheets>\{wb_sheets.to_string()}</sheets><calcPr fullCalcOnLoad=\"1\" forceFullCalc=\"1\" calcMode=\"auto\"/></workbook>",
  )
  parts["xl/_rels/workbook.xml.rels"] = @utf8.encode(wb_rels.to_string())
  parts["xl/styles.xml"] = @utf8.encode(styles.to_xml())
  build_zip_package(parts, budget)
}
