///|
#derive(ToJson)
pub(all) struct GraphicEffectSettings {
  radius : Double
  color : String
  opacity : Double
  distance : Double
  direction : Double
}

///|
fn graphic_effect_markup(
  kind : String,
  value : GraphicEffectSettings,
) -> String raise @failure.Failure {
  guard value.radius >= 0 &&
    value.radius <= 128 &&
    value.distance >= 0 &&
    value.distance <= 128 &&
    value.opacity >= 0 &&
    value.opacity <= 1 &&
    value.direction >= 0 &&
    value.direction < 360 &&
    value.color.length() == 6 &&
    value.color
    .to_lower()
    .iter()
    .all(c => c.is_ascii_digit() || c is ('a'..<='f')) else {
    @failure.reject("invalid-operation", "Invalid graphic effect parameters")
  }
  let radius = (value.radius * 12700).round().to_int()
  let distance = (value.distance * 12700).round().to_int()
  let direction = (value.direction * 60000).round().to_int() % 21600000
  let alpha = (value.opacity * 100000).round().to_int()
  let color = "<a:srgbClr val=\"\{value.color}\"><a:alpha val=\"\{alpha}\"/></a:srgbClr>"
  let ns = "xmlns:a=\"\{drawing_uri}\""
  match kind {
    "glow" => "<a:glow \{ns} rad=\"\{radius}\">\{color}</a:glow>"
    "innerShdw" =>
      "<a:innerShdw \{ns} blurRad=\"\{radius}\" dist=\"\{distance}\" dir=\"\{direction}\">\{color}</a:innerShdw>"
    "outerShdw" =>
      "<a:outerShdw \{ns} blurRad=\"\{radius}\" dist=\"\{distance}\" dir=\"\{direction}\">\{color}</a:outerShdw>"
    "softEdge" => "<a:softEdge \{ns} rad=\"\{radius}\"/>"
    "reflection" =>
      "<a:reflection \{ns} dist=\"\{distance}\" dir=\"\{direction}\" sy=\"-100000\" algn=\"b\" stA=\"\{alpha}\" endA=\"0\"/>"
    _ => @failure.reject("invalid-operation", "Unknown graphic effect")
  }
}

///|
let graphic_effect_order : ReadOnlyArray[String] = [
  "glow", "innerShdw", "outerShdw", "reflection", "softEdge",
]

///|
fn graphic_effect_list(
  previous : Ref?,
  kind : String,
  replacement : String,
) -> String raise @failure.Failure {
  let xml = StringBuilder()
  xml <+ "<a:effectLst xmlns:a=\"\{drawing_uri}\">"
  let children = previous.map(custom_geometry_children).unwrap_or([])
  if previous is Some(list) {
    let source = source_xml(list)
    guard list.node.attributes.is_empty() &&
      list.node.text.trim().is_empty() &&
      !source.contains("<!--") &&
      !source.contains("<?") &&
      children.all(child => {
        child.node.uri == drawing_uri &&
        graphic_effect_order.contains(child.node.name)
      }) &&
      graphic_effect_order.all(name => {
        children.filter(child => child.node.name == name).length() <= 1
      }) else {
      @failure.reject(
        "protected-content", "Extended effect lists are protected",
      )
    }
  }
  for name in graphic_effect_order {
    if name == kind {
      xml.write_string(replacement)
    } else if children.iter().find_first(child => child.node.name == name)
      is Some(child) {
      xml.write_string(diagram_markup(child))
    }
  }
  xml <+ "</a:effectLst>"
  xml.to_string()
}

///|
fn Session::graphic_effect_reason(
  self : Session,
  object : Object,
) -> String raise @failure.Failure {
  guard (object.kind == "shape" || object.kind == "image") &&
    !line_shape(object.preset) &&
    object.geometry is Some(_) &&
    object.source.child("spPr", uri=presentation_uri) is Some(properties) else {
    return "Effects require a closed shape or picture"
  }
  let reason = self.appearance_reason(object)
  if !reason.is_empty() {
    return reason
  }
  if properties.child("effectDag") is Some(_) {
    "Effect collections are protected"
  } else {
    ""
  }
}

///|
fn Object::can_soften_edges(self : Object) -> Bool {
  self.can_soften_picture() ||
  (
    self.image is None &&
    self.gradient is None &&
    !self.fill.is_empty() &&
    self.stroke.is_empty()
  )
}

///|
fn Object::can_soften_picture(self : Object) -> Bool {
  self.image
  .map(key => {
    let part = raster_source_key(key).to_lower()
    [".png", ".jpg", ".jpeg", ".tif", ".tiff"].any(ext => part.has_suffix(ext))
  })
  .unwrap_or(false) &&
  self.tile is None &&
  self.image_rotates_with_shape()
}

///|
fn Object::soft_picture_primitive(
  self : Object,
  geometry : Geometry,
) -> @layout.PositionedPrimitive? raise @failure.Failure {
  let effect = self.effects.bind(e => e.soft)
  guard effect is Some(effect) &&
    effect.image is Some({ mask: SoftPicture(_, _, _), .. }) else {
    return None
  }
  effect.primitive(geometry)
}

///|
fn Session::graphic_effect_query(
  self : Session,
  object : Object,
) -> Json raise @failure.Failure {
  let effects = object.effects
  fn mask(value : OuterShadow?) -> Json {
    value
    .map(effect => {
      Json(GraphicEffectSettings::{
        radius: effect.blur,
        color: effect.color,
        opacity: effect.alpha,
        distance: effect.distance,
        direction: effect.direction,
      })
    })
    .unwrap_or(Json::null())
  }
  let reflection = effects
    .bind(e => e.reflection)
    .map(effect => {
      Json(GraphicEffectSettings::{
        radius: 0,
        color: "",
        opacity: effect.start,
        distance: effect.distance,
        direction: effect.direction,
      })
    })
    .unwrap_or(Json::null())
  {
    "reason": self.graphic_effect_reason(object),
    "softEdgeAllowed": object.can_soften_edges(),
    "glow": mask(effects.bind(e => e.glow)),
    "innerShdw": mask(effects.bind(e => e.inner)),
    "outerShdw": mask(object.shadow),
    "softEdge": mask(effects.bind(e => e.soft)),
    "reflection": reflection,
  }
}

///|
fn Session::edit_graphic_effect(
  self : Session,
  kind : String,
  value : GraphicEffectSettings?,
) -> Json raise @failure.Failure {
  guard graphic_effect_order.contains(kind) &&
    self.selection.mode == "object" &&
    !self.selection.objects.is_empty() else {
    @failure.reject(
      "invalid-operation", "Select shapes or pictures and an effect",
    )
  }
  let markup = value
    .map(settings => graphic_effect_markup(kind, settings))
    .unwrap_or("")
  let current = self.current()
  let changes : Array[@xml.SourceChange] = []
  for id in self.selection.objects {
    let object = current.object(id)
    let reason = self.graphic_effect_reason(object)
    guard reason.is_empty() else {
      @failure.reject("protected-content", reason)
    }
    guard kind != "softEdge" || value is None || object.can_soften_edges() else {
      @failure.reject(
        "protected-content", "Soft edges require a stretched raster picture or solid unstroked shape",
      )
    }
    let properties = object.source.child("spPr", uri=presentation_uri).unwrap()
    let old = properties.child("effectLst", uri=drawing_uri)
    if old is None && value is None {
      continue
    }
    changes.push(
      paint_child_change(
        properties,
        old.map(list => list.node),
        graphic_effect_list(old, kind, markup),
        ["scene3d", "sp3d", "extLst"],
      ),
    )
  }
  if changes.is_empty() {
    return self.query()
  }
  let (updated, edit) = self.prepare(current, changes)
  for id in self.selection.objects {
    let target = updated.object(id)
    guard target.diagnostic.is_empty() else {
      @failure.reject("protected-content", target.diagnostic)
    }
  }
  self.commit(updated, edit, self.selection)
  self.query()
}
