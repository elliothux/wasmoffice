///|
fn preset_definition(name : String) -> String? {
  if name.contains("Callout") || name.has_prefix("callout") {
    preset_data_callouts(name)
  } else if name.contains("Arrow") || name.contains("Connector") {
    preset_data_arrows(name)
  } else if name.has_prefix("flowChart") {
    preset_data_flowcharts(name)
  } else if name.has_prefix("actionButton") || name.has_prefix("math") {
    preset_data_symbols(name)
  } else {
    preset_data_shapes(name)
  }
}

///|
let preset_definitions : Map[String, CustomGeometry] = Map([])

///|
fn read_data_preset(
  name : String,
  source : Ref?,
) -> CustomGeometry? raise @failure.Failure {
  let definition = if preset_definitions.get(name) is Some(definition) {
    definition
  } else {
    guard preset_definition(name) is Some(markup) else { return None }
    let document = @xml.Document::parse(@utf8.encode(markup), name, 12, 20000)
    let root : Ref = {
      tree: Tree::new("", document),
      node: document.nodes()[0],
    }
    let definition = read_custom_geometry(root, standard=true)
    preset_definitions[name] = definition
    definition
  }
  let defaults = if definition.source.child("avLst") is Some(list) {
    custom_geometry_children(list).map(node => {
      (node.node.attribute("name").unwrap(), 0.0)
    })
  } else {
    []
  }
  let overrides = read_preset_guides(source, defaults)
  let explicit : Map[String, Double] = Map([])
  if source.bind(node => node.child("avLst")) is Some(list) {
    for node in custom_geometry_children(list) {
      let key = node.node.attribute("name").unwrap()
      explicit[key] = overrides[key]
    }
  }
  Some({ ..definition, overrides: explicit, cached: None, })
}
