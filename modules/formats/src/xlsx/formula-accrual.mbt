///|
fn financial_accrual(
  values : Array[Value],
  work : FormulaWork,
) -> Value raise @failure.Failure {
  let serials : Array[Int32] = []
  for value in values[:3] {
    let serial = formula_serial(value, work)
    guard serial is Number(serial) else { return serial }
    serials.push(serial.to_int())
  }
  let issue = serials[0]
  let first_interest = serials[1]
  let settlement = serials[2]
  let rate = numeric_value(values[3])
  let par = numeric_value(
    if values[4] is Blank {
      Number(1000)
    } else {
      values[4]
    },
  )
  let frequency = numeric_value(values[5])
  let basis = numeric_value(values.get(6).unwrap_or(Number(0)))
  let from_issue = logical_value(values.get(7).unwrap_or(Boolean(true)))
  guard rate is Number(rate) else { return rate }
  guard par is Number(par) else { return par }
  guard frequency is Number(frequency) else { return frequency }
  guard basis is Number(basis) else { return basis }
  guard from_issue is Boolean(from_issue) else { return from_issue }
  guard issue < settlement &&
    issue < first_interest &&
    rate > 0 &&
    par > 0 &&
    frequency >= 1 &&
    frequency < 5 &&
    [1, 2, 4].contains(frequency.to_int()) &&
    basis >= 0 &&
    basis < 5 else {
    return Error("#NUM!")
  }
  let frequency = frequency.to_int()
  let basis = basis.to_int()
  let start = if from_issue || settlement <= first_interest {
    issue
  } else {
    first_interest
  }
  let (year, month, day) = date_parts(first_interest, work.date1904)
  let end_of_month = day == formula_month_days(year, month, work.date1904)
  let interval = 12 / frequency
  let coupon_date = (period : Int32) => {
    let month_index = month + period * interval - 1
    let year = year + calendar_floor(month_index, 12)
    let month = month_index - calendar_floor(month_index, 12) * 12 + 1
    let last = formula_month_days(year, month, work.date1904)
    date_serial(
      year,
      month,
      if end_of_month {
        last
      } else {
        day.min(last)
      },
      work.date1904,
    ).to_int()
  }
  let (start_year, start_month, _) = date_parts(start, work.date1904)
  let mut period = calendar_floor(
    (start_year - year) * 12 + start_month - month,
    interval,
  )
  if coupon_date(period) > start {
    period -= 1
  }
  let mut fractions = 0.0
  while coupon_date(period) < settlement {
    work.spend()
    let previous = coupon_date(period)
    let next = coupon_date(period + 1)
    let a = start.max(previous)
    let b = settlement.min(next)
    let actual = (b - a).to_double()
    let days = if basis == 0 || basis == 4 {
      days_360(a, b, basis == 4, work.date1904).to_double()
    } else {
      actual
    }
    let denominator = match basis {
      1 => (next - previous).to_double()
      3 => 365.0 / frequency.to_double()
      _ => 360.0 / frequency.to_double()
    }
    fractions += days / denominator
    period += 1
  }
  finite_result(par * rate / frequency.to_double() * fractions)
}
