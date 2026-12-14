///|
priv enum LookupSource {
  LookupRange(FormulaRange)
  LookupArray(FormulaArray)
}

///|
fn LookupSource::shape(self : LookupSource) -> (Int32, Int32) {
  match self {
    LookupRange(range) =>
      (
        range.bounds.bottom - range.bounds.top + 1,
        range.bounds.right - range.bounds.left + 1,
      )
    LookupArray(array) => (array.rows, array.columns)
  }
}

///|
fn LookupSource::at(
  self : LookupSource,
  row : Int32,
  column : Int32,
  context : FormulaContext,
) -> Value raise @failure.Failure {
  match self {
    LookupRange(range) =>
      range.value(
        row.to_int64() * (range.bounds.right - range.bounds.left + 1).to_int64() +
        column.to_int64(),
        context.sheets,
        context.values,
        context.work,
      )
    LookupArray(array) => {
      context.work.spend()
      array.at(row, column)
    }
  }
}

///|
fn xlookup_array(
  args : Array[Expression],
  needle : Value,
  mode : Double,
  search : Double,
  context : FormulaContext,
  depth : Int32,
  hyperlink : Ref[String?]?,
) -> FormulaValue raise @failure.Failure {
  guard [-1.0, 0, 1, 2].contains(mode) &&
    [-2.0, -1, 1, 2].contains(search) &&
    !(mode == 2 && search.abs() == 2) else {
    return Scalar(Error("#VALUE!"))
  }
  let { sheets, sheet, work, .. } = context
  let sources : Array[LookupSource] = []
  for expression in [args[1], args[2]] {
    if expression.aggregate_range(sheets, sheet) is Some(range) {
      sources.push(LookupRange(range))
    } else {
      let value = expression.evaluate_value(context, depth + 1)
      if value is Scalar(Error(_)) {
        return value
      }
      sources.push(LookupArray(value.matrix()))
    }
  }
  let lookup = sources[0]
  let result = sources[1]
  let (height, width) = lookup.shape()
  let (rows, columns) = result.shape()
  let vertical = width == 1
  guard (height == 1 || vertical) &&
    (if vertical { rows == height } else { columns == width }) else {
    return Scalar(Error("#VALUE!"))
  }
  let search = search.to_int()
  let indices = if lookup is LookupRange(range) {
    range.lookup_indices(search, sheets, work)
  } else {
    None
  }
  match
    lookup_search(
      height.max(width),
      index => {
        lookup.at(
          if vertical {
            index
          } else {
            0
          },
          if vertical {
            0
          } else {
            index
          },
          context,
        )
      },
      indices,
      needle,
      mode.to_int(),
      search,
      false,
      true,
      work,
    ) {
    Failed(error) => Scalar(Error(error))
    Missing =>
      match args.get(3) {
        None | Some(Omitted | Constant(Blank)) => Scalar(Error("#N/A"))
        Some(fallback) =>
          fallback.evaluate_value(context, depth + 1, hyperlink~)
      }
    Found(index) => {
      let at = (r, c) => {
        result.at(
          if vertical {
            index
          } else {
            r
          },
          if vertical {
            c
          } else {
            index
          },
          context,
        )
      }
      let height = if vertical { 1 } else { rows }
      let width = if vertical { columns } else { 1 }
      if height == 1 && width == 1 {
        Scalar(at(0, 0))
      } else {
        FormulaArray::build(height, width, work, at)
      }
    }
  }
}
