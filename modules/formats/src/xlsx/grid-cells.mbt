///|
priv struct PaintedCell {
  address : String
  cell : Json
  text : String
  rect : @layout.Border
  range : Range
  diagnostic : String
  accessible : String?
}

///|
fn PaintedCell::viewport_json(
  self : PaintedCell,
  clip : Json,
  compact : Bool,
  binary : Bool,
) -> Json {
  if compact {
    let rect = self.rect
    let range = self.range
    let fields = [self.cell, Json(self.text)]
    if !binary {
      fields.push(Json((rect.x, rect.y, rect.width, rect.height)))
    }
    fields.append([
      if range.top == range.bottom && range.left == range.right {
        Json::null()
      } else {
        Json((range.top, range.left, range.bottom, range.right))
      },
      Json(self.diagnostic),
      clip,
      self.accessible.map(Json::string).unwrap_or(Json::null()),
    ])
    return Json::array(fields)
  }
  let fields = {
    "cell": self.cell,
    "display": Json(self.text),
    "rect": Json(self.rect),
    "range": Json(self.range),
    "diagnostic": Json(self.diagnostic),
  }
  if self.accessible is Some(text) {
    fields["accessibleText"] = Json(text)
  }
  fields["clip"] = clip
  Json::object(fields)
}

///|
fn Session::cell_base_style(
  self : Session,
  sheet : Sheet,
  range : Range,
  address : Address,
  cell : Cell?,
  extra_cell : Cell?,
  extra_cells : Map[(Int32, Int32), Cell]?,
  extra_row_styles : Map[Int32, Int32]?,
) -> CellStyle raise @failure.Failure {
  match extra_cell {
    Some(c) => {
      let first = self.styles[c.style]
      if range.top == range.bottom && range.left == range.right {
        first
      } else {
        let end_style = match
          extra_cells.bind(m => m.get((range.bottom, range.right))) {
          Some(ec) => self.styles[ec.style]
          None =>
            match extra_row_styles.bind(m => m.get(range.bottom)) {
              Some(rs) => self.styles[rs]
              None =>
                self.styles[sheet.style_at({
                  row: range.bottom,
                  column: range.right,
                })]
            }
        }
        let borders = first.borders.copy()
        let border_priority = first.border_priority.copy()
        for side in [1, 3] {
          if end_style.borders[side].style != "none" {
            borders[side] = end_style.borders[side]
            border_priority[side] = end_style.border_priority[side]
          }
        }
        { ..first, borders, border_priority, }
      }
    }
    None =>
      match (cell, extra_row_styles.bind(m => m.get(address.row))) {
        (None, Some(rs)) => self.styles[rs]
        _ => self.merged_style(sheet, range)
      }
  }
}

///|
fn Session::paint_cells(
  self : Session,
  index : Int32,
  dimensions : Dimensions,
  rows : Array[Int32],
  columns : Array[Int32],
  page : PagePaint,
  dx : Double,
  dy : Double,
  probe : @layout.TextProbe,
  profile : Map[String, String],
  printing : Bool,
  mirror_width : Double,
  conditional : ConditionalRules,
  work : FormulaWork,
  compact~ : Bool = false,
  overflow_right? : Double,
  extra_cells~ : Map[(Int32, Int32), Cell]? = None,
  extra_row_styles~ : Map[Int32, Int32]? = None,
) -> Array[PaintedCell] raise @failure.Failure {
  let indent_unit = self.indent_unit(probe, profile)
  let digit_unit = self.digit_width(probe, profile) * 0.75
  guard rows.length().to_int64() * columns.length().to_int64() <= 4096L else {
    @failure.reject("limit-exceeded", "Visible cells exceed 4096 cells")
  }
  let sheet = self.sheets[index]
  let values = self.calculation.map(c => c.values).unwrap_or(Map([]))
  let aligned = conditional.alignment_ranges(
    sheet,
    self.styles,
    Map(rows.map(row => (row, true))),
    self.sheets,
    index,
    values,
    work,
    indexed=!printing,
  )
  let text_ranges : Map[String, Range] = Map([])
  let paint_columns = Map(rows.map(row => (row, columns.copy())))
  let requested = Map(columns.map(column => (column, true)))
  let mut count = rows.length() * columns.length()
  for range in aligned {
    let address : Address = { row: range.top, column: range.left, }
    text_ranges[address.name()] = range
    if columns is [first, ..] &&
      range.right >= first &&
      range.left <= columns.last().unwrap() &&
      !requested.contains(range.left) &&
      (
        printing ||
        (range.left <= sheet.frozen.columns) == (first <= sheet.frozen.columns)
      ) &&
      dimensions.columns.size(range.left) > 0 {
      count += 1
      guard count <= 4096 else {
        @failure.reject(
          "limit-exceeded", "Visible cells including aligned text exceed 4096 cells",
        )
      }
      paint_columns[range.top].push(range.left)
    }
  }
  let overflow_sources : Map[(Int32, Int32), Bool] = Map([])
  if !printing && !sheet.view.formulas && columns is [first, ..] {
    let last = columns.last().unwrap()
    let frozen = sheet.frozen.columns
    let pane_last = if first <= frozen {
      frozen
    } else {
      dimensions.columns.limit
    }
    for row in rows {
      for (edge, toward_lower) in [(first, true), (last, false)] {
        if self.screen_overflow_source(
            sheet,
            index,
            row,
            edge,
            toward_lower,
            dimensions.columns,
            1,
            pane_last,
            conditional,
            values,
            work,
          )
          is Some(column) &&
          !paint_columns[row].contains(column) {
          count += 1
          guard count <= 4096 else {
            @failure.reject(
              "limit-exceeded", "Visible cells including overflowing text exceed 4096 cells",
            )
          }
          paint_columns[row].push(column)
          overflow_sources[(row, column)] = true
        }
      }
    }
  }
  let segment = if rows is [first_row, ..] && columns is [first_col, ..] {
    grid_rect(
      {
        x: dimensions.columns.position(first_col) + dx,
        y: dimensions.rows.position(first_row) + dy,
        width: dimensions.columns.position(columns.last().unwrap() + 1) -
        dimensions.columns.position(first_col),
        height: dimensions.rows.position(rows.last().unwrap() + 1) -
        dimensions.rows.position(first_row),
      },
      mirror_width,
      sheet.view.rtl,
    )
  } else {
    @layout.Border::{ x: 0, y: 0, width: 0, height: 0, }
  }
  let rich = self.rich_text_sources(
    sheet,
    rows
    .map(row => {
      paint_columns[row].map(column => {
        let range = sheet.cell_range({ row, column, })
        Address::{ row: range.top, column: range.left, }
      })
    })
    .flatten(),
    work,
  )
  let (header_width, header_height) = sheet.view.header_size()
  let cells : Array[PaintedCell] = []
  let seen : Map[String, Bool] = Map([])
  let mut units = 0
  let first_stroke = page.strokes.length()
  let mut right_border = 0.0
  for row in rows {
    for column in paint_columns[row] {
      let foreign = !requested.contains(column)
      let range = sheet.cell_range({ row, column, })
      let address : Address = { row: range.top, column: range.left, }
      let key = address.name()
      let overflow_source = overflow_sources.contains((row, column))
      if seen.contains(key) {
        continue
      }
      seen[key] = true
      let extra_cell = extra_cells.bind(m => {
        m.get((address.row, address.column))
      })
      let cell = match extra_cell {
        Some(c) => Some(c)
        None => sheet.effective_cell(address)
      }
      if printing &&
        cell.map(cell => !cell.calculation_supported).unwrap_or(false) {
        @failure.reject("unsupported-print", "Unsupported cell value: " + key)
      }
      let base_style = self.cell_base_style(
        sheet, range, address, cell, extra_cell, extra_cells, extra_row_styles,
      )
      let mut style = conditional.applied(
        base_style,
        address,
        self.sheets,
        index,
        self.calculation.map(c => c.values).unwrap_or(Map([])),
        work,
      )
      let spans = rich
        .get(key)
        .bind(source => {
          Some(rich_layout_spans(source.0, source.1, style, self.theme, work)) catch {
            @failure.Failure(code="limit-exceeded", ..) as error => raise error
            @failure.Failure(message~, ..) => {
              style = { ..style, diagnostic: message, }
              None
            }
          }
        })
      let calculated = match
        self.calculation.bind(calculation => {
          calculation.values.get((index, address))
        }) {
        Some(v) => Some(v)
        None => sheet.sparse_cache_edits.get((address.row, address.column))
      }
      let value = calculated.unwrap_or(
        cell.map(cell => cell.value).unwrap_or(Blank),
      )
      let number = if !sheet.view.formulas {
        section_display(value, style.format)
      } else {
        None
      }
      if number.bind(section => section.color) is Some(color) {
        style = { ..style, color, }
      }
      let missing = cell.bind(cell => cell.formula) is Some(_) && value == Blank
      let mut text = if missing && !sheet.view.formulas {
        "Not calculated"
      } else if number is Some(section) {
        section.display()
      } else {
        sheet.view.display(
          cell.bind(cell => cell.formula),
          value,
          style.format,
          self.date1904,
          hidden=sheet.locked && style.formula_hidden,
        )
      }
      let uncalculated = cell.bind(cell => cell.formula) is Some(_) &&
        calculated is None
      let accessible = text
      if printing && (uncalculated || missing || !style.diagnostic.is_empty()) {
        @failure.reject(
          "unsupported-print",
          if uncalculated || missing {
            "Uncalculated formula: " + key
          } else {
            key + ": " + style.diagnostic
          },
        )
      }
      units += text.length() +
        number.map(section => section.spacing_units()).unwrap_or(0)
      guard units <= 262144 else {
        @failure.reject("limit-exceeded", "Visible text exceeds budget")
      }
      let rect = grid_rect(
        {
          x: dimensions.columns.position(range.left) + dx,
          y: dimensions.rows.position(range.top) + dy,
          width: dimensions.columns.position(range.right + 1) -
          dimensions.columns.position(range.left),
          height: dimensions.rows.position(range.bottom + 1) -
          dimensions.rows.position(range.top),
        },
        mirror_width,
        sheet.view.rtl,
      )
      if printing && !foreign {
        page.anchors.push((range, rect))
      }
      if !foreign && !style.fill.is_empty() {
        page.fills.push({
          x: rect.x,
          y: rect.y,
          width: rect.width + 0.75,
          height: rect.height + 0.75,
          color: style.fill,
        })
      }
      if !foreign && style.bar is Some(bar) {
        bar.paint(page, rect)
        if !bar.showValue {
          text = ""
        }
      }
      if !foreign && style.icon is Some(icon) {
        icon.paint(page, rect, sheet.view.rtl)
        if !icon.showValue {
          text = ""
        }
      }
      for sparkline in sheet.sparklines.items {
        if !foreign && sparkline.cell == address {
          self.paint_sparkline(index, sparkline, page, rect, printing)
        }
      }
      if !foreign && !printing && sheet.view.grid_lines {
        // Every gridline must precede explicit edges, including those of neighboring cells.
        page.bars.push(Stroke(rect, "d9dce1", 0.5))
      }
      for side, edge in style.borders {
        if foreign || (edge.style == "none" && !printing) {
          continue
        }
        for
          (piece, edge_rect) in sheet.border_pieces(
            range, rect, side, rows, columns, dimensions, printing, work,
          ) {
          if self.border_line(
              style,
              { row: piece.top, column: piece.left, },
              piece,
              edge_rect,
              side,
              rows,
              columns,
              conditional,
              index,
              work,
              dimensions,
              printing,
            )
            is Some((edge, edge_rect)) {
            edge.paint(edge_rect, page.strokes)
            if printing &&
              side == 1 &&
              (rect.x + rect.width - segment.x - segment.width).abs() < 0.001 {
              right_border = right_border.max(edge.width())
            }
          }
        }
      }
      let horizontal = style.text_alignment(value, sheet.view.formulas)
      let text_rect = if ["centerContinuous", "fill"].contains(horizontal) &&
        text_ranges.get(key) is Some(span) {
        grid_rect(
          {
            x: dimensions.columns.position(span.left) + dx,
            y: dimensions.rows.position(span.top) + dy,
            width: dimensions.columns.position(span.right + 1) -
            dimensions.columns.position(span.left),
            height: rect.height,
          },
          mirror_width,
          sheet.view.rtl,
        )
      } else {
        rect
      }
      let text_rect = if style.icon is Some(_) {
        {
          ..text_rect,
          x: text_rect.x + (if sheet.view.rtl { 0 } else { 16.5 }),
          width: (text_rect.width - 16.5).max(0),
        }
      } else {
        text_rect
      }
      let indent = style.indent.to_double() * indent_unit
      let available = text_rect.width -
        3.75 -
        (if horizontal == "distributed" {
          2 * indent
        } else if (
            style.wrap &&
            !["justify", "centerContinuous", "fill"].contains(horizontal)
          ) ||
          ["left", "right"].contains(horizontal) {
          indent
        } else {
          0.0
        })
      if !text.is_empty() && available > 0 && rect.height > 3 {
        guard !["centerContinuous", "fill"].contains(horizontal) ||
          available <= 14400 else {
          @failure.reject(
            "limit-exceeded", "Aligned cell text exceeds the layout width budget",
          )
        }
        let mut block = style.cell_text_block(
          probe,
          profile,
          text,
          spans,
          available.min(14400),
          justify=horizontal == "justify",
          distributed=horizontal == "distributed",
          fill=horizontal == "fill",
          number~,
        )
        if !sheet.view.formulas &&
          style.format == "General" &&
          style.rotation == 0 &&
          !style.shrink &&
          !style.wrap &&
          !["fill", "distributed"].contains(horizontal) &&
          value is Number(value) {
          let limit = ((text_rect.width - 3.75) / digit_unit)
            .ceil()
            .max(1)
            .min(11)
            .to_int()
          for digits = limit; digits >= 1; digits = digits - 1 {
            let candidate = general_display(value, limit=digits)
            if candidate != text {
              text = candidate
              block = style.cell_text_block(
                probe,
                profile,
                text,
                spans,
                available.min(14400),
                justify=horizontal == "justify",
                distributed=horizontal == "distributed",
                fill=horizontal == "fill",
                number~,
              )
            }
            if block.widths.all(width => width <= available) {
              break
            }
          }
        }
        if horizontal == "fill" ||
          (!sheet.view.formulas && section_format(style.format) is Some(_)) {
          units += (filled_text_units(block) - text.length()).max(0)
          guard units <= 262144 else {
            @failure.reject(
              "limit-exceeded", "Visible filled text exceeds budget",
            )
          }
        }
        if !sheet.view.formulas &&
          value is Number(_) &&
          style.rotation == 0 &&
          (
            number_overflow(value, style.format, self.date1904) ||
            (
              !style.wrap &&
              horizontal != "distributed" &&
              horizontal != "fill" &&
              !style.shrink &&
              block.widths.any(width => width > available)
            )
          ) {
          let previous_units = filled_text_units(block)
          let hash = probe.text_block(
            "#",
            style.text_style(),
            profile,
            14400,
            false,
            cell=true,
          )
          text = "#".repeat(
            (available / hash.widths[0].max(0.1))
            .floor()
            .to_int()
            .max(1)
            .min(1024),
          )
          block = probe.text_block(
            text,
            style.text_style(),
            profile,
            available.min(14400),
            false,
            cell=true,
          )
          units += (text.length() - previous_units).max(0)
          guard units <= 262144 else {
            @failure.reject(
              "limit-exceeded", "Visible overflow text exceeds budget",
            )
          }
        }
        // Neighboring empty cells extend the clip, never the alignment origin.
        let ink_clip = if ["left", "center", "right"].contains(horizontal) &&
          !sheet.view.formulas &&
          !style.wrap &&
          !style.shrink &&
          style.rotation == 0 &&
          range.left == range.right &&
          range.top == range.bottom &&
          value is Text(_) &&
          block.widths.any(width => width > available) {
          sheet.overflow_clip(
            address,
            dimensions.columns,
            text_rect,
            horizontal,
            block.widths.fold(init=0.0, Double::max) - available,
            segment.x.max(0),
            overflow_right.unwrap_or(
              (segment.x + segment.width).min(page.width),
            ),
            work,
          )
        } else {
          text_rect
        }
        if overflow_source &&
          (
            ink_clip.x + ink_clip.width <= segment.x ||
            ink_clip.x >= segment.x + segment.width
          ) {
          continue
        }
        let bounds = place_block(
          page,
          block,
          text_rect,
          if horizontal == "centerContinuous" {
            "center"
          } else {
            horizontal
          },
          style.vertical,
          indent,
          rotation=style.rotation,
          cell=true,
          ink_clip~,
          mirror=if sheet.view.rtl { Some(mirror_width) } else { None },
        )
        if printing {
          for bound in bounds {
            let bound = if ["centerContinuous", "fill"].contains(horizontal) {
              grid_intersection(bound, segment)
            } else {
              bound
            }
            if bound.width > 0 && bound.height > 0 {
              page.cells.push((range, bound))
            }
          }
        }
        if ["centerContinuous", "fill"].contains(horizontal) {
          let start = page.texts.length() - block.lines.length()
          let clip = grid_intersection(text_rect, segment)
          for i in start..<page.texts.length() {
            page.texts[i] = (page.texts[i].0, clip)
          }
        }
        if !printing {
          let start = page.texts.length() - block.lines.length()
          let clip = grid_intersection(ink_clip, {
            x: if sheet.view.rtl {
              0
            } else {
              header_width
            },
            y: header_height,
            width: page.width - header_width,
            height: page.height - header_height,
          })
          for i in start..<page.texts.length() {
            page.texts[i] = (page.texts[i].0, clip)
          }
        }
      }
      if overflow_source {
        continue
      }
      let resolved_style_id = match extra_cell {
        Some(c) => c.style
        None =>
          match extra_row_styles.bind(m => m.get(address.row)) {
            Some(rs) => rs
            None => sheet.style_at(address)
          }
      }
      let details = if printing {
        Json::null()
      } else if compact && cell is None && calculated is None {
        Json(
          (
            key,
            address.row,
            address.column,
            resolved_style_id,
            self.cell_edit_reason(sheet, address, style=Some(resolved_style_id)),
          ),
        )
      } else {
        Json(
          sheet.query_cell(
            address,
            self.cell_edit_reason(sheet, address, style=Some(resolved_style_id)),
            calculated,
            hide_formula=style.formula_hidden,
            calculation_reason=self.cell_calculation_reason(index, address),
            spill?=self.query_spill(index, address),
            cell_override=extra_cell,
            style_override=Some(resolved_style_id),
          ),
        )
      }
      cells.push({
        address: key,
        cell: details,
        text,
        rect,
        range,
        diagnostic: style.diagnostic,
        accessible: if style.icon is Some(_) {
          Some(accessible)
        } else {
          None
        },
      })
    }
  }
  if printing && page.strokes.length() > first_stroke {
    // Native column bands retain half of an outer border, rounded down in 96dpi pixels.
    let extra = (right_border / 1.5).floor() * 0.75
    page.strokes.insert(
      first_stroke,
      Clip({
        x: segment.x - 1.5,
        y: 0,
        width: segment.width + 1.5 + extra,
        height: page.height,
      }),
    )
    page.strokes.push(Restore)
  }
  cells
}

///|
fn Cell::blocks_text_overflow(self : Cell) -> Bool {
  self.formula is Some(_) || (self.value != Blank && self.value != Text(""))
}

///|
fn Sheet::overflow_clip(
  self : Sheet,
  address : Address,
  columns : Axis,
  rect : @layout.Border,
  alignment : String,
  excess : Double,
  left_limit : Double,
  right_limit : Double,
  work : FormulaWork,
) -> @layout.Border raise @failure.Failure {
  let needed = if alignment == "center" { excess / 2 + 0.75 } else { excess }
  fn blank_extent(
    step : Int32,
    limit : Double,
  ) -> Double raise @failure.Failure {
    guard limit > 0 else { return 0 }
    let lower = step < 0
    let origin = columns.position(address.column + (if lower { 0 } else { 1 }))
    let target = columns.locate(origin + step.to_double() * needed.min(limit))
    let blocker = self.overflow_blocker(
      address.row,
      address.column,
      lower,
      work,
      first=if lower { target } else { address.column + 1 },
      last=if lower { address.column - 1 } else { target },
    )
    let edge = if lower {
      blocker.map(column => column + 1).unwrap_or(target)
    } else {
      blocker.unwrap_or(target + 1)
    }
    (columns.position(edge) - origin).abs().min(limit)
  }
  let step = if self.view.rtl { -1 } else { 1 }
  let left = if alignment == "left" {
    0.0
  } else {
    blank_extent(-step, rect.x - left_limit)
  }
  let right = if alignment == "right" {
    0.0
  } else {
    blank_extent(step, right_limit - rect.x - rect.width)
  }
  { ..rect, x: rect.x - left, width: rect.width + left + right, }
}
