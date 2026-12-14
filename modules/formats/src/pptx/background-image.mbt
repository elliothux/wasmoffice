///|
fn Session::image_content(
  self : Session,
  key : String,
) -> Bytes raise @failure.Failure {
  if key.has_prefix("#shadow:") {
    return self.shadow_png(key)
  }
  let source = raster_source_key(key)
  self.media.get(source).unwrap_or_else(() => self.opc.read(source))
}

///|
fn background_image_properties(
  properties : Ref,
  image : Ref,
) -> Unit raise @failure.Failure {
  guard properties.tree.children
    .get(properties.node.id)
    .unwrap_or([])
    .all(node => {
      node.id == image.node.id ||
      (
        node.uri == drawing_uri &&
        node.name == "effectLst" &&
        node.attributes.is_empty() &&
        node.text.trim().is_empty() &&
        properties.tree.children.get(node.id).unwrap_or([]).is_empty()
      )
    }) else {
    @failure.reject(
      "unsupported-style", "Unsupported image background properties",
    )
  }
}

///|
fn background_image_source(slide : Slide) -> Ref? raise @failure.Failure {
  let tree = slide.tree
  let container = tree.required(
    tree.document.nodes()[0].id,
    "cSld",
    uri=presentation_uri,
  )
  tree
  .one(container.id, "bg", uri=presentation_uri)
  .bind(bg => tree.one(bg.id, "bgPr", uri=presentation_uri))
  .bind(p => tree.one(p.id, "blipFill"))
  .map(node => { tree, node, })
}

///|
fn Session::set_background_image_format(
  self : Session,
  part : String,
  mode : String,
  crop : Array[Double],
  opacity : Double,
) -> Json raise @failure.Failure {
  check_image_fill_mode(mode)
  let crop = normalized_image_crop(crop)
  let opacity = image_opacity_amount(opacity).to_double() / 100000
  let slide = self.source_slide(part)
  let reason = self.background_reason(slide)
  guard reason.is_empty() else { @failure.reject("protected-content", reason) }
  let background = slide.background
  guard background is Picture(key, _, _, _, _) else {
    @failure.reject(
      "invalid-operation", "Set a picture background before changing its format",
    )
  }
  self.write_image(
    self.image_content(key),
    None,
    background=Some(part),
    mode~,
    background_format=Some((crop, opacity)),
  )
}

///|
fn Session::set_background_image_insets(
  self : Session,
  part : String,
  values : Array[Double],
) -> Json raise @failure.Failure {
  let insets = normalized_image_insets(values)
  guard self.source_slide(part).background is Picture(key, crop, _, None, _) else {
    @failure.reject(
      "invalid-operation", "Image destination insets require a stretched background",
    )
  }
  check_image_crop_bounds(self.width, self.height, crop, insets~)
  self.write_image(
    self.image_content(key),
    None,
    background=Some(part),
    background_insets=Some(insets),
  )
}

///|
fn Slide::image_keys(
  self : Slide,
  visible_only~ : Bool = false,
) -> Array[String] {
  let keys = if self.background is Picture(key, _, _, _, _) {
    [key]
  } else {
    []
  }
  for object in self.objects {
    if visible_only && object.hidden {
      continue
    }
    let paragraphs = if object.table is Some(table) {
      object.paragraphs +
      table.rows
      .map(row => row.cells.map(cell => cell.paragraphs).flatten())
      .flatten()
    } else {
      object.paragraphs
    }
    for paragraph in paragraphs {
      if paragraph.picture is Some((key, _)) && !keys.contains(key) {
        keys.push(key)
      }
      for run in paragraph.runs {
        if run.paint.bind(paint => paint.fill) is Some(Picture(key, _, _, _, _)) &&
          !keys.contains(key) {
          keys.push(key)
        }
      }
    }
    if object.shadow is Some(shadow) &&
      shadow.image is Some(image) &&
      !keys.contains(image.key) {
      keys.push(image.key)
    }
    if object.effects is Some(effects) {
      for effect in effects.masks() {
        if effect.image is Some(image) && !keys.contains(image.key) {
          keys.push(image.key)
        }
      }
    }
    if object.image is Some(key) && !keys.contains(key) {
      keys.push(key)
    }
  }
  keys
}

///|
fn background_change(
  original : Slide,
  fill : String?,
) -> @xml.SourceChange raise @failure.Failure {
  let tree = original.tree
  let container = tree.required(
    tree.document.nodes()[0].id,
    "cSld",
    uri=presentation_uri,
  )
  let background = tree.one(container.id, "bg", uri=presentation_uri)
  let markup = if fill is Some(fill) {
    let bw = background
      .bind(bg => bg.attribute("bwMode"))
      .map(v => " bwMode=\"\{xml_attribute(v)}\"")
      .unwrap_or("")
    let shade = background
      .bind(bg => tree.one(bg.id, "bgPr", uri=presentation_uri))
      .bind(p => p.attribute("shadeToTitle"))
      .map(v => " shadeToTitle=\"\{xml_attribute(v)}\"")
      .unwrap_or("")
    "<p:bg xmlns:p=\"\{presentation_uri}\" xmlns:a=\"\{drawing_uri}\"\{bw}><p:bgPr\{shade}>\{fill}</p:bgPr></p:bg>"
  } else {
    ""
  }
  {
    node: container.id,
    offset: background.map(bg => bg.start).unwrap_or(container.opening_end) -
    container.start,
    length: background.map(bg => bg.end - bg.start).unwrap_or(0),
    xml: markup,
  }
}

///|
pub fn Session::image_keys(
  self : Session,
  all : Bool,
  hidden : Bool,
) -> Array[String] raise @failure.Failure {
  self.check()
  let keys : Array[String] = []
  let seen : Set[String] = Set([])
  for slide in (if all { self.slides } else { [self.current()] }) {
    if !all || hidden || !slide.hidden {
      for key in slide.image_keys(visible_only=true) {
        if !seen.contains(key) {
          seen.insert(key)
          keys.push(key)
        }
      }
    }
  }
  keys
}
