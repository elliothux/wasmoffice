///|
fn clipboard_source_change(source : Ref, markup : String) -> @xml.SourceChange {
  let parent = source.tree.nodes[source.node.parent]
  {
    node: parent.id,
    offset: source.node.start - parent.start,
    length: source.node.end - source.node.start,
    xml: markup,
  }
}

///|
fn check_clipboard_object(object : Object) -> Unit raise @failure.Failure {
  guard object.metafile is None else {
    @failure.reject(
      "protected-content", "Metafile pictures require portable resource copying support",
    )
  }
  guard ["shape", "image", "group", "table", "chart"].contains(object.kind) &&
    object.geometry is Some(_) &&
    ["", "Group members are read-only"].contains(object.read_only) &&
    object.diagnostic.is_empty() &&
    (object.paragraphs.is_empty() || object.text_reason.is_empty()) &&
    object.media
    .map(media => media.reason.is_empty() && object.image is Some(_))
    .unwrap_or(true) else {
    @failure.reject(
      "protected-content", "Object clipboard requires supported local shapes pictures tables charts media or groups",
    )
  }
  let paragraphs = object.table
    .map(table => {
      table.rows
      .map(row => row.cells.map(cell => cell.paragraphs).flatten())
      .flatten()
    })
    .unwrap_or(object.paragraphs)
  for paragraph in paragraphs {
    guard paragraph.runs.all(run => {
      run.math is None &&
      run.date_field is None &&
      run.source.map(s => ["r", "br"].contains(s.node.name)).unwrap_or(true)
    }) else {
      @failure.reject(
        "protected-content", "Object fields and equations require portable object support",
      )
    }
  }
}

///|
fn clipboard_line_markup(object : Object) -> String {
  let join = if object.join == "miter" {
    "<a:miter lim='\{(object.miter*100000).round().to_int64()}'/>"
  } else {
    "<a:\{object.join}/>"
  }
  let ends = [("headEnd", object.ends.0), ("tailEnd", object.ends.1)]
    .map(pair => {
      let (name, end) = pair
      "<a:\{name} type='\{end.kind}' w='\{end.width}' len='\{end.length}'/>"
    })
    .join("")
  let paint = paint_markup(
    if object.stroke.is_empty() {
      None
    } else {
      Some(object.stroke)
    },
    opacity=object.stroke_alpha,
  )
  "<a:ln xmlns:a='\{drawing_uri}' w='\{(object.line_width*12700).round().to_int64()}' cap='\{object.cap}'>\{paint}\{object.dash.markup()}\{join}\{ends}</a:ln>"
}

///|
fn Session::clipboard_theme(
  self : Session,
  tree : Tree,
) -> Theme raise @failure.Failure {
  let layers = [tree]
  let parent = if tree.document.nodes()[0].name == "sld" {
    let path = slide_layout(self.opc, tree.part, self.parts).unwrap()
    let layout = load_tree(self.opc, self.cache, path, parts=self.parts)
    layers.push(layout)
    layout
  } else {
    tree
  }
  let master = if parent.document.nodes()[0].name == "sldMaster" {
    parent
  } else {
    let path = relation(self.opc, parent.part, "slideMaster", parts=self.parts).unwrap()
    load_tree(self.opc, self.cache, path, parts=self.parts)
  }
  if master.part != parent.part {
    layers.push(master)
  }
  let path = relation(self.opc, master.part, "theme", parts=self.parts).unwrap()
  read_theme(load_tree(self.opc, self.cache, path, parts=self.parts), layers)
}

///|
fn clipboard_group_fill(
  object : Object,
  theme : Theme,
  retain_group_fill : Bool,
) -> @xml.SourceChange? raise @failure.Failure {
  guard object.source.group_fill() is Some(declaration) else { return None }
  let inherited = declaration.node.name == "grpFill"
  if (inherited && retain_group_fill) || declaration.node.name == "noFill" {
    return None
  }
  let source = if inherited {
    object.source.inherited_group_fill()
  } else {
    Some(declaration)
  }
  let markup = if source is Some(source) && source.node.name == "solidFill" {
    guard !source_xml(source).contains("<![CDATA[") else {
      @failure.reject(
        "protected-content", "Annotated group fills require portable copying support",
      )
    }
    let (color, alpha) = color_rgba(theme, source)
    paint_markup(Some(color), opacity=alpha)
  } else {
    paint_markup(None)
  }
  Some(clipboard_source_change(declaration, markup))
}

///|
fn clipboard_object_style(
  object : Object,
  image_link : String?,
  retain_group_fill : Bool,
) -> Array[@xml.SourceChange] raise @failure.Failure {
  if object.image is Some(key) && raster_source_key(key) != key {
    @failure.reject(
      "protected-content", "Picture duotone is protected during portable copying",
    )
  }
  let changes = []
  let source = object.source
  if source.child("style", uri=presentation_uri) is Some(style) {
    changes.push(clipboard_source_change(style, ""))
  }
  let props = source.child("spPr", uri=presentation_uri).unwrap()
  let inherited = object.group_fill_reference()
  let fill = if object.kind == "image" ||
    (retain_group_fill && inherited is Some(_)) {
    None
  } else if image_link is Some(id) {
    Some(
      image_fill_markup(
        id,
        object.opacity,
        object.crop,
        object.tile,
        insets=object.insets,
        rotation_attribute=object.image_rotation_attribute(),
      ),
    )
  } else if object.gradient is Some(gradient) {
    Some(gradient.markup())
  } else {
    Some(
      paint_markup(
        if object.fill.is_empty() {
          None
        } else {
          Some(object.fill)
        },
        opacity=object.fill_alpha,
      ),
    )
  }
  if fill is Some(markup) {
    let previous = paint_fill(props)
    if previous is Some(node) {
      guard !source_xml({ tree: props.tree, node, }).contains("<!--") else {
        @failure.reject(
          "protected-content", "Annotated object paints require portable copying support",
        )
      }
    }
    if inherited is Some(_) && object.fill_source is Some((source, _)) {
      guard !source_xml(source).contains("<![CDATA[") else {
        @failure.reject(
          "protected-content", "Annotated group fills require portable copying support",
        )
      }
    }
    changes.push(
      paint_child_change(props, previous, markup, [
        "ln", "effectLst", "effectDag", "scene3d", "sp3d", "extLst",
      ]),
    )
    if flag(source.node, "useBgFill") {
      changes.push(attribute_change(source, "useBgFill", "0"))
    }
  }
  let line = props.child("ln")
  guard line
    .map(p => !source_xml(p).contains("<!--") && !source_xml(p).contains("<?"))
    .unwrap_or(true) else {
    @failure.reject(
      "protected-content", "Annotated borders require portable copying support",
    )
  }
  changes.push(
    paint_child_change(
      props,
      line.map(p => p.node),
      clipboard_line_markup(object),
      ["effectLst", "effectDag", "scene3d", "sp3d", "extLst"],
    ),
  )
  if object.shadow is Some(shadow) {
    guard props
      .child("effectLst")
      .map(effect => {
        let xml = source_xml(effect)
        !xml.contains("<!--") && !xml.contains("<?")
      })
      .unwrap_or(true) else {
      @failure.reject(
        "protected-content", "Annotated outer shadows require portable copying support",
      )
    }
    let inner = props
      .child("effectLst")
      .bind(effect => effect.child("innerShdw"))
      .map(source_xml)
      .unwrap_or("")
    changes.push(
      paint_child_change(
        props,
        props.child("effectLst").map(p => p.node),
        shadow.markup().replace(old="<a:outerShdw", new=inner + "<a:outerShdw"),
        ["effectDag", "scene3d", "sp3d", "extLst"],
      ),
    )
  }
  if object.kind == "image" && image_link is Some(id) {
    let picture = source.child("blipFill", uri=presentation_uri).unwrap()
    guard !source_xml(picture).contains("<!--") &&
      !source_xml(picture).contains("<?") else {
      @failure.reject(
        "protected-content", "Annotated image bindings require portable copying support",
      )
    }
    let markup = image_fill_markup(
        id,
        object.opacity,
        object.crop,
        object.tile,
        insets=object.insets,
        rotation_attribute=object.image_rotation_attribute(),
      )
      .replace(
        old="<a:blipFill",
        new="<p:blipFill xmlns:p='\{presentation_uri}'",
      )
      .replace(old="</a:blipFill>", new="</p:blipFill>")
    changes.push(clipboard_source_change(picture, markup))
  }
  if placeholder_node(source) is Some(ph) {
    changes.push(clipboard_source_change(ph, ""))
  }
  changes.append(
    clipboard_body_style(
      source,
      object.body,
      object.paragraphs,
      presentation_uri,
    ),
  )
  changes
}

///|
fn clipboard_body_style(
  source : Ref,
  settings : Body,
  paragraphs : Array[TextParagraph],
  uri : String,
) -> Array[@xml.SourceChange] raise @failure.Failure {
  let changes = []
  if source.child("txBody", uri~) is Some(body) {
    let attrs : Map[String, String] = {
      "lIns": (settings.left * 12700).round().to_int64().to_string(),
      "rIns": (settings.right * 12700).round().to_int64().to_string(),
      "tIns": (settings.top * 12700).round().to_int64().to_string(),
      "bIns": (settings.bottom * 12700).round().to_int64().to_string(),
      "anchor": settings.anchor,
      "vert": settings.direction,
      "rot": (settings.rotation * 60000).round().to_int64().to_string(),
      "upright": if settings.upright {
        "1"
      } else {
        "0"
      },
      "numCol": settings.columns.to_string(),
      "spcCol": (settings.columnGap * 12700).round().to_int64().to_string(),
      "rtlCol": if settings.rtlColumns {
        "1"
      } else {
        "0"
      },
      "wrap": if settings.wrap {
        "square"
      } else {
        "none"
      },
    }
    let properties = body.child("bodyPr")
    let markup = if properties is Some(p) {
      frame_opening(p, attrs) +
      (if p.node.empty {
        ""
      } else {
        p.tree.document.source()[p.node.opening_end:p.node.closing_start].to_owned()
      }) +
      "</\{p.node.qualified}>"
    } else {
      "<a:bodyPr xmlns:a='\{drawing_uri}' " +
      attrs.iter().map(pair => pair.0 + "='" + pair.1 + "'").join(" ") +
      "/>"
    }
    changes.push(
      paint_child_change(body, properties.map(p => p.node), markup, [
        "lstStyle", "p",
      ]),
    )
    for paragraph in paragraphs {
      let props = paragraph.source.child("pPr")
      changes.push(
        paint_child_change(
          paragraph.source,
          props.map(p => p.node),
          clipboard_paragraph_properties(paragraph, properties=props),
          ["r", "br", "endParaRPr"],
        ),
      )
      for run in paragraph.runs {
        if run.source is Some(r) {
          let markup = if r.node.name == "br" {
            "<a:br xmlns:a='\{drawing_uri}'>" +
            formatted_properties(
              r.child("rPr"),
              "rPr",
              Some(clipboard_run_style(run.style())),
              caps=Some(run.style().caps),
            ) +
            "</a:br>"
          } else {
            let output = StringBuilder()
            let mut offset = 0
            for (style, text) in run.parts {
              output.write_string(
                format_run(
                  run,
                  offset,
                  offset + text.length(),
                  Some(clipboard_run_style(style)),
                  caps=Some(style.caps),
                ),
              )
              offset += text.length()
            }
            output.to_string()
          }
          changes.push(clipboard_source_change(r, markup))
        }
      }
      let ending = paragraph.source.child("endParaRPr")
      changes.push(
        paint_child_change(
          paragraph.source,
          ending.map(p => p.node),
          formatted_properties(
            ending,
            "endParaRPr",
            Some(clipboard_run_style(paragraph.runs.last().unwrap().style())),
            caps=Some(paragraph.runs.last().unwrap().style().caps),
          ),
          [],
        ),
      )
    }
  }
  changes
}
