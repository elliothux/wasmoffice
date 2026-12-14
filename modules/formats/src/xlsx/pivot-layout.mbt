///|
priv struct PivotLayout {
  cache : PivotCache
  settings : PivotSettings
  members : Array[Array[Int32]]
  columns : Array[Array[Int32]]
  values : Array[Array[Value]]
  row_totals : Array[Array[Value]]
  column_totals : Array[Array[Value]]
  total : Array[Value]
  parents : Map[String, Array[Value]]
  filtered_count : Int32
  extra_header : Int32
  compact_rows : Bool
  first_subtotals : Set[Int32]
}

///|
fn PivotSettings::header_rows(self : PivotSettings) -> Int32 {
  if self.columns.is_empty() {
    1
  } else {
    1 + self.columns.length() + (if self.values.length() > 1 { 1 } else { 0 })
  }
}

///|
fn PivotSettings::data_width(self : PivotSettings, columns : Int32) -> Int32 {
  if self.columns.is_empty() {
    self.values.length()
  } else {
    ((columns + 1) * self.values.length()).max(
      self.columns.length() + (if self.values.length() > 1 { 1 } else { 0 }),
    )
  }
}

///|
fn pivot_member_order(
  a : Array[Int32],
  b : Array[Int32],
  ranks : Array[Array[Int32]],
  first_subtotals : Set[Int32],
  fields : Array[Int32],
) -> Int32 {
  for index in 0..<a.length().min(b.length()) {
    let order = ranks[index][a[index]].compare(ranks[index][b[index]])
    if order != 0 {
      return order
    }
  }
  let shared = a.length().min(b.length())
  if shared > 0 && first_subtotals.contains(fields[shared - 1]) {
    a.length().compare(b.length())
  } else {
    b.length().compare(a.length())
  }
}

///|
fn PivotCache::axis_members(
  self : PivotCache,
  settings : PivotSettings,
  fields : Array[Int32],
  record : Array[Int32],
) -> Array[Array[Int32]] {
  let members = fields.map(field => {
    match self.groups.get(field) {
      Some(group) => group.indices[record[group.base()]]
      None => record[field]
    }
  })
  let result = [members]
  for at in 0..<(fields.length() - 1).max(0) {
    if settings.subtotals.contains(fields[at]) {
      result.push(members[:at + 1].to_owned())
    }
  }
  result
}

///|
fn PivotCache::layout(
  self : PivotCache,
  settings : PivotSettings,
  extra_header~ : Int32 = 0,
  order~ : Map[Int32, Map[String, Int32]] = Map([]),
  axes~ : Map[Int32, Array[Int32]] = self.axes,
  compact_rows~ : Bool = false,
  first_subtotals~ : Set[Int32] = Set([]),
  native_subtotals~ : Array[Int32] = [],
) -> PivotLayout raise @failure.Failure {
  let settings = pivot_expand_settings(settings, axes)
  let settings = {
    ..settings,
    subtotals: settings.subtotals +
    native_subtotals.filter(field => {
      !settings.subtotals.contains(field) &&
      (
        settings.rows[:(settings.rows.length() - 1).max(0)].contains(field) ||
        settings.columns[:(settings.columns.length() - 1).max(0)].contains(
          field,
        )
      )
    }),
  }
  let measures = self.measures(settings)
  let rows : Map[String, (Array[Int32], Array[PivotStatistic])] = Map([])
  let columns : Map[String, (Array[Int32], Array[PivotStatistic])] = Map([])
  let cells : Map[String, Array[PivotStatistic]] = Map([])
  let parents : Map[String, Array[PivotStatistic]] = Map([])
  let directions = (
    settings.values.any(value => {
      value.showDataAs == "percentOfParentRow" ||
      (
        value.showDataAs == "percentOfRunningTotal" &&
        value.baseField
        .map(field => settings.rows.contains(field))
        .unwrap_or(false)
      )
    }),
    settings.values.any(value => {
      value.showDataAs == "percentOfParentCol" ||
      (
        value.showDataAs == "percentOfRunningTotal" &&
        value.baseField
        .map(field => settings.columns.contains(field))
        .unwrap_or(false)
      )
    }),
  )
  let total = measures.statistics()
  let selected_parent = settings.values.any(value => {
    value.showDataAs == "percentOfParent"
  })
  let filters = self.filter_indices(settings.filters)
  let mut filtered_count = 0
  let mut units = 0
  let mut work = 0
  for record in self.records {
    if !self.record_visible(record, filters) {
      continue
    }
    filtered_count += 1
    let row_members = self.axis_members(settings, settings.rows, record)
    let column_members = self.axis_members(settings, settings.columns, record)
    work += (
        row_members.length() * column_members.length() +
        row_members.length() +
        column_members.length() +
        1
      ) *
      measures.fields.length()
    guard work <= 1048576 else {
      @failure.reject("limit-exceeded", "Pivot aggregation work exceeds budget")
    }
    if directions.0 || directions.1 || selected_parent {
      work = self.add_parent_values(
        settings, measures, record, row_members, column_members, parents, directions,
        work,
      )
    }
    for
      (groups, combinations, fields) in [
        (rows, row_members, settings.rows),
        (columns, column_members, settings.columns),
      ] {
      for members in combinations {
        let key = Json(members).stringify()
        if !groups.contains(key) {
          guard groups.length() < 4096 else {
            @failure.reject("limit-exceeded", "Pivot axis exceeds group budget")
          }
          for at, item in members {
            units += self.axis_items(fields[at])[item].display().length()
          }
          guard units <= 1048576 else {
            @failure.reject("limit-exceeded", "Pivot axis text exceeds budget")
          }
          groups[key] = (members, measures.statistics())
        }
      }
    }
    guard (rows.length() +
      settings.page_rows() +
      settings.header_rows() +
      extra_header +
      1).to_int64() *
      (settings.rows.length() + settings.data_width(columns.length())).to_int64() <=
      32768 else {
      @failure.reject("limit-exceeded", "Pivot output exceeds budget")
    }
    for row in row_members {
      for column in column_members {
        let key = Json((row, column)).stringify()
        let statistics = match cells.get(key) {
          Some(value) => value
          None => {
            let value = measures.statistics()
            cells[key] = value
            value
          }
        }
        measures.add_record(self, statistics, record)
      }
    }
    for row in row_members {
      measures.add_record(self, rows[Json(row).stringify()].1, record)
    }
    for column in column_members {
      measures.add_record(self, columns[Json(column).stringify()].1, record)
    }
    measures.add_record(self, total, record)
  }
  if columns.is_empty() && settings.columns.is_empty() {
    columns["[]"] = ([], measures.statistics())
  }
  let row_groups = rows.values().to_array()
  let column_groups = columns.values().to_array()
  let ranks = (fields : Array[Int32]) => {
    fields.map(field => {
      let items = self.axis_items(field)
      match order.get(field) {
        Some(rank) =>
          items.mapi((index, value) => {
            rank.get(pivot_item_key(value)).unwrap_or(index + 4096)
          })
        None => Array::makei(items.length(), index => index)
      }
    })
  }
  let row_ranks = ranks(settings.rows)
  let column_ranks = ranks(settings.columns)
  row_groups.sort_by((a, b) => {
    pivot_member_order(a.0, b.0, row_ranks, first_subtotals, settings.rows)
  })
  column_groups.sort_by((a, b) => {
    pivot_member_order(
      a.0,
      b.0,
      column_ranks,
      first_subtotals,
      settings.columns,
    )
  })
  let values = fn(statistics : Array[PivotStatistic]) {
    measures.finish(statistics)
  }
  PivotLayout::{
    cache: self,
    settings,
    members: row_groups.map(group => group.0),
    columns: column_groups.map(group => group.0),
    values: row_groups.map(row => {
      let result : Array[Value] = []
      for column in column_groups {
        match cells.get(Json((row.0, column.0)).stringify()) {
          Some(statistics) => result.append(values(statistics))
          None => result.append(settings.values.map(_ => Blank))
        }
      }
      result
    }),
    row_totals: row_groups.map(group => values(group.1)),
    column_totals: column_groups.map(group => values(group.1)),
    total: values(total),
    parents: parents.map((_, statistics) => values(statistics)),
    filtered_count,
    extra_header,
    compact_rows,
    first_subtotals,
  }.value_modes()
}

///|
fn PivotLayout::bounds(
  self : PivotLayout,
  address : Address,
) -> Range raise @failure.Failure {
  let settings = self.settings
  let range : Range = {
    top: address.row,
    left: address.column,
    bottom: address.row +
    settings.page_rows() +
    self.header_rows() +
    self.members.length(),
    right: address.column +
    self.row_columns() +
    settings.data_width(self.columns.length()) -
    1,
  }
  ignore(Range::parse(range.name()))
  range
}

///|
fn PivotLayout::header_rows(self : PivotLayout) -> Int32 {
  self.settings.header_rows() + self.extra_header
}

///|
fn PivotLayout::row_columns(self : PivotLayout) -> Int32 {
  if self.compact_rows {
    self.settings.rows.length().min(1)
  } else {
    self.settings.rows.length()
  }
}

///|
fn PivotLayout::caption(self : PivotLayout, original : String) -> String {
  let settings = self.settings
  let names = self.cache.headers.map(name => name.to_lower()) +
    settings.values.map(value => value.name.to_lower())
  let base = if original.is_empty() { "Values" } else { original }
  let mut name = base
  let mut suffix = 2
  while names.contains(name.to_lower()) {
    name = base + suffix.to_string()
    suffix += 1
  }
  name
}

///|
fn PivotLayout::cells(
  self : PivotLayout,
  range : Range,
  cell_styles : Array[CellStyle],
  date1904 : Bool,
  data_caption~ : String = "",
) -> (Map[String, CellContent], Map[String, Int32]) raise @failure.Failure {
  let settings = self.settings
  let updates : Map[String, CellContent] = Map([])
  let styles : Map[String, Int32] = Map([])
  let header = settings.header_rows()
  let body = settings.body(range)
  let page_filters = settings.page_filters()
  let values = settings.values.length()
  let width = self.columns.length() * values
  let has_columns = !settings.columns.is_empty()
  let caption = self.caption(data_caption)
  let mut units = 0
  for row in range.top..<=range.bottom {
    for column in range.left..<=range.right {
      let offset = column - range.left
      let data = row - body.top - self.header_rows()
      let value_column = offset - self.row_columns()
      let key = Address::{ row, column, }.name()
      let mut style : Int32? = None
      let value = if row < body.top {
        let at = row - range.top
        if at < page_filters.length() {
          let filter = page_filters[at]
          if offset == 0 {
            Text(self.cache.headers[filter.field])
          } else if offset == 1 {
            if filter.values is Some([value]) {
              style = self.cache.items[filter.field]
                .search_by(item => pivot_item_key(item) == pivot_item_key(value))
                .map(index => self.cache.styles[filter.field][index])
            }
            self.cache.filter_caption(filter)
          } else {
            Blank
          }
        } else {
          Blank
        }
      } else if data < 0 {
        let level = row - body.top - self.extra_header
        if level < 0 {
          Blank
        } else if offset < self.row_columns() {
          if level == header - 1 {
            Text(self.cache.headers[settings.rows[offset]])
          } else if level == 0 && offset == 0 && values == 1 {
            Text(settings.values[0].name)
          } else {
            Blank
          }
        } else if !has_columns {
          Text(settings.values[value_column].name)
        } else if level == 0 {
          if value_column < settings.columns.length() {
            Text(self.cache.headers[settings.columns[value_column]])
          } else if values > 1 && value_column == settings.columns.length() {
            Text(caption)
          } else {
            Blank
          }
        } else if level <= settings.columns.length() && value_column < width {
          let field = settings.columns[level - 1]
          let members = self.columns[value_column / values]
          if level > members.length() {
            Blank
          } else {
            let item = members[level - 1]
            style = Some(self.cache.axis_style(field, item))
            pivot_member_value(
              self.cache.axis_items(field)[item],
              level == members.length() &&
              members.length() < settings.columns.length(),
              cell_styles[self.cache.axis_style(field, item)].format,
              date1904,
            )
          }
        } else if level == 1 && value_column == width {
          Text("Grand Total")
        } else if values > 1 &&
          level == header - 1 &&
          value_column < width + values {
          Text(settings.values[value_column % values].name)
        } else {
          Blank
        }
      } else if offset < self.row_columns() {
        if row == range.bottom {
          if offset == 0 {
            Text("Grand Total")
          } else {
            Blank
          }
        } else {
          let members = self.members[data]
          let offset = if self.compact_rows {
            members.length() - 1
          } else {
            offset
          }
          if offset >= members.length() {
            Blank
          } else {
            let field = settings.rows[offset]
            let item = members[offset]
            style = Some(self.cache.axis_style(field, item))
            pivot_member_value(
              self.cache.axis_items(field)[item],
              offset == members.length() - 1 &&
              members.length() < settings.rows.length() &&
              !(self.compact_rows && self.first_subtotals.contains(field)),
              cell_styles[self.cache.axis_style(field, item)].format,
              date1904,
            )
          }
        }
      } else if value_column < width {
        if row == range.bottom {
          self.column_totals[value_column / values][value_column % values]
        } else {
          self.values[data][value_column]
        }
      } else if has_columns && value_column < width + values {
        if row == range.bottom {
          self.total[value_column - width]
        } else {
          self.row_totals[data][value_column - width]
        }
      } else {
        Blank
      }
      units += value.display().length()
      guard units <= 1048576 else {
        @failure.reject("limit-exceeded", "Pivot output text exceeds budget")
      }
      updates[key] = { value, formula: None, keep_shared: false, }
      if style is Some(style) {
        styles[key] = style
      }
    }
  }
  (updates, styles)
}

///|
fn pivot_member_value(
  value : Value,
  subtotal : Bool,
  format : String,
  date1904 : Bool,
) -> Value {
  let value = if value == Blank { Text("(blank)") } else { value }
  if subtotal {
    Text(formatted(value, format, date1904) + " Total")
  } else {
    value
  }
}
