///|
fn extended_label(
  probe : @layout.TextProbe,
  profile : Map[String, String],
  text : String,
  box : @layout.Border,
  size : Double,
  color~ : String = "404040",
) -> Array[@layout.PositionedPrimitive] raise @failure.Failure {
  if text.is_empty() || box.width <= 0 || box.height <= 0 {
    return []
  }
  let block = probe.text_block(
    text,
    @layout.TextStyle::new("Arial", size, color),
    profile,
    box.width,
    false,
  )
  [
    Clip(box),
    Transform({
      ..@layout.Matrix::identity(),
      e: box.x + (box.width - block.widths[0]).max(0) / 2,
      f: box.y,
    }),
    ..block.lines.flatten(),
    Restore,
    Restore,
  ]
}

///|
fn ExtendedChart::color(self : ExtendedChart, index : Int32) -> String {
  self.colors.get(index).unwrap_or(@layout.chart_color(index))
}

///|
fn ExtendedChart::paint(
  self : ExtendedChart,
  data : @layout.ChartData,
  width : Double,
  height : Double,
  probe : @layout.TextProbe,
  profile : Map[String, String],
) -> Array[@layout.PositionedPrimitive] raise @failure.Failure {
  guard width >= 80 && height >= 70 else {
    @failure.reject("layout-overflow", "Extended chart frame is too small")
  }
  let result : Array[@layout.PositionedPrimitive] = [
    Rectangle({ x: 0, y: 0, width, height, color: "ffffff", }),
  ]
  let title_height = if data.title.is_empty() { 0.0 } else { 24.0 }
  result.append(
    extended_label(
      probe,
      profile,
      data.title,
      { x: 8, y: 4, width: width - 16, height: title_height, },
      16,
    ),
  )
  let legends : Array[(String, String)] = if data.legend == "none" {
    []
  } else if self.kind == "waterfall" {
    [
      ("Increase", self.color(0)),
      ("Decrease", self.color(1)),
      ("Total", self.color(2)),
    ]
  } else {
    [(data.series[0].name, self.color(0))]
  }
  let legend_height = if legends.is_empty() { 0.0 } else { 16.0 }
  let bottom = data.legend == "bottom"
  for index, item in legends {
    let cell = (width - 16) / legends.length().to_double()
    let x = 8.0 + cell * index.to_double()
    let y = if bottom { height - 18 } else { title_height + 4 }
    result.push(Rectangle({ x, y: y + 2, width: 7, height: 7, color: item.1, }))
    result.append(
      extended_label(
        probe,
        profile,
        item.0,
        { x: x + 9, y, width: cell - 9, height: 13, },
        9,
      ),
    )
  }
  let top = 10.0 + title_height + (if bottom { 0 } else { legend_height })
  let box : @layout.Border = {
    x: if self.kind == "funnel" {
      (width * 0.23).max(34)
    } else {
      44
    },
    y: top,
    width: width -
    (if self.kind == "funnel" { (width * 0.23).max(34) } else { 44 }) -
    12,
    height: height - top - (if bottom { legend_height } else { 0 }) - 24,
  }
  guard box.width > 0 && box.height > 0 else {
    @failure.reject("layout-overflow", "Extended chart plot is too small")
  }
  if self.kind == "waterfall" {
    self.paint_waterfall(data, box, probe, profile, result)
  } else {
    self.paint_funnel(data, box, probe, profile, result)
  }
  result
}

///|
fn ExtendedChart::waterfall_bars(
  self : ExtendedChart,
  values : Array[Double?],
) -> Array[(Double, Double, Int32)?] raise @failure.Failure {
  let mut position = 0.0
  values.mapi((index, point) => {
    point.map(value => {
      let from = if self.subtotals.contains(index) { 0.0 } else { position }
      position = from + value
      guard !position.is_inf() else {
        @failure.reject(
          "limit-exceeded", "Waterfall accumulation exceeds numeric limits",
        )
      }
      let kind = if self.subtotals.contains(index) {
        2
      } else if value < 0 {
        1
      } else {
        0
      }
      (from, position, kind)
    })
  })
}

///|
fn ExtendedChart::paint_waterfall(
  self : ExtendedChart,
  data : @layout.ChartData,
  box : @layout.Border,
  probe : @layout.TextProbe,
  profile : Map[String, String],
  output : Array[@layout.PositionedPrimitive],
) -> Unit raise @failure.Failure {
  let points = data.series[0].values
  let bars = self.waterfall_bars(points)
  let values : Array[Double?] = []
  for bar in bars {
    if bar is Some((start, end, _)) {
      values.push(Some(start))
      values.push(Some(end))
    }
  }
  let extent : @layout.ChartData = {
    ..data,
    categories: Array::make(values.length(), ""),
    series: [{ ..data.series[0], values, }],
  }
  let (low, high, step) = extent.axis()
  let y = value => box.y + (high - value) / (high - low) * box.height
  let ticks = ((high - low) / step).round().to_int().min(20)
  for i in 0..<=ticks {
    let value = low + step * i.to_double()
    let at = y(value)
    output.push(
      line_path([Move(box.x, at), Line(box.x + box.width, at)], ("d5d5d5", 0.5)),
    )
    output.append(
      extended_label(
        probe,
        profile,
        line_tick(value).to_string(),
        { x: 0, y: at - 5, width: box.x - 3, height: 12, },
        8,
      ),
    )
  }
  let cell = box.width / bars.length().to_double()
  let bar_width = cell / (1 + self.gap)
  let offset = (cell - bar_width) / 2
  let mut previous : (Double, Double)? = None
  for i, bar in bars {
    let x = box.x + i.to_double() * cell
    output.append(
      extended_label(
        probe,
        profile,
        data.categories[i],
        { x, y: box.y + box.height + 2, width: cell, height: 17, },
        8,
      ),
    )
    guard bar is Some((start, end, kind)) else {
      previous = None
      continue
    }
    let start_y = y(start)
    let end_y = y(end)
    if previous is Some((last_x, last_y)) {
      output.push(
        line_path(
          [Move(last_x, last_y), Line(x + offset, last_y)],
          ("a0a0a0", 0.5),
        ),
      )
    }
    previous = Some((x + offset + bar_width, end_y))
    let top = start_y.min(end_y)
    output.push(
      Rectangle({
        x: x + offset,
        y: top,
        width: bar_width,
        height: (start_y - end_y).abs(),
        color: self.color(kind),
      }),
    )
    if self.labels && points[i] is Some(value) {
      output.append(
        extended_label(
          probe,
          profile,
          value.to_string(),
          {
            x,
            y: if value < 0 {
              start_y.max(end_y) + 1
            } else {
              top - 11
            },
            width: cell,
            height: 12,
          },
          8,
        ),
      )
    }
  }
}

///|
fn ExtendedChart::paint_funnel(
  self : ExtendedChart,
  data : @layout.ChartData,
  box : @layout.Border,
  probe : @layout.TextProbe,
  profile : Map[String, String],
  output : Array[@layout.PositionedPrimitive],
) -> Unit raise @failure.Failure {
  let points = data.series[0].values
  let largest = points.fold(init=0.0, (high, point) => {
    high.max(point.unwrap_or(0))
  })
  let cell = box.height / points.length().to_double()
  let bar_height = cell / (1 + self.gap)
  for i, point in points {
    let y = box.y + (i.to_double() + 0.5) * cell
    output.append(
      extended_label(
        probe,
        profile,
        data.categories[i],
        { x: 2, y: y - 6, width: box.x - 4, height: 13, },
        9,
      ),
    )
    guard point is Some(value) && value > 0 && largest > 0 else { continue }
    let width = box.width * (value / largest)
    let x = box.x + (box.width - width) / 2
    output.push(
      Rectangle({
        x,
        y: y - bar_height / 2,
        width,
        height: bar_height,
        color: self.color(i),
      }),
    )
    if self.labels {
      output.append(
        extended_label(
          probe,
          profile,
          value.to_string(),
          { x, y: y - 6, width, height: 13, },
          9,
          color="ffffff",
        ),
      )
    }
  }
}
