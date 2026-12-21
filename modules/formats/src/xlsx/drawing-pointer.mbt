///|
pub(all) struct DrawingViewport {
  origin_x : Double
  origin_y : Double
  scroll_x : Double
  scroll_y : Double
}

///|
fn Grid::drawing_delta(
  self : Grid,
  viewport : DrawingViewport,
  dx : Double,
  dy : Double,
) -> (Double, Double) raise @failure.Failure {
  guard [dx, dy].all(v => !v.is_nan() && !v.is_inf() && v.abs() <= 14400) &&
    viewport.origin_x >= 0 &&
    viewport.origin_x <= self.width &&
    viewport.origin_y >= 0 &&
    viewport.origin_y <= self.height &&
    viewport.scroll_x >= 0 &&
    viewport.scroll_x <= 1000000000 &&
    viewport.scroll_y >= 0 &&
    viewport.scroll_y <= 1000000000 else {
    @failure.reject(
      "invalid-viewport", "Invalid worksheet object pointer viewport",
    )
  }
  let boundary_x = self.header_width +
    self.columns.iter().find_first(b => b.frozen).map(b => b.size).unwrap_or(0)
  let boundary_y = self.header_height +
    self.rows.iter().find_first(b => b.frozen).map(b => b.size).unwrap_or(0)
  let x = if self.rtl {
    self.width - viewport.origin_x
  } else {
    viewport.origin_x
  }
  let logical_dx = if self.rtl { -dx } else { dx }
  let logical_dx = logical_dx +
    (if x + logical_dx >= boundary_x { viewport.scroll_x } else { 0 }) -
    (if x >= boundary_x { self.scroll_x } else { 0 })
  let dy = dy +
    (if viewport.origin_y + dy >= boundary_y { viewport.scroll_y } else { 0 }) -
    (if viewport.origin_y >= boundary_y { self.scroll_y } else { 0 })
  (if self.rtl { -logical_dx } else { logical_dx }, dy)
}

///|
priv struct DrawingBox {
  rect : @layout.Border
  clip : @layout.Border
  frame : @layout.Border
  pane : @layout.Border
}

///|
fn Grid::drawing_boxes(self : Grid, object : SheetObject) -> Array[DrawingBox] {
  let regions : Array[DrawingBox] = []
  if !object.visible {
    return regions
  }
  for row in self.rows {
    for column in self.columns {
      let frame = grid_rect(
        {
          ..object.rect,
          x: object.rect.x + self.header_width - column.scroll,
          y: object.rect.y + self.header_height - row.scroll,
        },
        self.width,
        self.rtl,
      )
      let pane = grid_rect(
        {
          x: self.header_width + column.start,
          y: self.header_height + row.start,
          width: column.size,
          height: row.size,
        },
        self.width,
        self.rtl,
      )
      let rect = object.paint_bounds(frame)
      let rect : @layout.Border = if object.kind() == "line" &&
        object.rotation == 0 {
        {
          x: rect.x - (6.0 - rect.width).max(0) / 2,
          y: rect.y - (6.0 - rect.height).max(0) / 2,
          width: rect.width.max(6),
          height: rect.height.max(6),
        }
      } else {
        rect
      }
      let visible = grid_intersection(rect, pane)
      if visible.width > 0 && visible.height > 0 {
        regions.push({ rect, clip: visible, frame, pane, })
      }
    }
  }
  regions
}

///|
fn Grid::drawing_regions(self : Grid, object : SheetObject) -> Array[Json] {
  self
  .drawing_boxes(object)
  .map(box => {
    "rect": box.rect,
    "clip": box.clip,
    "frame": box.frame,
    "pane": box.pane,
  })
}

///|
fn Session::drawing_grid(
  self : Session,
  id : Int32,
) -> Grid raise @failure.Failure {
  self.check()
  guard self.grid is Some(grid) &&
    grid.id == id &&
    grid.revision == self.revision &&
    grid.sheet == self.selection.0 else {
    @failure.reject("stale-layout", "Worksheet object geometry changed")
  }
  grid
}

///|
fn Session::drawing_pointer_state(
  self : Session,
  grid : Grid,
  object : SheetObject?,
  include_shape_text~ : Bool = false,
) -> Json raise @failure.Failure {
  let fields : Map[String, Json] = {
    "revision": Json(self.revision),
    "sheet": Json(grid.sheet),
    "id": object.map(p => Json(p.id)).unwrap_or(Json::null()),
    "regions": Json(object.map(p => grid.drawing_regions(p)).unwrap_or([])),
  }
  if object is Some(p) && (p.media is Some(_) || p.shape is Some(_)) {
    let sheet = self.sheets[self.sheet_index(grid.sheet)]
    let editable = self.dimension_reason(sheet).is_empty()
    fields["rotation"] = Json(p.rotation)
    fields["canRotate"] = Json(editable && p.can_rotate())
    p.write_motion_capabilities(fields)
    if include_shape_text &&
      editable &&
      p.shape_text_editable &&
      p.shape is Some(shape) {
      fields["shapeText"] = Json(shape.text)
    }
  }
  Json(fields)
}

///|
pub fn Session::select_drawing(
  self : Session,
  revision : Int32,
  layout : Int32,
  id : String?,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  let grid = self.drawing_grid(layout)
  let object = id.map(id => {
    let object = grid.objects
      .iter()
      .find_first(p => p.id == id)
      .unwrap_or_else(() => {
        @failure.reject(
          "invalid-operation", "Worksheet object no longer exists",
        )
      })
    guard !grid.drawing_regions(object).is_empty() else {
      @failure.reject("invalid-operation", "Worksheet object is not visible")
    }
    object.check_change(
      false,
      analysis_frame=object.slicer is Some(_) || object.timeline is Some(_),
    )
    object
  })
  self.drawing_selection = object.map(p => (grid.sheet, p.id))
  self.drawing_pointer_state(grid, object, include_shape_text=true)
}

///|
pub fn Session::chart_series_at(
  self : Session,
  revision : Int32,
  layout : Int32,
  id : String,
  x : Double,
  y : Double,
) -> Int32? raise @failure.Failure {
  self.check_revision(revision)
  let grid = self.drawing_grid(layout)
  guard !id.is_empty() && [x, y].all(n => !n.is_nan() && !n.is_inf()) else {
    @failure.reject("invalid-operation", "Invalid worksheet chart point")
  }
  guard x >= 0 &&
    x < grid.width &&
    y >= 0 &&
    y < grid.height &&
    grid.objects.iter().find_first(object => object.id == id) is Some(object) &&
    object.chart is Some((_, chart)) &&
    !chart.has_native_format() &&
    @chart.is_bar_point_chart(chart.data.kind) else {
    return None
  }
  let sheet = self.sheets[self.sheet_index(grid.sheet)]
  guard self.dimension_reason(sheet).is_empty() else { return None }
  object.check_change(false) catch {
    @failure.Failure(code="protected-content", ..) => return None
    error => raise error
  }
  let (probe, _, profile) = grid.dimension_fonts
  for box in grid.drawing_boxes(object) {
    let { rect, clip, .. } = box
    if x >= clip.x &&
      x < clip.x + clip.width &&
      y >= clip.y &&
      y < clip.y + clip.height {
      // Chart painting translates to the pane's full rectangle, even in RTL.
      return chart.data.bar_series_at(
        rect.width,
        rect.height,
        probe,
        profile,
        x - rect.x,
        y - rect.y,
        visible=object.chart_visibility,
      )
    }
  }
  None
}

///|
fn SheetObject::pointer_rect(
  self : SheetObject,
  grid : Grid,
  handle : Int32,
  dx : Double,
  dy : Double,
) -> @layout.Border raise @failure.Failure {
  guard handle >= 0 &&
    handle <= 8 &&
    [dx, dy].all(v => !v.is_nan() && !v.is_inf() && v.abs() <= 14400) else {
    @failure.reject(
      "invalid-operation", "Invalid worksheet object pointer delta",
    )
  }
  let rect = if handle == 0 {
    {
      ..self.rect,
      x: (self.rect.x + (if grid.rtl { -dx } else { dx })).max(0),
      y: (self.rect.y + dy).max(0),
    }
  } else {
    self.resize_from_handle(handle, dx, dy, grid.rtl)
  }
  if self.shape is Some(_) {
    ignore(self.shape_settings(rect).checked(grid.dimensions))
  } else {
    check_picture_rect(self.anchor, rect, grid.dimensions)
  }
  self.check_change(
    false,
    rect~,
    analysis_frame=self.slicer is Some(_) || self.timeline is Some(_),
    from_resize_handle=handle > 0 &&
      (self.shape is Some(_) || self.media is Some(_)),
  )
  rect
}

///|
pub fn Session::drawing_gesture(
  self : Session,
  revision : Int32,
  layout : Int32,
  handle : Int32,
  dx : Double,
  dy : Double,
  commit : Bool,
  probe : @layout.TextProbe,
  profile : Map[String, String],
  images~ : @layout.Images,
  viewport~ : DrawingViewport? = None,
  rotation~ : Int32? = None,
  preview_object_id~ : String? = None,
  save_scene? : (Bytes) -> Int32,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  let grid = self.drawing_grid(layout)
  let sheet = grid.sheet
  let id = match preview_object_id {
    Some(id) => {
      guard handle == 9 && !commit && !id.is_empty() else {
        @failure.reject(
          "invalid-operation", "A preview object ID requires a worksheet rotation preview",
        )
      }
      id
    }
    None => {
      guard self.drawing_selection is Some((selected_sheet, id)) &&
        selected_sheet == sheet else {
        @failure.reject("invalid-operation", "Select a worksheet object first")
      }
      id
    }
  }
  let object = grid.objects
    .iter()
    .find_first(p => p.id == id)
    .unwrap_or_else(() => {
      @failure.reject("invalid-operation", "Worksheet object no longer exists")
    })
  let angle = if handle == 9 {
    guard rotation is Some(angle) && angle >= 0 && angle < 21600000 else {
      @failure.reject("invalid-operation", "Invalid worksheet object rotation")
    }
    let reason = self.dimension_reason(self.sheets[self.sheet_index(sheet)])
    guard reason.is_empty() else {
      @failure.reject("protected-content", reason)
    }
    guard object.can_rotate() else {
      @failure.reject(
        "protected-content", "Worksheet drawing rotation is locked or unsupported",
      )
    }
    angle
  } else {
    guard rotation is None else {
      @failure.reject(
        "invalid-operation", "Rotation is only valid for the worksheet rotation handle",
      )
    }
    object.rotation
  }
  let (dx, dy) = match viewport {
    Some(viewport) => {
      let (x, y) = grid.drawing_delta(viewport, dx, dy)
      (
        if object.rotation == 0 && (handle == 5 || handle == 7) {
          0.0
        } else {
          x
        },
        if object.rotation == 0 && (handle == 6 || handle == 8) {
          0.0
        } else {
          y
        },
      )
    }
    None => (dx, dy)
  }
  let rect = if handle == 9 {
    object.rect
  } else {
    object.pointer_rect(grid, handle, dx, dy)
  }
  let scroll_x = viewport.map(v => v.scroll_x).unwrap_or(grid.scroll_x)
  let scroll_y = viewport.map(v => v.scroll_y).unwrap_or(grid.scroll_y)
  if (rect.x, rect.y, rect.width, rect.height) ==
    (object.rect.x, object.rect.y, object.rect.width, object.rect.height) &&
    angle == object.rotation &&
    scroll_x == grid.scroll_x &&
    scroll_y == grid.scroll_y {
    return {
      "query": if commit {
        self.query()
      } else {
        Json::null()
      },
      "drawing": Json::null(),
      "selection": self.drawing_pointer_state(grid, Some(object)),
    }
  }
  if handle == 9 && !commit {
    let rotated = { ..object, rotation: angle, }
    let objects = grid.objects.map(p => if p.id == id { rotated } else { p })
    let view = { ..self, }
    let drawing = view.build_viewport(
      sheet,
      scroll_x,
      scroll_y,
      grid.width,
      grid.height,
      probe,
      profile,
      images~,
      screen_scale=grid.key.screen_scale,
      preview_objects=Some(objects),
      save_scene?,
    )
    self.grid_id = view.grid_id
    return {
      "query": Json::null(),
      "drawing": drawing,
      "selection": self.drawing_pointer_state(view.grid.unwrap(), Some(rotated)),
    }
  }
  let sheet_index = self.sheet_index(sheet)
  let original_sheet = self.sheets[sheet_index]
  let measured = if object.media is Some(_) || object.shape is Some(_) {
    grid.measured_dimensions(probe, probe.font_info().length(), profile)
  } else {
    None
  }
  let view = if commit {
    self
  } else {
    { ..self, history: [], redo: [], history_bytes: 0, }
  }
  // The core computed rect from the opposite edge or corner above.
  let from_resize_handle = handle >= 1 && handle <= 8
  let mut validated_objects : Array[SheetObject]? = None
  let query = if handle == 9 {
    view.set_drawing_rotation(self.revision, sheet, id, angle, probe, profile)
  } else if object.slicer is Some(_) {
    view.set_slicer_frame(
      self.revision,
      sheet,
      id,
      object.anchor,
      rect,
      probe,
      profile,
    )
  } else if object.timeline is Some(_) {
    view.set_timeline_frame(
      self.revision,
      sheet,
      id,
      object.anchor,
      rect,
      probe,
      profile,
    )
  } else if object.chart is Some(_) {
    view.set_chart_frame(
      self.revision,
      sheet,
      id,
      object.anchor,
      rect,
      object.name,
      object.description,
      probe,
      profile,
    )
  } else if object.shape is Some(_) {
    let (result, objects) = view.update_shape_with_objects(
      self.revision,
      sheet,
      id,
      object.shape_settings(rect),
      probe,
      profile,
      measured~,
      existing=Some(object),
      previous_objects=Some(grid.objects),
      from_resize_handle~,
    )
    validated_objects = objects
    result
  } else {
    view.update_picture(
      self.revision,
      sheet,
      id,
      object.anchor,
      rect,
      object.name,
      object.description,
      probe,
      profile,
      crop=object.crop,
      measured~,
      from_resize_handle~,
    )
    if commit {
      view.query()
    } else {
      Json::null()
    }
  }
  let drawing = view.build_viewport(
    sheet,
    scroll_x,
    scroll_y,
    grid.width,
    grid.height,
    probe,
    profile,
    images~,
    screen_scale=grid.key.screen_scale,
    preview_objects=validated_objects,
    save_scene?,
    // Keep measured cell geometry unless the transaction reflowed the sheet.
    measured=if physical_equal(original_sheet, view.sheets[sheet_index]) {
      measured
    } else {
      None
    },
  )
  if !commit {
    self.grid_id = view.grid_id
  }
  let selection_grid = view.grid.unwrap()
  let selected = if commit || (handle != 9 && object.rotation == 0) {
    Some({ ..object, rect, rotation: angle, })
  } else {
    selection_grid.objects.iter().find_first(p => p.id == id)
  }
  let selection = self.drawing_pointer_state(selection_grid, selected)
  {
    "query": if commit {
      query
    } else {
      Json::null()
    },
    "drawing": drawing,
    "selection": selection,
  }
}
