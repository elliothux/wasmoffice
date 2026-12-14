///|
#derive(Eq, ToJson(fields(first_row(rename="firstRow"), last_row(rename="lastRow"), first_column(rename="firstColumn"), last_column(rename="lastColumn"), band_rows(rename="bandRows"), band_columns(rename="bandColumns"))), @json.FromJson(fields(first_row(rename="firstRow"), last_row(rename="lastRow"), first_column(rename="firstColumn"), last_column(rename="lastColumn"), band_rows(rename="bandRows"), band_columns(rename="bandColumns"))))
pub(all) struct TableStyleSettings {
  id : String
  first_row : Bool
  last_row : Bool
  first_column : Bool
  last_column : Bool
  band_rows : Bool
  band_columns : Bool
}

///|
pub extend TableStyleSettings with Eq::{equal, not_equal}

///|
pub extend TableStyleSettings with ToJson::{to_json}

///|
pub extend TableStyleSettings with @json.FromJson::{from_json}

///|
priv struct TableStyleBook {
  part : String?
  styles : Map[String, Ref]
  reason : String
}

///|
priv struct TableStylePart {
  source : Ref
  text : Ref?
}

///|
let table_style_regions : Array[String] = [
  "wholeTbl", "band1H", "band2H", "band1V", "band2V", "lastCol", "firstCol", "lastRow",
  "firstRow", "seCell", "swCell", "neCell", "nwCell",
]

///|
fn table_style_target(
  document : @xml.Document,
  owner : String,
) -> String? raise @failure.Failure {
  let root = document.nodes()[0].id
  let links = document
    .nodes()
    .filter(node => {
      node.parent == root &&
      node.name == "Relationship" &&
      node.uri == "http://schemas.openxmlformats.org/package/2006/relationships" &&
      node.attribute("Type") == Some(relationship_uri + "/tableStyles")
    })
  table_profile(links.length() <= 1, "Multiple table style resources")
  links
  .get(0)
  .map(link => {
    table_profile(
      link.attribute("TargetMode") != Some("External"),
      "External table styles are protected",
    )
    @opc.resolve_target(owner, link.attribute("Target").unwrap_or(""))
  })
}

///|
fn read_table_styles(
  opc : @opc.Package,
  main : Tree,
  cache : SourceCache,
  parts : Map[String, @xml.Document],
) -> TableStyleBook raise @failure.Failure {
  let builtins = cache.table_styles.unwrap_or_else(() => {
    let tree = builtin_table_styles()
    let styles : Map[String, Ref] = Map([])
    for node in tree.all(tree.document.nodes()[0].id, "tblStyle") {
      styles[node.attribute("styleId").unwrap().to_upper()] = { tree, node, }
    }
    cache.table_styles = Some(styles)
    styles
  })
  let path = relationship_part(main.part)
  let target = if parts.get(path) is Some(document) {
    table_style_target(document, main.part)
  } else if cache.table_style_link is Some((part, target)) && part == main.part {
    target
  } else {
    let target = table_style_target(opc.xml(path), main.part)
    cache.table_style_link = Some((main.part, target))
    target
  }
  guard target is Some(resolved) else {
    return { part: None, styles: builtins, reason: "", }
  }
  let target = opc.names
    .get(resolved.to_lower())
    .unwrap_or_else(() => {
      parts
      .keys()
      .find_first(name => name.to_lower() == resolved.to_lower())
      .unwrap_or(resolved)
    })
  let tree = load_tree(opc, cache, target, parts~)
  let root = tree.root("tblStyleLst", uri=drawing_uri)
  table_profile(
    root.attributes.all(a => a.uri.is_empty() && a.name == "def"),
    "Unknown table style catalog attributes",
  )
  let nodes = tree.all(root.id, "tblStyle")
  table_profile(
    nodes.length() <= 256 &&
    tree.children.get(root.id).unwrap_or([]).length() == nodes.length(),
    "Unsupported table style catalog",
  )
  let styles = builtins.copy()
  let seen : Map[String, Bool] = Map([])
  for node in nodes {
    let id = node.attribute("styleId").unwrap_or("").to_upper()
    table_profile(
      !id.is_empty() &&
      id.length() <= 80 &&
      !seen.contains(id) &&
      node.attribute("styleName").unwrap_or("").length() <= 1024,
      "Invalid or duplicate table style identity",
    )
    seen[id] = true
    styles[id] = { tree, node, }
  }
  { part: Some(target), styles, reason: "", }
}

///|
fn table_style_settings(
  properties : Ref?,
) -> TableStyleSettings raise @failure.Failure {
  let id = properties
    .bind(p => p.child("tableStyleId"))
    .map(p => p.node.text.trim().to_owned().to_upper())
    .unwrap_or("")
  let enabled = fn(name : String) raise @failure.Failure {
    properties.map(p => flag(p.node, name)).unwrap_or(false)
  }
  {
    id,
    first_row: enabled("firstRow"),
    last_row: enabled("lastRow"),
    first_column: enabled("firstCol"),
    last_column: enabled("lastCol"),
    band_rows: enabled("bandRow"),
    band_columns: enabled("bandCol"),
  }
}

///|
fn table_style_parts(
  book : TableStyleBook,
  id : String,
  report? : (String) -> Unit,
) -> Map[String, TableStylePart] raise @failure.Failure {
  table_profile(book.reason.is_empty(), book.reason)
  let parts : Map[String, TableStylePart] = Map([])
  if id.is_empty() {
    return parts
  }
  guard book.styles.get(id.to_upper()) is Some(style) else {
    @failure.reject("unsupported-table", "Unknown table style: " + id)
  }
  table_profile(
    style.node.attributes.all(a => {
      a.uri.is_empty() && ["styleId", "styleName"].contains(a.name)
    }),
    "Unknown table style attributes",
  )
  style.table_children(table_style_regions + ["tblBg"])
  if style.child("tblBg") is Some(background) {
    background.table_children([])
    table_profile(
      background.node.attributes.is_empty() &&
      background.node.text.trim().is_empty(),
      "Unsupported table style background",
    )
  }
  for name in table_style_regions {
    if style.child(name) is Some(region) {
      table_profile(
        region.node.attributes.is_empty(),
        "Unknown table region attributes",
      )
      region.table_children(["tcTxStyle", "tcStyle"])
      if region.child("tcStyle") is Some(cell) {
        table_profile(
          cell.node.attributes.is_empty(),
          "Unknown table cell style attributes",
        )
        cell.table_children(["tcBdr", "fill", "fillRef"])
        table_profile(
          !(cell.child("fill") is Some(_) && cell.child("fillRef") is Some(_)),
          "Combined table style fills",
        )
        if name != "wholeTbl" &&
          cell.child("tcBdr") is Some(edges) &&
          (
            edges.child("insideH") is Some(_) ||
            edges.child("insideV") is Some(_)
          ) {
          let reason = "Regional inside table borders are protected"
          guard report is Some(report) else {
            @failure.reject("unsupported-table", reason)
          }
          report(reason)
        }
      }
      let text = table_style_text(region)
      let cell = region.child("tcStyle")
      let paint = cell.bind(cell => cell.child("fill")) is Some(_) ||
        cell.bind(cell => cell.child("fillRef")) is Some(_) ||
        cell
        .bind(cell => cell.child("tcBdr"))
        .map(edges => {
          !edges.tree.children.get(edges.node.id).unwrap_or([]).is_empty()
        })
        .unwrap_or(false)
      if text is Some(_) || paint {
        parts[name] = { source: region, text, }
      }
    }
  }
  parts
}

///|
fn table_style_layers(
  settings : TableStyleSettings,
  parts : Map[String, TableStylePart],
  row : Int32,
  column : Int32,
  last_row : Int32,
  last_column : Int32,
) -> Array[TableStylePart] {
  let names : Array[String] = ["wholeTbl"]
  if settings.band_rows {
    names.push(
      if (row - (if settings.first_row { 1 } else { 0 })) % 2 == 0 {
        "band1H"
      } else {
        "band2H"
      },
    )
  }
  if settings.band_columns {
    names.push(
      if (
          column -
          (if settings.first_column && parts.contains("firstCol") {
            1
          } else {
            0
          })
        ) %
        2 ==
        0 {
        "band1V"
      } else {
        "band2V"
      },
    )
  }
  for
    (enabled, condition, name) in [
      (settings.last_column, column == last_column, "lastCol"),
      (settings.first_column, column == 0, "firstCol"),
      (settings.last_row, row == last_row, "lastRow"),
      (settings.first_row, row == 0, "firstRow"),
      (
        settings.last_row && settings.last_column,
        row == last_row && column == last_column,
        "seCell",
      ),
      (
        settings.last_row && settings.first_column,
        row == last_row && column == 0,
        "swCell",
      ),
      (
        settings.first_row && settings.last_column,
        row == 0 && column == last_column,
        "neCell",
      ),
      (
        settings.first_row && settings.first_column,
        row == 0 && column == 0,
        "nwCell",
      ),
    ] {
    if enabled && condition {
      names.push(name)
    }
  }
  names.rev().filter_map(name => parts.get(name))
}
