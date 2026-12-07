///|
fn normalize_drawing_rotation(rotation : Int32) -> Int32 {
  let remainder = rotation % 21600000
  if remainder < 0 {
    remainder + 21600000
  } else {
    remainder
  }
}

///|
fn read_drawing_rotation(
  transform : @xml.Node?,
  picture~ : Bool = false,
) -> Int32 raise @failure.Failure {
  guard transform is Some(transform) else { return 0 }
  guard transform.attributes.all(attribute => {
    match (attribute.uri, attribute.name, attribute.value) {
      ("", "rot", _) => true
      ("", "flipH" | "flipV", "true" | "false" | "0" | "1") => picture
      _ => false
    }
  }) else {
    @failure.reject(
      "unsupported-drawing", "Unsupported worksheet drawing transform attribute",
    )
  }
  guard transform.attribute("rot") is Some(raw) else { return 0 }
  guard !raw.contains("_") else {
    @failure.reject("unsupported-drawing", "Invalid worksheet drawing rotation")
  }
  let angle = @string.parse_int(raw.trim(), radix=10) catch {
    _ =>
      @failure.reject(
        "unsupported-drawing", "Invalid worksheet drawing rotation",
      )
  }
  normalize_drawing_rotation(angle)
}

///|
fn SheetObject::drawing_rotation_source(
  self : SheetObject,
) -> String? raise @failure.Failure {
  let props = self.tree.picture_node(self.source.id, "spPr")
  guard self.tree.picture_child(props.id, "xfrm", uri=picture_drawing_uri)
    is Some(transform) else {
    return None
  }
  transform.attributes
  .iter()
  .find_first(a => a.uri.is_empty() && a.name == "rot")
  .map(a => self.tree.document.source()[a.start:a.end].to_owned())
}

///|
fn SheetObject::can_rotate(self : SheetObject) -> Bool {
  let (nv, props, locks) = if self.shape is Some(_) {
    ("nvSpPr", "cNvSpPr", "spLocks")
  } else if self.media is Some(_) {
    ("nvPicPr", "cNvPicPr", "picLocks")
  } else {
    return false
  }
  try {
    guard self.tree.picture_child(self.source.id, nv) is Some(nv) &&
      self.tree.picture_child(nv.id, props) is Some(props) &&
      self.tree.picture_child(props.id, locks, uri=picture_drawing_uri)
      is Some(locks) else {
      return true
    }
    !flag(locks, "noSelect") && !flag(locks, "noRot")
  } catch {
    @failure.Failure(..) => false
  }
}

///|
pub fn Session::set_drawing_rotation(
  self : Session,
  revision : Int32,
  sheet : String,
  id : String,
  rotation : Int32,
  probe : @layout.TextProbe,
  profile : Map[String, String],
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  let current = self.sheets[self.sheet_index(sheet)]
  let reason = self.dimension_reason(current)
  guard reason.is_empty() else { @failure.reject("protected-content", reason) }
  let dimensions = self.resolved_dimensions(current, probe, profile)
  let object = self
    .sheet_objects(current, dimensions)
    .iter()
    .find_first(object => object.id == id)
    .unwrap_or_else(() => {
      @failure.reject("invalid-operation", "Worksheet drawing no longer exists")
    })
  guard object.can_rotate() else {
    @failure.reject(
      "protected-content", "Worksheet drawing rotation is locked or unsupported",
    )
  }
  let rotation = normalize_drawing_rotation(rotation)
  if object.rotation == rotation {
    return self.query()
  }
  let props = object.tree.picture_node(object.source.id, "spPr")
  let changes = if object.tree.picture_child(
      props.id,
      "xfrm",
      uri=picture_drawing_uri,
    )
    is Some(transform) {
    metadata_changes(transform, [("rot", rotation.to_string())])
  } else {
    [object.transform_change(object.rect, rotation=Some(rotation.to_string()))]
  }
  let (document, edit) = object.tree.document.edit_source(changes)
  let parts = self.parts.copy()
  parts[object.part] = document
  let candidate = { ..self, parts, }
  ignore(candidate.sheet_objects(current, dimensions))
  self.commit(
    self.sheets,
    self.workbook,
    self.calculation.unwrap(),
    [(object.part, edit)],
    self.selection,
    parts~,
    drawing_selection=self.drawing_selection,
    font_context=Some((probe, profile.copy())),
  )
  self.query()
}
