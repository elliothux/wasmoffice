///|
/// O(1) incremental DrawingML anchor cache keyed by `(drawing_part, SheetAxisOpLog::digest)`,
/// container inspection, pre-commit validation, and surgical XML patching.

///|
fn XlsxContainer::resolve_drawing_anchors(
  self : XlsxContainer,
  drawing_part : String,
  base_anchors : Array[DrawingAnchorSnapshot],
  op_log : @store.SheetAxisOpLog,
) -> Array[DrawingAnchorSnapshot] raise @base.CoreError {
  match op_log {
    Empty => base_anchors
    Snoc(prev~, op~, ..) => {
      let key = (drawing_part, op_log.digest())
      if self.drawing_anchor_cache.get(key) is Some(cached) {
        return cached
      }
      let prev_anchors = match prev {
        Empty => base_anchors
        Snoc(..) =>
          match self.drawing_anchor_cache.get((drawing_part, prev.digest())) {
            Some(prev_cached) => prev_cached
            None => {
              let ops = prev.to_array()
              let mut cur = base_anchors
              for prev_op in ops {
                cur = apply_axis_op_to_anchors(cur, prev_op)
              }
              self.drawing_anchor_cache[(drawing_part, prev.digest())] = cur
              cur
            }
          }
      }
      let next_anchors = apply_axis_op_to_anchors(prev_anchors, op)
      self.drawing_anchor_cache[key] = next_anchors
      next_anchors
    }
  }
}

///|
fn parsed_anchor_snapshots(
  anchors : Array[ParsedDrawingAnchor],
) -> Array[DrawingAnchorSnapshot] {
  let out : Array[DrawingAnchorSnapshot] = Array(capacity=anchors.length())
  for anchor in anchors {
    out.push(anchor.snapshot)
  }
  out
}

///|
/// Inspect all DrawingML chart anchors attached to `sheet_part` in deterministic order.
pub fn XlsxContainer::inspect_sheet_drawing_anchors(
  self : XlsxContainer,
  sheet_part : String,
) -> Array[DrawingAnchorSnapshot] raise @base.CoreError {
  let supported = supported_ooxml_uris()
  let out : Array[DrawingAnchorSnapshot] = []
  for drawing_part in self.sheet_drawing_parts(sheet_part) {
    guard self.opc.has_part(drawing_part) else {
      policy_reject("drawing part missing: \{drawing_part}")
    }
    let doc = self.opc.read_xml(drawing_part)
    for anchor in parse_drawing_anchors(doc, drawing_part, supported) {
      out.push(anchor.snapshot)
    }
  }
  out
}

///|
/// Compute the expected DrawingML chart anchors for `sheet_state` using the O(1)
/// anchor cache indexed by `sheet_state.axis_op_log().digest()`.
pub fn XlsxContainer::expected_sheet_drawing_anchors(
  self : XlsxContainer,
  sheet_state : @store.SheetState,
) -> Array[DrawingAnchorSnapshot] raise @base.CoreError {
  let supported = supported_ooxml_uris()
  let op_log = sheet_state.axis_op_log()
  let out : Array[DrawingAnchorSnapshot] = []
  for drawing_part in self.sheet_drawing_parts(sheet_state.part_path) {
    guard self.opc.has_part(drawing_part) else {
      policy_reject("drawing part missing: \{drawing_part}")
    }
    let doc = self.opc.read_xml(drawing_part)
    let base_snaps = parsed_anchor_snapshots(
      parse_drawing_anchors(doc, drawing_part, supported),
    )
    let resolved = if op_log.is_empty() {
      base_snaps
    } else {
      self.resolve_drawing_anchors(drawing_part, base_snaps, op_log)
    }
    for snap in resolved {
      out.push(snap)
    }
  }
  out
}

///|
/// Pre-commit guard ensuring no drawing part is shared across sheets and every
/// anchor transforms cleanly through `sheet_state.axis_op_log()` followed by `next_op`.
/// Pre-populates `drawing_anchor_cache` only after all drawing parts pass validation.
fn XlsxContainer::check_drawing_anchors_for_op(
  self : XlsxContainer,
  sheet_state : @store.SheetState,
  next_op : @store.SheetAxisOp,
) -> Unit raise @base.CoreError {
  let drawing_parts = self.sheet_drawing_parts(sheet_state.part_path)
  if drawing_parts.is_empty() {
    return
  }
  let supported = supported_ooxml_uris()
  let op_log = sheet_state.axis_op_log()
  let next_digest = op_log.push(next_op).digest()
  let pending_cache : Array[((String, UInt64), Array[DrawingAnchorSnapshot])] = []
  for drawing_part in drawing_parts {
    for part in self.opc.part_names() {
      if part == sheet_state.part_path || part.has_suffix(".rels") {
        continue
      }
      for other_rel in self.opc.relationships_for(part) {
        if !other_rel.external &&
          other_rel.canonical_kind == DRAWING_REL &&
          other_rel.target == drawing_part {
          policy_reject(
            "sheet \{sheet_state.name} drawing \{drawing_part} is shared with \{part}",
          )
        }
      }
    }
    guard self.opc.has_part(drawing_part) else {
      policy_reject(
        "sheet \{sheet_state.name} drawing part missing: \{drawing_part}",
      )
    }
    let doc = self.opc.read_xml(drawing_part)
    let base_snaps = parsed_anchor_snapshots(
      parse_drawing_anchors(doc, drawing_part, supported),
    )
    let cur_snaps = self.resolve_drawing_anchors(
      drawing_part, base_snaps, op_log,
    )
    let next_snaps = apply_axis_op_to_anchors(cur_snaps, next_op)
    pending_cache.push(((drawing_part, next_digest), next_snaps))
  }
  for entry in pending_cache {
    self.drawing_anchor_cache[entry.0] = entry.1
  }
}

///|
fn push_coord_patch_if_changed(
  doc : @xml.XmlDocument,
  patches : Array[@xml.XmlPatch],
  node_opt : Int32?,
  before : Int32?,
  after : Int32?,
) -> Unit raise @base.CoreError {
  match (node_opt, before, after) {
    (Some(node_id), Some(b), Some(a)) if b != a =>
      patches.push(doc.replace_element_text_patch(node_id, a.to_string()))
    _ => ()
  }
}

///|
/// Emit surgical `PartUpdate`s only for drawing parts whose anchor row/col values changed.
fn XlsxContainer::collect_drawing_anchor_updates(
  self : XlsxContainer,
  state : @store.WorkbookState,
) -> Array[@opc.PartUpdate] raise @base.CoreError {
  let supported = supported_ooxml_uris()
  let updates : Array[@opc.PartUpdate] = []
  for sheet_idx in 0..<state.sheet_count() {
    let sheet = state.sheet_at(sheet_idx)
    let op_log = sheet.axis_op_log()
    if op_log.is_empty() {
      continue
    }
    for drawing_part in self.sheet_drawing_parts(sheet.part_path) {
      guard self.opc.has_part(drawing_part) else { continue }
      let doc = self.opc.read_xml(drawing_part)
      let anchors = parse_drawing_anchors(doc, drawing_part, supported)
      let base_snaps = parsed_anchor_snapshots(anchors)
      let next_snaps = self.resolve_drawing_anchors(
        drawing_part, base_snaps, op_log,
      )
      let patches : Array[@xml.XmlPatch] = []
      for i in 0..<anchors.length() {
        let anchor = anchors[i]
        let next_snap = next_snaps[i]
        push_coord_patch_if_changed(
          doc,
          patches,
          anchor.from_row_node,
          anchor.snapshot.from_row,
          next_snap.from_row,
        )
        push_coord_patch_if_changed(
          doc,
          patches,
          anchor.from_col_node,
          anchor.snapshot.from_col,
          next_snap.from_col,
        )
        push_coord_patch_if_changed(
          doc,
          patches,
          anchor.to_row_node,
          anchor.snapshot.to_row,
          next_snap.to_row,
        )
        push_coord_patch_if_changed(
          doc,
          patches,
          anchor.to_col_node,
          anchor.snapshot.to_col,
          next_snap.to_col,
        )
      }
      if !patches.is_empty() {
        if utf8_decl_patch(doc) is Some(p) {
          patches.push(p)
        }
        let patched = @xml.apply_text_patches(doc.source(), patches)
        updates.push(
          @opc.PartUpdate::SetPart(
            name=drawing_part,
            bytes=@utf8.encode(patched),
            content_type=None,
          ),
        )
      }
    }
  }
  updates
}
