///|
fn Session::pivot_settings(
  self : Session,
  pivot : PivotLocation,
  shared~ : Bool = false,
  source_sheet~ : String? = None,
  native~ : Bool = false,
) -> (PivotSettings, String) raise @failure.Failure {
  let document = self.part_xml(pivot.part)
  pivot_plain_source(document)
  let tree = Tree::new(document)
  let root = tree.root("pivotTableDefinition")
  let cache_tree = Tree::new(self.part_xml(pivot.cache))
  let calculated = pivot_calculated_fields(cache_tree)
  let native_calculated = !calculated.is_empty()
  let native = native_calculated ||
    (native && flag(root, "outline") && flag(root, "outlineData"))
  let attributes = [
    "name", "cacheId", "dataCaption", "rowGrandTotals", "colGrandTotals", "compact",
    "compactData", "outline", "outlineData", "gridDropZones", "createdVersion", "updatedVersion",
    "minRefreshableVersion", "pageWrap", "pageOverThenDown",
  ]
  let children = [
    "location", "pivotFields", "rowFields", "rowItems", "colFields", "colItems",
    "dataFields", "pageFields",
  ]
  if native {
    let flags = [
      "applyNumberFormats", "applyBorderFormats", "applyFontFormats", "applyPatternFormats",
      "applyAlignmentFormats", "applyWidthHeightFormats", "useAutoFormatting", "itemPrintTitles",
      "showDrill",
    ]
    guard native_pivot_default_namespace(root) &&
      root.attributes.all(attribute => {
        pivot_revision_attribute(root, attribute) ||
        (
          attribute.uri.is_empty() &&
          (
            attributes.contains(attribute.name) ||
            (
              flags.contains(attribute.name) &&
              ["0", "1", "false", "true"].contains(attribute.value)
            ) ||
            (attribute.name == "indent" && attribute.value == "0") ||
            (
              attribute.name == "dataOnRows" &&
              ["0", "false"].contains(attribute.value)
            ) ||
            (
              attribute.name == "multipleFieldFilters" &&
              ["0", "false"].contains(attribute.value)
            )
          )
        )
      }) &&
      tree.children
      .get(root.id)
      .unwrap_or([])
      .all(child => {
        child.uri == spreadsheet_uri &&
        (
          children.contains(child.name) ||
          ["pivotTableStyleInfo", "extLst"].contains(child.name)
        )
      }) else {
      @failure.reject(
        "protected-content", "Unsupported native pivot table metadata",
      )
    }
    check_native_pivot_extensions(tree, root)
    if tree.one(root.id, "pivotTableStyleInfo") is Some(style) {
      conditional_node(
        tree,
        style,
        [
          "name", "showRowHeaders", "showColHeaders", "showRowStripes", "showColStripes",
          "showLastColumn",
        ],
        [],
      )
    }
  } else {
    conditional_node(tree, root, attributes, children)
  }
  if tree.one(root.id, "location") is Some(location) {
    conditional_node(
      tree,
      location,
      ["ref", "firstHeaderRow", "firstDataRow", "firstDataCol"] +
      (if native_calculated { ["rowPageCount", "colPageCount"] } else { [] }),
      [],
    )
  }
  guard flag(root, "rowGrandTotals", fallback=true) &&
    (
      native ||
      (!flag(root, "compact", fallback=true) && !flag(root, "outline"))
    ) &&
    pivot.source is Some(source) else {
    @failure.reject(
      "protected-content", "Pivot layout or source requires additional editing support",
    )
  }
  let resolved_source = match pivot.sourceSheet {
    Some(sheet) => Some(sheet)
    None => source_sheet
  }
  guard resolved_source is Some(source_sheet) else {
    @failure.reject(
      "protected-content", "Pivot source worksheet is missing; select a new source",
    )
  }
  ignore(self.sheet_index(source_sheet))
  let native_rows = tree
    .one(root.id, "rowFields")
    .map(node => {
      tree
      .all(node.id, "field")
      .map(field => {
        conditional_node(tree, field, ["x"], [])
        natural(field.attribute("x").unwrap_or(""), 79)
      })
    })
    .unwrap_or([])
  let values = tree
    .one(root.id, "dataFields")
    .map(node => {
      tree
      .all(node.id, "dataField")
      .map(field => {
        let mode = pivot_read_value_mode(
          tree,
          field,
          native~,
          preserve_format=native_calculated,
        )
        PivotValue::{
          field: natural(
            field.attribute("fld").unwrap_or(""),
            PivotCacheFields - 1,
          ),
          aggregate: field.attribute("subtotal").unwrap_or("sum"),
          showDataAs: mode,
          baseField: if pivot_base_mode(mode) {
            field.attribute("baseField").map(value => natural(value, 63))
          } else {
            None
          },
          baseItem: if pivot_compare_mode(mode) {
            pivot_read_base_item(
              field,
              Tree::new(self.part_xml(pivot.cache)),
              date1904=self.date1904,
            )
          } else {
            None
          },
          name: decode_text(field.attribute("name").unwrap_or("")),
        }
      })
    })
    .unwrap_or([])
  let column_nodes = tree
    .one(root.id, "colFields")
    .map(node => tree.all(node.id, "field"))
    .unwrap_or([])
  let native_columns = column_nodes
    .filter(node => node.attribute("x") != Some("-2"))
    .map(node => natural(node.attribute("x").unwrap_or(""), 79))
  let width = source.right - source.left + 1
  let discrete = if native_calculated {
    pivot_discrete_groups(cache_tree, width, self.date1904)
  } else {
    []
  }
  let filters = pivot_read_filters(
      tree,
      Tree::new(self.part_xml(pivot.cache)),
      date1904=self.date1904,
    ) +
    pivot_read_member_filters(
      tree,
      Tree::new(self.part_xml(pivot.cache)),
      width,
      date1904=self.date1904,
    )
  let (number_groups, date_groups, axes) = pivot_read_groups(
    Tree::new(self.part_xml(pivot.cache)),
    self.date1904,
    width,
    values.map(value => value.name),
    discrete~,
  )
  let axes = pivot_discrete_axes(tree, discrete, axes)
  let rows = pivot_source_axis(native_rows, axes, width)
  let columns = pivot_source_axis(native_columns, axes, width)
  let native_subtotals = if native_calculated {
    let fields = tree.all(
      tree.one(root.id, "pivotFields").unwrap().id,
      "pivotField",
    )
    (native_rows[:(native_rows.length() - 1).max(0)].to_owned() +
    native_columns[:(native_columns.length() - 1).max(0)].to_owned()).filter(index => {
      fields
      .get(index)
      .map(field => flag(field, "defaultSubtotal", fallback=true))
      .unwrap_or(false)
    })
  } else if native {
    []
  } else {
    tree
    .all(tree.one(root.id, "pivotFields").unwrap().id, "pivotField")
    .mapi((index, field) => {
      (index, flag(field, "defaultSubtotal", fallback=true))
    })
    .filter(field => field.1)
    .map(field => field.0)
  }
  let subtotals : Array[Int32] = []
  let discrete_subtotals = native_subtotals.filter(index => {
    discrete.any(group => group.field == index)
  })
  for field in native_subtotals {
    if discrete_subtotals.contains(field) {
      continue
    }
    let base = if field < width {
      field
    } else {
      axes
      .iter()
      .find_first(pair => pair.1.contains(field))
      .map(pair => pair.0)
      .unwrap_or(-1)
    }
    guard base >= 0 else {
      @failure.reject(
        "protected-content", "Pivot subtotal field is unavailable",
      )
    }
    if !subtotals.contains(base) {
      subtotals.push(base)
    }
  }
  let settings : PivotSettings = {
    sourceSheet: source_sheet,
    source: pivot.sourceTable.unwrap_or(source.name()),
    rows,
    columns,
    filters,
    subtotals,
    numberGroups: number_groups,
    dateGroups: date_groups,
    values,
  }
  ignore(settings.validate(source=Some(source)))
  guard !native || native_calculated || settings.native_single_row() else {
    @failure.reject(
      "protected-content", "Native pivot layout requires one row field and one value",
    )
  }
  let timelines = self.affected_timeline_caches(
    self.pivot_locations().filter(peer => peer.cache == pivot.cache),
  )
  guard !native ||
    native_calculated ||
    (timelines.is_empty() && self.affected_slicer_caches([pivot]).is_empty()) else {
    @failure.reject(
      "protected-content", "Native pivot connections require coordinated refresh",
    )
  }
  let hidden = filters.filter(filter => {
    !filter.report && !(rows + columns).contains(filter.field)
  })
  if !hidden.is_empty() {
    let connected = self.affected_slicer_caches([pivot])
    guard hidden.all(filter => {
      connected.any(cache => cache.field == filter.field) ||
      timelines.any(cache => {
        cache.connections.any(pair => {
          pair.0.part == pivot.part && pair.1 == filter.field
        })
      })
    }) else {
      @failure.reject(
        "protected-content", "Unused pivot member filters require a linked slicer",
      )
    }
  }
  let expanded = pivot_expand_settings(settings, axes)
  guard values.all(value => {
    value.field < width ||
    calculated.any(field => field.field == value.field) ||
    discrete.any(group => group.field == value.field)
  }) else {
    @failure.reject(
      "protected-content", "Pivot values refer to unavailable cache fields",
    )
  }
  let expanded_subtotals = expanded.subtotals + discrete_subtotals
  guard expanded_subtotals.length() == native_subtotals.length() &&
    expanded_subtotals.all(field => native_subtotals.contains(field)) else {
    @failure.reject(
      "protected-content", "Partial calendar subtotals require support",
    )
  }
  guard tree.one(root.id, "location") is Some(location) &&
    (if native_calculated {
      ["0", "1"].contains(location.attribute("firstHeaderRow").unwrap_or("")) &&
      [expanded.header_rows(), expanded.header_rows() + 1].any(rows => {
        location.attribute("firstDataRow") == Some(rows.to_string())
      })
    } else {
      location.attribute("firstHeaderRow") ==
      Some(if columns.is_empty() && !native { "0" } else { "1" }) &&
      location.attribute("firstDataRow") ==
      Some(expanded.header_rows().to_string())
    }) &&
    (
      location.attribute("firstDataCol") ==
      Some(native_rows.length().to_string()) ||
      (
        native_calculated &&
        flag(root, "compact", fallback=true) &&
        !native_rows.is_empty() &&
        location.attribute("firstDataCol") == Some("1")
      )
    ) &&
    (
      native ||
      flag(root, "colGrandTotals", fallback=true) == !columns.is_empty()
    ) else {
    @failure.reject(
      "protected-content", "Extended pivot header layout requires support",
    )
  }
  let fields = tree
    .one(root.id, "pivotFields")
    .unwrap_or_error(
      @failure.Failure(
        code="malformed-xlsx",
        message="Missing pivot fields",
        part=pivot.part,
        offset=-1,
      ),
    )
  let field_nodes = tree.all(fields.id, "pivotField")
  guard field_nodes.length() ==
    width +
    date_groups.fold(init=0, (sum, group) => sum + group.units.length() - 1) +
    calculated.length() +
    discrete.length() else {
    @failure.reject(
      "protected-content", "Pivot field count disagrees with source",
    )
  }
  for index, field in field_nodes {
    conditional_node(
      tree,
      field,
      [
        "axis", "dataField", "defaultSubtotal", "showAll", "compact", "outline",
        "multipleItemSelectionAllowed", "subtotalTop",
      ] +
      (if native_calculated {
        ["dragToRow", "dragToCol", "dragToPage", "numFmtId"]
      } else {
        []
      }),
      ["items"],
    )
    guard field.attribute("axis") ==
      (if native_rows.contains(index) {
        Some("axisRow")
      } else if native_columns.contains(index) {
        Some("axisCol")
      } else if settings.page_filters().any(filter => filter.field == index) {
        Some("axisPage")
      } else {
        None
      }) &&
      flag(field, "dataField") == values.any(value => value.field == index) &&
      (
        native_calculated ||
        !native_subtotals.contains(index) ||
        !flag(field, "subtotalTop", fallback=true)
      ) &&
      !flag(field, "showAll", fallback=true) &&
      (
        native ||
        (
          !flag(field, "compact", fallback=true) &&
          !flag(field, "outline", fallback=true)
        )
      ) &&
      (
        settings.page_filters().any(filter => filter.field == index) ||
        !flag(field, "multipleItemSelectionAllowed")
      ) else {
      @failure.reject(
        "protected-content", "Pivot field grouping, visibility or subtotal requires support",
      )
    }
    if tree.one(field.id, "items") is Some(items) {
      conditional_node(tree, items, ["count"], ["item"])
      let entries = tree.all(items.id, "item")
      for at, item in entries {
        if item.attribute("t") == Some("default") &&
          (
            native_subtotals.contains(index) ||
            (
              native &&
              (native_calculated || native_rows.contains(index)) &&
              flag(field, "defaultSubtotal", fallback=true)
            )
          ) &&
          at == entries.length() - 1 {
          conditional_node(tree, item, ["t"], [])
          continue
        }
        conditional_node(tree, item, ["x", "h"], [])
        guard native_calculated || item.attribute("x") == Some(at.to_string()) else {
          @failure.reject(
            "protected-content", "Manual pivot item order requires refresh support",
          )
        }
      }
    }
  }
  for name in ["rowFields", "rowItems", "colFields", "colItems", "dataFields"] {
    if tree.one(root.id, name) is Some(node) {
      conditional_node(
        tree,
        node,
        ["count"],
        if name == "rowFields" || name == "colFields" {
          ["field"]
        } else if name == "dataFields" {
          ["dataField"]
        } else {
          ["i"]
        },
      )
      if name == "rowItems" || name == "colItems" {
        for item in tree.all(node.id, "i") {
          conditional_node(tree, item, ["t", "r", "i"], ["x"])
          if item.attribute("t") == Some("default") {
            let axis = if name == "rowItems" {
              native_rows
            } else {
              native_columns
            }
            guard axis.length() > 1 else {
              @failure.reject(
                "protected-content", "Pivot subtotal axis is unavailable",
              )
            }
            let depth = natural(
              item.attribute("r").unwrap_or(""),
              axis.length() - 2,
            )
            guard native_subtotals.contains(axis[depth]) &&
              tree.all(item.id, "x").length() == 1 else {
              @failure.reject(
                "protected-content", "Pivot subtotal field is inconsistent",
              )
            }
          } else {
            guard [None, Some("data"), Some("grand")].contains(
              item.attribute("t"),
            ) else {
              @failure.reject(
                "protected-content", "Pivot subtotals require layout support",
              )
            }
          }
          for x in tree.all(item.id, "x") {
            conditional_node(tree, x, ["v"], [])
          }
        }
      }
    }
  }
  let expected_columns = native_columns.map(field => field.to_string()) +
    (if values.length() > 1 { ["-2"] } else { [] })
  guard column_nodes.map(node => node.attribute("x").unwrap_or("")) ==
    expected_columns else {
    @failure.reject(
      "protected-content", "Pivot value axis order requires layout support",
    )
  }
  for field in column_nodes {
    conditional_node(tree, field, ["x"], [])
  }
  let links = self.relationships()
  let owners = links.filter(link => {
    link.kind == relationship_uri + "pivotCacheDefinition" &&
    link.owner != self.main &&
    link.target == pivot.cache
  })
  let known = self.pivot_locations()
  guard !owners.is_empty() &&
    ((shared && (!native || native_calculated)) || owners.length() == 1) &&
    owners.all(owner => {
      !owner.external &&
      known.any(other => other.part == owner.owner && other.cache == pivot.cache)
    }) &&
    links.filter(link => {
      link.owner == pivot.cache &&
      link.kind == relationship_uri + "pivotCacheRecords"
    })
    is [records] &&
    !records.external else {
    @failure.reject(
      "protected-content", "Shared or external pivot caches require coordinated refresh",
    )
  }
  let cache = self.part_xml(pivot.cache)
  pivot_cache_profile(cache, records.id, native~)
  let cache_tree = Tree::new(cache)
  let cache_root = cache_tree.root("pivotCacheDefinition")
  let data = self.part_xml(records.target)
  pivot_plain_source(data)
  let data_tree = Tree::new(data)
  let data_root = data_tree.root("pivotCacheRecords")
  let cache_fields = cache_tree
    .one(cache_root.id, "cacheFields")
    .map(node => cache_tree.all(node.id, "cacheField"))
    .unwrap_or([])
  guard cache_fields.length() == field_nodes.length() &&
    cache_tree
    .one(cache_root.id, "cacheSource")
    .map(node => node.attribute("type") == Some("worksheet"))
    .unwrap_or(false) else {
    @failure.reject(
      "malformed-xlsx", "Pivot cache source or field count is invalid",
    )
  }
  let counts = cache_fields.map(field => {
    cache_tree
    .one(field.id, "sharedItems")
    .map(node => cache_tree.children.get(node.id).unwrap_or([]).length())
    .unwrap_or(0)
  })
  for field in cache_fields {
    if cache_tree.one(field.id, "sharedItems") is Some(items) {
      for node in cache_tree.children.get(items.id).unwrap_or([]) {
        if node.name == "d" {
          ignore(pivot_date_cache_value(node, self.date1904))
        }
      }
    }
  }
  let cache_rows = data_tree.all(data_root.id, "r")
  guard natural(data_root.attribute("count").unwrap_or("0"), 65536) ==
    cache_rows.length() &&
    natural(cache_root.attribute("recordCount").unwrap_or("0"), 65536) ==
    cache_rows.length() else {
    @failure.reject(
      "malformed-xlsx", "Pivot cache record count is inconsistent",
    )
  }
  for row in cache_rows {
    let values = data_tree.children.get(row.id).unwrap_or([])
    guard values.length() == width else {
      @failure.reject(
        "malformed-xlsx", "Pivot cache record width is inconsistent",
      )
    }
    for field, item in values {
      if item.name == "x" {
        guard counts[field] > 0 &&
          natural(item.attribute("v").unwrap_or(""), 65535) < counts[field] else {
          @failure.reject(
            "malformed-xlsx", "Pivot cache record index is invalid",
          )
        }
      }
    }
  }
  for node in data.nodes() {
    if native && node.id == data_root.id {
      guard native_pivot_default_namespace(node) &&
        node.attributes.all(attribute => {
          pivot_revision_attribute(node, attribute) ||
          (attribute.uri.is_empty() && attribute.name == "count")
        }) &&
        data_tree.children
        .get(node.id)
        .unwrap_or([])
        .all(child => child.uri == spreadsheet_uri && child.name == "r") else {
        @failure.reject(
          "protected-content", "Unsupported native pivot records metadata",
        )
      }
      continue
    }
    conditional_node(
      data_tree,
      node,
      if node.name == "pivotCacheRecords" {
        ["count"]
      } else if node.name == "r" || node.name == "m" {
        []
      } else {
        ["v"]
      },
      if node.name == "pivotCacheRecords" {
        ["r"]
      } else if node.name == "r" {
        ["x", "n", "s", "b", "e", "m"] +
        (if native_calculated { ["d"] } else { [] })
      } else {
        []
      },
    )
  }
  (settings, records.target)
}
