///|
fn chart_plot_bounds(
  width : Double,
  height : Double,
  horizontal : Bool,
) -> Border {
  let left = if horizontal { 70.0 } else { 44.0 }
  let top = 30.0
  { x: left, y: top, width: width - left - 12, height: height - top - 48, }
}

///|
fn chart_category_slot(
  bounds : Border,
  slots : Int32,
  horizontal : Bool,
  area : Bool,
) -> Double {
  if area && slots > 1 {
    bounds.width / (slots - 1).to_double()
  } else {
    (if horizontal { bounds.height } else { bounds.width }) / slots.to_double()
  }
}

///|
fn ChartData::each_bar_in_category(
  data : ChartData,
  bounds : Border,
  low : Double,
  high : Double,
  slot : Double,
  index : Int32,
  visit : (Int32, Border) -> Unit,
) -> Unit {
  let { x: left, y: top, width: w, height: h, } = bounds
  let horizontal = horizontal_bar_chart(data.kind)
  let stacked = stacked_chart(data.kind)
  let percent = percent_stacked_chart(data.kind)
  let bar = slot /
    ((if stacked { 1 } else { data.series.length() }).to_double() + 1.5)
  let zero = (0.0 - low) / (high - low)
  let position = if horizontal {
    data.categories.length() - 1 - index
  } else {
    index
  }
  let at = position.to_double() * slot
  let mut positive = 0.0
  let mut negative = 0.0
  for series_index, value in data.bar_values(index) {
    if value is Some(value) {
      let start = if !stacked {
        0.0
      } else if value >= 0 {
        positive
      } else {
        negative
      }
      let end = if percent {
        (start + value).clamp(min=-1, max=1)
      } else {
        start + value
      }
      if stacked {
        if value >= 0 {
          positive = end
        } else {
          negative = end
        }
      }
      let baseline = if stacked { (start - low) / (high - low) } else { zero }
      let ratio = (end - low) / (high - low)
      let offset = at +
        bar * (0.75 + (if stacked { 0.0 } else { series_index.to_double() }))
      let rect : Border = if horizontal {
        {
          x: left + w * baseline.min(ratio),
          y: top + offset,
          width: w * (ratio - baseline).abs(),
          height: bar,
        }
      } else {
        {
          x: left + offset,
          y: top + h * (1 - baseline.max(ratio)),
          width: bar,
          height: h * (ratio - baseline).abs(),
        }
      }
      if rect.width > 0 && rect.height > 0 {
        visit(series_index, rect)
      }
    }
  }
}

///|
fn chart_point_in(rect : Border, x : Double, y : Double) -> Bool {
  x >= rect.x &&
  x < rect.x + rect.width &&
  y >= rect.y &&
  y < rect.y + rect.height
}

///|
/// Hit a visible bar in chart-local points and return its source series index.
pub fn ChartData::bar_series_at(
  self : ChartData,
  width : Double,
  height : Double,
  probe : TextProbe,
  profile : Map[String, String],
  x : Double,
  y : Double,
  visible~ : ChartVisibility? = None,
) -> Int32? raise @failure.Failure {
  guard horizontal_bar_chart(self.kind) ||
    ["column", "stackedColumn", "percentStackedColumn"].contains(self.kind) else {
    return None
  }
  self.validate_chart_frame(width, height, visible)
  let (data, _, sources) = self.visible_data(visible)
  guard !data.categories.is_empty() && !data.series.is_empty() else {
    return None
  }
  data.validate()
  let plot = data.legend_layout(width, height, probe, profile).plot
  guard chart_point_in(plot, x, y) else { return None }
  let x = x - plot.x
  let y = y - plot.y
  let bounds = chart_plot_bounds(
    plot.width,
    plot.height,
    horizontal_bar_chart(data.kind),
  )
  let slot = chart_category_slot(
    bounds,
    data.categories.length(),
    horizontal_bar_chart(data.kind),
    false,
  )
  let (low, high, _) = data.axis()
  let mut hit = None
  for index in 0..<data.categories.length() {
    data.each_bar_in_category(bounds, low, high, slot, index, (series, rect) => {
      if chart_point_in(rect, x, y) {
        hit = Some(
          if sources is Some(sources) {
            sources[series].0
          } else {
            series
          },
        )
      }
    })
  }
  hit
}
