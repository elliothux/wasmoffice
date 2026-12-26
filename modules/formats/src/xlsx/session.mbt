///|
pub const WorksheetCount : Int32 = 256

///|
priv struct History {
  before_content_revision : Int32
  after_content_revision : Int32
  view_only : Bool
  before_volatile : Map[(Int32, Address), VolatileResult]
  after_volatile : Map[(Int32, Address), VolatileResult]
  before_external : Map[String, ExternalWorkbook]
  after_external : Map[String, ExternalWorkbook]
  edits : Array[(String, @xml.Edit)]
  mut created : Sheet?
  created_parts : Map[String, @xml.Document]
  mut deleted : Sheet?
  removed : Map[String, @xml.Document]
  removed_media : Map[String, Bytes]
  before_removed : Array[String]
  after_removed : Array[String]
  added_media : Map[String, Bytes]
  mut bytes : Int32
  before : SelectionSnapshot
  after : SelectionSnapshot
  before_picture : (String, String)?
  after_picture : (String, String)?
  sparse_deltas : Array[SparseHistoryDelta]
  sparse_cache_deltas : Array[SparseCacheDelta]
  before_dimension : String?
  after_dimension : String?
  mut materialized_edits : (Bool, Array[(String, @xml.Edit, Bool)])?
}

///|
struct Session {
  opc : @opc.Package
  main : String
  mut workbook : @xml.Document
  mut parts : Map[String, @xml.Document]
  mut media : Map[String, Bytes]
  mut removed : Array[String]
  mut next_sheet : Int32
  budget : @archive.Budget
  strings : Array[(String, Bool)]
  strings_part : String?
  original_font_count : Int32
  mut styles : Array[CellStyle]
  theme : Array[String]
  normal_font : String
  normal_size : Double
  mut font_context : (@layout.TextProbe, Map[String, String])?
  date1904 : Bool
  random : @random.Rand?
  mut calendar_date : (Int32, Int32, Int32)?
  mut calendar_time : Double
  mut sheets : Array[Sheet]
  mut selection : (String, Range)
  mut prior_areas : Array[Range]
  mut prior_endpoints : Array[(Address, Address)]
  mut drawing_selection : (String, String)?
  slicer_scrolls : Map[(String, String), Int32]
  mut anchor : Address
  mut focus : Address
  mut grid : Grid?
  mut grid_id : Int32
  mut revision : Int32
  mut content_revision : Int32
  mut read_cache : ReadCache?
  mut measured_rows : Map[String, MeasuredRows]
  history : Array[History]
  redo : Array[History]
  mut history_bytes : Int32
  capture_batch_history : Bool
  mut read_only : String
  mut calculation : Calculation?
  mut chart_bindings : Array[(Int32, Range)]?
  mut closed : Bool
  diagnostics : Array[String]
  external_links : Array[ExternalLink]
  mut external_bindings : Map[String, ExternalWorkbook]
  dynamic_metadata : DynamicMetadata
  materialized_sparse_sheets : Set[String]
  mut row_blocks : RowBlocks?
  mut materialize : MaterializeState?
  mut xml_load : (String, @archive.EntryStream, Array[Bytes], Int64)?
  mut save_compare_cache : (Int32, Map[String, Bool])
  protection_cache : Map[String, (Int32, Bool, Bool, String?)]
  protection_scans : Map[String, ProtectionScanState]
  udf : UdfState
}

///|
pub fn Session::open(
  bytes : Bytes,
  budget : @archive.Budget,
  date~ : String? = None,
  random_seed~ : Bytes? = None,
) -> Session raise @failure.Failure {
  Session::from_package(
    @opc.Package::open(bytes, budget),
    budget,
    date~,
    random_seed~,
  )
}

///|
pub fn Session::open_indexed(
  opc : @opc.Package,
  budget : @archive.Budget,
  date~ : String? = None,
  random_seed~ : Bytes? = None,
) -> Session raise @failure.Failure {
  Session::from_package(opc, budget, date~, random_seed~, lazy_sheets=true)
}

///|
fn Session::check(self : Session) -> Unit raise @failure.Failure {
  guard !self.closed else {
    @failure.reject("closed-session", "XLSX session is closed")
  }
}

///|
pub fn Session::current_revision(
  self : Session,
) -> Int32 raise @failure.Failure {
  self.check()
  self.revision
}

///|
fn Session::check_revision(
  self : Session,
  revision : Int32,
  complete~ : Bool = true,
) -> Unit raise @failure.Failure {
  self.check()
  guard revision == self.revision else {
    @failure.reject("revision-conflict", "Workbook revision changed")
  }
  if complete {
    self.finish_row_blocks()
  }
}

///|
fn Session::sheet_index(
  self : Session,
  id : String,
) -> Int32 raise @failure.Failure {
  self.check()
  for index, sheet in self.sheets {
    if sheet.id == id {
      if sheet.deferred && sheet.cells.is_empty() {
        let streamed = match self.row_blocks {
          Some(blocks) => blocks.part == id
          None => false
        }
        if streamed {
          if self.row_blocks is Some(blocks) && !blocks.prefix_done {
            self.pump_rows(Some(1))
          }
        } else {
          self.load_deferred_sheet(index)
        }
      }
      return index
    }
  }
  @failure.reject("invalid-sheet", "Unknown worksheet identity")
}

///|
pub fn Session::query(
  self : Session,
  sheet~ : String? = None,
  range~ : String? = None,
) -> Json raise @failure.Failure {
  self.query_with_prefetched(sheet~, range~, prefetched=None)
}

///|
fn Session::query_with_prefetched(
  self : Session,
  sheet~ : String? = None,
  range~ : String? = None,
  prefetched~ : (Map[(Int32, Int32), Cell], Map[Int32, Int32], Set[Int32])? = None,
  prefetched_prior~ : (Map[(Int32, Int32), Cell], Set[Int32])? = None,
) -> Json raise @failure.Failure {
  self.check()
  if prefetched is None && range is Some(value) {
    self.pump_rows(Some(Range::parse(value).bottom))
  }
  let id = sheet.unwrap_or(self.selection.0)
  let sheet_index = if prefetched is Some(_) {
    self.sheet_index_loaded(id)
  } else {
    self.sheet_index(id)
  }
  let current = self.sheets[sheet_index]
  let range = range.map(Range::parse).unwrap_or(self.selection.1)
  let prior = if (id, range) == self.selection { self.prior_areas } else { [] }
  let addresses = if prior.is_empty() {
    None
  } else {
    bounded_area_cells([..prior, range], CellFragmentCells)
  }
  let cells : Array[QueryCell] = []
  let selected : Array[Cell] = []
  let mut pref_row_styles : Map[Int32, Int32] = Map([])
  let mut pref_hidden : Set[Int32] = Set([])
  let mut resolved_prior = prefetched_prior
  let mut use_sparse_rect = prefetched is Some(_)
  if prefetched is Some((rect_cells, r_styles, r_hidden)) {
    pref_row_styles = r_styles
    pref_hidden = r_hidden
    for _, cell in rect_cells {
      selected.push(cell)
    }
    selected.sort_by((a, b) => {
      if a.address.row == b.address.row {
        a.address.column.compare(b.address.column)
      } else {
        a.address.row.compare(b.address.row)
      }
    })
  } else if self.is_sparse_sheet(id) && !prior.is_empty() {
    let (all_cells, all_styles, all_hidden) = self.read_sparse_areas(
      sheet_index,
      [..prior, range],
      max_cells=4096,
    )
    use_sparse_rect = true
    pref_row_styles = all_styles
    pref_hidden = all_hidden
    resolved_prior = Some((all_cells, all_hidden))
    for _, cell in all_cells {
      if range.contains(cell.address) {
        selected.push(cell)
      }
    }
    selected.sort_by((a, b) => {
      if a.address.row == b.address.row {
        a.address.column.compare(b.address.column)
      } else {
        a.address.row.compare(b.address.row)
      }
    })
  } else if self.is_sparse_sheet(id) && !self.sparse_range_resident(id, range) {
    use_sparse_rect = true
    let (rect_cells, r_styles, r_hidden) = self.read_sparse_rect(
      sheet_index,
      range,
      max_cells=4096,
    )
    pref_row_styles = r_styles
    pref_hidden = r_hidden
    for _, cell in rect_cells {
      selected.push(cell)
    }
    selected.sort_by((a, b) => {
      if a.address.row == b.address.row {
        a.address.column.compare(b.address.column)
      } else {
        a.address.row.compare(b.address.row)
      }
    })
  } else {
    let area = (range.bottom - range.top + 1).to_int64() *
      (range.right - range.left + 1).to_int64()
    // Only enumerate addresses when the rectangle is much smaller than the sheet.
    if area <= (current.cells.length() / 16).min(256).to_int64() {
      for row in range.top..<=range.bottom {
        for column in range.left..<=range.right {
          let key = Address::{ row, column, }.name()
          if current.cells.get(key) is Some(cell) {
            selected.push(cell)
          }
        }
      }
    } else {
      for cell in current.cells.values() {
        if range.contains(cell.address) {
          guard selected.length() < 4096 else {
            @failure.reject(
              "limit-exceeded", "Query exceeds 4096 cells; request a smaller rectangle",
            )
          }
          selected.push(cell)
        }
      }
      selected.sort_by((a, b) => {
        if a.address.row == b.address.row {
          a.address.column.compare(b.address.column)
        } else {
          a.address.row.compare(b.address.row)
        }
      })
    }
  }
  let work : FormulaWork = self.formula_work()
  // Formatting diagnostics keep a post-commit query from reporting a failed write.
  let conditional : ConditionalRules = self.read_conditional_rules(
    sheet_index, work,
  ) catch {
    @failure.Failure(code="limit-exceeded", message~, ..) =>
      {
        rules: [],
        table_styles: TableStyles::empty(),
        reason: message,
        scales: ConditionalMemo::new(),
        duplicates: ConditionalMemo::new(),
      }
    error => raise error
  }
  let diagnostics = self.diagnostics.filter(diagnostic => {
    !conditional.renders(diagnostic, current)
  })
  let external = self.external_status()
  for item in external {
    if item.status != "bound" {
      diagnostics.push("external-workbook:" + item.status + ":" + item.name)
    }
  }
  if self.calculation is Some(calculation) {
    for (index, address) in calculation.iteration_exhausted {
      diagnostics.push(
        "iteration-limit:" + self.sheets[index].id + ":" + address.name(),
      )
    }
  }
  if !conditional.reason.is_empty() {
    diagnostics.push(
      "conditional-format:" + current.id + ":" + conditional.reason,
    )
  }
  for cell in selected {
    let effective = current.effective_cell(cell.address).unwrap_or(cell)
    let calculated = match
      self.calculation.bind(calculation => {
        calculation.values.get((sheet_index, cell.address))
      }) {
      Some(v) => Some(v)
      None =>
        current.sparse_cache_edits.get((cell.address.row, cell.address.column))
    }
    let details : QueryCell = current.query_cell(
      cell.address,
      self.cell_edit_reason(current, cell.address, style=Some(effective.style)),
      calculated,
      hide_formula=self.styles[effective.style].formula_hidden,
      calculation_reason=self.cell_calculation_reason(sheet_index, cell.address),
      spill?=self.query_spill(sheet_index, cell.address),
      cell_override=if use_sparse_rect { Some(effective) } else { None },
      style_override=if use_sparse_rect { Some(effective.style) } else { None },
      udf_cache_state=self.udf_cell_cache_state(sheet_index, cell.address),
    )
    let value = calculated.unwrap_or(effective.value)
    if current.view.formulas ||
      !(effective.formula is Some(_) && value == Blank) {
      let base = self.styles[effective.style]
      let style = conditional.applied(
        base,
        cell.address,
        self.sheets,
        sheet_index,
        self.calculation.map(c => c.values).unwrap_or(Map([])),
        work,
      ) catch {
        @failure.Failure(code="limit-exceeded", message~, ..) =>
          { ..base, diagnostic: message, }
        error => raise error
      }
      details.display = current.view.display(
        cell.formula,
        value,
        style.format,
        self.date1904,
        hidden=current.locked && style.formula_hidden,
      )
      if !style.diagnostic.is_empty() {
        let diagnostic = "cell-style:" + current.id + ":" + style.diagnostic
        if !diagnostics.contains(diagnostic) {
          diagnostics.push(diagnostic)
        }
      }
    }
    cells.push(details)
  }
  if !current.is_chart() &&
    range.top == range.bottom &&
    range.left == range.right &&
    cells.is_empty() {
    let empty_addr : Address = { row: range.top, column: range.left, }
    let empty_style = match current.sparse_edits.get((range.top, range.left)) {
      Some(edit) => Some(edit.style())
      None => pref_row_styles.get(range.top)
    }
    cells.push(
      current.query_cell(
        empty_addr,
        self.cell_edit_reason(current, empty_addr, style=empty_style),
        None,
        hide_formula=false,
        calculation_reason="",
        style_override=empty_style,
      ),
    )
  }
  let current_tree = Tree::worksheet_properties(current.document)
  let reference_reason = self.sheet_rename_reason(
    tables=true,
    sparklines=true,
    pictures=true,
    charts=true,
    analysis=true,
    threads=true,
    current_tree~,
  )
  let copy_reason = if reference_reason.is_empty() {
    ""
  } else {
    self.sheet_rename_reason(
      tables=true,
      pivots=true,
      sparklines=true,
      pictures=true,
      charts=true,
      analysis=true,
      threads=true,
      current_tree~,
    )
  }
  let result : QueryState = {
    revision: self.revision,
    contentRevision: self.content_revision,
    sheets: self.sheets.map(sheet => {
      id: sheet.id,
      name: sheet.name,
      state: sheet.state,
      kind: if sheet.is_chart() {
        "chartsheet"
      } else {
        "worksheet"
      },
      locked: sheet.locked,
    }),
    mainPart: self.main,
    fontKeys: self.font_keys(),
    sheet: current.id,
    hasDrawing: !current_tree
    .all(current_tree.sheet_root().id, "drawing")
    .is_empty(),
    outline: self.outline_query(current, current_tree),
    tables: self.table_query(current, current_tree),
    tableStyles: self
    .custom_table_styles(self.parts)
    .values()
    .to_array()
    .map(style => {
      name: style.name,
      readOnlyReason: style.reason,
      elements: if style.reason.is_empty() {
        table_element_order()
        .iter()
        .filter_map(kind => style.elements.get(kind))
        .to_array()
      } else {
        []
      },
    }),
    view: {
      gridLines: current.view.grid_lines,
      headings: current.view.headings,
      rtl: current.view.rtl,
      formulas: current.view.formulas,
      zoomScale: current.zoom_scale,
      readOnlyReason: self.freeze_reason(current),
    },
    statistics: self.selection_statistics(
      sheet_index,
      range,
      selected,
      prior~,
      addresses~,
      prefetched_prior=resolved_prior,
      prefetched_hidden=pref_hidden,
    ),
    filter: self.filter_query(sheet_index, tree=current_tree),
    sparklines: self.sparkline_query(current),
    names: self.names_query(current_tree),
    hyperlink: self.hyperlink_query(
      current,
      current.merge_target(range),
      current_tree,
    ),
    cells,
    selection: {
      anchor: self.anchor.name(),
      focus: self.focus.name(),
      sheet: self.selection.0,
      range: self.selection.1,
      address: self.selection.1.name(),
      areas: self.selected_areas(),
      areaEndpoints: self.selected_area_endpoints(),
    },
    canUndo: !self.history.is_empty(),
    canRedo: !self.redo.is_empty(),
    historyBytes: self.history_bytes,
    readOnlyReason: self.read_only,
    note: self.note_query(current, range),
    sheetEditReason: self.sheet_edit_reason(analysis=true),
    protection: self.protection_query(current, current_tree),
    workbookProtection: self.workbook_protection_query(),
    sheetRenameReason: reference_reason,
    sheetCopyReason: copy_reason,
    sheetDeleteReason: copy_reason,
    frozen: {
      rows: current.frozen.rows,
      columns: current.frozen.columns,
      readOnlyReason: self.freeze_reason(current),
    },
    split: { value: current.frozen.split(), },
    splitEditReason: self.freeze_reason(current, require_calculation=false),
    printSetup: self.print_setup_query(current, current_tree),
    dataValidation: self.validation_query(sheet_index, range, current_tree),
    conditionalFormats: self.conditional_query(
      current, conditional, current_tree,
    ),
    printRange: self.print_range_query(sheet_index),
    headerFooter: self.header_footer_query(current, current_tree),
    dimensions: {
      rowHeight: {
        value: (if self.grid is Some(grid) &&
          grid.revision == self.revision &&
          grid.sheet == current.id {
          grid.dimensions.rows
        } else {
          current.dimensions.rows
        }).uniform(range.top, range.bottom),
      },
      columnWidth: {
        value: current.dimensions.columns.uniform(range.left, range.right),
      },
      readOnlyReason: self.dimension_reason(current),
    },
    formatting: self.formatting(current, range, prior~, addresses~),
    normalFont: self.normal_font,
    merging: self.merging(current, range, selected, current_tree, prior),
    diagnostics,
    date1904: self.date1904,
    iteration: IterationSettings::read(self.workbook),
    externalReferences: external,
  }
  ToJson::to_json(result)
}

///|
pub fn Session::close(self : Session) -> Unit {
  self.closed = true
  self.read_cache = None
  self.sheets.clear()
  self.parts.clear()
  self.media.clear()
  self.removed.clear()
  self.strings.clear()
  self.history.clear()
  self.redo.clear()
  self.external_bindings.clear()
  self.external_links.clear()
  self.diagnostics.clear()
  self.history_bytes = 0
  self.calculation = None
  self.chart_bindings = None
  self.font_context = None
  self.grid = None
  self.drawing_selection = None
  self.opc.close()
  self.slicer_scrolls.clear()
  self.row_blocks = None
  self.materialize = None
  self.xml_load = None
  self.save_compare_cache = (-1, Map([]))
  self.protection_cache.clear()
  self.protection_scans.clear()
  self.udf.clear()
}
