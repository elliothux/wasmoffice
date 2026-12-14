///|
priv struct PivotDiscreteGroup {
  field : Int32
  base : Int32
  name : String
  members : Map[String, Int32]
  items : Array[Value]
}

///|
fn pivot_discrete_groups(
  cache : Tree,
  width : Int32,
  date1904 : Bool,
) -> Array[PivotDiscreteGroup] raise @failure.Failure {
  let fields = cache.all(cache.one(0, "cacheFields").unwrap().id, "cacheField")
  let result : Array[PivotDiscreteGroup] = []
  for field, node in fields {
    guard cache.one(node.id, "fieldGroup") is Some(group) &&
      cache.one(group.id, "discretePr") is Some(discrete) else {
      continue
    }
    conditional_node(cache, group, ["base"], ["discretePr", "groupItems"])
    conditional_node(cache, discrete, ["count"], ["x"])
    let base = natural(group.attribute("base").unwrap_or(""), width - 1)
    guard field >= width &&
      cache.one(fields[base].id, "fieldGroup") is Some(parent) &&
      parent.attribute("par") == Some(field.to_string()) &&
      cache.one(group.id, "groupItems") is Some(items) else {
      @failure.reject(
        "protected-content", "Discrete pivot group is missing its source field",
      )
    }
    conditional_node(cache, parent, ["par"], [])
    conditional_node(cache, items, ["count"], ["s", "n", "b", "e", "m", "d"])
    let source = pivot_field_items(cache, base, date1904~)
    let labels = pivot_field_items(cache, field, date1904~)
    let mapping = cache.all(discrete.id, "x")
    guard !labels.is_empty() &&
      source.length() == mapping.length() &&
      natural(discrete.attribute("count").unwrap_or(""), 4096) ==
      mapping.length() &&
      natural(items.attribute("count").unwrap_or(""), 4096) == labels.length() else {
      @failure.reject(
        "protected-content", "Discrete pivot group dimensions disagree",
      )
    }
    let members : Map[String, Int32] = Map([])
    for index, item in mapping {
      conditional_node(cache, item, ["v"], [])
      let key = pivot_item_key(source[index])
      guard !members.contains(key) else {
        @failure.reject(
          "protected-content", "Discrete pivot group has duplicate source items",
        )
      }
      members[key] = natural(
        item.attribute("v").unwrap_or(""),
        labels.length() - 1,
      )
    }
    result.push({
      field,
      base,
      members,
      items: labels,
      name: decode_text(node.attribute("name").unwrap_or("")),
    })
  }
  result
}

///|
fn PivotDiscreteGroup::build(
  self : PivotDiscreteGroup,
  source : Array[Value],
) -> PivotGroupItems raise @failure.Failure {
  let items = self.items.copy()
  let indices = source.map(value => {
    if self.members.get(pivot_item_key(value)) is Some(index) {
      index
    } else {
      guard items.length() < 4096 else {
        @failure.reject(
          "limit-exceeded", "Discrete pivot group exceeds member budget",
        )
      }
      let index = items.length()
      items.push(value)
      index
    }
  })
  { settings: Discrete(self.base), items, indices, }
}

///|
fn pivot_discrete_axes(
  tree : Tree,
  groups : Array[PivotDiscreteGroup],
  axes : Map[Int32, Array[Int32]],
) -> Map[Int32, Array[Int32]] raise @failure.Failure {
  let result = axes.copy()
  for name in ["rowFields", "colFields"] {
    if tree.one(0, name) is Some(root) {
      let fields = tree
        .all(root.id, "field")
        .filter_map(node => {
          let value = node.attribute("x").unwrap_or("")
          if value == "-2" {
            None
          } else {
            Some(natural(value, PivotCacheFields - 1))
          }
        })
      for group in groups {
        if fields.search(group.field) is Some(index) {
          guard !result.contains(group.base) else {
            @failure.reject(
              "protected-content", "One source field has overlapping pivot groups",
            )
          }
          result[group.base] = if fields.get(index + 1) == Some(group.base) {
            [group.field, group.base]
          } else {
            [group.field]
          }
        }
      }
    }
  }
  result
}
