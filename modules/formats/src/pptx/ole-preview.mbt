///|
fn read_ole_preview(
  opc : @opc.Package,
  cache : SourceCache,
  frame : Object,
  parts : Map[String, @xml.Document],
  media : Map[String, Bytes],
) -> Object raise @failure.Failure {
  let data = frame.source.child("graphic").bind(g => g.child("graphicData"))
  guard frame.source.node.name == "graphicFrame" &&
    data is Some(data) &&
    data.node.attribute("uri") ==
    Some("http://schemas.openxmlformats.org/presentationml/2006/ole") else {
    return frame
  }
  guard frame.shadow.map(s => s.alpha == 0).unwrap_or(true) &&
    frame.geometry is Some(_) &&
    frame.diagnostic == "Unsupported object geometry: graphicFrame/rect" else {
    @failure.reject("unsupported-style", "Unsupported OLE preview frame")
  }
  let mc = "http://schemas.openxmlformats.org/markup-compatibility/2006"
  let container = if data.child("AlternateContent", uri=mc) is Some(alternate) {
    alternate
    .child("Fallback", uri=mc)
    .unwrap_or_error(
      @failure.Failure(
        code="unsupported-style",
        message="OLE preview requires a stored fallback",
        part=frame.source.tree.part,
        offset=-1,
      ),
    )
  } else {
    data
  }
  let object = container
    .child("oleObj", uri=presentation_uri)
    .unwrap_or_error(
      @failure.Failure(
        code="unsupported-style",
        message="Missing OLE preview object",
        part=frame.source.tree.part,
        offset=-1,
      ),
    )
  guard object.child("link", uri=presentation_uri) is Some(_) ||
    object.child("embed", uri=presentation_uri) is Some(_) else {
    @failure.reject("unsupported-style", "Unsupported OLE object source")
  }
  // Linked and embedded OLE payloads stay inert.
  let (target, picture_hidden) = if object.child("pic", uri=presentation_uri)
    is Some(picture) {
    (
      stored_ole_picture_target(opc, frame, picture, parts),
      picture
      .child("nvPicPr", uri=presentation_uri)
      .bind(node => node.child("cNvPr", uri=presentation_uri))
      .map(node => flag(node.node, "hidden"))
      .unwrap_or(false),
    )
  } else {
    (legacy_ole_picture_target(opc, cache, frame, object, parts), false)
  }
  let (image, metafile) = if picture_metafile_format(
      image_content_type(opc, target, parts),
    )
    is Some(format) {
    (
      None,
      Some(
        format.decode(media.get(target).unwrap_or_else(() => opc.read(target))),
      ),
    )
  } else {
    let reason = cache.embedded_raster_reason(
      opc,
      target,
      parts,
      media,
      unsupported="Unsupported stored OLE picture content type",
    )
    guard reason.is_empty() else {
      @failure.reject("unsupported-image", reason)
    }
    (Some(target), None)
  }
  let reason = "Stored OLE previews are read-only"
  {
    ..frame,
    hidden: frame.hidden || picture_hidden,
    kind: "ole",
    geometry_missing: false,
    image,
    metafile,
    diagnostic: "",
    approximate: false,
    read_only: if frame.read_only.is_empty() ||
      frame.read_only == frame.diagnostic {
      reason
    } else {
      frame.read_only
    },
    text_reason: reason,
  }
}

///|
fn stored_ole_picture_target(
  opc : @opc.Package,
  frame : Object,
  picture : Ref,
  parts : Map[String, @xml.Document],
) -> String raise @failure.Failure {
  let fill = picture
    .child("blipFill", uri=presentation_uri)
    .unwrap_or_error(
      @failure.Failure(
        code="unsupported-style",
        message="Missing OLE picture fill",
        part=frame.source.tree.part,
        offset=-1,
      ),
    )
  let shape = picture.child("spPr", uri=presentation_uri)
  guard shape is Some(shape) &&
    shape.node.attributes.all(a => {
      a.uri.is_empty() && a.name == "bwMode" && a.value == "auto"
    }) &&
    stored_ole_picture_shape(shape) &&
    shape.child("xfrm") is Some(transform) &&
    transform.node.attributes.is_empty() &&
    frame.source.child("xfrm", uri=presentation_uri) is Some(outer) else {
    @failure.reject(
      "unsupported-style", "OLE preview effects or transform require support",
    )
  }
  for (node, key) in [("off", "x"), ("off", "y"), ("ext", "cx"), ("ext", "cy")] {
    guard transform.child(node).bind(n => n.node.attribute(key)) ==
      outer.child(node).bind(n => n.node.attribute(key)) else {
      @failure.reject(
        "unsupported-style", "Separate OLE picture placement requires support",
      )
    }
  }
  guard shape.child("prstGeom").bind(p => p.node.attribute("prst")) ==
    Some("rect") &&
    fill.child("srcRect").map(ole_empty).unwrap_or(true) &&
    fill.child("tile") is None &&
    fill
    .child("stretch")
    .bind(s => s.child("fillRect"))
    .map(s => s.node.attributes.is_empty())
    .unwrap_or(false) else {
    @failure.reject(
      "unsupported-style", "OLE picture crop or geometry requires support",
    )
  }
  let blip = fill
    .child("blip")
    .unwrap_or_error(
      @failure.Failure(
        code="unsupported-style",
        message="Missing OLE picture data",
        part=frame.source.tree.part,
        offset=-1,
      ),
    )
  guard blip.tree.children
    .get(blip.node.id)
    .unwrap_or([])
    .all(node => {
      node.uri == drawing_uri &&
      node.name == "extLst" &&
      image_fallback_extensions({ tree: blip.tree, node, })
    }) &&
    blip.node.attributes.all(a => a.uri == relationship_uri && a.name == "embed") else {
    @failure.reject(
      "unsupported-style", "OLE picture effects or external source require support",
    )
  }
  relationship_target(
    opc,
    frame.source.tree.part,
    blip.node.attribute("embed", uri=relationship_uri).unwrap_or(""),
    relationship_uri + "/image",
    parts,
  ).unwrap_or_error(
    @failure.Failure(
      code="unsupported-style",
      message="OLE preview requires an internal image",
      part=frame.source.tree.part,
      offset=-1,
    ),
  )
}

///|
fn ole_empty(source : Ref) -> Bool {
  source.node.attributes.is_empty() &&
  source.node.text.trim().is_empty() &&
  source.tree.children.get(source.node.id).unwrap_or([]).is_empty()
}

///|
fn stored_ole_picture_shape(shape : Ref) -> Bool {
  let tree = shape.tree
  let nodes = tree.children.get(shape.node.id).unwrap_or([])
  let names : Set[String] = Set([])
  nodes.all(node => {
    guard node.uri == drawing_uri && !names.contains(node.name) else {
      return false
    }
    names.insert(node.name)
    let source = { tree, node, }
    match node.name {
      "xfrm" | "prstGeom" => true
      "noFill" | "effectLst" => ole_empty(source)
      "ln" =>
        node.attributes.is_empty() &&
        node.text.trim().is_empty() &&
        tree.children.get(node.id) is Some([fill]) &&
        fill.uri == drawing_uri &&
        fill.name == "noFill" &&
        ole_empty({ tree, node: fill, })
      "extLst" =>
        node.attributes.is_empty() &&
        node.text.trim().is_empty() &&
        tree.children
        .get(node.id)
        .unwrap_or([])
        .all(extension => {
          guard extension.uri == drawing_uri &&
            extension.name == "ext" &&
            tree.children.get(extension.id) is Some([hidden]) &&
            hidden.uri ==
            "http://schemas.microsoft.com/office/drawing/2010/main" else {
            return false
          }
          [
            ("hiddenFill", "{909E8E84-426E-40DD-AFC4-6F175D3DCCD1}"),
            ("hiddenLine", "{91240B29-F687-4F45-9708-019B960494DF}"),
            ("hiddenEffects", "{AF507438-7753-43E0-B8FC-AC1667EBCBE1}"),
          ].any(pair => {
            hidden.name == pair.0 &&
            extension.attribute("uri").map(value => value.to_upper()) ==
            Some(pair.1)
          })
        })
      _ => false
    }
  })
}
