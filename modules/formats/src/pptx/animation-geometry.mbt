///|
fn animation_integer(value : Double) -> Double raise @failure.Failure {
  guard !value.is_nan() &&
    !value.is_inf() &&
    (value - value.round()).abs() < 0.000001 else {
    @failure.reject(
      "protected-content", "Fractional geometry animation parameter",
    )
  }
  value.round()
}

///|
fn read_geometric_animation(
  tree : Tree,
  effect : @xml.Node,
  trigger : String,
  width : Double,
  height : Double,
  playback~ : Bool,
) -> SlideAnimation raise @failure.Failure {
  let kind = match
    (effect.attribute("presetClass"), effect.attribute("presetID")) {
    (Some("emph"), Some("6")) => "scale"
    (Some("emph"), Some("8")) => "rotate"
    (Some("path"), _) => "move"
    (_, _) if tree.one(
        animation_child(tree, effect, "childTnLst").id,
        "animMotion",
        uri=presentation_uri,
      )
      is Some(_) => "move"
    _ =>
      @failure.reject(
        "protected-content", "Unsupported geometric animation preset",
      )
  }
  let children = animation_child(tree, effect, "childTnLst")
  let tag = match kind {
    "scale" => "animScale"
    "rotate" => "animRot"
    _ => "animMotion"
  }
  let nodes = tree.children.get(children.id).unwrap_or([])
  guard nodes is [node] else {
    @failure.reject(
      "protected-content", "Extended geometric animation behavior",
    )
  }
  let mut path = None
  let params = match kind {
    "scale" => {
      animation_check(tree, node, tag, [], ["cBhvr", "by"])
      let by = animation_child(tree, node, "by")
      animation_check(tree, by, "by", ["x", "y"], [])
      [
        animation_integer(
          number(by.attribute("x").unwrap_or(""), 1000, 1000000) / 1000,
        ),
        animation_integer(
          number(by.attribute("y").unwrap_or(""), 1000, 1000000) / 1000,
        ),
      ]
    }
    "rotate" => {
      animation_check(tree, node, tag, ["by"], ["cBhvr"])
      [
        animation_integer(
          number(node.attribute("by").unwrap_or(""), -216000000, 216000000) /
          60000,
        ),
      ]
    }
    _ => {
      animation_check(
        tree,
        node,
        tag,
        ["origin", "path", "pathEditMode", "ptsTypes"],
        ["cBhvr", "by"],
      )
      animation_value(node, "origin", "layout")
      if node.attribute("pathEditMode") is Some(value) && value != "relative" {
        @failure.reject(
          "protected-content", "Absolute animation path is protected",
        )
      }
      let source = node
        .attribute("path")
        .unwrap_or_else(() => {
          let by = animation_child(tree, node, "by")
          animation_check(tree, by, "by", ["x", "y"], [])
          let x = number(by.attribute("x").unwrap_or(""), -10000000, 10000000) /
            100000
          let y = number(by.attribute("y").unwrap_or(""), -10000000, 10000000) /
            100000
          "M 0 0 L \{x} \{y} E"
        })
      guard node.attribute("ptsTypes").unwrap_or("").is_empty() else {
        @failure.reject(
          "protected-content", "Motion path editing metadata is protected",
        )
      }
      let geometry = parse_motion_path(source, width, height)
      let (x, y) = geometry.point(1)
      let start = geometry.point(0)
      let tokens = source.split(" ").filter(v => !v.is_empty()).collect()
      if tokens is ["M", "0", "0", "L", _, _, "E"] &&
        start == (0, 0) &&
        x.abs() <= 14400 &&
        y.abs() <= 14400 &&
        (x - x.round()).abs() < 0.000001 &&
        (y - y.round()).abs() < 0.000001 {
        [x.round(), y.round()]
      } else {
        path = Some(source)
        []
      }
    }
  }
  let behavior = animation_child(tree, node, "cBhvr")
  let property = if playback &&
    kind == "rotate" &&
    tree.one(behavior.id, "attrNameLst", uri=presentation_uri) is Some(_) {
    Some("r")
  } else {
    None
  }
  let (object, duration) = animation_behavior(
    tree,
    behavior,
    property,
    motion=kind == "move",
  )
  if effect.attribute("dur") is Some(value) &&
    number(value, 1, 60000).to_int() != duration {
    @failure.reject("protected-content", "Conflicting animation duration")
  }
  let repeat = number(
    effect.attribute("repeatCount").unwrap_or("1000"),
    1000,
    100000,
  ).to_int()
  guard repeat % 1000 == 0 else {
    @failure.reject("protected-content", "Fractional animation repetition")
  }
  {
    object,
    kind,
    trigger,
    params,
    path,
    duration,
    repeat: repeat / 1000,
    delay: number(animation_delay(tree, effect), 0, 60000).to_int(),
  }
}

///|
fn geometric_animation_markup(
  item : SlideAnimation,
  id : Int32,
  target : String,
  width : Double,
  height : Double,
) -> String {
  let behavior = "<od:cBhvr><od:cTn id=\"\{id}\" dur=\"\{item.duration}\" fill=\"hold\"/><od:tgtEl><od:spTgt spid=\"\{target}\"/></od:tgtEl></od:cBhvr>"
  match item.kind {
    "scale" =>
      "<od:animScale>\{behavior}<od:by x=\"\{(item.params[0]*1000).to_int()}\" y=\"\{(item.params[1]*1000).to_int()}\"/></od:animScale>"
    "rotate" =>
      "<od:animRot by=\"\{(item.params[0]*60000).to_int()}\">\{behavior}</od:animRot>"
    _ => {
      let path = item.path.unwrap_or_else(() => {
        "M 0 0 L \{item.params[0]/width} \{item.params[1]/height} E"
      })
      let path = path
        .replace_all(old="\t", new="&#9;")
        .replace_all(old="\n", new="&#10;")
        .replace_all(old="\r", new="&#13;")
      "<od:animMotion origin=\"layout\" path=\"\{path}\" pathEditMode=\"relative\">\{behavior}</od:animMotion>"
    }
  }
}
