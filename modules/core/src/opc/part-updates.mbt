///|
/// A validated XML document or a raw replacement part.
pub(all) enum PartUpdate {
  XmlPart(@xml.Document)
  RawPart(Bytes)
}

///|
pub fn PartUpdate::bytes(self : PartUpdate) -> Bytes {
  match self {
    XmlPart(document) => document.bytes()
    RawPart(bytes) => bytes
  }
}

///|
fn PartUpdate::size(self : PartUpdate) -> Int64 {
  match self {
    XmlPart(document) => document.serialized_size()
    RawPart(bytes) => bytes.length().to_int64()
  }
}

///|
/// Checks archive and relationship budgets without encoding parsed XML payloads.
pub fn Package::validate_part_updates(
  self : Package,
  replacements : Map[String, PartUpdate],
  removed~ : Array[String] = [],
  payload_only~ : Bool = false,
) -> Unit raise @failure.Failure {
  let sizes = Map::from_iter(
    replacements.iter().map(pair => (pair.0, pair.1.size())),
  )
  if payload_only {
    self.validate_payload_budget(sizes, removed)
    return
  }
  let types = if !removed.is_empty() ||
    replacements
    .keys()
    .any(name => {
      let key = name.to_lower()
      metadata_part(key) || self.names.get(key) != Some(name)
    }) {
    let names = self.replacement_names(replacements.keys(), removed, [])
    ignore(self.archive.validate_change_sizes(sizes, removed~))
    let metadata : Map[String, Bytes] = Map([])
    for name, part in replacements {
      if metadata_part(name.to_lower()) {
        metadata[name] = part.bytes()
      }
    }
    self.replacement_metadata(names, metadata).0
  } else {
    self.validate_payload_budget(sizes, removed)
    self.types
  }
  for name, part in replacements {
    if part is RawPart(bytes) &&
      types.get(name.to_lower()) is Some(kind) &&
      (kind.has_suffix("+xml") || kind.has_suffix("/xml")) {
      ignore(
        @xml.Document::parse(
          bytes,
          name,
          self.budget.xml_depth,
          self.budget.entry_bytes,
        ),
      )
    }
  }
}
