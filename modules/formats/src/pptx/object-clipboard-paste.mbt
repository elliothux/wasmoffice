///|
/// Pastes detached native objects and their bounded resources as one source/resource history entry.
pub fn Session::paste_object_fragment(
  self : Session,
  revision : Int32,
  value : String,
  probe : @layout.TextProbe,
  profile : Map[String, String],
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  self.check_idle()
  let original = self.current()
  guard original.read_only.is_empty() else {
    @failure.reject("protected-content", original.read_only)
  }
  let fragment = read_object_fragment(value, self.budget)
  let (document, next) = copy_slide_objects(
    fragment.tree,
    original.tree.part,
    self.reserved_object_identities(),
    self.object_sequence,
    self.budget,
  )
  let before = fragment.tree.document
    .nodes()
    .filter(n => n.uri == presentation_uri && n.name == "cNvPr")
  let after = document
    .nodes()
    .filter(n => n.uri == presentation_uri && n.name == "cNvPr")
  let identities : Map[String, String] = Map([])
  for index, node in before {
    identities[source_identity(node.attribute("id").unwrap_or(""))] = source_identity(
      after[index].attribute("id").unwrap_or(""),
    )
  }
  let parts = self.parts.copy()
  let media = self.media.copy()
  let created : Map[String, @xml.Document] = Map([])
  let created_media : Map[String, Bytes] = Map([])
  let edits : Array[(String, @xml.Edit)] = []
  let links = self.relationships()
  let remap : Map[String, String] = Map([])
  let id = identities[fragment.active]
  let paths = self.main.part.split("/").map(s => s.to_owned()).to_array()
  ignore(paths.pop())
  let directory = if paths.is_empty() { "" } else { paths.join("/") + "/" }
  let reserved : Set[String] = Set(
    links.filter(r => r.owner == original.tree.part).map(r => r.id),
  )
  for resource in fragment.resources {
    if resource.media is Some(value) {
      remap[resource.id] = self.attach_clipboard_media(
        value, id, parts, media, created, created_media, edits, reserved,
      )
      continue
    }
    if resource.chart is Some(data) {
      remap[resource.id] = self.attach_clipboard_chart(
        data, id, parts, media, created, created_media, edits, reserved,
      )
      continue
    }
    if resource.style is Some(style) {
      let book = read_table_styles(self.opc, self.main, self.cache, parts)
      let identity = for sequence in 0..<=self.budget.entries {
        let value = document_guid(next + sequence.to_int64())
        if !book.styles.contains(value) {
          break value
        }
      } nobreak {
        @failure.reject("limit-exceeded", "Table style identities exhausted")
      }
      let (document, _) = style.tree.document.edit_source([
        attribute_change(style, "styleId", identity),
      ])
      let tree = Tree::new(style.tree.part, document)
      let styles = book.styles.copy()
      styles[identity] = { tree, node: document.nodes()[0], }
      self.table_style_resource(
        { ..book, styles, },
        identity,
        parts,
        created,
        edits,
      )
      remap[resource.id] = identity
      continue
    }
    if resource.image is None {
      remap[resource.id] = self.hyperlink_relationship(
        original.tree.part,
        "external",
        resource.target,
        links,
        parts,
        created,
        edits,
      )
      continue
    }
    let bytes = resource.image.unwrap()
    let (extension, content_type, _, _) = raster_image_info(
      bytes,
      embedded=true,
    )
    let mut sequence = 1
    let mut path = ""
    let mut link = ""
    while true {
      path = directory +
        "media/image" +
        id +
        "_clip" +
        sequence.to_string() +
        "." +
        extension
      link = "odObject" + id + "_" + sequence.to_string()
      if !self.opc.names.contains(path.to_lower()) &&
        !parts.contains(path) &&
        !media.contains(path) &&
        !reserved.contains(link) {
        break
      }
      sequence += 1
      guard sequence <= 16384 else {
        @failure.reject(
          "limit-exceeded", "Clipboard image identities exhausted",
        )
      }
    }
    reserved.insert(link)
    media[path] = bytes
    created_media[path] = bytes
    remap[resource.id] = link
    self.append_chart_xml(
      relationship_part(original.tree.part),
      "<Relationship xmlns='http://schemas.openxmlformats.org/package/2006/relationships' Id='\{link}' Type='\{relationship_uri}/image' Target='/\{xml_attribute(path)}'/>",
      parts,
      created,
      edits,
    )
    self.append_chart_xml(
      "[Content_Types].xml",
      "<Override xmlns='http://schemas.openxmlformats.org/package/2006/content-types' PartName='/\{xml_attribute(path)}' ContentType='\{content_type}'/>",
      parts,
      created,
      edits,
    )
  }
  let changes : Array[@xml.SourceChange] = []
  let copied_tree = Tree::new("clipboard", document)
  for node in document.nodes() {
    if node.uri == drawing_uri && node.name == "tableStyleId" {
      changes.push(
        clipboard_source_change(
          { tree: copied_tree, node, },
          "<a:tableStyleId xmlns:a='\{drawing_uri}'>\{remap[node.text.trim().to_owned()]}</a:tableStyleId>",
        ),
      )
    }
    for attr in node.attributes {
      if attr.uri == relationship_uri && !attr.value.is_empty() {
        changes.push({
          node: node.id,
          offset: attr.start - node.start,
          length: attr.end - attr.start,
          xml: remap[attr.value] +
          (if clipboard_media_reference(copied_tree, node, attr) &&
            attr.name == "link" {
            "File"
          } else {
            ""
          }),
        })
      }
    }
  }
  let bound = if changes.is_empty() {
    document
  } else {
    document.edit_source(changes).0
  }
  let tree = Tree::new(original.tree.part, bound)
  let markup = tree.children
    .get(bound.nodes()[0].id)
    .unwrap_or([])
    .map(node => tree.standalone_markup(bound, node.id))
    .join("")
  let insertion_changes = [object_insertion(original.tree, markup)]
  if fragment.resources.any(resource => resource.media is Some(_)) {
    let playback = read_media_nodes(original.tree)
    for node in document.nodes() {
      if node.uri != presentation_uri || node.name != "pic" {
        continue
      }
      let source = { tree: copied_tree, node, }
      let resource = document
        .nodes()
        .iter()
        .find_first(child => {
          child.start > node.start &&
          child.end < node.end &&
          child.attributes.any(attr => {
            clipboard_media_reference(copied_tree, child, attr)
          })
        })
        .bind(child => {
          child.attributes
          .iter()
          .find_first(attr => {
            clipboard_media_reference(copied_tree, child, attr)
          })
        })
        .bind(attr => {
          fragment.resources
          .iter()
          .find_first(resource => resource.id == attr.value)
        })
      if resource is Some({ media: Some(value), .. }) {
        playback[original.tree.part +
        "#" +
        clipboard_object_identity(source.tree, node)] = (
          value.kind,
          value.playback,
        )
      }
    }
    insertion_changes.push(
      self.animation_change(original, self.read_animations(original), playback),
    )
  }
  let (document, edit) = original.tree.document.edit_source(insertion_changes)
  let candidate = read_slide(
    self.opc,
    self.main,
    self.cache,
    Tree::new(original.tree.part, document),
    index=self.source_index(original.tree.part),
    parts~,
    date_time=self.date_time,
    media~,
  )
  let objects = fragment.selection.map(old => {
    original.tree.part + "#" + identities[old]
  })
  let all = identities
    .values()
    .map(id => original.tree.part + "#" + id)
    .to_array()
  let mut decoded = 0L
  for key in candidate.image_keys() {
    let (width, height) = if candidate.shadow(key) is Some(shadow) {
      let bounds = shadow.image.unwrap().bounds
      ((bounds.width * 2).to_int(), (bounds.height * 2).to_int())
    } else {
      let bytes = media.get(key).unwrap_or_else(() => self.image_content(key))
      let (_, _, width, height) = raster_image_info(bytes, embedded=true)
      (width, height)
    }
    decoded += width.to_int64() * height.to_int64() * 4
  }
  guard decoded <= 16777216L else {
    @failure.reject(
      "limit-exceeded", "Pasted slide images exceed decoded budget",
    )
  }
  for id in all {
    let object = candidate.object(id)
    check_clipboard_object(object)
    for paragraph in object.paragraphs {
      let tabs = read_paragraph_tabs(
        paragraph.source.child("pPr").map(p => [p]).unwrap_or([]),
      )
      guard tabs == paragraph.tabs else {
        @failure.reject(
          "protected-content", "Target inherited tabs prevent preserving copied object formatting",
        )
      }
    }
    if object.table is Some(_) {
      ignore(object.paint_table(probe, profile))
    } else if object.chart is Some(chart) {
      let geometry = object.geometry.unwrap()
      ignore(chart.paint(geometry.width, geometry.height, probe, profile))
    } else if object.kind != "group" {
      let (_, _, problem, _) = fit_text(
        object,
        object.geometry.unwrap(),
        probe,
        profile,
      )
      guard problem.is_empty() else {
        @failure.reject("layout-overflow", problem)
      }
    }
  }
  edits.push((original.tree.part, edit))
  self.commit_page(
    candidate,
    edits,
    {
      slide: original.tree.part,
      objects,
      object: original.tree.part + "#" + identities[fragment.active],
      mode: "object",
      anchor: 0,
      focus: 0,
    },
    parts~,
    media~,
    created_parts=created,
    created_media~,
    probe~,
    profile~,
  )
  self.object_sequence = next
  self.query()
}
