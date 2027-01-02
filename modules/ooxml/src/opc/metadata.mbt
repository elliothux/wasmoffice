///|
const CONTENT_TYPES_NS : String = "http://schemas.openxmlformats.org/package/2006/content-types"

///|
const RELATIONSHIPS_NS : String = "http://schemas.openxmlformats.org/package/2006/relationships"

///|
const SIGNATURE_CONTENT_TYPE_PREFIX : String = "application/vnd.openxmlformats-package.digital-signature-"

///|
const SIGNATURE_REL_PREFIX : String = "http://schemas.openxmlformats.org/package/2006/relationships/digital-signature/"

///|
/// Immutable OPC relationship preserving original and canonicalized Strict/Transitional type URIs.
#derive(Debug, Eq)
pub struct Relationship {
  owner : String
  id : String
  kind : String
  canonical_kind : String
  target : String
  external : Bool
}

///|
/// Parsed `[Content_Types].xml` mapping table with source slice info for surgical updates.
priv struct ContentTypesTable {
  defaults : Map[String, String]
  overrides : Map[String, String]
  override_nodes : Map[String, (Int32, Int32, Int32, Int32)]
  doc : @xml.XmlDocument
}

///|
fn part_extension(name : String) -> String {
  match name.rev_find(".") {
    Some(idx) => {
      let slash = name.rev_find("/").unwrap_or(-1)
      if idx > slash && idx + 1 < name.length() {
        name[idx + 1:].to_owned().to_lower()
      } else {
        ""
      }
    }
    None => ""
  }
}

///|
fn parse_content_types(
  bytes : Bytes,
  budget : @base.Budget,
  cancel : @base.CancellationToken,
) -> ContentTypesTable raise @base.CoreError {
  let doc = @xml.XmlDocument::parse_bytes(bytes, budget~, cancel~)
  let root = doc.root()
  guard root.local_name == "Types" && root.namespace_uri == CONTENT_TYPES_NS else {
    raise @base.CorruptFormat(
      part="[Content_Types].xml",
      reason="invalid [Content_Types].xml root element",
    )
  }
  let defaults : Map[String, String] = Map([])
  let overrides : Map[String, String] = Map([])
  let override_nodes : Map[String, (Int32, Int32, Int32, Int32)] = Map([])
  for child_id in root.children {
    let node = doc.node(child_id).unwrap()
    guard node.namespace_uri == CONTENT_TYPES_NS else {
      raise @base.CorruptFormat(
        part="[Content_Types].xml",
        reason="invalid namespace in [Content_Types].xml",
      )
    }
    guard node.attribute("ContentType") is Some(ct) && !ct.is_empty() else {
      raise @base.CorruptFormat(
        part="[Content_Types].xml",
        reason="missing ContentType in [Content_Types].xml",
      )
    }
    if node.local_name == "Default" {
      guard node.attribute("Extension") is Some(ext) && !ext.is_empty() else {
        raise @base.CorruptFormat(
          part="[Content_Types].xml",
          reason="missing Extension in [Content_Types].xml",
        )
      }
      let key = ext.to_lower()
      guard !defaults.contains(key) else {
        raise @base.CorruptFormat(
          part="[Content_Types].xml",
          reason="duplicate Default extension in [Content_Types].xml: \{ext}",
        )
      }
      defaults[key] = ct
    } else if node.local_name == "Override" {
      guard node.attribute("PartName") is Some(part_name) &&
        part_name.has_prefix("/") else {
        raise @base.CorruptFormat(
          part="[Content_Types].xml",
          reason="invalid Override PartName in [Content_Types].xml",
        )
      }
      let key = normalize_part_name(part_name)
      guard !overrides.contains(key) else {
        raise @base.CorruptFormat(
          part="[Content_Types].xml",
          reason="duplicate Override PartName in [Content_Types].xml: \{part_name}",
        )
      }
      let ct_attr = node.find_attribute("ContentType").unwrap()
      overrides[key] = ct
      override_nodes[key] = (
        node.raw_start,
        node.raw_end,
        ct_attr.value_start,
        ct_attr.value_end,
      )
    } else {
      raise @base.CorruptFormat(
        part="[Content_Types].xml",
        reason="unknown element <\{node.qualified_name}> in [Content_Types].xml",
      )
    }
  }
  ContentTypesTable::{ defaults, overrides, override_nodes, doc, }
}

///|
fn ContentTypesTable::lookup(
  self : ContentTypesTable,
  part_name : String,
) -> String? {
  let key = part_name.to_lower()
  match self.overrides.get(key) {
    Some(ct) => Some(ct)
    None => self.defaults.get(part_extension(part_name))
  }
}

///|
fn patch_content_types_xml(
  table : ContentTypesTable,
  set_overrides : Array[(String, String)],
  removed_keys : Map[String, Bool],
) -> Bytes raise @base.CoreError {
  let patches : Array[@xml.XmlPatch] = []
  let removed_handled : Map[String, Bool] = Map([])
  for key, _ in removed_keys {
    if table.override_nodes.get(key) is Some((start, end, _, _)) {
      patches.push(@xml.XmlPatch::new(start~, end~, replacement=""))
      removed_handled[key] = true
    }
  }
  let inserts = StringBuilder()
  for pair in set_overrides {
    let (name, ct) = pair
    let key = name.to_lower()
    if table.override_nodes.get(key) is Some((_, _, val_start, val_end)) &&
      !removed_handled.contains(key) {
      patches.push(
        @xml.XmlPatch::new(
          start=val_start,
          end=val_end,
          replacement=@xml.escape_xml_attr(ct),
        ),
      )
    } else if table.defaults.get(part_extension(name)) != Some(ct) {
      let escaped_name = @xml.escape_xml_attr("/" + name)
      let escaped_ct = @xml.escape_xml_attr(ct)
      inserts.write_string(
        "<Override PartName=\"\{escaped_name}\" ContentType=\"\{escaped_ct}\"/>",
      )
    }
  }
  let insert_text = inserts.to_string()
  if !insert_text.is_empty() {
    let root = table.doc.root()
    if root.empty {
      patches.push(
        @xml.XmlPatch::new(
          start=root.raw_end - 2,
          end=root.raw_end,
          replacement=">" + insert_text + "</" + root.qualified_name + ">",
        ),
      )
    } else {
      patches.push(
        @xml.XmlPatch::new(
          start=root.closing_start,
          end=root.closing_start,
          replacement=insert_text,
        ),
      )
    }
  }
  let patched = @xml.apply_text_patches(table.doc.source(), patches)
  @utf8.encode(patched)
}

///|
fn parse_relationships(
  owner : String,
  rels_part_name : String,
  bytes : Bytes,
  budget : @base.Budget,
  cancel : @base.CancellationToken,
) -> (Array[Relationship], Bool) raise @base.CoreError {
  let doc = @xml.XmlDocument::parse_bytes(bytes, budget~, cancel~)
  let root = doc.root()
  guard root.local_name == "Relationships" &&
    root.namespace_uri == RELATIONSHIPS_NS else {
    raise @base.CorruptFormat(
      part=rels_part_name,
      reason="invalid Relationships root element in \{rels_part_name}",
    )
  }
  let links : Array[Relationship] = []
  let seen_ids : Map[String, Bool] = Map([])
  let mut has_sig = false
  for child_id in root.children {
    let node = doc.node(child_id).unwrap()
    guard node.local_name == "Relationship" &&
      node.namespace_uri == RELATIONSHIPS_NS else {
      raise @base.CorruptFormat(
        part=rels_part_name,
        reason="invalid Relationship element in \{rels_part_name}",
      )
    }
    guard node.attribute("Id") is Some(id) &&
      !id.is_empty() &&
      !seen_ids.contains(id) &&
      node.attribute("Type") is Some(kind) &&
      !kind.is_empty() &&
      node.attribute("Target") is Some(raw_target) else {
      raise @base.CorruptFormat(
        part=rels_part_name,
        reason="missing attribute or duplicate Id in \{rels_part_name}",
      )
    }
    seen_ids[id] = true
    let mode = node.attribute("TargetMode").unwrap_or("Internal")
    guard mode == "Internal" || mode == "External" else {
      raise @base.CorruptFormat(
        part=rels_part_name,
        reason="invalid TargetMode '\{mode}' in \{rels_part_name}",
      )
    }
    let external = mode == "External"
    let target = if external {
      raw_target
    } else {
      resolve_target(owner, raw_target)
    }
    let canonical_kind = @xml.normalize_ooxml_uri(kind)
    if canonical_kind.has_prefix(SIGNATURE_REL_PREFIX) {
      has_sig = true
    }
    links.push(Relationship::{
      owner,
      id,
      kind,
      canonical_kind,
      target,
      external,
    })
  }
  (links, has_sig)
}

///|
fn validate_relationships_against(
  rels_name : String,
  links : ReadOnlyArray[Relationship],
  resulting_names : Map[String, String],
) -> Unit raise @base.CoreError {
  for link in links {
    if link.external {
      continue
    }
    let key = link.target.to_lower()
    guard resulting_names.contains(key) else {
      raise @base.CorruptFormat(
        part=rels_name,
        reason="dangling internal relationship '\{link.id}' in \{rels_name} -> \{link.target}",
      )
    }
  }
}

///|
fn contains_signature_relationship(links : ReadOnlyArray[Relationship]) -> Bool {
  links.iter().any(link => link.canonical_kind.has_prefix(SIGNATURE_REL_PREFIX))
}

///|
fn is_signature_part_name(lower_name : String) -> Bool {
  lower_name.has_prefix("_xmlsignatures/")
}

///|
fn is_signature_content_type(ct : String) -> Bool {
  ct.has_prefix(SIGNATURE_CONTENT_TYPE_PREFIX)
}
