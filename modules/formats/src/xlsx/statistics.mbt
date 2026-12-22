///|
fn Session::selection_statistics(
  self : Session,
  sheet : Int32,
  range : Range,
  cells : Array[Cell],
  prior~ : Array[Range] = [],
  addresses~ : Array[Address]? = None,
  prefetched_prior~ : (Map[(Int32, Int32), Cell], Set[Int32])? = None,
  prefetched_hidden~ : Set[Int32] = Set([]),
) -> QueryStatistics raise @failure.Failure {
  let current = self.sheets[sheet]
  let mut count = 0
  let numbers : Array[Double] = []
  let mut uncomputed = ""
  let areas = [..prior, range]
  let hidden_rows : Set[Int32] = Set([])
  for r in prefetched_hidden {
    hidden_rows.insert(r)
  }
  let cells = if prior.is_empty() {
    cells.iter()
  } else if self.is_sparse_sheet(current.id) {
    let allowed : Set[(Int32, Int32)]? = addresses.map(addrs => {
      let s : Set[(Int32, Int32)] = Set([])
      for a in addrs {
        s.insert((a.row, a.column))
      }
      s
    })
    match prefetched_prior {
      Some((p_cells, p_hidden)) => {
        for r in p_hidden {
          hidden_rows.insert(r)
        }
        let seen : Map[(Int32, Int32), Cell] = Map([])
        for coord, cell in p_cells {
          if allowed.map(s => s.contains(coord)).unwrap_or(true) &&
            !seen.contains(coord) {
            guard seen.length() < 4096 else {
              @failure.reject(
                "limit-exceeded", "Statistics selection exceeds 4096 cells",
              )
            }
            seen[coord] = cell
          }
        }
        for cell in cells {
          let coord = (cell.address.row, cell.address.column)
          if allowed.map(s => s.contains(coord)).unwrap_or(true) &&
            !seen.contains(coord) {
            guard seen.length() < 4096 else {
              @failure.reject(
                "limit-exceeded", "Statistics selection exceeds 4096 cells",
              )
            }
            seen[coord] = cell
          }
        }
        seen.values()
      }
      None => {
        let (all_cells, _, area_hidden) = self.read_sparse_areas(
          sheet,
          areas,
          max_cells=4096,
        )
        for r in area_hidden {
          hidden_rows.insert(r)
        }
        match allowed {
          Some(allow_set) => {
            let filtered : Array[Cell] = []
            for coord, cell in all_cells {
              if allow_set.contains(coord) {
                filtered.push(cell)
              }
            }
            filtered.iter()
          }
          None => all_cells.values()
        }
      }
    }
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
    if hidden_rows.contains(cell.address.row) ||
      current.dimensions.rows.size(cell.address.row) == 0 {
      continue
    }
    let calculated = match
      self.calculation.bind(c => c.values.get((sheet, cell.address))) {
      Some(v) => Some(v)
      None =>
        current.sparse_cache_edits.get((cell.address.row, cell.address.column))
    }
    if cell.formula is Some(_) && calculated is None {
      uncomputed = "Selection includes an uncalculated formula: " +
        cell.address.name()
    }
    let value = calculated.unwrap_or(cell.value)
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
