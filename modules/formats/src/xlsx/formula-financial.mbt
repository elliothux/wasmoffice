///|
fn financial_arity(name : String) -> (Int32, Int32)? {
  match name {
    "PMT" | "PV" | "FV" | "NPER" => Some((3, 5))
    "RATE" => Some((3, 6))
    "IPMT" | "PPMT" => Some((4, 6))
    "NPV" => Some((2, 255))
    "IRR" => Some((1, 2))
    "XIRR" => Some((2, 3))
    "XNPV" | "SLN" => Some((3, 3))
    "SYD" => Some((4, 4))
    "DB" | "DDB" => Some((4, 5))
    "EFFECT" | "NOMINAL" => Some((2, 2))
    "ACCRINT" => Some((6, 8))
    _ => None
  }
}

///|
fn financial_function(
  name : String,
  args : Array[Expression],
  context : FormulaContext,
  depth : Int32,
) -> Value raise @failure.Failure {
  let evaluate = (arg : Expression) => arg.evaluate_value(context, depth + 1)
  if name is ("NPV" | "IRR" | "XIRR" | "XNPV") {
    return cash_flow_function(name, args, evaluate, context.work)
  }
  let values : Array[Value] = []
  for arg in args {
    let value = evaluate(arg).cell()
    if value is Error(_) {
      return value
    }
    values.push(value)
  }
  if name == "ACCRINT" {
    return financial_accrual(values, context.work)
  }
  let numbers : Array[Double] = []
  for value in values {
    let value = numeric_value(value)
    guard value is Number(number) else { return value }
    numbers.push(number)
  }
  if name is ("SLN" | "SYD" | "DB" | "DDB") {
    return financial_depreciation(name, numbers, context.work)
  }
  if name is ("EFFECT" | "NOMINAL") {
    let rate = numbers[0]
    let periods = numbers[1].trunc()
    guard rate > 0 && periods >= 1 else { return Error("#NUM!") }
    return finite_result(
      if name == "EFFECT" {
        @math.expm1(periods * financial_log1p(rate / periods))
      } else {
        periods * @math.expm1(financial_log1p(rate) / periods)
      },
    )
  }
  financial_annuity(name, numbers, context.work)
}

///|
fn financial_log1p(rate : Double) -> Double {
  let shifted = 1.0 + rate
  if shifted == 1 {
    rate
  } else {
    @math.ln(shifted) * (rate / (shifted - 1))
  }
}

///|
fn annuity(
  rate : Double,
  periods : Double,
  timing : Double,
) -> (Double, Double) {
  if rate == 0 {
    (1, periods)
  } else {
    let log = periods * financial_log1p(rate)
    (@math.exp(log), @math.expm1(log) / rate * (1 + rate * timing))
  }
}

///|
fn financial_annuity(
  name : String,
  args : Array[Double],
  work : FormulaWork,
) -> Value raise @failure.Failure {
  if name == "RATE" {
    let periods = args[0]
    let payment = args[1]
    let present = args[2]
    let future = args.get(3).unwrap_or(0)
    let timing = if args.get(4).unwrap_or(0) == 0 { 0.0 } else { 1.0 }
    guard periods > 0 else { return Error("#NUM!") }
    let guess = args.get(5).unwrap_or(0.1)
    let scale = present.abs() + future.abs() + payment.abs() * periods
    return financial_root(guess, scale, work, rate => {
      let (growth, payments) = annuity(rate, periods, timing)
      present * growth + payment * payments + future
    })
  }
  let rate = args[0]
  let timing = if args
    .get(if name is ("IPMT" | "PPMT") { 5 } else { 4 })
    .unwrap_or(0) ==
    0 {
    0.0
  } else {
    1.0
  }
  guard rate > -1 else { return Error("#NUM!") }
  if name == "NPER" {
    let payment = args[1]
    let present = args[2]
    let future = args.get(3).unwrap_or(0)
    if rate == 0 {
      return if payment == 0 {
        Error("#DIV/0!")
      } else {
        finite_result(-(present + future) / payment)
      }
    }
    let accumulated_payment = payment * (1 + rate * timing) / rate
    let denominator = present + accumulated_payment
    if denominator == 0 {
      return Error("#DIV/0!")
    }
    let ratio = (accumulated_payment - future) / denominator
    guard ratio > 0 else { return Error("#NUM!") }
    return finite_result(@math.ln(ratio) / financial_log1p(rate))
  }
  if name == "IPMT" || name == "PPMT" {
    let period = args[1]
    let periods = args[2]
    let present = args[3]
    let future = args.get(4).unwrap_or(0)
    guard period >= 1 && period <= periods else { return Error("#NUM!") }
    let (growth, payments) = annuity(rate, periods, timing)
    let payment = -(present * growth + future) / payments
    let (growth, payments) = annuity(rate, period - 1, timing)
    let balance = present * growth + payment * payments
    let interest = if timing == 0 {
      -rate * balance
    } else if period == 1 {
      0.0
    } else {
      -rate * balance / (1 + rate)
    }
    return finite_result(
      if name == "IPMT" {
        interest
      } else {
        payment - interest
      },
    )
  }
  let (growth, payments) = annuity(rate, args[1], timing)
  let first = args[2]
  let second = args.get(3).unwrap_or(0)
  match name {
    "PMT" =>
      if payments == 0 {
        Error("#DIV/0!")
      } else {
        finite_result(-(first * growth + second) / payments)
      }
    "PV" =>
      if growth == 0 {
        Error("#DIV/0!")
      } else {
        finite_result(-(first * payments + second) / growth)
      }
    _ => finite_result(-(first * payments + second * growth))
  }
}

///|
fn financial_depreciation(
  name : String,
  args : Array[Double],
  work : FormulaWork,
) -> Value raise @failure.Failure {
  let cost = args[0]
  let salvage = args[1]
  let life = args[2]
  guard life > 0 else {
    return Error(if name == "SLN" { "#DIV/0!" } else { "#NUM!" })
  }
  if name == "SLN" {
    return finite_result((cost - salvage) / life)
  }
  let period = args[3]
  guard period > 0 && period <= (if name == "DB" { life + 1 } else { life }) else {
    return Error("#NUM!")
  }
  if name == "SYD" {
    return finite_result(
      (cost - salvage) * (life - period + 1) * 2 / (life * (life + 1)),
    )
  }
  guard cost >= 0 && salvage >= 0 else { return Error("#NUM!") }
  if cost == 0 || cost <= salvage {
    return Number(0)
  }
  let factor = args.get(4).unwrap_or(if name == "DB" { 12 } else { 2 })
  if name == "DDB" {
    guard factor > 0 else { return Error("#NUM!") }
    let rate = (factor / life).min(1)
    let book = cost * @math.pow(1 - rate, (period - 1).max(0))
    return finite_result((book * rate).min(book - salvage).max(0))
  }
  let months = factor.trunc()
  guard months >= 1 && months <= 12 else { return Error("#NUM!") }
  let rate = ((1.0 - @math.pow(salvage / cost, 1 / life)) * 1000).round() / 1000
  let first = cost * rate * months / 12
  let period = period.trunc()
  if period <= 1 {
    return finite_result(first)
  }
  work.spend()
  let book = (cost - first) * @math.pow(1 - rate, period - 2)
  let step = if period > life { (12.0 - months) / 12 } else { 1.0 }
  finite_result(book * rate * step)
}
