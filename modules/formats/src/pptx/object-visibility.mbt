///|
fn Session::object_visibility_page_reason(
  self : Session,
  slide : Slide,
) -> String {
  if !slide.read_only.is_empty() {
    slide.read_only
  } else {
    self.modification_reason()
  }
}

///|
fn visibility_properties(
  source : Ref,
  kind : String,
) -> Ref raise @failure.Failure {
  source
  .child(kind, uri=presentation_uri)
  .bind(nv => nv.child("cNvPr", uri=presentation_uri))
  .unwrap_or_error(
    @failure.Failure(
      code="protected-content",
      part=source.tree.part,
      offset=-1,
      message="Missing native object visibility properties",
    ),
  )
}

///|
fn group_visibility_reason(group : Ref) -> String raise @failure.Failure {
  let properties = visibility_properties(group, "nvGrpSpPr")
  if flag(properties.node, "hidden") {
    return "Show the parent group before changing member visibility"
  }
  let problem = group.group_problem()
  if !problem.is_empty() {
    return problem
  }
  if group_member_edit_locked(group.group_locks()) {
    return "Group member visibility is locked"
  }
  ""
}

///|
fn object_visibility_target(
  object : Object,
  part : String,
  page_reason : String,
  groups~ : Map[Int32, String] = Map([]),
) -> Ref raise @failure.Failure {
  guard page_reason.is_empty() else {
    @failure.reject("protected-content", page_reason)
  }
  let source = object.source
  guard source.tree.part == part else {
    @failure.reject(
      "protected-content", "Inherited objects must be edited in their own source",
    )
  }
  let kind = match source.node.name {
    "sp" => "nvSpPr"
    "pic" => "nvPicPr"
    "grpSp" => "nvGrpSpPr"
    "graphicFrame" => "nvGraphicFramePr"
    "cxnSp" => "nvCxnSpPr"
    _ =>
      @failure.reject(
        "protected-content", "Object has no editable native visibility",
      )
  }
  guard source.node.uri == presentation_uri else {
    @failure.reject(
      "protected-content", "Object has no editable native visibility",
    )
  }
  let identity = visibility_properties(source, kind)
  guard object.id ==
    part + "#" + source_identity(identity.node.attribute("id").unwrap_or("")) else {
    @failure.reject(
      "protected-content", "Projected objects have no editable native visibility",
    )
  }
  let root = shape_tree(source.tree).id
  let mut parent = source.node.parent
  while parent != root {
    guard source.tree.nodes.get(parent) is Some(node) &&
      node.uri == presentation_uri &&
      node.name == "grpSp" else {
      @failure.reject(
        "protected-content", "Object has no editable native visibility",
      )
    }
    let reason = match groups.get(parent) {
      Some(reason) => reason
      None => {
        let reason = group_visibility_reason({ tree: source.tree, node, })
        groups[parent] = reason
        reason
      }
    }
    guard reason.is_empty() else {
      @failure.reject("protected-content", reason)
    }
    parent = node.parent
  }
  guard ["", "Group members are read-only"].contains(object.read_only) else {
    @failure.reject("protected-content", object.read_only)
  }
  identity
}

///|
fn object_visibility_reason(
  object : Object,
  part : String,
  page_reason : String,
  groups~ : Map[Int32, String] = Map([]),
) -> String {
  try {
    ignore(object_visibility_target(object, part, page_reason, groups~))
    ""
  } catch {
    @failure.Failure(message~, ..) => message
  }
}

///|
fn visibility_selection(selection : Selection, candidate : Slide) -> Selection {
  let hidden : Map[String, Bool] = Map([])
  for object in candidate.objects {
    if object.hidden {
      hidden[object.id] = true
    }
  }
  let objects = selection.objects.filter(id => !hidden.contains(id))
  if hidden.contains(selection.object) {
    {
      ..selection,
      objects,
      object: objects.get(0).unwrap_or(""),
      mode: "object",
      anchor: 0,
      focus: 0,
    }
  } else {
    { ..selection, objects, }
  }
}

///|
fn Session::visibility_change(
  self : Session,
  part : String,
  id : String,
  hidden : Bool,
) -> (Slide, @xml.SourceChange?) raise @failure.Failure {
  guard part == self.selection.slide else {
    @failure.reject(
      "invalid-slide", "Object visibility requires the current editing source",
    )
  }
  let original = self.current()
  let identity = object_visibility_target(
    original.object(id),
    part,
    self.object_visibility_page_reason(original),
  )
  let change = if flag(identity.node, "hidden") == hidden {
    None
  } else {
    Some(attribute_change(identity, "hidden", if hidden { "1" } else { "0" }))
  }
  (original, change)
}

///|
/// Lists the candidate page's visible images before showing an object.
pub fn Session::revealed_image_keys(
  self : Session,
  revision : Int32,
  part : String,
  id : String,
) -> Array[String] raise @failure.Failure {
  self.check_revision(revision)
  self.check_idle()
  let (original, change) = self.visibility_change(part, id, false)
  let visible = original.image_keys(visible_only=true)
  guard change is Some(change) &&
    original.image_keys().length() > visible.length() else {
    return visible
  }
  let (candidate, _) = self.read_edited_page(original, [change])
  candidate.image_keys(visible_only=true)
}

///|
fn Session::set_object_visibility(
  self : Session,
  part : String,
  id : String,
  hidden : Bool,
  defer_query : Bool,
) -> Json raise @failure.Failure {
  let (original, change) = self.visibility_change(part, id, hidden)
  guard change is Some(change) else {
    return if defer_query { Json::null() } else { self.query() }
  }
  let (candidate, edit) = self.read_edited_page(original, [change])
  let after = if hidden {
    visibility_selection(self.selection, candidate)
  } else {
    self.selection
  }
  let slides = self.slides.copy()
  let parts = self.parts.copy()
  if slides.search_by(slide => slide.tree.part == part) is Some(index) {
    slides[index] = candidate
  } else {
    self.validate(candidate)
    parts[part] = candidate.tree.document
  }
  // A visibility change owns only the target attribute, including in source views.
  self.commit_slides(
    self.main,
    slides,
    [(part, edit)],
    after,
    parts~,
    checkpoint=self.source_checkpoint,
    normalize_geometry=false,
  )
  if defer_query {
    Json::null()
  } else {
    self.query()
  }
}
