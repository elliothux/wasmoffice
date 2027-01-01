///|
/// DrawingML pure-chart layout anchor parsing, pre-commit structural validation,
/// axis transformation (supporting O(1) persistent `SheetState::axis_op_log`),
/// and offset/endpoint ordering enforcement.

///|
/// Normalized snapshot of one DrawingML chart anchor (0-based DrawingML coordinates and EMU offsets).
#derive(Debug, Eq)
pub struct DrawingAnchorSnapshot {
  drawing_part : String
  anchor_index : Int32
  kind : String
  edit_as : String
  from_row : Int32?
  from_col : Int32?
  from_row_offset : Int64?
  from_col_offset : Int64?
  to_row : Int32?
  to_col : Int32?
  to_row_offset : Int64?
  to_col_offset : Int64?
}

///|
priv struct ParsedDrawingAnchor {
  snapshot : DrawingAnchorSnapshot
  from_row_node : Int32?
  from_col_node : Int32?
  to_row_node : Int32?
  to_col_node : Int32?
}

///|
fn[T] capacity_overflow_reject(detail : String) -> T raise @base.CoreError {
  raise @base.ResourceViolation(
    reason="sheet_capacity_overflow: \{detail}",
    resource=None,
  )
}

///|
fn find_drawing_child(
  doc : @xml.XmlDocument,
  parent_id : Int32,
  local_name : String,
  supported : Array[String],
) -> Int32? raise @base.CoreError {
  for cid in @xml.effective_children(doc, parent_id, supported) {
    let child = doc.node(cid).unwrap()
    if child.local_name == local_name &&
      child.canonical_namespace_uri() == SPREADSHEETDRAWING_NS {
      return Some(cid)
    }
  }
  None
}

///|
fn parse_anchor_coord_child(
  doc : @xml.XmlDocument,
  marker_id : Int32,
  local_name : String,
  max_exclusive : Int32,
  supported : Array[String],
  drawing_part : String,
  anchor_index : Int32,
) -> (Int32, Int32) raise @base.CoreError {
  guard find_drawing_child(doc, marker_id, local_name, supported)
    is Some(node_id) else {
    policy_reject(
      "drawing \{drawing_part} anchor \{anchor_index} missing <xdr:\{local_name}>",
    )
  }
  let node = doc.node(node_id).unwrap()
  guard node.children.is_empty() else {
    policy_reject(
      "drawing \{drawing_part} anchor \{anchor_index} <xdr:\{local_name}> has child elements",
    )
  }
  let val = parse_non_negative_int(
    node.text,
    "drawing \{drawing_part} anchor \{anchor_index} \{local_name}",
  )
  guard val >= 0 && val < max_exclusive else {
    policy_reject(
      "drawing \{drawing_part} anchor \{anchor_index} \{local_name}=\{val} out of bounds",
    )
  }
  (val, node_id)
}

///|
fn parse_anchor_offset_child(
  doc : @xml.XmlDocument,
  marker_id : Int32,
  local_name : String,
  supported : Array[String],
  drawing_part : String,
  anchor_index : Int32,
) -> Int64 raise @base.CoreError {
  guard find_drawing_child(doc, marker_id, local_name, supported)
    is Some(node_id) else {
    policy_reject(
      "drawing \{drawing_part} anchor \{anchor_index} missing <xdr:\{local_name}>",
    )
  }
  let node = doc.node(node_id).unwrap()
  guard node.children.is_empty() else {
    policy_reject(
      "drawing \{drawing_part} anchor \{anchor_index} <xdr:\{local_name}> has child elements",
    )
  }
  parse_non_negative_int64(
    node.text,
    "drawing \{drawing_part} anchor \{anchor_index} \{local_name}",
  )
}

///|
fn parse_drawing_anchors(
  doc : @xml.XmlDocument,
  drawing_part : String,
  supported : Array[String],
) -> Array[ParsedDrawingAnchor] raise @base.CoreError {
  let root = doc.root()
  if root.local_name != "wsDr" ||
    root.canonical_namespace_uri() != SPREADSHEETDRAWING_NS {
    policy_reject(
      "drawing \{drawing_part} root <\{root.qualified_name}> is not wsDr",
    )
  }
  let out : Array[ParsedDrawingAnchor] = []
  let mut anchor_index = 0
  for cid in @xml.effective_children(doc, root.id, supported) {
    let node = doc.node(cid).unwrap()
    if node.canonical_namespace_uri() != SPREADSHEETDRAWING_NS {
      policy_reject(
        "drawing \{drawing_part} contains non-drawing element <\{node.qualified_name}>",
      )
    }
    match node.local_name {
      "twoCellAnchor" => {
        let edit_as = match node.attribute("editAs") {
          None | Some("twoCell") => "twoCell"
          Some("oneCell") => "oneCell"
          Some("absolute") => "absolute"
          Some(other) =>
            policy_reject(
              "drawing \{drawing_part} anchor \{anchor_index} has unknown editAs '\{other}'",
            )
        }
        guard find_drawing_child(doc, cid, "from", supported) is Some(from_id) else {
          policy_reject(
            "drawing \{drawing_part} anchor \{anchor_index} missing <xdr:from>",
          )
        }
        guard find_drawing_child(doc, cid, "to", supported) is Some(to_id) else {
          policy_reject(
            "drawing \{drawing_part} anchor \{anchor_index} missing <xdr:to>",
          )
        }
        let (from_col, from_col_node) = parse_anchor_coord_child(
          doc,
          from_id,
          "col",
          @store.MAX_COL,
          supported,
          drawing_part,
          anchor_index,
        )
        let from_col_offset = parse_anchor_offset_child(
          doc, from_id, "colOff", supported, drawing_part, anchor_index,
        )
        let (from_row, from_row_node) = parse_anchor_coord_child(
          doc,
          from_id,
          "row",
          @store.MAX_ROW,
          supported,
          drawing_part,
          anchor_index,
        )
        let from_row_offset = parse_anchor_offset_child(
          doc, from_id, "rowOff", supported, drawing_part, anchor_index,
        )
        let (to_col, to_col_node) = parse_anchor_coord_child(
          doc,
          to_id,
          "col",
          @store.MAX_COL,
          supported,
          drawing_part,
          anchor_index,
        )
        let to_col_offset = parse_anchor_offset_child(
          doc, to_id, "colOff", supported, drawing_part, anchor_index,
        )
        let (to_row, to_row_node) = parse_anchor_coord_child(
          doc,
          to_id,
          "row",
          @store.MAX_ROW,
          supported,
          drawing_part,
          anchor_index,
        )
        let to_row_offset = parse_anchor_offset_child(
          doc, to_id, "rowOff", supported, drawing_part, anchor_index,
        )
        if to_row < from_row ||
          (to_row == from_row && to_row_offset < from_row_offset) ||
          to_col < from_col ||
          (to_col == from_col && to_col_offset < from_col_offset) {
          policy_reject(
            "drawing \{drawing_part} anchor \{anchor_index} has inverted coordinates",
          )
        }
        out.push(ParsedDrawingAnchor::{
          snapshot: DrawingAnchorSnapshot::{
            drawing_part,
            anchor_index,
            kind: "twoCellAnchor",
            edit_as,
            from_row: Some(from_row),
            from_col: Some(from_col),
            from_row_offset: Some(from_row_offset),
            from_col_offset: Some(from_col_offset),
            to_row: Some(to_row),
            to_col: Some(to_col),
            to_row_offset: Some(to_row_offset),
            to_col_offset: Some(to_col_offset),
          },
          from_row_node: Some(from_row_node),
          from_col_node: Some(from_col_node),
          to_row_node: Some(to_row_node),
          to_col_node: Some(to_col_node),
        })
        anchor_index += 1
      }
      "oneCellAnchor" => {
        guard find_drawing_child(doc, cid, "from", supported) is Some(from_id) else {
          policy_reject(
            "drawing \{drawing_part} anchor \{anchor_index} missing <xdr:from>",
          )
        }
        let (from_col, from_col_node) = parse_anchor_coord_child(
          doc,
          from_id,
          "col",
          @store.MAX_COL,
          supported,
          drawing_part,
          anchor_index,
        )
        let from_col_offset = parse_anchor_offset_child(
          doc, from_id, "colOff", supported, drawing_part, anchor_index,
        )
        let (from_row, from_row_node) = parse_anchor_coord_child(
          doc,
          from_id,
          "row",
          @store.MAX_ROW,
          supported,
          drawing_part,
          anchor_index,
        )
        let from_row_offset = parse_anchor_offset_child(
          doc, from_id, "rowOff", supported, drawing_part, anchor_index,
        )
        out.push(ParsedDrawingAnchor::{
          snapshot: DrawingAnchorSnapshot::{
            drawing_part,
            anchor_index,
            kind: "oneCellAnchor",
            edit_as: "oneCell",
            from_row: Some(from_row),
            from_col: Some(from_col),
            from_row_offset: Some(from_row_offset),
            from_col_offset: Some(from_col_offset),
            to_row: None,
            to_col: None,
            to_row_offset: None,
            to_col_offset: None,
          },
          from_row_node: Some(from_row_node),
          from_col_node: Some(from_col_node),
          to_row_node: None,
          to_col_node: None,
        })
        anchor_index += 1
      }
      "absoluteAnchor" => {
        out.push(ParsedDrawingAnchor::{
          snapshot: DrawingAnchorSnapshot::{
            drawing_part,
            anchor_index,
            kind: "absoluteAnchor",
            edit_as: "absolute",
            from_row: None,
            from_col: None,
            from_row_offset: None,
            from_col_offset: None,
            to_row: None,
            to_col: None,
            to_row_offset: None,
            to_col_offset: None,
          },
          from_row_node: None,
          from_col_node: None,
          to_row_node: None,
          to_col_node: None,
        })
        anchor_index += 1
      }
      other => policy_reject("drawing \{drawing_part} contains <\{other}>")
    }
  }
  out
}

///|
fn XlsxContainer::sheet_drawing_parts(
  self : XlsxContainer,
  sheet_part : String,
) -> Array[String] raise @base.CoreError {
  let out : Array[String] = []
  for rel in self.opc.relationships_for(sheet_part) {
    if !rel.external && rel.canonical_kind == DRAWING_REL {
      out.push(rel.target)
    }
  }
  out.sort()
  out
}

///|
fn drawing_map_pos_move(
  old_pos : Int32,
  from : Int32,
  count : Int32,
  to : Int32,
) -> Int32 {
  let from_end = from + count - 1
  if old_pos >= from && old_pos <= from_end {
    to + (old_pos - from)
  } else {
    let rem_pos = if old_pos < from { old_pos } else { old_pos - count }
    if rem_pos < to {
      rem_pos
    } else {
      rem_pos + count
    }
  }
}

///|
/// Return the moved span iff every position in `[start, end]` remains contiguous in exact order.
fn drawing_map_span_move(
  start : Int32,
  end : Int32,
  from : Int32,
  count : Int32,
  to : Int32,
) -> (Int32, Int32)? {
  if from == to {
    return Some((start, end))
  }
  let from_end = from + count - 1
  if start >= from && end <= from_end {
    return Some((to + (start - from), to + (end - from)))
  }
  if end < from {
    if start < to && to <= end {
      return None
    }
    return Some(
      (
        drawing_map_pos_move(start, from, count, to),
        drawing_map_pos_move(end, from, count, to),
      ),
    )
  }
  if start > from_end {
    let rem_start = start - count
    let rem_end = end - count
    if rem_start < to && to <= rem_end {
      return None
    }
    return Some(
      (
        drawing_map_pos_move(start, from, count, to),
        drawing_map_pos_move(end, from, count, to),
      ),
    )
  }
  None
}

///|
fn validate_axis_op_bounds(
  op : @store.SheetAxisOp,
) -> Unit raise @base.CoreError {
  match op {
    InsertRows(at~, count~) | DeleteRows(at~, count~) =>
      if at < 1 ||
        at > @store.MAX_ROW ||
        count <= 0 ||
        count > @store.MAX_ROW - at + 1 {
        raise @base.InvalidTarget(
          reason="invalid structural edit bounds: at=\{at}, count=\{count}",
        )
      }
    MoveRows(from~, count~, to~) =>
      if from < 1 ||
        from > @store.MAX_ROW ||
        to < 1 ||
        to > @store.MAX_ROW ||
        count <= 0 ||
        count > @store.MAX_ROW - from + 1 ||
        count > @store.MAX_ROW - to + 1 {
        raise @base.InvalidTarget(
          reason="invalid structural edit bounds: from=\{from}, count=\{count}, to=\{to}",
        )
      }
    InsertCols(at~, count~) | DeleteCols(at~, count~) =>
      if at < 1 ||
        at > @store.MAX_COL ||
        count <= 0 ||
        count > @store.MAX_COL - at + 1 {
        raise @base.InvalidTarget(
          reason="invalid structural edit bounds: at=\{at}, count=\{count}",
        )
      }
    MoveCols(from~, count~, to~) =>
      if from < 1 ||
        from > @store.MAX_COL ||
        to < 1 ||
        to > @store.MAX_COL ||
        count <= 0 ||
        count > @store.MAX_COL - from + 1 ||
        count > @store.MAX_COL - to + 1 {
        raise @base.InvalidTarget(
          reason="invalid structural edit bounds: from=\{from}, count=\{count}, to=\{to}",
        )
      }
  }
}

///|
fn transform_two_cell_axis(
  edit_as : String,
  p1 : Int32,
  p2 : Int32,
  from_off : Int64,
  to_off : Int64,
  max_limit : Int32,
  is_insert : Bool,
  is_delete : Bool,
  a : Int32,
  count : Int32,
  to : Int32,
  label : String,
) -> (Int32, Int32) raise @base.CoreError {
  if edit_as == "absolute" {
    return (p1, p2)
  }
  if edit_as == "twoCell" {
    if is_insert {
      if p2 >= a && p2 > max_limit - count {
        capacity_overflow_reject("\{label} overflows past \{max_limit}")
      }
      let np1 = if p1 >= a { p1 + count } else { p1 }
      let np2 = if p2 >= a { p2 + count } else { p2 }
      if np2 > max_limit {
        capacity_overflow_reject("\{label} overflows past \{max_limit}")
      }
      if np2 < np1 || (np2 == np1 && to_off < from_off) {
        policy_reject(
          "drawing_anchor_inverted: \{label}, from_off=\{from_off}, to_off=\{to_off}",
        )
      }
      return (np1, np2)
    }
    if is_delete {
      let del_end = a + count - 1
      if p1 >= a && p2 <= del_end {
        policy_reject("drawing_anchor_deleted: \{label}")
      }
      let np1 = if p1 < a { p1 } else if p1 > del_end { p1 - count } else { a }
      let np2 = if p2 < a {
        p2
      } else if p2 > del_end {
        p2 - count
      } else {
        a - 1
      }
      if np1 < 1 || np2 < np1 {
        policy_reject("drawing_anchor_deleted: \{label}")
      }
      if np2 == np1 && to_off <= from_off {
        policy_reject(
          "drawing_anchor_inverted: deleting rows/cols collapses or inverts anchor endpoints (\{label}, from_off=\{from_off}, to_off=\{to_off})",
        )
      }
      return (np1, np2)
    }
    match drawing_map_span_move(p1, p2, a, count, to) {
      Some((np1, np2)) => {
        if np1 < 1 || np2 > max_limit {
          capacity_overflow_reject("\{label} overflows past \{max_limit}")
        }
        if np2 < np1 || (np2 == np1 && to_off < from_off) {
          policy_reject(
            "drawing_anchor_inverted: \{label}, from_off=\{from_off}, to_off=\{to_off}",
          )
        }
        (np1, np2)
      }
      None => policy_reject("drawing_anchor_split_by_move: \{label}")
    }
  } else {
    // edit_as == "oneCell"
    let np1 = if is_insert {
      if p1 >= a {
        if p1 > max_limit - count {
          capacity_overflow_reject("\{label} overflows past \{max_limit}")
        }
        p1 + count
      } else {
        p1
      }
    } else if is_delete {
      let del_end = a + count - 1
      if p1 < a {
        p1
      } else if p1 > del_end {
        p1 - count
      } else {
        a
      }
    } else {
      drawing_map_pos_move(p1, a, count, to)
    }
    let delta = np1 - p1
    if delta > 0 && p2 > max_limit - delta {
      capacity_overflow_reject("\{label} overflows past \{max_limit}")
    }
    let np2 = p2 + delta
    if np2 > max_limit {
      capacity_overflow_reject("\{label} overflows past \{max_limit}")
    }
    if np1 < 1 || np2 < np1 {
      policy_reject("drawing_anchor_deleted: \{label}")
    }
    if np2 == np1 && to_off < from_off {
      policy_reject(
        "drawing_anchor_inverted: \{label}, from_off=\{from_off}, to_off=\{to_off}",
      )
    }
    (np1, np2)
  }
}

///|
fn transform_one_cell_axis(
  p1 : Int32,
  max_limit : Int32,
  is_insert : Bool,
  is_delete : Bool,
  a : Int32,
  count : Int32,
  to : Int32,
  label : String,
) -> Int32 raise @base.CoreError {
  let np1 = if is_insert {
    if p1 >= a {
      if p1 > max_limit - count {
        capacity_overflow_reject("\{label} overflows past \{max_limit}")
      }
      p1 + count
    } else {
      p1
    }
  } else if is_delete {
    let del_end = a + count - 1
    if p1 < a {
      p1
    } else if p1 > del_end {
      p1 - count
    } else {
      a
    }
  } else {
    drawing_map_pos_move(p1, a, count, to)
  }
  if np1 < 1 || np1 > max_limit {
    capacity_overflow_reject("\{label} overflows past \{max_limit}")
  }
  np1
}

///|
fn apply_axis_op_to_anchor(
  snap : DrawingAnchorSnapshot,
  op : @store.SheetAxisOp,
) -> DrawingAnchorSnapshot raise @base.CoreError {
  if snap.kind == "absoluteAnchor" || snap.edit_as == "absolute" {
    return snap
  }
  validate_axis_op_bounds(op)
  let (is_row, is_insert, is_delete, a, count, to) = match op {
    InsertRows(at~, count~) => (true, true, false, at, count, 0)
    DeleteRows(at~, count~) => (true, false, true, at, count, 0)
    MoveRows(from~, count~, to~) => (true, false, false, from, count, to)
    InsertCols(at~, count~) => (false, true, false, at, count, 0)
    DeleteCols(at~, count~) => (false, false, true, at, count, 0)
    MoveCols(from~, count~, to~) => (false, false, false, from, count, to)
  }
  let max_limit = if is_row { @store.MAX_ROW } else { @store.MAX_COL }
  let label = "\{snap.drawing_part}#\{snap.anchor_index}"
  if snap.kind == "twoCellAnchor" {
    guard snap.from_row is Some(fr0) &&
      snap.from_col is Some(fc0) &&
      snap.from_row_offset is Some(fro) &&
      snap.from_col_offset is Some(fco) &&
      snap.to_row is Some(tr0) &&
      snap.to_col is Some(tc0) &&
      snap.to_row_offset is Some(tro) &&
      snap.to_col_offset is Some(tco) else {
      policy_reject("drawing anchor missing coordinates or offsets: \{label}")
    }
    if is_row {
      let (nr1, nr2) = transform_two_cell_axis(
        snap.edit_as,
        fr0 + 1,
        tr0 + 1,
        fro,
        tro,
        max_limit,
        is_insert,
        is_delete,
        a,
        count,
        to,
        label,
      )
      DrawingAnchorSnapshot::{
        drawing_part: snap.drawing_part,
        anchor_index: snap.anchor_index,
        kind: snap.kind,
        edit_as: snap.edit_as,
        from_row: Some(nr1 - 1),
        from_col: snap.from_col,
        from_row_offset: snap.from_row_offset,
        from_col_offset: snap.from_col_offset,
        to_row: Some(nr2 - 1),
        to_col: snap.to_col,
        to_row_offset: snap.to_row_offset,
        to_col_offset: snap.to_col_offset,
      }
    } else {
      let (nc1, nc2) = transform_two_cell_axis(
        snap.edit_as,
        fc0 + 1,
        tc0 + 1,
        fco,
        tco,
        max_limit,
        is_insert,
        is_delete,
        a,
        count,
        to,
        label,
      )
      DrawingAnchorSnapshot::{
        drawing_part: snap.drawing_part,
        anchor_index: snap.anchor_index,
        kind: snap.kind,
        edit_as: snap.edit_as,
        from_row: snap.from_row,
        from_col: Some(nc1 - 1),
        from_row_offset: snap.from_row_offset,
        from_col_offset: snap.from_col_offset,
        to_row: snap.to_row,
        to_col: Some(nc2 - 1),
        to_row_offset: snap.to_row_offset,
        to_col_offset: snap.to_col_offset,
      }
    }
  } else {
    // oneCellAnchor
    guard snap.from_row is Some(fr0) &&
      snap.from_col is Some(fc0) &&
      snap.from_row_offset is Some(_) &&
      snap.from_col_offset is Some(_) else {
      policy_reject("drawing anchor missing coordinates or offsets: \{label}")
    }
    if is_row {
      let nr1 = transform_one_cell_axis(
        fr0 + 1,
        max_limit,
        is_insert,
        is_delete,
        a,
        count,
        to,
        label,
      )
      DrawingAnchorSnapshot::{
        drawing_part: snap.drawing_part,
        anchor_index: snap.anchor_index,
        kind: snap.kind,
        edit_as: snap.edit_as,
        from_row: Some(nr1 - 1),
        from_col: snap.from_col,
        from_row_offset: snap.from_row_offset,
        from_col_offset: snap.from_col_offset,
        to_row: None,
        to_col: None,
        to_row_offset: None,
        to_col_offset: None,
      }
    } else {
      let nc1 = transform_one_cell_axis(
        fc0 + 1,
        max_limit,
        is_insert,
        is_delete,
        a,
        count,
        to,
        label,
      )
      DrawingAnchorSnapshot::{
        drawing_part: snap.drawing_part,
        anchor_index: snap.anchor_index,
        kind: snap.kind,
        edit_as: snap.edit_as,
        from_row: snap.from_row,
        from_col: Some(nc1 - 1),
        from_row_offset: snap.from_row_offset,
        from_col_offset: snap.from_col_offset,
        to_row: None,
        to_col: None,
        to_row_offset: None,
        to_col_offset: None,
      }
    }
  }
}

///|
fn apply_axis_op_to_anchors(
  snaps : Array[DrawingAnchorSnapshot],
  op : @store.SheetAxisOp,
) -> Array[DrawingAnchorSnapshot] raise @base.CoreError {
  let out : Array[DrawingAnchorSnapshot] = Array(capacity=snaps.length())
  for snap in snaps {
    out.push(apply_axis_op_to_anchor(snap, op))
  }
  out
}
