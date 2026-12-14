///|
fn image_opacity(
  blip : Ref,
  duotone~ : Bool = false,
  report? : (String) -> Unit,
) -> Double raise @failure.Failure {
  let extensions = blip.tree.all(blip.node.id, "extLst")
  if extensions.length() > 1 ||
    extensions.any(node => {
      !image_fallback_extensions({ tree: blip.tree, node, })
    }) {
    picture_effect_limitation(report, "Unsupported picture extension")
  }
  let effects = blip.tree.children
    .get(blip.node.id)
    .unwrap_or([])
    .filter(node => {
      node.uri != drawing_uri ||
      (
        node.name != "extLst" &&
        !(duotone && node.name == "duotone") &&
        !(report is Some(_) && picture_recolor_name(node.name))
      )
    })
  if effects.is_empty() {
    return 1
  }
  let mut opacity = 1.0
  let mut alpha = false
  for effect in effects {
    if !alpha &&
      effect.uri == drawing_uri &&
      effect.name == "alphaModFix" &&
      effect.attributes.all(a => a.uri.is_empty() && a.name == "amt") &&
      effect.text.trim().is_empty() &&
      blip.tree.children.get(effect.id).unwrap_or([]).is_empty() {
      alpha = true
      opacity = (number(effect.attribute("amt").unwrap_or("100000"), 0, 100000) /
      100000) catch {
        @failure.Failure(message~, ..) => {
          picture_effect_limitation(report, message)
          1
        }
      }
    } else {
      picture_effect_limitation(report, "Unsupported picture effect")
    }
  }
  opacity
}

///|
fn picture_effect_limitation(
  report : ((String) -> Unit)?,
  message : String,
) -> Unit raise @failure.Failure {
  if report is Some(report) {
    report(message)
  } else {
    @failure.reject("unsupported-style", message)
  }
}

///|
fn image_fallback_extensions(list : Ref) -> Bool {
  let tree = list.tree
  list.node.attributes.is_empty() &&
  list.node.text.trim().is_empty() &&
  tree.children
  .get(list.node.id)
  .unwrap_or([])
  .all(extension => {
    guard extension.uri == drawing_uri &&
      extension.name == "ext" &&
      tree.children.get(extension.id).unwrap_or([]) is [candidate] else {
      return false
    }
    // a:blip is the compatible raster. The extension can refer to SVG or
    // JPEG XR variants we do not need to load for this drawing.
    match (candidate.uri, candidate.name) {
      ("http://schemas.microsoft.com/office/drawing/2016/SVG/main", "svgBlip")
      | ("http://schemas.microsoft.com/office/drawing/2010/main", "imgProps") =>
        true
      ("http://schemas.microsoft.com/office/drawing/2010/main", "useLocalDpi") =>
        extension.attributes.length() == 1 &&
        extension.attribute("uri").map(value => value.to_upper()) ==
        Some("{28A0092B-C50C-407E-A947-70E740481C1C}") &&
        extension.text.trim().is_empty() &&
        candidate.attributes.length() == 1 &&
        candidate.attribute("val") is Some("0" | "false") &&
        candidate.text.trim().is_empty() &&
        tree.children.get(candidate.id).unwrap_or([]).is_empty()
      _ => false
    }
  })
}

///|
fn image_opacity_amount(value : Double) -> Int32 raise @failure.Failure {
  guard !value.is_nan() && !value.is_inf() && value >= 0 && value <= 1 else {
    @failure.reject("invalid-operation", "Invalid picture opacity")
  }
  (value * 100000).round().to_int()
}

///|
fn image_opacity_change(
  blip : Ref,
  amount : Int32,
) -> @xml.SourceChange raise @failure.Failure {
  let markup = if amount == 100000 {
    ""
  } else {
    "<a:alphaModFix xmlns:a=\"\{drawing_uri}\" amt=\"\{amount}\"/>"
  }
  paint_child_change(
    blip,
    blip.child("alphaModFix").map(item => item.node),
    markup,
    ["extLst"],
  )
}

///|
fn Session::set_image_opacity(
  self : Session,
  value : Double,
) -> Json raise @failure.Failure {
  let amount = image_opacity_amount(value)
  let object = self.selected_image(false)
  let reason = self.opacity_reason(object)
  guard reason.is_empty() else { @failure.reject("protected-content", reason) }
  if (object.opacity * 100000).round().to_int() == amount {
    return self.query()
  }
  let blip = object.source
    .child("blipFill", uri=presentation_uri)
    .unwrap()
    .child("blip")
    .unwrap()
  let (slide, edit) = self.prepare(self.current(), [
    image_opacity_change(blip, amount),
  ])
  self.commit(slide, edit, self.selection)
  self.query()
}

///|
fn Session::opacity_reason(self : Session, object : Object) -> String {
  let reason = self.image_reason(object, false)
  if !reason.is_empty() {
    return reason
  }
  try {
    let blip = object.source
      .child("blipFill", uri=presentation_uri)
      .unwrap()
      .child("blip")
      .unwrap()
    if blip.child("alphaModFix") is Some(effect) &&
      (source_xml(effect).contains("<!--") || source_xml(effect).contains("<?")) {
      return "Unknown opacity markup is protected"
    }
    ""
  } catch {
    @failure.Failure(message~, ..) => message
  }
}
