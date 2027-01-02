///|
/// Logical part update applied during `OpcPackage::save_with_updates`.
#derive(Debug, Eq)
pub(all) enum PartUpdate {
  SetPart(name~ : String, bytes~ : Bytes, content_type~ : String?)
  DeletePart(name~ : String)
}

///|
/// Telemetry describing how `OpcPackage::save_with_updates` wrote the output archive.
#derive(Debug, Eq)
pub struct SaveMetrics {
  rewritten_parts : Int32
  passthrough_parts : Int32
  deleted_parts : Int32
  bytes_read : Int32
}

///|
/// Lazy OPC package layered over `ZipArchive`.
/// Opening parses only `[Content_Types].xml` and root `_rels/.rels`; all other parts load on demand.
struct OpcPackage {
  archive : @archive.ZipArchive
  budget : @base.Budget
  cancel : @base.CancellationToken
  names : Map[String, String]
  content_types : ContentTypesTable
  root_rels : ReadOnlyArray[Relationship]
  rels_cache : Map[String, ReadOnlyArray[Relationship]]
  parsed_parts_log : Array[String]
  signed : Bool
  mut all_rels_validated : Bool
}

///|
/// Lazily open an OPC package from an existing `ZipArchive`.
pub fn OpcPackage::open(
  archive : @archive.ZipArchive,
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> OpcPackage raise @base.CoreError {
  let active_budget = match budget {
    Some(b) => b
    None => archive.budget()
  }
  let active_cancel = match cancel {
    Some(c) => c
    None => @base.CancellationToken::new()
  }
  active_cancel.check()
  let names : Map[String, String] = Map([])
  let mut signed = false
  for entry_name in archive.entry_names() {
    if entry_name.has_suffix("/") {
      continue
    }
    let key = normalize_part_name(entry_name)
    guard !names.contains(key) else {
      raise @base.CorruptFormat(
        part=entry_name,
        reason="case-insensitive OPC part name collision: \{entry_name}",
      )
    }
    names[key] = entry_name
    if is_signature_part_name(key) {
      signed = true
    }
  }
  guard names.get("[content_types].xml") is Some(ct_actual) else {
    raise @base.CorruptFormat(
      part="[Content_Types].xml",
      reason="missing [Content_Types].xml in OPC package",
    )
  }
  let parsed_parts_log : Array[String] = []
  let ct_bytes = archive.read_entry(ct_actual, cancel=active_cancel)
  let content_types = parse_content_types(
    ct_bytes, active_budget, active_cancel,
  )
  parsed_parts_log.push(ct_actual)
  for _, ct in content_types.defaults {
    if is_signature_content_type(ct) {
      signed = true
    }
  }
  for _, ct in content_types.overrides {
    if is_signature_content_type(ct) {
      signed = true
    }
  }
  let rels_cache : Map[String, ReadOnlyArray[Relationship]] = Map([])
  let root_rels : ReadOnlyArray[Relationship] = match names.get("_rels/.rels") {
    Some(rels_actual) => {
      let rels_bytes = archive.read_entry(rels_actual, cancel=active_cancel)
      let (links, rel_sig) = parse_relationships(
        "", rels_actual, rels_bytes, active_budget, active_cancel,
      )
      parsed_parts_log.push(rels_actual)
      if rel_sig {
        signed = true
      }
      let frozen = ReadOnlyArray::from_array(links)
      validate_relationships_against(rels_actual, frozen, names)
      rels_cache[""] = frozen
      frozen
    }
    None => ReadOnlyArray::from_array([])
  }
  OpcPackage::{
    archive,
    budget: active_budget,
    cancel: active_cancel,
    names,
    content_types,
    root_rels,
    rels_cache,
    parsed_parts_log,
    signed,
    all_rels_validated: false,
  }
}

///|
/// Convenience helper opening an `OpcPackage` directly from a versioned `ByteSource`.
pub fn OpcPackage::open_source(
  source : @archive.ByteSource,
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> OpcPackage raise @base.CoreError {
  let archive = @archive.ZipArchive::open(source, budget?, cancel?)
  OpcPackage::open(archive, budget?, cancel?)
}

///|
/// Convenience helper opening an `OpcPackage` directly from immutable in-memory bytes.
pub fn OpcPackage::open_bytes(
  bytes : Bytes,
  source_id~ : String = "memory",
  source_version~ : UInt64 = 1UL,
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> OpcPackage raise @base.CoreError {
  let source = @archive.ByteSource::from_bytes(
    bytes,
    source_id~,
    source_version~,
  )
  OpcPackage::open_source(source, budget?, cancel?)
}

///|
/// Return the underlying `ZipArchive`.
pub fn OpcPackage::archive(self : OpcPackage) -> @archive.ZipArchive {
  self.archive
}

///|
/// Return all OPC part names (excluding 0-byte directory entries) in central-directory order.
pub fn OpcPackage::part_names(self : OpcPackage) -> Array[String] {
  self.archive.entry_names().filter(name => !name.has_suffix("/"))
}

///|
/// Return whether a part exists matching `name` case-insensitively.
pub fn OpcPackage::has_part(self : OpcPackage, name : String) -> Bool {
  let stripped = if name.has_prefix("/") { name[1:].to_owned() } else { name }
  self.names.contains(stripped.to_lower())
}

///|
/// Return the declared content type for `name`, if present.
pub fn OpcPackage::content_type(self : OpcPackage, name : String) -> String? {
  let stripped = if name.has_prefix("/") { name[1:].to_owned() } else { name }
  match self.names.get(stripped.to_lower()) {
    Some(actual) => self.content_types.lookup(actual)
    None => None
  }
}

///|
/// Return whether the package contains digital signature parts, types, or relationships.
pub fn OpcPackage::is_signed(self : OpcPackage) -> Bool {
  self.signed
}

///|
/// Return a snapshot copy of all XML parts parsed so far on this package.
pub fn OpcPackage::parsed_parts(self : OpcPackage) -> Array[String] {
  self.parsed_parts_log.copy()
}

///|
/// Return cumulative bytes read from the underlying `ByteSource`.
pub fn OpcPackage::bytes_read(self : OpcPackage) -> Int32 {
  self.archive.bytes_read()
}

///|
/// Read raw decoded bytes of `name` (case-insensitive lookup).
pub fn OpcPackage::read_part(
  self : OpcPackage,
  name : String,
) -> Bytes raise @base.CoreError {
  self.cancel.check()
  let key = normalize_part_name(name)
  guard self.names.get(key) is Some(actual) else {
    raise @base.InvalidTarget(reason="OPC part not found: \{name}")
  }
  self.archive.read_entry(actual, cancel=self.cancel)
}

///|
/// Read and parse an XML part on demand, recording it in `parsed_parts()`.
pub fn OpcPackage::read_xml(
  self : OpcPackage,
  name : String,
) -> @xml.XmlDocument raise @base.CoreError {
  self.cancel.check()
  let key = normalize_part_name(name)
  guard self.names.get(key) is Some(actual) else {
    raise @base.InvalidTarget(reason="OPC part not found: \{name}")
  }
  let bytes = self.archive.read_entry(actual, cancel=self.cancel)
  let doc = @xml.XmlDocument::parse_bytes(
    bytes,
    budget=self.budget,
    cancel=self.cancel,
  )
  self.parsed_parts_log.push(actual)
  doc
}

///|
/// Return root package relationships from `_rels/.rels`.
pub fn OpcPackage::root_relationships(
  self : OpcPackage,
) -> ReadOnlyArray[Relationship] {
  self.root_rels
}

///|
/// Lazily load and cache relationships for `owner` (`""` for root package).
pub fn OpcPackage::relationships_for(
  self : OpcPackage,
  owner : String,
) -> ReadOnlyArray[Relationship] raise @base.CoreError {
  self.cancel.check()
  let owner_key = if owner.is_empty() || owner == "/" {
    ""
  } else {
    normalize_part_name(owner)
  }
  if self.rels_cache.get(owner_key) is Some(cached) {
    return cached
  }
  let actual_owner = match self.names.get(owner_key) {
    Some(actual) => actual
    None =>
      raise @base.InvalidTarget(
        reason="OPC relationship owner not found: \{owner}",
      )
  }
  let rels_name = rels_path_for_part(actual_owner)
  let rels_key = rels_name.to_lower()
  guard self.names.get(rels_key) is Some(rels_actual) else {
    let empty : ReadOnlyArray[Relationship] = ReadOnlyArray::from_array([])
    self.rels_cache[owner_key] = empty
    return empty
  }
  let bytes = self.archive.read_entry(rels_actual, cancel=self.cancel)
  let (links, _) = parse_relationships(
    actual_owner,
    rels_actual,
    bytes,
    self.budget,
    self.cancel,
  )
  self.parsed_parts_log.push(rels_actual)
  let frozen = ReadOnlyArray::from_array(links)
  self.rels_cache[owner_key] = frozen
  frozen
}

///|
/// Validate integrity (relationships, content types, signatures, source version, budgets, cancellation)
/// BEFORE emitting a surgical ZIP archive where all unmodified parts pass through raw.
/// `SaveMetrics.bytes_read` reports delta bytes read during this save call.
pub fn OpcPackage::save_with_updates(
  self : OpcPackage,
  updates : Array[PartUpdate],
  cancel? : @base.CancellationToken,
) -> (Bytes, SaveMetrics) raise @base.CoreError {
  let active_cancel = match cancel {
    Some(c) => c
    None => self.cancel
  }
  active_cancel.check()
  guard !self.signed else {
    raise @base.PermissionDenied(
      permission=@base.Permission::EditContent,
      detail="signed OPC package cannot be modified without breaking signatures",
    )
  }
  self.archive.source().verify_version()
  let bytes_before = self.archive.bytes_read()
  let resulting_names : Map[String, String] = Map([])
  for key, actual in self.names {
    resulting_names[key] = actual
  }
  let seen_updates : Map[String, Bool] = Map([])
  let set_bytes : Map[String, Bytes] = Map([])
  let set_actual_name : Map[String, String] = Map([])
  let set_content_types : Array[(String, String)] = []
  let removed_keys : Map[String, Bool] = Map([])
  let mut has_deletion = false
  let mut has_new_part = false
  let mut has_modified_rels = false
  let mut explicit_content_types : Bytes? = None
  for update in updates {
    active_cancel.check()
    match update {
      SetPart(name~, bytes~, content_type~) => {
        let stripped = if name.has_prefix("/") {
          name[1:].to_owned()
        } else {
          name
        }
        let key = normalize_part_name(stripped)
        guard !seen_updates.contains(key) else {
          raise @base.InvalidTarget(
            reason="duplicate OPC update for part: \{name}",
          )
        }
        seen_updates[key] = true
        guard !is_signature_part_name(key) else {
          raise @base.PermissionDenied(
            permission=@base.Permission::EditContent,
            detail="cannot introduce digital signature part: \{name}",
          )
        }
        let canonical_name = match self.names.get(key) {
          Some(existing) => existing
          None => {
            has_new_part = true
            stripped
          }
        }
        if key.has_suffix(".rels") {
          has_modified_rels = true
        }
        resulting_names[key] = canonical_name
        set_bytes[key] = bytes
        set_actual_name[key] = canonical_name
        if key == "[content_types].xml" {
          explicit_content_types = Some(bytes)
        } else if content_type is Some(ct) {
          guard !is_signature_content_type(ct) else {
            raise @base.PermissionDenied(
              permission=@base.Permission::EditContent,
              detail="cannot introduce digital signature content type: \{ct}",
            )
          }
          set_content_types.push((canonical_name, ct))
        }
      }
      DeletePart(name~) => {
        let key = normalize_part_name(name)
        guard !seen_updates.contains(key) else {
          raise @base.InvalidTarget(
            reason="duplicate OPC update for part: \{name}",
          )
        }
        seen_updates[key] = true
        guard key != "[content_types].xml" else {
          raise @base.InvalidTarget(reason="cannot delete [Content_Types].xml")
        }
        guard self.names.contains(key) else {
          raise @base.InvalidTarget(
            reason="cannot delete missing OPC part: \{name}",
          )
        }
        resulting_names.remove(key)
        removed_keys[key] = true
        has_deletion = true
      }
    }
  }
  let mut final_ct_bytes = explicit_content_types
  let ct_table = match explicit_content_types {
    Some(raw) => parse_content_types(raw, self.budget, active_cancel)
    None =>
      if !set_content_types.is_empty() || has_deletion {
        let needs_patch = has_deletion ||
          set_content_types
          .iter()
          .any(pair => self.content_types.lookup(pair.0) != Some(pair.1))
        if needs_patch {
          let patched = patch_content_types_xml(
            self.content_types,
            set_content_types,
            removed_keys,
          )
          let parsed = parse_content_types(patched, self.budget, active_cancel)
          final_ct_bytes = Some(patched)
          parsed
        } else {
          self.content_types
        }
      } else {
        self.content_types
      }
  }
  for _, ct in ct_table.defaults {
    guard !is_signature_content_type(ct) else {
      raise @base.PermissionDenied(
        permission=@base.Permission::EditContent,
        detail="cannot introduce digital signature content type: \{ct}",
      )
    }
  }
  for _, ct in ct_table.overrides {
    guard !is_signature_content_type(ct) else {
      raise @base.PermissionDenied(
        permission=@base.Permission::EditContent,
        detail="cannot introduce digital signature content type: \{ct}",
      )
    }
  }
  for key, actual in resulting_names {
    if key == "[content_types].xml" {
      continue
    }
    guard ct_table.lookup(actual) is Some(_) else {
      raise @base.CorruptFormat(
        part=actual,
        reason="missing content type for OPC part: \{actual}",
      )
    }
  }
  for key, _ in ct_table.overrides {
    guard resulting_names.contains(key) else {
      raise @base.CorruptFormat(
        part="[Content_Types].xml",
        reason="dangling Override in [Content_Types].xml for missing part: \{key}",
      )
    }
  }
  let checked_rels_keys : Map[String, Bool] = Map([])
  // Validate all modified .rels parts and ensure their owners exist.
  for key, bytes in set_bytes {
    if !key.has_suffix(".rels") {
      continue
    }
    let rels_name = set_actual_name[key]
    guard owner_for_rels_path(rels_name) is Some(owner) else {
      raise @base.InvalidTarget(reason="invalid .rels path: \{rels_name}")
    }
    let actual_owner = if owner.is_empty() {
      ""
    } else {
      match resulting_names.get(owner.to_lower()) {
        Some(o) => o
        None =>
          raise @base.InvalidTarget(
            reason="missing owner part '\{owner}' for relationships part \{rels_name}",
          )
      }
    }
    let (links, has_sig) = parse_relationships(
      actual_owner,
      rels_name,
      bytes,
      self.budget,
      active_cancel,
    )
    guard !has_sig else {
      raise @base.PermissionDenied(
        permission=@base.Permission::EditContent,
        detail="cannot introduce digital signature relationship in \{rels_name}",
      )
    }
    validate_relationships_against(
      rels_name,
      ReadOnlyArray::from_array(links),
      resulting_names,
    )
    checked_rels_keys[key] = true
  }
  // Always validate root relationships and any cached relationships.
  if !checked_rels_keys.contains("_rels/.rels") &&
    resulting_names.contains("_rels/.rels") {
    validate_relationships_against(
      resulting_names["_rels/.rels"],
      self.root_rels,
      resulting_names,
    )
    checked_rels_keys["_rels/.rels"] = true
  }
  for owner_key, links in self.rels_cache {
    if owner_key.is_empty() {
      continue
    }
    if resulting_names.get(owner_key) is Some(actual_owner) {
      let rels_key = rels_path_for_part(actual_owner).to_lower()
      if !checked_rels_keys.contains(rels_key) &&
        resulting_names.contains(rels_key) {
        let rels_name = resulting_names[rels_key]
        guard !contains_signature_relationship(links) else {
          raise @base.PermissionDenied(
            permission=@base.Permission::EditContent,
            detail="digital signature relationship in \{rels_name} cannot be modified without breaking signatures",
          )
        }
        validate_relationships_against(rels_name, links, resulting_names)
        checked_rels_keys[rels_key] = true
      }
    }
  }
  // On deletion or before the baseline package's .rels graph has been verified,
  // validate every remaining .rels part so no dangling, orphaned, malformed, or signed link survives.
  if has_deletion || !self.all_rels_validated {
    for key, rels_name in resulting_names {
      if !key.has_suffix(".rels") || checked_rels_keys.contains(key) {
        continue
      }
      active_cancel.check()
      guard owner_for_rels_path(rels_name) is Some(owner) else {
        raise @base.InvalidTarget(reason="invalid .rels path: \{rels_name}")
      }
      let owner_key = owner.to_lower()
      let actual_owner = if owner.is_empty() {
        ""
      } else {
        match resulting_names.get(owner_key) {
          Some(o) => o
          None => {
            let reason = if has_deletion && self.names.contains(owner_key) {
              "orphaned relationships part \{rels_name}: owner '\{owner}' was deleted"
            } else {
              "orphaned relationships part \{rels_name}: missing owner '\{owner}'"
            }
            raise @base.CorruptFormat(part=rels_name, reason~)
          }
        }
      }
      let (links, has_sig) = match self.rels_cache.get(owner_key) {
        Some(cached) => (cached, contains_signature_relationship(cached))
        None => {
          let bytes = self.archive.read_entry(rels_name, cancel=active_cancel)
          let (parsed, sig) = parse_relationships(
            actual_owner,
            rels_name,
            bytes,
            self.budget,
            active_cancel,
          )
          self.parsed_parts_log.push(rels_name)
          (ReadOnlyArray::from_array(parsed), sig)
        }
      }
      guard !has_sig else {
        raise @base.PermissionDenied(
          permission=@base.Permission::EditContent,
          detail="digital signature relationship in \{rels_name} cannot be modified without breaking signatures",
        )
      }
      validate_relationships_against(rels_name, links, resulting_names)
      if !self.rels_cache.contains(owner_key) &&
        (owner_key.is_empty() || self.names.contains(owner_key)) {
        self.rels_cache[owner_key] = links
      }
      checked_rels_keys[key] = true
    }
    if !has_deletion && !has_new_part && !has_modified_rels {
      self.all_rels_validated = true
    }
  }
  let archive_patches : Array[@archive.ArchivePatch] = []
  for key, _ in removed_keys {
    let actual = self.names[key]
    archive_patches.push(@archive.ArchivePatch::Delete(name=actual))
  }
  if final_ct_bytes is Some(ct_bytes) {
    let ct_name = self.names["[content_types].xml"]
    archive_patches.push(
      @archive.ArchivePatch::Replace(name=ct_name, bytes=ct_bytes),
    )
  }
  for key, bytes in set_bytes {
    if key == "[content_types].xml" {
      continue
    }
    let name = set_actual_name[key]
    if self.names.contains(key) {
      archive_patches.push(@archive.ArchivePatch::Replace(name~, bytes~))
    } else {
      archive_patches.push(@archive.ArchivePatch::Add(name~, bytes~))
    }
  }
  let (out_bytes, write_metrics) = self.archive.save_surgical(
    archive_patches,
    cancel=active_cancel,
  )
  let bytes_read = self.archive.bytes_read() - bytes_before
  (
    out_bytes,
    SaveMetrics::{
      rewritten_parts: write_metrics.rewritten_entries,
      passthrough_parts: write_metrics.passthrough_entries,
      deleted_parts: write_metrics.deleted_entries,
      bytes_read,
    },
  )
}
