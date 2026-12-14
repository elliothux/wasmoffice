///|
priv struct CombinationScale {
  low : Double
  high : Double
  unit : Double
  reversed : Bool
}

///|
fn CombinationScale::y(
  self : CombinationScale,
  value : Double,
  box : @layout.Border,
) -> Double {
  let ratio = ((value - self.low) / (self.high - self.low)).max(-16).min(16)
  box.y + (if self.reversed { ratio } else { 1 - ratio }) * box.height
}

///|
fn CombinationScale::ticks(self : CombinationScale) -> (Double, Int32) {
  let step = self.unit.max((self.high - self.low) / 50)
  (step, ((self.high - self.low) / step).floor().to_int().min(50))
}

///|
fn CombinationAxis::label(
  self : CombinationAxis,
  value : Double,
) -> String raise @failure.Failure {
  if self.percent {
    line_tick(value * 100).to_string() + "%"
  } else {
    line_tick(value).to_string()
  }
}

///|
fn CombinationAxis::registered_style(
  self : CombinationAxis,
  profile : Map[String, String],
) -> @layout.TextStyle? {
  self.text.filter(style => {
    @layout.font_profile_identity(profile, style.font) is Some(_)
  })
}

///|
fn CombinationGroup::data(
  self : CombinationGroup,
  count : Int32,
) -> @layout.ChartData {
  {
    kind: self.kind,
    hole_size: None,
    legend: "none",
    title: "",
    label: "",
    categories: Array::make(count, ""),
    series: self.series.map(series => {
      let values = series.values.values
      {
        ..series.values,
        values: Array::makei(count, index => {
          values.get(index).bind(value => value)
        }),
      }
    }),
  }
}

///|
fn CombinationChart::scale(
  self : CombinationChart,
  id : String,
  count : Int32,
) -> CombinationScale raise @failure.Failure {
  let axis = self.axes[id]
  let (default_low, default_high, default_unit) = if self.groups is [group] &&
    !@layout.stacked_chart(group.kind) {
    line_scale(group.data(count), major_unit?=axis.unit)
  } else {
    let ranges = self.groups
      .filter(group => group.value_axis == id)
      .map(group => group.data(count).axis())
    (
      ranges.fold(init=0.0, (value, range) => value.min(range.0)),
      ranges.fold(init=0.0, (value, range) => value.max(range.1)),
      ranges.fold(init=0.0, (value, range) => value.max(range.2)),
    )
  }
  let low = axis.low.unwrap_or(default_low)
  let high = axis.high.unwrap_or(default_high)
  let unit = axis.unit.unwrap_or(default_unit)
  guard high > low && !(high - low).is_inf() && unit > 0 else {
    @failure.reject(
      "unsupported-chart", "Combination chart has an invalid axis range",
    )
  }
  { low, high, unit, reversed: axis.reversed, }
}

///|
fn combination_path(
  path : Array[@layout.PathSegment],
  color : (String, Double),
  filled : Bool,
  width : Double,
) -> @layout.PositionedPrimitive {
  Path(
    path,
    if filled {
      color.0
    } else {
      ""
    },
    if filled {
      ""
    } else {
      color.0
    },
    width,
    {
      evenOdd: false,
      fillAlpha: if filled {
        color.1
      } else {
        1
      },
      strokeAlpha: if filled {
        1
      } else {
        color.1
      },
      dash: [],
      cap: 0,
      join: 0,
      miter: 8,
    },
  )
}

///|
fn CombinationGroup::paint(
  self : CombinationGroup,
  count : Int32,
  box : @layout.Border,
  scale : CombinationScale,
  reverse : Bool,
  blanks_zero : Bool,
  probe : @layout.TextProbe,
  profile : Map[String, String],
  output : Array[@layout.PositionedPrimitive],
) -> Unit raise @failure.Failure {
  let data = self.data(count)
  let area = @layout.area_chart(self.kind)
  let line = @layout.line_chart(self.kind)
  let clip = area || line || self.series.any(series => series.labels)
  if clip {
    output.push(Clip(box))
  }
  let stacked = @layout.stacked_chart(self.kind)
  let cell = box.width / count.to_double()
  let position = index => {
    let at = if reverse { count - 1 - index } else { index }
    box.x + (at.to_double() + 0.5) * cell
  }
  let points = Array::makei(count, index => data.bar_values(index))
  let positive = Array::make(count, 0.0)
  let negative = Array::make(count, 0.0)
  let columns : Double = if stacked {
    1
  } else {
    self.series.length().to_double()
  }
  let spacing = if stacked { 1.0 } else { 1 - self.overlap }
  let bar = cell / (self.gap + 1 + (columns - 1) * spacing)
  for rank, series in self.series {
    let upper : Array[@layout.PathSegment] = []
    let lower : Array[(Double, Double)] = []
    for index in 0..<=count {
      let point = points.get(index).bind(row => row[rank])
      let point = if point is None && index < count && (area || blanks_zero) {
        Some(0.0)
      } else {
        point
      }
      guard point is Some(value) else {
        if !upper.is_empty() {
          if area {
            upper.append(
              lower.rev().map(point => @layout.Line(point.0, point.1)),
            )
            upper.push(Close)
          }
          output.push(
            combination_path(
              upper.copy(),
              series.color,
              area,
              if area {
                0
              } else {
                1.5
              },
            ),
          )
          upper.clear()
          lower.clear()
        }
        continue
      }
      let base = if stacked {
        if line || area || value >= 0 {
          positive
        } else {
          negative
        }
      } else {
        positive
      }
      let start = if stacked { base[index] } else { 0.0 }
      let end = start + value
      if stacked {
        base[index] = end
      }
      let x = position(index)
      let from_y = scale.y(start, box)
      let to_y = scale.y(end, box)
      let label_x = if line || area {
        x
      } else {
        x +
        (if stacked { 0.0 } else { rank.to_double() - (columns - 1) / 2 }) *
        bar *
        spacing
      }
      if line || area {
        upper.push(if upper.is_empty() { Move(x, to_y) } else { Line(x, to_y) })
        if area {
          lower.push((x, from_y))
        }
        if line && series.marker {
          output.push(
            Rectangle({
              x: x - 2,
              y: to_y - 2,
              width: 4,
              height: 4,
              color: series.color.0,
            }),
          )
        }
      } else {
        let left = (label_x - bar / 2).max(box.x)
        let right = (label_x + bar / 2).min(box.x + box.width)
        let top = from_y.min(to_y).max(box.y)
        let bottom = from_y.max(to_y).min(box.y + box.height)
        if left < right && top < bottom {
          if series.color.1 == 1 {
            output.push(
              Rectangle({
                x: left,
                y: top,
                width: right - left,
                height: bottom - top,
                color: series.color.0,
              }),
            )
          } else {
            output.push(
              combination_path(
                [
                  Move(left, bottom),
                  Line(left, top),
                  Line(right, top),
                  Line(right, bottom),
                  Close,
                ],
                series.color,
                true,
                0,
              ),
            )
          }
        }
      }
      if series.labels &&
        series.values.values.get(index).bind(value => value) is Some(raw) {
        output.append(
          extended_label(
            probe,
            profile,
            raw.to_string(),
            { x: label_x - cell / 2, y: to_y - 11, width: cell, height: 11, },
            8,
          ),
        )
      }
    }
  }
  if clip {
    output.push(Restore)
  }
}

///|
fn CombinationChart::fit_inner_plot(
  self : CombinationChart,
  manual : CombinationPlot,
  width : Double,
  height : Double,
  scales : Map[String, CombinationScale],
  categories : Array[String],
  probe : @layout.TextProbe,
  profile : Map[String, String],
) -> @layout.Border raise @failure.Failure {
  let rect = manual.rect
  let mut x = rect.x * width
  let mut y = rect.y * height
  let mut plot_width = rect.width * width
  let mut plot_height = rect.height * height
  let mut left = 0.0
  let mut right = 0.0
  for id, scale in scales {
    let axis = self.axes[id]
    if !axis.hidden &&
      !axis.labels_hidden &&
      axis.registered_style(profile) is Some(style) {
      let (step, ticks) = scale.ticks()
      let mut extent = 0.0
      for at in 0..<=ticks {
        let label = axis.label(scale.low + step * at.to_double())
        extent = extent.max(
          line_value_label(label, style, probe, profile).widths[0],
        )
      }
      // The single-line label box reserves the native 0.1 mm content margin.
      extent += 1.5 * line_offset(style, probe, profile) + 0.1 * 72 / 25.4
      if axis.side == "r" {
        right = right.max(extent)
      } else {
        left = left.max(extent)
      }
    }
  }
  let shift_x = (left - x).max(0)
  x += shift_x
  if manual.width_edge {
    plot_width -= shift_x
  }
  plot_width = plot_width.min(width - x - right)
  let category = self.axes[self.groups[0].category_axis]
  if !category.hidden &&
    !category.labels_hidden &&
    category.registered_style(profile) is Some(style) &&
    categories.iter().find_first(text => !text.is_empty()) is Some(text) {
    let block = line_label(text, style, probe, profile)
    let extent = block.height +
      category.category_gap(style, probe, profile) +
      0.1 * 72 / 25.4
    if category.category_above() {
      let shift_y = (extent - y).max(0)
      y += shift_y
      if manual.height_edge {
        plot_height -= shift_y
      }
    } else {
      plot_height = plot_height.min(height - y - extent)
    }
  }
  { x, y, width: plot_width, height: plot_height.min(height - y), }
}

///|
fn CombinationAxis::category_above(self : CombinationAxis) -> Bool {
  self.label_position == Some("high")
}

///|
fn CombinationAxis::category_gap(
  self : CombinationAxis,
  style : @layout.TextStyle,
  probe : @layout.TextProbe,
  profile : Map[String, String],
) -> Double raise @failure.Failure {
  let cap = line_offset(style, probe, profile)
  if self.label_position is Some("low" | "high") {
    cap * self.label_offset
  } else {
    cap * (1 + self.label_offset / 2)
  }
}

///|
fn CombinationChart::paint(
  self : CombinationChart,
  data : @layout.ChartData,
  width : Double,
  height : Double,
  probe : @layout.TextProbe,
  profile : Map[String, String],
) -> Array[@layout.PositionedPrimitive] raise @failure.Failure {
  let counts = self.groups.map(group => {
    group.series.fold(init=0, (count, series) => {
      count.max(series.values.values.length()).max(series.categories.length())
    })
  })
  let count = counts.fold(init=0, (a, b) => a.max(b))
  guard count > 0 && count <= 256 && width >= 120 && height >= 85 else {
    @failure.reject(
      "layout-overflow", "Combination chart plot dimensions exceed limits",
    )
  }
  let output : Array[@layout.PositionedPrimitive] = [
    Rectangle({ x: 0, y: 0, width, height, color: self.background, }),
  ]
  let title = if data.title.is_empty() { 0.0 } else { 24.0 }
  let legend_width = if ["left", "right"].contains(data.legend) {
    (width * 0.23).min(110)
  } else {
    0
  }
  let legend_height = if ["top", "bottom"].contains(data.legend) {
    17.0
  } else {
    0
  }
  let value_axes : Set[String] = Set([])
  for group in self.groups {
    value_axes.insert(group.value_axis)
  }
  let left = (if value_axes
      .iter()
      .any(id => self.axes[id].side == "l" && !self.axes[id].hidden) {
      42.0
    } else {
      8.0
    }) +
    (if data.legend == "left" { legend_width } else { 0 })
  let right = (if value_axes
      .iter()
      .any(id => self.axes[id].side == "r" && !self.axes[id].hidden) {
      42.0
    } else {
      8.0
    }) +
    (if data.legend == "right" { legend_width } else { 0 })
  let top = 10.0 +
    title +
    (if data.legend == "top" { legend_height } else { 0 })
  let scales : Map[String, CombinationScale] = Map([])
  for id in value_axes {
    scales[id] = self.scale(id, count)
  }
  let inner_plot = self.inner_plot.map(manual => {
    self.fit_inner_plot(
      manual,
      width,
      height,
      scales,
      data.categories,
      probe,
      profile,
    )
  })
  let box = inner_plot.unwrap_or({
    x: left,
    y: top,
    width: width - left - right,
    height: height -
    top -
    23 -
    (if data.legend == "bottom" { legend_height } else { 0 }),
  })
  guard box.width > 4 && box.height > 4 else {
    @failure.reject(
      "layout-overflow", "Combination chart labels exceed the frame",
    )
  }
  output.append(
    extended_label(
      probe,
      profile,
      data.title,
      { x: 8, y: 4, width: width - 16, height: title, },
      16,
    ),
  )
  for id in value_axes {
    let axis = self.axes[id]
    let scale = scales[id]
    if axis.hidden {
      continue
    }
    let (step, ticks) = scale.ticks()
    let right_axis = axis.side == "r"
    let edge = if right_axis { box.x + box.width } else { box.x }
    if axis.pen is Some((color, pen_width)) && !color.is_empty() {
      output.push(
        line_path(
          [Move(edge, box.y), Line(edge, box.y + box.height)],
          (color, pen_width),
        ),
      )
    }
    let label_style = axis.registered_style(profile)
    let label_offset = label_style
      .map(style => 1.5 * line_offset(style, probe, profile))
      .unwrap_or(0)
    for at in 0..<=ticks {
      let value = scale.low + step * at.to_double()
      let y = scale.y(value, box)
      let grid = axis.grid_pen.unwrap_or(("dddddd", 0.5))
      if axis.grid && !grid.0.is_empty() {
        output.push(
          line_path([Move(box.x, y), Line(box.x + box.width, y)], grid),
        )
      }
      if axis.labels_hidden {
        continue
      }
      let label = axis.label(value)
      if label_style is Some(style) {
        let text = line_value_label(label, style, probe, profile)
        let x = if right_axis {
          edge + label_offset
        } else {
          edge - label_offset - text.widths[0]
        }
        line_place(output, text, x, y - line_middle(text, probe))
      } else {
        let x = if right_axis { edge + 2 } else { edge - 42 }
        output.append(
          extended_label(
            probe,
            profile,
            label,
            { x, y: y - 5, width: 40, height: 12, },
            8,
          ),
        )
      }
    }
  }
  for group in self.groups {
    group.paint(
      count,
      box,
      scales[group.value_axis],
      self.axes[group.category_axis].reversed,
      false,
      probe,
      profile,
      output,
    )
  }
  let axis = self.axes[self.groups[0].category_axis]
  let cell = box.width / count.to_double()
  if !axis.hidden &&
    axis.side == "b" &&
    axis.pen is Some((color, pen_width)) &&
    !color.is_empty() {
    let scale = scales[self.groups[0].value_axis]
    let y = scale.y(0.0.max(scale.low).min(scale.high), box)
    output.push(
      line_path(
        [Move(box.x, y), Line(box.x + box.width, y)],
        (color, pen_width),
      ),
    )
  }
  if !axis.hidden && !axis.labels_hidden {
    let label_style = axis.registered_style(profile)
    let label_offset = label_style
      .map(style => axis.category_gap(style, probe, profile))
      .unwrap_or(3)
    for i in 0..<count {
      let at = if axis.reversed { count - 1 - i } else { i }
      let text = data.categories.get(i).unwrap_or("")
      let x = box.x + cell * at.to_double()
      if label_style is Some(style) && !text.is_empty() {
        let label = line_label(text, style, probe, profile)
        let y = if axis.category_above() {
          box.y - label_offset - label.height
        } else if axis.label_position == Some("nextTo") {
          let scale = scales[self.groups[0].value_axis]
          scale.y(0.0.max(scale.low).min(scale.high), box) + label_offset
        } else {
          box.y + box.height + label_offset
        }
        line_place(output, label, x + (cell - label.widths[0]) / 2, y)
        continue
      }
      output.append(
        extended_label(
          probe,
          profile,
          text,
          { x, y: box.y + box.height + 3, width: cell, height: 17, },
          8,
        ),
      )
    }
  }
  if data.legend != "none" {
    let items = self.groups.map(group => group.series).flatten()
    for index, series in items {
      let span = (width - 16) / items.length().to_double()
      let x = if data.legend == "left" {
        6.0
      } else if data.legend == "right" {
        width - legend_width + 2
      } else {
        8 + span * index.to_double()
      }
      let y = if data.legend == "bottom" {
        height - 16
      } else if data.legend == "top" {
        title + 5
      } else {
        (height - items.length().to_double() * 13) / 2 + index.to_double() * 13
      }
      let span = if legend_width > 0 { legend_width - 8 } else { span - 2 }
      output.push(
        Rectangle({ x, y: y + 2, width: 7, height: 7, color: series.color.0, }),
      )
      output.append(
        extended_label(
          probe,
          profile,
          series.values.name,
          { x: x + 9, y, width: span - 10, height: 12, },
          8,
        ),
      )
    }
  }
  output
}
