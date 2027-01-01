///|
/// Serialize an element's opening tag preserving namespace declarations and filtered attributes.
pub fn XmlDocument::build_opening_tag(
  self : XmlDocument,
  node_id : Int32,
  omit_attr_qnames~ : Array[String] = [],
  extra_attrs~ : Array[(String, String)] = [],
  include_namespaces~ : Bool = true,
  include_attrs~ : Bool = true,
  attr_filter~ : (XmlAttribute) -> Bool = _ => true,
) -> String raise @base.CoreError {
  guard self.nodes.get(node_id) is Some(node) else {
    raise @base.OutOfBounds(index=node_id, len=self.nodes.length())
  }
  let out = StringBuilder()
  out.write_char('<')
  out.write_string(node.qualified_name)
  if include_namespaces {
    for ns in node.namespaces {
      match ns.prefix {
        None => out.write_string(" xmlns=\"")
        Some(prefix) => {
          out.write_string(" xmlns:")
          out.write_string(prefix)
          out.write_string("=\"")
        }
      }
      out.write_string(escape_xml_attr(ns.uri))
      out.write_char('"')
    }
  }
  if include_attrs {
    for attr in node.attributes {
      if !omit_attr_qnames.contains(attr.qualified_name) && attr_filter(attr) {
        out.write_char(' ')
        out.write_string(attr.qualified_name)
        out.write_string("=\"")
        out.write_string(escape_xml_attr(attr.value))
        out.write_char('"')
      }
    }
  }
  for pair in extra_attrs {
    let (name, value) = pair
    out.write_char(' ')
    out.write_string(name)
    out.write_string("=\"")
    out.write_string(escape_xml_attr(value))
    out.write_char('"')
  }
  out.write_char('>')
  out.to_string()
}

///|
/// Serialize an element's closing tag (`</qname>`).
pub fn XmlDocument::build_closing_tag(
  self : XmlDocument,
  node_id : Int32,
) -> String raise @base.CoreError {
  guard self.nodes.get(node_id) is Some(node) else {
    raise @base.OutOfBounds(index=node_id, len=self.nodes.length())
  }
  "</" + node.qualified_name + ">"
}

///|
/// Resolve `(prefix_with_colon, extra_xmlns_attr)` for inserting a new child element
/// in `target_canonical_ns` under `parent_node_id`.
pub fn XmlDocument::resolve_tag_context(
  self : XmlDocument,
  parent_node_id : Int32,
  target_canonical_ns : String,
  preferred_ns_uri~ : String = "",
) -> (String, String) raise @base.CoreError {
  guard self.nodes.get(parent_node_id) is Some(parent_node) else {
    raise @base.OutOfBounds(index=parent_node_id, len=self.nodes.length())
  }
  let bindings = self.namespace_bindings(parent_node_id)
  let canonical_target = normalize_ooxml_uri(target_canonical_ns)
  // 1. Prefer the parent element's own prefix if it is still bound to the target namespace.
  if parent_node.canonical_namespace_uri() == canonical_target {
    let parent_key = parent_node.prefix.unwrap_or("")
    match bindings.get(parent_key) {
      Some(uri) if normalize_ooxml_uri(uri) == canonical_target =>
        return (if parent_key.is_empty() { "" } else { parent_key + ":" }, "")
      _ => ()
    }
  }
  // 2. Otherwise reuse the active default namespace if it matches.
  match bindings.get("") {
    Some(uri) if normalize_ooxml_uri(uri) == canonical_target => return ("", "")
    _ => ()
  }
  // 3. Otherwise reuse the alphabetically first bound non-`xml` prefix matching the target.
  let prefixes : Array[String] = []
  for prefix, _ in bindings {
    if !prefix.is_empty() && prefix != "xml" {
      prefixes.push(prefix)
    }
  }
  prefixes.sort()
  for prefix in prefixes {
    match bindings.get(prefix) {
      Some(uri) if normalize_ooxml_uri(uri) == canonical_target =>
        return ("\{prefix}:", "")
      _ => ()
    }
  }
  // 4. Target namespace is unbound or shadowed; re-declare it as the element's default namespace.
  let uri = if preferred_ns_uri.is_empty() {
    target_canonical_ns
  } else {
    preferred_ns_uri
  }
  ("", " xmlns=\"\{escape_xml_attr(uri)}\"")
}

///|
fn XmlDocument::parse_fragment_under_parent(
  self : XmlDocument,
  parent_node_id : Int32,
  fragment : String,
) -> XmlDocument raise @base.CoreError {
  let bindings = self.namespace_bindings(parent_node_id)
  let prefixes : Array[String] = []
  for prefix, _ in bindings {
    if prefix != "xml" {
      prefixes.push(prefix)
    }
  }
  prefixes.sort()
  let wrapped = StringBuilder()
  wrapped.write_string("<__wo_verify")
  for prefix in prefixes {
    let uri = bindings.get(prefix).unwrap()
    if prefix.is_empty() {
      wrapped.write_string(" xmlns=\"")
    } else {
      wrapped.write_string(" xmlns:")
      wrapped.write_string(prefix)
      wrapped.write_string("=\"")
    }
    wrapped.write_string(escape_xml_attr(uri))
    wrapped.write_char('"')
  }
  wrapped.write_char('>')
  wrapped.write_string(fragment)
  wrapped.write_string("</__wo_verify>")
  XmlDocument::parse_string(wrapped.to_string())
}

///|
/// Verify that `fragment` is well-formed XML under the namespace bindings visible at `parent_node_id`.
pub fn XmlDocument::verify_fragment_well_formed(
  self : XmlDocument,
  parent_node_id : Int32,
  fragment : String,
) -> Unit raise @base.CoreError {
  ignore(self.parse_fragment_under_parent(parent_node_id, fragment))
}

///|
/// Verify that `fragment` is well-formed XML under `parent_node_id` and that every
/// top-level child element resolves to `expected_canonical_ns`.
pub fn XmlDocument::verify_fragment_semantic(
  self : XmlDocument,
  parent_node_id : Int32,
  fragment : String,
  expected_canonical_ns~ : String,
) -> Unit raise @base.CoreError {
  let parsed = self.parse_fragment_under_parent(parent_node_id, fragment)
  let canonical_expected = normalize_ooxml_uri(expected_canonical_ns)
  let nodes = parsed.nodes()
  for cid in parsed.root().children {
    let child = nodes[cid]
    if child.canonical_namespace_uri() != canonical_expected {
      raise @base.InvalidTarget(
        reason="emitted XML element <\{child.qualified_name}> resolved to unexpected namespace '\{child.namespace_uri}' (expected canonical '\{canonical_expected}')",
      )
    }
  }
}
