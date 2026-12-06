///|
#derive(ToJson)
priv struct ChartPointColor {
  series : Int32
  point : Int32
  color : String
}

///|
fn circular_palette(chart : @chart.WorksheetChart) -> Bool {
  ["pie", "doughnut"].contains(chart.data.kind)
}

///|
fn circular_point_count(chart : @chart.WorksheetChart) -> Int32 {
  chart.data.series.fold(init=0, (count, series) => {
    count.max(series.values.length())
  })
}

///|
fn chart_point_colors(chart : @chart.WorksheetChart) -> Array[ChartPointColor] {
  if chart.has_native_format() {
    return []
  }
  if circular_palette(chart) {
    return Array::makei(circular_point_count(chart), point => {
      series: 0,
      point,
      color: chart.color(point),
    })
  }
  let colors : Array[ChartPointColor] = []
  for (series, point), color in chart.point_colors {
    colors.push({ series, point, color, })
  }
  colors
}

///|
pub fn Session::set_chart_color(
  self : Session,
  revision : Int32,
  sheet : String,
  id : String,
  series : Int32,
  point : Int32?,
  color : String?,
  probe : @layout.TextProbe,
  profile : Map[String, String],
) -> Json raise @failure.Failure {
  let object = self.editable_chart(revision, sheet, id, probe, profile)
  let (part, display) = object.chart.unwrap()
  guard !display.has_native_format() else {
    @failure.reject(
      "protected-content", "Native chart source rewriting requires support",
    )
  }
  guard series >= 0 &&
    series < display.data.series.length() &&
    color.map(@chart.worksheet_color_valid).unwrap_or(true) else {
    @failure.reject("invalid-chart", "Invalid chart color or series")
  }
  // A format edit must retain the serialized caches, including manual-calculation results.
  let old = @chart.read_worksheet(part, self.part_xml(part))
  let circular = circular_palette(old)
  guard !circular || (series == 0 && point is Some(_)) else {
    @failure.reject("invalid-chart", "A circular chart color requires a slice")
  }
  let color = color.map(value => value.to_lower())
  let next = if point is Some(point) && !circular {
    guard @chart.is_bar_point_chart(old.data.kind) &&
      point >= 0 &&
      point < old.data.series[series].values.length() else {
      @failure.reject("invalid-chart", "Invalid chart data point")
    }
    if old.point_colors.get((series, point)).map(value => value.to_lower()) ==
      color {
      return self.query()
    }
    let points = old.point_colors.copy()
    match color {
      Some(value) => points[(series, point)] = value
      None => points.remove((series, point))
    }
    { ..old, point_colors: points, }
  } else {
    let count = if circular {
      circular_point_count(old)
    } else {
      old.data.series.length()
    }
    let index = point.unwrap_or(series)
    guard index >= 0 && index < count else {
      @failure.reject("invalid-chart", "Invalid chart data point")
    }
    let value = color.unwrap_or_else(() => @layout.chart_color(index))
    if old.color(index).to_lower() == value {
      return self.query()
    }
    let colors = Array::makei(count, i => old.color(i))
    colors[index] = value
    { ..old, colors, }
  }
  self.commit_chart(sheet, object, next, next.markup(), probe, profile)
}
