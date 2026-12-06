///|
fn Session::text_frame_reason(self : Session, object : Object) -> String {
  if !object.text_reason.is_empty() {
    return object.text_reason
  }
  try {
    let slide = self.source_slide(object.source.tree.part)
    guard slide.read_only.is_empty() else { return slide.read_only }
    guard object.kind == "shape" &&
      (
        !object.parent.is_empty() ||
        object.source.node.parent == shape_tree(slide.tree).id
      ) else {
      return "Text frame editing requires a local shape"
    }
    guard object.source.child("txBody", uri=presentation_uri) is Some(body) else {
      return "Shape has no editable text frame"
    }
    if body.child("bodyPr") is Some(properties) {
      return text_fit_reason(properties)
    }
    ""
  } catch {
    @failure.Failure(message~, ..) => message
  }
}

///|
fn text_fit_reason(properties : Ref) -> String {
  let fits = properties.tree.children
    .get(properties.node.id)
    .unwrap_or([])
    .filter(node => {
      node.uri == drawing_uri &&
      ["noAutofit", "normAutofit", "spAutoFit"].contains(node.name)
    })
  guard fits.length() <= 1 else {
    return "Ambiguous text fit properties are protected"
  }
  for fit in fits {
    let source = source_xml({ tree: properties.tree, node: fit, })
    guard fit.text.trim().is_empty() &&
      !source.contains("<!--") &&
      !source.contains("<?") &&
      properties.tree.children.get(fit.id).unwrap_or([]).is_empty() &&
      fit.attributes.all(a => {
        a.uri.is_empty() &&
        fit.name == "normAutofit" &&
        ["fontScale", "lnSpcReduction"].contains(a.name)
      }) else {
      return "Unknown text fit properties are protected"
    }
  }
  ""
}

///|
fn frame_attribute_start(
  source : Ref,
  attribute : @xml.Attribute,
) -> Int32 raise @failure.Failure {
  let xml = source.tree.document.source()
  let mut end = attribute.start - 1
  while end > source.node.start &&
        [9, 10, 13, 32].contains(xml[end - 1].to_int()) {
    end -= 1
  }
  guard end > source.node.start && xml[end - 1] == 61 else {
    @failure.reject(
      "protected-content", "Cannot locate direct formatting attribute",
    )
  }
  end -= 1
  while end > source.node.start &&
        [9, 10, 13, 32].contains(xml[end - 1].to_int()) {
    end -= 1
  }
  let start = end - attribute.name.length()
  guard start >= source.node.start && xml[start:end] == attribute.name else {
    @failure.reject("protected-content", "Cannot locate direct formatting name")
  }
  start
}

///|
fn frame_opening(
  properties : Ref,
  values : Map[String, String],
  removed~ : Array[String] = [],
) -> String raise @failure.Failure {
  let source = source_xml(properties)
  let output = StringBuilder()
  let remaining = values.copy()
  let mut cursor = 0
  for attribute in properties.node.attributes {
    if attribute.uri.is_empty() && removed.contains(attribute.name) {
      output.write_view(
        source[cursor:frame_attribute_start(properties, attribute) -
        properties.node.start],
      )
      cursor = attribute.end + 1 - properties.node.start
      continue
    }
    if attribute.uri.is_empty() && values.get(attribute.name) is Some(value) {
      output.write_string(
        source[cursor:attribute.start - properties.node.start].to_owned(),
      )
      output.write_string(value)
      cursor = attribute.end - properties.node.start
      remaining.remove(attribute.name)
    }
  }
  output.write_string(
    source[cursor:properties.node.opening_end -
    properties.node.start -
    (if properties.node.empty { 2 } else { 1 })].to_owned(),
  )
  for name, value in remaining {
    output.write_string(" \{name}=\"\{value}\"")
  }
  output.to_string() + ">"
}

///|
fn Session::frame_objects(
  self : Session,
  change : ObjectEdit,
  probe : @layout.TextProbe,
  profile : Map[String, String],
) -> Array[@xml.SourceChange] raise @failure.Failure {
  guard !self.selection.objects.is_empty() else {
    @failure.reject("invalid-operation", "Select a text frame first")
  }
  let full_columns = change is TextColumns(_, _, _)
  let change = match change {
    TextInsets(left, top, right, bottom) =>
      TextInsetsPatch(Some(left), Some(top), Some(right), Some(bottom))
    TextColumns(count, gap, rtl) =>
      TextColumnsPatch(Some(count), Some(gap), Some(rtl))
    _ => change
  }
  let values : Map[String, String] = Map([])
  match change {
    TextInsetsPatch(left, top, right, bottom) => {
      for
        (key, value) in [
          ("lIns", left),
          ("tIns", top),
          ("rIns", right),
          ("bIns", bottom),
        ] {
        guard value is Some(value) else { continue }
        guard !value.is_nan() && !value.is_inf() && value >= 0 && value <= 14400 else {
          @failure.reject(
            "invalid-operation", "Text margins must be within 0 and 14400 points",
          )
        }
        values[key] = (value * 12700).round().to_int64().to_string()
      }
      guard !values.is_empty() else {
        @failure.reject("invalid-operation", "Specify at least one text margin")
      }
    }
    TextAnchor(anchor) => {
      guard ["t", "ctr", "b"].contains(anchor) else {
        @failure.reject("invalid-operation", "Unknown text anchor")
      }
      values["anchor"] = anchor
    }
    TextWrap(wrap) => values["wrap"] = if wrap { "square" } else { "none" }
    TextUpright(upright) => values["upright"] = if upright { "1" } else { "0" }
    TextDirection(direction) => {
      guard ["horz", "vert", "vert270"].contains(direction) else {
        @failure.reject("invalid-operation", "Unsupported text direction")
      }
      values["vert"] = direction
    }
    TextRotation(angle) => {
      guard !angle.is_nan() && !angle.is_inf() && angle >= -360 && angle <= 360 else {
        @failure.reject(
          "invalid-operation", "Text rotation must be within -360 and 360 degrees",
        )
      }
      values["rot"] = (angle * 60000).round().to_int64().to_string()
    }
    TextColumnsPatch(count, gap, rtl) => {
      guard count.map(value => value >= 1 && value <= 16).unwrap_or(true) &&
        gap
        .map(value => {
          !value.is_nan() && !value.is_inf() && value >= 0 && value <= 14400
        })
        .unwrap_or(true) else {
        @failure.reject(
          "invalid-operation", "Text columns require 1 to 16 columns and a finite gap within 0 and 14400 points",
        )
      }
      if count is Some(count) {
        values["numCol"] = count.to_string()
        if full_columns && count > 1 {
          values["wrap"] = "square"
        }
      }
      if gap is Some(gap) {
        values["spcCol"] = (gap * 12700).round().to_int64().to_string()
      }
      if rtl is Some(rtl) {
        values["rtlCol"] = if rtl { "1" } else { "0" }
      }
      guard !values.is_empty() else {
        @failure.reject(
          "invalid-operation", "Specify at least one text column property",
        )
      }
    }
    TextFit(fit) => {
      guard ["none", "shrink", "resize"].contains(fit) else {
        @failure.reject("invalid-operation", "Unknown text fit mode")
      }
    }
    _ => @failure.reject("invalid-operation", "Unknown text frame edit")
  }
  let changes : Array[@xml.SourceChange] = []
  for id in self.selection.objects {
    let object = self.current().object(id)
    let reason = self.text_frame_reason(object)
    guard reason.is_empty() else {
      @failure.reject("protected-content", reason)
    }
    let values = if change is TextColumnsPatch(Some(count), _, _) &&
      count > 1 &&
      !object.body.wrap {
      let wrapped = values.copy()
      wrapped["wrap"] = "square"
      wrapped
    } else {
      values
    }
    let body : Body = {
      left: values
      .get("lIns")
      .map(v => number(v, 0, 182880000) / 12700)
      .unwrap_or(object.body.left),
      top: values
      .get("tIns")
      .map(v => number(v, 0, 182880000) / 12700)
      .unwrap_or(object.body.top),
      right: values
      .get("rIns")
      .map(v => number(v, 0, 182880000) / 12700)
      .unwrap_or(object.body.right),
      bottom: values
      .get("bIns")
      .map(v => number(v, 0, 182880000) / 12700)
      .unwrap_or(object.body.bottom),
      anchor: values.get("anchor").unwrap_or(object.body.anchor),
      wrap: values
      .get("wrap")
      .map(value => value == "square")
      .unwrap_or(object.body.wrap),
      fit: if change is TextFit(fit) {
        fit
      } else {
        object.body.fit
      },
      fontScale: if change is TextFit(_) {
        None
      } else {
        object.body.fontScale
      },
      lineSpaceReduction: if change is TextFit(_) {
        0
      } else {
        object.body.lineSpaceReduction
      },
      firstLastSpacing: object.body.firstLastSpacing,
      clipHorizontal: object.body.clipHorizontal,
      clipVertical: object.body.clipVertical,
      columns: values
      .get("numCol")
      .map(value => number(value, 1, 16).to_int())
      .unwrap_or(object.body.columns),
      direction: values.get("vert").unwrap_or(object.body.direction),
      upright: values
      .get("upright")
      .map(value => value == "1")
      .unwrap_or(object.body.upright),
      rotation: values
      .get("rot")
      .map(v => number(v, -21600000, 21600000) / 60000)
      .unwrap_or(object.body.rotation),
      columnGap: values
      .get("spcCol")
      .map(v => number(v, 0, 182880000) / 12700)
      .unwrap_or(object.body.columnGap),
      rtlColumns: values
      .get("rtlCol")
      .map(value => value == "1")
      .unwrap_or(object.body.rtlColumns),
    }
    let target = { ..object, body, }
    let geometry = if body.fit == "resize" {
      resize_text_frame(target, probe, profile)
    } else {
      object.geometry.unwrap()
    }
    let (effective, frame, _) = target.text_plane(geometry)
    guard effective.left +
      effective.right +
      (body.columns - 1).to_double() * body.columnGap <
      frame.width &&
      effective.top + effective.bottom < frame.height else {
      @failure.reject("invalid-operation", "Text margins leave no usable frame")
    }
    let (_, scale, diagnostic, _) = fit_text(
      target,
      geometry,
      probe,
      profile,
      recalculate=true,
    )
    guard body.fit == "none" || diagnostic.is_empty() else {
      @failure.reject("layout-overflow", diagnostic)
    }
    let tx = object.source.child("txBody", uri=presentation_uri).unwrap()
    let properties = tx.child("bodyPr")
    let fit = properties.bind(p => {
      p.tree.children
      .get(p.node.id)
      .unwrap_or([])
      .iter()
      .find_first(node => {
        node.uri == drawing_uri &&
        ["noAutofit", "normAutofit", "spAutoFit"].contains(node.name)
      })
    })
    let replace_fit = body.fit == "shrink" || change is TextFit(_)
    let fit_markup = if body.fit == "shrink" {
      "<a:normAutofit xmlns:a=\"\{drawing_uri}\" fontScale=\"\{(scale * 100000).floor().to_int()}\" lnSpcReduction=\"\{normal_fit_reduction(scale)}\"/>"
    } else if body.fit == "resize" {
      "<a:spAutoFit xmlns:a=\"\{drawing_uri}\"/>"
    } else {
      "<a:noAutofit xmlns:a=\"\{drawing_uri}\"/>"
    }
    let markup = if properties is Some(p) {
      let source = p.tree.document.source()
      let next = p.tree.children
        .get(p.node.id)
        .unwrap_or([])
        .iter()
        .find_first(node => {
          node.uri == drawing_uri &&
          ["scene3d", "sp3d", "flatTx", "extLst"].contains(node.name)
        })
      let inner = if p.node.empty {
        ""
      } else if replace_fit && fit is Some(fit) {
        source[p.node.opening_end:fit.start].to_owned() +
        fit_markup +
        source[fit.end:p.node.closing_start].to_owned()
      } else if replace_fit && fit is None && next is Some(next) {
        source[p.node.opening_end:next.start].to_owned() +
        fit_markup +
        source[next.start:p.node.closing_start].to_owned()
      } else {
        source[p.node.opening_end:p.node.closing_start].to_owned()
      }
      frame_opening(p, values) +
      inner +
      (if replace_fit && fit is None && next is None { fit_markup } else { "" }) +
      "</\{p.node.qualified}>"
    } else {
      let attributes = values
        .iter()
        .map(pair => " \{pair.0}=\"\{pair.1}\"")
        .collect()
        .join("")
      "<a:bodyPr xmlns:a=\"\{drawing_uri}\"\{attributes}>\{if replace_fit { fit_markup } else { "" }}</a:bodyPr>"
    }
    if body.fit == "resize" {
      changes.append(resized_frame_changes(object, geometry))
    }
    if properties is Some(p) && markup == source_xml(p) {
      continue
    }
    changes.push(
      if properties is None && tx.node.empty {
        insertion(tx.node, markup)
      } else {
        {
          node: tx.node.id,
          offset: properties
          .map(p => p.node.start)
          .unwrap_or(tx.node.opening_end) -
          tx.node.start,
          length: properties.map(p => p.node.end - p.node.start).unwrap_or(0),
          xml: markup,
        }
      },
    )
  }
  changes
}
