///|
fn read_object(
  opc : @opc.Package,
  cache : SourceCache,
  theme : Theme,
  chain : Array[Ref],
  master : Tree,
  defaults : Ref?,
  parent : @layout.Matrix,
  reason : String,
  parts : Map[String, @xml.Document],
  page_number : String,
  date_time : DateTime?,
  media : Map[String, Bytes],
  metafiles? : Map[String, @layout.Metafile],
  ancestor_hidden~ : Bool = false,
) -> Object raise @failure.Failure {
  let source = chain[0]
  let nv_name = match source.node.name {
    "pic" => "nvPicPr"
    "grpSp" => "nvGrpSpPr"
    "graphicFrame" => "nvGraphicFramePr"
    "cxnSp" => "nvCxnSpPr"
    _ => "nvSpPr"
  }
  let nv = source.child(nv_name, uri=presentation_uri)
  let identity = nv.bind(item => item.child("cNvPr", uri=presentation_uri))
  let id = if identity is Some(item) {
    source_identity(item.node.attribute("id").unwrap_or(""))
  } else if ["sp", "pic", "grpSp", "graphicFrame", "cxnSp"].contains(
      source.node.name,
    ) {
    @failure.reject(
      "malformed-pptx",
      "Missing object identity",
      part=source.tree.part,
    )
  } else {
    "unknown-\{source.node.id}"
  }
  let own_hidden = identity
    .map(item => flag(item.node, "hidden"))
    .unwrap_or(false)
  let name = identity
    .bind(item => item.node.attribute("name"))
    .unwrap_or(source.node.qualified)
  guard name.length() <= 1024 else {
    @failure.reject("limit-exceeded", "Object name exceeds budget")
  }
  let properties = children(chain, "spPr", uri=presentation_uri)
  let custom = children(properties, "custGeom").get(0)
  let native_geometry = if source.node.name == "graphicFrame" {
    let transforms = source.child("xfrm", uri=presentation_uri)
    transforms.map(item => {
      let off = item.child("off")
      let ext = item.child("ext")
      let x = number(
          off.bind(item => item.node.attribute("x")).unwrap_or("0"),
          -182880000,
          182880000,
        ) /
        12700
      let y = number(
          off.bind(item => item.node.attribute("y")).unwrap_or("0"),
          -182880000,
          182880000,
        ) /
        12700
      let width = number(
          ext.bind(item => item.node.attribute("cx")).unwrap_or("0"),
          1,
          182880000,
        ) /
        12700
      let height = number(
          ext.bind(item => item.node.attribute("cy")).unwrap_or("0"),
          1,
          182880000,
        ) /
        12700
      geometry_in_parent(
        x,
        y,
        width,
        height,
        number(item.node.attribute("rot").unwrap_or("0"), -21600000, 21600000) /
        60000,
        flag(item.node, "flipH"),
        flag(item.node, "flipV"),
        parent,
      )
    })
  } else {
    geometry(chain, parent, source.node.name == "grpSp")
  }
  let default_placeholder_bounds = native_geometry is None &&
    source.node.name == "sp" &&
    source.tree.nodes[source.node.parent].name == "spTree" &&
    placeholder_node(source) is Some(_)
  let geometry = if default_placeholder_bounds {
    // Unpositioned top-level placeholders have a native 5 mm display frame.
    let side : Double = 5 * 72 / 25.4
    Some(geometry_in_parent(0, 0, side, side, 0, false, false, parent))
  } else {
    native_geometry
  }
  let mut diagnostic = ""
  let mut text_reason = ""
  let mut read_only = reason
  let kind = match source.node.name {
    "sp" => "shape"
    "cxnSp" => "shape"
    "pic" => "image"
    "grpSp" => "group"
    "graphicFrame" if source
      .child("graphic")
      .bind(item => item.child("graphicData"))
      .bind(item => item.child("tbl"))
      is Some(_) => "table"
    "graphicFrame" if source
      .child("graphic")
      .bind(item => item.child("graphicData"))
      .bind(item => item.child("chart", uri=chart_uri))
      is Some(_) => "chart"
    _ => "unsupported"
  }
  let native_preset = attribute(children(properties, "prstGeom"), "prst").unwrap_or(
    "rect",
  )
  let preset = if custom is Some(_) {
    "custom"
  } else if source.node.name == "cxnSp" && native_preset == "straightConnector1" {
    "line"
  } else {
    native_preset
  }
  let adjustments = read_shape_adjustments(
    children(properties, "prstGeom").get(0),
    preset,
  ) catch {
    @failure.Failure(code="unsupported-geometry", message~, ..) => {
      diagnostic = message
      (0.0, 0.0, 0.0)
    }
    error => raise error
  }
  let polyline = preset_polyline(preset, adjustments)
  let custom_geometry = custom.map(source => {
    let value = read_custom_geometry(source)
    ignore(
      value.resolve(
        geometry.map(g => g.width).unwrap_or(0),
        geometry.map(g => g.height).unwrap_or(0),
      ),
    )
    value
  }) catch {
    @failure.Failure(code="unsupported-geometry", message~, ..) => {
      diagnostic = message
      None
    }
    error => raise error
  }
  if kind == "unsupported" ||
    (!supported_shape(preset) && polyline.is_empty() && custom_geometry is None) ||
    (
      custom is Some(_) &&
      (source.node.name != "sp" || !children(properties, "prstGeom").is_empty())
    ) {
    diagnostic = "Unsupported object geometry: " +
      source.node.name +
      "/" +
      preset
  }
  let shadow = read_outer_shadow(theme, source, chain, properties) catch {
    @failure.Failure(code="unsupported-style", message~, ..) => {
      diagnostic = message
      None
    }
    error => raise error
  }
  let paint = (fn() raise @failure.Failure {
    let first_fill = properties
      .iter()
      .find_first(item => {
        item.tree.children
        .get(item.node.id)
        .unwrap_or([])
        .any(node => {
          ["noFill", "solidFill", "gradFill", "pattFill", "blipFill", "grpFill"].contains(
            node.name,
          )
        })
      })
    let mut gradient = None
    let mut image_fill = None
    let (shape_fill, fill_source) = if first_fill is Some(first) {
      if kind == "shape" &&
        first.tree.part == source.tree.part &&
        first.node.parent == source.node.id &&
        first.tree.children
        .get(first.node.id)
        .unwrap_or([])
        .any(node => node.uri == drawing_uri && node.name == "grpFill") {
        ignore(paint_fill(first))
        if source.inherited_group_fill() is Some(fill) &&
          fill.node.name == "solidFill" {
          (color_rgba(theme, fill), Some((fill, None)))
        } else {
          (("", 1.0), None)
        }
      } else if first.child("gradFill") is Some(fill) {
        ignore(paint_fill(first))
        gradient = Some(shape_gradient(fill, theme, None))
        (("", 1.0), None)
      } else if first.child("blipFill") is Some(fill) {
        ignore(paint_fill(first))
        let value = read_shape_image(opc, cache, fill, parts, media)
        image_fill = Some(value)
        (("", value.2), Some((fill, None)))
      } else {
        (
          fill_rgba(theme, properties),
          solid_fill_source(properties).map(item => (item, None)),
        )
      }
    } else if style_reference(theme, chain, "fill") is Some((item, ph)) {
      match item.node.name {
        "noFill" => (("", 1.0), None)
        "solidFill" =>
          (
            color_rgba(theme, item, placeholder=Some(ph)),
            Some((item, Some(ph))),
          )
        "gradFill" => {
          gradient = Some(shape_gradient(item, theme, Some(ph)))
          (("", 1.0), None)
        }
        "blipFill" => {
          let value = read_shape_image(opc, cache, item, parts, media)
          image_fill = Some(value)
          (("", value.2), Some((item, None)))
        }
        _ => @failure.reject("unsupported-style", "Unsupported theme fill")
      }
    } else {
      (("", 1.0), None)
    }
    if image_fill is Some(_) && flag(source.node, "useBgFill") {
      @failure.reject(
        "unsupported-style", "Background-linked image fills are unsupported",
      )
    }
    let lines = children(properties, "ln")
      .get(0)
      .map(line => [line])
      .unwrap_or([])
    let placeholder = if style_reference(theme, chain, "ln") is Some((item, ph)) {
      lines.push(item)
      Some(ph)
    } else {
      None
    }
    let stroke = fill_rgba(theme, lines, placeholder~)
    let (join, miter) = line_join(lines)
    let cap = attribute(lines, "cap").unwrap_or("flat")
    ignore(line_cap_code(cap))
    (
      shape_fill.0,
      stroke.0,
      number(attribute(lines, "w").unwrap_or("12700"), 1, 12700000) / 12700,
      line_dash(lines),
      cap,
      join,
      miter,
      shape_fill.1,
      stroke.1,
      fill_source,
      solid_fill_source(lines).map(item => (item, placeholder)),
      gradient,
      (line_end(lines, "headEnd"), line_end(lines, "tailEnd")),
      image_fill,
    )
  })() catch {
    @failure.Failure(code~, message~, ..) if code == "unsupported-style" ||
      code == "protected-content" => {
      diagnostic = message
      (
        "",
        "",
        1.0,
        Preset("solid"),
        "flat",
        "round",
        8.0,
        1.0,
        1.0,
        None,
        None,
        None,
        (no_line_end(), no_line_end()),
        None,
      )
    }
    error => raise error
  }
  let (plain_paragraphs, body, limitation) = read_text(
    opc, cache, theme, chain, master, defaults, page_number, date_time, parts, media,
  ) catch {
    @failure.Failure(code~, message~, ..) if code == "unsupported-text" ||
      code == "unsupported-style" ||
      code == "unsupported-math" => {
      diagnostic = message
      (
        [],
        {
          left: 7.2,
          right: 7.2,
          top: 3.6,
          bottom: 3.6,
          anchor: "t",
          wrap: true,
          fit: "none",
          fontScale: None,
          lineSpaceReduction: 0,
          firstLastSpacing: false,
          clipHorizontal: false,
          clipVertical: false,
          columns: 1,
          columnGap: 0,
          rtlColumns: false,
          direction: "horz",
          rotation: 0,
          upright: false,
        },
        message,
      )
    }
    error => raise error
  }
  let table = if kind == "table" && geometry is Some(geometry) {
    read_drawing_table(
      opc, cache, source, theme, master, defaults, geometry, page_number, date_time,
      parts, media,
    ) catch {
      @failure.Failure(code~, message~, ..) if [
          "unsupported-table", "unsupported-text", "unsupported-style", "unsupported-math",
        ].contains(code) => {
        diagnostic = message
        None
      }
      error => raise error
    }
  } else {
    None
  }
  let chart = if kind == "chart" {
    Some(read_chart(opc, source, parts, theme)) catch {
      @failure.Failure(message~, ..) => {
        diagnostic = message
        None
      }
    }
  } else {
    None
  }
  if chart.map(c => c.native_pie is Some(_)).unwrap_or(false) {
    read_only = "Native circular chart appearance is read-only"
  }
  let paragraphs = table
    .map(table => {
      table.rows
      .map(row => {
        row.cells
        .filter(cell => cell.owner())
        .map(cell => cell.paragraphs)
        .flatten()
      })
      .flatten()
    })
    .unwrap_or(plain_paragraphs)
  text_reason = if kind == "chart" {
    "Edit chart text through chart data"
  } else if source.node.name == "cxnSp" {
    "Connectors do not have editable text"
  } else if limitation.is_empty() &&
    paragraphs.any(paragraph => paragraph.runs.any(run => run.math is Some(_))) {
    math_text_reason
  } else {
    limitation
  }
  let mut image = paint.13.map(value => value.0)
  let mut crop = paint.13.map(value => value.1).unwrap_or([0.0, 0.0, 0.0, 0.0])
  let mut opacity = paint.13.map(value => value.2).unwrap_or(1.0)
  let mut tile = paint.13.bind(value => value.3)
  let mut insets = paint.13
    .map(value => value.4)
    .unwrap_or([0.0, 0.0, 0.0, 0.0])
  if kind == "image" &&
    source.child("blipFill", uri=presentation_uri) is Some(blip_fill) {
    insets = read_image_insets(blip_fill) catch {
      @failure.Failure(message~, ..) => {
        diagnostic = message
        [0, 0, 0, 0]
      }
    }
    if blip_fill.child("blip") is Some(blip) {
      let embed = blip.node
        .attribute("embed", uri=relationship_uri)
        .unwrap_or("")
      let target = relationship_target(
        opc,
        source.tree.part,
        embed,
        relationship_uri + "/image",
        parts,
      )
      if target is Some(target) {
        let reason = cache.embedded_raster_reason(opc, target, parts, media)
        if reason.is_empty() {
          image = Some(target)
        } else {
          diagnostic = reason
        }
      } else {
        diagnostic = "Unsupported or external image"
      }
      opacity = image_opacity(blip) catch {
        @failure.Failure(message~, ..) => {
          diagnostic = message
          1.0
        }
      }
    } else {
      diagnostic = "Missing embedded image"
    }
    if blip_fill.child("srcRect") is Some(rect) {
      crop = read_image_crop(rect)
    }
    if blip_fill.child("tile") is Some(_) {
      try {
        let (key, source_crop, source_opacity, source_tile, source_insets) = read_shape_image(
          opc, cache, blip_fill, parts, media,
        )
        image = Some(key)
        crop = source_crop
        opacity = source_opacity
        tile = source_tile
        insets = source_insets
      } catch {
        @failure.Failure(code="unsupported-style", message~, ..) =>
          diagnostic = message
        error => raise error
      }
    }
  }
  if geometry is None {
    diagnostic = "Object bounds cannot be resolved"
  }
  if image is Some(_) &&
    tile is None &&
    geometry is Some(g) &&
    ![Some("0"), Some("false")].contains(
      effective_image_rotation_attribute(source, kind, paint.9),
    ) {
    check_image_crop_bounds(g.width, g.height, crop, insets~) catch {
      @failure.Failure(message~, ..) => diagnostic = message
    }
  }
  if !diagnostic.is_empty() {
    read_only = diagnostic
  }
  if !read_only.is_empty() {
    text_reason = read_only
  }
  let mut move_locked = false
  let mut size_locked = false
  for
    item in nv
    .map(item => item.tree.children.get(item.node.id).unwrap_or([]))
    .unwrap_or([]) {
    for lock in source.tree.children.get(item.id).unwrap_or([]) {
      if lock.name.has_suffix("Locks") {
        let position = flag(lock, "noMove")
        let size = flag(lock, "noResize")
        if position || size {
          if item.uri == presentation_uri &&
            item.name == "cNvPicPr" &&
            lock.uri == drawing_uri &&
            lock.name == "picLocks" {
            move_locked = move_locked || position
            size_locked = size_locked || size
          } else {
            move_locked = true
            size_locked = true
          }
        }
        if flag(lock, "noTextEdit") {
          text_reason = "Text is locked"
        }
      }
    }
  }
  let object : Object = {
    id: source.tree.part + "#" + id,
    parent: source.parent_group(),
    name,
    kind,
    source,
    hidden: ancestor_hidden || own_hidden,
    group_has_visible_member: false,
    geometry,
    default_placeholder_bounds,
    text_rect: None,
    preset,
    custom: custom_geometry,
    polyline,
    diagram_font: None,
    adjustments,
    fill: paint.0,
    gradient: paint.11,
    stroke: paint.1,
    line_width: paint.2,
    dash: paint.3,
    cap: paint.4,
    join: paint.5,
    miter: paint.6,
    ends: paint.12,
    fill_alpha: paint.7,
    stroke_alpha: paint.8,
    fill_source: paint.9,
    stroke_source: paint.10,
    image,
    media: read_media(opc, source, parts),
    tile,
    crop,
    insets,
    opacity,
    paragraphs,
    table,
    chart,
    metafile: None,
    shadow,
    body,
    read_only,
    text_reason,
    diagnostic,
  }
  let resolved = read_picture_metafile(
    opc, object, theme, parts, media, metafiles,
  ).with_shadow_image() catch {
    @failure.Failure(code~, message~, ..) if [
        "unsupported-style", "unsupported-image", "invalid-image",
      ].contains(code) =>
      {
        ..object,
        diagnostic: message,
        read_only: message,
        text_reason: message,
      }
    error => raise error
  }
  guard resolved.diagnostic.is_empty() &&
    (
      resolved.read_only.is_empty() ||
      resolved.read_only == "Group members are read-only"
    ) else {
    return resolved
  }
  let protection = if !reason.is_empty() {
    reason
  } else if move_locked || size_locked {
    if resolved.kind == "image" &&
      resolved.media is None &&
      resolved.parent.is_empty() &&
      move_locked != size_locked {
      if move_locked {
        PicturePositionLocked
      } else {
        PictureSizeLocked
      }
    } else {
      "Object transform is locked"
    }
  } else if !resolved.parent.is_empty() {
    "Group members are read-only"
  } else {
    ""
  }
  if protection == resolved.read_only {
    resolved
  } else {
    { ..resolved, read_only: protection, }
  }
}

///|
fn read_objects(
  opc : @opc.Package,
  cache : SourceCache,
  tree : Tree,
  parent_node : Int32,
  theme : Theme,
  layout : Tree?,
  master : Tree,
  defaults : Ref?,
  parent : @layout.Matrix,
  reason : String,
  depth : Int32,
  output : Array[Object],
  ids : Map[String, Bool],
  parts : Map[String, @xml.Document],
  page_number : String,
  date_time : DateTime?,
  media : Map[String, Bytes],
  metafiles : Map[String, @layout.Metafile],
  ancestor_hidden~ : Bool = false,
) -> Unit raise @failure.Failure {
  guard depth <= 16 else {
    @failure.reject("limit-exceeded", "Group depth exceeds 16")
  }
  for node in tree.children.get(parent_node).unwrap_or([]) {
    if ["nvGrpSpPr", "grpSpPr", "extLst"].contains(node.name) {
      continue
    }
    guard ids.length() < 4096 else {
      @failure.reject("limit-exceeded", "Slide objects exceed 4096")
    }
    let source : Ref = { tree, node, }
    let ph = placeholder(source)
    if !reason.is_empty() && ph is Some(_) {
      continue
    }
    let chain = [source]
    if ph is Some(ph) {
      if layout is Some(layout) && matching(layout, ph, false) is Some(item) {
        chain.push(item)
      }
      if tree.part != master.part &&
        matching(master, ph, true, allow_cross_type=true) is Some(item) {
        chain.push(item)
      }
    }
    let object = read_object(
      opc,
      cache,
      theme,
      chain,
      master,
      defaults,
      parent,
      reason,
      parts,
      page_number,
      date_time,
      media,
      metafiles~,
      ancestor_hidden~,
    )
    let object = read_ole_preview(opc, object, parts) catch {
      @failure.Failure(code~, message~, ..) if [
          "unsupported-image", "unsupported-style",
        ].contains(code) =>
        {
          ..object,
          diagnostic: message,
          read_only: message,
          text_reason: message,
        }
      error => raise error
    }
    guard !ids.contains(object.id) else {
      @failure.reject(
        "malformed-pptx",
        "Duplicate object identity",
        part=tree.part,
      )
    }
    ids[object.id] = true
    let preview = read_diagram_preview(
      opc, cache, object, theme, master, defaults, parts, page_number, date_time,
      media,
    ) catch {
      @failure.Failure(code="unsupported-style", message~, ..) =>
        Some([
          {
            ..object,
            diagnostic: message,
            read_only: message,
            text_reason: message,
          },
        ])
      error => raise error
    }
    if preview is Some(objects) {
      for item in objects {
        if item.id != object.id {
          guard ids.length() < 4096 && !ids.contains(item.id) else {
            @failure.reject(
              "limit-exceeded", "SmartArt preview objects exceed budget",
            )
          }
          ids[item.id] = true
        }
        output.push(item)
      }
    } else if object.kind == "group" && object.geometry is Some(geometry) {
      let first = output.length()
      read_objects(
        opc,
        cache,
        tree,
        node.id,
        theme,
        None,
        master,
        defaults,
        group_matrix(source, geometry),
        reason,
        depth + 1,
        output,
        ids,
        parts,
        page_number,
        date_time,
        media,
        metafiles,
        ancestor_hidden=object.hidden,
      )
      let problem = source.group_problem()
      let text_problem = if !problem.is_empty() {
        problem
      } else {
        source.group_text_reason()
      }
      if !text_problem.is_empty() {
        for i in first..<output.length() {
          output[i] = { ..output[i], text_reason: text_problem, }
        }
      }
      let blocked = if !object.read_only.is_empty() &&
        object.read_only != "Group members are read-only" {
        object.read_only
      } else if !problem.is_empty() {
        problem
      } else {
        output[first:]
        .iter()
        .find_first(child => {
          (!child.hidden && !child.diagnostic.is_empty()) ||
          child.read_only == "Object transform is locked"
        })
        .map(child => {
          if child.hidden || child.diagnostic.is_empty() {
            child.read_only
          } else {
            child.diagnostic
          }
        })
        .unwrap_or(object.read_only)
      }
      output.push({
        ..object,
        read_only: blocked,
        diagnostic: problem,
        text_reason: "Groups do not have a text frame",
      })
    } else {
      output.push(object)
    }
  }
}
