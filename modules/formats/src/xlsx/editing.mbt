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
      tree.nodes[self.data].qualified[:tree.nodes[self.data].qualified.length() -
      9].to_owned() +
      "c"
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
fn Sheet::prepare(
  self : Sheet,
  updates : Map[String, CellContent],
  styles~ : Map[String, Int32] = Map([]),
  preserve_values~ : Bool = false,
  fragments~ : Map[String, String] = Map([]),
) -> (@xml.Document, @xml.Edit) raise @failure.Failure {
  guard !self.is_chart() else {
    @failure.reject("protected-content", "Chart sheets have no cells")
  }
  let tree = self
    .cell_edit_tree(self.document, updates)
    .map(scope => scope.0)
    .unwrap_or_else(() => Tree::new(self.document))
  fn markup(
    address : Address,
    value : CellContent,
  ) -> String raise @failure.Failure {
    let name = address.name()
    fragments
    .get(name)
    .unwrap_or_else(() => {
      self.cell_xml(tree, address, value, style=styles.get(name))
    })
  }
  let changes : Array[@xml.SourceChange] = []
  let pending : Map[Int32, Array[(Address, CellContent)]] = Map([])
  for name, value in updates {
    let address = Address::parse(name)
    if self.cells.get(name) is Some(cell) {
      let node = tree.nodes[cell.node]
      if preserve_values && styles.get(name) is Some(style) {
        changes.append(metadata_changes(node, [("s", style.to_string())]))
        continue
      }
      let row = tree.nodes[node.parent]
      changes.push({
        node: row.id,
        offset: node.start - row.start,
        length: node.end - node.start,
        xml: markup(address, value),
      })
    } else if value.value != Blank ||
      value.formula is Some(_) ||
      styles.contains(name) {
      if pending.get(address.row) is Some(items) {
        items.push((address, value))
      } else {
        pending[address.row] = [(address, value)]
      }
    }
  }
  // Combine insertions at the same source offset into one XML patch.
  let insertions : Map[(Int32, Int32), String] = Map([])
  let row_numbers = pending.keys().collect()
  row_numbers.sort()
  for row_number in row_numbers {
    let items = pending[row_number]
    items.sort_by((a, b) => a.0.column.compare(b.0.column))
    if self.rows.get(row_number) is Some(row_id) {
      let row = tree.nodes[row_id]
      for (address, value) in items {
        let next = self.cell_columns
          .get(row_number)
          .unwrap_or([])
          .iter()
          .find_first(column => column > address.column)
          .map(column => {
            tree.nodes[self.cells.at_address({ row: row_number, column, }).node]
          })
        let offset = next
          .map(node => node.start - row.start)
          .unwrap_or(
            if row.empty {
              row.opening_end - row.start - 2
            } else {
              row.closing_start - row.start
            },
          )
        let key = (row_id, offset)
        insertions[key] = insertions.get(key).unwrap_or("") +
          markup(address, value)
      }
    } else {
      let data = tree.nodes[self.data]
      let prefix = data.qualified[:data.qualified.length() - 9].to_owned()
      let content = items.map(item => markup(item.0, item.1)).join("")
      let row = "<\{prefix}row r=\"\{row_number}\">\{content}</\{prefix}row>"
      let next = tree
        .all(self.data, "row")
        .iter()
        .find_first(node => {
          natural(node.attribute("r").unwrap_or("0"), WorksheetRows) >
          row_number
        })
      let offset = next
        .map(node => node.start - data.start)
        .unwrap_or(
          if data.empty {
            data.opening_end - data.start - 2
          } else {
            data.closing_start - data.start
          },
        )
      let key = (self.data, offset)
      insertions[key] = insertions.get(key).unwrap_or("") + row
    }
  }
  for (id, offset), content in insertions {
    let node = tree.nodes[id]
    if node.empty {
      changes.push(insertion(node, content))
    } else {
      changes.push({ node: id, offset, length: 0, xml: content, })
    }
  }
  self.document.edit_source(
    changes,
    defer_source=styles.is_empty() &&
      !preserve_values &&
      pending.is_empty() &&
      fragments.is_empty() &&
      !changes.is_empty(),
  )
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
) -> Json raise @failure.Failure {
  self.with_command_date(revision, date, () => {
    self.replace_current(sheet, range, values, literal, accept_warnings)
  })
}

///|
fn Session::replace_current(
  self : Session,
  sheet : String,
  range : String,
  values : Array[Array[String]],
  literal : Bool,
  accept_warnings : Bool,
) -> Json raise @failure.Failure {
  guard self.revision < 2147483647 else {
    @failure.reject("limit-exceeded", "Workbook revision exhausted")
  }
  guard self.read_only.is_empty() else {
    @failure.reject("protected-content", self.read_only)
  }
  let index = self.sheet_index(sheet)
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
  self.check_revision(revision)
  let source = if redo { self.redo } else { self.history }
  let target = if redo { self.history } else { self.redo }
  guard source.last() is Some(entry) else { return self.query() }
  guard self.revision < 2147483647 else {
    @failure.reject("limit-exceeded", "Workbook revision exhausted")
  }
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
  let removed_parts = self.removed.copy()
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
      if self.opc.names.contains(name.to_lower()) {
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
  self.check()
  let replacements = self.replacements(self.sheets, self.workbook, self.parts)
  let mut modified = !self.removed.is_empty()
  let mut shared_count = 0
  for sheet in self.sheets {
    if !self.opc.names.contains(sheet.id.to_lower()) {
      modified = modified || !sheet.cells.is_empty()
    } else if !sheet.is_chart() && !sheet.document.is_original() {
      let original = Tree::new(self.opc.xml(sheet.id))
      let data = original
        .one(original.root("worksheet").id, "sheetData")
        .unwrap()
      if cell_sources(original, data.id) !=
        cell_sources(Tree::new(sheet.document), sheet.data) {
        modified = true
      }
    }
    for cell in sheet.cells.values() {
      if cell.shared is Some(_) {
        shared_count += 1
      }
    }
  }
  if modified && self.strings_part is Some(part) {
    let document = self.opc.xml(part)
    let root = document.nodes()[0]
    replacements[part] = metadata_attributes(document, root, [
      ("count", shared_count.to_string()),
      ("uniqueCount", self.strings.length().to_string()),
    ]).bytes()
  }
  let removed = [
    ..self.removed,
    ..if modified {
      self.save_metadata(replacements)
    } else {
      []
    },
  ]
  if modified {
    self.save_dynamic_metadata(replacements)
  }
  let output = self.opc.save(replacements, removed~)
  let checked = @opc.Package::open(output, self.budget)
  checked.close()
  output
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
