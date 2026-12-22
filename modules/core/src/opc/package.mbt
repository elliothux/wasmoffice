///|
#derive(ToJson(fields(kind(rename="type"))))
pub(all) struct Relationship {
  owner : String
  id : String
  kind : String
  target : String
  external : Bool
}

///|
pub extend Relationship with ToJson::{to_json}

///|
priv struct ReplacementMetadata {
  names : Array[String]
  sources : Map[String, Bytes]
  types : Map[String, String]
  links : ReadOnlyArray[Relationship]
}

///|
pub struct Package {
  archive : @archive.Package
  names : Map[String, String]
  types : Map[String, String]
  mut relationships : ReadOnlyArray[Relationship]
  priv relationships_by_owner : Map[String, ReadOnlyArray[Relationship]]
  priv mut updated_metadata : ReplacementMetadata?
  budget : @archive.Budget
  signed : Bool
  mut closed : Bool
}

///|
pub fn Package::open(
  bytes : Bytes,
  budget : @archive.Budget,
) -> Package raise @failure.Failure {
  let archive = @archive.Package::open(bytes, budget)
  errdefer archive.close()
  Package::open_archive(archive, budget)
}

///|
/// Opens OPC metadata from a stable random-access ZIP source.
pub fn Package::open_reader(
  size : Int64,
  read_at : (Int64, Int32) -> BytesView raise @failure.Failure,
  budget : @archive.Budget,
) -> Package raise @failure.Failure {
  let archive = @archive.Package::open_reader(size, read_at, budget)
  errdefer archive.close()
  Package::open_archive(archive, budget)
}

///|
/// Opens OPC metadata and takes ownership of the ZIP on success.
pub fn Package::open_archive(
  archive : @archive.Package,
  budget : @archive.Budget,
) -> Package raise @failure.Failure {
  let names : Map[String, String] = Map([])
  for name in archive.names() {
    if name.has_suffix("/") {
      continue
    }
    if name != "[Content_Types].xml" {
      part_name(name)
    }
    let key = name.to_lower()
    guard !names.contains(key) else {
      @failure.reject(
        "malformed-opc",
        "Part names collide ignoring case",
        part=name,
      )
    }
    names[key] = name
  }
  let (types, relationships, signed) = read_metadata(names, budget, name => {
    archive.read(name)
  })
  let owners : Map[String, Array[Relationship]] = Map([])
  for link in relationships {
    owners.get_or_init(link.owner, () => []).push(link)
  }
  {
    archive,
    names,
    types,
    relationships: ReadOnlyArray::from_array(relationships),
    relationships_by_owner: Map::from_iter(
      owners.iter().map(pair => (pair.0, ReadOnlyArray::from_array(pair.1))),
    ),
    updated_metadata: None,
    budget,
    signed,
    closed: false,
  }
}

///|
fn Package::check(self : Package) -> Unit raise @failure.Failure {
  guard !self.closed else {
    @failure.reject("closed-session", "OPC package is closed")
  }
}

///|
pub fn Package::relationships(
  self : Package,
  replacements~ : Map[String, Bytes] = Map([]),
  removed~ : Array[String] = [],
  declared~ : Array[String] = [],
) -> ReadOnlyArray[Relationship] raise @failure.Failure {
  self.check()
  if !removed.is_empty() ||
    !declared.is_empty() ||
    replacements.keys().any(name => self.changes_metadata(name)) {
    return self.checked_metadata(replacements, removed, declared).1
  }
  self.relationships
}

///|
/// Original relationships for a single owner, in package order.
pub fn Package::relationships_for(
  self : Package,
  owner : String,
) -> ReadOnlyArray[Relationship] raise @failure.Failure {
  self.check()
  self.relationships_by_owner
  .get(owner)
  .unwrap_or(ReadOnlyArray::from_array([]))
}

///|
/// Relationship metadata only needs reloading for metadata parts and new entries.
pub fn Package::changes_metadata(self : Package, name : String) -> Bool {
  let key = name.to_lower()
  metadata_part(key) || !self.names.contains(key)
}

///|
fn metadata_part(key : String) -> Bool {
  key == "[content_types].xml" || key.has_suffix(".rels")
}

///|
pub fn Package::content_type(
  self : Package,
  name : String,
) -> String? raise @failure.Failure {
  self.check()
  self.types.get(name.to_lower())
}

///|
pub fn Package::open_entry_stream(
  self : Package,
  name : String,
) -> @archive.EntryStream raise @failure.Failure {
  self.check()
  guard self.names.get(name.to_lower()) is Some(actual) else {
    @failure.reject("missing-part", "Part does not exist", part=name)
  }
  self.archive.open_entry_stream(actual)
}

///|
pub fn Package::entry_is_stored(
  self : Package,
  name : String,
) -> Bool raise @failure.Failure {
  self.check()
  guard self.names.get(name.to_lower()) is Some(actual) else {
    @failure.reject("missing-part", "Part does not exist", part=name)
  }
  self.archive.entry_is_stored(actual)
}

///|
pub fn Package::entry_identity(
  self : Package,
  name : String,
) -> @archive.EntryIdentity raise @failure.Failure {
  self.check()
  guard self.names.get(name.to_lower()) is Some(actual) else {
    @failure.reject("missing-part", "Part does not exist", part=name)
  }
  self.archive.entry_identity(actual)
}

///|
pub fn Package::open_entry_stream_at_offset(
  self : Package,
  name : String,
  offset : Int64,
) -> @archive.EntryStream raise @failure.Failure {
  self.check()
  guard self.names.get(name.to_lower()) is Some(actual) else {
    @failure.reject("missing-part", "Part does not exist", part=name)
  }
  self.archive.open_entry_stream_at_offset(actual, offset)
}

///|
pub fn Package::open_entry_stream_at_point(
  self : Package,
  name : String,
  point : @archive.InflatePoint,
) -> @archive.EntryStream raise @failure.Failure {
  self.check()
  guard self.names.get(name.to_lower()) is Some(actual) else {
    @failure.reject("missing-part", "Part does not exist", part=name)
  }
  self.archive.open_entry_stream_at_point(actual, point)
}

///|
pub fn Package::entry_size(
  self : Package,
  name : String,
) -> Int64 raise @failure.Failure {
  self.check()
  guard self.names.get(name.to_lower()) is Some(actual) else {
    @failure.reject("missing-part", "Part does not exist", part=name)
  }
  self.archive.entry_size(actual)
}

///|
pub fn Package::stored_span(
  self : Package,
  name : String,
) -> (Int64, Int64) raise @failure.Failure {
  self.check()
  guard self.names.get(name.to_lower()) is Some(actual) else {
    @failure.reject("missing-part", "Part does not exist", part=name)
  }
  self.archive.stored_span(actual)
}

///|
pub fn Package::read(
  self : Package,
  name : String,
) -> Bytes raise @failure.Failure {
  self.check()
  guard self.names.get(name.to_lower()) is Some(actual) else {
    @failure.reject("missing-part", "Part does not exist", part=name)
  }
  self.archive.read(actual)
}

///|
/// Resolves a part name and returns its decoded length and bounded reader.
pub fn Package::part_probe(
  self : Package,
  name : String,
) -> (Int64, (Int64, Int32) -> BytesView raise @failure.Failure) raise @failure.Failure {
  self.check()
  guard self.names.get(name.to_lower()) is Some(actual) else {
    @failure.reject("missing-part", "Part does not exist", part=name)
  }
  let (size, read_at) = self.archive.part_probe(actual)
  guard size <= self.budget.entry_bytes else {
    @failure.reject("limit-exceeded", "Entry decode budget exceeded", part=name)
  }
  (size, read_at)
}

///|
pub fn Package::xml(
  self : Package,
  name : String,
) -> @xml.Document raise @failure.Failure {
  @xml.Document::parse(
    self.read(name),
    name,
    self.budget.xml_depth,
    self.budget.entry_bytes,
  )
}

///|
pub fn Package::save(
  self : Package,
  replacements : Map[String, Bytes],
  removed~ : Array[String] = [],
) -> Bytes raise @failure.Failure {
  self.start_save(replacements, removed~).finish()
}

///|
pub fn Package::start_save(
  self : Package,
  replacements : Map[String, Bytes],
  removed~ : Array[String] = [],
) -> @archive.Writer raise @failure.Failure {
  self.validate_changes(replacements, removed~)
  self.archive.start_save(replacements, removed~)
}

///|
pub fn Package::start_stream(
  self : Package,
  replacements : Map[String, Bytes],
  removed~ : Array[String] = [],
  external~ : Map[String, (Int64, UInt32)] = Map([]),
  streamed~ : Map[String, @archive.StreamReplacement] = Map([]),
) -> @archive.StreamWriter raise @failure.Failure {
  // External and streamed payloads are not replacement bytes. Their names still
  // have to resolve content-type overrides and relationships before streaming.
  let declared = [..external.keys().to_array(), ..streamed.keys().to_array()]
  self.validate_changes(replacements, removed~, declared~)
  self.archive.start_stream(replacements, removed~, external~, streamed~)
}

///|
/// Reopen serialized output for test-time package and changed-XML verification.
pub fn Package::verify_output(
  self : Package,
  output : Bytes,
  replacements : Map[String, Bytes],
) -> Unit raise @failure.Failure {
  self.check()
  let candidate = Package::open(output, {
    ..self.budget,
    file_bytes: self.budget.output_bytes,
    retained_bytes: @archive.fit_budget_i32(self.budget.output_bytes),
  })
  defer candidate.close()
  candidate.validate_xml(replacements)
}

///|
pub fn Package::validate_changes(
  self : Package,
  replacements : Map[String, Bytes],
  removed~ : Array[String] = [],
  validated_xml~ : Set[String] = Set([]),
  declared~ : Array[String] = [],
) -> Unit raise @failure.Failure {
  let (types, _) = self.checked_metadata(replacements, removed, declared)
  for name, bytes in replacements {
    if validated_xml.contains(name) {
      continue
    }
    if types.get(name.to_lower()) is Some(kind) &&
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

///|
/// Checks ZIP budgets after a payload-only edit to previously validated parts.
fn Package::validate_payload_budget(
  self : Package,
  replacements : Map[String, Int64],
  removed : Array[String],
) -> Unit raise @failure.Failure {
  self.check()
  guard !self.signed else {
    @failure.reject(
      "unsupported-package", "Signed packages cannot be safely rewritten",
    )
  }
  ignore(self.archive.validate_change_sizes(replacements, removed~))
}

///|
fn Package::replacement_names(
  self : Package,
  replacements : Iter[String],
  removed : Array[String],
  declared : Array[String],
) -> Map[String, String] raise @failure.Failure {
  self.check()
  guard !self.signed else {
    @failure.reject(
      "unsupported-package", "Signed packages cannot be safely rewritten",
    )
  }
  let names : Map[String, String] = Map([])
  for key, name in self.names {
    if !removed.contains(name) {
      names[key] = name
    }
  }
  for name in replacements {
    if name != "[Content_Types].xml" {
      part_name(name)
    }
    let key = name.to_lower()
    guard !names.contains(key) || self.names.get(key) == Some(name) else {
      @failure.reject(
        "malformed-opc",
        "Part names collide ignoring case",
        part=name,
      )
    }
    names[key] = name
  }
  // Declared parts have no bytes in this map. Metadata still has to see them.
  for name in declared {
    if removed.contains(name) {
      continue
    }
    part_name(name)
    let key = name.to_lower()
    guard !names.contains(key) || names.get(key) == Some(name) else {
      @failure.reject(
        "malformed-opc",
        "Part names collide ignoring case",
        part=name,
      )
    }
    names[key] = name
  }
  names
}

///|
fn Package::checked_metadata(
  self : Package,
  replacements : Map[String, Bytes],
  removed : Array[String],
  declared : Array[String],
) -> (Map[String, String], ReadOnlyArray[Relationship]) raise @failure.Failure {
  let names = self.replacement_names(replacements.keys(), removed, declared)
  ignore(self.archive.validate_changes(replacements, removed~))
  if !removed.is_empty() ||
    !declared.is_empty() ||
    replacements.keys().any(name => self.changes_metadata(name)) {
    self.replacement_metadata(names, replacements)
  } else {
    (self.types, self.relationships)
  }
}

///|
fn Package::replacement_metadata(
  self : Package,
  names : Map[String, String],
  replacements : Map[String, Bytes],
) -> (Map[String, String], ReadOnlyArray[Relationship]) raise @failure.Failure {
  // Relationship order follows part order. Payload changes only affect the
  // graph when they change a part name, a relationship part or the type table.
  let ordered_names = names.values().to_array()
  let sources : Map[String, Bytes] = Map([])
  for name, bytes in replacements {
    if metadata_part(name.to_lower()) {
      sources[name] = bytes
    }
  }
  if self.updated_metadata is Some(previous) &&
    previous.names == ordered_names &&
    previous.sources == sources {
    return (previous.types, previous.links)
  }
  let (types, relationships, signed) = read_metadata(names, self.budget, name => {
    match replacements.get(name) {
      Some(bytes) => bytes
      None => self.read(name)
    }
  })
  guard !signed else {
    @failure.reject("unsupported-package", "Cannot introduce signature parts")
  }
  let links = ReadOnlyArray::from_array(relationships)
  self.updated_metadata = Some({ names: ordered_names, sources, types, links, })
  (types, links)
}

///|
fn Package::validate_xml(
  self : Package,
  changed : Map[String, Bytes],
) -> Unit raise @failure.Failure {
  guard !self.signed else {
    @failure.reject("unsupported-package", "Cannot introduce signature parts")
  }
  for name, _ in changed {
    if self.content_type(name) is Some(kind) &&
      (kind.has_suffix("+xml") || kind.has_suffix("/xml")) {
      ignore(self.xml(name))
    }
  }
}

///|
/// Creates and validates an OPC package from its explicit parts.
pub fn Package::create(
  parts : Map[String, Bytes],
  budget : @archive.Budget,
) -> Package raise @failure.Failure {
  let archive = @archive.Package::create(parts, budget)
  defer archive.close()
  let candidate = Package::open(archive.save(Map([])), budget)
  errdefer candidate.close()
  candidate.validate_xml(parts)
  candidate
}

///|
pub fn Package::decoded_bytes(self : Package) -> Int32 raise @failure.Failure {
  self.archive.decoded_bytes()
}

///|
pub fn Package::close(self : Package) -> Unit {
  self.closed = true
  self.updated_metadata = None
  self.archive.close()
  self.names.clear()
  self.types.clear()
  self.relationships_by_owner.clear()
  self.relationships = ReadOnlyArray::from_array([])
}
