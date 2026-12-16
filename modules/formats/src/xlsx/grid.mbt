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
  split : SplitViewport?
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
  split_scroll~ : (Double, Double, String)? = None,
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
    split_scroll~,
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
  split_scroll~ : (Double, Double, String)? = None,
) -> Json raise @failure.Failure {
  let row = (scroll_y / 20.0).to_int().max(0) + (height / 20.0).to_int().max(1)
  self.pump_rows(Some(row))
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
  let split = current.frozen.split()
  if split is Some(pane) {
    for cell in [pane.primaryCell, pane.topLeftCell] {
      let origin = Address::parse(cell)
      bottom = bottom.max(origin.row)
      right = right.max(origin.column)
    }
  }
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
  if split is Some(pane) && split_scroll is None {
    let primary = Address::parse(pane.primaryCell)
    if scroll_x == 0 {
      x = dimensions.columns.position(primary.column)
    }
    if scroll_y == 0 {
      y = dimensions.rows.position(primary.row)
    }
  }
  let mut split = split.map(pane => {
    pane.viewport(
      dimensions,
      width - header_width,
      height - header_height,
      extent_width,
      extent_height,
      split_scroll,
    )
  })
  let frozen_width = dimensions.columns.position(current.frozen.columns + 1)
  let frozen_height = dimensions.rows.position(current.frozen.rows + 1)
  if reveal &&
    self.selection.0 == sheet &&
    split is Some(view) &&
    split_scroll is Some(_) {
    let (view, px, py) = view.reveal(
      dimensions,
      self.focus,
      width - header_width,
      height - header_height,
      x,
      y,
    )
    split = Some(view)
    x = px
    y = py
  } else if reveal && self.selection.0 == sheet && split is None {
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
    split,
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
  } else if split is Some(view) {
    dimensions.rows.split_bands(
      y,
      view.bottomScroll,
      view.y,
      height - header_height,
      extent_row,
    )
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
  } else if split is Some(view) {
    dimensions.columns.split_bands(
      x,
      view.rightScroll,
      view.x,
      width - header_width,
      extent_column,
    )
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
  if split is Some(view) {
    fields["split"] = Json(view)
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
