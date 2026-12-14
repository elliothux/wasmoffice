///|
fn picture_duotone(
  theme : Theme,
  blip : Ref,
) -> Array[Array[Double]] raise @failure.Failure {
  let nodes = blip.tree.children
    .get(blip.node.id)
    .unwrap_or([])
    .filter(n => n.uri == drawing_uri && n.name == "duotone")
  guard nodes.length() <= 1 else {
    @failure.reject("unsupported-style", "Duplicate picture duotone")
  }
  guard nodes is [node] else { return [] }
  let colors = blip.tree.children.get(node.id).unwrap_or([])
  guard node.attributes.is_empty() &&
    node.text.trim().is_empty() &&
    colors.length() == 2 else {
    @failure.reject("unsupported-style", "Picture duotone requires two colors")
  }
  colors.map(color => {
    guard color.uri == drawing_uri &&
      ["srgbClr", "schemeClr", "prstClr", "sysClr"].contains(color.name) &&
      color.text.trim().is_empty() &&
      color.attributes.all(a => {
        a.uri.is_empty() &&
        (a.name == "val" || (color.name == "sysClr" && a.name == "lastClr"))
      }) else {
      @failure.reject("unsupported-style", "Unsupported picture duotone color")
    }
    let (value, alpha) = color_value_rgba(theme, {
      tree: blip.tree,
      node: color,
    })
    guard alpha == 1 else {
      @failure.reject(
        "unsupported-style", "Picture duotone requires opaque colors",
      )
    }
    hex_color(value).map(v => (v * 255).round())
  })
}

///|
fn duotone_paint(
  color : String,
  colors : Array[Array[Double]],
) -> String raise @failure.Failure {
  if color.is_empty() || colors.is_empty() {
    return color
  }
  let rgb = hex_color(color).map(v => (v * 255).round())
  // LibreOffice BitmapDuoToneFilter uses integer luminance and two truncated components.
  let luminance = ((rgb[0] * 76 + rgb[1] * 151 + rgb[2] * 29) / 256).floor()
  rgb_hex(
    Array::makei(3, i => {
      (
        (colors[0][i] * (255 - luminance) / 255).floor() +
        (colors[1][i] * luminance / 255).floor()
      ) /
      255
    }),
  )
}

///|
priv enum PictureMetafileFormat {
  Emf
  Wmf
}

///|
fn picture_metafile_format(content_type : String?) -> PictureMetafileFormat? {
  match content_type {
    Some("image/wmf") | Some("image/x-wmf") => Some(Wmf)
    Some("image/x-emf") | Some("image/emf") => Some(Emf)
    _ => None
  }
}

///|
fn PictureMetafileFormat::decode(
  self : PictureMetafileFormat,
  bytes : Bytes,
) -> @layout.Metafile raise @failure.Failure {
  let file = match self {
    Emf => {
      guard bytes.length() < 44 || @image.has_emf_signature(bytes) else {
        @failure.reject(
          "invalid-emf-signature", "PPTX EMF picture has an invalid format signature",
        )
      }
      @image.read_emf(bytes)
    }
    Wmf => @image.read_wmf(bytes)
  }
  guard file.image_keys().is_empty() else {
    @failure.reject(
      "unsupported-image", "PPTX metafile bitmaps require resource exposure",
    )
  }
  file
}

///|
fn read_picture_metafile(
  opc : @opc.Package,
  frame : Object,
  theme : Theme,
  parts : Map[String, @xml.Document],
  media : Map[String, Bytes],
  metafiles : Map[String, @layout.Metafile]?,
) -> Object raise @failure.Failure {
  guard frame.kind == "image" &&
    frame.source.node.name == "pic" &&
    frame.source.child("blipFill", uri=presentation_uri) is Some(fill) &&
    fill.child("blip") is Some(blip) &&
    blip.node.attribute("embed", uri=relationship_uri) is Some(embed) &&
    relationship_target(
      opc,
      frame.source.tree.part,
      embed,
      relationship_uri + "/image",
      parts,
    )
    is Some(target) else {
    return frame
  }
  guard picture_metafile_format(image_content_type(opc, target, parts))
    is Some(format) else {
    return frame
  }
  guard ["", "Unsupported or external image", "Unsupported picture effect"].contains(
      frame.diagnostic,
    ) &&
    frame.preset == "rect" &&
    frame.geometry is Some(geometry) &&
    frame.shadow.map(s => s.alpha == 0).unwrap_or(true) else {
    @failure.reject(
      "unsupported-style", "Unsupported metafile picture geometry or effects",
    )
  }
  let (_, crop, opacity, tile, insets) = shape_image_source(fill, duotone=true)
  guard insets.all(v => v == 0) && tile is None else {
    @failure.reject(
      "unsupported-style", "Metafile picture tile or insets require support",
    )
  }
  check_image_crop_bounds(geometry.width, geometry.height, crop)
  let colors = picture_duotone(theme, blip)
  let file = match metafiles.bind(cache => cache.get(target)) {
    Some(decoded) => decoded
    None => {
      // Keep this picture's read and decode limits local to the object.
      let decoded = format.decode(
        media.get(target).unwrap_or_else(() => opc.read(target)),
      ) catch {
        @failure.Failure(code="limit-exceeded", message~, part~, offset~) =>
          @failure.reject("unsupported-image", message, part~, offset~)
        error => raise error
      }
      if metafiles is Some(cache) {
        cache[target] = decoded
      }
      decoded
    }
  }
  let styled = if colors.is_empty() && opacity == 1 {
    file
  } else {
    let commands = file.commands.map(command => {
      match command {
        @layout.Vector(path, fill, stroke, width, pen, clip) =>
          @layout.Vector(
            path,
            duotone_paint(fill, colors),
            duotone_paint(stroke, colors),
            width,
            {
              ..pen,
              fillAlpha: pen.fillAlpha * opacity,
              strokeAlpha: pen.strokeAlpha * opacity,
            },
            clip,
          )
        @layout.Label(label) if opacity == 1 =>
          @layout.Label({ ..label, color: duotone_paint(label.color, colors), })
        _ =>
          @failure.reject(
            "unsupported-style", "Metafile text opacity requires support",
          )
      }
    })
    @layout.Metafile::new(file.bounds, commands)
  }
  {
    ..frame,
    image: None,
    crop,
    metafile: Some(styled),
    opacity,
    diagnostic: "",
    approximate: false,
    read_only: if frame.read_only == frame.diagnostic {
      if frame.parent.is_empty() {
        ""
      } else {
        "Group members are read-only"
      }
    } else {
      frame.read_only
    },
    text_reason: "",
  }
}

///|
fn positioned_picture_metafile(
  file : @layout.Metafile,
  object : Object,
  geometry : Geometry,
  probe : @layout.TextProbe,
  profile : Map[String, String],
) -> Array[@layout.PositionedPrimitive] raise @failure.Failure {
  let width = geometry.width
  let height = geometry.height
  let crop = object.crop
  let paint = file.positioned(width, height, probe, profile)
  // Duotone is a picture effect, so Canvas samples the recolored vector in its image frame.
  if object.source
    .child("blipFill", uri=presentation_uri)
    .bind(fill => fill.child("blip", uri=drawing_uri))
    .bind(blip => blip.child("duotone", uri=drawing_uri))
    is Some(_) &&
    paint.get(0) is Some(Clip(rect)) &&
    file.commands.all(command => command is @layout.Vector(_, _, _, _, _, _)) {
    paint[0] = ImageFrame(rect)
  }
  if crop.all(value => value == 0) {
    return paint
  }
  let sx = 1.0 / (1 - crop[0] - crop[2])
  let sy = 1.0 / (1 - crop[1] - crop[3])
  [
    Clip({ x: 0, y: 0, width, height, }),
    Transform({
      a: sx,
      b: 0,
      c: 0,
      d: sy,
      e: -crop[0] * width * sx,
      f: -crop[1] * height * sy,
    }),
    ..paint,
    Restore,
    Restore,
  ]
}
