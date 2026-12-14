///|
fn[T] preview_style(
  read : () -> T raise @failure.Failure,
) -> T? raise @failure.Failure {
  Some(read()) catch {
    @failure.Failure(code="unsupported-chart", ..) => None
    error => raise error
  }
}

///|
priv struct CombinationPlot {
  rect : @layout.Border
  width_edge : Bool
  height_edge : Bool
}

///|
fn preview_inner_plot(plot : Ref) -> CombinationPlot raise @failure.Failure {
  let container = chart_child(plot, "layout")
  line_fields(container, ["manualLayout"])
  let layout = chart_child(container, "manualLayout")
  line_fields(layout, [
    "layoutTarget", "xMode", "yMode", "wMode", "hMode", "x", "y", "w", "h",
  ])
  native_flag(chart_child(layout, "layoutTarget"), "inner")
  native_flag(chart_child(layout, "xMode"), "edge")
  native_flag(chart_child(layout, "yMode"), "edge")
  let read = fn(name : String) raise @failure.Failure {
    let node = chart_child(layout, name)
    line_fields(node, [], attributes=["val"])
    line_real(node.node.attribute("val").unwrap_or(""), 0, 1)
  }
  let x = read("x")
  let y = read("y")
  let size = fn(
    name : String,
    origin : Double,
  ) -> (Double, Bool) raise @failure.Failure {
    let mode = layout.chart_value(name + "Mode").unwrap_or("factor")
    let value = read(name)
    let size = match mode {
      "edge" => value - origin
      "factor" => value
      _ =>
        @failure.reject(
          "unsupported-chart", "Unsupported native plot size mode",
        )
    }
    guard size > 0 else {
      @failure.reject("unsupported-chart", "Invalid native plot dimensions")
    }
    (size, mode == "edge")
  }
  let (width, width_edge) = size("w", x)
  let (height, height_edge) = size("h", y)
  {
    rect: { x: x.min(1 - width), y: y.min(1 - height), width, height, },
    width_edge,
    height_edge,
  }
}

///|
fn preview_pen(properties : Ref) -> (String, Double) raise @failure.Failure {
  line_fields(properties, ["ln"], uri=drawing_uri)
  let line = line_child(properties, "ln")
  line_fields(
    line,
    ["solidFill", "noFill", "prstDash", "miter", "round", "bevel"],
    attributes=["w", "cap", "cmpd", "algn"],
    uri=drawing_uri,
  )
  guard [None, Some("flat")].contains(line.node.attribute("cap")) &&
    [None, Some("sng")].contains(line.node.attribute("cmpd")) &&
    [None, Some("ctr")].contains(line.node.attribute("algn")) else {
    @failure.reject("unsupported-chart", "Unsupported native axis pen style")
  }
  if line.child("prstDash") is Some(dash) {
    native_flag(dash, "solid")
  }
  if line.child("noFill") is Some(empty) {
    line_fields(empty, [])
    guard line.child("solidFill") is None else {
      @failure.reject("unsupported-chart", "Conflicting native axis pen fills")
    }
    return ("", 0)
  }
  (
    line_color(line_child(line, "solidFill")),
    number(line.node.attribute("w").unwrap_or("12700"), 0, 12700000) / 12700,
  )
}
