///|
pub const PivotSourceColumns : Int32 = 64

///|
pub const PivotSourceCells : Int32 = 65536

///|
pub const PivotFieldsPerRole : Int32 = 8

///|
pub const PivotSubtotalFields : Int32 = 14

///|
pub const PivotGroupUnits : Int32 = 16

///|
pub const PivotDateUnits : Int32 = 4

///|
pub const PivotMembers : Int32 = 4096

///|
pub const PivotFilterUnits : Int32 = 1048576

///|
pub const PivotValueNameUnits : Int32 = 255

///|
pub(all) struct PivotValue {
  field : Int32
  aggregate : String
  baseItem : PivotBaseItem?
  baseField : Int32?
  showDataAs : String
  name : String
}

///|
pub impl ToJson for PivotValue with fn to_json(self) {
  {
    "field": self.field,
    "aggregate": self.aggregate,
    "baseItem": self.baseItem
    .map(value => value.to_json())
    .unwrap_or(Json::null()),
    "baseField": self.baseField
    .map(field => Json(field))
    .unwrap_or(Json::null()),
    "showDataAs": self.showDataAs,
    "name": self.name,
  }
}

///|
pub extend PivotValue with ToJson::{to_json}

///|
#derive(ToJson)
pub(all) struct PivotSettings {
  sourceSheet : String
  source : String
  rows : Array[Int32]
  columns : Array[Int32]
  filters : Array[PivotFilter]
  subtotals : Array[Int32]
  numberGroups : Array[PivotNumberGroup]
  dateGroups : Array[PivotDateGroup]
  values : Array[PivotValue]
}

///|
pub extend PivotSettings with ToJson::{to_json}

///|
priv struct PivotCache {
  source_table : String?
  source_filters : Array[(Int32, Map[Int32, Bool])]
  headers : Array[String]
  items : Array[Array[Value]]
  styles : Array[Array[Int32]]
  records : Array[Array[Int32]]
  groups : Map[Int32, PivotGroupItems]
  date1904 : Bool
  source_width : Int32
  axes : Map[Int32, Array[Int32]]
  native_dates : Array[Int32]
  native_formats : Map[Int32, Int32]
  calculated : Array[PivotCalculatedField]
}

///|
let pivot_aggregates : ReadOnlyArray[String] = [
  "sum", "count", "countNums", "average", "min", "max", "product", "stdDev", "stdDevp",
  "var", "varp",
]

///|
fn PivotSettings::validate(
  self : PivotSettings,
  source~ : Range? = None,
) -> Range raise @failure.Failure {
  let source = source.unwrap_or_else(() => Range::parse(self.source))
  let width = source.right - source.left + 1
  guard source.bottom > source.top &&
    width <= PivotSourceColumns &&
    (source.bottom - source.top).to_int64() * width.to_int64() <=
    PivotSourceCells.to_int64() &&
    self.rows.length() > 0 &&
    self.rows.length() <= PivotFieldsPerRole &&
    self.columns.length() <= PivotFieldsPerRole &&
    self.filters.length() <= PivotFieldsPerRole &&
    self.numberGroups.length() +
    self.dateGroups.fold(init=0, (sum, group) => sum + group.units.length()) <=
    PivotGroupUnits &&
    self.values.length() > 0 &&
    self.values.length() <= PivotFieldsPerRole else {
    @failure.reject(
      "limit-exceeded", "Pivot source or field count exceeds budget",
    )
  }
  let seen : Map[Int32, Bool] = Map([])
  for field in self.rows + self.columns {
    guard field >= 0 && field < width && !seen.contains(field) else {
      @failure.reject(
        "invalid-operation", "Invalid or duplicate pivot axis field",
      )
    }
    seen[field] = true
  }
  let captions : Map[String, Bool] = Map([])
  let subtotal_fields = self.rows[:self.rows.length() - 1].to_owned() +
    self.columns[:(self.columns.length() - 1).max(0)].to_owned() +
    self.dateGroups
    .filter(group => group.units.length() > 1)
    .map(group => group.field)
  let selected : Map[Int32, Bool] = Map([])
  for field in self.subtotals {
    guard subtotal_fields.contains(field) && !selected.contains(field) else {
      @failure.reject(
        "invalid-operation", "Pivot subtotals require unique outer axis fields",
      )
    }
    selected[field] = true
  }
  let mut units = 0
  let filter_fields : Map[Int32, Bool] = Map([])
  let grouped : Map[Int32, Bool] = Map([])
  for group in self.numberGroups {
    guard (self.rows + self.columns).contains(group.field) &&
      !grouped.contains(group.field) else {
      @failure.reject(
        "invalid-operation", "Pivot numeric grouping requires unique axis fields",
      )
    }
    group.validate()
    grouped[group.field] = true
  }
  for group in self.dateGroups {
    guard (self.rows + self.columns).contains(group.field) &&
      !grouped.contains(group.field) else {
      @failure.reject(
        "invalid-operation", "Pivot calendar grouping requires unique axis fields",
      )
    }
    group.validate()
    grouped[group.field] = true
  }
  for axis in [self.rows, self.columns] {
    guard axis.length() +
      self.dateGroups.fold(init=0, (sum, group) => {
        sum +
        (if axis.contains(group.field) { group.units.length() - 1 } else { 0 })
      }) <=
      PivotFieldsPerRole else {
      @failure.reject(
        "limit-exceeded", "Expanded pivot calendar axis exceeds field budget",
      )
    }
  }
  for filter in self.filters {
    guard filter.field >= 0 &&
      filter.field < width &&
      !filter_fields.contains(filter.field) &&
      (!filter.report || !(self.rows + self.columns).contains(filter.field)) else {
      @failure.reject(
        "invalid-operation", "Invalid or duplicate pivot filter field",
      )
    }
    filter_fields[filter.field] = true
    if filter.values is Some(values) {
      guard values.length() <= PivotMembers else {
        @failure.reject(
          "limit-exceeded", "Pivot member selection exceeds budget",
        )
      }
      let seen : Map[String, Bool] = Map([])
      for value in values {
        pivot_filter_value(value)
        let key = pivot_item_key(value)
        units += key.length()
        guard units <= PivotFilterUnits && !seen.contains(key) else {
          @failure.reject(
            "invalid-operation", "Duplicate or excessive pivot filter values",
          )
        }
        seen[key] = true
      }
    }
  }
  for value in self.values {
    if value.baseItem is Some(Member(item)) {
      pivot_filter_value(item)
    }
    guard value.field >= 0 &&
      value.field < PivotCacheFields &&
      pivot_aggregates.contains(value.aggregate) &&
      pivot_value_modes.contains(value.showDataAs) &&
      (if pivot_base_mode(value.showDataAs) {
        value.baseField
        .map(field => (self.rows + self.columns).contains(field))
        .unwrap_or(false)
      } else {
        value.baseField is None
      }) &&
      pivot_compare_mode(value.showDataAs) == (value.baseItem is Some(_)) &&
      !value.name.trim().is_empty() &&
      value.name.length() <= PivotValueNameUnits &&
      @xml.valid_text(value.name) &&
      !captions.contains(value.name.to_lower()) else {
      @failure.reject(
        "invalid-operation", "Invalid pivot value field or caption",
      )
    }
    captions[value.name.to_lower()] = true
  }
  source
}

///|
fn pivot_item_key(value : Value) -> String {
  (match value {
    Text(text) => Text(text.to_lower())
    Number(number) if number == 0 => Number(0)
    value => value
  })
  .to_json()
  .stringify()
}

///|
fn Session::pivot_cache(
  self : Session,
  settings : PivotSettings,
  peers~ : Array[PivotSettings] = [],
  calculated~ : Array[PivotCalculatedField] = [],
  discrete~ : Array[PivotDiscreteGroup] = [],
) -> PivotCache raise @failure.Failure {
  let (range, source_table) = self.pivot_source(settings)
  let index = self.sheet_index(settings.sourceSheet)
  let sheet = self.sheets[index]
  guard self.read_only.is_empty() && !sheet.merges.any(r => r.intersects(range)) else {
    @failure.reject(
      "protected-content", "Pivot source contains protected calculation or merged cells",
    )
  }
  let calculation = self.calculation.unwrap()
  let headers = self.pivot_source_headers(settings)
  let items : Array[Array[Value]] = headers.map(_ => [])
  let styles : Array[Array[Int32]] = headers.map(_ => [])
  let maps : Array[Map[String, Int32]] = headers.map(_ => Map([]))
  let records : Array[Array[Int32]] = []
  let mut units = 0
  for row in (range.top + 1)..<=range.bottom {
    let record : Array[Int32] = []
    for column in range.left..<=range.right {
      let offset = column - range.left
      let address : Address = { row, column, }
      let cell = sheet.cells.get(address.name())
      guard cell
        .map(cell => {
          cell.calculation_supported &&
          (
            cell.formula is None ||
            calculation.expressions.contains((index, cell.address))
          )
        })
        .unwrap_or(true) else {
        @failure.reject(
          "protected-content", "Pivot source requires current supported formula values",
        )
      }
      let value = match
        calculation.values
        .get((index, address))
        .unwrap_or(cell.map(cell => cell.value).unwrap_or(Blank)) {
        Text("") => Blank
        value => value
      }
      let identity = pivot_item_key(value)
      let item = match maps[offset].get(identity) {
        Some(item) => item
        None => {
          units += identity.length()
          guard units <= 1048576 else {
            @failure.reject(
              "limit-exceeded", "Pivot shared item text exceeds budget",
            )
          }
          let item = items[offset].length()
          items[offset].push(value)
          styles[offset].push(sheet.style_at({ row, column, }))
          maps[offset][identity] = item
          item
        }
      }
      record.push(item)
    }
    records.push(record)
  }
  let empty = fn(record : Array[Int32]) {
    record
    .mapi((index, item) => items[index][item] == Blank)
    .all(value => value)
  }
  while records.length() > 1 &&
        empty(records[records.length() - 1]) &&
        empty(records[records.length() - 2]) {
    ignore(records.pop())
  }
  guard !settings.values.any(value => {
    headers.any(header => header.to_lower() == value.name.to_lower())
  }) else {
    @failure.reject(
      "invalid-operation", "Pivot value captions must differ from source field names",
    )
  }
  let grouped_filter = (field : Int32) => {
    settings.numberGroups.any(group => group.field == field) ||
    settings.dateGroups.any(group => group.field == field)
  }
  let retained : Array[PivotFilter] = []
  for context in [settings] + peers {
    retained.append(
      context.filters.filter(filter => !grouped_filter(filter.field)),
    )
    retained.append(
      context.values
      .filter(value => {
        value.baseItem is Some(Member(_)) &&
        !settings.numberGroups.any(group => Some(group.field) == value.baseField) &&
        !settings.dateGroups.any(group => Some(group.field) == value.baseField)
      })
      .map(value => {
        guard value.baseItem is Some(Member(item)) else {
          abort("Validated base member")
        }
        PivotFilter::{
          field: value.baseField.unwrap(),
          report: false,
          values: Some([item]),
        }
      }),
    )
  }
  for filter in retained {
    if filter.values is Some(values) {
      for value in values {
        let key = pivot_item_key(value)
        if !maps[filter.field].contains(key) {
          units += key.length()
          guard units <= 1048576 else {
            @failure.reject(
              "limit-exceeded", "Pivot shared item text exceeds budget",
            )
          }
          maps[filter.field][key] = items[filter.field].length()
          items[filter.field].push(value)
          styles[filter.field].push(0)
        }
      }
    }
    guard items[filter.field].length() <= 4096 else {
      @failure.reject("limit-exceeded", "Pivot report items exceed budget")
    }
  }
  let groups : Map[Int32, PivotGroupItems] = Map([])
  for group in settings.numberGroups {
    let data = group.build(items[group.field])
    units += data.items.fold(init=0, (sum, value) => {
      sum + value.display().length()
    })
    guard units <= 1048576 else {
      @failure.reject(
        "limit-exceeded", "Pivot shared and grouped item text exceeds budget",
      )
    }
    groups[group.field] = data
  }
  let axes : Map[Int32, Array[Int32]] = Map([])
  let date_groups = settings.dateGroups.copy()
  date_groups.sort_by((a, b) => a.field.compare(b.field))
  let source_width = headers.length()
  let field_names = headers.copy() + settings.values.map(value => value.name)
  for group in date_groups {
    for value in items[group.field] {
      if value is Number(value) {
        units += pivot_date_text(value, self.date1904).length()
      }
      guard units <= 1048576 else {
        @failure.reject(
          "limit-exceeded", "Pivot native date item text exceeds budget",
        )
      }
    }
    let fields : Array[Int32] = [group.field]
    for offset in 0..<group.units.length() {
      let unit = group.units[group.units.length() - 1 - offset]
      let data = group.build(items[group.field], self.date1904, unit~)
      units += data.items.fold(init=0, (sum, value) => {
        sum + value.display().length()
      })
      guard units <= 1048576 else {
        @failure.reject(
          "limit-exceeded", "Pivot shared and calendar item text exceeds budget",
        )
      }
      if offset == 0 {
        groups[group.field] = data
      } else {
        let field = headers.length()
        headers.push(pivot_date_field_name(unit, field_names))
        items.push([])
        styles.push([])
        groups[field] = data
        fields.insert(0, field)
      }
    }
    axes[group.field] = fields
  }
  guard ([settings] + peers).all(context => {
    context.values.all(value => {
      !headers.any(field => field.to_lower() == value.name.to_lower())
    })
  }) else {
    @failure.reject(
      "invalid-operation", "Pivot value captions must differ from native source field names",
    )
  }
  let cache = PivotCache::{
    source_table,
    source_filters: [],
    headers,
    items,
    styles,
    records,
    groups,
    date1904: self.date1904,
    source_width,
    native_dates: [],
    native_formats: Map([]),
    axes,
    calculated: [],
  }
  let cache = cache.install_derived(calculated, discrete)
  for context in [settings] + peers {
    for value in context.values {
      if value.baseItem is Some(Member(item)) {
        ignore(cache.base_item_index(value.baseField.unwrap(), item))
      }
    }
    for filter in context.filters {
      if grouped_filter(filter.field) && filter.values is Some(values) {
        let items = Map::from_array(
          cache
          .axis_items(filter.field)
          .map(value => (pivot_item_key(value), true)),
        )
        guard values.all(value => items.contains(pivot_item_key(value))) else {
          @failure.reject(
            "protected-content", "Selected pivot filter member is unavailable in the current grouping",
          )
        }
      }
    }
  }
  cache
}

///|
priv struct PivotStatistic {
  mut count : Int32
  mut numbers : Int32
  mut sum : Double
  mut product : Double
  mut mean : Double
  mut squared : Double
  mut minimum : Double
  mut maximum : Double
  mut error : String?
}

///|
fn PivotStatistic::new() -> PivotStatistic {
  {
    count: 0,
    numbers: 0,
    sum: 0,
    product: 1,
    mean: 0,
    squared: 0,
    minimum: 0,
    maximum: 0,
    error: None,
  }
}

///|
fn PivotStatistic::add(self : PivotStatistic, value : Value) -> Unit {
  match value {
    Blank => ()
    Number(number) => {
      self.count += 1
      self.numbers += 1
      self.sum += number
      self.product *= number
      let delta = number - self.mean
      self.mean += delta / self.numbers.to_double()
      self.squared += delta * (number - self.mean)
      self.minimum = if self.numbers == 1 {
        number
      } else {
        self.minimum.min(number)
      }
      self.maximum = if self.numbers == 1 {
        number
      } else {
        self.maximum.max(number)
      }
    }
    Error(error) => {
      self.count += 1
      self.error = Some(error)
    }
    _ => self.count += 1
  }
}

///|
fn PivotStatistic::value(self : PivotStatistic, aggregate : String) -> Value {
  if self.count == 0 {
    return Blank
  }
  if aggregate == "count" {
    return Number(self.count.to_double())
  }
  if aggregate == "countNums" {
    return Number(self.numbers.to_double())
  }
  if self.error is Some(error) {
    return Error(error)
  }
  let sample = aggregate == "var" || aggregate == "stdDev"
  if (aggregate == "average" && self.numbers == 0) ||
    (
      ["var", "varp", "stdDev", "stdDevp"].contains(aggregate) &&
      self.numbers < (if sample { 2 } else { 1 })
    ) {
    return Error("#DIV/0!")
  }
  let value = match aggregate {
    "sum" => self.sum
    "average" => self.mean
    "min" => self.minimum
    "max" => self.maximum
    "product" => if self.numbers == 0 { 0 } else { self.product }
    _ => {
      let variance = self.squared.max(0) /
        (self.numbers - (if sample { 1 } else { 0 })).to_double()
      if aggregate == "stdDev" || aggregate == "stdDevp" {
        variance.sqrt()
      } else {
        variance
      }
    }
  }
  finite_result(value)
}

///|
#derive(ToJson)
priv struct PivotPreviewItem {
  value : Value
  label : String
}

///|
#derive(ToJson)
priv struct PivotPreviewColumn {
  subtotal : Bool
  members : Array[Value]
  formats : Array[String]
}

///|
#derive(ToJson)
priv struct PivotPreviewRow {
  subtotal : Bool
  members : Array[Value]
  formats : Array[String]
  values : Array[Value]
  total : Array[Value]
}

///|
#derive(ToJson)
priv struct PivotPreview {
  revision : Int32
  settings : PivotSettings
  fields : Array[String]
  rowFields : Array[Int32]
  columnFields : Array[Int32]
  recordCount : Int32
  filteredCount : Int32
  filterItems : Array[Array[PivotPreviewItem]]
  baseItems : Array[Array[PivotPreviewItem]]
  groups : Int32
  truncated : Bool
  columnMembers : Array[PivotPreviewColumn]
  columnTotals : Array[Array[Value]]
  rows : Array[PivotPreviewRow]
  total : Array[Value]
}

///|
/// Returns typed grouped values without changing cells, source or history.
pub fn Session::pivot_preview(
  self : Session,
  revision : Int32,
  settings : PivotSettings,
  part~ : String? = None,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  guard self.read_only.is_empty() else {
    @failure.reject("protected-content", self.read_only)
  }
  let layout = if part is Some(part) {
    let known = self.pivot_locations()
    guard known.iter().find_first(pivot => pivot.part == part) is Some(pivot) else {
      @failure.reject(
        "invalid-operation", "Pivot preview target is unavailable",
      )
    }
    let peers = known.filter(peer => peer.cache == pivot.cache)
    let timelines = self.affected_timeline_caches(peers)
    if timelines.is_empty() {
      let tree = Tree::new(self.part_xml(pivot.cache))
      let calculated = pivot_calculated_fields(tree)
      let source = self.pivot_source(settings).0
      let discrete = pivot_discrete_groups(
        tree,
        source.right - source.left + 1,
        self.date1904,
      )
      let cache = self.pivot_cache(settings, calculated~, discrete~)
      let axes = pivot_discrete_axes(
        Tree::new(self.part_xml(pivot.part)),
        discrete,
        cache.axes,
      )
      cache.layout(settings, axes~)
    } else {
      let (data, next, _) = self.timeline_refresh_group(
        peers,
        timelines,
        replacement=Some((part, settings)),
      )
      self
      .timeline_filtered_cache(pivot, data)
      .layout(next[peers.search_by(peer => peer.part == part).unwrap()])
    }
  } else {
    self.pivot_cache(settings).layout(settings)
  }
  let axes = layout.settings
  let preview_rows = 20
  let preview : PivotPreview = {
    revision,
    settings,
    fields: layout.cache.headers,
    rowFields: axes.rows,
    columnFields: axes.columns,
    recordCount: layout.cache.records.length(),
    filteredCount: layout.filtered_count,
    filterItems: settings.filters.map(filter => {
      layout.cache
      .axis_items(filter.field)
      .mapi((at, value) => {
        value,
        label: if value == Blank {
          "(blank)"
        } else {
          formatted(
            value,
            self.styles[layout.cache.axis_style(filter.field, at)].format,
            self.date1904,
          )
        },
      })
    }),
    baseItems: settings.values.map(value => {
      if !pivot_compare_mode(value.showDataAs) {
        return []
      }
      let field = value.baseField.unwrap()
      let items = layout.cache.axis_items(field)
      guard items.length() <= PivotMembers else {
        @failure.reject("limit-exceeded", "Pivot base items exceed budget")
      }
      items.mapi((at, item) => {
        value: item,
        label: if item == Blank {
          "(blank)"
        } else {
          formatted(
            item,
            self.styles[layout.cache.axis_style(field, at)].format,
            self.date1904,
          )
        },
      })
    }),
    groups: layout.members.length(),
    truncated: layout.members.length() > preview_rows,
    columnMembers: (if axes.columns.is_empty() { [] } else { layout.columns }).map(members => {
        subtotal: members.length() < axes.columns.length(),
        members: members.mapi((at, item) => {
          layout.cache.axis_items(axes.columns[at])[item]
        }),
        formats: members.mapi((at, item) => {
          self.styles[layout.cache.axis_style(axes.columns[at], item)].format
        }),
      },
    ),
    columnTotals: layout.column_totals,
    rows: layout.members[:layout.members.length().min(preview_rows)]
    .to_owned()
    .mapi((index, members) => {
      subtotal: members.length() < axes.rows.length(),
      members: members.mapi((at, item) => {
        layout.cache.axis_items(axes.rows[at])[item]
      }),
      formats: members.mapi((at, item) => {
        self.styles[layout.cache.axis_style(axes.rows[at], item)].format
      }),
      values: layout.values[index],
      total: layout.row_totals[index],
    }),
    total: layout.total,
  }
  let preview = ToJson::to_json(preview)
  guard preview.stringify().length() <= 1048576 else {
    @failure.reject("limit-exceeded", "Pivot preview exceeds text budget")
  }
  preview
}
