///|
#derive(Eq)
priv struct GridKey {
  revision : Int32
  drawing_selection : (String, String)?
  slicer_hover : (String, Int32)?
  editing_shape_text : String?
  sheet : String
  x : Double
  y : Double
  width : Double
  height : Double
  extent_width : Double
  extent_height : Double
  profile : Array[(String, String)]
  fonts : Array[@layout.FontInfo]
  screen_scale : Double?
  compact_cells : Bool
  binary_scene : Bool
}

///|
priv struct Grid {
  id : Int32
  revision : Int32
  sheet : String
  key : GridKey
  dimensions : Dimensions
  dimension_fonts : (@layout.TextProbe, Int32, Map[String, String])
  scroll_x : Double
  scroll_y : Double
  width : Double
  height : Double
  header_width : Double
  header_height : Double
  rtl : Bool
  result : Json
  visible_cells : Array[Address]
  scene : Bytes
  rows : Array[GridBand]
  columns : Array[GridBand]
  objects : Array[SheetObject]
}

///|
fn Sheet::cell_range(self : Sheet, address : Address) -> Range {
  self.merges
  .iter()
  .find_first(range => range.contains(address))
  .unwrap_or({
    top: address.row,
    bottom: address.row,
    left: address.column,
    right: address.column,
  })
}

///|
fn Session::digit_width(
  self : Session,
  probe : @layout.TextProbe,
  profile : Map[String, String],
) -> Double raise @failure.Failure {
  guard @layout.font_profile_identity(profile, self.normal_font)
    is Some(identity) else {
    @failure.reject(
      "missing-font",
      "Missing font profile mapping: " + self.normal_font,
    )
  }
  let index = probe.font_index(identity)
  let digits = probe.shape("0123456789", self.normal_size, "en", primary=index)
  let mut width = 1.0
  for i in 0..<10 {
    let a = digits.carets
      .iter()
      .find_first(caret => caret.offset == i)
      .map(caret => caret.before)
      .unwrap_or(0)
    let b = digits.carets
      .iter()
      .find_first(caret => caret.offset == i + 1)
      .map(caret => caret.before)
      .unwrap_or(digits.width)
    width = width.max((b - a).abs() / 0.75)
  }
  width.round().max(1)
}

///|
fn Grid::measured_dimensions(
  self : Grid,
  probe : @layout.TextProbe,
  font_count : Int32,
  profile : Map[String, String],
) -> Dimensions? {
  let (previous, count, fonts) = self.dimension_fonts
  if physical_equal(previous, probe) && count == font_count && fonts == profile {
    Some(self.dimensions)
  } else {
    None
  }
}

///|
fn Session::resolved_dimensions(
  self : Session,
  sheet : Sheet,
  probe : @layout.TextProbe,
  profile : Map[String, String],
) -> Dimensions raise @failure.Failure {
  if self.measured_row_entry(sheet, probe, profile) is Some(entry) {
    return entry.dimensions
  }
  let dimensions = sheet.dimensions.resolved(
    self.digit_width(probe, profile),
    sheet.view.formulas,
  )
  self.initial_row_dimensions(sheet, dimensions, probe, profile)
}

///|
pub fn Session::viewport(
  self : Session,
  sheet : String,
  scroll_x : Double,
  scroll_y : Double,
  width : Double,
  height : Double,
  probe : @layout.TextProbe,
  profile : Map[String, String],
  reveal~ : Bool = false,
  images~ : @layout.Images = @layout.Images::new(),
  slicer_hover~ : (String, Int32)? = None,
  editing_shape_text~ : String? = None,
  screen_scale~ : Double? = None,
  save_scene? : (Bytes) -> Int32,
  compact_cells~ : Bool = false,
) -> Json raise @failure.Failure {
  self.build_viewport(
    sheet,
    scroll_x,
    scroll_y,
    width,
    height,
    probe,
    profile,
    reveal~,
    images~,
    slicer_hover~,
    editing_shape_text~,
    screen_scale~,
    save_scene?,
    compact_cells~,
  )
}

///|
fn Session::build_viewport(
  self : Session,
  sheet : String,
  scroll_x : Double,
  scroll_y : Double,
  width : Double,
  height : Double,
  probe : @layout.TextProbe,
  profile : Map[String, String],
  reveal~ : Bool = false,
  images~ : @layout.Images,
  slicer_hover~ : (String, Int32)? = None,
  editing_shape_text~ : String? = None,
  screen_scale~ : Double? = None,
  save_scene? : (Bytes) -> Int32,
  compact_cells~ : Bool = false,
  preview_objects~ : Array[SheetObject]? = None,
  measured~ : Dimensions? = None,
) -> Json raise @failure.Failure {
  let index = self.sheet_index(sheet)
  if slicer_hover is Some((object, member_index)) {
    guard !object.is_empty() &&
      object.length() <= 10 &&
      member_index >= 0 &&
      member_index < 4096 else {
      @failure.reject("invalid-viewport", "Invalid slicer hover target")
    }
  }
  guard width >= 90 &&
    height >= 45 &&
    width <= 14400 &&
    height <= 14400 &&
    scroll_x >= 0 &&
    scroll_x <= 1000000000 &&
    scroll_y >= 0 &&
    scroll_y <= 1000000000 else {
    @failure.reject("invalid-viewport", "Invalid grid viewport")
  }
  let current = self.sheets[index]
  let (header_width, header_height) = current.view.header_size()
  if current.frozen.view is Unsupported {
    @failure.reject("unsupported-view", current.frozen.edit_reason)
  }
  let fonts = probe.font_info()
  let measured = match measured {
    Some(_) => measured
    None =>
      if self.grid is Some(grid) &&
        grid.revision == self.revision &&
        grid.sheet == sheet {
        grid.measured_dimensions(probe, fonts.length(), profile)
      } else {
        None
      }
  }
  let dimensions = measured.unwrap_or_else(() => {
    self.resolved_dimensions(current, probe, profile)
  })
  let mut picture_reason = ""
  let preview_diagnostics : Array[String] = []
  let objects = match preview_objects {
    Some(objects) => objects
    None =>
      self.sheet_objects(current, dimensions, preview_diagnostics~) catch {
        @failure.Failure(code="limit-exceeded", ..) as error => raise error
        @failure.Failure(message~, ..) => {
          picture_reason = message
          []
        }
      }
  }
  let notes : Map[String, CellNote] = Map([])
  let source_notes = self.read_sheet_notes(current, allow_threads=true) catch {
    @failure.Failure(..) => None
  }
  let mut used = drawing_used(current.used(), objects, dimensions)
  let thread_notes : Map[String, (String, String, String)] = Map([])
  try {
    let threads = self.read_sheet_threads(current)
    let people : Map[String, String] = Map([])
    for person in threads.people {
      people[person.id] = person.name
    }
    for message in threads.messages {
      if message.parent is None {
        thread_notes[message.id] = (
          people[message.person],
          message.text,
          message.address.name(),
        )
      }
    }
  } catch {
    @failure.Failure(..) => ()
  }
  if source_notes is Some(source_notes) {
    for note in source_notes.entries {
      if thread_placeholder_id(note.author) is Some(id) {
        if thread_notes.get(id) is Some((author, text, address)) &&
          address == note.address.name() {
          notes[address] = { ..note, author, text, }
        }
      } else {
        notes[note.address.name()] = note
      }
      used = {
        ..used,
        bottom: used.bottom.max(note.address.row),
        right: used.right.max(note.address.column),
      }
    }
  }
  let mut bottom = used.bottom.max(current.frozen.rows + 1)
  let mut right = used.right.max(current.frozen.columns + 1)
  if self.selection.0 == sheet {
    for area in self.selected_areas() {
      bottom = bottom.max(area.bottom)
      right = right.max(area.right)
    }
  }
  let extent_row = (bottom + 100).min(WorksheetRows)
  let extent_column = (right + 20).min(WorksheetColumns)
  let extent_width = dimensions.columns.position(extent_column + 1)
  let extent_height = dimensions.rows.position(extent_row + 1)
  let mut x = scroll_x.min((extent_width - width + header_width).max(0))
  let mut y = scroll_y.min((extent_height - height + header_height).max(0))
  let frozen_width = dimensions.columns.position(current.frozen.columns + 1)
  let frozen_height = dimensions.rows.position(current.frozen.rows + 1)
  if reveal && self.selection.0 == sheet {
    let focus = self.focus
    let left = dimensions.columns.position(focus.column)
    let right = left + dimensions.columns.size(focus.column)
    let top = dimensions.rows.position(focus.row)
    let bottom = top + dimensions.rows.size(focus.row)
    if focus.column > current.frozen.columns &&
      frozen_width < width - header_width {
      if left < x + frozen_width ||
        right - left > width - header_width - frozen_width {
        x = (left - frozen_width).max(0)
      } else if right > x + width - header_width {
        x = (right - width + header_width).max(0)
      }
    }
    if focus.row > current.frozen.rows && frozen_height < height - header_height {
      if top < y + frozen_height ||
        bottom - top > height - header_height - frozen_height {
        y = (top - frozen_height).max(0)
      } else if bottom > y + height - header_height {
        y = (bottom - height + header_height).max(0)
      }
    }
  }
  let key : GridKey = {
    revision: self.revision,
    drawing_selection: self.drawing_selection,
    slicer_hover,
    editing_shape_text,
    sheet,
    x,
    y,
    width,
    height,
    extent_width,
    extent_height,
    profile: profile.iter().collect(),
    fonts,
    screen_scale,
    compact_cells,
    binary_scene: save_scene is Some(_),
  }
  if preview_objects is None && self.grid is Some(grid) && grid.key == key {
    self.font_context = Some((probe, profile.copy()))
    return grid.presentation(save_scene)
  }
  let rows = if current.is_chart() {
    [{ indices: [], scroll: y, start: 0, size: height, frozen: false, }]
  } else {
    dimensions.rows.bands(
      current.frozen.rows,
      y,
      height - header_height,
      extent_row,
    )
  }
  let columns = if current.is_chart() {
    [{ indices: [], scroll: x, start: 0, size: width, frozen: false, }]
  } else {
    dimensions.columns.bands(
      current.frozen.columns,
      x,
      width - header_width,
      extent_column,
    )
  }
  let (
    primitives,
    cells,
    clips,
    row_headers,
    column_headers,
    visible_notes,
    conditional,
  ) = self.paint_grid(
    index, dimensions, rows, columns, width, height, probe, profile, notes, objects,
    slicer_hover, editing_shape_text, screen_scale, compact_cells,
  )
  let document : @layout.PositionedDocument = {
    links: [],
    pages: [{ width, height, primitives, }],
    fonts,
  }
  guard self.grid_id < 2147483647 else {
    @failure.reject("limit-exceeded", "Grid identity exhausted")
  }
  self.grid_id += 1
  let diagnostics = self.diagnostics.filter(diagnostic => {
    !conditional.renders(diagnostic, current) &&
    !(picture_reason.is_empty() && drawing_diagnostic(current, diagnostic))
  })
  if current.frozen.view is Split {
    diagnostics.push(current.frozen.edit_reason)
  }
  if !picture_reason.is_empty() {
    diagnostics.push("unrendered:" + current.id + ":" + picture_reason)
  } else {
    diagnostics.append(preview_diagnostics)
  }
  for object in objects {
    if object.chart_pending {
      diagnostics.push("uncalculated-chart:" + current.id + ":" + object.id)
    }
  }
  let visible_cells : Array[Address] = []
  for (cell, _) in cells {
    visible_cells.push({ row: cell.range.top, column: cell.range.left, })
    let reason = cell.diagnostic
    if !reason.is_empty() {
      let message = "cell-style:" + sheet + ":" + reason
      if !diagnostics.contains(message) {
        diagnostics.push(message)
      }
    }
  }
  let profile_snapshot = profile.copy()
  let regions = document.drawing(
    images,
    glyph_raster=if current.is_chart() {
      FractionalGlyphs
    } else {
      IntegerGlyphs
    },
  )
  let binary_cells = compact_cells && key.binary_scene
  let grid : Grid = {
    id: self.grid_id,
    revision: self.revision,
    sheet,
    key: {
      ..key,
      fonts: fonts.map(font => { ..font, bbox: font.bbox.copy(), }),
    },
    dimensions,
    dimension_fonts: (probe, fonts.length(), profile_snapshot),
    scroll_x: x,
    scroll_y: y,
    width,
    height,
    header_width,
    header_height,
    rtl: current.view.rtl,
    result: Json::null(),
    visible_cells,
    scene: if key.binary_scene {
      @layout.flat_scene(
        regions,
        grid=if binary_cells {
          Some((cells.map(pair => pair.0.rect), clips))
        } else {
          None
        },
      )
    } else {
      b""
    },
    rows,
    columns,
    // Drawing commands still require a complete, validated drawing catalog.
    objects: if preview_diagnostics.is_empty() {
      objects
    } else {
      []
    },
  }
  let drawing_editable = self.dimension_reason(current).is_empty()
  let fields : Map[String, Json] = {
    "id": self.grid_id,
    "revision": self.revision,
    "sheet": sheet,
    "scrollX": x,
    "scrollY": y,
    "extentWidth": extent_width,
    "extentHeight": extent_height,
    "headerWidth": header_width,
    "headerHeight": header_height,
    "rtl": current.view.rtl,
    "outlines": probe.outline_resources(),
    "images": document.drawing_images(images),
    "cells": cells.map(pair => {
      let clip = if compact_cells { Json(pair.1) } else { Json(clips[pair.1]) }
      pair.0.viewport_json(clip, compact_cells, binary_cells)
    }),
    "notes": visible_notes,
    "objects": grid.objects.map(picture => {
      picture.grid_object(
        grid,
        self.drawing_selection == Some((sheet, picture.id)),
        drawing_editable,
        probe,
        profile,
      )
    }),
    "rows": row_headers,
    "columns": column_headers,
    "diagnostics": diagnostics,
  }
  if !key.binary_scene {
    fields["regions"] = Json(regions)
  }
  if compact_cells && !binary_cells {
    fields["cellClips"] = Json(
      clips.map(clip => (clip.x, clip.y, clip.width, clip.height)),
    )
  }
  let result = Json::object(fields)
  let grid = { ..grid, result, }
  self.grid = Some(grid)
  self.font_context = Some((probe, profile_snapshot))
  grid.presentation(save_scene)
}

///|
fn Grid::presentation(self : Grid, save_scene : ((Bytes) -> Int32)?) -> Json {
  if save_scene is Some(save) && self.result is Object(fields) {
    let result = fields.copy()
    result["sceneSlot"] = Json(save(self.scene))
    Json::object(result)
  } else {
    self.result
  }
}

///|
pub fn Session::hit(
  self : Session,
  id : Int32,
  x : Double,
  y : Double,
) -> String raise @failure.Failure {
  self.check()
  guard self.grid is Some(grid) &&
    grid.id == id &&
    grid.revision == self.revision else {
    @failure.reject("stale-layout", "Grid geometry changed")
  }
  guard !self.sheets[self.sheet_index(grid.sheet)].is_chart() else {
    @failure.reject("invalid-hit", "Chart sheets have no cells")
  }
  guard x >= (if grid.rtl { 0 } else { grid.header_width }) &&
    y >= grid.header_height &&
    x < grid.width - (if grid.rtl { grid.header_width } else { 0 }) &&
    y < grid.height else {
    @failure.reject("invalid-hit", "Point is outside grid cells")
  }
  // Reflection reverses half-open cell boundaries; keep edge hits inside the cell.
  let x = if grid.rtl {
    (grid.width - x - 0.000001).max(grid.header_width)
  } else {
    x
  }
  let address : Address = {
    row: grid.dimensions.rows.locate(
      y -
      grid.header_height +
      grid.rows
      .iter()
      .find_first(band => {
        y >= grid.header_height + band.start &&
        y < grid.header_height + band.start + band.size
      })
      .unwrap().scroll,
    ),
    column: grid.dimensions.columns.locate(
      x -
      grid.header_width +
      grid.columns
      .iter()
      .find_first(band => {
        x >= grid.header_width + band.start &&
        x < grid.header_width + band.start + band.size
      })
      .unwrap().scroll,
    ),
  }
  let range = self.sheets[self.sheet_index(grid.sheet)].cell_range(address)
  let anchor : Address = { row: range.top, column: range.left, }
  anchor.name()
}

///|
pub fn Session::invalidate_geometry(self : Session) -> Unit {
  self.grid = None
}

///|
pub fn Session::select(
  self : Session,
  revision : Int32,
  sheet : String,
  range : String,
  extend_selection~ : Bool = false,
  append_selection~ : Bool = false,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  let index = self.sheet_index(sheet)
  guard self.sheets[index].state == "visible" else {
    @failure.reject(
      "invalid-sheet", "Show a hidden worksheet before selecting it",
    )
  }
  let (first, last) = selection_endpoints(range)
  let point = if first == last { Some(first) } else { None }
  let (first, focus) = if point is Some(address) {
    let merged = self.sheets[index].cell_range(address)
    let origin : Address = { row: merged.top, column: merged.left, }
    (origin, origin)
  } else {
    (first, last)
  }
  let anchor = if extend_selection {
    guard self.selection.0 == sheet && point is Some(_) else {
      @failure.reject(
        "invalid-address", "Extend to one cell on the active sheet",
      )
    }
    self.anchor
  } else {
    first
  }
  let mut selected : Range = {
    top: anchor.row.min(focus.row),
    bottom: anchor.row.max(focus.row),
    left: anchor.column.min(focus.column),
    right: anchor.column.max(focus.column),
  }
  if extend_selection {
    let merges = self.sheets[index].merges
    while true {
      let previous = selected
      for merge in merges {
        if selected.intersects(merge) && !selected.covers(merge) {
          selected = {
            top: selected.top.min(merge.top),
            bottom: selected.bottom.max(merge.bottom),
            left: selected.left.min(merge.left),
            right: selected.right.max(merge.right),
          }
        }
      }
      if selected == previous {
        break
      }
    }
  }
  let next : SelectionSnapshot = {
    active: (sheet, selected),
    prior_areas: [],
    prior_endpoints: [],
    anchor,
    focus,
  }
  let next = if extend_selection {
    let previous = self.selection_snapshot()
    let previous = if previous.prior_areas.search_by(area => area == selected)
      is Some(index) {
      previous.without_prior(index)
    } else {
      previous
    }
    {
      ..next,
      prior_areas: previous.prior_areas,
      prior_endpoints: previous.prior_endpoints,
    }
  } else if append_selection && self.selection.0 == sheet {
    self.selection_snapshot().toggle(next, point)
  } else {
    next
  }
  guard next.prior_areas.length() < 256 else {
    @failure.reject("limit-exceeded", "Selection exceeds 256 areas")
  }
  let candidate = {
    ..self,
    selection: next.active,
    prior_areas: next.prior_areas,
    prior_endpoints: next.prior_endpoints,
    anchor: next.anchor,
    focus: next.focus,
    drawing_selection: None,
  }
  let result = candidate.query()
  self.restore_selection(next)
  self.drawing_selection = None
  result
}

///|
pub fn Session::selection_geometry(
  self : Session,
  id : Int32,
) -> SelectionGeometry raise @failure.Failure {
  self.check()
  guard self.grid is Some(grid) &&
    grid.id == id &&
    grid.revision == self.revision &&
    grid.sheet == self.selection.0 else {
    @failure.reject("stale-layout", "Selection requires current grid geometry")
  }
  let sheet = self.sheets[self.sheet_index(grid.sheet)]
  if sheet.is_chart() {
    return { x: 0, y: 0, width: 0, height: 0, rects: [], }
  }
  let active = sheet.selection_geometry_for(grid, self.selection.1)
  if self.prior_areas.is_empty() {
    return active
  }
  let rects : Array[@layout.Border] = []
  for area in self.prior_areas {
    rects.append(sheet.selection_geometry_for(grid, area).rects)
  }
  rects.append(active.rects)
  { ..active, rects, }
}

///|
pub fn Session::navigate(
  self : Session,
  revision : Int32,
  direction : String,
  extend_selection : Bool,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  let sheet = self.sheets[self.sheet_index(self.selection.0)]
  let merged = sheet.cell_range(self.focus)
  let mut focus = self.focus
  let mut step = 1
  match direction {
    "left" => {
      focus = { ..focus, column: merged.left - 1, }
      step = -1
    }
    "right" => focus = { ..focus, column: merged.right + 1, }
    "up" => {
      focus = { ..focus, row: merged.top - 1, }
      step = -1
    }
    "down" => focus = { ..focus, row: merged.bottom + 1, }
    "home" => focus = { ..focus, column: 1, }
    _ =>
      @failure.reject("invalid-operation", "Unknown grid navigation direction")
  }
  let horizontal = ["left", "right", "home"].contains(direction)
  let axis = if horizontal {
    sheet.dimensions.columns
  } else {
    sheet.dimensions.rows
  }
  let mut value = (if horizontal { focus.column } else { focus.row })
    .max(1)
    .min(axis.limit)
  while axis.size(value) == 0 {
    let next = if axis.spans
      .iter()
      .find_first(span => {
        span.first <= value && value <= span.last && span.size == 0
      })
      is Some(span) {
      if step > 0 {
        span.last + 1
      } else {
        span.first - 1
      }
    } else if axis.default_size == 0 {
      axis.spans
      .iter()
      .filter(span => {
        span.size > 0 &&
        (if step > 0 { span.first > value } else { span.last < value })
      })
      .map(span => if step > 0 { span.first } else { span.last })
      .fold(init=if step > 0 { axis.limit + 1 } else { 0 }, (a, b) => {
        if step > 0 {
          a.min(b)
        } else {
          a.max(b)
        }
      })
    } else {
      value + step
    }
    if next < 1 || next > axis.limit {
      return self.query()
    }
    value = next
  }
  focus = if horizontal {
    { ..focus, column: value, }
  } else {
    { ..focus, row: value, }
  }
  self.select(revision, sheet.id, focus.name(), extend_selection~)
}
