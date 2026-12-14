///|
pub struct NavigationResult {
  hit : @layout.Hit
  selection : Selection
  state : EditState
}

///|
/// Updates the authoritative selection without changing document history.
pub fn Session::navigate(
  self : Session,
  revision : Int32,
  layout : @layout.Layout,
  layout_id : Int32,
  direction : String,
  extend_selection~ : Bool,
) -> NavigationResult raise @failure.Failure {
  self.check_revision(revision)
  guard layout.revision == revision else {
    @failure.reject(
      "stale-layout", "Navigation layout has a different revision",
    )
  }
  guard ["left", "right", "up", "down", "home", "end"].contains(direction) else {
    @failure.reject("invalid-operation", "Unknown navigation direction")
  }
  guard self.selection is Some(selection) else {
    @failure.reject("invalid-position", "Select a document position first")
  }
  self.check_position(selection.anchor)
  self.check_position(selection.focus)
  let anchor = selection.anchor
  let focus = selection.focus
  let origin = self.review_caret(layout, focus)
  let vertical = if origin.horizontal {
    direction == "left" || direction == "right"
  } else {
    direction == "up" || direction == "down"
  }
  let inline = if origin.horizontal { origin.y } else { origin.x }
  let goal = if vertical && self.navigation_layout == layout_id {
    self.vertical_x.unwrap_or(inline)
  } else {
    inline
  }
  let order = if anchor.paragraph == focus.paragraph {
    anchor.offset.compare(focus.offset)
  } else if self.review_mode != "allMarkup" {
    compare_positions(self.tree_for(self.display_document()), anchor, focus)
  } else {
    layout.compare_positions(
      (anchor.paragraph, anchor.offset),
      (focus.paragraph, focus.offset),
    )
  }
  let hit = if !extend_selection &&
    order != 0 &&
    (direction == "left" || direction == "right") {
    let start = if order < 0 { anchor } else { focus }
    let end = if order < 0 { focus } else { anchor }
    let edge = if direction == "left" { start } else { end }
    self.review_caret(layout, edge)
  } else {
    layout.move_caret(
      (origin.paragraph, origin.offset, origin.affinity),
      direction,
      goal_x=goal,
      bidi_level?=origin.bidiLevel,
      frame_start?=origin.frameStart,
    )
  }
  guard hit.reason.is_empty() else {
    @failure.reject("protected-content", hit.reason)
  }
  let source = self.review_source_hit(hit)
  let target : Position = {
    paragraph: source.paragraph,
    offset: source.offset,
    affinity: source.affinity,
    bidiLevel: source.bidiLevel,
    frameStart: source.frameStart,
  }
  let selection : Selection = {
    anchor: if extend_selection {
      anchor
    } else {
      target
    },
    focus: target,
  }
  let state = self.select_state(revision, selection)
  if vertical {
    self.vertical_x = Some(goal)
    self.navigation_layout = layout_id
  }
  { hit, selection, state, }
}
