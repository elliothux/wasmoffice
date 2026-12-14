///|
fn aggregate_function(
  args : Array[Expression],
  context : FormulaContext,
  depth : Int32,
) -> Value raise @failure.Failure {
  let { sheets, sheet, values, work, } = context
  let selector = numeric_value(
    args[0].evaluate_value(context, depth + 1).cell(),
  )
  let option = numeric_value(args[1].evaluate_value(context, depth + 1).cell())
  guard selector is Number(selector) else { return selector }
  guard option is Number(option) else { return option }
  let selector = selector.floor()
  let option = option.floor()
  guard selector >= 1 && selector <= 19 && option >= 0 && option <= 7 else {
    return Error("#NUM!")
  }
  let kind = selector.to_int()
  let option = option.to_int()
  let filter_errors = (option & 2) != 0
  let filter_hidden = (option & 1) != 0
  let filter_nested = option < 4
  let ranked = kind >= 14
  let end = if ranked { 3 } else { args.length() }
  guard !ranked || args.length() == 4 else { return Error("#VALUE!") }
  let items : Array[Value] = []
  for arg in args[2:end] {
    let arg = arg.resolve_names(sheets, sheet, work.origin, work)
    if arg.aggregate_range(sheets, sheet) is Some(range) {
      for offset in aggregate_offsets([range], sheets, work) {
        let address = range.address_at(offset)
        if filter_hidden &&
          sheets[range.sheet].dimensions.rows.size(address.row) == 0 {
          continue
        }
        if filter_nested &&
          sheets[range.sheet].cells
          .get(address.name())
          .bind(cell => cell.formula)
          is Some(source) {
          work.spend(amount=source.length())
          if parse_formula(source).contains_subtotal() {
            continue
          }
        }
        items.push(range.value(offset, sheets, values, work))
      }
    } else {
      items.append(arg.evaluate_value(context, depth + 1).matrix().cells)
    }
  }
  let numbers : Array[Double] = []
  let mut occupied = 0
  for item in items {
    work.spend()
    if item is Error(_) {
      if filter_errors {
        continue
      }
      if kind != 2 && kind != 3 {
        return item
      }
    }
    if item != Blank {
      occupied += 1
    }
    if item is Number(number) {
      numbers.push(number)
    }
  }
  if kind == 3 {
    return Number(occupied.to_double())
  }
  if kind <= 11 {
    return basic_statistic(kind, numbers, work)
  }
  guard !numbers.is_empty() else {
    return Error(if kind == 13 { "#N/A" } else { "#NUM!" })
  }
  let param = if ranked {
    numeric_value(args[3].evaluate_value(context, depth + 1).cell())
  } else {
    Number(0.5)
  }
  guard param is Number(param) else { return param }
  if kind == 12 || kind >= 16 {
    let name = match kind {
      17 => "QUARTILE.INC"
      18 => "PERCENTILE.EXC"
      19 => "QUARTILE.EXC"
      _ => "PERCENTILE.INC"
    }
    return percentile_result(name, numbers, param, work)
  }
  charge_statistic_sort(numbers.length(), work)
  numbers.sort()
  if kind == 13 {
    let mut best = numbers[0]
    let mut longest = 1
    let mut count = 1
    for i in 1..<numbers.length() {
      work.spend()
      count = if numbers[i] == numbers[i - 1] { count + 1 } else { 1 }
      if count > longest {
        longest = count
        best = numbers[i]
      }
    }
    return if longest > 1 { Number(best) } else { Error("#N/A") }
  }
  let index = param.trunc()
  guard index >= 1 && index <= numbers.length().to_double() else {
    return Error("#NUM!")
  }
  let index = index.to_int()
  Number(numbers[if kind == 14 { numbers.length() - index } else { index - 1 }])
}
