///|
fn object_markup(
  id : String,
  kind : String,
  x : Double,
  y : Double,
  width : Double,
  height : Double,
  text : String,
) -> String raise @failure.Failure {
  guard (kind == "text" || supported_shape(kind)) &&
    valid_text_frame_content(text) &&
    (kind != "line" || text.is_empty()) else {
    @failure.reject("invalid-operation", "Invalid object kind or text")
  }
  validate_object_box(x, y, width, height, kind == "line")
  let text_box = kind == "text"
  let preset = if text_box { "rect" } else { kind }
  let fill = if text_box || kind == "line" {
    "<a:noFill/>"
  } else {
    "<a:solidFill><a:srgbClr val=\"FFFFFF\"/></a:solidFill>"
  }
  let stroke = if text_box {
    "<a:noFill/>"
  } else {
    "<a:solidFill><a:srgbClr val=\"000000\"/></a:solidFill>"
  }
  let body = if kind == "line" { "" } else { object_text_markup(text) }
  let markup = "<p:sp xmlns:p=\"\{presentation_uri}\" xmlns:a=\"\{drawing_uri}\"><p:nvSpPr><p:cNvPr id=\"\{id}\" name=\"\{kind} \{id}\"/><p:cNvSpPr txBox=\"\{if text_box { 1 } else { 0 }}\"/><p:nvPr/></p:nvSpPr><p:spPr><a:xfrm><a:off x=\"\{(x * 12700).round().to_int64()}\" y=\"\{(y * 12700).round().to_int64()}\"/><a:ext cx=\"\{(width * 12700).round().to_int64()}\" cy=\"\{(height * 12700).round().to_int64()}\"/></a:xfrm><a:prstGeom prst=\"\{preset}\"><a:avLst/></a:prstGeom>\{fill}<a:ln w=\"12700\">\{stroke}</a:ln></p:spPr>\{body}</p:sp>"
  markup
}

///|
fn custom_path_coord(value : Double) -> Int64 raise @failure.Failure {
  guard !value.is_nan() &&
    !value.is_inf() &&
    value >= -2147483647.0 &&
    value <= 2147483647.0 else {
    @failure.reject("invalid-operation", "Invalid custom path coordinate")
  }
  value.round().to_int64()
}

///|
fn custom_shape_markup(
  id : String,
  x : Double,
  y : Double,
  width : Double,
  height : Double,
  path_width : Double,
  path_height : Double,
  commands : Array[CustomPathCommand],
  text : String,
) -> String raise @failure.Failure {
  guard valid_text_frame_content(text) &&
    !path_width.is_nan() &&
    !path_width.is_inf() &&
    path_width >= 1.0 &&
    path_width <= 2147483647.0 &&
    !path_height.is_nan() &&
    !path_height.is_inf() &&
    path_height >= 1.0 &&
    path_height <= 2147483647.0 &&
    !commands.is_empty() &&
    commands.length() <= 2048 else {
    @failure.reject(
      "invalid-operation", "Invalid custom shape geometry or text",
    )
  }
  validate_object_box(x, y, width, height, false)
  let pw = path_width.round().to_int64()
  let ph = path_height.round().to_int64()
  let buf = StringBuilder()
  for command in commands {
    match command {
      MoveTo(px, py) => {
        let xi = custom_path_coord(px)
        let yi = custom_path_coord(py)
        buf.write_string("<a:moveTo><a:pt x=\"\{xi}\" y=\"\{yi}\"/></a:moveTo>")
      }
      LineTo(px, py) => {
        let xi = custom_path_coord(px)
        let yi = custom_path_coord(py)
        buf.write_string("<a:lnTo><a:pt x=\"\{xi}\" y=\"\{yi}\"/></a:lnTo>")
      }
      QuadTo(cx, cy, ex, ey) => {
        let cxi = custom_path_coord(cx)
        let cyi = custom_path_coord(cy)
        let exi = custom_path_coord(ex)
        let eyi = custom_path_coord(ey)
        buf.write_string(
          "<a:quadBezTo><a:pt x=\"\{cxi}\" y=\"\{cyi}\"/><a:pt x=\"\{exi}\" y=\"\{eyi}\"/></a:quadBezTo>",
        )
      }
      CubicTo(c1x, c1y, c2x, c2y, ex, ey) => {
        let c1xi = custom_path_coord(c1x)
        let c1yi = custom_path_coord(c1y)
        let c2xi = custom_path_coord(c2x)
        let c2yi = custom_path_coord(c2y)
        let exi = custom_path_coord(ex)
        let eyi = custom_path_coord(ey)
        buf.write_string(
          "<a:cubicBezTo><a:pt x=\"\{c1xi}\" y=\"\{c1yi}\"/><a:pt x=\"\{c2xi}\" y=\"\{c2yi}\"/><a:pt x=\"\{exi}\" y=\"\{eyi}\"/></a:cubicBezTo>",
        )
      }
      Close => buf.write_string("<a:close/>")
    }
  }
  let cust_geom = "<a:custGeom><a:avLst/><a:gdLst/><a:ahLst/><a:cxnLst/><a:rect l=\"l\" t=\"t\" r=\"r\" b=\"b\"/><a:pathLst><a:path w=\"\{pw}\" h=\"\{ph}\">\{buf.to_string()}</a:path></a:pathLst></a:custGeom>"
  let body = if text.is_empty() { "" } else { object_text_markup(text) }
  "<p:sp xmlns:p=\"\{presentation_uri}\" xmlns:a=\"\{drawing_uri}\"><p:nvSpPr><p:cNvPr id=\"\{id}\" name=\"Freeform \{id}\"/><p:cNvSpPr txBox=\"0\"/><p:nvPr/></p:nvSpPr><p:spPr><a:xfrm><a:off x=\"\{(x * 12700).round().to_int64()}\" y=\"\{(y * 12700).round().to_int64()}\"/><a:ext cx=\"\{(width * 12700).round().to_int64()}\" cy=\"\{(height * 12700).round().to_int64()}\"/></a:xfrm>\{cust_geom}<a:solidFill><a:srgbClr val=\"FFFFFF\"/></a:solidFill><a:ln w=\"12700\"><a:solidFill><a:srgbClr val=\"000000\"/></a:solidFill></a:ln></p:spPr>\{body}</p:sp>"
}
