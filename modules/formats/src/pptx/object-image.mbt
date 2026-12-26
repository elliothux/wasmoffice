///|
fn valid_svg_payload(svg_bytes : Bytes) -> Bool {
  let len = svg_bytes.length()
  if len == 0 || len > 4194304 {
    return false
  }
  let mut found_svg = false
  for i in 0..<len {
    let b = svg_bytes[i]
    if b == b'\x00' {
      return false
    }
    if !found_svg && i + 3 < len && b == b'<' {
      let c1 = svg_bytes[i + 1]
      let c2 = svg_bytes[i + 2]
      let c3 = svg_bytes[i + 3]
      if (c1 == b's' || c1 == b'S') &&
        (c2 == b'v' || c2 == b'V') &&
        (c3 == b'g' || c3 == b'G') {
        found_svg = true
      }
    }
  }
  found_svg
}

///|
fn Session::write_image(
  self : Session,
  bytes : Bytes,
  placement : (Double, Double, Double, Double)?,
  fill~ : Bool = false,
  mode~ : String = "stretch",
  background~ : String? = None,
  background_format~ : (Array[Double], Double)? = None,
  background_insets~ : Array[Double]? = None,
  clip~ : (String, String, Bytes)? = None,
  external~ : (Int64, UInt32, String)? = None,
  svg~ : Bytes? = None,
) -> Json raise @failure.Failure {
  if svg is Some(svg_bytes) {
    guard valid_svg_payload(svg_bytes) else {
      @failure.reject("invalid-operation", "Invalid SVG image payload")
    }
  }
  let original = background
    .map(part => self.source_slide(part))
    .unwrap_or_else(() => self.current())
  let (old_crop, old_opacity, old_tile, old_insets) = if original.background
    is Picture(_, crop, opacity, tile, insets) {
    (crop, opacity, tile, insets)
  } else {
    ([0.0, 0.0, 0.0, 0.0], 1.0, None, [0.0, 0.0, 0.0, 0.0])
  }
  let insets = background_insets.unwrap_or(old_insets)
  let (crop, opacity) = background_format.unwrap_or((old_crop, old_opacity))
  if background is Some(_) {
    check_image_fill_mode(mode)
    let reason = self.background_reason(original)
    guard reason.is_empty() else {
      @failure.reject("protected-content", reason)
    }
  }
  let targets = if fill { self.image_fill_targets() } else { [] }
  let target = if placement is None && !fill && background is None {
    Some(
      if clip is Some(_) {
        self.selected_media_placeholder()
      } else {
        self.selected_image_replacement()
      },
    )
  } else {
    None
  }
  let (x, y, width, height) = placement.unwrap_or((0, 0, 1, 1))
  if placement is Some(_) {
    validate_object_box(x, y, width, height, false)
  }
  let (extension, content_type, pixel_width, pixel_height) = raster_image_info(
    bytes,
  )
  if target is Some(object) &&
    object.kind == "image" &&
    self.image_bytes(object.image.unwrap()) == bytes {
    return self.query()
  }
  if fill &&
    targets.all(object => {
      object.image is Some(key) &&
      self.image_bytes(key) == bytes &&
      (if object.tile is Some(_) { "tile" } else { "stretch" }) == mode &&
      object.source
      .child("spPr", uri=presentation_uri)
      .bind(p => p.child("blipFill"))
      is Some(_) &&
      !flag(object.source.node, "useBgFill")
    }) {
    return self.query()
  }
  let reuse = if background is Some(_) &&
    original.background is Picture(key, _, _, _, _) &&
    self.image_content(key) == bytes {
    Some(key)
  } else {
    None
  }
  if reuse is Some(_) &&
    background_image_source(original) is Some(_) &&
    crop == old_crop &&
    opacity == old_opacity &&
    insets == old_insets &&
    (if old_tile is Some(_) { "tile" } else { "stretch" }) == mode {
    return self.query()
  }
  let identity = if target is Some(object) {
    object.id[original.tree.part.length() + 1:].to_owned()
  } else if targets.get(0) is Some(object) {
    object.id[original.tree.part.length() + 1:].to_owned()
  } else if background is Some(_) {
    "Background"
  } else {
    self.next_object_identity()
  }
  let segments = self.main.part.split("/").map(s => s.to_owned()).to_array()
  ignore(segments.pop())
  let directory = if segments.is_empty() {
    ""
  } else {
    segments.join("/") + "/"
  }
  let mut sequence = 1
  let mut path = ""
  let mut link = ""
  let mut clip_path = ""
  let mut svg_path = ""
  let mut svg_link = ""
  let links = self.relationships()
  while true {
    path = reuse.unwrap_or(
      directory + "media/image\{identity}_\{sequence}.\{extension}",
    )
    link = "odImage\{identity}_\{sequence}"
    svg_path = directory + "media/image\{identity}_\{sequence}.svg"
    svg_link = "odSvg\{identity}_\{sequence}"
    clip_path = directory +
      "media/media\{identity}_\{sequence}." +
      clip
      .map(value => media_extension_for(value.0, value.1).unwrap())
      .unwrap_or("")
    if (
        reuse is Some(_) ||
        (
          !self.opc.names.contains(path.to_lower()) &&
          !self.media.contains(path) &&
          !self.parts.contains(path)
        )
      ) &&
      !links
      .iter()
      .any(rel => {
        rel.owner == original.tree.part &&
        [link, link + "Media", link + "Embedded", svg_link].contains(rel.id)
      }) &&
      (
        svg is None ||
        (
          !self.opc.names.contains(svg_path.to_lower()) &&
          !self.media.contains(svg_path) &&
          !self.parts.contains(svg_path)
        )
      ) &&
      (
        clip is None ||
        (
          !self.opc.names.contains(clip_path.to_lower()) &&
          !self.media.contains(clip_path) &&
          !self.parts.contains(clip_path)
        )
      ) {
      break
    }
    guard sequence < 16384 else {
      @failure.reject("limit-exceeded", "Image identities exhausted")
    }
    sequence += 1
  }
  let parts = self.parts.copy()
  let media = self.media.copy()
  if reuse is None {
    media[path] = bytes
  }
  if external is None && clip is Some((_, _, payload)) {
    media[clip_path] = payload
  }
  if svg is Some(svg_bytes) {
    media[svg_path] = svg_bytes
  }
  let created_parts : Map[String, @xml.Document] = Map([])
  let edits : Array[(String, @xml.Edit)] = []
  let reused_link = if reuse is Some(_) {
    links
    .iter()
    .find_first(r => {
      r.owner == original.tree.part &&
      r.target == path &&
      r.kind == relationship_uri + "/image" &&
      !r.external
    })
    .map(r => r.id)
  } else {
    None
  }
  if reused_link is Some(id) {
    link = id
  }
  if reused_link is None {
    let relations_path = relationship_part(original.tree.part)
    let relations = parts
      .get(relations_path)
      .unwrap_or_else(() => {
        if self.opc.names.contains(relations_path.to_lower()) {
          self.opc.xml(relations_path)
        } else {
          @xml.Document::parse(
            b"<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"/>",
            relations_path,
            self.budget.xml_depth,
            self.budget.entry_bytes,
          )
        }
      })
    let clip_links = clip
      .map(value => {
        "<Relationship xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\" Id=\"\{link}Media\" Type=\"\{relationship_uri}/\{value.0}\" Target=\"/\{xml_attribute(clip_path)}\"/><Relationship xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\" Id=\"\{link}Embedded\" Type=\"\{media_relationship_uri}\" Target=\"/\{xml_attribute(clip_path)}\"/>"
      })
      .unwrap_or("")
    let svg_rel = if svg is Some(_) {
      "<Relationship xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\" Id=\"\{svg_link}\" Type=\"\{relationship_uri}/image\" Target=\"/\{xml_attribute(svg_path)}\"/>"
    } else {
      ""
    }
    let (relations, edit) = relations.edit_source([
      insertion(
        relations.nodes()[0],
        "<Relationship xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\" Id=\"\{link}\" Type=\"\{relationship_uri}/image\" Target=\"/\{xml_attribute(path)}\"/>" +
        svg_rel +
        clip_links,
      ),
    ])
    parts[relations_path] = relations
    if !self.parts.contains(relations_path) &&
      !self.opc.names.contains(relations_path.to_lower()) {
      created_parts[relations_path] = relations
    } else {
      edits.push((relations_path, edit))
    }
  }
  if reuse is None {
    let types_path = "[Content_Types].xml"
    let types = parts
      .get(types_path)
      .unwrap_or_else(() => self.opc.xml(types_path))
    let clip_type = clip
      .map(value => {
        "<Override xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\" PartName=\"/\{xml_attribute(clip_path)}\" ContentType=\"\{value.1}\"/>"
      })
      .unwrap_or("")
    let svg_type = if svg is Some(_) {
      "<Override xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\" PartName=\"/\{xml_attribute(svg_path)}\" ContentType=\"image/svg+xml\"/>"
    } else {
      ""
    }
    let (types, edit) = types.edit_source([
      insertion(
        types.nodes()[0],
        "<Override xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\" PartName=\"/\{xml_attribute(path)}\" ContentType=\"\{content_type}\"/>" +
        svg_type +
        clip_type,
      ),
    ])
    parts[types_path] = types
    edits.push((types_path, edit))
  }
  let blip_markup = if svg is Some(_) {
    "<a:blip r:embed=\"\{link}\"><a:extLst><a:ext uri=\"{96DAC541-7B7A-43D3-8B79-37D633B846F1}\"><asvg:svgBlip xmlns:asvg=\"http://schemas.microsoft.com/office/drawing/2016/SVG/main\" r:embed=\"\{svg_link}\"/></a:ext></a:extLst></a:blip>"
  } else {
    "<a:blip r:embed=\"\{link}\"/>"
  }
  let markup = "<p:pic xmlns:p=\"\{presentation_uri}\" xmlns:a=\"\{drawing_uri}\" xmlns:r=\"\{relationship_uri}\"><p:nvPicPr><p:cNvPr id=\"\{identity}\" name=\"Picture \{identity}\"/><p:cNvPicPr><a:picLocks noChangeAspect=\"1\"/></p:cNvPicPr><p:nvPr/></p:nvPicPr><p:blipFill>\{blip_markup}<a:stretch><a:fillRect/></a:stretch></p:blipFill><p:spPr><a:xfrm><a:off x=\"\{(x * 12700).round().to_int64()}\" y=\"\{(y * 12700).round().to_int64()}\"/><a:ext cx=\"\{(width * 12700).round().to_int64()}\" cy=\"\{(height * 12700).round().to_int64()}\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></p:spPr></p:pic>"
  let markup = if clip is Some((kind, _, _)) {
    markup
    .replace_all(
      old="name=\"Picture \{identity}\"/>",
      new="name=\"\{kind} \{identity}\"><a:hlinkClick r:id=\"\" action=\"ppaction://media\"/></p:cNvPr>",
    )
    .replace_all(
      old="<p:nvPr/>",
      new="<p:nvPr><a:\{kind}File r:link=\"\{link}Media\"/><p:extLst><p:ext uri=\"\{media_extension_uri}\"><p14:media xmlns:p14=\"\{creation_uri}\" r:embed=\"\{link}Embedded\"/></p:ext></p:extLst></p:nvPr>",
    )
  } else {
    markup
  }
  let changes : Array[@xml.SourceChange] = []
  if background is Some(_) {
    if background_image_source(original) is Some(fill) {
      let blip = fill.child("blip").unwrap()
      let embed = blip.node.attributes
        .iter()
        .find_first(a => a.uri == relationship_uri && a.name == "embed")
        .unwrap()
      if embed.value != link {
        changes.push({
          node: blip.node.id,
          offset: embed.start - blip.node.start,
          length: embed.end - embed.start,
          xml: xml_attribute(link),
        })
      }
      if (if old_tile is Some(_) { "tile" } else { "stretch" }) != mode {
        changes.push(image_fill_mode_change(fill, mode))
      }
      if crop != old_crop {
        changes.push(image_crop_change(fill, crop))
      }
      if opacity != old_opacity {
        changes.push(
          image_opacity_change(blip, (opacity * 100000).round().to_int()),
        )
      }
      if insets != old_insets {
        changes.push(image_insets_change(fill, insets))
      }
    } else {
      changes.push(
        background_change(
          original,
          Some(
            image_fill_markup(
              link,
              opacity,
              crop,
              if mode == "tile" {
                Some(old_tile.unwrap_or(ImageTile::default()))
              } else {
                None
              },
              insets~,
            ),
          ),
        ),
      )
    }
  } else if fill {
    for object in targets {
      let properties = object.source
        .child("spPr", uri=presentation_uri)
        .unwrap()
      let crop = if object.image is Some(_) {
        object.crop
      } else {
        [0.0, 0.0, 0.0, 0.0]
      }
      if mode == "stretch" {
        let geometry = object.geometry.unwrap()
        check_image_crop_bounds(
          geometry.width,
          geometry.height,
          crop,
          insets=object.insets,
        )
      }
      changes.push(
        paint_child_change(
          properties,
          paint_fill(properties),
          image_fill_markup(
            link,
            object.fill_alpha,
            crop,
            if mode == "tile" {
              Some(object.tile.unwrap_or(ImageTile::default()))
            } else {
              None
            },
            insets=object.insets,
            rotation_attribute=object.image_rotation_attribute(),
          ),
          ["ln", "effectLst", "effectDag", "scene3d", "sp3d", "extLst"],
        ),
      )
      if flag(object.source.node, "useBgFill") {
        changes.push(attribute_change(object.source, "useBgFill", "0"))
      }
    }
  } else if target is Some(object) {
    if object.kind == "shape" {
      let change = placeholder_image_change(
        object, link, pixel_width, pixel_height,
      )
      changes.push(
        if clip is Some((kind, _, _)) {
          {
            ..change,
            xml: media_picture_markup(change.xml, kind, link, self.budget),
          }
        } else {
          change
        },
      )
    } else {
      let blip = object.source
        .child("blipFill", uri=presentation_uri)
        .unwrap()
        .child("blip")
        .unwrap()
      let embed = blip.node.attributes
        .iter()
        .find_first(a => a.uri == relationship_uri && a.name == "embed")
        .unwrap()
      changes.push({
        node: blip.node.id,
        offset: embed.start - blip.node.start,
        length: embed.end - embed.start,
        xml: link,
      })
      if blip.child("extLst") is Some(list) {
        for extension in blip.tree.children.get(list.node.id).unwrap_or([]) {
          if blip.tree.children.get(extension.id).unwrap_or([]) is [candidate] &&
            ["svgBlip", "imgProps"].contains(candidate.name) {
            changes.push({
              node: list.node.id,
              offset: extension.start - list.node.start,
              length: extension.end - extension.start,
              xml: "",
            })
          }
        }
      }
    }
  } else {
    changes.push(object_insertion(original.tree, markup))
  }
  let (document, edit) = original.tree.document.edit_source(changes)
  let candidate = read_slide(
    self.opc,
    self.main,
    self.cache,
    Tree::new(original.tree.part, document),
    index=self.source_index(original.tree.part),
    date_time=self.date_time,
    parts~,
    media=self.media,
  )
  edits.push((original.tree.part, edit))
  let id = original.tree.part + "#" + identity
  let after : Selection = if target is Some(_) || fill || background is Some(_) {
    self.selection
  } else {
    {
      ..self.selection,
      object: id,
      objects: [id],
      mode: "object",
      anchor: 0,
      focus: 0,
    }
  }
  let created_media : Map[String, Bytes] = Map([])
  if reuse is None {
    created_media[path] = bytes
  }
  if external is None && clip is Some((_, _, payload)) {
    created_media[clip_path] = payload
  }
  if svg is Some(svg_bytes) {
    created_media[svg_path] = svg_bytes
  }
  self.commit_page(
    candidate,
    edits,
    after,
    parts~,
    media~,
    created_parts~,
    created_media~,
    created_external=match external {
      Some((size, crc, _)) => Map([(clip_path, { size, crc, })])
      None => Map([])
    },
  )
  if target is None && !fill && background is None {
    self.object_sequence = number(identity, 0, 4294967295).to_int64() + 1L
  }
  self.query()
}

///|
/// Atomically replaces one picture or empty image placeholder by slide and object identity.
pub fn Session::replace_object_image(
  self : Session,
  revision : Int32,
  slide : String,
  object : String,
  bytes : Bytes,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  self.check_idle()
  let target_slide = self.source_slide(slide)
  guard target_slide.objects.iter().any(item => item.id == object) else {
    @failure.reject(
      "invalid-operation",
      "Presentation object not found on slide: " + object,
    )
  }
  let previous = self.selection
  let rev_before = self.revision
  self.selection = {
    slide: target_slide.tree.part,
    object,
    objects: [object],
    mode: "object",
    anchor: 0,
    focus: 0,
  }
  errdefer {
    self.selection = previous
  }
  let result = self.write_image(bytes, None)
  if self.revision == rev_before {
    self.selection = previous
    return self.query()
  }
  if !self.history.is_empty() {
    let last = self.history[self.history.length() - 1]
    self.history[self.history.length() - 1] = { ..last, before: previous, }
  }
  result
}
