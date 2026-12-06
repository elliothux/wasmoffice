///|
priv enum TableDivider {
  Row(Int32)
  Column(Int32)
}

///|
fn TableDivider::axis(self : TableDivider) -> String {
  match self {
    Row(_) => "row"
    Column(_) => "column"
  }
}

///|
fn Session::table_divider_at(
  self : Session,
  object : Object,
  x : Double,
  y : Double,
  tolerance : Double,
) -> TableDivider? raise @failure.Failure {
  guard object.is_canvas_target() &&
    object.table is Some(table) &&
    object.geometry is Some(geometry) else {
    return None
  }
  let inverse = geometry.matrix.inverse()
  let (px, py) = inverse.point(x, y)
  guard px > 0 && px < geometry.width && py > 0 && py < geometry.height else {
    return None
  }
  let logical_x = if table.rtl { table.column_edge(0) - px } else { px }
  let mut row = 0
  let mut row_edge = table.rows[0].height
  while row + 1 < table.rows.length() && py > row_edge {
    row += 1
    row_edge += table.rows[row].height
  }
  let mut column = 0
  let mut column_edge = table.widths[0]
  while column + 1 < table.widths.length() && logical_x > column_edge {
    column += 1
    column_edge += table.widths[column]
  }
  let mut divider = None
  let mut distance = tolerance
  let x_scale = (inverse.a * inverse.a + inverse.c * inverse.c).sqrt()
  let y_scale = (inverse.b * inverse.b + inverse.d * inverse.d).sqrt()
  let mut edge = 0.0
  for i in 1..<table.widths.length() {
    edge += table.widths[i - 1]
    let delta = (logical_x - edge).abs() / x_scale
    if delta <= distance && table.owners[row][i - 1] != table.owners[row][i] {
      divider = Some(Column(i))
      distance = delta
    }
  }
  edge = 0
  for i in 1..<table.rows.length() {
    edge += table.rows[i - 1].height
    let delta = (py - edge).abs() / y_scale
    if delta <= tolerance &&
      (divider is None || delta < distance) &&
      table.owners[i - 1][column] != table.owners[i][column] {
      divider = Some(Row(i))
      distance = delta
    }
  }
  guard divider is Some(_) else { return None }
  let selection_locked = object.source
    .child("nvGraphicFramePr", uri=presentation_uri)
    .bind(nv => nv.child("cNvGraphicFramePr", uri=presentation_uri))
    .bind(properties => properties.child("graphicFrameLocks"))
    .map(locks => flag(locks.node, "noSelect"))
    .unwrap_or(false)
  guard !selection_locked &&
    self
    .table_geometry_reason(object, { ..self.selection, mode: "object", })
    .is_empty() &&
    self.object_edit_reason(object, "transform").is_empty() else {
    return None
  }
  divider
}

///|
/// Start an internal divider drag. Tolerance is in slide points.
pub fn Session::begin_table_divider(
  self : Session,
  revision : Int32,
  layout_id : Int32,
  x : Double,
  y : Double,
  tolerance : Double,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  self.check_idle()
  guard self.selection.objects.length() == 1 else {
    @failure.reject(
      "invalid-operation", "Select one table before dragging a divider",
    )
  }
  let hit = self.hit(
    layout_id,
    x,
    y,
    tolerance,
    text=self.selection.mode == "text",
  )
  let original = self.current()
  let object = original.object(self.selection.object)
  guard hit is { "object": String(id), "tableDivider": String(_), .. } &&
    id == object.id &&
    self.table_divider_at(object, x, y, tolerance) is Some(divider) else {
    @failure.reject(
      "invalid-operation", "No editable divider in the selected table",
    )
  }
  let previous_view = self.view
  let previous_input_group = self.input_group
  ignore(
    self.begin_gesture(revision, "table-divider", table_divider=Some(divider)),
  )
  errdefer {
    self.candidate = None
    self.view = previous_view
    self.input_group = previous_input_group
  }
  self.query()
}

///|
/// Preview relative to the committed table, using a total slide-space delta.
pub fn Session::preview_table_divider(
  self : Session,
  revision : Int32,
  id : Int32,
  dx : Double,
  dy : Double,
  probe : @layout.TextProbe,
  profile : Map[String, String],
) -> Json raise @failure.Failure {
  let candidate = self.gesture(revision, id)
  guard candidate.table_divider is Some(divider) &&
    !dx.is_nan() &&
    !dx.is_inf() &&
    !dy.is_nan() &&
    !dy.is_inf() else {
    @failure.reject("invalid-transform", "Invalid table divider drag")
  }
  let original = self.source_slide(candidate.selection.slide)
  let object = original.object(candidate.selection.object)
  let changes = table_divider_changes(
    object,
    divider,
    dx.clamp(min=-1000000000, max=1000000000),
    dy.clamp(min=-1000000000, max=1000000000),
  )
  let (slide, edit) = if changes.is_empty() {
    (original, None)
  } else {
    let (slide, edit) = self.prepare_table(
      original,
      changes,
      object.id,
      probe,
      profile,
    ) catch {
      @failure.Failure(
        code="limit-exceeded",
        message="Table height exceeds budget"
        | "Native table height exceeds budget",
        ..
      )
      | @failure.Failure(
        code="layout-overflow",
        message="Text frame has no usable line width"
        | "Paragraph fragment has no usable line area"
        | "A grapheme or inline image exceeds line width"
        | "Paragraph marker leaves no text width",
        ..
      )
      | @failure.Failure(
        code="protected-content",
        message="Table cell margins leave no text width"
        | "Cell margins leave no vertical text width"
        | "Table grid dimensions must remain positive",
        ..
      ) => return self.query()
      error => raise error
    }
    let (slide, edit) = if divider is Row(index) {
      let before = object.table.unwrap()
      let after = slide.object(object.id).table.unwrap()
      for i, row in before.rows {
        if i != index - 1 &&
          row.source.node.attribute("h") !=
          after.rows[i].source.node.attribute("h") {
          return self.query()
        }
      }
      guard row_divider_anchor_changes(object, slide.object(object.id), index)
        is Some(anchor_changes) else {
        return self.query()
      }
      if anchor_changes.is_empty() {
        (slide, edit)
      } else {
        self.prepare(original, anchor_changes)
      }
    } else {
      (slide, edit)
    }
    if slide.tree.document.source() == original.tree.document.source() {
      (original, None)
    } else {
      (slide, Some(edit))
    }
  }
  let previous_view = self.view
  errdefer {
    self.candidate = Some(candidate)
    self.view = previous_view
  }
  self.candidate = Some({ ..candidate, slide, edit, })
  self.view = None
  self.query()
}

///|
fn table_divider_changes(
  object : Object,
  divider : TableDivider,
  dx : Double,
  dy : Double,
) -> Array[@xml.SourceChange] raise @failure.Failure {
  let geometry = object.geometry.unwrap()
  let inverse = geometry.matrix.inverse()
  let parent = object.source.parent_matrix()
  let table = object.table.unwrap()
  match divider {
    Column(index) => {
      let grid = object.source
        .child("graphic")
        .unwrap()
        .child("graphicData")
        .unwrap()
        .child("tbl")
        .unwrap()
        .child("tblGrid")
        .unwrap()
      let nodes = grid.tree.all(grid.node.id, "gridCol")
      let first = nodes[index - 1]
      let second = nodes[index]
      let before = number(first.attribute("w").unwrap(), 1, 182880000).to_int64()
      let next = number(second.attribute("w").unwrap(), 1, 182880000).to_int64()
      let sx = (parent.a * parent.a + parent.b * parent.b).sqrt()
      let component = inverse.a * dx + inverse.c * dy
      let delta = (component * (if table.rtl { -1 } else { 1 }) / sx * 12700).round()
      let minimum = (0.1 / sx * 12700).ceil().max(1)
      let width = (before.to_double() + delta)
        .max(minimum.min(before.to_double()))
        .min((before + next).to_double() - minimum.min(next.to_double()))
        .to_int64()
      if width == before {
        []
      } else {
        [
          attribute_change(
            { tree: grid.tree, node: first, },
            "w",
            width.to_string(),
          ),
          attribute_change(
            { tree: grid.tree, node: second, },
            "w",
            (before + next - width).to_string(),
          ),
        ]
      }
    }
    Row(index) => {
      let row = table.rows[index - 1].source
      let before = number(row.node.attribute("h").unwrap(), 1, 182880000).to_int64()
      let sy = (parent.c * parent.c + parent.d * parent.d).sqrt()
      let component = inverse.b * dx + inverse.d * dy
      let delta = (component / sy * 12700).round()
      let extent = object.source
        .child("xfrm", uri=presentation_uri)
        .unwrap()
        .child("ext")
        .unwrap()
      let total = table.rows.fold(init=0L, (sum, item) => {
        sum +
        number(item.source.node.attribute("h").unwrap(), 1, 182880000).to_int64()
      })
      let max_total = (14400.0 / sy * 12700).floor().min(182880000)
      let minimum = (0.1 / sy * 12700).ceil().max(1)
      let height = (before.to_double() + delta)
        .max(minimum.min(before.to_double()))
        .min(max_total.max(total.to_double()) - (total - before).to_double())
        .to_int64()
      if height == before {
        []
      } else {
        [
          attribute_change(row, "h", height.to_string()),
          attribute_change(extent, "cy", (total - before + height).to_string()),
        ]
      }
    }
  }
}

///|
fn row_divider_anchor_changes(
  before : Object,
  after : Object,
  index : Int32,
) -> Array[@xml.SourceChange]? raise @failure.Failure {
  let geometry = before.geometry.unwrap()
  if !geometry.flip_y &&
    (geometry.rotation == 0 || geometry.rotation.abs() == 360) {
    return Some([])
  }
  let transform = before.source.child("xfrm", uri=presentation_uri).unwrap()
  let extent = transform.child("ext").unwrap()
  let fitted_extent = after.source
    .child("xfrm", uri=presentation_uri)
    .unwrap()
    .child("ext")
    .unwrap()
  let fitted_height = fitted_extent.node.attribute("cy").unwrap()
  let delta = number(fitted_height, 1, 182880000) -
    number(extent.node.attribute("cy").unwrap(), 1, 182880000)
  if delta == 0 {
    return Some([])
  }
  let matrix = object_matrix(
    0,
    0,
    0,
    0,
    geometry.rotation,
    geometry.flip_x,
    geometry.flip_y,
  )
  let off = transform.child("off")
  let x = number(
    off.bind(off => off.node.attribute("x")).unwrap_or("0"),
    -182880000,
    182880000,
  )
  let y = number(
    off.bind(off => off.node.attribute("y")).unwrap_or("0"),
    -182880000,
    182880000,
  )
  let parent = before.source.parent_matrix()
  let sx = (parent.a * parent.a + parent.b * parent.b).sqrt()
  let sy = (parent.c * parent.c + parent.d * parent.d).sqrt()
  // In geometry_in_parent, height scales by sy before rotation and x offset by sx.
  let next_x = (x + matrix.c * delta * sy / sx / 2).round()
  let next_y = (y + (matrix.d - 1) * delta / 2).round()
  guard next_x.abs() <= 182880000 && next_y.abs() <= 182880000 else {
    return None
  }
  if next_x == x && next_y == y {
    return Some([])
  }
  let row = before.table.unwrap().rows[index - 1].source
  let fitted_row = after.table.unwrap().rows[index - 1].source
  let changes = [
    attribute_change(row, "h", fitted_row.node.attribute("h").unwrap()),
    attribute_change(extent, "cy", fitted_height),
  ]
  let native_x = next_x.to_int64().to_string()
  let native_y = next_y.to_int64().to_string()
  if off is Some(off) {
    if next_x != x {
      changes.push(attribute_change(off, "x", native_x))
    }
    if next_y != y {
      changes.push(attribute_change(off, "y", native_y))
    }
  } else {
    changes.push(
      table_source_change(
        extent,
        "<a:off xmlns:a=\"\{drawing_uri}\" x=\"\{native_x}\" y=\"\{native_y}\"/>",
        before=Some(true),
      ),
    )
  }
  Some(changes)
}
