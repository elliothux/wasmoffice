///|
fn Session::selection_statistics(
  self : Session,
  sheet : Int32,
  range : Range,
  cells : Array[Cell],
  prior~ : Array[Range] = [],
  addresses~ : Array[Address]? = None,
) -> QueryStatistics raise @failure.Failure {
  let current = self.sheets[sheet]
  let mut count = 0
  let numbers : Array[Double] = []
  let mut uncomputed = ""
  let areas = [..prior, range]
  let cells = if prior.is_empty() {
    cells.iter()
  } else if addresses is Some(addresses) {
    let stored : Array[Cell] = []
    for address in addresses {
      if current.cells.get(address.name()) is Some(cell) {
        stored.push(cell)
      }
    }
    stored.iter()
  } else {
    current.cells
    .values()
    .filter(cell => areas.any(area => area.contains(cell.address)))
  }
  for cell in cells {
    if current.dimensions.rows.size(cell.address.row) == 0 {
      continue
    }
    if cell.formula is Some(_) &&
      self.calculation.bind(c => c.values.get((sheet, cell.address))) is None {
      uncomputed = "Selection includes an uncalculated formula: " +
        cell.address.name()
    }
    let value = self.calculation
      .bind(calculation => calculation.values.get((sheet, cell.address)))
      .unwrap_or(cell.value)
    match value {
      Blank | Text("") => continue
      Number(value) => numbers.push(value)
      _ => ()
    }
    count += 1
  }
  let mut sum : Double? = None
  let mut average : Double? = None
  let mut minimum : Double? = None
  let mut maximum : Double? = None
  let mut reason = self.read_only
  if !numbers.is_empty() {
    let low = numbers.iter().fold(init=numbers[0], (a, b) => a.min(b))
    let high = numbers.iter().fold(init=numbers[0], (a, b) => a.max(b))
    minimum = Some(low)
    maximum = Some(high)
    let magnitude = low.abs().max(high.abs())
    let n = numbers.length().to_double()
    let scale = if (magnitude * n).is_inf() { magnitude } else { 1.0 }
    let mut total = 0.0
    let mut correction = 0.0
    for number in numbers {
      let value = number / scale
      let next = total + value
      correction += if total.abs() >= value.abs() {
        total - next + value
      } else {
        value - next + total
      }
      total = next
    }
    let total = total + correction
    let value = total * scale
    if value.is_inf() || value.is_nan() {
      reason = if reason.is_empty() {
        "Selection sum exceeds the finite numeric range"
      } else {
        reason + "; Selection sum exceeds the finite numeric range"
      }
    } else {
      sum = Some(value)
    }
    average = Some((total / n).clamp(min=low / scale, max=high / scale) * scale)
  }
  let computed = uncomputed.is_empty()
  {
    range: areas.map(area => area.name()).join(","),
    count,
    countNumbers: numbers.length(),
    sum: { value: if computed { sum } else { None }, },
    average: { value: if computed { average } else { None }, },
    min: { value: if computed { minimum } else { None }, },
    max: { value: if computed { maximum } else { None }, },
    reason: if computed {
      reason
    } else {
      uncomputed
    },
  }
}
