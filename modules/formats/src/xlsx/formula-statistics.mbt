///|
fn extended_statistics_arity(name : String) -> (Int32, Int32)? {
  match name {
    "AVERAGEA" | "AVEDEV" | "MODE.MULT" => Some((1, 255))
    "AGGREGATE" => Some((3, 253))
    "RANK" | "RANK.EQ" | "RANK.AVG" => Some((2, 3))
    "PERCENTILE"
    | "PERCENTILE.INC"
    | "PERCENTILE.EXC"
    | "QUARTILE"
    | "QUARTILE.INC"
    | "QUARTILE.EXC"
    | "FREQUENCY"
    | "CORREL"
    | "COVAR"
    | "COVARIANCE.P"
    | "COVARIANCE.S"
    | "SLOPE"
    | "INTERCEPT" => Some((2, 2))
    "FORECAST" | "FORECAST.LINEAR" => Some((3, 3))
    _ => None
  }
}

///|
fn formula_statistical_items(
  expression : Expression,
  context : FormulaContext,
  depth : Int32,
) -> (Array[Value], Bool) raise @failure.Failure {
  let { sheets, sheet, values, work, } = context
  let expression = expression.resolve_names(sheets, sheet, work.origin, work)
  if expression.aggregate_range(sheets, sheet) is Some(range) {
    let items = aggregate_offsets([range], sheets, work).map(offset => {
      range.value(offset, sheets, values, work)
    })
    return (items, true)
  }
  let value = expression.evaluate_value(context, depth + 1)
  (value.matrix().cells, value is Matrix(_))
}

///|
fn extended_statistics(
  name : String,
  args : Array[Expression],
  context : FormulaContext,
  depth : Int32,
) -> FormulaValue raise @failure.Failure {
  if name == "AGGREGATE" {
    return Scalar(aggregate_function(args, context, depth))
  }
  if name
    is ("CORREL"
    | "COVAR"
    | "COVARIANCE.P"
    | "COVARIANCE.S"
    | "FORECAST"
    | "FORECAST.LINEAR"
    | "SLOPE"
    | "INTERCEPT") {
    return Scalar(paired_statistic(name, args, context, depth))
  }
  let work = context.work
  let rank = name is ("RANK" | "RANK.AVG" | "RANK.EQ")
  let mean = name == "AVERAGEA" || name == "AVEDEV"
  let frequency = name == "FREQUENCY"
  let scratch = work.names.scratch
  let previous = scratch.array_positions
  scratch.array_positions = previous || frequency
  defer {
    scratch.array_positions = previous
  }
  let first = if rank { 1 } else { 0 }
  let end = if mean || name == "MODE.MULT" { args.length() } else { first + 1 }
  let numbers : Array[Double] = []
  for arg in args[first:end] {
    let (items, indirect) = formula_statistical_items(arg, context, depth)
    for item in items {
      work.spend()
      match item {
        Error(_) => return Scalar(item)
        Number(number) => numbers.push(number)
        Boolean(value) if name == "AVERAGEA" || (!indirect && name == "AVEDEV") =>
          numbers.push(if value { 1 } else { 0 })
        Text(_) if name == "AVERAGEA" => numbers.push(0)
        Text(_) if name == "AVEDEV" && !indirect => {
          let value = numeric_value(item)
          guard value is Number(value) else { return Scalar(value) }
          numbers.push(value)
        }
        _ => ()
      }
    }
  }
  if mean {
    guard !numbers.is_empty() else { return Scalar(Error("#DIV/0!")) }
    let average = numbers.fold(init=0.0, (sum, value) => sum + value) /
      numbers.length().to_double()
    return Scalar(
      finite_result(
        if name == "AVEDEV" {
          numbers.fold(init=0.0, (sum, value) => sum + (value - average).abs()) /
          numbers.length().to_double()
        } else {
          average
        },
      ),
    )
  }
  if frequency {
    let (bins, _) = formula_statistical_items(args[1], context, depth)
    for bin in bins {
      if bin is Error(_) {
        return Scalar(bin)
      }
    }
    let bins = bins.filter_map(bin => {
      if bin is Number(value) {
        Some(value)
      } else {
        None
      }
    })
    let ordered = bins.mapi((index, value) => (value, index))
    charge_statistic_sort(ordered.length(), work)
    ordered.sort_by((a, b) => {
      if a.0 == b.0 {
        a.1 - b.1
      } else if a.0 < b.0 {
        -1
      } else {
        1
      }
    })
    let counts = Array::make(bins.length() + 1, 0)
    for value in numbers {
      let mut lo = 0
      let mut hi = ordered.length()
      while lo < hi {
        work.spend()
        let middle = lo + (hi - lo) / 2
        if value <= ordered[middle].0 {
          hi = middle
        } else {
          lo = middle + 1
        }
      }
      let index = if lo == ordered.length() { lo } else { ordered[lo].1 }
      counts[index] += 1
    }
    return FormulaArray::build(counts.length(), 1, work, (i, _) => {
      Number(counts[i].to_double())
    })
  }
  if rank {
    let needle = numeric_value(
      args[0].evaluate_value(context, depth + 1).cell(),
    )
    guard needle is Number(needle) else { return Scalar(needle) }
    let order = numeric_value(
      args
      .get(2)
      .map(arg => arg.evaluate_value(context, depth + 1).cell())
      .unwrap_or(Number(0)),
    )
    guard order is Number(order) else { return Scalar(order) }
    let mut better = 0
    let mut equal = 0
    for number in numbers {
      if number == needle {
        equal += 1
      }
      if (if order == 0 { number > needle } else { number < needle }) {
        better += 1
      }
    }
    guard equal > 0 else { return Scalar(Error("#N/A")) }
    return Scalar(
      Number(
        (better + 1).to_double() +
        (if name == "RANK.AVG" { (equal - 1).to_double() / 2 } else { 0.0 }),
      ),
    )
  }
  guard !numbers.is_empty() else {
    return Scalar(Error(if name == "MODE.MULT" { "#N/A" } else { "#NUM!" }))
  }
  if name == "MODE.MULT" {
    let counts : Map[Double, Int32] = Map([])
    let mut highest = 1
    for number in numbers {
      work.spend()
      let key = if number == 0 { 0.0 } else { number }
      let count = counts.get(key).unwrap_or(0) + 1
      counts[key] = count
      highest = highest.max(count)
    }
    guard highest > 1 else { return Scalar(Error("#N/A")) }
    let modes = [ for (value, count) in counts if count == highest => value ]
    return FormulaArray::build(modes.length(), 1, work, (r, _) => {
      Number(modes[r])
    })
  }
  let param = numeric_value(args[1].evaluate_value(context, depth + 1).cell())
  guard param is Number(param) else { return Scalar(param) }
  Scalar(percentile_result(name, numbers, param, work))
}

///|
fn charge_statistic_sort(
  count : Int32,
  work : FormulaWork,
) -> Unit raise @failure.Failure {
  for size = count; size > 1; size = (size + 1) / 2 {
    work.spend(amount=count)
  }
}

///|
fn percentile_result(
  name : String,
  numbers : Array[Double],
  param : Double,
  work : FormulaWork,
) -> Value raise @failure.Failure {
  guard !numbers.is_empty() else { return Error("#NUM!") }
  let exclusive = name.has_suffix(".EXC")
  let fraction = if name.has_prefix("QUARTILE") {
    param.trunc() / 4
  } else {
    param
  }
  let size = numbers.length()
  let position = if exclusive {
    (size + 1).to_double() * fraction - 1
  } else {
    (size - 1).to_double() * fraction
  }
  guard fraction >= 0 &&
    fraction <= 1 &&
    position >= 0 &&
    position <= (size - 1).to_double() else {
    return Error("#NUM!")
  }
  charge_statistic_sort(size, work)
  numbers.sort()
  let lower = position.floor().to_int()
  let upper = position.ceil().to_int()
  let weight = position - lower.to_double()
  finite_result((1 - weight) * numbers[lower] + weight * numbers[upper])
}

///|
fn paired_statistic(
  name : String,
  args : Array[Expression],
  context : FormulaContext,
  depth : Int32,
) -> Value raise @failure.Failure {
  let forecast = name.has_prefix("FORECAST")
  let first = if forecast { 1 } else { 0 }
  let target = if forecast {
    numeric_value(args[0].evaluate_value(context, depth + 1).cell())
  } else {
    Number(0)
  }
  guard target is Number(target) else { return target }
  let y = args[first].evaluate_value(context, depth + 1)
  let x = args[first + 1].evaluate_value(context, depth + 1)
  if y is Scalar(Error(_)) {
    return y.cell()
  }
  if x is Scalar(Error(_)) {
    return x.cell()
  }
  let y = y.matrix().cells
  let x = x.matrix().cells
  guard y.length() == x.length() else { return Error("#N/A") }
  let mut count = 0
  let mut mean_y = 0.0
  let mut mean_x = 0.0
  let mut co = 0.0
  let mut xx = 0.0
  let mut yy = 0.0
  for i in 0..<x.length() {
    context.work.spend()
    if x[i] is Error(_) {
      return x[i]
    }
    if y[i] is Error(_) {
      return y[i]
    }
    guard x[i] is Number(xi) && y[i] is Number(yi) else { continue }
    count += 1
    let yd = yi - mean_y
    let xd = xi - mean_x
    mean_y += yd / count.to_double()
    mean_x += xd / count.to_double()
    co += xd * (yi - mean_y)
    xx += xd * (xi - mean_x)
    yy += yd * (yi - mean_y)
  }
  guard count > 0 else { return Error("#DIV/0!") }
  if name is ("COVAR" | "COVARIANCE.P" | "COVARIANCE.S") {
    let denominator = if name == "COVARIANCE.S" { count - 1 } else { count }
    return if denominator == 0 {
      Error("#DIV/0!")
    } else {
      finite_result(co / denominator.to_double())
    }
  }
  guard xx > 0 && (name != "CORREL" || yy > 0) else { return Error("#DIV/0!") }
  let slope = co / xx
  finite_result(
    match name {
      "CORREL" => co / xx.sqrt() / yy.sqrt()
      "SLOPE" => slope
      _ => mean_y + slope * (target - mean_x)
    },
  )
}
