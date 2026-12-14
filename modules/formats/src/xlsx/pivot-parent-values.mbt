///|
fn PivotCache::add_parent_values(
  self : PivotCache,
  settings : PivotSettings,
  measures : PivotMeasures,
  record : Array[Int32],
  rows : Array[Array[Int32]],
  columns : Array[Array[Int32]],
  parents : Map[String, Array[PivotStatistic]],
  directions : (Bool, Bool),
  work : Int32,
) -> Int32 raise @failure.Failure {
  let keys : Map[String, Bool] = Map([])
  if directions.0 {
    for row in rows {
      for column in columns + [[]] {
        keys[Json((row[:row.length() - 1].to_owned(), column)).stringify()] = true
      }
    }
  }
  if directions.1 {
    for column in columns {
      if column.is_empty() {
        continue
      }
      for row in rows + [[]] {
        keys[Json((row, column[:column.length() - 1].to_owned())).stringify()] = true
      }
    }
  }
  let mut work = work
  for value in settings.values {
    if value.showDataAs != "percentOfParent" {
      continue
    }
    let base = value.baseField.unwrap()
    if settings.rows.search_by(field => field == base) is Some(at) {
      let prefix = rows[0][:at + 1].to_owned()
      for column in columns + [[]] {
        keys[Json((prefix, column)).stringify()] = true
      }
    } else {
      let at = settings.columns.search_by(field => field == base).unwrap()
      let prefix = columns[0][:at + 1].to_owned()
      for row in rows + [[]] {
        keys[Json((row, prefix)).stringify()] = true
      }
    }
  }
  for key in keys.keys() {
    work += measures.fields.length()
    guard work <= 1048576 else {
      @failure.reject(
        "limit-exceeded", "Pivot parent aggregation exceeds work budget",
      )
    }
    let statistics = match parents.get(key) {
      Some(statistics) => statistics
      None => {
        guard (parents.length() + 1) * measures.fields.length() <= 32768 else {
          @failure.reject(
            "limit-exceeded", "Pivot parent aggregates exceed value budget",
          )
        }
        let statistics = measures.statistics()
        parents[key] = statistics
        statistics
      }
    }
    measures.add_record(self, statistics, record)
  }
  work
}
