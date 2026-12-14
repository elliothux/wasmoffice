///|
fn Ref::parent_group(self : Ref) -> String raise @failure.Failure {
  if self.tree.nodes.get(self.node.parent) is Some(parent) &&
    parent.uri == presentation_uri &&
    parent.name == "grpSp" {
    let nv = self.tree.required(parent.id, "nvGrpSpPr", uri=presentation_uri)
    let identity = self.tree.required(nv.id, "cNvPr", uri=presentation_uri)
    self.tree.part + "#" + self.tree.shape_identity(identity)
  } else {
    ""
  }
}

///|
fn Ref::group_fill(self : Ref) -> Ref? raise @failure.Failure {
  self
  .child("grpSpPr", uri=presentation_uri)
  .bind(properties => {
    paint_fill(properties).map(node => { tree: properties.tree, node, })
  })
}

///|
/// Resolves an explicit grpFill through parent groups, including the shape tree.
fn Ref::inherited_group_fill(self : Ref) -> Ref? raise @failure.Failure {
  for parent = self.node.parent
      parent >= 0
      parent = self.tree.nodes[parent].parent {
    let node = self.tree.nodes[parent]
    guard node.uri == presentation_uri &&
      (node.name == "grpSp" || node.name == "spTree") else {
      return None
    }
    let group : Ref = { tree: self.tree, node, }
    match group.group_fill() {
      Some(fill) if fill.node.name == "grpFill" => continue
      fill => return fill
    }
  }
  None
}

///|
fn Tree::object_identity_extensions(self : Tree, list : @xml.Node) -> Bool {
  guard list.uri == drawing_uri &&
    list.name == "extLst" &&
    list.attributes.is_empty() &&
    list.text.trim().is_empty() else {
    return false
  }
  let extensions = self.children.get(list.id).unwrap_or([])
  let names : Set[String] = Set([])
  !extensions.is_empty() &&
  extensions.all(extension => {
    guard self.object_identity_extension(extension) else { return false }
    let name = extension.attribute("uri").unwrap()
    guard !names.contains(name) else { return false }
    names.insert(name)
    true
  })
}

///|
fn Tree::object_identity_extension(self : Tree, extension : @xml.Node) -> Bool {
  guard extension.uri == drawing_uri &&
    extension.name == "ext" &&
    extension.attributes is [{ uri: "", name: "uri", value: uri, .. }] &&
    extension.text.trim().is_empty() &&
    self.children.get(extension.id).unwrap_or([]) is [child] &&
    child.text.trim().is_empty() &&
    self.children.get(child.id).unwrap_or([]).is_empty() else {
    return false
  }
  if uri == "{C183D7F6-B498-43B3-948B-1728B52AA6E4}" {
    return child.uri ==
      "http://schemas.microsoft.com/office/drawing/2017/decorative" &&
      child.name == "decorative" &&
      child.attributes
      is [{ uri: "", name: "val", value: "0" | "1" | "false" | "true", .. }]
  }
  guard uri == "{FF2B5EF4-FFF2-40B4-BE49-F238E27FC236}" &&
    child.uri == shape_creation_uri &&
    child.name == "creationId" &&
    child.attributes is [{ uri: "", name: "id", value, .. }] &&
    value.length() == 38 &&
    value[0] == 123 &&
    value[37] == 125 else {
    return false
  }
  for index in 1..<37 {
    let unit = value[index].to_int()
    if [9, 14, 19, 24].contains(index) {
      if unit != 45 {
        return false
      }
    } else if !((unit >= 48 && unit <= 57) ||
      (unit >= 65 && unit <= 70) ||
      (unit >= 97 && unit <= 102)) {
      return false
    }
  }
  true
}

///|
const GroupGradientReason : String = "Group gradient fill is read-only"

///|
const GroupEmptyEffectsReason : String = "Group effect declarations require editing support"

///|
fn Ref::group_problem(self : Ref) -> String {
  if !self.node.attributes.is_empty() {
    return "Unsupported group attributes"
  }
  let mut gradient = false
  let mut empty_effects = false
  for node in self.tree.children.get(self.node.id).unwrap_or([]) {
    if node.uri != presentation_uri ||
      !["nvGrpSpPr", "grpSpPr", "sp", "pic", "grpSp", "cxnSp", "graphicFrame"].contains(
        node.name,
      ) {
      return "Unsupported group member or metadata"
    }
    if node.name == "grpSpPr" {
      if !node.text.trim().is_empty() ||
        !node.attributes.all(a => a.uri.is_empty() && a.name == "bwMode") ||
        self.tree.children
        .get(node.id)
        .unwrap_or([])
        .any(child => {
          if child.uri != drawing_uri {
            true
          } else if child.name == "effectLst" {
            empty_effects = true
            !child.attributes.is_empty() ||
            !child.text.trim().is_empty() ||
            !self.tree.children.get(child.id).unwrap_or([]).is_empty()
          } else {
            !["xfrm", "noFill", "solidFill", "grpFill", "gradFill"].contains(
              child.name,
            )
          }
        }) {
        return "Group paint and effects require editing support"
      }
      gradient = (self.group_fill() catch {
          @failure.Failure(message~, ..) => return message
        })
        is Some({ node: { name: "gradFill", .. }, .. })
    }
    if node.name == "nvGrpSpPr" {
      for child in self.tree.children.get(node.id).unwrap_or([]) {
        if child.uri != presentation_uri ||
          !["cNvPr", "cNvGrpSpPr", "nvPr"].contains(child.name) {
          return "Unsupported group metadata"
        }
        if child.name != "cNvGrpSpPr" &&
          self.tree.children
          .get(child.id)
          .unwrap_or([])
          .any(node => {
            child.name != "cNvPr" ||
            !((
              node.uri == drawing_uri &&
              ["hlinkClick", "hlinkMouseOver"].contains(node.name)
            ) ||
            self.tree.object_identity_extensions(node))
          }) {
          return "Group metadata requires editing support"
        }
      }
    }
  }
  if gradient {
    GroupGradientReason
  } else if empty_effects {
    GroupEmptyEffectsReason
  } else {
    ""
  }
}

///|
fn Ref::group_locks(self : Ref) -> Ref? raise @failure.Failure {
  self
  .child("nvGrpSpPr", uri=presentation_uri)
  .bind(nv => nv.child("cNvGrpSpPr", uri=presentation_uri))
  .bind(properties => properties.child("grpSpLocks"))
}

///|
fn group_member_edit_locked(locks : Ref?) -> Bool raise @failure.Failure {
  locks is Some(locks) &&
  ["noDrilldown", "noSelect", "noMove", "noResize"].any(key => {
    flag(locks.node, key)
  })
}

///|
fn Ref::group_text_reason(self : Ref) -> String raise @failure.Failure {
  let locks = self.group_locks()
  if locks is Some(locks) &&
    ["noDrilldown", "noSelect", "noTextEdit"].any(key => flag(locks.node, key)) {
    "Group text editing is locked"
  } else {
    ""
  }
}

///|
fn Ref::parent_matrix(self : Ref) -> @layout.Matrix raise @failure.Failure {
  let ancestors : Array[Ref] = []
  for parent = self.node.parent
      parent >= 0
      parent = self.tree.nodes[parent].parent {
    let node = self.tree.nodes[parent]
    if node.uri == presentation_uri && node.name == "grpSp" {
      ancestors.push({ tree: self.tree, node, })
    }
  }
  let mut matrix = @layout.Matrix::identity()
  for group in ancestors.rev() {
    let transform = geometry([group], matrix, true).unwrap()
    matrix = group_matrix(group, transform)
  }
  matrix
}

///|
fn Slide::group_preview(
  self : Slide,
  objects : Array[Object],
) -> Slide raise @failure.Failure {
  let changed : Map[String, Bool] = Map([])
  // Objects are read in postorder, so update parents before their nested groups.
  for index = self.objects.length() - 1; index >= 0; index = index - 1 {
    let group = self.objects[index]
    if group.kind != "group" || !(group.geometry is Some(_)) {
      continue
    }
    let before = group.geometry.unwrap()
    let after = objects[index].geometry.unwrap()
    if !member_geometry_changed(before, after) && !changed.contains(group.id) {
      continue
    }
    let old_parent = group_matrix(group.source, before)
    let parent = group_matrix(group.source, after)
    let sx = (old_parent.a * old_parent.a + old_parent.b * old_parent.b).sqrt()
    let sy = (old_parent.c * old_parent.c + old_parent.d * old_parent.d).sqrt()
    for member_index, child in self.objects {
      if child.parent == group.id && child.geometry is Some(geometry) {
        let next = geometry_in_parent(
          geometry.x / sx,
          geometry.y / sy,
          geometry.width / sx,
          geometry.height / sy,
          geometry.rotation,
          geometry.flip_x,
          geometry.flip_y,
          parent,
        )
        objects[member_index] = {
          ..objects[member_index],
          geometry: Some(next),
          table: child.table.map(table => table.resized(next.width, next.height)),
        }
        changed[child.id] = true
      }
    }
  }
  {
    ..self,
    objects: objects.mapi((index, object) => {
      if physical_equal(object, self.objects[index]) {
        object
      } else {
        object.with_effect_images()
      }
    }),
  }
}

///|
fn Tree::standalone_markup(
  self : Tree,
  document : @xml.Document,
  id : Int32,
) -> String raise @failure.Failure {
  let ancestors : Array[Int32] = []
  for parent = self.nodes[id].parent
      parent >= 0
      parent = self.nodes[parent].parent {
    ancestors.push(parent)
  }
  let bindings : Map[String, String] = Map([])
  for ancestor in ancestors.rev() {
    for (prefix, uri) in self.nodes[ancestor].namespaces {
      bindings[prefix] = uri
    }
  }
  let node = document.node(id)
  let extra = StringBuilder()
  for prefix, uri in bindings {
    if !node.namespaces.any(binding => binding.0 == prefix) {
      extra.write_string(
        " \{if prefix.is_empty() { "xmlns" } else { "xmlns:" + prefix }}=\"\{xml_attribute(uri)}\"",
      )
    }
  }
  let offset = node.opening_end - (if node.empty { 2 } else { 1 })
  document.source()[node.start:offset].to_owned() +
  extra.to_string() +
  document.source()[offset:node.end].to_owned()
}

///|
fn transformed_markup(
  original : Slide,
  objects : Array[(Object, Geometry)],
) -> @xml.Document raise @failure.Failure {
  let changes : Array[@xml.SourceChange] = []
  for (object, target) in objects {
    changes.append(native_transform_changes(object, target))
  }
  original.tree.document.edit_source(changes).0
}

///|
fn Object::promoted_geometry(
  self : Object,
  parent : @layout.Matrix,
  flip_x : Bool,
) -> Geometry raise @failure.Failure {
  let initial = self.geometry.unwrap()
  let matrix = initial.matrix
  guard (matrix.a * matrix.a + matrix.b * matrix.b - 1).abs() < 0.00000001 &&
    (matrix.c * matrix.c + matrix.d * matrix.d - 1).abs() < 0.00000001 &&
    (matrix.a * matrix.c + matrix.b * matrix.d).abs() < 0.00000001 else {
    @failure.reject("protected-content", "Unsupported group member transform")
  }
  let sx = (parent.a * parent.a + parent.b * parent.b).sqrt()
  let sy = (parent.c * parent.c + parent.d * parent.d).sqrt()
  let frame = {
    ..parent,
    a: parent.a / sx,
    b: parent.b / sx,
    c: parent.c / sy,
    d: parent.d / sy,
  }
  let relative = frame.inverse().then(initial.matrix)
  let sign = if flip_x { -1.0 } else { 1.0 }
  let rotation = (@math.atan2(relative.b * sign, relative.a * sign) *
    180 /
    @math.PI *
    60000).round() /
    60000
  let flip_y = (relative.a * relative.d - relative.b * relative.c < 0) != flip_x
  let (cx, cy) = initial.matrix.point(initial.width / 2, initial.height / 2)
  let (cx, cy) = frame.inverse().point(cx, cy)
  let target = {
    ..initial,
    x: ((cx - initial.width / 2) / sx * 12700).round() / 12700,
    y: ((cy - initial.height / 2) / sy * 12700).round() / 12700,
    width: (initial.width / sx * 12700).round() / 12700,
    height: (initial.height / sy * 12700).round() / 12700,
    rotation,
    flip_x,
    flip_y,
  }
  guard [target.x, target.y, target.width, target.height].all(v => {
      !v.is_nan() && !v.is_inf() && v.abs() <= 14400
    }) &&
    (
      (target.width > 0 && target.height > 0) ||
      (
        line_shape(self.preset) &&
        target.width >= 0 &&
        target.height >= 0 &&
        target.width + target.height > 0
      )
    ) else {
    @failure.reject(
      "invalid-transform", "Promoted group member exceeds native bounds",
    )
  }
  target
}
