///|
fn content_path_color(
  color : String,
  alpha : Double,
) -> String raise @failure.Failure {
  if color.is_empty() {
    "<a:noFill/>"
  } else {
    "<a:solidFill><a:srgbClr val=\"\{xml_attribute(color)}\"><a:alpha val=\"\{(alpha * 100000).round().to_int()}\"/></a:srgbClr></a:solidFill>"
  }
}

///|
fn content_path_stroke(shape : ContentShape, stroke : String) -> String {
  let cap = match shape.style.cap {
    1 => "rnd"
    2 => "sq"
    _ => "flat"
  }
  let join = match shape.style.join {
    1 => "<a:round/>"
    2 => "<a:bevel/>"
    _ => "<a:miter lim=\"\{(shape.style.miter * 100000).round().to_int64()}\"/>"
  }
  "<a:ln cap=\"\{cap}\" w=\"\{(shape.thickness * 12700).round().to_int64().max(1L)}\">\{stroke}\{join}</a:ln>"
}

///|
fn content_path_geometry(shape : ContentShape) -> String {
  let result = StringBuilder()
  fn point(x : Double, y : Double) -> String {
    "<a:pt x=\"\{(x * 12700).round().to_int64()}\" y=\"\{(y * 12700).round().to_int64()}\"/>"
  }
  result <+
    "<a:custGeom><a:avLst/><a:gdLst/><a:ahLst/><a:cxnLst/><a:rect l=\"l\" t=\"t\" r=\"r\" b=\"b\"/><a:pathLst><a:path w=\"\{(shape.width * 12700).round().to_int64()}\" h=\"\{(shape.height * 12700).round().to_int64()}\" fill=\"\{if shape.fill.is_empty() { "none" } else { "norm" }}\" stroke=\"\{if shape.stroke.is_empty() { "0" } else { "1" }}\">"
  for segment in shape.path {
    match segment {
      Move(x, y) => result <+ "<a:moveTo>\{point(x, y)}</a:moveTo>"
      Line(x, y) => result <+ "<a:lnTo>\{point(x, y)}</a:lnTo>"
      Cubic(a, b, c, d, e, f) =>
        result <+
          "<a:cubicBezTo>\{point(a, b)}\{point(c, d)}\{point(e, f)}</a:cubicBezTo>"
      Close => result.write_string("<a:close/>")
    }
  }
  result.write_string("</a:path></a:pathLst></a:custGeom>")
  result.to_string()
}
