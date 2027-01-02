///|
/// Excel formula AST, shared-formula template, and structural reference shifting.

///|
/// 1-based cell reference with per-axis absolute (`$`) flags.
#derive(Debug, Eq)
pub struct RefCoord {
  row : Int32
  col : Int32
  abs_row : Bool
  abs_col : Bool
}

///|
/// Resolve this reference offset by `(dr, dc)`, returning `None` if out of bounds.
pub fn RefCoord::resolve(
  self : RefCoord,
  dr : Int32,
  dc : Int32,
) -> (Int32, Int32)? {
  let row = if self.abs_row { self.row } else { self.row + dr }
  let col = if self.abs_col { self.col } else { self.col + dc }
  if row < 1 || row > @store.MAX_ROW || col < 1 || col > @store.MAX_COL {
    None
  } else {
    Some((row, col))
  }
}

///|
/// Format this reference coordinate (with optional relative offset) in A1 syntax.
pub fn RefCoord::to_a1(self : RefCoord, dr : Int32, dc : Int32) -> String {
  match self.resolve(dr, dc) {
    None => "#REF!"
    Some((row, col)) => {
      let col_str = @store.col_to_letters(col) catch { _ => return "#REF!" }
      let out = StringBuilder()
      if self.abs_col {
        out.write_char('$')
      }
      out.write_string(col_str)
      if self.abs_row {
        out.write_char('$')
      }
      out.write_string(row.to_string())
      out.to_string()
    }
  }
}

///|
/// Normalized rectangular cell range.
#derive(Debug, Eq)
pub struct CellRange {
  start : @store.CellCoord
  end : @store.CellCoord
}

///|
/// Return whether `coord` falls inside `self`.
pub fn CellRange::contains(self : CellRange, coord : @store.CellCoord) -> Bool {
  coord.row >= self.start.row &&
  coord.row <= self.end.row &&
  coord.col >= self.start.col &&
  coord.col <= self.end.col
}

///|
/// Unary and postfix operators.
#derive(Debug, Eq)
pub(all) enum UnaryOp {
  Plus
  Neg
  Percent
}

///|
/// Binary operators in Excel formula syntax.
#derive(Debug, Eq)
pub(all) enum BinaryOp {
  Pow
  Mul
  Div
  Add
  Sub
  Concat
  Eq
  Ne
  Lt
  Le
  Gt
  Ge
}

///|
/// Formula expression AST node.
#derive(Debug, Eq)
pub(all) enum Expr {
  EmptyArg
  Number(Double)
  Text(String)
  Bool(Bool)
  Error(String)
  CellRef(sheet~ : String?, coord~ : RefCoord)
  RangeRef(sheet~ : String?, start~ : RefCoord, end~ : RefCoord)
  SpillRef(sheet~ : String?, anchor~ : RefCoord)
  StructuredRef(table~ : String, specifier~ : String?, column~ : String?)
  NameRef(String)
  RefUnion(Array[Expr])
  Unary(op~ : UnaryOp, expr~ : Expr)
  Binary(op~ : BinaryOp, left~ : Expr, right~ : Expr)
  Call(name~ : String, args~ : ReadOnlyArray[Expr])
}

///|
/// Compiled template AST shared across a rectangular group of formulas.
#derive(Debug, Eq)
pub struct SharedFormulaTemplate {
  raw_master : String
  ast : Expr
}

///|
/// Shared formula group sharing one compiled `SharedFormulaTemplate` with O(1)
/// per-cell exception tracking.
pub struct SharedFormulaGroup {
  master_coord : @store.CellCoord
  range : CellRange
  template : SharedFormulaTemplate
  exceptions : Map[@store.CellCoord, Bool]
}

///|
/// Format a sheet qualifier prefix for A1 rendering, quoting when required.
fn format_sheet_prefix(sheet : String?) -> String {
  match sheet {
    None => ""
    Some(name) => {
      let mut needs_quote = name.is_empty()
      for i in 0..<name.length() {
        let cu = name[i]
        let ok = (cu >= 'A' && cu <= 'Z') ||
          (cu >= 'a' && cu <= 'z') ||
          (cu >= '0' && cu <= '9') ||
          cu == '_' ||
          cu == '.'
        if !ok {
          needs_quote = true
          break
        }
      }
      if !needs_quote {
        "\{name}!"
      } else {
        let out = StringBuilder()
        out.write_char('\'')
        for i in 0..<name.length() {
          let ch = name[i].to_int().to_char().unwrap()
          if ch == '\'' {
            out.write_string("''")
          } else {
            out.write_char(ch)
          }
        }
        out.write_string("'!")
        out.to_string()
      }
    }
  }
}

///|
fn escape_formula_string(s : String) -> String {
  let out = StringBuilder()
  out.write_char('"')
  for i in 0..<s.length() {
    let ch = s[i].to_int().to_char().unwrap()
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
fn binary_op_prec(op : BinaryOp) -> Int32 {
  match op {
    Eq | Ne | Lt | Le | Gt | Ge => 1
    Concat => 2
    Add | Sub => 3
    Mul | Div => 4
    Pow => 5
  }
}

///|
fn binary_op_str(op : BinaryOp) -> String {
  match op {
    Pow => "^"
    Mul => "*"
    Div => "/"
    Add => "+"
    Sub => "-"
    Concat => "&"
    Eq => "="
    Ne => "<>"
    Lt => "<"
    Le => "<="
    Gt => ">"
    Ge => ">="
  }
}

///|
fn Expr::render_prec(
  self : Expr,
  dr : Int32,
  dc : Int32,
  parent_prec : Int32,
) -> String {
  match self {
    EmptyArg => ""
    Number(n) =>
      if n.is_finite() {
        let i = n.to_int64()
        if i.to_double() == n && n.abs() < 1.0e15 {
          i.to_string()
        } else {
          n.to_string()
        }
      } else {
        "#NUM!"
      }
    Text(s) => escape_formula_string(s)
    Bool(b) => if b { "TRUE" } else { "FALSE" }
    Error(e) => e
    CellRef(sheet~, coord~) => {
      let body = coord.to_a1(dr, dc)
      if body == "#REF!" {
        "#REF!"
      } else {
        format_sheet_prefix(sheet) + body
      }
    }
    RangeRef(sheet~, start~, end~) =>
      if start.abs_row &&
        end.abs_row &&
        start.row == 1 &&
        end.row == @store.MAX_ROW {
        let c1 = @store.col_to_letters(start.col) catch { _ => return "#REF!" }
        let c2 = @store.col_to_letters(end.col) catch { _ => return "#REF!" }
        let p1 = if start.abs_col { "$" } else { "" }
        let p2 = if end.abs_col { "$" } else { "" }
        format_sheet_prefix(sheet) + p1 + c1 + ":" + p2 + c2
      } else if start.abs_col &&
        end.abs_col &&
        start.col == 1 &&
        end.col == @store.MAX_COL {
        let p1 = if start.abs_row { "$" } else { "" }
        let p2 = if end.abs_row { "$" } else { "" }
        format_sheet_prefix(sheet) +
        p1 +
        start.row.to_string() +
        ":" +
        p2 +
        end.row.to_string()
      } else {
        let a = start.to_a1(dr, dc)
        let b = end.to_a1(dr, dc)
        if a == "#REF!" || b == "#REF!" {
          "#REF!"
        } else {
          format_sheet_prefix(sheet) + a + ":" + b
        }
      }
    SpillRef(sheet~, anchor~) => {
      let a = anchor.to_a1(dr, dc)
      if a == "#REF!" {
        "#REF!"
      } else {
        format_sheet_prefix(sheet) + a + "#"
      }
    }
    StructuredRef(table~, specifier~, column~) =>
      format_structured_ref(table, specifier, column)
    NameRef(name) => name
    RefUnion(items) => {
      let out = StringBuilder()
      out.write_char('(')
      for i in 0..<items.length() {
        if i > 0 {
          out.write_char(',')
        }
        out.write_string(items[i].render_prec(dr, dc, 0))
      }
      out.write_char(')')
      out.to_string()
    }
    Unary(op~, expr~) =>
      match op {
        Plus => "+" + expr.render_prec(dr, dc, 6)
        Neg => "-" + expr.render_prec(dr, dc, 6)
        Percent => expr.render_prec(dr, dc, 7) + "%"
      }
    Binary(op~, left~, right~) => {
      let prec = binary_op_prec(op)
      let l = left.render_prec(dr, dc, prec)
      let r = right.render_prec(dr, dc, prec + 1)
      let body = l + binary_op_str(op) + r
      if prec < parent_prec {
        "(" + body + ")"
      } else {
        body
      }
    }
    Call(name~, args~) => {
      let out = StringBuilder()
      out.write_string(name)
      out.write_char('(')
      for i in 0..<args.length() {
        if i > 0 {
          out.write_char(',')
        }
        out.write_string(args[i].render_prec(dr, dc, 0))
      }
      out.write_char(')')
      out.to_string()
    }
  }
}

///|
/// Render this AST with relative reference offset `(dr, dc)` and leading `=`.
pub fn Expr::to_formula_string(
  self : Expr,
  dr~ : Int32 = 0,
  dc~ : Int32 = 0,
) -> String {
  "=" + self.render_prec(dr, dc, 0)
}

///|
fn sheet_matches(
  ref_sheet : String?,
  formula_sheet : String,
  target_sheet : String,
) -> Bool {
  match ref_sheet {
    None => @store.eq_sheet_name(formula_sheet, target_sheet)
    Some(s) => @store.eq_sheet_name(s, target_sheet)
  }
}
