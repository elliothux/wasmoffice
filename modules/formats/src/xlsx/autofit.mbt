///|
const FitAxisLimit : Int32 = 4096

///|
priv struct FitWork {
  mut axes : Int32
  mut cells : Int32
  mut units : Int32
  formulas : FormulaWork
}

///|
fn FitWork::charge_text(
  self : FitWork,
  units : Int32,
) -> Unit raise @failure.Failure {
  self.cells += 1
  self.units += units
  guard self.cells <= 4096 && self.units <= 262144 else {
    @failure.reject("limit-exceeded", "Automatic fitting text exceeds budget")
  }
}

///|
const FitNumberCharacters : String = "0123456789.+-Ee"

///|
fn fit_number_row_height(
  probe : @layout.TextProbe,
  profile : Map[String, String],
  style : @layout.TextStyle,
  work : FitWork,
) -> Double? raise @failure.Failure {
  ignore(profile)
  guard probe.resolve_font_identity(style.font) is Some(identity) else {
    return None
  }
  let font = probe.font_index(identity)
  work.charge_text(FitNumberCharacters.length())
  // Verify the whole General-format alphabet stays in the primary face.
  let sample = probe.shape(FitNumberCharacters, style.size, "und", primary=font)
  guard sample.diagnostics.is_empty() &&
    !sample.runs.is_empty() &&
    sample.runs.all(run => run.font == font) else {
    return None
  }
  let (ascent, descent) = probe.cell_metrics(font, style.size)
  Some(ascent + descent)
}

///|
fn Session::fit_sizes(
  self : Session,
  current : Sheet,
  sheets : Array[Sheet],
  index : Int32,
  calculation : Calculation,
  styles : Array[CellStyle],
  axes : Array[Int32],
  probe : @layout.TextProbe,
  profile : Map[String, String],
  work : FitWork,
  rows~ : Bool,
  grow~ : Bool = false,
  grow_default~ : Bool = false,
  reading~ : Bool = false,
  changed~ : Map[(Int32, Int32), Bool]? = None,
  parts~ : Map[String, @xml.Document] = self.parts,
) -> Map[Int32, Double] raise @failure.Failure {
  let grow = grow || grow_default
  if !reading {
    work.axes += axes.length()
    guard work.axes <= FitAxisLimit else {
      @failure.reject("limit-exceeded", "Automatic fitting exceeds 4096 axes")
    }
  }
  let tree = if reading {
    Tree::sheet_metadata(current.document, ["cols"])
  } else {
    Tree::sheet_metadata(
      current.document,
      ["cols", "extLst", "pivotTableParts"],
      include_other_children=true,
    )
  }
  let root = tree.root("worksheet")
  let conditional = self.conditional_rules(
    current,
    index,
    sheets,
    work.formulas,
    parts~,
  )
  guard conditional.reason.is_empty() else {
    @failure.reject("protected-content", conditional.reason)
  }
  if !reading && tree.one(root.id, "autoFilter") is Some(_) {
    ignore(read_filter(current))
  }
  guard conditional.table_styles.reason.is_empty() else {
    @failure.reject("protected-content", conditional.table_styles.reason)
  }
  if !reading {
    for node in tree.children.get(root.id).unwrap_or([]) {
      if neutral_mac_page_layout(tree, node) {
        continue
      }
      // Sparklines follow the cell rectangle and do not contribute text dimensions.
      if sparkline_reason(current, sheets).is_empty() &&
        sparkline_extension(tree, node) {
        continue
      }
      if self.slicer_extension(current, tree, node, sheets~) ||
        self.timeline_extension(current, tree, node) ||
        conditional.renders(
          "unrendered:" + current.id + ":" + node.qualified,
          current,
        ) {
        continue
      }
      if node.uri != spreadsheet_uri ||
        (
          ["pivotTableParts", "extLst"].contains(node.name) &&
          !tree.children.get(node.id).unwrap_or([]).is_empty()
        ) {
        @failure.reject(
          "protected-content", "Worksheet effects require automatic fitting support",
        )
      }
    }
  }
  let digit = self.digit_width(probe, profile)
  let hidden : Map[(Int32, Int32), Double] = Map([])
  if tree.one(root.id, "cols") is Some(columns) {
    for col in tree.all(columns.id, "col") {
      if flag(col, "hidden") {
        hidden[(
          natural(col.attribute("min").unwrap_or(""), WorksheetColumns),
          natural(col.attribute("max").unwrap_or(""), WorksheetColumns),
        )] = col
          .attribute("width")
          .map(value => dimension(value, 255))
          .unwrap_or(current.dimensions.columns.default_size)
      }
    }
  }
  // Hidden columns keep their underlying width when measuring wrapped row text.
  let dimensions = {
    ..current.dimensions,
    columns: {
      ..current.dimensions.columns,
      spans: current.dimensions.columns.spans.map(span => {
        ..span,
        size: hidden.get((span.first, span.last)).unwrap_or(span.size),
      }),
    },
  }.resolved(digit, current.view.formulas)
  let fallback = if rows {
    self.default_row_height(current, probe, profile)
  } else if current.dimensions.base_column_width is Some(_) {
    dimensions.columns.default_size /
    (0.75 * digit * (if current.view.formulas { 2 } else { 1 }))
  } else {
    current.dimensions.columns.default_size
  }
  let sizes : Map[Int32, Double] = Map([])
  let indent_unit = self.indent_unit(probe, profile)
  for axis in axes {
    sizes[axis] = if rows { fallback } else { 0.0 }
  }
  let centered = if rows {
    conditional.alignment_ranges(
      current,
      styles,
      Map(axes.map(row => (row, true))),
      sheets,
      index,
      calculation.values,
      work.formulas,
    )
  } else {
    []
  }
  let text_ranges : Map[String, Range] = Map([])
  for range in centered {
    let address : Address = { row: range.top, column: range.left, }
    text_ranges[address.name()] = range
  }
  let cells = if changed is Some(addresses) {
    let selected : Array[Cell] = []
    for (row, column) in addresses.keys() {
      if !sizes.contains(if rows { row } else { column }) {
        continue
      }
      let address : Address = { row, column, }
      if current.cells.get(address.name()) is Some(cell) {
        selected.push(cell)
      }
    }
    selected.iter()
  } else if rows {
    let selected : Array[(Int32, Cell)] = []
    for row in sizes.keys() {
      for column in current.cell_columns.get(row).unwrap_or([]) {
        let cell = current.cells.at_address({ row, column, })
        let node = current.document.node(cell.node)
        selected.push((node.start, cell))
      }
    }
    selected.sort_by((a, b) => a.0.compare(b.0))
    selected.iter().map(entry => entry.1)
  } else {
    current.cells.values()
  }
  let cells = cells
    .filter(cell => {
      sizes.contains(if rows { cell.address.row } else { cell.address.column })
    })
    .to_array()
  let rich = self.rich_text_sources(
    current,
    cells.map(cell => cell.address),
    work.formulas,
    parts~,
  )
  let simple_sizes : Map[(@layout.TextStyle, String, String, Int32), Double] = Map([],
  )
  let number_heights : Map[@layout.TextStyle, Double?] = Map([])
  for cell in cells {
    let axis = if rows { cell.address.row } else { cell.address.column }
    let range = current.cell_range(cell.address)
    if cell.address.row != range.top ||
      cell.address.column != range.left ||
      (if rows { range.top != range.bottom } else { range.left != range.right }) {
      continue
    }
    let style = conditional.applied(
      styles[current.style_at(cell.address)],
      cell.address,
      sheets,
      index,
      calculation.values,
      work.formulas,
    )
    guard (
        cell.read_only.is_empty() ||
        (
          cell.read_only == "Rich text cell is read-only" &&
          cell.formula is None &&
          rich.contains(cell.address.name())
        )
      ) &&
      style.diagnostic.is_empty() else {
      @failure.reject(
        "protected-content",
        "Unsupported cell layout: " + cell.address.name(),
      )
    }
    let value = calculation.values
      .get((index, cell.address))
      .unwrap_or(cell.value)
    guard cell.formula is None || value != Blank else {
      @failure.reject(
        "protected-content", "Uncalculated cell requires automatic fitting support",
      )
    }
    if grow &&
      (
        (style.shrink && !style.wrap) ||
        (
          (value == Blank || value is Text(_)) &&
          !(current.view.formulas && cell.formula is Some(_))
        )
      ) {
      continue
    }
    let number = if !current.view.formulas {
      section_display(value, style.format)
    } else {
      None
    }
    let spaced = number
      .map(section => section.spacing_units() > 0)
      .unwrap_or(false)
    let text = if number is Some(section) {
      section.display()
    } else {
      current.view.display(
        cell.formula,
        value,
        style.format,
        self.date1904,
        hidden=current.locked && style.formula_hidden,
      )
    }
    let icon_width = if style.icon is Some(_) { 16.5 } else { 0.0 }
    let text = if style.icon.map(icon => !icon.showValue).unwrap_or(false) {
      ""
    } else {
      text
    }
    if icon_width > 0 {
      sizes[axis] = sizes[axis].max(if rows { 15.0 } else { icon_width })
    }
    if rows &&
      text.is_empty() &&
      !spaced &&
      !rich.contains(cell.address.name()) &&
      style.font == self.normal_font &&
      style.size == self.normal_size {
      continue
    }
    if !rows && text.is_empty() && !spaced {
      continue
    }
    let horizontal = style.text_alignment(value, current.view.formulas)
    let text_range = if ["centerContinuous", "fill"].contains(horizontal) &&
      rows {
      text_ranges.get(cell.address.name()).unwrap_or(range)
    } else {
      range
    }
    let width = dimensions.columns.position(text_range.right + 1) -
      dimensions.columns.position(text_range.left)
    let indent = style.indent.to_double() * indent_unit
    let available = width -
      3.75 -
      icon_width -
      (if horizontal == "distributed" {
        2 * indent
      } else if (
          style.wrap && !["justify", "centerContinuous"].contains(horizontal)
        ) ||
        ["left", "right"].contains(horizontal) {
        indent
      } else {
        0.0
      })
    guard !["centerContinuous", "fill"].contains(horizontal) ||
      available <= 14400 else {
      @failure.reject(
        "limit-exceeded", "Aligned cell text exceeds the layout width budget",
      )
    }
    let key = if number is None &&
      !text.is_empty() &&
      !rich.contains(cell.address.name()) &&
      !style.wrap &&
      !style.shrink &&
      style.rotation == 0 &&
      icon_width == 0 &&
      ["left", "center", "right"].contains(horizontal) &&
      text.iter().all(ch => ch >= ' ' && ch <= '~') {
      let face = style.text_style()
      if rows &&
        !current.view.formulas &&
        cell.formula is None &&
        value is Number(_) &&
        style.format == "General" &&
        face.script == "baseline" &&
        face.size > 0 &&
        face.size <= 1024 &&
        text.iter().all(ch => FitNumberCharacters.contains(ch.to_string())) {
        let height = match number_heights.get(face) {
          Some(height) => height
          None => {
            let height = fit_number_row_height(probe, profile, face, work)
            number_heights[face] = height
            height
          }
        }
        if height is Some(height) {
          sizes[axis] = sizes[axis].max(height)
          continue
        }
      }
      Some((face, text, horizontal, style.indent))
    } else {
      None
    }
    if key is Some(key) && simple_sizes.get(key) is Some(measured) {
      sizes[axis] = sizes[axis].max(measured)
      continue
    }
    work.charge_text(
      text.length() +
      number.map(section => section.spacing_units()).unwrap_or(0),
    )
    // ONLYOFFICE uses a single line height for a wrapped horizontal merge.
    let content = if text.is_empty() ||
      (
        rows &&
        range.left != range.right &&
        (style.wrap || horizontal == "distributed")
      ) {
      " "
    } else {
      text
    }
    let spans = if rich.get(cell.address.name()) is Some((tree, root)) &&
      (
        reading ||
        !current.measure_plain_phonetic(
          cell,
          tree,
          root,
          self.original_font_count,
          work.formulas,
        )
      ) {
      let spans = rich_layout_spans(
        tree,
        root,
        style,
        self.theme,
        work.formulas,
      )
      let spans = if content == text {
        spans
      } else {
        spans.map(span => { ..span, text: " ", })
      }
      Some(spans)
    } else {
      None
    }
    let block = style.cell_text_block(
      probe,
      profile,
      content,
      spans,
      available.max(0.75).min(14400),
      wrap=content == text &&
        (style.wrap || (rows && horizontal == "distributed")) &&
        !grow,
      shrink=rows && style.shrink && horizontal != "fill",
      justify=false,
      distributed=false,
      fill=rows && horizontal == "fill",
      number~,
      repeat_fill=rows,
    )
    if rows && horizontal == "fill" {
      work.units += (filled_text_units(block) - text.length()).max(0)
      guard work.units <= 262144 else {
        @failure.reject(
          "limit-exceeded", "Automatic fitting filled text exceeds budget",
        )
      }
    }
    let (text_width, text_height) = rotated_size(block, style.rotation)
    let measured = if rows {
      // Rotated placement reserves the existing cell insets around the turned text.
      let inset = if style.rotation != 0 && style.rotation != 255 {
        3.0
      } else {
        0.0
      }
      ((text_height + inset) / 0.75).ceil() * 0.75
    } else {
      text_width +
      icon_width +
      (if horizontal == "distributed" {
        2 * indent
      } else if ["left", "right"].contains(horizontal) {
        indent
      } else {
        0.0
      })
    }
    if key is Some(key) {
      simple_sizes[key] = measured
    }
    sizes[axis] = sizes[axis].max(measured)
  }
  for axis in axes {
    let measured = sizes[axis]
    if grow_default &&
      (measured == 0 || measured + 3.75 <= dimensions.columns.size(axis)) {
      sizes.remove(axis)
      continue
    }
    sizes[axis] = if rows {
      measured.min(409.5)
    } else if measured == 0 {
      fallback
    } else {
      let pixels = measured /
        (0.75 * (if current.view.formulas { 2 } else { 1 })) +
        5.0
      if grow_default {
        // The grid floors source widths to whole pixels. Round this growth up.
        let width_units = (pixels.ceil() * 256.0 / digit).ceil()
        sizes[axis] = (width_units / 256.0).min(255)
        continue
      }
      let one = digit + 5.0
      let characters : Double = if pixels < one {
        1.0 - (100.0 * (one - pixels) / one + 0.49999).floor() / 100.0
      } else {
        ((pixels - 5.0) / digit * 100.0 + 0.5).floor() / 100.0
      }
      // Native AutoFit rounds character counts before encoding the padded source width.
      (((characters * digit + 5.0) / digit * 256.0).floor() / 256.0)
      .max(1.0 / 256)
      .min(255)
    }
    if grow {
      sizes[axis] = sizes[axis].max(current.dimensions.columns.size(axis))
    }
  }
  sizes
}

///|
fn Sheet::fitted_changes(
  self : Sheet,
  sizes : Map[Int32, Double],
  rows~ : Bool,
  best_fit~ : Bool = true,
) -> Array[@xml.SourceChange] raise @failure.Failure {
  if rows {
    if sizes.keys().all(row => self.rows.contains(row)) {
      let subset = [self.document.nodes()[0], self.document.node(self.data)]
      for row in sizes.keys() {
        subset.push(self.document.node(self.rows[row]))
      }
      return self.row_height_changes(
        Tree::new(self.document, subset=Some(subset)),
        sizes,
        best_fit~,
      )
    }
    return self.row_height_changes(
      Tree::rows(self.document, self.data),
      sizes,
      best_fit~,
    )
  }
  let tree = Tree::new(self.document)
  let axes = sizes.keys().to_array()
  axes.sort()
  let spans : Array[AxisSpan] = []
  for axis in axes {
    let size = sizes[axis]
    if spans.last() is Some(span) && span.size == size && span.last + 1 == axis {
      spans[spans.length() - 1] = { ..span, last: axis, }
    } else {
      spans.push({ first: axis, last: axis, size, })
    }
  }
  self.column_width_changes(
    tree,
    axes[0],
    axes.last().unwrap(),
    spans,
    best_fit~,
  )
}

///|
/// Fit current displayed values, then keep automatic axes updated in later transactions.
pub fn Session::auto_fit(
  self : Session,
  revision : Int32,
  sheet : String,
  first : Int32,
  last : Int32,
  probe : @layout.TextProbe,
  profile : Map[String, String],
  rows~ : Bool,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  guard first >= 1 &&
    last >= first &&
    last <= (if rows { WorksheetRows } else { WorksheetColumns }) else {
    @failure.reject("invalid-operation", "Invalid automatic dimension range")
  }
  guard last - first < 4096 else {
    @failure.reject("limit-exceeded", "Automatic fitting exceeds 4096 axes")
  }
  let index = self.sheet_index(sheet)
  let current = self.sheets[index]
  let reason = self.dimension_reason(current)
  guard reason.is_empty() else { @failure.reject("protected-content", reason) }
  let work : FitWork = {
    axes: 0,
    cells: 0,
    units: 0,
    formulas: self.formula_work(),
  }
  let sizes = self.fit_sizes(
    current,
    self.sheets,
    index,
    self.calculation.unwrap(),
    self.styles,
    Array::makei(last - first + 1, offset => first + offset),
    probe,
    profile,
    work,
    rows~,
  )
  let changes = current.fitted_changes(sizes, rows~)
  let (document, edit) = current.document.edit_source(changes)
  if document.source() == current.document.source() {
    self.font_context = Some((probe, profile.copy()))
    return self.query()
  }
  let sheets = self.sheets.copy()
  sheets[index] = Sheet::read(
    current.id,
    current.name,
    current.state,
    document,
    self.strings,
    self.styles.length(),
  )
  self.commit(
    sheets,
    self.workbook,
    self.calculation.unwrap(),
    [(current.id, edit)],
    self.selection,
    font_context=Some((probe, profile.copy())),
    fit_work=work,
  )
  self.query()
}
