///|
pub(all) enum TextAppearance {
  TextGradient(BackgroundFill)
  TextPicture(String)
  TextOutline(String?, Double, Double)
  TextEffect(String, GraphicEffectSettings?)
}

///|
fn Session::text_pictures(
  self : Session,
) -> Array[(String, String)] raise @failure.Failure {
  let owner = self.current().tree.part
  let kind = relationship_uri + "/image"
  let links = if self.parts.get(relationship_part(owner)) is Some(doc) {
    let nodes = doc.nodes()
    nodes
    .iter()
    .filter_map(node => {
      match
        (
          node.attribute("Id"),
          node.attribute("Type"),
          node.attribute("Target"),
          node.attribute("TargetMode"),
        ) {
        (Some(id), Some(relation), Some(target), None | Some("Internal")) if node.parent ==
          nodes[0].id &&
          relation == kind =>
          Some((id, @opc.resolve_target(owner, target))) catch {
            _ => None
          }
        _ => None
      }
    })
    .collect()
  } else {
    self.opc
    .relationships_for(owner)
    .iter()
    .filter(link => link.kind == kind && !link.external)
    .map(link => (link.id, link.target))
    .collect()
  }
  let images = []
  let targets : Set[String] = Set([])
  for (id, target) in links {
    if !targets.contains(target) &&
      ["image/png", "image/jpeg", "image/gif", "image/tiff"].contains(
        image_content_type(self.opc, target, self.parts).unwrap_or(""),
      ) {
      images.push((id, target))
      targets.insert(target)
    }
  }
  images
}

///|
fn Session::resolve_text_appearance(
  self : Session,
  appearance : TextAppearance,
) -> TextAppearance raise @failure.Failure {
  for id in self.selection.objects {
    let object = self.current().object(id)
    guard object.table is None && object.body.direction == "horz" else {
      @failure.reject(
        "protected-content", "Text effects require a horizontal shape text frame",
      )
    }
  }
  if appearance is TextPicture(key) {
    let links = self.text_pictures()
    guard links.iter().find_first(link => link.1 == key) is Some((id, _)) else {
      @failure.reject(
        "invalid-operation", "Choose an embedded image from this slide",
      )
    }
    TextPicture(id)
  } else {
    appearance
  }
}

///|
fn TextAppearance::replacement(
  self : TextAppearance,
  properties : Ref?,
) -> (String, String) raise @failure.Failure {
  match self {
    TextGradient(value) => {
      guard value is Linear(_, _, _) || value is Radial(_) else {
        @failure.reject(
          "invalid-operation", "Text gradient requires gradient colors",
        )
      }
      let existing = properties.bind(p => paint_fill(p))
      (
        existing.map(n => n.name).unwrap_or("gradFill"),
        value.normalized().markup(),
      )
    }
    TextPicture(link) => {
      let existing = properties.bind(p => paint_fill(p))
      (
        existing.map(n => n.name).unwrap_or("blipFill"),
        image_fill_markup(link, 1, [0, 0, 0, 0], None),
      )
    }
    TextOutline(color, width, opacity) => {
      guard width >= 0 &&
        width <= 128 &&
        opacity >= 0 &&
        opacity <= 1 &&
        color
        .map(c => c.length() == 6 && c.iter().all(c => c.is_ascii_hexdigit()))
        .unwrap_or(true) else {
        @failure.reject("invalid-operation", "Invalid text outline")
      }
      let w = (width * 12700).round().to_int()
      (
        "ln",
        "<a:ln xmlns:a=\"\{drawing_uri}\" w=\"\{w}\">\{paint_markup(color, opacity~)}</a:ln>",
      )
    }
    TextEffect(kind, value) => {
      guard graphic_effect_order.contains(kind) &&
        properties.bind(p => p.child("effectDag")) is None else {
        @failure.reject(
          "protected-content", "Unknown text effect or protected collection",
        )
      }
      let old = properties.bind(p => p.child("effectLst", uri=drawing_uri))
      let markup = value
        .map(settings => graphic_effect_markup(kind, settings))
        .unwrap_or("")
      ("effectLst", graphic_effect_list(old, kind, markup))
    }
  }
}
