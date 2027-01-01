///|
/// Production anchor, edit-descriptor, and opaque `StateIdentity` types
/// for `wasmoffice/core/transaction`.

///|
/// Directional stickiness of a `TextAnchor` relative to insertions at its offset.
#derive(Debug, Eq, Compare, Hash)
pub(all) enum AnchorAffinity {
  Before
  After
}

///|
/// Stable text anchor bound to a logical `NodeId` and UTF-16 offset.
///
/// `captured_rev` records the node revision observed when the anchor was created.
#derive(Debug, Eq, Compare, Hash)
struct TextAnchor {
  node_id : @base.NodeId
  offset : Int32
  affinity : AnchorAffinity
  captured_rev : @base.NodeRev
}

///|
/// Construct a `TextAnchor`.
pub fn TextAnchor::new(
  node_id~ : @base.NodeId,
  offset~ : Int32,
  affinity~ : AnchorAffinity,
  captured_rev~ : @base.NodeRev,
) -> TextAnchor {
  { node_id, offset, affinity, captured_rev, }
}

///|
/// Return the target block `NodeId`.
pub fn TextAnchor::node_id(self : TextAnchor) -> @base.NodeId {
  self.node_id
}

///|
/// Return the anchor's UTF-16 offset within the target block.
pub fn TextAnchor::offset(self : TextAnchor) -> Int32 {
  self.offset
}

///|
/// Return the anchor's stickiness affinity.
pub fn TextAnchor::affinity(self : TextAnchor) -> AnchorAffinity {
  self.affinity
}

///|
/// Return the node revision recorded when the anchor was captured.
pub fn TextAnchor::captured_rev(self : TextAnchor) -> @base.NodeRev {
  self.captured_rev
}

///|
/// Structural or text edit descriptor used to relocate `TextAnchor` values.
#derive(Debug, Eq)
pub(all) enum TextEdit {
  Insert(node_id~ : @base.NodeId, offset~ : Int32, length~ : Int32)
  Delete(node_id~ : @base.NodeId, offset~ : Int32, length~ : Int32)
  Replace(
    node_id~ : @base.NodeId,
    offset~ : Int32,
    deleted_len~ : Int32,
    inserted_len~ : Int32,
  )
  Split(node_id~ : @base.NodeId, offset~ : Int32, new_node_id~ : @base.NodeId)
  Merge(keep_id~ : @base.NodeId, drop_id~ : @base.NodeId, join_offset~ : Int32)
  DeleteNode(node_id~ : @base.NodeId)
}

///|
/// Relocate `anchor` across `edit`.
///
/// Raises `InvalidAnchor` if the target node was deleted or if edit lengths are negative.
pub fn relocate_anchor(
  anchor : TextAnchor,
  edit : TextEdit,
) -> TextAnchor raise @base.CoreError {
  match edit {
    Insert(node_id~, offset~, length~) => {
      if anchor.node_id != node_id {
        return anchor
      }
      if offset < 0 || length < 0 {
        raise @base.InvalidAnchor(
          reason="negative insert edit offset or length",
          node=node_id,
        )
      }
      if anchor.offset > offset ||
        (anchor.offset == offset && anchor.affinity == After) {
        { ..anchor, offset: anchor.offset + length, }
      } else {
        anchor
      }
    }
    Delete(node_id~, offset~, length~) => {
      if anchor.node_id != node_id {
        return anchor
      }
      if offset < 0 || length < 0 {
        raise @base.InvalidAnchor(
          reason="negative delete edit offset or length",
          node=node_id,
        )
      }
      let del_end = offset + length
      if anchor.offset <= offset {
        anchor
      } else if anchor.offset >= del_end {
        { ..anchor, offset: anchor.offset - length, }
      } else {
        { ..anchor, offset, }
      }
    }
    Replace(node_id~, offset~, deleted_len~, inserted_len~) => {
      if anchor.node_id != node_id {
        return anchor
      }
      if offset < 0 || deleted_len < 0 || inserted_len < 0 {
        raise @base.InvalidAnchor(
          reason="negative replace edit offset or length",
          node=node_id,
        )
      }
      let del_end = offset + deleted_len
      if anchor.offset < offset ||
        (anchor.offset == offset && anchor.affinity == Before) {
        anchor
      } else if anchor.offset > del_end ||
        (anchor.offset == del_end && anchor.affinity == After) {
        { ..anchor, offset: anchor.offset - deleted_len + inserted_len, }
      } else if anchor.affinity == Before {
        { ..anchor, offset, }
      } else {
        { ..anchor, offset: offset + inserted_len, }
      }
    }
    Split(node_id~, offset~, new_node_id~) => {
      if anchor.node_id != node_id {
        return anchor
      }
      if offset < 0 {
        raise @base.InvalidAnchor(
          reason="negative split edit offset",
          node=node_id,
        )
      }
      if anchor.offset > offset ||
        (anchor.offset == offset && anchor.affinity == After) {
        { ..anchor, node_id: new_node_id, offset: anchor.offset - offset, }
      } else {
        anchor
      }
    }
    Merge(keep_id~, drop_id~, join_offset~) => {
      if anchor.node_id != drop_id {
        return anchor
      }
      if join_offset < 0 {
        raise @base.InvalidAnchor(
          reason="negative merge join offset",
          node=drop_id,
        )
      }
      { ..anchor, node_id: keep_id, offset: anchor.offset + join_offset, }
    }
    DeleteNode(node_id~) =>
      if anchor.node_id == node_id {
        raise @base.InvalidAnchor(
          reason="anchor target node was deleted",
          node=node_id,
        )
      } else {
        anchor
      }
  }
}

///|
/// Opaque immutable 128-bit state identity chaining document origin, initial
/// content, and every committed transition in `O(delta)`.
#derive(Debug, Eq, Compare, Hash)
struct StateIdentity {
  hi : UInt64
  lo : UInt64
}

///|
/// Format this `StateIdentity` as a canonical prefixed hexadecimal digest.
pub fn StateIdentity::to_string(self : StateIdentity) -> String {
  "sid128:\{hex16(self.hi)}\{hex16(self.lo)}"
}
