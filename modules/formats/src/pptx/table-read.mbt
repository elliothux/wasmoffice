///|
priv struct DrawingTable {
  rtl : Bool
  grid_mismatch : Bool
  widths : Array[Double]
  rows : Array[DrawingRow]
  owners : Array[Array[(Int32, Int32)]]
  style : TableStyleSettings
  styles : TableStyleBook
  fill : String
  alpha : Double
}

///|
priv struct DrawingRow {
  source : Ref
  height : Double
  cells : Array[DrawingCell]
}

///|
priv struct DrawingCell {
  row_span : Int32
  column_span : Int32
  h_merge : Bool
  v_merge : Bool
  source : Ref
  paragraphs : Array[TextParagraph]
  body : Body
  fill : String
  alpha : Double
  fill_source : (Ref, Ref?)?
  borders : Array[(String, Double, LineDash, Double)]
  border_priorities : Array[Int32]
  border_sources : Array[(Ref, Ref?)?]
}

///|
fn table_profile(
  condition : Bool,
  message : String,
) -> Unit raise @failure.Failure {
  guard condition else { @failure.reject("unsupported-table", message) }
}

///|
fn Ref::table_identity_extension(
  self : Ref,
  list : @xml.Node,
) -> Bool raise @failure.Failure {
  let (name, uri) = match self.node.name {
    "tr" => ("rowId", "{0D108BD9-81ED-4DB2-BD59-A6C34878D82A}")
    "gridCol" => ("colId", "{9D8B030D-6E8A-4147-A177-3AD203B41FA5}")
    _ => return false
  }
  guard list.uri == drawing_uri &&
    list.name == "extLst" &&
    list.attributes.is_empty() &&
    self.tree.children.get(list.id).unwrap_or([]) is [extension] &&
    extension.uri == drawing_uri &&
    extension.name == "ext" &&
    extension.attributes is [{ uri: "", name: "uri", value: uri_value, .. }] &&
    uri_value == uri &&
    self.tree.children.get(extension.id).unwrap_or([]) is [identity] &&
    identity.uri == "http://schemas.microsoft.com/office/drawing/2014/main" &&
    identity.name == name &&
    identity.attributes is [{ uri: "", name: "val", value, .. }] &&
    self.tree.children.get(identity.id).unwrap_or([]).is_empty() else {
    return false
  }
  // Row/column identities are nonvisual; source edits retain their original XML.
  ignore(source_identity(value))
  true
}

///|
fn Ref::table_children(
  self : Ref,
  allowed : Array[String],
) -> Unit raise @failure.Failure {
  table_profile(
    self.tree.children
    .get(self.node.id)
    .unwrap_or([])
    .all(node => {
      (node.uri == drawing_uri && allowed.contains(node.name)) ||
      self.table_identity_extension(node)
    }),
    "Unsupported table content: " + self.node.name,
  )
}

///|
fn read_drawing_table(
  opc : @opc.Package,
  cache : SourceCache,
  source : Ref,
  theme : Theme,
  master : Tree,
  defaults : Ref?,
  geometry : Geometry,
  page_number : String,
  date_time : DateTime?,
  parts : Map[String, @xml.Document],
  media : Map[String, Bytes],
  approximate_effect : (String) -> Unit,
) -> DrawingTable? raise @failure.Failure {
  table_profile(
    source
    .child("xfrm", uri=presentation_uri)
    .map(item => {
      item.node.attributes.all(a => {
        a.uri.is_empty() && ["rot", "flipH", "flipV"].contains(a.name)
      })
    })
    .unwrap_or(false),
    "Unsupported table frame transform",
  )
  let parent = source.parent_matrix()
  let sx = (parent.a * parent.a + parent.b * parent.b).sqrt()
  let sy = (parent.c * parent.c + parent.d * parent.d).sqrt()
  let data = source.child("graphic").unwrap().child("graphicData").unwrap()
  table_profile(
    data.node.attribute("uri") ==
    Some("http://schemas.openxmlformats.org/drawingml/2006/table"),
    "Unknown table graphic data",
  )
  data.table_children(["tbl"])
  let table = data.child("tbl").unwrap()
  table.table_children(["tblPr", "tblGrid", "tr"])
  if table.child("tblPr") is Some(properties) {
    properties.table_children(["noFill", "solidFill", "tableStyleId", "extLst"])
    table_profile(
      properties.node.attributes.all(a => {
        a.uri.is_empty() &&
        [
          "firstRow", "lastRow", "firstCol", "lastCol", "bandRow", "bandCol", "rtl",
        ].contains(a.name) &&
        ["0", "false", "1", "true"].contains(a.value)
      }),
      "Unknown table style flags",
    )
  }
  let book = theme.tables.unwrap()
  let rtl = table.child("tblPr").map(p => flag(p.node, "rtl")).unwrap_or(false)
  let settings = table_style_settings(table.child("tblPr"))
  let style_parts = table_style_parts(
    book,
    settings.id,
    report=approximate_effect,
  )
  let (background, background_alpha) = fill_rgba(
    theme,
    table.child("tblPr").map(p => [p]).unwrap_or([]),
  )
  let grid = table
    .child("tblGrid")
    .unwrap_or_error(
      @failure.Failure(
        code="malformed-pptx",
        part=source.tree.part,
        offset=-1,
        message="Missing table grid",
      ),
    )
  grid.table_children(["gridCol"])
  for node in grid.tree.all(grid.node.id, "gridCol") {
    let column : Ref = { tree: grid.tree, node, }
    column.table_children([])
  }
  let widths = grid.tree
    .all(grid.node.id, "gridCol")
    .map(node => number(node.attribute("w").unwrap_or(""), 1, 182880000) / 12700)
  let row_nodes = table.tree.all(table.node.id, "tr")
  guard !widths.is_empty() &&
    widths.length() <= TableColumnCount &&
    !row_nodes.is_empty() &&
    row_nodes.length() <= TableRowCount &&
    widths.length().to_int64() * row_nodes.length().to_int64() <=
    TableCellCount.to_int64() else {
    @failure.reject("limit-exceeded", "Table dimensions exceed budget")
  }
  let rows : Array[DrawingRow] = []
  let mut units = -1
  for row_index, node in row_nodes {
    let row : Ref = { tree: source.tree, node, }
    row.table_children(["tc"])
    table_profile(
      node.attributes.all(a => a.uri.is_empty() && a.name == "h"),
      "Unknown table row attributes",
    )
    let height = number(node.attribute("h").unwrap_or(""), 1, 182880000) / 12700
    let nodes = row.tree.all(row.node.id, "tc")
    table_profile(
      nodes.length() == widths.length(),
      "Table rows require complete cell grids",
    )
    let cells : Array[DrawingCell] = []
    for column, node in nodes {
      let cell : Ref = { tree: source.tree, node, }
      table_profile(
        node.attributes.all(a => {
          a.uri.is_empty() &&
          (
            ["gridSpan", "rowSpan"].contains(a.name) ||
            (
              ["hMerge", "vMerge"].contains(a.name) &&
              ["0", "false", "1", "true"].contains(a.value)
            )
          )
        }),
        "Unknown table cell attributes",
      )
      let row_span = number(
        node.attribute("rowSpan").unwrap_or("1"),
        1,
        TableRowCount.to_double(),
      ).to_int()
      let column_span = number(
        node.attribute("gridSpan").unwrap_or("1"),
        1,
        TableColumnCount.to_double(),
      ).to_int()
      let h_merge = flag(node, "hMerge")
      let v_merge = flag(node, "vMerge")
      table_profile(
        column + column_span <= widths.length(),
        "Table span exceeds its grid",
      )
      cell.table_children(["txBody", "tcPr"])
      let has_body = cell.child("txBody") is Some(_)
      if !has_body {
        approximate_effect("Table cells without text bodies are read-only")
      }
      let layers = table_style_layers(
        settings,
        style_parts,
        row_index,
        column,
        row_nodes.length() - 1,
        widths.length() - 1,
      )
      let (paragraphs, body, reason) = read_text(
        opc,
        cache,
        theme,
        [cell],
        master,
        defaults,
        page_number,
        date_time,
        parts,
        media,
        approximate_effect~,
        run_styles=layers.filter_map(layer => layer.text),
      )
      table_profile(
        (reason.is_empty() || reason == math_text_reason) &&
        (!has_body || !paragraphs.is_empty()) &&
        body.fit == "none",
        if reason.is_empty() {
          "Empty table cell text body"
        } else {
          reason
        },
      )
      if !h_merge && !v_merge {
        units += paragraphs.fold(init=0, (sum, p) => {
          sum +
          p.runs.fold(init=1, (sum, run) => {
            sum +
            run.math
            .map(formula => formula.expression.linear_text().length())
            .unwrap_or(run.text.length())
          })
        })
      }
      guard units <= 32767 else {
        @failure.reject("limit-exceeded", "Table text exceeds budget")
      }
      let properties = cell.child("tcPr")
      if properties is Some(properties) {
        properties.table_children([
          "noFill", "solidFill", "lnL", "lnT", "lnR", "lnB",
        ])
        table_profile(
          properties.node.attributes.all(a => {
            a.uri.is_empty() &&
            (match a.name {
              "marL" | "marT" | "marR" | "marB" | "anchor" | "vert" => true
              "anchorCtr" => ["0", "false"].contains(a.value)
              "horzOverflow" => ["clip", "overflow"].contains(a.value)
              _ => false
            })
          }),
          "Unknown table cell properties",
        )
      }
      let attribute = (name : String) => {
        properties.bind(p => p.node.attribute(name))
      }
      if attribute("horzOverflow") == Some("overflow") {
        approximate_effect("Table text overflow is clipped to the cell")
      }
      let body = {
        ..body,
        left: attribute("marL")
        .map(v => number(v, 0, 182880000) / 12700)
        .unwrap_or(body.left),
        top: attribute("marT")
        .map(v => number(v, 0, 182880000) / 12700)
        .unwrap_or(body.top),
        right: attribute("marR")
        .map(v => number(v, 0, 182880000) / 12700)
        .unwrap_or(body.right),
        bottom: attribute("marB")
        .map(v => number(v, 0, 182880000) / 12700)
        .unwrap_or(body.bottom),
        anchor: attribute("anchor").unwrap_or(body.anchor),
        direction: attribute("vert").unwrap_or("horz"),
        fit: "none",
      }
      table_profile(
        ["t", "ctr", "b"].contains(body.anchor),
        "Unsupported table cell anchor",
      )
      table_profile(
        ["horz", "vert", "vert270"].contains(body.direction),
        "Unsupported table cell text direction",
      )
      table_profile(
        h_merge ||
        v_merge ||
        !has_body ||
        body.left + body.right <
        widths[column:column + column_span].fold(init=0.0, (sum, width) => {
          sum + width
        }) *
        sx,
        "Table cell margins leave no text width",
      )
      let direct_fill = properties.filter(p => {
        p.child("noFill") is Some(_) || p.child("solidFill") is Some(_)
      })
      let (fill, alpha, fill_source) = if direct_fill is Some(p) {
        let (color, alpha) = fill_rgba(theme, [p])
        (color, alpha, solid_fill_source([p]).map(source => (source, None)))
      } else {
        table_style_fill(theme, layers).unwrap_or(("", 1, None))
      }
      let (borders, border_priorities, border_sources) = table_style_borders(
        theme,
        layers,
        settings.id.is_empty(),
        row_index,
        column,
        row_nodes.length(),
        widths.length(),
        row_span,
        column_span,
        rtl,
      )
      for side, name in ["lnL", "lnT", "lnR", "lnB"] {
        guard properties.bind(p => p.child(name)) is Some(edge) else {
          continue
        }
        edge.table_pen()
        let dash = dash_override(edge)
        if edge.node.attributes.is_empty() &&
          paint_fill(edge) is None &&
          dash is None {
          continue
        }
        let inherited = borders[side]
        let (color, opacity) = if paint_fill(edge) is Some(_) {
          fill_rgba(theme, [edge])
        } else {
          (inherited.0, inherited.3)
        }
        if paint_fill(edge) is Some(_) {
          border_sources[side] = solid_fill_source([edge]).map(fill => {
            (fill, None)
          })
        }
        borders[side] = (
          color,
          edge.node
          .attribute("w")
          .map(value => number(value, 0, 20116800) / 12700)
          .unwrap_or(if inherited.1 > 0 { inherited.1 } else { 1.0 }),
          if dash is Some((_, dash)) {
            dash
          } else {
            inherited.2
          },
          opacity,
        )
        border_priorities[side] = 100
      }
      cells.push({
        source: cell,
        paragraphs,
        body,
        fill,
        alpha,
        fill_source,
        borders,
        border_priorities,
        border_sources,
        row_span,
        column_span,
        h_merge,
        v_merge,
      })
    }
    rows.push({ source: row, height, cells, })
  }
  let grid_width = widths.fold(init=0.0, (sum, width) => sum + width)
  let grid_height = rows.fold(init=0.0, (sum, row) => sum + row.height)
  let width = grid_width * sx
  let height = grid_height * sy
  table_profile(
    [grid_width, grid_height, width, height].all(value => {
      (value * 12700).round() <= 182880000
    }),
    "Table grid exceeds drawing bounds",
  )
  let grid_mismatch = (width - geometry.width).abs() >= 0.01 ||
    (height - geometry.height).abs() >= 0.01
  if grid_mismatch {
    approximate_effect(
      "Native table grid determines bounds when the source frame differs",
    )
  }
  let table : DrawingTable = {
    rtl,
    grid_mismatch,
    widths,
    rows,
    owners: table_owners(rows, widths.length()),
    style: settings,
    styles: book,
    fill: background,
    alpha: background_alpha,
  }
  let table = if sx == 1 && sy == 1 {
    table
  } else {
    table.resized(width, height) catch {
      @failure.Failure(code="invalid-transform", message~, ..) =>
        @failure.reject("unsupported-table", message)
      error => raise error
    }
  }
  for r, row in table.rows {
    for cell in row.cells {
      table_profile(
        !cell.owner() ||
        cell.body.direction == "horz" ||
        cell.body.top + cell.body.bottom < table.height(r, cell),
        "Cell margins leave no vertical text width",
      )
    }
  }
  Some(table)
}
