///|
fn weekday_mask(value : Value) -> Int32? {
  if value is Text(text) {
    guard text.length() == 7 else { return None }
    let mut mask = 0
    for i in 0..<7 {
      match text[i] {
        '0' => ()
        '1' => mask = mask | (1 << ((i + 1) % 7))
        _ => return None
      }
    }
    return Some(mask)
  }
  guard numeric_value(value) is Number(number) && number >= 1 && number < 18 else {
    return None
  }
  let code = number.to_int()
  if code <= 7 {
    Some((1 << ((code + 5) % 7)) | (1 << ((code + 6) % 7)))
  } else if code >= 11 {
    Some(1 << (code - 11))
  } else {
    None
  }
}

///|
fn is_weekend(day : Int32, mask : Int32, date1904 : Bool) -> Bool {
  (mask & (1 << date_weekday(day, date1904))) != 0
}

///|
fn working_days(
  start : Int32,
  end : Int32,
  weekend : Int32,
  holidays : Set[Int32],
  date1904 : Bool,
) -> Int32 {
  if start > end {
    return 0
  }
  let length = end - start + 1
  let mut result = length / 7 * (7 - weekend.popcnt())
  for day in start..<(start + length % 7) {
    if !is_weekend(day, weekend, date1904) {
      result += 1
    }
  }
  for date in holidays {
    if date >= start && date <= end {
      result -= 1
    }
  }
  result
}

///|
fn workday_serial(
  start : Int32,
  offset : Int32,
  weekend : Int32,
  holidays : Set[Int32],
  work : FormulaWork,
) -> Value raise @failure.Failure {
  if offset == 0 {
    return Number(start.to_double())
  }
  guard weekend != 127 else { return Error("#VALUE!") }
  let end = if offset < 0 {
    start
  } else {
    workbook_serial_limit(work).to_int() - 1 - start
  }
  let count = (distance : Int32) => {
    if offset < 0 {
      working_days(
        start - distance,
        start - 1,
        weekend,
        holidays,
        work.date1904,
      )
    } else {
      working_days(
        start + 1,
        start + distance,
        weekend,
        holidays,
        work.date1904,
      )
    }
  }
  let target = offset.abs()
  guard count(end) >= target else { return Error("#NUM!") }
  for lo = 0, hi = end; lo < hi; {
    work.spend(amount=7 + holidays.length())
    let middle = lo + (hi - lo) / 2
    if count(middle) < target {
      continue middle + 1, hi
    }
    continue lo, middle
  } nobreak {
    Number((if offset < 0 { start - lo } else { start + lo }).to_double())
  }
}
