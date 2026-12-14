///|
fn cash_flow_function(
  name : String,
  args : Array[Expression],
  evaluate : (Expression) -> FormulaValue raise @failure.Failure,
  work : FormulaWork,
) -> Value raise @failure.Failure {
  let npv = name == "NPV"
  let xnpv = name == "XNPV"
  let dated = xnpv || name == "XIRR"
  let cash = if npv || xnpv { 1 } else { 0 }
  let values : Array[Double] = []
  let rates = if npv || xnpv {
    numeric_value(evaluate(args[0]).cell())
  } else {
    args
    .get(if dated { 2 } else { 1 })
    .map(arg => numeric_value(evaluate(arg).cell()))
    .unwrap_or(Number(0.1))
  }
  guard rates is Number(rate) else { return rates }
  let financial_value = (value : Value, array : Bool) => {
    if dated || !array {
      numeric_value(value)
    } else if value is (Number(_) | Error(_)) {
      value
    } else {
      Blank
    }
  }
  let end = if npv { args.length() } else { cash + 1 }
  for arg in args[cash:end] {
    let result = evaluate(arg)
    let array = result is Matrix(_) || arg is Reference(_, _, _)
    for value in result.matrix().cells {
      work.spend()
      match financial_value(value, array) {
        Number(number) => values.push(number)
        Error(_) as error => return error
        _ => ()
      }
    }
  }
  let periods : Array[Double] = []
  if dated {
    let times = evaluate(args[cash + 1]).matrix().cells
    guard times.length() == values.length() && !times.is_empty() else {
      return Error("#NUM!")
    }
    let origin = formula_serial(times[0], work)
    guard origin is Number(origin) else { return origin }
    for time in times {
      work.spend()
      let day = formula_serial(time, work)
      guard day is Number(day) else { return day }
      guard day >= origin else { return Error("#NUM!") }
      periods.push((day - origin) / 365)
    }
  }
  let discounted = (rate : Double) => {
    work.spend(amount=values.length())
    let mut net = 0.0
    for i, cash in values {
      let time = if dated {
        periods[i]
      } else if npv {
        (i + 1).to_double()
      } else {
        i.to_double()
      }
      let discount = if dated {
        @math.exp(time * financial_log1p(rate))
      } else {
        @math.pow(1 + rate, time)
      }
      net += cash / discount
    }
    net
  }
  if npv || xnpv {
    if rate <= -1 && xnpv {
      return Error("#NUM!")
    }
    if rate == -1 {
      return Error("#DIV/0!")
    }
    return finite_result(discounted(rate))
  }
  guard values.any(value => value > 0) && values.any(value => value < 0) else {
    return Error("#NUM!")
  }
  let scale = values.fold(init=0.0, (sum, value) => sum + value.abs())
  financial_root(rate, scale, work, discounted)
}

///|
fn financial_root(
  guess : Double,
  scale : Double,
  work : FormulaWork,
  evaluate : (Double) -> Double raise @failure.Failure,
) -> Value raise @failure.Failure {
  guard guess > -1 else { return Error("#NUM!") }
  let tolerance = scale.max(1) * 1.0e-10
  let mut x = guess
  let mut y = evaluate(x)
  for _ in 0..<64 {
    work.spend()
    if y.abs() <= tolerance {
      return Number(x)
    }
    let delta = (1.0 + x) * 1.0e-5
    let derivative = (evaluate(x + delta) - evaluate(x - delta)) / (2 * delta)
    if derivative == 0 || derivative.is_nan() || derivative.is_inf() {
      break
    }
    let next = x - y / derivative
    x = if next <= -1 { (x - 1) / 2 } else { next }
    if x.is_inf() || x.is_nan() {
      break
    }
    y = evaluate(x)
  }
  Error("#NUM!")
}
