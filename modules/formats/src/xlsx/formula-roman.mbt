///|
let roman_symbols : ReadOnlyArray[(Int32, String)] = [
  (1000, "M"),
  (500, "D"),
  (100, "C"),
  (50, "L"),
  (10, "X"),
  (5, "V"),
  (1, "I"),
]

///|
fn roman_formula(values : Array[Value]) -> Value {
  let value = numeric_value(values[0])
  guard value is Number(value) else { return value }
  let mode = values.get(1).unwrap_or(Number(0))
  let mode = if mode is Boolean(boolean) {
    Number(if boolean { 0 } else { 4 })
  } else {
    numeric_value(mode)
  }
  guard mode is Number(mode) else { return mode }
  guard value >= 0 && value < 4000 && mode >= 0 && mode < 5 else {
    return Error("#VALUE!")
  }
  let mode = mode.to_int()
  let mut remaining = value.to_int()
  let result = StringBuilder()
  for i in 0..<roman_symbols.length() {
    let (upper, symbol) = roman_symbols[i]
    while remaining >= upper {
      result.write_string(symbol)
      remaining -= upper
    }
    let mut lower = if i % 2 == 0 { i + 2 } else { i + 1 }
    if lower >= roman_symbols.length() {
      continue
    }
    guard remaining >= upper - roman_symbols[lower].0 else { continue }
    let limit = if upper == 1000 {
      mode
    } else {
      mode.min(roman_symbols.length() - lower - 1)
    }
    for _ in 0..<limit {
      if lower + 1 >= roman_symbols.length() ||
        remaining < upper - roman_symbols[lower + 1].0 {
        break
      }
      lower += 1
    }
    let (subtract, prefix) = roman_symbols[lower]
    result.write_string(prefix)
    result.write_string(symbol)
    remaining -= upper - subtract
  }
  Text(result.to_string())
}

///|
fn arabic_formula(text : String) -> Value {
  let text = text.trim().to_owned().to_upper()
  guard text.length() <= 255 else { return Error("#VALUE!") }
  let negative = text.has_prefix("-")
  let source = if negative { text[1:].to_owned() } else { text }
  let mut prior = 0
  let mut total = 0
  for ch in source {
    let current = match ch {
      'I' => 1
      'V' => 5
      'X' => 10
      'L' => 50
      'C' => 100
      'D' => 500
      'M' => 1000
      _ => return Error("#VALUE!")
    }
    total += current - (if current > prior { 2 * prior } else { 0 })
    prior = current
  }
  Number((if negative { -total } else { total }).to_double())
}
