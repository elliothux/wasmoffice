///|
/// Replace a picture's image resource while preserving its native frame and metadata.
pub fn Session::replace_picture(
  self : Session,
  revision : Int32,
  sheet : String,
  id : String,
  bytes : Bytes,
  probe : @layout.TextProbe,
  profile : Map[String, String],
  images? : @layout.Images,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  let current = self.sheets[self.sheet_index(sheet)]
  let reason = self.dimension_reason(current)
  guard reason.is_empty() else { @failure.reject("protected-content", reason) }
  let dimensions = self.resolved_dimensions(current, probe, profile)
  let picture = self
    .sheet_pictures(current, dimensions)
    .iter()
    .find_first(p => p.id == id)
    .unwrap_or_else(() => {
      @failure.reject("invalid-operation", "Worksheet picture no longer exists")
    })
  picture.check_change(false)
  let (part, mime, _, _) = self.new_picture_part(bytes)
  if self.picture_bytes(picture.media.unwrap()) == bytes {
    return self.query()
  }
  if images is Some(images) {
    ignore(images.get(picture_key(part)))
  }
  let parts = self.parts.copy()
  let created : Map[String, @xml.Document] = Map([])
  let edits : Array[(String, @xml.Edit)] = []
  let relation = self.attach_sheet_resource(
    picture.part,
    part,
    "image",
    mime,
    parts,
    created,
    edits,
  )
  let tree = picture.tree
  let fill = tree.picture_node(picture.source.id, "blipFill")
  let blip = tree.picture_node(fill.id, "blip", uri=picture_drawing_uri)
  let attribute = blip.attributes
    .iter()
    .find_first(a => {
      a.name == "embed" &&
      a.uri == relationship_uri[:relationship_uri.length() - 1].to_owned()
    })
    .unwrap()
  let changes : Array[@xml.SourceChange] = [
    {
      node: blip.id,
      offset: attribute.start - blip.start,
      length: attribute.end - attribute.start,
      xml: escaped_attribute(relation),
    },
  ]
  if tree.picture_child(blip.id, "extLst", uri=picture_drawing_uri)
    is Some(list) {
    for extension in tree.children.get(list.id).unwrap_or([]) {
      if tree.picture_svg_extension(extension) {
        changes.push({
          node: list.id,
          offset: extension.start - list.start,
          length: extension.end - extension.start,
          xml: "",
        })
      }
    }
  }
  let (document, edit) = tree.document.edit_source(changes)
  parts[picture.part] = document
  edits.push((picture.part, edit))
  let media = self.media.copy()
  media[part] = bytes
  let candidate = { ..self, parts, media, }
  ignore(candidate.sheet_pictures(current, dimensions))
  self.commit(
    self.sheets,
    self.workbook,
    self.calculation.unwrap(),
    edits,
    self.selection,
    parts~,
    created_parts=created,
    media~,
    added_media=Map([(part, bytes)]),
    drawing_selection=self.drawing_selection,
    font_context=Some((probe, profile.copy())),
  )
  self.query()
}
