///|
fn extended_date_arity(name : String) -> (Int32, Int32)? {
  match name {
    "EDATE" | "EOMONTH" => Some((2, 2))
    "DAYS360" | "YEARFRAC" => Some((2, 3))
    "DATEDIF" => Some((3, 3))
    "NETWORKDAYS" | "WORKDAY" => Some((2, 3))
    "NETWORKDAYS.INTL" | "WORKDAY.INTL" => Some((2, 4))
    "DATEVALUE" | "TIMEVALUE" => Some((1, 1))
    _ => None
  }
}

///|
fn formula_serial(
  value : Value,
  work : FormulaWork,
) -> Value raise @failure.Failure {
  let number = numeric_value(value)
  let number = if number is Error(_) && value is Text(text) {
    work.spend(amount=text.length() + 32)
    formula_date_text(text, work.date1904)
  } else {
    number
  }
  match number {
    Number(number) if number >= 0 && number < workbook_serial_limit(work) =>
      Number(number.floor())
    Number(_) => Error("#NUM!")
    value => value
  }
}

///|
fn workbook_serial_limit(work : FormulaWork) -> Double {
  if work.date1904 {
    2957004.0
  } else {
    2958466.0
  }
}

///|
fn extended_date_function(
  name : String,
  args : Array[Expression],
  context : FormulaContext,
  depth : Int32,
) -> Value raise @failure.Failure {
  let evaluate = (arg : Expression) => arg.evaluate_value(context, depth + 1)
  let optional = (index : Int32, fallback : Value) => {
    match args.get(index).map(evaluate) {
      Some(MissingArgument) | None => fallback
      Some(value) => value.cell()
    }
  }
  let work = context.work
  let left = evaluate(args[0]).cell()
  if left is Error(_) {
    return left
  }
  if name == "DATEVALUE" || name == "TIMEVALUE" {
    guard left is Text(text) else { return Error("#VALUE!") }
    let want_date = name == "DATEVALUE"
    let has_time = text.contains(":")
    let has_date = text.contains("/") || text.contains("-")
    guard (if want_date { has_date } else { has_time }) else {
      return Error("#VALUE!")
    }
    work.spend(amount=text.length() + 32)
    return match formula_date_text(text, work.date1904) {
      Number(value) =>
        Number(if want_date { value.floor() } else { value - value.floor() })
      error => error
    }
  }
  let first = formula_serial(left, work)
  guard first is Number(first) else { return first }
  let first = first.to_int()
  let right = evaluate(args[1]).cell()
  if name == "EDATE" || name == "EOMONTH" {
    let months = numeric_value(right)
    guard months is Number(months) else { return months }
    guard months.abs() < 120000 else { return Error("#NUM!") }
    let (year, month, day) = date_parts(first, work.date1904)
    let month = month + months.to_int()
    let year = year + calendar_floor(month - 1, 12)
    guard year >= 1 && year <= 9999 else { return Error("#NUM!") }
    let month = month - calendar_floor(month - 1, 12) * 12
    let last = formula_month_days(year, month, work.date1904)
    let serial = date_serial(
      year,
      month,
      if name == "EDATE" {
        day.min(last)
      } else {
        last
      },
      work.date1904,
    )
    return if serial < 0 || serial.to_double() >= workbook_serial_limit(work) {
      Error("#NUM!")
    } else {
      Number(serial.to_double())
    }
  }
  if name.has_prefix("WORKDAY") || name.has_prefix("NETWORKDAYS") {
    let count_only = name.has_prefix("NETWORKDAYS")
    let second = if count_only {
      formula_serial(right, work)
    } else {
      numeric_value(right)
    }
    guard second is Number(second) else { return second }
    guard count_only || second.abs() < workbook_serial_limit(work) else {
      return Error("#NUM!")
    }
    let intl = name.has_suffix(".INTL")
    let weekend = if intl { optional(2, Number(1)) } else { Number(1) }
    if weekend is Error(_) {
      return weekend
    }
    guard weekday_mask(weekend) is Some(weekend) else { return Error("#NUM!") }
    let index = if intl { 3 } else { 2 }
    let days_off : Set[Int32] = Set([])
    if args.get(index) is Some(arg) {
      for value in evaluate(arg).matrix().cells {
        work.spend()
        if value is Blank {
          continue
        }
        let holiday = formula_serial(value, work)
        guard holiday is Number(holiday) else { return holiday }
        if !is_weekend(holiday.to_int(), weekend, work.date1904) {
          days_off.insert(holiday.to_int())
        }
      }
    }
    if count_only {
      let second = second.to_int()
      let count = working_days(
        first.min(second),
        first.max(second),
        weekend,
        days_off,
        work.date1904,
      )
      return Number((if first > second { -count } else { count }).to_double())
    }
    return workday_serial(first, second.to_int(), weekend, days_off, work)
  }
  let second = formula_serial(right, work)
  guard second is Number(second) else { return second }
  let second = second.to_int()
  match name {
    "DAYS360" => {
      let european = logical_value(optional(2, Boolean(false)))
      guard european is Boolean(european) else { return european }
      Number(days_360(first, second, european, work.date1904).to_double())
    }
    "DATEDIF" => {
      let unit = optional(2, Text(""))
      if unit is Error(_) {
        return unit
      }
      date_difference(first, second, unit.display().to_upper(), work.date1904)
    }
    "YEARFRAC" => {
      let basis = numeric_value(optional(2, Number(0)))
      guard basis is Number(basis) else { return basis }
      guard basis >= 0 && basis < 5 else { return Error("#NUM!") }
      Number(year_fraction(first, second, basis.to_int(), work.date1904))
    }
    _ => Error("#VALUE!")
  }
}

///|
fn formula_month_days(year : Int32, month : Int32, date1904 : Bool) -> Int32 {
  if !date1904 && year == 1900 && month == 2 {
    29
  } else {
    calendar_months(year)[month - 1]
  }
}

///|
fn days_360(
  start : Int32,
  end : Int32,
  european : Bool,
  date1904 : Bool,
) -> Int32 {
  let (y1, m1, d1) = date_parts(start, date1904)
  let (y2, m2, d2) = date_parts(end, date1904)
  let start_feb = m1 == 2 && d1 == formula_month_days(y1, m1, date1904)
  let end_feb = m2 == 2 && d2 == formula_month_days(y2, m2, date1904)
  let first = if !european && start_feb { 30 } else { d1.min(30) }
  let last = if european ||
    ((d2 == 31 || (start_feb && end_feb)) && first == 30) {
    if !european && start_feb && end_feb {
      30
    } else {
      d2.min(30)
    }
  } else {
    d2
  }
  (y2 - y1) * 360 + (m2 - m1) * 30 + last - first
}

///|
fn date_difference(
  start : Int32,
  end : Int32,
  unit : String,
  date1904 : Bool,
) -> Value {
  guard start <= end else { return Error("#NUM!") }
  let (y1, m1, d1) = date_parts(start, date1904)
  let (y2, m2, d2) = date_parts(end, date1904)
  let months = (y2 - y1) * 12 + m2 - m1 - (if d2 < d1 { 1 } else { 0 })
  let elapsed = match unit {
    "D" => end - start
    "M" => months
    "Y" => months / 12
    "YM" => months % 12
    "MD" =>
      if d2 >= d1 {
        d2 - d1
      } else {
        let previous_year = if m2 == 1 { y2 - 1 } else { y2 }
        let previous_month = if m2 == 1 { 12 } else { m2 - 1 }
        formula_month_days(previous_year, previous_month, date1904) + d2 - d1
      }
    "YD" => {
      let mut anniversary = date_serial(y2, m1, d1, date1904)
      if anniversary > end.to_int64() {
        anniversary = date_serial(y2 - 1, m1, d1, date1904)
      }
      (end.to_int64() - anniversary).to_int()
    }
    _ => return Error("#NUM!")
  }
  Number(elapsed.to_double())
}

///|
fn year_fraction(
  start : Int32,
  end : Int32,
  basis : Int32,
  date1904 : Bool,
) -> Double {
  let (start, end) = (start.min(end), start.max(end))
  let days = (end - start).to_double()
  match basis {
    0 | 4 => days_360(start, end, basis == 4, date1904).to_double() / 360
    2 => days / 360
    3 => days / 365
    _ => {
      let (y1, m1, d1) = date_parts(start, date1904)
      let (y2, _, _) = date_parts(end, date1904)
      let denominator = if y1 == y2 {
        (337 + formula_month_days(y1, 2, date1904)).to_double()
      } else if end.to_int64() <= date_serial(y1 + 1, m1, d1, date1904) {
        let first = date_serial(y1, 2, 29, date1904)
        let last = date_serial(y2, 2, 29, date1904)
        if (
            formula_month_days(y1, 2, date1904) == 29 &&
            first >= start.to_int64()
          ) ||
          (formula_month_days(y2, 2, date1904) == 29 && last <= end.to_int64()) {
          366.0
        } else {
          365.0
        }
      } else {
        (date_serial(y2 + 1, 1, 1, date1904) - date_serial(y1, 1, 1, date1904)).to_double() /
        (y2 - y1 + 1).to_double()
      }
      days / denominator
    }
  }
}
