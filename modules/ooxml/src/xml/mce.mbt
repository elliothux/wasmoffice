///|
/// ECMA-376 Part 3 Markup Compatibility and Extensibility namespace URI.
pub const MCE_NAMESPACE_URI : String = "http://schemas.openxmlformats.org/markup-compatibility/2006"

///|
fn is_supported_uri(uri : String, supported_uris : Array[String]) -> Bool {
  let canonical = normalize_ooxml_uri(uri)
  for candidate in supported_uris {
    if candidate == uri || normalize_ooxml_uri(candidate) == canonical {
      return true
    }
  }
  false
}

///|
fn split_space_tokens(value : String) -> Array[String] {
  let tokens : Array[String] = []
  let mut start = -1
  for i in 0..<value.length() {
    if is_ws_cu(value[i]) {
      if start >= 0 {
        tokens.push(value[start:i].to_owned())
        start = -1
      }
    } else if start < 0 {
      start = i
    }
  }
  if start >= 0 {
    tokens.push(value[start:value.length()].to_owned())
  }
  tokens
}

///|
fn active_ignorable_uris(
  doc : XmlDocument,
  node_id : Int32,
) -> Map[String, Bool] raise @base.CoreError {
  let chain : Array[Int32] = []
  let mut curr = node_id
  while curr >= 0 {
    chain.push(curr)
    curr = doc.nodes[curr].parent
  }
  let ignorable : Map[String, Bool] = Map([])
  for i = chain.length() - 1; i >= 0; i = i - 1 {
    let nid = chain[i]
    let node = doc.nodes[nid]
    if node.attribute("Ignorable", uri=MCE_NAMESPACE_URI) is Some(val) {
      let bindings = doc.namespace_bindings(nid)
      for prefix in split_space_tokens(val) {
        if bindings.get(prefix) is Some(uri) {
          ignorable[normalize_ooxml_uri(uri)] = true
        }
      }
    }
  }
  ignorable
}

///|
fn active_process_content_targets(
  doc : XmlDocument,
  node_id : Int32,
) -> Array[(String, String)] raise @base.CoreError {
  let chain : Array[Int32] = []
  let mut curr = node_id
  while curr >= 0 {
    chain.push(curr)
    curr = doc.nodes[curr].parent
  }
  let targets : Array[(String, String)] = []
  for i = chain.length() - 1; i >= 0; i = i - 1 {
    let nid = chain[i]
    let node = doc.nodes[nid]
    if node.attribute("ProcessContent", uri=MCE_NAMESPACE_URI) is Some(val) {
      let bindings = doc.namespace_bindings(nid)
      for token in split_space_tokens(val) {
        if token.find(":") is Some(colon) {
          let prefix = token[:colon].to_owned()
          let local_name = token[colon + 1:].to_owned()
          if bindings.get(prefix) is Some(uri) {
            targets.push((normalize_ooxml_uri(uri), local_name))
          }
        }
      }
    }
  }
  targets
}

///|
/// Return whether element `node_id` is ignorable under active `mc:Ignorable` declarations
/// and is NOT understood via `supported_uris`.
pub fn is_ignorable_element(
  doc : XmlDocument,
  node_id : Int32,
  supported_uris : Array[String],
) -> Bool raise @base.CoreError {
  guard doc.nodes.get(node_id) is Some(node) else {
    raise @base.OutOfBounds(index=node_id, len=doc.nodes.length())
  }
  if node.namespace_uri.is_empty() ||
    is_supported_uri(node.namespace_uri, supported_uris) {
    return false
  }
  let ignorable = active_ignorable_uris(doc, node_id)
  ignorable.contains(normalize_ooxml_uri(node.namespace_uri))
}

///|
/// Return whether element `node_id` should have its children processed despite being ignorable
/// (via active `mc:ProcessContent` matching `prefix:local` or `prefix:*`).
pub fn should_process_content(
  doc : XmlDocument,
  node_id : Int32,
) -> Bool raise @base.CoreError {
  guard doc.nodes.get(node_id) is Some(node) else {
    raise @base.OutOfBounds(index=node_id, len=doc.nodes.length())
  }
  if node.namespace_uri.is_empty() {
    return false
  }
  let canonical = normalize_ooxml_uri(node.namespace_uri)
  for pair in active_process_content_targets(doc, node_id) {
    if pair.0 == canonical && (pair.1 == "*" || pair.1 == node.local_name) {
      return true
    }
  }
  false
}

///|
/// Return whether `attr` on `node_id` belongs to an `mc:Ignorable` unsupported namespace.
pub fn is_ignorable_attribute(
  doc : XmlDocument,
  node_id : Int32,
  attr : XmlAttribute,
  supported_uris : Array[String],
) -> Bool raise @base.CoreError {
  if attr.namespace_uri.is_empty() ||
    attr.namespace_uri == MCE_NAMESPACE_URI ||
    is_supported_uri(attr.namespace_uri, supported_uris) {
    return false
  }
  let ignorable = active_ignorable_uris(doc, node_id)
  ignorable.contains(normalize_ooxml_uri(attr.namespace_uri))
}

///|
/// Select the effective branch (`mc:Choice` or `mc:Fallback`) of an `mc:AlternateContent` node.
/// Returns the selected branch element ID without modifying raw XML source slices.
pub fn select_alternate_content_branch(
  doc : XmlDocument,
  alt_node_id : Int32,
  supported_uris : Array[String],
) -> Int32? raise @base.CoreError {
  guard doc.nodes.get(alt_node_id) is Some(alt) else {
    raise @base.OutOfBounds(index=alt_node_id, len=doc.nodes.length())
  }
  guard alt.namespace_uri == MCE_NAMESPACE_URI &&
    alt.local_name == "AlternateContent" else {
    return None
  }
  let mut fallback_id : Int32? = None
  for child_id in alt.children {
    let child = doc.nodes[child_id]
    if child.namespace_uri != MCE_NAMESPACE_URI {
      continue
    }
    if child.local_name == "Choice" {
      if child.attribute("Requires") is Some(req) {
        let prefixes = split_space_tokens(req)
        if !prefixes.is_empty() {
          let bindings = doc.namespace_bindings(child_id)
          let all_supported = prefixes
            .iter()
            .all(prefix => {
              match bindings.get(prefix) {
                Some(uri) => is_supported_uri(uri, supported_uris)
                None => false
              }
            })
          if all_supported {
            return Some(child_id)
          }
        }
      }
    } else if child.local_name == "Fallback" && fallback_id is None {
      fallback_id = Some(child_id)
    }
  }
  fallback_id
}

///|
fn collect_effective_children(
  doc : XmlDocument,
  parent_id : Int32,
  supported_uris : Array[String],
  out : Array[Int32],
) -> Unit raise @base.CoreError {
  let parent = doc.nodes[parent_id]
  for child_id in parent.children {
    let child = doc.nodes[child_id]
    if child.namespace_uri == MCE_NAMESPACE_URI &&
      child.local_name == "AlternateContent" {
      if select_alternate_content_branch(doc, child_id, supported_uris)
        is Some(branch_id) {
        collect_effective_children(doc, branch_id, supported_uris, out)
      }
    } else if is_ignorable_element(doc, child_id, supported_uris) {
      if should_process_content(doc, child_id) {
        collect_effective_children(doc, child_id, supported_uris, out)
      }
    } else {
      out.push(child_id)
    }
  }
}

///|
/// Enforce `mc:MustUnderstand` on element `node_id`, raising `ResourceViolation`
/// if any required prefix is unbound or resolves to a namespace outside `supported_uris`.
pub fn check_must_understand(
  doc : XmlDocument,
  node_id : Int32,
  supported_uris : Array[String],
) -> Unit raise @base.CoreError {
  guard doc.nodes.get(node_id) is Some(node) else {
    raise @base.OutOfBounds(index=node_id, len=doc.nodes.length())
  }
  guard node.attribute("MustUnderstand", uri=MCE_NAMESPACE_URI) is Some(val) else {
    return
  }
  let prefixes = split_space_tokens(val)
  if prefixes.is_empty() {
    return
  }
  let bindings = doc.namespace_bindings(node_id)
  for prefix in prefixes {
    match bindings.get(prefix) {
      Some(uri) =>
        if !is_supported_uri(uri, supported_uris) {
          raise @base.ResourceViolation(
            reason="unsupported mc:MustUnderstand namespace '\{uri}' (prefix '\{prefix}')",
            resource=None,
          )
        }
      None =>
        raise @base.ResourceViolation(
          reason="unbound mc:MustUnderstand prefix '\{prefix}'",
          resource=None,
        )
    }
  }
}

///|
/// Enforce `mc:MustUnderstand` across every element in `doc`.
pub fn check_document_must_understand(
  doc : XmlDocument,
  supported_uris : Array[String],
) -> Unit raise @base.CoreError {
  for node in doc.nodes {
    check_must_understand(doc, node.id, supported_uris)
  }
}

///|
/// Return the effective child element IDs of `parent_id` after applying MCE rules
/// (`mc:AlternateContent`, `mc:Ignorable`, and `mc:ProcessContent`).
pub fn effective_children(
  doc : XmlDocument,
  parent_id : Int32,
  supported_uris : Array[String],
) -> Array[Int32] raise @base.CoreError {
  guard doc.nodes.get(parent_id) is Some(_) else {
    raise @base.OutOfBounds(index=parent_id, len=doc.nodes.length())
  }
  let out : Array[Int32] = []
  collect_effective_children(doc, parent_id, supported_uris, out)
  out
}
