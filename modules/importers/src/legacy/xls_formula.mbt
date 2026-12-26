///|
priv struct ExternSheetRef {
  sup_book : Int32
  itab_first : Int32
  itab_last : Int32
}

///|
fn excel_err_text(code : Int32) -> String {
  match code {
    0x00 => "#NULL!"
    0x07 => "#DIV/0!"
    0x0F => "#VALUE!"
    0x17 => "#REF!"
    0x1D => "#NAME?"
    0x24 => "#NUM!"
    0x2A => "#N/A"
    0x2B => "#GETTING_DATA"
    _ => "#VALUE!"
  }
}

///|
fn quote_sheet_name(name : String) -> String {
  let mut needs_quote = false
  for ch in name {
    let c = ch.to_int()
    let safe = (c >= 'a'.to_int() && c <= 'z'.to_int()) ||
      (c >= 'A'.to_int() && c <= 'Z'.to_int()) ||
      (c >= '0'.to_int() && c <= '9'.to_int()) ||
      c == '_'.to_int()
    if !safe {
      needs_quote = true
      break
    }
  }
  if name.is_empty() || !needs_quote {
    if name.is_empty() {
      "''"
    } else {
      name
    }
  } else {
    let out = StringBuilder()
    out.write_char('\'')
    for ch in name {
      if ch == '\'' {
        out.write_string("''")
      } else {
        out.write_char(ch)
      }
    }
    out.write_char('\'')
    out.to_string()
  }
}

///|
fn format_3d_prefix(
  ixti : Int32,
  extern_sheets : Array[ExternSheetRef],
  sheet_names : Array[String],
) -> String? {
  if ixti < 0 || ixti >= extern_sheets.length() {
    return None
  }
  let ext = extern_sheets[ixti]
  if ext.sup_book != 0 ||
    ext.itab_first < 0 ||
    ext.itab_first >= sheet_names.length() ||
    ext.itab_last < 0 ||
    ext.itab_last >= sheet_names.length() {
    return None
  }
  if ext.itab_first == ext.itab_last {
    Some(quote_sheet_name(sheet_names[ext.itab_first]) + "!")
  } else {
    let first = sheet_names[ext.itab_first]
    let last = sheet_names[ext.itab_last]
    Some(quote_sheet_name(first + ":" + last) + "!")
  }
}

///|
fn format_cell_ref(
  row : Int32,
  col : Int32,
  row_rel : Bool,
  col_rel : Bool,
) -> String {
  let c = if col_rel {
    @common.xlsx_col_letters(col)
  } else {
    "$" + @common.xlsx_col_letters(col)
  }
  let r = if row_rel {
    (row + 1).to_string()
  } else {
    "$" + (row + 1).to_string()
  }
  c + r
}

///|
fn excel_func_name(id : Int32) -> (String, Int32)? {
  match id {
    0 => Some(("COUNT", -1))
    1 => Some(("IF", -1))
    2 => Some(("ISNA", 1))
    3 => Some(("ISERROR", 1))
    4 => Some(("SUM", -1))
    5 => Some(("AVERAGE", -1))
    6 => Some(("MIN", -1))
    7 => Some(("MAX", -1))
    8 => Some(("ROW", -1))
    9 => Some(("COLUMN", -1))
    10 => Some(("NA", 0))
    15 => Some(("SIN", 1))
    16 => Some(("COS", 1))
    17 => Some(("TAN", 1))
    19 => Some(("PI", 0))
    20 => Some(("SQRT", 1))
    21 => Some(("EXP", 1))
    22 => Some(("LN", 1))
    23 => Some(("LOG10", 1))
    24 => Some(("ABS", 1))
    25 => Some(("INT", 1))
    26 => Some(("SIGN", 1))
    27 => Some(("ROUND", 2))
    28 => Some(("LOOKUP", -1))
    29 => Some(("INDEX", -1))
    30 => Some(("REPT", 2))
    31 => Some(("MID", 3))
    32 => Some(("LEN", 1))
    33 => Some(("VALUE", 1))
    34 => Some(("TRUE", 0))
    35 => Some(("FALSE", 0))
    36 => Some(("AND", -1))
    37 => Some(("OR", -1))
    38 => Some(("NOT", 1))
    39 => Some(("MOD", 2))
    56 => Some(("PV", -1))
    57 => Some(("FV", -1))
    59 => Some(("PMT", -1))
    63 => Some(("RAND", 0))
    64 => Some(("MATCH", -1))
    65 => Some(("DATE", 3))
    66 => Some(("TIME", 3))
    67 => Some(("DAY", 1))
    68 => Some(("MONTH", 1))
    69 => Some(("YEAR", 1))
    70 => Some(("WEEKDAY", -1))
    74 => Some(("NOW", 0))
    101 => Some(("HLOOKUP", -1))
    102 => Some(("VLOOKUP", -1))
    111 => Some(("CHAR", 1))
    112 => Some(("LOWER", 1))
    113 => Some(("UPPER", 1))
    114 => Some(("PROPER", 1))
    115 => Some(("LEFT", -1))
    116 => Some(("RIGHT", -1))
    117 => Some(("EXACT", 2))
    118 => Some(("TRIM", 1))
    119 => Some(("REPLACE", 4))
    120 => Some(("SUBSTITUTE", -1))
    126 => Some(("ISERR", 1))
    127 => Some(("ISTEXT", 1))
    128 => Some(("ISNUMBER", 1))
    129 => Some(("ISBLANK", 1))
    169 => Some(("COUNTA", -1))
    183 => Some(("PRODUCT", -1))
    212 => Some(("ROUNDUP", 2))
    213 => Some(("ROUNDDOWN", 2))
    221 => Some(("TODAY", 0))
    336 => Some(("CONCATENATE", -1))
    337 => Some(("POWER", 2))
    345 => Some(("SUMIF", -1))
    346 => Some(("COUNTIF", 2))
    480 => Some(("IFERROR", 2))
    _ => None
  }
}

///|
fn escape_formula_str(s : String) -> String {
  let out = StringBuilder()
  out.write_char('"')
  for ch in s {
    if ch == '"' {
      out.write_string("\"\"")
    } else {
      out.write_char(ch)
    }
  }
  out.write_char('"')
  out.to_string()
}

///|
fn format_f64_formula(v : Double) -> String {
  if v.is_nan() {
    return "#NUM!"
  }
  if v.is_inf() {
    return "#DIV/0!"
  }
  let iv = v.to_int64()
  if iv.to_double() == v && v >= -1.0e12 && v <= 1.0e12 {
    iv.to_string()
  } else {
    v.to_string()
  }
}

///|
/// Decompiles BIFF8 (`biff12=false`) or BIFF12 (`biff12=true`) RPN formula tokens
/// into an Excel A1 formula string (without leading `=`).
fn decompile_biff_formula(
  rgce : BytesView,
  base_row : Int32,
  base_col : Int32,
  extern_sheets : Array[ExternSheetRef],
  sheet_names : Array[String],
  biff12 : Bool,
  budget : @common.ImportBudget,
) -> (String?, String?) raise @failure.Failure {
  let stack : Array[String] = []
  let len = rgce.length()
  let mut pos = 0
  let pop1 = () => stack.pop()
  let binary = (op : String) => {
    guard pop1() is Some(rhs) && pop1() is Some(lhs) else { return false }
    stack.push(lhs + op + rhs)
    true
  }
  let prefix = (op : String) => {
    guard pop1() is Some(val) else { return false }
    stack.push(op + val)
    true
  }
  let suffix = (op : String) => {
    guard pop1() is Some(val) else { return false }
    stack.push(val + op)
    true
  }
  fn read_ref_rc(p : Int32) -> (Int32, Int32, Bool, Bool, Int32)? {
    if biff12 {
      if p + 6 > len {
        return None
      }
      let r = le_i32(rgce, p)
      let c_raw = le_u16(rgce, p + 4)
      let col_rel = (c_raw & 0x4000) != 0
      let row_rel = (c_raw & 0x8000) != 0
      let c = c_raw & 0x3FFF
      Some((r, c, row_rel, col_rel, p + 6))
    } else {
      if p + 4 > len {
        return None
      }
      let r = le_u16(rgce, p)
      let c_raw = le_u16(rgce, p + 2)
      let col_rel = (c_raw & 0x4000) != 0
      let row_rel = (c_raw & 0x8000) != 0
      let c = c_raw & 0x00FF
      Some((r, c, row_rel, col_rel, p + 4))
    }
  }
  fn read_area_rc(
    p : Int32,
  ) -> (Int32, Int32, Int32, Int32, Bool, Bool, Bool, Bool, Int32)? {
    if biff12 {
      if p + 12 > len {
        return None
      }
      let r1 = le_i32(rgce, p)
      let r2 = le_i32(rgce, p + 4)
      let c1_raw = le_u16(rgce, p + 8)
      let c2_raw = le_u16(rgce, p + 10)
      Some(
        (
          r1,
          r2,
          c1_raw & 0x3FFF,
          c2_raw & 0x3FFF,
          (c1_raw & 0x8000) != 0,
          (c1_raw & 0x4000) != 0,
          (c2_raw & 0x8000) != 0,
          (c2_raw & 0x4000) != 0,
          p + 12,
        ),
      )
    } else {
      if p + 8 > len {
        return None
      }
      let r1 = le_u16(rgce, p)
      let r2 = le_u16(rgce, p + 2)
      let c1_raw = le_u16(rgce, p + 4)
      let c2_raw = le_u16(rgce, p + 6)
      Some(
        (
          r1,
          r2,
          c1_raw & 0x00FF,
          c2_raw & 0x00FF,
          (c1_raw & 0x8000) != 0,
          (c1_raw & 0x4000) != 0,
          (c2_raw & 0x8000) != 0,
          (c2_raw & 0x4000) != 0,
          p + 8,
        ),
      )
    }
  }
  while pos < len {
    budget.charge_steps(1, part="biff-formula")
    let raw_ptg = rgce[pos].to_int()
    pos += 1
    let ptg = if raw_ptg >= 0x20 {
      (raw_ptg - 0x20) % 0x20 + 0x20
    } else {
      raw_ptg
    }
    match ptg {
      0x01 => return (None, Some("shared-or-array-formula-ptgExp"))
      0x02 => return (None, Some("table-formula-ptgTbl"))
      0x03 => if !binary("+") { return (None, Some("stack-underflow")) }
      0x04 => if !binary("-") { return (None, Some("stack-underflow")) }
      0x05 => if !binary("*") { return (None, Some("stack-underflow")) }
      0x06 => if !binary("/") { return (None, Some("stack-underflow")) }
      0x07 => if !binary("^") { return (None, Some("stack-underflow")) }
      0x08 => if !binary("&") { return (None, Some("stack-underflow")) }
      0x09 => if !binary("<") { return (None, Some("stack-underflow")) }
      0x0A => if !binary("<=") { return (None, Some("stack-underflow")) }
      0x0B => if !binary("=") { return (None, Some("stack-underflow")) }
      0x0C => if !binary(">=") { return (None, Some("stack-underflow")) }
      0x0D => if !binary(">") { return (None, Some("stack-underflow")) }
      0x0E => if !binary("<>") { return (None, Some("stack-underflow")) }
      0x0F => if !binary(" ") { return (None, Some("stack-underflow")) }
      0x10 => if !binary(",") { return (None, Some("stack-underflow")) }
      0x11 => if !binary(":") { return (None, Some("stack-underflow")) }
      0x12 => if !prefix("+") { return (None, Some("stack-underflow")) }
      0x13 => if !prefix("-") { return (None, Some("stack-underflow")) }
      0x14 => if !suffix("%") { return (None, Some("stack-underflow")) }
      0x15 => {
        guard pop1() is Some(val) else {
          return (None, Some("stack-underflow"))
        }
        stack.push("(" + val + ")")
      }
      0x16 => stack.push("")
      0x17 =>
        if biff12 {
          guard pos + 2 <= len else { return (None, Some("truncated-ptgStr")) }
          let cch = le_u16(rgce, pos)
          pos += 2
          guard pos + cch * 2 <= len else {
            return (None, Some("truncated-ptgStr"))
          }
          let s = decode_utf16le(
            rgce[pos:pos + cch * 2],
            budget,
            "biff-formula",
          )
          pos += cch * 2
          stack.push(escape_formula_str(s))
        } else {
          guard pos + 2 <= len else { return (None, Some("truncated-ptgStr")) }
          let cch = rgce[pos].to_int()
          let high = (rgce[pos + 1].to_int() & 0x01) != 0
          pos += 2
          let byte_len = if high { cch * 2 } else { cch }
          guard pos + byte_len <= len else {
            return (None, Some("truncated-ptgStr"))
          }
          let s = if high {
            decode_utf16le(rgce[pos:pos + byte_len], budget, "biff-formula")
          } else {
            decode_cp1252(rgce[pos:pos + byte_len])
          }
          pos += byte_len
          stack.push(escape_formula_str(s))
        }
      0x19 => {
        guard pos + 3 <= len else { return (None, Some("truncated-ptgAttr")) }
        let grbit = rgce[pos].to_int()
        let w = le_u16(rgce, pos + 1)
        pos += 3
        if (grbit & 0x04) != 0 {
          // ptgAttrChoose carries jump table of (w + 1) uint16 entries
          pos += (w + 1) * 2
          guard pos <= len else { return (None, Some("truncated-ptgAttr")) }
        } else if (grbit & 0x10) != 0 {
          // ptgAttrSum wraps a single operand as SUM(...)
          guard pop1() is Some(arg) else {
            return (None, Some("stack-underflow"))
          }
          stack.push("SUM(" + arg + ")")
        }
      }
      0x1C => {
        guard pos + 1 <= len else { return (None, Some("truncated-ptgErr")) }
        let err = excel_err_text(rgce[pos].to_int())
        pos += 1
        stack.push(err)
      }
      0x1D => {
        guard pos + 1 <= len else { return (None, Some("truncated-ptgBool")) }
        let b = rgce[pos] != b'\x00'
        pos += 1
        stack.push(if b { "TRUE" } else { "FALSE" })
      }
      0x1E => {
        guard pos + 2 <= len else { return (None, Some("truncated-ptgInt")) }
        let v = le_u16(rgce, pos)
        pos += 2
        stack.push(v.to_string())
      }
      0x1F => {
        guard pos + 8 <= len else { return (None, Some("truncated-ptgNum")) }
        let v = le_f64(rgce, pos)
        pos += 8
        stack.push(format_f64_formula(v))
      }
      0x21 => {
        guard pos + 2 <= len else { return (None, Some("truncated-ptgFunc")) }
        let fn_id = le_u16(rgce, pos)
        pos += 2
        guard excel_func_name(fn_id) is Some((name, arity)) && arity >= 0 else {
          return (None, Some("unsupported-func-id-\{fn_id}"))
        }
        let args : Array[String] = []
        for _ in 0..<arity {
          guard pop1() is Some(a) else {
            return (None, Some("stack-underflow"))
          }
          args.push(a)
        }
        args.rev_in_place()
        stack.push(name + "(" + args.join(",") + ")")
      }
      0x22 => {
        guard pos + 3 <= len else {
          return (None, Some("truncated-ptgFuncVar"))
        }
        let cargs = rgce[pos].to_int() & 0x7F
        let fn_id = le_u16(rgce, pos + 1) & 0x7FFF
        pos += 3
        guard excel_func_name(fn_id) is Some((name, _)) else {
          return (None, Some("unsupported-func-id-\{fn_id}"))
        }
        let args : Array[String] = []
        for _ in 0..<cargs {
          guard pop1() is Some(a) else {
            return (None, Some("stack-underflow"))
          }
          args.push(a)
        }
        args.rev_in_place()
        stack.push(name + "(" + args.join(",") + ")")
      }
      0x24 => {
        guard read_ref_rc(pos) is Some((r, c, r_rel, c_rel, next)) else {
          return (None, Some("truncated-ptgRef"))
        }
        pos = next
        stack.push(format_cell_ref(r, c, r_rel, c_rel))
      }
      0x25 => {
        guard read_area_rc(pos)
          is Some((r1, r2, c1, c2, r1_rel, c1_rel, r2_rel, c2_rel, next)) else {
          return (None, Some("truncated-ptgArea"))
        }
        pos = next
        stack.push(
          format_cell_ref(r1, c1, r1_rel, c1_rel) +
          ":" +
          format_cell_ref(r2, c2, r2_rel, c2_rel),
        )
      }
      0x2C => {
        guard read_ref_rc(pos) is Some((dr, dc, r_rel, c_rel, next)) else {
          return (None, Some("truncated-ptgRefN"))
        }
        pos = next
        let r = if r_rel {
          let sdr = if biff12 {
            dr
          } else if (dr & 0x8000) != 0 {
            dr - 0x10000
          } else {
            dr
          }
          base_row + sdr
        } else {
          dr
        }
        let c = if c_rel {
          let sdc = if biff12 {
            if (dc & 0x2000) != 0 {
              dc - 0x4000
            } else {
              dc
            }
          } else if (dc & 0x80) != 0 {
            dc - 0x100
          } else {
            dc
          }
          base_col + sdc
        } else {
          dc
        }
        if r < 0 || c < 0 {
          return (None, Some("invalid-rel-ref"))
        }
        stack.push(format_cell_ref(r, c, r_rel, c_rel))
      }
      0x2D => {
        guard read_area_rc(pos)
          is Some((dr1, dr2, dc1, dc2, r1_rel, c1_rel, r2_rel, c2_rel, next)) else {
          return (None, Some("truncated-ptgAreaN"))
        }
        pos = next
        let adj_r = (d : Int32, rel : Bool) => {
          if rel {
            let sd = if biff12 {
              d
            } else if (d & 0x8000) != 0 {
              d - 0x10000
            } else {
              d
            }
            base_row + sd
          } else {
            d
          }
        }
        let adj_c = (d : Int32, rel : Bool) => {
          if rel {
            let sd = if biff12 {
              if (d & 0x2000) != 0 {
                d - 0x4000
              } else {
                d
              }
            } else if (d & 0x80) != 0 {
              d - 0x100
            } else {
              d
            }
            base_col + sd
          } else {
            d
          }
        }
        let r1 = adj_r(dr1, r1_rel)
        let r2 = adj_r(dr2, r2_rel)
        let c1 = adj_c(dc1, c1_rel)
        let c2 = adj_c(dc2, c2_rel)
        if r1 < 0 || r2 < 0 || c1 < 0 || c2 < 0 {
          return (None, Some("invalid-rel-area"))
        }
        stack.push(
          format_cell_ref(r1, c1, r1_rel, c1_rel) +
          ":" +
          format_cell_ref(r2, c2, r2_rel, c2_rel),
        )
      }
      0x3A => {
        guard pos + 2 <= len else { return (None, Some("truncated-ptgRef3d")) }
        let ixti = le_u16(rgce, pos)
        pos += 2
        guard read_ref_rc(pos) is Some((r, c, r_rel, c_rel, next)) else {
          return (None, Some("truncated-ptgRef3d"))
        }
        pos = next
        guard format_3d_prefix(ixti, extern_sheets, sheet_names) is Some(pfx) else {
          return (None, Some("unresolved-externsheet-\{ixti}"))
        }
        stack.push(pfx + format_cell_ref(r, c, r_rel, c_rel))
      }
      0x3B => {
        guard pos + 2 <= len else { return (None, Some("truncated-ptgArea3d")) }
        let ixti = le_u16(rgce, pos)
        pos += 2
        guard read_area_rc(pos)
          is Some((r1, r2, c1, c2, r1_rel, c1_rel, r2_rel, c2_rel, next)) else {
          return (None, Some("truncated-ptgArea3d"))
        }
        pos = next
        guard format_3d_prefix(ixti, extern_sheets, sheet_names) is Some(pfx) else {
          return (None, Some("unresolved-externsheet-\{ixti}"))
        }
        stack.push(
          pfx +
          format_cell_ref(r1, c1, r1_rel, c1_rel) +
          ":" +
          format_cell_ref(r2, c2, r2_rel, c2_rel),
        )
      }
      0x3C => {
        guard pos + 2 <= len else {
          return (None, Some("truncated-ptgRefErr3d"))
        }
        pos += 2
        pos += if biff12 { 6 } else { 4 }
        guard pos <= len else { return (None, Some("truncated-ptgRefErr3d")) }
        stack.push("#REF!")
      }
      0x3D => {
        guard pos + 2 <= len else {
          return (None, Some("truncated-ptgAreaErr3d"))
        }
        pos += 2
        pos += if biff12 { 12 } else { 8 }
        guard pos <= len else { return (None, Some("truncated-ptgAreaErr3d")) }
        stack.push("#REF!")
      }
      _ => return (None, Some("unsupported-ptg-0x\{ptg}"))
    }
  }
  if stack.length() != 1 {
    return (None, Some("invalid-formula-stack"))
  }
  (Some(stack[0]), None)
}
