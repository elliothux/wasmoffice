///|
fn Session::image_crop_shape(
  self : Session,
  preset : String,
) -> Json raise @failure.Failure {
  let object = self.selected_image(true)
  guard object.image is Some(_) &&
    object.metafile is None &&
    supported_shape(preset) &&
    !line_shape(preset) else {
    @failure.reject(
      "invalid-operation", "Shape crop requires a raster picture and a closed preset",
    )
  }
  let properties = object.source.child("spPr", uri=presentation_uri).unwrap()
  let locks = object.source
    .child("nvPicPr", uri=presentation_uri)
    .bind(nv => nv.child("cNvPicPr", uri=presentation_uri))
    .bind(nv => nv.child("picLocks"))
  if locks is Some(locks) && flag(locks.node, "noChangeShapeType") {
    @failure.reject("protected-content", "Picture shape is locked")
  }
  if object.preset == preset {
    return self.query()
  }
  let child = properties.child(
    if object.preset == "custom" {
      "custGeom"
    } else {
      "prstGeom"
    },
  )
  if child is Some(child) {
    let xml = source_xml(child)
    guard object.diagnostic.is_empty() &&
      !xml.contains("<!--") &&
      !xml.contains("<?") else {
      @failure.reject(
        "protected-content", "Retained picture geometry is protected",
      )
    }
  }
  let changes = [
    paint_child_change(
      properties,
      child.map(node => node.node),
      "<a:prstGeom xmlns:a=\"\{drawing_uri}\" prst=\"\{preset}\"><a:avLst/></a:prstGeom>",
      properties.tree.children
      .get(properties.node.id)
      .unwrap_or([])
      .filter(node => node.name != "xfrm")
      .map(node => node.name),
    ),
  ]
  let (slide, edit) = self.prepare(self.current(), changes)
  let candidate = slide.object(object.id)
  guard candidate.diagnostic.is_empty() else {
    @failure.reject("unsupported-geometry", candidate.diagnostic)
  }
  self.commit(slide, edit, self.selection)
  self.query()
}

///|
fn PictureRecolor::markup(
  self : PictureRecolor,
) -> String raise @failure.Failure {
  match self {
    Grayscale => "<a:grayscl xmlns:a=\"\{drawing_uri}\"/>"
    Luminance(bright, contrast) => {
      guard bright.abs() <= 100000 &&
        contrast.abs() <= 100000 &&
        bright >= -100000 &&
        contrast >= -100000 else {
        @failure.reject(
          "invalid-operation", "Picture brightness and contrast must be between -100000 and 100000",
        )
      }
      "<a:lum xmlns:a=\"\{drawing_uri}\" bright=\"\{bright}\" contrast=\"\{contrast}\"/>"
    }
    Bilevel(threshold) => {
      guard threshold >= 0 && threshold <= 100000 else {
        @failure.reject(
          "invalid-operation", "Black and white threshold must be between 0 and 100000",
        )
      }
      "<a:biLevel xmlns:a=\"\{drawing_uri}\" thresh=\"\{threshold}\"/>"
    }
    Duotone(dark, light) => {
      let dark = rgb_hex(hex_color(dark))
      let light = rgb_hex(hex_color(light))
      "<a:duotone xmlns:a=\"\{drawing_uri}\"><a:srgbClr val=\"\{dark}\"/><a:srgbClr val=\"\{light}\"/></a:duotone>"
    }
  }
}

///|
fn Session::recolor_picture(
  self : Session,
  effects : Array[PictureRecolor],
) -> Json raise @failure.Failure {
  guard effects.length() <= 8 &&
    effects.filter(effect => effect is Duotone(_, _)).length() <= 1 else {
    @failure.reject(
      "invalid-operation", "Picture recolor accepts up to eight effects and one duotone",
    )
  }
  let object = self.selected_image(false)
  let key = object.image.unwrap()
  let blip = object.source
    .child("blipFill", uri=presentation_uri)
    .unwrap()
    .child("blip")
    .unwrap()
  let source = source_xml(blip)
  guard !source.contains("<!--") && !source.contains("<?") else {
    @failure.reject(
      "protected-content", "Retained picture effect markup is protected",
    )
  }
  let existing = custom_geometry_children(blip).filter(ref_node => {
    ref_node.node.uri == drawing_uri && picture_recolor_name(ref_node.node.name)
  })
  if raster_effects(key) == effects && existing.length() == effects.length() {
    return self.query()
  }
  let markup = effects.map(effect => effect.markup()).join("")
  let changes = if existing.is_empty() {
    [paint_child_change(blip, None, markup, ["extLst"])]
  } else {
    existing.mapi((i, ref_node) => {
      paint_child_change(
        blip,
        Some(ref_node.node),
        if i == 0 {
          markup
        } else {
          ""
        },
        [],
      )
    })
  }
  let (slide, edit) = self.prepare(self.current(), changes)
  self.commit(slide, edit, self.selection)
  self.query()
}
