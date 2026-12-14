///|
priv struct CustomGeometry {
  source : Ref
  standard : Bool
  overrides : Map[String, Double]
  fill : Bool
  stroke : Bool
  guide_count : Int32
  edit_reason : String
  mut cached : (Double, Double, CustomFrame)?
}

///|
priv struct CustomPath {
  segments : Array[@layout.PathSegment]
  fill : String
  stroke : Bool
}

///|
priv struct CustomHandleAxis {
  guide : String
  min : Double
  max : Double
}

///|
priv struct CustomHandle {
  x : Double
  y : Double
  polar : Bool
  first : CustomHandleAxis?
  second : CustomHandleAxis?
}

///|
priv struct CustomFrame {
  paths : Array[CustomPath]
  rect : (Double, Double, Double, Double)
  sites : Array[(Double, Double)]
  site_angles : Array[Double]
  handles : Array[CustomHandle]
  adjustments : Map[String, Double]
}

///|
fn managed_adjustments_changed(before : Object, after : Object) -> Bool {
  match (before.custom, after.custom) {
    (None, None) => false
    (Some(a), Some(b)) =>
      a.overrides.length() != b.overrides.length() ||
      a.overrides.iter().any(pair => b.overrides.get(pair.0) != Some(pair.1)) ||
      (!a.standard && source_xml(a.source) != source_xml(b.source))
    _ => true
  }
}

///|
fn custom_geometry_children(source : Ref) -> Array[Ref] {
  source.tree.children
  .get(source.node.id)
  .unwrap_or([])
  .map(node => { tree: source.tree, node, })
}

///|
fn custom_guide_literal(term : StringView) -> Int64? {
  Some(@string.parse_int64(term)) catch {
    _ => None
  }
}

///|
fn read_custom_geometry(
  source : Ref,
  standard~ : Bool = false,
  overrides~ : Map[String, Double] = Map([]),
) -> CustomGeometry raise @failure.Failure {
  let pending = [source]
  if !standard {
    let xml = source_xml(source)
    guard !xml.contains("<!--") && !xml.contains("<?") else {
      @failure.reject(
        "unsupported-geometry", "Extended custom geometry is protected",
      )
    }
  }
  let mut count = 0
  while pending.pop() is Some(ref_node) {
    count += 1
    guard count <= 20000 else {
      @failure.reject(
        "limit-exceeded", "Custom geometry exceeds element budget",
      )
    }
    let node = ref_node.node
    let children = custom_geometry_children(ref_node)
    pending.append(children)
    let keys = match node.name {
      "custGeom"
      | "avLst"
      | "gdLst"
      | "ahLst"
      | "cxnLst"
      | "pathLst"
      | "moveTo"
      | "lnTo"
      | "quadBezTo"
      | "cubicBezTo"
      | "close" => []
      "gd" => ["name", "fmla"]
      "rect" => ["l", "t", "r", "b"]
      "path" => ["w", "h", "fill", "stroke", "extrusionOk"]
      "pt" | "pos" => ["x", "y"]
      "arcTo" => ["wR", "hR", "stAng", "swAng"]
      "cxn" => ["ang"]
      "ahXY" => ["gdRefX", "gdRefY", "minX", "maxX", "minY", "maxY"]
      "ahPolar" => ["gdRefR", "gdRefAng", "minR", "maxR", "minAng", "maxAng"]
      _ =>
        @failure.reject(
          "unsupported-geometry",
          "Unsupported geometry element: " + node.name,
        )
    }
    guard node.uri == drawing_uri &&
      node.text.trim().is_empty() &&
      node.attributes.all(a => a.uri.is_empty() && keys.contains(a.name)) else {
      @failure.reject(
        "unsupported-geometry", "Unsupported custom geometry metadata",
      )
    }
    let valid = match node.name {
      "custGeom" => {
        let seen : Set[String] = Set([])
        children.all(child => {
          let name = child.node.name
          if seen.contains(name) ||
            !["avLst", "gdLst", "ahLst", "cxnLst", "rect", "pathLst"].contains(
              name,
            ) {
            false
          } else {
            seen.insert(name)
            true
          }
        })
      }
      "avLst" | "gdLst" => children.all(n => n.node.name == "gd")
      "ahLst" =>
        children.length() <= 128 &&
        children.all(n => n.node.name is ("ahXY" | "ahPolar"))
      "cxnLst" =>
        children.length() <= 256 && children.all(n => n.node.name == "cxn")
      "cxn" | "ahXY" | "ahPolar" =>
        children is [{ node: { name: "pos", .. }, .. }]
      "pathLst" =>
        !children.is_empty() &&
        children.length() <= 256 &&
        children.all(n => n.node.name == "path")
      "path" =>
        children is [{ node: { name: "moveTo", .. }, .. }, ..] &&
        children.all(n => {
          n.node.name
          is ("moveTo"
          | "lnTo"
          | "quadBezTo"
          | "cubicBezTo"
          | "arcTo"
          | "close")
        })
      "moveTo" | "lnTo" => children is [{ node: { name: "pt", .. }, .. }]
      "quadBezTo" =>
        children.length() == 2 && children.all(n => n.node.name == "pt")
      "cubicBezTo" =>
        children.length() == 3 && children.all(n => n.node.name == "pt")
      _ => children.is_empty()
    }
    guard valid else {
      @failure.reject(
        "unsupported-geometry",
        "Invalid geometry structure: " + node.name,
      )
    }
  }
  guard source.child("pathLst") is Some(list) else {
    @failure.reject(
      "unsupported-geometry", "Custom geometry requires a path list",
    )
  }
  let mut fill = false
  let mut stroke = false
  let mut edit_reason = ""
  for path in custom_geometry_children(list) {
    let mode = path.node.attribute("fill").unwrap_or("norm")
    guard mode
      is ("none" | "norm" | "lighten" | "lightenLess" | "darken" | "darkenLess") else {
      @failure.reject(
        "unsupported-geometry", "Unsupported custom path fill mode",
      )
    }
    ignore(flag(path.node, "extrusionOk", default=true))
    let outline = flag(path.node, "stroke", default=true)
    fill = fill || mode != "none"
    stroke = stroke || outline
    if !standard && mode != "norm" && mode != "none" {
      edit_reason = "Imported custom shading uses a read-only preview"
    }
  }
  let mut guide_count = 0
  if !standard {
    let names = @layout.drawingml_geometry_variables(0, 0)
    for list_name in ["avLst", "gdLst"] {
      for
        guide in source
        .child(list_name)
        .map(custom_geometry_children)
        .unwrap_or([]) {
        guide_count += 1
        guard guide_count <= 2048 else {
          @failure.reject(
            "limit-exceeded", "Custom geometry guide count exceeds budget",
          )
        }
        let name = guide.node.attribute("name").unwrap_or("")
        if names.contains(name) {
          edit_reason = "Imported custom guides shadow a geometry variable"
        }
        names[name] = 0
        let formula = guide.node.attribute("fmla").unwrap_or("")
        let terms = formula
          .replace_all(old="\t", new=" ")
          .split(" ")
          .filter(term => !term.is_empty())
          .to_array()
        if terms is ["sqrt", argument] && custom_guide_literal(argument) is None {
          edit_reason = "Imported custom square root depends on an adjustable guide"
        }
        for term in terms[1:] {
          if custom_guide_literal(term) is Some(value) &&
            (value < -2147483648L || value > 2147483647L) {
            @failure.reject(
              "malformed-pptx", "Custom guide literal exceeds the signed 32-bit range",
            )
          }
        }
        if terms is ["*/" | "+/", _, _, denominator] &&
          custom_guide_literal(denominator) is Some(0L) {
          @failure.reject(
            "malformed-pptx", "Custom guide divides by a literal zero",
          )
        }
      }
    }
  }
  {
    source,
    standard,
    overrides,
    fill,
    stroke,
    guide_count,
    edit_reason,
    cached: None,
  }
}

///|
fn CustomGeometry::guides(
  self : CustomGeometry,
  width : Double,
  height : Double,
) -> (Map[String, Double], Map[String, Double]) raise @failure.Failure {
  // Geometry.js evaluates symbolic coordinates in millimetres and literal path coordinates in EMU.
  let guides = @layout.drawingml_geometry_variables(
    width * 12700 / 36000,
    height * 12700 / 36000,
  )
  let adjustments : Map[String, Double] = Map([])
  let mut count = 0
  for list_name in ["avLst", "gdLst"] {
    if self.source.child(list_name) is Some(list) {
      for ref_node in custom_geometry_children(list) {
        count += 1
        guard count <= 2048 else {
          @failure.reject(
            "limit-exceeded", "Custom geometry guide count exceeds budget",
          )
        }
        let node = ref_node.node
        let name = node.attribute("name").unwrap_or("")
        let formula = node
          .attribute("fmla")
          .unwrap_or("")
          .replace_all(old="\t", new=" ")
        guard !name.is_empty() &&
          name.length() <= 128 &&
          formula.length() <= 256 &&
          (self.standard || list_name == "gdLst" || !guides.contains(name)) else {
          @failure.reject(
            "unsupported-geometry",
            "Duplicate or invalid geometry guide: " + name,
          )
        }
        let value = if list_name == "avLst" &&
          self.overrides.get(name) is Some(adjusted) {
          adjusted
        } else {
          @layout.drawingml_guide_formula(formula, guides, preset=self.standard)
        }
        if list_name == "avLst" {
          adjustments[name] = value
        }
        guides[name] = value
      }
    }
  }
  (guides, adjustments)
}

///|
fn custom_position(
  node : @xml.Node,
  key : String,
  guides : Map[String, Double],
) -> Double raise @failure.Failure {
  let value = @layout.drawingml_guide_value(
      node.attribute(key).unwrap_or(""),
      guides,
    ) *
    36000 /
    12700
  guard !value.is_nan() && value.abs() <= 1.0e9 else {
    @failure.reject("limit-exceeded", "Custom geometry position exceeds budget")
  }
  value
}

///|
fn custom_handles(
  source : Ref,
  guides : Map[String, Double],
  adjustments : Map[String, Double],
) -> Array[CustomHandle] raise @failure.Failure {
  guard source.child("ahLst") is Some(list) else { return [] }
  let axis = fn(node : @xml.Node, key : String) raise @failure.Failure {
    guard node.attribute("gdRef" + key) is Some(guide) else { return None }
    guard adjustments.contains(guide) else {
      @failure.reject(
        "unsupported-geometry",
        "Handle must reference an adjustment: " + guide,
      )
    }
    let min = @layout.drawingml_guide_value(
      node.attribute("min" + key).unwrap_or("-2147483648"),
      guides,
    )
    let max = @layout.drawingml_guide_value(
      node.attribute("max" + key).unwrap_or("2147483647"),
      guides,
    )
    Some({ guide, min: min.min(max), max: min.max(max), })
  }
  custom_geometry_children(list).map(handle => {
    let polar = handle.node.name == "ahPolar"
    let position = handle.child("pos").unwrap().node
    {
      x: custom_position(position, "x", guides),
      y: custom_position(position, "y", guides),
      polar,
      first: axis(handle.node, if polar { "R" } else { "X" }),
      second: axis(handle.node, if polar { "Ang" } else { "Y" }),
    }
  })
}

///|
fn CustomGeometry::resolve(
  self : CustomGeometry,
  width : Double,
  height : Double,
) -> CustomFrame raise @failure.Failure {
  if self.cached is Some((w, h, frame)) && w == width && h == height {
    return frame
  }
  let source = self.source
  let (guides, adjustments) = self.guides(width, height)
  let mut units = 0
  let paths = custom_geometry_children(source.child("pathLst").unwrap()).map(path => {
    let segments = custom_path_segments(path, width, height, guides)
    units += segments.length()
    guard units <= 4097 else {
      @failure.reject("limit-exceeded", "Expanded custom path exceeds budget")
    }
    {
      segments,
      fill: path.node.attribute("fill").unwrap_or("norm"),
      stroke: flag(path.node, "stroke", default=true),
    }
  })
  let rect = if source.child("rect") is Some(rect) {
    (
      custom_position(rect.node, "l", guides),
      custom_position(rect.node, "t", guides),
      custom_position(rect.node, "r", guides),
      custom_position(rect.node, "b", guides),
    )
  } else {
    (0.0, 0.0, width, height)
  }
  let sites : Array[(Double, Double)] = []
  let site_angles : Array[Double] = []
  if source.child("cxnLst") is Some(list) {
    for site in custom_geometry_children(list) {
      let angle = @layout.drawingml_guide_value(
        site.node.attribute("ang").unwrap_or(""),
        guides,
      )
      let position = site.child("pos").unwrap().node
      sites.push(
        (
          custom_position(position, "x", guides),
          custom_position(position, "y", guides),
        ),
      )
      site_angles.push(angle)
    }
  }
  let frame = {
    paths,
    rect,
    sites,
    site_angles,
    handles: custom_handles(source, guides, adjustments),
    adjustments,
  }
  self.cached = Some((width, height, frame))
  frame
}

///|
fn Object::shape_path(
  self : Object,
  geometry : Geometry,
  stroke~ : Bool = false,
) -> Array[@layout.PathSegment] raise @failure.Failure {
  if self.custom is Some(custom) {
    let paths = custom.resolve(geometry.width, geometry.height).paths
    let selected = paths.filter(path => {
      if stroke {
        path.stroke
      } else {
        path.fill != "none"
      }
    })
    (if selected.is_empty() && !stroke { paths } else { selected }).fold(
      init=[],
      (segments, path) => {
        segments.append(path.segments)
        segments
      },
    )
  } else if self.preset == "uturnArrow" {
    uturn_path(
      geometry.width,
      geometry.height,
      self.adjustments,
      self.uturn_turn,
    )
  } else if !bracket_defaults(self.preset).is_empty() {
    bracket_geometry(
      self.preset,
      geometry.width,
      geometry.height,
      self.adjustments,
      stroke~,
    ).0
  } else {
    shape_path(self.preset, geometry.width, geometry.height, self.adjustments)
  }
}
