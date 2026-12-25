///|
fn Session::from_package(
  opc : @opc.Package,
  budget : @archive.Budget,
  date~ : String? = None,
  random_seed~ : Bytes? = None,
  lazy_sheets~ : Bool = false,
) -> Session raise @failure.Failure {
  errdefer opc.close()
  let random = formula_random(random_seed)
  guard !opc.signed else {
    @failure.reject("unsupported-xlsx", "Signed workbooks are unsupported")
  }
  let relationships = opc.relationships()
  let mains = relationships
    .iter()
    .filter(rel => {
      rel.owner == "" &&
      (
        rel.kind == relationship_uri + "officeDocument" ||
        rel.kind == strict_relationship_uri + "officeDocument"
      )
    })
    .collect()
  guard mains is [main] && !main.external else {
    @failure.reject(
      "malformed-xlsx", "Expected one internal workbook relationship",
    )
  }
  let strict = main.kind == strict_relationship_uri + "officeDocument"
  let relationship = if strict {
    strict_relationship_uri
  } else {
    relationship_uri
  }
  let spreadsheet = if strict {
    strict_spreadsheet_uri
  } else {
    spreadsheet_uri
  }
  let other_relationship = if strict {
    relationship_uri
  } else {
    "http://purl.oclc.org/ooxml/"
  }
  guard !relationships
    .iter()
    .any(rel => rel.kind.has_prefix(other_relationship)) else {
    @failure.reject(
      "unsupported-xlsx", "Mixed SpreadsheetML relationship dialects",
    )
  }
  let main = main.target
  guard opc.content_type(main) ==
    Some(
      "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml",
    ) else {
    @failure.reject(
      "unsupported-xlsx",
      "Expected XLSX workbook content type",
      part=main,
    )
  }
  let workbook = opc.xml(main)
  let dynamic_metadata = read_dynamic_metadata(
    opc, relationships, main, relationship,
  )
  let tree = Tree::new(workbook)
  let root = tree.root("workbook")
  guard root.uri == spreadsheet else {
    @failure.reject(
      "malformed-xlsx",
      "Workbook namespace and relationship disagree",
      part=main,
    )
  }
  let relations : Map[String, @opc.Relationship] = Map([])
  let strings : Array[(String, Bool)] = []
  let mut strings_part : String? = None
  let mut has_styles = false
  let mut font_count = 0
  let theme = read_theme(opc, main, relationship)
  let mut cell_styles = [default_style()]
  let mut base_font = (default_style().font, default_style().size)
  for rel in relationships {
    if rel.owner != main {
      continue
    }
    relations[rel.id] = rel
    if rel.kind == relationship + "sharedStrings" {
      guard !rel.external && strings_part is None else {
        @failure.reject("malformed-xlsx", "Invalid shared strings relationship")
      }
      strings_part = Some(rel.target)
      let shared = Tree::new(opc.xml(rel.target))
      let root = shared.root("sst")
      guard root.uri == spreadsheet else {
        @failure.reject(
          "malformed-xlsx",
          "Shared strings namespace and relationship disagree",
          part=rel.target,
        )
      }
      let mut units = 0
      for item in shared.all(root.id, "si") {
        let value = shared.text(item.id)
        units += value.0.length()
        guard strings.length() < 100000 && units <= 4194304 else {
          @failure.reject("limit-exceeded", "Shared strings exceed budget")
        }
        strings.push(value)
      }
    }
    if rel.kind == relationship + "styles" {
      guard !rel.external && !has_styles else {
        @failure.reject("malformed-xlsx", "Invalid styles relationship")
      }
      has_styles = true
      let styles = Tree::new(opc.xml(rel.target))
      let style_root = styles.root("styleSheet")
      guard style_root.uri == spreadsheet else {
        @failure.reject(
          "malformed-xlsx",
          "Styles namespace and relationship disagree",
          part=rel.target,
        )
      }
      cell_styles = read_styles(styles, theme)
      base_font = normal_font(styles)
      font_count = styles
        .one(style_root.id, "fonts")
        .map(node => styles.all(node.id, "font").length())
        .unwrap_or(0)
    }
  }
  let container = tree
    .one(root.id, "sheets")
    .unwrap_or_error(
      @failure.Failure(
        code="malformed-xlsx",
        part=main,
        offset=-1,
        message="Missing sheets",
      ),
    )
  let sheets : Array[Sheet] = []
  let legacy_drawings : Array[Result[@xml.Node?, @failure.Failure]] = []
  let ids : Map[String, Bool] = Map([])
  let names : Map[String, Bool] = Map([])
  let paths : Map[String, Bool] = Map([])
  let diagnostics : Array[String] = []
  let mut cell_count = 0
  let read_only = if strict { "Strict XLSX is read-only" } else { "" }
  let sheet_nodes = tree.all(container.id, "sheet")
  let active_tab = tree
    .one(root.id, "bookViews")
    .bind(node => tree.all(node.id, "workbookView").get(0))
    .map(node => {
      natural(
        node.attribute("activeTab").unwrap_or("0"),
        sheet_nodes.length() - 1,
      )
    })
    .unwrap_or(0)
  let mut chosen = active_tab.min(sheet_nodes.length() - 1).max(0)
  if !sheet_nodes.is_empty() {
    let mut found = false
    for index in chosen..<sheet_nodes.length() {
      let state = sheet_nodes[index].attribute("state").unwrap_or("visible")
      if state == "visible" {
        chosen = index
        found = true
        break
      }
    }
    if !found {
      for index in 0..<chosen {
        let index = chosen - index - 1
        let state = sheet_nodes[index].attribute("state").unwrap_or("visible")
        if state == "visible" {
          chosen = index
          break
        }
      }
    }
  }
  for _index, node in sheet_nodes {
    let name = node.attribute("name").unwrap_or("")
    let id = node.attribute("sheetId").unwrap_or("")
    let relation = node
      .attribute("id", uri=relationship[:relationship.length() - 1].to_owned())
      .unwrap_or("")
    guard !name.is_empty() &&
      name.length() <= 31 &&
      !names.contains(name.to_lower()) &&
      !ids.contains(id) &&
      natural(id, 2147483647) > 0 &&
      relations.get(relation) is Some(rel) &&
      !rel.external &&
      ["worksheet", "chartsheet"].any(kind => rel.kind == relationship + kind) &&
      !paths.contains(rel.target) else {
      @failure.reject(
        "malformed-xlsx",
        "Invalid worksheet identity or relationship",
        part=main,
      )
    }
    let state = node.attribute("state").unwrap_or("visible")
    guard ["visible", "hidden", "veryHidden"].contains(state) else {
      @failure.reject("malformed-xlsx", "Invalid worksheet visibility")
    }
    guard sheets.length() < WorksheetCount else {
      @failure.reject("limit-exceeded", "Worksheet count exceeds budget")
    }
    let kind = if rel.kind == relationship + "chartsheet" {
      "chartsheet"
    } else {
      "worksheet"
    }
    if lazy_sheets && kind == "worksheet" {
      guard opc.content_type(rel.target) ==
        Some(
          "application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml",
        ) else {
        @failure.reject(
          "malformed-xlsx",
          "Sheet relationship, content type and root disagree",
          part=rel.target,
        )
      }
      sheets.push(
        placeholder_sheet(
          rel.target,
          name,
          state,
          strings,
          cell_styles.length(),
          budget.xml_depth,
          budget.entry_bytes,
        ),
      )
      legacy_drawings.push(Ok(None))
      ids[id] = true
      names[name.to_lower()] = true
      paths[rel.target] = true
      continue
    }
    let document = opc.xml(rel.target)
    let source = Tree::new(document)
    let sheet_root = source.sheet_root()
    guard opc.content_type(rel.target) ==
      Some(
        "application/vnd.openxmlformats-officedocument.spreadsheetml." +
        kind +
        "+xml",
      ) &&
      sheet_root.name == kind &&
      sheet_root.uri == spreadsheet else {
      @failure.reject(
        "malformed-xlsx",
        "Sheet relationship, content type and root disagree",
        part=rel.target,
      )
    }
    let sheet = Sheet::read(
      rel.target,
      name,
      state,
      document,
      strings,
      cell_styles.length(),
      tree=source,
      dynamic_indices=Some(dynamic_metadata.indices),
    )
    cell_count += sheet.cells.length()
    guard cell_count <= 100000 else {
      @failure.reject("limit-exceeded", "Workbook cell count exceeds budget")
    }
    for child in source.children.get(sheet_root.id).unwrap_or([]) {
      if !sheet.is_chart() &&
        (
          phonetic_defaults(source, child, font_count) ||
          neutral_mac_page_layout(source, child)
        ) {
        continue
      }
      if sheet.sparklines.reason.is_empty() &&
        sparkline_extension(source, child) {
        continue
      }
      if ![
          "sheetPr", "dimension", "sheetViews", "sheetFormatPr", "cols", "sheetData",
          "mergeCells", "sheetProtection", "pageMargins", "pageSetup", "printOptions",
          "headerFooter", "autoFilter", "sortState", "dataValidations", "conditionalFormatting",
          "hyperlinks", "legacyDrawing",
        ].contains(child.name) ||
        child.uri != spreadsheet {
        diagnostics.push("unrendered:" + sheet.id + ":" + child.qualified)
      }
    }
    // Preserve worksheet validation before checking legacy note metadata.
    legacy_drawings.push(
      if sheet.is_chart() {
        Ok(None)
      } else {
        Ok(source.one(sheet_root.id, "legacyDrawing")) catch {
          error => Err(error)
        }
      },
    )
    sheets.push(sheet)
    ids[id] = true
    names[name.to_lower()] = true
    paths[rel.target] = true
  }
  guard !sheets.is_empty() && sheets.any(sheet => sheet.state == "visible") else {
    @failure.reject("malformed-xlsx", "Workbook has no visible worksheet")
  }
  for sheet in sheets {
    let reason = sparkline_reason(sheet, sheets)
    if sheet.sparklines.reason.is_empty() && !reason.is_empty() {
      diagnostics.push("unrendered:" + sheet.id + ":" + reason)
    }
  }
  let active = tree
    .one(root.id, "bookViews")
    .bind(node => tree.all(node.id, "workbookView").get(0))
    .map(node => {
      natural(node.attribute("activeTab").unwrap_or("0"), sheets.length() - 1)
    })
    .unwrap_or(0)
  let active = sheets[visible_sheet(sheets, active)].id
  let clock = date.map(workbook_clock)
  let session : Session = {
    opc,
    main,
    workbook,
    parts: Map([]),
    media: Map([]),
    removed: [],
    next_sheet: 1,
    budget,
    strings,
    strings_part,
    original_font_count: font_count,
    styles: cell_styles,
    theme,
    normal_font: base_font.0,
    normal_size: base_font.1,
    font_context: None,
    calendar_date: clock.map(value => value.0),
    calendar_time: clock.map(value => value.1).unwrap_or(0),
    date1904: tree
    .one(root.id, "workbookPr")
    .map(node => flag(node, "date1904"))
    .unwrap_or(false),
    sheets,
    selection: (active, { top: 1, left: 1, bottom: 1, right: 1, }),
    prior_areas: [],
    prior_endpoints: [],
    anchor: { row: 1, column: 1, },
    focus: { row: 1, column: 1, },
    grid: None,
    drawing_selection: None,
    slicer_scrolls: Map([]),
    grid_id: 0,
    revision: 0,
    content_revision: 0,
    read_cache: None,
    measured_rows: Map([]),
    history: [],
    redo: [],
    history_bytes: 0,
    capture_batch_history: false,
    read_only,
    closed: false,
    diagnostics,
    calculation: None,
    chart_bindings: None,
    external_links: read_external_links(
      tree,
      opc,
      relationships,
      main,
      relationship[:relationship.length() - 1].to_owned(),
    ),
    external_bindings: Map([]),
    dynamic_metadata,
    materialized_sparse_sheets: Set([]),
    random,
    row_blocks: None,
    materialize: None,
    xml_load: None,
    save_compare_cache: (-1, Map([])),
    protection_cache: Map([]),
    protection_scans: Map([]),
    udf: UdfState::new(udf_session_id(main, sheets)),
  }
  if lazy_sheets &&
    !session.sheets.is_empty() &&
    !session.sheets[chosen].is_chart() {
    session.open_row_blocks(session.sheets[chosen].id)
  }
  session.validate(session.sheets)
  for index, sheet in session.sheets {
    let legacy = match legacy_drawings[index] {
      Ok(node) => node
      Err(error) => raise error
    }
    if legacy is Some(legacy) {
      ignore(session.read_sheet_notes(sheet, allow_threads=true)) catch {
        @failure.Failure(..) =>
          session.diagnostics.push(
            "unrendered:" + sheet.id + ":" + legacy.qualified,
          )
      }
    }
  }
  session.calculate_loaded()
  session
}
