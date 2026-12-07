///|
fn SheetObject::transform_change(
  self : SheetObject,
  rect : @layout.Border,
  analysis_frame~ : Bool = false,
  rotation~ : String? = None,
) -> @xml.SourceChange raise @failure.Failure {
  guard self.timeline is None || analysis_frame else {
    @failure.reject(
      "protected-content", "Timeline anchor changes require coordinated editing",
    )
  }
  if (self.slicer is Some(_) || self.timeline is Some(_)) &&
    self.source.parent != self.frame.id {
    return self.compatible_transform_change(rect) catch {
      @failure.Failure(code="limit-exceeded", ..) as error => raise error
      @failure.Failure(message~, ..) =>
        @failure.reject("protected-content", message)
    }
  }
  let graphic = self.chart is Some(_) ||
    self.slicer is Some(_) ||
    self.timeline is Some(_)
  let props = if graphic {
    self.source
  } else {
    self.tree.picture_node(self.source.id, "spPr")
  }
  let uri = if graphic { picture_uri } else { picture_drawing_uri }
  let xml = if graphic {
    chart_transform(rect)
  } else {
    picture_transform(rect, rotation~)
  }
  if self.tree.picture_child(props.id, "xfrm", uri~) is Some(node) {
    let xml = if !graphic {
      self.tree.picture_transform_markup(node, rect)
    } else {
      xml
    }
    if graphic {
      let source = self.tree.picture_markup(node.id)
      guard !source.contains("<!--") && !source.contains("<?") else {
        @failure.reject(
          "protected-content", "Chart transform annotations require source-preserving editing",
        )
      }
    }
    {
      node: props.id,
      offset: node.start - props.start,
      length: node.end - node.start,
      xml,
    }
  } else if props.empty {
    insertion(props, xml)
  } else {
    { node: props.id, offset: props.opening_end - props.start, length: 0, xml, }
  }
}

///|
fn SheetObject::transform_matches(self : SheetObject) -> Bool {
  try {
    let graphic = self.chart is Some(_) ||
      self.slicer is Some(_) ||
      self.timeline is Some(_)
    let props = if graphic {
      self.source
    } else {
      self.tree.picture_node(self.source.id, "spPr")
    }
    let transform = self.tree.picture_node(
      props.id,
      "xfrm",
      uri=if graphic { picture_uri } else { picture_drawing_uri },
    )
    let position = self.tree.picture_node(
      transform.id,
      "off",
      uri=picture_drawing_uri,
    )
    let extent = self.tree.picture_node(
      transform.id,
      "ext",
      uri=picture_drawing_uri,
    )
    [
      (position, "x", self.rect.x),
      (position, "y", self.rect.y),
      (extent, "cx", self.rect.width),
      (extent, "cy", self.rect.height),
    ].all(entry => {
      let (node, name, value) = entry
      picture_integer(node.attribute(name).unwrap_or("")) ==
      (value * 12700).round()
    })
  } catch {
    @failure.Failure(..) => false
  }
}

///|
fn Session::reflow_pictures(
  self : Session,
  original : Session,
  sheets : Array[Sheet],
  parts : Map[String, @xml.Document],
  edits : Array[(String, @xml.Edit)],
  context : (@layout.TextProbe, Map[String, String])?,
) -> Unit raise @failure.Failure {
  for sheet in sheets {
    guard self.sheets.iter().find_first(old => old.id == sheet.id) is Some(old) &&
      (
        !old.dimensions.rows.changed_ranges(sheet.dimensions.rows).is_empty() ||
        !old.dimensions.columns
        .changed_ranges(sheet.dimensions.columns)
        .is_empty() ||
        old.view.formulas != sheet.view.formulas
      ) else {
      continue
    }
    let tree = Tree::sheet_metadata(sheet.document, ["drawing"])
    if tree.one(tree.root("worksheet").id, "drawing") is None {
      continue
    }
    guard context is Some((probe, profile)) else {
      @failure.reject(
        "missing-font", "Measure worksheet picture anchors with an explicit font profile before editing dimensions",
      )
    }
    let view = { ..self, sheets, parts, }
    let after = view.resolved_dimensions(sheet, probe, profile)
    let next_pictures = view.sheet_objects(sheet, after) catch {
      @failure.Failure(code="unsupported-drawing", ..) => []
      error => raise error
    }
    let stale = next_pictures.filter(picture => {
      picture.anchor != "fixed" && !picture.transform_matches()
    })
    guard stale.get(0) is Some(first) else { continue }
    // An imported transform can already differ from the resolved anchor.
    let previous = if edits.any(edit => edit.0 == first.part) {
      Map([])
    } else {
      let before = original.resolved_dimensions(old, probe, profile)
      let pictures = original.sheet_objects(old, before) catch {
        @failure.Failure(code="unsupported-drawing", ..) => []
        error => raise error
      }
      Map(pictures.map(picture => (picture.id, picture.rect)))
    }
    let changes : Array[@xml.SourceChange] = []
    for picture in stale {
      let rect = picture.rect
      let moved = previous
        .get(picture.id)
        .map(old => {
          old.x != rect.x ||
          old.y != rect.y ||
          old.width != rect.width ||
          old.height != rect.height
        })
        .unwrap_or(true)
      if moved {
        changes.push(
          picture.transform_change(picture.rect, analysis_frame=true),
        )
      }
    }
    if !changes.is_empty() {
      let part = first.part
      let (document, edit) = first.tree.document.edit_source(changes)
      parts[part] = document
      edits.push((part, edit))
    }
  }
}

///|
fn Tree::picture_transform_markup(
  self : Tree,
  transform : @xml.Node,
  rect : @layout.Border,
) -> String raise @failure.Failure {
  let source = self.document.source()
  let changes : Array[(Int32, Int32, String)] = []
  let mut missing_off = ""
  let mut missing_ext = ""
  for
    (name, fields) in [
      ("off", [("x", picture_emu(rect.x)), ("y", picture_emu(rect.y))]),
      (
        "ext",
        [("cx", picture_emu(rect.width)), ("cy", picture_emu(rect.height))],
      ),
    ] {
    if self.picture_child(transform.id, name, uri=picture_drawing_uri)
      is Some(node) {
      for change in metadata_changes(node, fields) {
        let start = node.start + change.offset
        changes.push((start, start + change.length, change.xml))
      }
    } else {
      let markup = "<odA:\{name} xmlns:odA=\"\{picture_drawing_uri}\" \{fields[0].0}=\"\{fields[0].1}\" \{fields[1].0}=\"\{fields[1].1}\"/>"
      if name == "off" {
        missing_off = markup
      } else {
        missing_ext = markup
      }
    }
  }
  if !missing_off.is_empty() && missing_ext.is_empty() {
    changes.push((transform.opening_end, transform.opening_end, missing_off))
  } else if !missing_ext.is_empty() {
    let change = insertion(transform, missing_off + missing_ext)
    let start = transform.start + change.offset
    changes.push((start, start + change.length, change.xml))
  }
  changes.sort_by((a, b) => a.0.compare(b.0))
  let output = StringBuilder()
  let mut cursor = transform.start
  for (start, end, xml) in changes {
    output.write_view(source[cursor:start])
    output.write_string(xml)
    cursor = end
  }
  output.write_view(source[cursor:transform.end])
  output.to_string()
}
