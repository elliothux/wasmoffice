///|
fn array_shape_arity(name : String) -> (Int32, Int32)? {
  match name {
    "TRANSPOSE" => Some((1, 1))
    "HSTACK" | "VSTACK" => Some((1, 254))
    "CHOOSECOLS" | "CHOOSEROWS" => Some((2, 254))
    "TAKE" | "DROP" | "WRAPROWS" | "WRAPCOLS" => Some((2, 3))
    "TOCOL" | "TOROW" => Some((1, 3))
    "EXPAND" => Some((2, 4))
    "MMULT" => Some((2, 2))
    _ => None
  }
}

///|
fn array_shape_function(
  name : String,
  args : Array[Expression],
  context : FormulaContext,
  depth : Int32,
) -> FormulaValue raise @failure.Failure {
  let evaluate = (arg : Expression) => arg.evaluate_value(context, depth + 1)
  let first = evaluate(args[0])
  if first is Scalar(Error(_)) && name != "HSTACK" && name != "VSTACK" {
    return first
  }
  let source = first.matrix()
  let work = context.work
  let optional = (index : Int32, fallback : Value) => {
    match args.get(index).map(evaluate) {
      None | Some(MissingArgument) => fallback
      Some(result) => result.cell()
    }
  }
  match name {
    "TRANSPOSE" =>
      FormulaArray::build(source.columns, source.rows, work, (row, column) => {
        formula_result(source.at(column, row))
      })
    "HSTACK" | "VSTACK" => {
      let matrices = [source]
      for arg in args[1:] {
        matrices.push(evaluate(arg).matrix())
      }
      array_stack(matrices, name == "HSTACK", work)
    }
    "CHOOSECOLS" | "CHOOSEROWS" => {
      let by_row = name == "CHOOSEROWS"
      let length = if by_row { source.rows } else { source.columns }
      let indices : Array[Int32] = []
      for arg in args[1:] {
        let selected = evaluate(arg).matrix()
        for cell in selected.cells {
          work.spend()
          let value = numeric_value(cell)
          guard value is Number(number) else { return Scalar(value) }
          let index = number.trunc()
          guard index != 0 && index.abs() <= length.to_double() else {
            return Scalar(Error("#VALUE!"))
          }
          indices.push(
            if index < 0 {
              length + index.to_int()
            } else {
              index.to_int() - 1
            },
          )
        }
      }
      FormulaArray::build(
        if by_row {
          indices.length()
        } else {
          source.rows
        },
        if by_row {
          source.columns
        } else {
          indices.length()
        },
        work,
        (row, column) => {
          formula_result(
            source.at(
              if by_row {
                indices[row]
              } else {
                row
              },
              if by_row {
                column
              } else {
                indices[column]
              },
            ),
          )
        },
      )
    }
    "TAKE" | "DROP" => {
      let take = name == "TAKE"
      let rows = numeric_value(
        optional(1, Number(if take { source.rows.to_double() } else { 0 })),
      )
      let cols = numeric_value(
        optional(2, Number(if take { source.columns.to_double() } else { 0 })),
      )
      guard rows is Number(rows) else { return Scalar(rows) }
      guard cols is Number(cols) else { return Scalar(cols) }
      let (top, height) = array_shape_slice(source.rows, rows, take)
      let (left, width) = array_shape_slice(source.columns, cols, take)
      FormulaArray::build(height, width, work, (row, column) => {
        formula_result(source.at(top + row, left + column))
      })
    }
    "TOCOL" | "TOROW" => {
      let ignore = numeric_value(optional(1, Number(0)))
      let column_first = logical_value(optional(2, Boolean(false)))
      guard ignore is Number(ignore) else { return Scalar(ignore) }
      guard column_first is Boolean(column_first) else {
        return Scalar(column_first)
      }
      guard ignore >= 0 && ignore < 4 else { return Scalar(Error("#VALUE!")) }
      let mask = ignore.to_int()
      let result : Array[Value] = []
      for i in 0..<source.cells.length() {
        work.spend()
        let cell = if column_first {
          source.at(i % source.rows, i / source.rows)
        } else {
          source.cells[i]
        }
        if ((mask & 1) != 0 && cell is Blank) ||
          ((mask & 2) != 0 && cell is Error(_)) {
          continue
        }
        result.push(formula_result(cell))
      }
      if result.is_empty() {
        return Scalar(Error("#CALC!"))
      }
      let count = result.length()
      if name == "TOCOL" {
        Matrix({ rows: count, columns: 1, cells: result, })
      } else {
        Matrix({ rows: 1, columns: count, cells: result, })
      }
    }
    "WRAPROWS" | "WRAPCOLS" => {
      guard source.rows == 1 || source.columns == 1 else {
        return Scalar(Error("#VALUE!"))
      }
      let value = numeric_value(optional(1, Number(0)))
      guard value is Number(value) else { return Scalar(value) }
      guard value >= 1 else { return Scalar(Error("#NUM!")) }
      let count = source.cells.length()
      let stride = value.min(count.to_double()).to_int()
      let size = (count + stride - 1) / stride
      let pad = optional(2, Error("#N/A"))
      let by_row = name == "WRAPROWS"
      FormulaArray::build(
        if by_row {
          size
        } else {
          stride
        },
        if by_row {
          stride
        } else {
          size
        },
        work,
        (r, c) => {
          let index = if by_row { r * stride + c } else { c * stride + r }
          source.cells.get(index).map(formula_result).unwrap_or(pad)
        },
      )
    }
    "EXPAND" => {
      let rows = numeric_value(optional(1, Number(source.rows.to_double())))
      let columns = numeric_value(
        optional(2, Number(source.columns.to_double())),
      )
      guard rows is Number(rows) else { return Scalar(rows) }
      guard columns is Number(columns) else { return Scalar(columns) }
      guard rows.trunc() >= source.rows.to_double() &&
        columns.trunc() >= source.columns.to_double() else {
        return Scalar(Error("#VALUE!"))
      }
      guard rows <= 1048576 && columns <= 16384 else {
        return Scalar(Error("#NUM!"))
      }
      let pad = optional(3, Error("#N/A"))
      FormulaArray::build(rows.to_int(), columns.to_int(), work, (r, c) => {
        if r < source.rows && c < source.columns {
          formula_result(source.at(r, c))
        } else {
          pad
        }
      })
    }
    "MMULT" => matrix_multiply(source, evaluate(args[1]).matrix(), work)
    _ => Scalar(Error("#VALUE!"))
  }
}

///|
fn array_shape_slice(
  size : Int32,
  count : Double,
  take : Bool,
) -> (Int32, Int32) {
  let count = count.max(-size.to_double()).min(size.to_double()).to_int()
  if take {
    (if count < 0 { size + count } else { 0 }, count.abs())
  } else {
    (count.max(0), size - count.abs())
  }
}

///|
fn array_stack(
  matrices : Array[FormulaArray],
  horizontal : Bool,
  work : FormulaWork,
) -> FormulaValue raise @failure.Failure {
  let mut rows = 0
  let mut columns = 0
  let edges : Array[Int32] = []
  for matrix in matrices {
    if horizontal {
      rows = rows.max(matrix.rows)
      columns += matrix.columns
      edges.push(columns)
    } else {
      rows += matrix.rows
      columns = columns.max(matrix.columns)
      edges.push(rows)
    }
  }
  FormulaArray::build(rows, columns, work, (row, column) => {
    let axis = if horizontal { column } else { row }
    let index = for low = 0, high = edges.length(); low < high; {
      let mid = low + (high - low) / 2
      if axis < edges[mid] {
        continue low, mid
      }
      continue mid + 1, high
    } nobreak {
      low
    }
    let origin = if index == 0 { 0 } else { edges[index - 1] }
    let matrix = matrices[index]
    let (r, c) = if horizontal {
      (row, column - origin)
    } else {
      (row - origin, column)
    }
    if r < matrix.rows && c < matrix.columns {
      formula_result(matrix.at(r, c))
    } else {
      Error("#N/A")
    }
  })
}

///|
fn matrix_multiply(
  left : FormulaArray,
  right : FormulaArray,
  work : FormulaWork,
) -> FormulaValue raise @failure.Failure {
  guard left.columns == right.rows else { return Scalar(Error("#VALUE!")) }
  for array in [left, right] {
    for cell in array.cells {
      work.spend()
      if cell is Error(_) {
        return Scalar(cell)
      }
      guard cell is Number(_) else { return Scalar(Error("#VALUE!")) }
    }
  }
  let operations = left.rows.to_int64() *
    right.columns.to_int64() *
    left.columns.to_int64()
  guard operations <= work.remaining.to_int64() else {
    @failure.reject(
      "limit-exceeded", "Matrix multiplication exceeds formula work budget",
    )
  }
  work.spend(amount=operations.to_int())
  FormulaArray::build(left.rows, right.columns, work, (row, column) => {
    let mut sum = 0.0
    for k in 0..<left.columns {
      if left.at(row, k) is Number(a) && right.at(k, column) is Number(b) {
        sum += a * b
      }
    }
    finite_result(sum)
  })
}
