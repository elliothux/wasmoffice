///|
pub const RectangularEditCells : Int32 = 4096

///|
const RectangularEditTextUnits : Int32 = 1048576

///|
fn escaped_attribute(value : String) -> String raise @failure.Failure {
  @xml.escape_text(value).replace_all(old="\"", new="&quot;")
}

///|
fn value_xml(
  prefix : String,
  value : Value,
) -> (String, String) raise @failure.Failure {
  match value {
    Blank => ("", "")
    Number(value) => ("", "<\{prefix}v>\{value}</\{prefix}v>")
    Boolean(value) =>
      (" t=\"b\"", "<\{prefix}v>\{if value { 1 } else { 0 }}</\{prefix}v>")
    Text(text) =>
      (
        " t=\"inlineStr\"",
        "<\{prefix}is><\{prefix}t xml:space=\"preserve\">\{encode_text(text)}</\{prefix}t></\{prefix}is>",
      )
    Error(value) =>
      (" t=\"e\"", "<\{prefix}v>\{@xml.escape_text(value)}</\{prefix}v>")
  }
}

///|
fn Sheet::cell_xml(
  self : Sheet,
  tree : Tree,
  address : Address,
  value : CellContent,
  style~ : Int32? = None,
  dynamic~ : Range? = None,
  metadata_index~ : String = "1",
  rich~ : Array[CopiedRichRun]? = None,
) -> String raise @failure.Failure {
  let key = address.name()
  let original = self.cells.get(key).map(cell => tree.nodes[cell.node])
  let qualified = original
    .map(node => node.qualified)
    .unwrap_or_else(() => {
      match self.rows.get(address.row) {
        Some(row_id) => {
          let row_q = tree.nodes[row_id].qualified
          row_q[:row_q.length() - 3].to_owned() + "c"
        }
        None =>
          tree.nodes[self.data].qualified[:tree.nodes[self.data].qualified.length() -
          9].to_owned() +
          "c"
      }
    })
  let prefix = qualified[:qualified.length() - 1].to_owned()
  let before = original.map(node => {
    self.document.source_view(node.start, node.end)
  })
  let (kind, generated) = match rich {
    Some(runs) => (" t=\"inlineStr\"", rich_runs_markup(runs, prefix))
    None => content_xml(prefix, value)
  }
  let content = if dynamic is Some(range) && value.formula is Some(formula) {
    generated.replace(
      old="<\{prefix}f>\{@xml.escape_text(formula)}</\{prefix}f>",
      new="<\{prefix}f t=\"array\" ref=\"\{range.name()}\">\{@xml.escape_text(formula)}</\{prefix}f>",
    )
  } else if value.keep_shared &&
    value.formula is Some(formula) &&
    original is Some(node) &&
    tree.one(node.id, "f") is Some(f) {
    generated.replace(
      old="<\{prefix}f>\{@xml.escape_text(formula)}</\{prefix}f>",
      new=self.document.source_view(f.start, f.end),
    )
  } else {
    generated
  }
  let output = StringBuilder()
  output <+ "<\{qualified} r=\"\{key}\""
  if dynamic is Some(_) {
    output <+
      " cm=\"\{original.bind(node => node.attribute("cm")).unwrap_or(metadata_index)}\""
  }
  if style is Some(id) {
    output <+ " s=\"\{id}\""
  }
  if original is Some(node) && before is Some(source) {
    for attribute in node.attributes {
      if !(attribute.uri.is_empty() &&
        (
          ["r", "t"].contains(attribute.name) ||
          (
            attribute.name == "cm" &&
            (
              dynamic is Some(_) ||
              self.cells.get(key).bind(cell => cell.dynamic_range) is Some(_)
            )
          ) ||
          (style is Some(_) && attribute.name == "s")
        )) {
        // Cache updates may touch read-only formulas; retain their other attributes exactly.
        let mut end = attribute.start - node.start - 1
        while end > 0 && source[end] != 61 {
          end -= 1
        }
        while end > 0 && [32, 9, 10, 13].contains(source[end - 1].to_int()) {
          end -= 1
        }
        let mut start = end
        while start > 0 &&
              ![32, 9, 10, 13, 60].contains(source[start - 1].to_int()) {
          start -= 1
        }
        output.write_char(' ')
        output.write_view(source[start:attribute.end - node.start + 1])
      }
    }
    for (prefix, uri) in node.namespaces {
      output <+
        " \{if prefix.is_empty() { "xmlns" } else { "xmlns:" + prefix }}=\"\{escaped_attribute(uri)}\""
    }
  }
  output.write_string(kind)
  output <+ ">"
  output.write_string(content)
  if original is Some(node) && before is Some(source) && !node.empty {
    let mut cursor = node.opening_end - node.start
    for child in tree.children.get(node.id).unwrap_or([]) {
      if child.uri == spreadsheet_uri && ["v", "f", "is"].contains(child.name) {
        output.write_view(source[cursor:child.start - node.start])
        cursor = child.end - node.start
      }
    }
    output.write_view(source[cursor:node.closing_start - node.start])
  }
  output <+ "</\{qualified}>"
  output.to_string()
}

///|
fn insertion(node : @xml.Node, content : String) -> @xml.SourceChange {
  if node.empty {
    {
      node: node.id,
      offset: node.opening_end - node.start - 2,
      length: 2,
      xml: ">\{content}</\{node.qualified}>",
    }
  } else {
    {
      node: node.id,
      offset: node.closing_start - node.start,
      length: 0,
      xml: content,
    }
  }
}

///|
/// Resolve a single A1 cell address to its merged-cell anchor address.
pub fn Session::cell_anchor(
  self : Session,
  sheet : String,
  address : String,
) -> String raise @failure.Failure {
  self.check()
  let index = self.sheet_index(sheet)
  let current = self.sheets[index]
  let parsed = Range::parse(address)
  guard parsed.top == parsed.bottom && parsed.left == parsed.right else {
    @failure.reject(
      "invalid-operation",
      "Expected a single cell address: \"\{address}\"",
    )
  }
  let merged = current.cell_range({ row: parsed.top, column: parsed.left, })
  Address::{ row: merged.top, column: merged.left, }.name()
}

///|
pub fn Session::replace(
  self : Session,
  revision : Int32,
  sheet : String,
  range : String,
  values : Array[Array[String]],
  literal~ : Bool = false,
  accept_warnings~ : Bool = false,
  date~ : String? = None,
  replay_udf_inputs~ : Array[UdfReplayEntry]? = None,
) -> Json raise @failure.Failure {
  self.with_command_date(
    revision,
    date,
    () => {
      self.replace_current(
        sheet,
        range,
        values,
        literal,
        accept_warnings,
        replay_udf_inputs~,
      )
    },
    complete=!self.is_sparse_sheet(sheet),
  )
}

///|
fn Session::replace_current(
  self : Session,
  sheet : String,
  range : String,
  values : Array[Array[String]],
  literal : Bool,
  accept_warnings : Bool,
  replay_udf_inputs~ : Array[UdfReplayEntry]? = None,
) -> Json raise @failure.Failure {
  guard self.revision < 2147483647 else {
    @failure.reject("limit-exceeded", "Workbook revision exhausted")
  }
  guard self.read_only.is_empty() else {
    @failure.reject("protected-content", self.read_only)
  }
  let index = self.sheet_index(sheet)
  if self.is_sparse_sheet(sheet) {
    let fp = replace_command_fingerprint(
      sheet, range, values, literal, accept_warnings,
    )
    let skip = match self.row_blocks {
      Some(b) if b.part == sheet =>
        b.materialize_fallback == Some((self.revision, fp))
      _ => false
    }
    if !skip {
      if self.try_replace_sparse(
          index, sheet, range, values, literal, accept_warnings,
        )
        is Some(result) {
        return result
      }
    }
    if self.row_blocks is Some(b) && b.part == sheet {
      b.materialize_fallback = Some((self.revision, fp))
    }
    self.finish_row_blocks() catch {
      @failure.Failure(code="source-range-required", ..) as err => raise err
      err => {
        if self.row_blocks is Some(b) && b.part == sheet {
          b.materialize_fallback = None
        }
        raise err
      }
    }
  }
  let current = self.sheets[index]
  let parsed = Range::parse(range)
  let target = if parsed.top == parsed.bottom && parsed.left == parsed.right {
    let merged = current.cell_range({ row: parsed.top, column: parsed.left, })
    {
      top: merged.top,
      bottom: merged.top,
      left: merged.left,
      right: merged.left,
    }
  } else {
    parsed
  }
  let count = (target.bottom - target.top + 1).to_int64() *
    (target.right - target.left + 1).to_int64()
  guard count <= RectangularEditCells.to_int64() &&
    values.length() == target.bottom - target.top + 1 &&
    values.all(row => row.length() == target.right - target.left + 1) else {
    @failure.reject(
      "limit-exceeded",
      "Rectangular edit exceeds \{RectangularEditCells} cells or has invalid dimensions",
    )
  }
  let single = count == 1
  guard single || !current.merges.any(merge => merge.intersects(target)) else {
    @failure.reject(
      "protected-content", "Rectangular writes cannot intersect merged cells",
    )
  }
  let updates : Map[String, CellContent] = Map([])
  let dates : Map[String, (Int32, Int32)] = Map([])
  let mut units = 0
  for row, fields in values {
    for column, text in fields {
      let mut address = { row: target.top + row, column: target.left + column, }
      if single {
        for merge in current.merges {
          if merge.contains(address) {
            address = { row: merge.top, column: merge.left, }
            break
          }
        }
      }
      let key = address.name()
      let cell = current.cells.get(key)
      let reason = self.cell_edit_reason(current, address)
      guard reason.is_empty() else {
        @failure.reject("protected-content", reason)
      }
      guard text.length() <= RectangularEditTextUnits - units else {
        @failure.reject("limit-exceeded", "Edit input exceeds UTF-16 budget")
      }
      units += text.length()
      let (value, expression) = parsed_cell_input(text, literal)
      if value.formula is Some(formula) &&
        cell.bind(cell => cell.formula) == Some(formula) {
        continue
      }
      if cell.map(cell => cell.value).unwrap_or(Blank) != value.value ||
        cell.bind(cell => cell.formula) != value.formula {
        updates[key] = value
        if expression is Some(Function("TODAY", _)) && !current.locked {
          let base = current.style_at(address)
          if self.styles[base].format == "General" {
            dates[key] = (base, 0)
          }
        }
      }
    }
  }
  if updates.is_empty() {
    return self.query(sheet=Some(sheet), range=Some(target.name()))
  }
  let formatting = if dates.is_empty() {
    None
  } else {
    Some(
      self.derive_formats(dates, [
        CellFormat::new(numberFormat=Some("yyyy/mm/dd")),
      ]),
    )
  }
  self.commit_cells(
    Map([(index, updates)]),
    (sheet, target),
    accept_warnings~,
    formatting~,
    fit_default_columns=if dates.is_empty() {
      None
    } else {
      Some((index, dates.keys().to_array()))
    },
    styles=match formatting {
      Some(plan) => Map([(index, plan.indices)])
      None => Map([])
    },
    replay_udf_inputs~,
  )
}

///|
fn Session::validate(
  self : Session,
  sheets : Array[Sheet],
  workbook? : @xml.Document,
  parts? : Map[String, @xml.Document],
  removed~ : Array[String] = self.removed,
  media~ : Map[String, Bytes] = self.media,
) -> Unit raise @failure.Failure {
  let mut cells = 0
  let mut units = 0
  let workbook = workbook.unwrap_or(self.workbook)
  let xml_parts = parts.unwrap_or(self.parts)
  for sheet in sheets {
    cells += sheet.cells.length()
    units += sheet.text_units
  }
  guard cells <= 100000 && units <= 4194304 else {
    @failure.reject("limit-exceeded", "Workbook cells or text exceed budget")
  }
  self.opc.validate_part_updates(
    self.part_updates(sheets, workbook, xml_parts, media),
    removed~,
  )
}

///|
pub fn Session::undo(
  self : Session,
  revision : Int32,
  redo~ : Bool = false,
) -> Json raise @failure.Failure {
  self.check_revision(revision, complete=false)
  let source = if redo { self.redo } else { self.history }
  let target = if redo { self.history } else { self.redo }
  guard source.last() is Some(entry) else { return self.query() }
  guard self.revision < 2147483647 else {
    @failure.reject("limit-exceeded", "Workbook revision exhausted")
  }
  if !entry.sparse_deltas.is_empty() {
    let edited_sheet_id = entry.sparse_deltas[0].sheet_id
    let target_sel = if redo { entry.after } else { entry.before }
    let (target_sheet, target_range) = target_sel.active
    let target_idx = self.sheet_index(target_sheet)
    let all_areas = [..target_sel.prior_areas, target_range]
    if self.is_sparse_sheet(edited_sheet_id) {
      if self.is_sparse_sheet(target_sheet) {
        let (next_edits, next_caches) = preview_sparse_history_maps(
          self.sheets[target_idx],
          entry,
          redo,
        )
        let extra_meta_rows = edited_rows_in_areas(next_edits, all_areas)
        let (raw_cells, raw_row_styles, raw_hidden) = self.read_sparse_areas(
          target_idx,
          all_areas,
          max_cells=4096,
          apply_overlay=false,
          extra_meta_rows~,
          cache_tag=if redo { 3 } else { 2 },
        )
        let active_cells = overlay_sparse_maps(
          next_edits, next_caches, target_range, raw_cells,
        )
        guard active_cells.length() <= 4096 else {
          @failure.reject(
            "limit-exceeded", "Query exceeds 4096 cells; request a smaller rectangle",
          )
        }
        let prior_opt = if target_sel.prior_areas.is_empty() {
          None
        } else {
          let prior_cells : Map[(Int32, Int32), Cell] = Map([])
          for area in target_sel.prior_areas {
            let sub = overlay_sparse_maps(
              next_edits, next_caches, area, raw_cells,
            )
            for k, v in sub {
              prior_cells[k] = v
            }
          }
          let allowed : Set[(Int32, Int32)]? = bounded_area_cells(
            all_areas,
            CellFragmentCells,
          ).map(addrs => {
            let s : Set[(Int32, Int32)] = Set([])
            for a in addrs {
              s.insert((a.row, a.column))
            }
            s
          })
          let seen : Set[(Int32, Int32)] = Set([])
          for coord, _ in prior_cells {
            if allowed.map(s => s.contains(coord)).unwrap_or(true) &&
              !seen.contains(coord) {
              guard seen.length() < 4096 else {
                @failure.reject(
                  "limit-exceeded", "Statistics selection exceeds 4096 cells",
                )
              }
              seen.insert(coord)
            }
          }
          for coord, _ in active_cells {
            if allowed.map(s => s.contains(coord)).unwrap_or(true) &&
              !seen.contains(coord) {
              guard seen.length() < 4096 else {
                @failure.reject(
                  "limit-exceeded", "Statistics selection exceeds 4096 cells",
                )
              }
              seen.insert(coord)
            }
          }
          Some((prior_cells, raw_hidden))
        }
        self.apply_sparse_history(entry, redo)
        self.finish_history_transition(entry, redo, source, target, target_sel)
        return self.query_with_prefetched(
          prefetched=Some((active_cells, raw_row_styles, raw_hidden)),
          prefetched_prior=prior_opt,
        )
      }
      // Cross-sheet undo/redo: edited sheet is sparse, restored selection sheet is non-sparse.
      let mut preview_target = self.sheets[target_idx]
      let matching_edits = (if redo { entry.edits } else { entry.edits.rev() }).filter(pair => {
          pair.0 == target_sheet
        },
      )
      if !matching_edits.is_empty() {
        let mut doc = preview_target.document
        for (_, edit) in matching_edits {
          doc = doc.apply(edit, forward=redo)
        }
        preview_target = Sheet::read(
          preview_target.id,
          preview_target.name,
          preview_target.state,
          doc,
          self.strings,
          self.styles.length(),
        )
      }
      validate_non_sparse_selection_budget(
        preview_target.cells,
        target_range,
        target_sel.prior_areas,
        all_areas,
      )
      self.apply_sparse_history(entry, redo)
      self.finish_history_transition(entry, redo, source, target, target_sel)
      return self.query_with_prefetched()
    }
    let (next_sheets, next_calc, new_mat) = self.prepare_materialized_sparse_history(
      entry, redo,
    )
    validate_non_sparse_selection_budget(
      next_sheets[target_idx].cells,
      target_range,
      target_sel.prior_areas,
      all_areas,
    )
    if new_mat is Some((recorded, added_bytes)) {
      let new_entry_bytes = entry.bytes.to_int64() + added_bytes
      guard new_entry_bytes <= 4194304L else {
        @failure.reject(
          "limit-exceeded", "Materialized history edit exceeds history payload budget",
        )
      }
      entry.materialized_edits = Some((redo, recorded))
      entry.bytes = new_entry_bytes.to_int()
      self.history_bytes += added_bytes.to_int()
    }
    self.sheets = next_sheets
    self.calculation = Some(next_calc)
    self.finish_history_transition(entry, redo, source, target, target_sel)
    self.trim_history_to_budget(redo)
    return self.query_with_prefetched()
  }
  self.finish_row_blocks()
  let sheets = self.sheets.copy()
  let mut workbook = self.workbook
  let parts = self.parts.copy()
  let media = self.media.copy()
  for name, bytes in entry.added_media {
    if redo {
      guard !media.contains(name) else {
        @failure.reject(
          "invalid-operation", "Created image part already exists",
        )
      }
      media[name] = bytes
    } else {
      guard media.get(name) == Some(bytes) else {
        @failure.reject(
          "invalid-operation", "Created image history has changed",
        )
      }
      media.remove(name)
    }
  }
  let removed_parts = if redo {
    entry.after_removed.copy()
  } else {
    entry.before_removed.copy()
  }
  let deleted_documents : Map[String, @xml.Document] = Map([])
  let mut deleted_sheet : Sheet? = None
  let mut removed : Sheet? = None
  let removed_created_parts : Map[String, @xml.Document] = Map([])
  let documents : Map[String, @xml.Document] = Map([])
  if redo && entry.created is Some(sheet) {
    sheets.push(sheet)
  }
  if redo {
    for name, document in entry.created_parts {
      guard !parts.contains(name) else {
        @failure.reject(
          "invalid-operation", "Created worksheet part already exists",
        )
      }
      parts[name] = document
    }
  }
  if !redo {
    if entry.deleted is Some(sheet) {
      sheets.push(sheet)
    }
    for name, document in entry.removed {
      if entry.deleted.map(sheet => sheet.id) != Some(name) {
        parts[name] = document
      }
      if removed_parts.search(name) is Some(index) {
        ignore(removed_parts.remove(index))
      }
    }
    for name, bytes in entry.removed_media {
      media[name] = bytes
      if removed_parts.search(name) is Some(index) {
        ignore(removed_parts.remove(index))
      }
    }
  }
  for (part, edit) in (if redo { entry.edits } else { entry.edits.rev() }) {
    if part == self.main {
      workbook = workbook.apply(edit, forward=redo)
      continue
    }
    guard sheets.search_by(sheet => sheet.id == part) is Some(index) else {
      let document = parts.get(part).unwrap_or_else(() => self.opc.xml(part))
      parts[part] = document.apply(edit, forward=redo)
      continue
    }
    let sheet = sheets[index]
    let document = documents.get(part).unwrap_or(sheet.document)
    documents[part] = document.apply(edit, forward=redo)
  }
  if !redo && entry.created is Some(created) {
    let sheet = sheets.remove(
      sheets.search_by(sheet => sheet.id == created.id).unwrap(),
    )
    let sheet = {
      ..sheet,
      document: documents.get(sheet.id).unwrap_or(sheet.document),
    }
    guard sheet.document.source() == created.document.source() else {
      @failure.reject(
        "invalid-operation", "Created worksheet history has changed",
      )
    }
    removed = Some(sheet)
  }
  if !redo {
    for name, snapshot in entry.created_parts {
      guard parts.get(name) is Some(current) &&
        current.source() == snapshot.source() else {
        @failure.reject(
          "invalid-operation", "Created worksheet part history has changed",
        )
      }
      removed_created_parts[name] = current
      parts.remove(name)
    }
  }
  if redo && entry.deleted is Some(deleted) {
    let sheet = sheets.remove(
      sheets.search_by(sheet => sheet.id == deleted.id).unwrap(),
    )
    deleted_sheet = Some(sheet)
  }
  if redo {
    for name, _ in entry.removed {
      deleted_documents[name] = if deleted_sheet is Some(sheet) &&
        name == sheet.id {
        sheet.document
      } else {
        parts.get(name).unwrap_or_else(() => self.opc.xml(name))
      }
      parts.remove(name)
      if self.opc.names.contains(name.to_lower()) &&
        !removed_parts.contains(name) {
        removed_parts.push(name)
      }
    }
    for name, _ in entry.removed_media {
      media.remove(name)
      if self.opc.names.contains(name.to_lower()) &&
        !removed_parts.contains(name) {
        removed_parts.push(name)
      }
    }
  }
  let styles = self.styles_from_parts(parts)
  for index, sheet in sheets {
    if documents.get(sheet.id) is Some(document) {
      sheets[index] = Sheet::read(
        sheet.id,
        sheet.name,
        sheet.state,
        document,
        self.strings,
        styles.length(),
      )
    }
  }
  let external_bindings = if redo {
    entry.after_external
  } else {
    entry.before_external
  }
  let restored = { ..self, media, external_bindings, }
  let sheets = restored.ordered_sheets(
    workbook,
    sheets,
    parts,
    removed=removed_parts,
  )
  self.validate(sheets, workbook~, parts~, removed=removed_parts, media~)
  guard sheets.all(sheet => {
    sheet.cells.values().all(cell => cell.style < styles.length())
  }) else {
    @failure.reject("malformed-xlsx", "Cell style is outside restored styles")
  }
  let calculation = if entry.view_only || self.calculation is None {
    self.calculation
  } else {
    Some(
      restored.calculate(
        sheets,
        None,
        [],
        workbook,
        parts~,
        removed=removed_parts,
        restored_volatile=if redo {
          entry.after_volatile
        } else {
          entry.before_volatile
        },
      ),
    )
  }
  // Retain XML identity allocation from later undone edits for their next redo.
  if removed is Some(_) {
    entry.created = removed
  }
  for name, document in removed_created_parts {
    entry.created_parts[name] = document
  }
  if deleted_sheet is Some(_) {
    entry.deleted = deleted_sheet
  }
  for name, document in deleted_documents {
    entry.removed[name] = document
  }
  self.workbook = workbook
  self.parts = parts
  self.media = media
  self.removed = removed_parts
  self.sheets = sheets
  self.styles = styles
  self.calculation = calculation
  self.external_bindings = external_bindings
  if !entry.view_only {
    self.chart_bindings = None
  }
  self.restore_selection(if redo { entry.after } else { entry.before })
  self.drawing_selection = if redo {
    entry.after_picture
  } else {
    entry.before_picture
  }
  self.grid = None
  self.udf.pending = None
  if !entry.view_only {
    self.udf.cell_cache.clear()
  }
  ignore(source.pop())
  target.push(entry)
  self.content_revision = if redo {
    entry.after_content_revision
  } else {
    entry.before_content_revision
  }
  self.revision += 1
  self.query()
}

///|
pub fn Session::save(self : Session) -> Bytes raise @failure.Failure {
  let writer = self.start_stream_save()
  let parts : Array[Bytes] = []
  let mut total = 0L
  for ;; {
    let more = writer.write_next((_, bytes) => {
      total += bytes.length().to_int64()
      guard total <= self.budget.output_bytes && total <= 2147483647L else {
        writer.cancel()
        @failure.reject(
          "limit-exceeded", "Output exceeds in-memory save budget",
        )
      }
      parts.push(bytes.to_owned())
    })
    if !more {
      break
    }
  }
  guard writer.is_validated() else {
    @failure.reject("invalid-operation", "Save was not validated")
  }
  let output = join_raw_bytes(parts, limit=self.budget.output_bytes)
  let checked = @opc.Package::open(output, {
    ..self.budget,
    file_bytes: self.budget.output_bytes,
    retained_bytes: @archive.fit_budget_i32(self.budget.output_bytes),
  })
  checked.close()
  output
}

///|
pub fn Session::start_stream_save(
  self : Session,
) -> @archive.StreamWriter raise @failure.Failure {
  let (replacements, removed, streamed) = self.output_plan_stream()
  self.opc.start_stream(replacements, removed~, streamed~)
}

///|
fn cell_sources(
  tree : Tree,
  data : Int32,
) -> Array[String] raise @failure.Failure {
  let cells : Array[String] = []
  let mut previous_row = 0
  for row in tree.all(data, "row") {
    let row_number = natural(
      row.attribute("r").unwrap_or((previous_row + 1).to_string()),
      WorksheetRows,
    )
    previous_row = row_number
    let mut previous_column = 0
    for cell in tree.all(row.id, "c") {
      let address = cell
        .attribute("r")
        .map(Address::parse)
        .unwrap_or({ row: row_number, column: previous_column + 1, })
      previous_column = address.column
      let content = tree.children
        .get(cell.id)
        .unwrap_or([])
        .filter(child => {
          child.uri == spreadsheet_uri && ["v", "f", "is"].contains(child.name)
        })
      if !content.is_empty() {
        cells.push(
          address.name() +
          "\n" +
          cell.attribute("t").unwrap_or("n") +
          "\n" +
          content
          .map(node => tree.document.source()[node.start:node.end].to_owned())
          .join(""),
        )
      }
    }
  }
  cells
}
