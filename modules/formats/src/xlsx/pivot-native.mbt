///|
let pivot_revision_uri = "http://schemas.microsoft.com/office/spreadsheetml/2014/revision"

///|
fn pivot_revision_attribute(
  root : @xml.Node,
  attribute : @xml.Attribute,
) -> Bool {
  if attribute.uri == pivot_revision_uri && attribute.name == "uid" {
    return attribute.value.length() == 38 &&
      attribute.value.has_prefix("{") &&
      attribute.value.has_suffix("}")
  }
  attribute.uri == "http://schemas.openxmlformats.org/markup-compatibility/2006" &&
  attribute.name == "Ignorable" &&
  root.namespaces.any(binding => {
    binding.0 == attribute.value && binding.1 == pivot_revision_uri
  })
}

///|
fn check_native_pivot_extensions(
  tree : Tree,
  root : @xml.Node,
) -> Unit raise @failure.Failure {
  guard tree.one(root.id, "extLst") is Some(list) else { return }
  conditional_node(tree, list, [], ["ext"])
  let extensions = tree.all(list.id, "ext")
  let seen : Set[String] = Set([])
  for extension in extensions {
    let id = extension.attribute("uri").unwrap_or("").to_upper()
    guard extension.attributes.length() == 1 &&
      extension.text.trim().is_empty() &&
      !seen.contains(id) &&
      tree.children.get(extension.id).unwrap_or([]) is [child] &&
      child.text.trim().is_empty() &&
      tree.children.get(child.id).unwrap_or([]).is_empty() &&
      (match (root.name, id) {
        ("pivotTableDefinition", "{962EF5D1-5CA2-4C93-8EF4-DBF5C05439D2}") =>
          child.uri == pivot_value_x14_uri &&
          child.name == "pivotTableDefinition" &&
          child.attributes.length() == 1 &&
          [Some("1"), Some("true")].contains(child.attribute("hideValuesRow"))
        ("pivotTableDefinition", "{747A6164-185A-40DC-8AA5-F01512510D54}") =>
          child.uri ==
          "http://schemas.microsoft.com/office/spreadsheetml/2016/pivotdefaultlayout" &&
          child.name == "pivotTableDefinition16" &&
          child.attributes.is_empty()
        ("pivotCacheDefinition", "{725AE2AE-9491-48BE-B2B4-4EB974FC3084}") =>
          child.uri == pivot_value_x14_uri &&
          child.name == "pivotCacheDefinition" &&
          child.attributes.is_empty()
        _ => false
      }) else {
      @failure.reject("protected-content", "Unknown native pivot extension")
    }
    seen.insert(id)
  }
}

///|
fn native_pivot_default_namespace(root : @xml.Node) -> Bool {
  root.namespaces.any(binding => {
    binding.0.is_empty() && binding.1 == spreadsheet_uri
  })
}

///|
fn PivotSettings::native_single_row(self : PivotSettings) -> Bool {
  self.rows.length() == 1 &&
  self.columns.is_empty() &&
  self.values.length() == 1 &&
  self.values[0].showDataAs == "normal" &&
  self.filters.is_empty() &&
  self.subtotals.is_empty() &&
  self.dateGroups.is_empty() &&
  self.numberGroups.is_empty()
}

///|
fn pivot_native_order(
  tree : Tree,
  cache : Tree,
  date1904 : Bool,
) -> Map[Int32, Map[String, Int32]] raise @failure.Failure {
  let orders = Map([])
  let fields = tree.all(tree.one(0, "pivotFields").unwrap().id, "pivotField")
  for index, field in fields {
    guard ["axisRow", "axisCol"].contains(field.attribute("axis").unwrap_or("")) &&
      tree.one(field.id, "items") is Some(items) else {
      continue
    }
    let members = pivot_field_items(cache, index, date1904~)
    let order : Map[String, Int32] = Map([])
    for at, item in tree.all(items.id, "item") {
      if item.attribute("t") == Some("default") {
        continue
      }
      let item_index = natural(
        item.attribute("x").unwrap_or(""),
        members.length() - 1,
      )
      let key = pivot_item_key(members[item_index])
      guard !order.contains(key) else {
        @failure.reject(
          "protected-content", "Native pivot has duplicate axis members",
        )
      }
      order[key] = at
    }
    orders[index] = order
  }
  orders
}

///|
fn preserve_pivot_field_metadata(
  source : Tree,
  generated : String,
  budget : @archive.Budget,
) -> String raise @failure.Failure {
  let output = @xml.Document::parse(
    @utf8.encode(generated),
    "",
    budget.xml_depth,
    budget.entry_bytes,
  )
  let tree = Tree::new(output)
  let changes : Array[@xml.SourceChange] = []
  for
    (container, child, keys) in [
      (
        "pivotFields",
        "pivotField",
        ["numFmtId", "dragToRow", "dragToCol", "dragToPage"],
      ),
      ("dataFields", "dataField", ["numFmtId"]),
    ] {
    guard source.one(0, container) is Some(before) &&
      tree.one(0, container) is Some(after) else {
      continue
    }
    let original = source.all(before.id, child)
    for index, node in tree.all(after.id, child) {
      let matched = if container == "pivotFields" {
        original.get(index)
      } else {
        original
        .iter()
        .find_first(field => {
          field.attribute("name") == node.attribute("name") &&
          field.attribute("fld") == node.attribute("fld")
        })
      }
      if matched is Some(field) {
        changes.append(
          metadata_changes(
            node,
            keys.filter_map(key => {
              field.attribute(key).map(value => (key, value))
            }),
          ),
        )
      }
    }
  }
  if source.one(0, "location") is Some(before) &&
    tree.one(0, "location") is Some(after) &&
    source.one(0, "pageFields").map(node => node.attribute("count")) ==
    tree.one(0, "pageFields").map(node => node.attribute("count")) {
    changes.append(
      metadata_changes(
        after,
        ["rowPageCount", "colPageCount"].filter_map(key => {
          before.attribute(key).map(value => (key, value))
        }),
      ),
    )
  }
  if changes.is_empty() {
    generated
  } else {
    output.edit_source(changes).0.source()
  }
}

///|
fn PivotCache::retain_source_alias(
  self : PivotCache,
  source : Tree,
  caption : String,
) -> PivotCache raise @failure.Failure {
  let fields = source.all(
    source.one(0, "cacheFields").unwrap().id,
    "cacheField",
  )
  let index = self.headers[:self.source_width]
    .iter()
    .find_first(header => header.to_upper() == caption.to_upper())
  guard index is Some(header) &&
    self.headers.search(header) is Some(at) &&
    fields.get(at) is Some(field) else {
    return self
  }
  let cached_name = decode_text(field.attribute("name").unwrap_or(""))
  let used = self.headers.copy()
  guard pivot_field_name(header, used) == cached_name else { return self }
  let headers = self.headers.copy()
  headers[at] = cached_name
  { ..self, headers, }
}

///|
fn PivotCache::retain_cache_formats(
  self : PivotCache,
  original : Tree,
) -> PivotCache raise @failure.Failure {
  let formats : Map[Int32, Int32] = Map([])
  let dates : Array[Int32] = []
  let fields = original.all(
    original.one(0, "cacheFields").unwrap().id,
    "cacheField",
  )
  for index, field in fields {
    guard self.headers.get(index) ==
      Some(decode_text(field.attribute("name").unwrap_or(""))) else {
      continue
    }
    if field.attribute("numFmtId") is Some(format) {
      formats[index] = natural(format, 65535)
    }
    if index < self.source_width &&
      original.one(field.id, "sharedItems") is Some(items) &&
      flag(items, "containsDate") &&
      self.items[index].all(item => item is (Blank | Number(_))) {
      dates.push(index)
    }
  }
  { ..self, native_formats: formats, native_dates: dates, }
}

///|
fn retain_native_pivot_source(
  document : @xml.Document,
  generated : String,
  attributes : Array[(String, String)],
  retain : Array[String],
) -> String raise @failure.Failure {
  let root = document.nodes()[0]
  let edits = metadata_changes(root, attributes)
  let source = if edits.is_empty() {
    document
  } else {
    document.edit_source(edits).0
  }
  let root = source.nodes()[0]
  let closing = "</" + root.name + ">"
  guard generated.has_prefix("<" + root.name + " ") &&
    generated.has_suffix(closing) &&
    generated.find(">") is Some(open_end) else {
    @failure.reject(
      "invalid-operation", "Generated native pivot part has an unexpected root",
    )
  }
  let output = StringBuilder()
  output.write_string(source.source()[root.start:root.opening_end].to_owned())
  output.write_string(
    generated[open_end + 1:generated.length() - closing.length()].to_owned(),
  )
  for node in source.nodes() {
    if node.parent == root.id && retain.contains(node.name) {
      output.write_string(source.source()[node.start:node.end].to_owned())
    }
  }
  output.write_string(source.source()[root.closing_start:root.end].to_owned())
  output.to_string()
}
