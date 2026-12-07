///|
fn dash_pattern(value : String) -> Array[Double] raise @failure.Failure {
  // DrawingML presets use stroke-width multiples (ONLYOFFICE DashPatternPresets).
  match value {
    "solid" => []
    "dash" => [4, 3]
    "dashDot" => [4, 3, 1, 3]
    "dot" => [1, 3]
    "lgDash" => [8, 3]
    "lgDashDot" => [8, 3, 1, 3]
    "lgDashDotDot" => [8, 3, 1, 3, 1, 3]
    "sysDash" => [3, 1]
    "sysDashDot" => [3, 1, 1, 1]
    "sysDashDotDot" => [3, 1, 1, 1, 1, 1]
    "sysDot" => [1, 1]
    _ => @failure.reject("unsupported-style", "Unknown DrawingML border dash")
  }
}

///|
#derive(Eq)
priv enum LineDash {
  Preset(String)
  Custom(Array[(Int32, Int32)])
}

///|
const MaxCustomDashPairs = 128 // PathStyle allows 256 dash values.

///|
fn validate_custom_dash(
  pairs : Array[(Int32, Int32)],
) -> Unit raise @failure.Failure {
  guard pairs.length() <= MaxCustomDashPairs &&
    pairs.all(pair => pair.0 >= 0 && pair.1 >= 0) &&
    pairs.any(pair => pair.0 > 0 || pair.1 > 0) else {
    @failure.reject("unsupported-style", "Invalid custom border dash pattern")
  }
}

///|
fn LineDash::pattern(self : LineDash) -> Array[Double] raise @failure.Failure {
  match self {
    Preset(value) => dash_pattern(value)
    Custom(pairs) => {
      validate_custom_dash(pairs)
      let result = Array(capacity=pairs.length() * 2)
      for pair in pairs {
        result.push(pair.0.to_double() / 100000)
        result.push(pair.1.to_double() / 100000)
      }
      result
    }
  }
}

///|
fn LineDash::label(self : LineDash) -> String {
  match self {
    Preset(value) => value
    Custom(_) => "custom"
  }
}

///|
fn LineDash::markup(self : LineDash) -> String {
  match self {
    Preset(value) => "<a:prstDash val='\{value}'/>"
    Custom(pairs) => {
      let stops = pairs
        .iter()
        .map(pair => "<a:ds d='\{pair.0}' sp='\{pair.1}'/>")
        .join("")
      "<a:custDash>\{stops}</a:custDash>"
    }
  }
}

///|
fn custom_dash_value(value : String?) -> Int32 raise @failure.Failure {
  let message = "Invalid custom border dash length"
  guard value is Some(value) else {
    @failure.reject("unsupported-style", message)
  }
  let value = value.trim()
  if value.strip_suffix("%") is Some(percent) {
    let (whole, fraction) = match percent.split_once(".") {
      Some((whole, fraction)) if !fraction.is_empty() => (whole, fraction)
      _ => (percent, "")
    }
    let significant = fraction.trim_end(chars="0")
    guard !whole.is_empty() &&
      whole.iter().all(c => c.is_ascii_digit()) &&
      significant.iter().all(c => c.is_ascii_digit()) else {
      @failure.reject("unsupported-style", message)
    }
    guard significant.length() <= 3 else {
      @failure.reject(
        "unsupported-style", "Custom border dash length exceeds thousandth-percent precision",
      )
    }
    // Normalize exactly to thousandths of one percent before integer parsing.
    let padded = significant.to_owned() + "000"
    return @string.parse_int("\{whole}\{padded[:3]}", radix=10) catch {
      _ => @failure.reject("unsupported-style", message)
    }
  }
  let digits = match value {
    ['+' | '-', .. digits] => digits
    _ => value
  }
  guard !digits.is_empty() && digits.iter().all(c => c.is_ascii_digit()) else {
    @failure.reject("unsupported-style", message)
  }
  let units = @string.parse_int(value, radix=10) catch {
    _ => @failure.reject("unsupported-style", message)
  }
  guard units >= 0 else { @failure.reject("unsupported-style", message) }
  units
}

///|
fn dash_override(line : Ref) -> (Ref, LineDash)? raise @failure.Failure {
  let children = line.tree.children.get(line.node.id).unwrap_or([])
  let dashes = children.filter(n => {
    n.uri == drawing_uri && (n.name == "prstDash" || n.name == "custDash")
  })
  guard dashes.length() <= 1 else {
    @failure.reject(
      "unsupported-style", "Duplicate border dashes are unsupported",
    )
  }
  guard dashes.get(0) is Some(node) else { return None }
  let stops = line.tree.children.get(node.id).unwrap_or([])
  let dash = if node.name == "prstDash" {
    guard node.text.trim().is_empty() &&
      node.attributes.all(a => a.uri.is_empty() && a.name == "val") &&
      stops.is_empty() else {
      @failure.reject("unsupported-style", "Unknown border dash properties")
    }
    let value = node.attribute("val").unwrap_or("solid")
    ignore(dash_pattern(value))
    Preset(value)
  } else {
    guard node.text.trim().is_empty() && node.attributes.is_empty() else {
      @failure.reject(
        "unsupported-style", "Unknown custom border dash properties",
      )
    }
    guard stops.length() <= MaxCustomDashPairs else {
      @failure.reject("unsupported-style", "Invalid custom border dash pattern")
    }
    let pairs = stops.map(stop => {
      guard stop.uri == drawing_uri &&
        stop.name == "ds" &&
        stop.text.trim().is_empty() &&
        stop.attributes.all(a => {
          a.uri.is_empty() && (a.name == "d" || a.name == "sp")
        }) &&
        line.tree.children.get(stop.id).unwrap_or([]).is_empty() else {
        @failure.reject(
          "unsupported-style", "Unknown custom border dash stop properties",
        )
      }
      (
        custom_dash_value(stop.attribute("d")),
        custom_dash_value(stop.attribute("sp")),
      )
    })
    validate_custom_dash(pairs)
    Custom(pairs)
  }
  Some(({ tree: line.tree, node, }, dash))
}

///|
fn line_dash(sources : Array[Ref]) -> LineDash raise @failure.Failure {
  for line in sources {
    if dash_override(line) is Some((_, dash)) {
      return dash
    }
  }
  Preset("solid")
}

///|
fn Session::dash_reason(self : Session, object : Object) -> String {
  let reason = self.paint_reason(object)
  if !reason.is_empty() {
    return reason
  }
  try {
    let properties = object.source.child("spPr", uri=presentation_uri).unwrap()
    guard properties.tree.children
      .get(properties.node.id)
      .unwrap_or([])
      .filter(n => n.uri == drawing_uri && n.name == "ln")
      .length() <=
      1 else {
      return "Duplicate border properties are protected"
    }
    if object.source
      .child("spPr", uri=presentation_uri)
      .bind(p => p.child("ln"))
      is Some(line) &&
      dash_override(line) is Some((dash, _)) {
      let source = source_xml(dash)
      if source.contains("<!--") ||
        source.contains("<?") ||
        source.contains("<![CDATA[") {
        return "Retained border dash markup is protected"
      }
    }
    ""
  } catch {
    @failure.Failure(message~, ..) => message
  }
}

///|
fn Session::dash_objects(
  self : Session,
  value : String?,
) -> Array[@xml.SourceChange] raise @failure.Failure {
  if value is Some(value) {
    ignore(dash_pattern(value)) catch {
      @failure.Failure(..) =>
        @failure.reject("invalid-operation", "Unknown border dash")
    }
  }
  guard self.selection.mode == "object" && !self.selection.objects.is_empty() else {
    @failure.reject(
      "invalid-operation", "Border dash editing requires selected objects",
    )
  }
  let changes = []
  for id in self.selection.objects {
    let object = self.current().object(id)
    let reason = self.dash_reason(object)
    guard reason.is_empty() else {
      @failure.reject("protected-content", reason)
    }
    let properties = object.source.child("spPr", uri=presentation_uri).unwrap()
    let markup = value
      .map(v => "<a:prstDash xmlns:a=\"\{drawing_uri}\" val=\"\{v}\"/>")
      .unwrap_or("")
    if properties.child("ln") is Some(line) {
      let previous = dash_override(line)
      if value.map(v => Preset(v)) == previous.map(p => p.1) {
        continue
      }
      changes.push(
        paint_child_change(line, previous.map(p => p.0.node), markup, [
          "round", "bevel", "miter", "headEnd", "tailEnd", "extLst",
        ]),
      )
    } else if value is Some(_) {
      changes.push(
        paint_child_change(
          properties,
          None,
          "<a:ln xmlns:a=\"\{drawing_uri}\">\{markup}</a:ln>",
          ["effectLst", "effectDag", "scene3d", "sp3d", "extLst"],
        ),
      )
    }
  }
  changes
}
