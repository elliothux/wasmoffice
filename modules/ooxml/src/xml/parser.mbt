///|
const XML_NS_URI : String = "http://www.w3.org/XML/1998/namespace"

///|
const XMLNS_NS_URI : String = "http://www.w3.org/2000/xmlns/"

///|
const DEFAULT_MAX_XML_DEPTH : Int32 = 128

///|
/// Immutable attribute preserving decoded value and exact source value offsets.
#derive(Debug, Eq)
pub struct XmlAttribute {
  prefix : String?
  local_name : String
  qualified_name : String
  namespace_uri : String
  value : String
  name_start : Int32
  name_end : Int32
  value_start : Int32
  value_end : Int32
}

///|
/// Immutable XML namespace declaration captured on an element.
#derive(Debug, Eq)
pub struct XmlNamespaceDecl {
  prefix : String?
  uri : String
}

///|
/// Immutable XML element node recording exact UTF-16 source offsets into `XmlDocument::source()`.
#derive(Debug, Eq)
pub struct XmlNode {
  id : Int32
  parent : Int32
  prefix : String?
  local_name : String
  qualified_name : String
  namespace_uri : String
  raw_start : Int32
  opening_end : Int32
  closing_start : Int32
  raw_end : Int32
  empty : Bool
  text : String
  text_spans : ReadOnlyArray[(Int32, Int32)]
  attributes : ReadOnlyArray[XmlAttribute]
  namespaces : ReadOnlyArray[XmlNamespaceDecl]
  children : ReadOnlyArray[Int32]
}

///|
/// Look up an attribute by local name and optional namespace URI.
pub fn XmlNode::attribute(
  self : XmlNode,
  local_name : String,
  uri~ : String = "",
) -> String? {
  for attr in self.attributes {
    if attr.local_name == local_name && attr.namespace_uri == uri {
      return Some(attr.value)
    }
  }
  None
}

///|
/// Look up an attribute record by local name and optional namespace URI.
pub fn XmlNode::find_attribute(
  self : XmlNode,
  local_name : String,
  uri~ : String = "",
) -> XmlAttribute? {
  for attr in self.attributes {
    if attr.local_name == local_name && attr.namespace_uri == uri {
      return Some(attr)
    }
  }
  None
}

///|
/// Lightweight immutable XML tree preserving exact source text slices.
struct XmlDocument {
  source : String
  encoding : XmlEncoding
  declaration_end : Int32
  nodes : ReadOnlyArray[XmlNode]
}

///|
fn is_ws_cu(cu : UInt16) -> Bool {
  cu == ' ' || cu == '\t' || cu == '\r' || cu == '\n'
}

///|
fn is_name_start_char(ch : Char) -> Bool {
  let c = ch.to_int()
  ch == ':' ||
  ch == '_' ||
  (c >= 0x41 && c <= 0x5a) ||
  (c >= 0x61 && c <= 0x7a) ||
  (c >= 0xc0 && c <= 0xd6) ||
  (c >= 0xd8 && c <= 0xf6) ||
  (c >= 0xf8 && c <= 0x2ff) ||
  (c >= 0x370 && c <= 0x37d) ||
  (c >= 0x37f && c <= 0x1fff) ||
  (c >= 0x200c && c <= 0x200d) ||
  (c >= 0x2070 && c <= 0x218f) ||
  (c >= 0x2c00 && c <= 0x2fef) ||
  (c >= 0x3001 && c <= 0xd7ff) ||
  (c >= 0xf900 && c <= 0xfdcf) ||
  (c >= 0xfdf0 && c <= 0xfffd) ||
  (c >= 0x10000 && c <= 0xeffff)
}

///|
fn is_name_char(ch : Char) -> Bool {
  let c = ch.to_int()
  is_name_start_char(ch) ||
  ch == '-' ||
  ch == '.' ||
  (c >= 0x30 && c <= 0x39) ||
  c == 0xb7 ||
  (c >= 0x0300 && c <= 0x036f) ||
  (c >= 0x203f && c <= 0x2040)
}

///|
fn split_qname(qname : String) -> (String?, String) raise @base.CoreError {
  match qname.find(":") {
    None => (None, qname)
    Some(idx) => {
      let prefix = qname[:idx].to_owned()
      let local_name = qname[idx + 1:].to_owned()
      guard !prefix.is_empty() &&
        !local_name.is_empty() &&
        !local_name.contains(":") else {
        raise @base.CorruptFormat(
          part="xml",
          reason="invalid qualified XML name: \{qname}",
        )
      }
      (Some(prefix), local_name)
    }
  }
}

///|
priv struct MutableNode {
  id : Int32
  parent : Int32
  prefix : String?
  local_name : String
  qualified_name : String
  namespace_uri : String
  raw_start : Int32
  opening_end : Int32
  mut closing_start : Int32
  mut raw_end : Int32
  empty : Bool
  text : StringBuilder
  text_spans : Array[(Int32, Int32)]
  attributes : Array[XmlAttribute]
  namespaces : Array[XmlNamespaceDecl]
  children : Array[Int32]
}

///|
priv struct ParserState {
  source : String
  len : Int32
  mut pos : Int32
  nodes : Array[MutableNode]
  stack : Array[Int32]
  ns_scopes : Array[Map[String, String]]
  max_depth : Int32
  max_nodes : Int32
  cancel : @base.CancellationToken
}

///|
fn ParserState::skip_ws(self : ParserState) -> Unit {
  while self.pos < self.len && is_ws_cu(self.source[self.pos]) {
    self.pos += 1
  }
}

///|
fn ParserState::starts_with(self : ParserState, lit : String) -> Bool {
  let n = lit.length()
  if self.pos + n > self.len {
    return false
  }
  for i in 0..<n {
    if self.source[self.pos + i] != lit[i] {
      return false
    }
  }
  true
}

///|
fn ParserState::read_name(self : ParserState) -> String raise @base.CoreError {
  let start = self.pos
  guard self.pos < self.len else {
    raise @base.CorruptFormat(
      part="xml",
      reason="unexpected EOF while reading XML name",
    )
  }
  let first = match self.source.get_char(self.pos) {
    Some(ch) => ch
    None =>
      raise @base.CorruptFormat(
        part="xml",
        reason="invalid UTF-16 sequence in XML name",
      )
  }
  guard is_name_start_char(first) else {
    raise @base.CorruptFormat(
      part="xml",
      reason="invalid XML name start at offset \{self.pos}",
    )
  }
  self.pos += if first.to_int() > 0xffff { 2 } else { 1 }
  while self.pos < self.len {
    let ch = match self.source.get_char(self.pos) {
      Some(c) => c
      None =>
        raise @base.CorruptFormat(
          part="xml",
          reason="invalid UTF-16 sequence in XML name",
        )
    }
    if !is_name_char(ch) {
      break
    }
    self.pos += if ch.to_int() > 0xffff { 2 } else { 1 }
  }
  self.source[start:self.pos].to_owned()
}

///|
fn ParserState::resolve_ns(
  self : ParserState,
  prefix : String?,
  is_attr : Bool,
) -> String raise @base.CoreError {
  match prefix {
    None => {
      if is_attr {
        return ""
      }
      for i = self.ns_scopes.length() - 1; i >= 0; i = i - 1 {
        if self.ns_scopes[i].get("") is Some(uri) {
          return uri
        }
      }
      ""
    }
    Some("xml") => XML_NS_URI
    Some("xmlns") => XMLNS_NS_URI
    Some(p) => {
      for i = self.ns_scopes.length() - 1; i >= 0; i = i - 1 {
        if self.ns_scopes[i].get(p) is Some(uri) {
          guard !uri.is_empty() else { break }
          return uri
        }
      }
      raise @base.CorruptFormat(
        part="xml",
        reason="unbound XML namespace prefix: \{p}",
      )
    }
  }
}

///|
fn ParserState::skip_comment(self : ParserState) -> Unit raise @base.CoreError {
  self.pos += 4
  let start = self.pos
  while self.pos + 2 < self.len {
    if (self.pos & 255) == 0 {
      self.cancel.check()
    }
    if self.source[self.pos] == '-' && self.source[self.pos + 1] == '-' {
      guard self.source[self.pos + 2] == '>' else {
        raise @base.CorruptFormat(
          part="xml",
          reason="XML comment contains '--' before closing '-->' at offset \{start}",
        )
      }
      self.pos += 3
      return
    }
    self.pos += 1
  }
  raise @base.CorruptFormat(part="xml", reason="unterminated XML comment")
}

///|
fn ParserState::skip_pi(
  self : ParserState,
  allow_xml_decl : Bool,
) -> Int32? raise @base.CoreError {
  let start = self.pos
  self.pos += 2
  let target = self.read_name()
  if target.to_lower() == "xml" {
    guard allow_xml_decl && target == "xml" else {
      raise @base.CorruptFormat(
        part="xml",
        reason="misplaced or invalid XML declaration at offset \{start}",
      )
    }
  } else {
    guard !target.contains(":") else {
      raise @base.CorruptFormat(
        part="xml",
        reason="colon in XML processing instruction target: \{target}",
      )
    }
  }
  if self.pos < self.len && !is_ws_cu(self.source[self.pos]) {
    guard self.starts_with("?>") else {
      raise @base.CorruptFormat(
        part="xml",
        reason="expected whitespace or '?>' in XML PI at offset \{start}",
      )
    }
    self.pos += 2
    if allow_xml_decl && target == "xml" {
      raise @base.CorruptFormat(
        part="xml",
        reason="XML declaration requires version attribute",
      )
    }
    return None
  }
  let body_start = self.pos
  while self.pos + 1 < self.len {
    if (self.pos & 255) == 0 {
      self.cancel.check()
    }
    if self.source[self.pos] == '?' && self.source[self.pos + 1] == '>' {
      let body = self.source[body_start:self.pos].to_owned()
      self.pos += 2
      if allow_xml_decl && target == "xml" {
        validate_xml_decl(body)
        return Some(self.pos)
      }
      return None
    }
    self.pos += 1
  }
  raise @base.CorruptFormat(
    part="xml",
    reason="unterminated XML processing instruction",
  )
}

///|
fn validate_xml_decl(body : String) -> Unit raise @base.CoreError {
  guard !body.contains("&") else {
    raise @base.CorruptFormat(
      part="xml",
      reason="entity reference not allowed in XML declaration",
    )
  }
  let attrs : Array[(String, String)] = []
  let mut i = 0
  let len = body.length()
  while i < len {
    while i < len && is_ws_cu(body[i]) {
      i += 1
    }
    if i >= len {
      break
    }
    let name_start = i
    while i < len && !is_ws_cu(body[i]) && body[i] != '=' {
      i += 1
    }
    let name = body[name_start:i].to_owned()
    while i < len && is_ws_cu(body[i]) {
      i += 1
    }
    guard i < len && body[i] == '=' else {
      raise @base.CorruptFormat(
        part="xml",
        reason="malformed XML declaration attribute",
      )
    }
    i += 1
    while i < len && is_ws_cu(body[i]) {
      i += 1
    }
    guard i < len && (body[i] == '"' || body[i] == '\'') else {
      raise @base.CorruptFormat(
        part="xml",
        reason="missing quote in XML declaration",
      )
    }
    let q = body[i]
    i += 1
    let val_start = i
    while i < len && body[i] != q {
      i += 1
    }
    guard i < len else {
      raise @base.CorruptFormat(
        part="xml",
        reason="unterminated quote in XML declaration",
      )
    }
    let val = body[val_start:i].to_owned()
    i += 1
    attrs.push((name, val))
  }
  guard !attrs.is_empty() && attrs[0].0 == "version" else {
    raise @base.CorruptFormat(
      part="xml",
      reason="XML declaration must start with version",
    )
  }
  guard attrs[0].1 == "1.0" else {
    raise @base.UnsupportedConstruct(reason="only XML 1.0 is supported")
  }
  let mut seen_standalone = false
  for idx in 1..<attrs.length() {
    let (k, v) = attrs[idx]
    if k == "encoding" && idx == 1 && !v.is_empty() {
      continue
    } else if k == "standalone" && (v == "yes" || v == "no") && !seen_standalone {
      seen_standalone = true
    } else {
      raise @base.CorruptFormat(
        part="xml",
        reason="invalid XML declaration attribute: \{k}",
      )
    }
  }
}

///|
fn ParserState::parse_start_or_empty(
  self : ParserState,
) -> Unit raise @base.CoreError {
  self.cancel.check()
  let raw_start = self.pos
  self.pos += 1
  let qname = self.read_name()
  let (prefix, local_name) = split_qname(qname)
  let raw_attrs : Array[(String, String, Int32, Int32, Int32, Int32)] = []
  let seen_raw_attr_names : Map[String, Bool] = Map([])
  let scope : Map[String, String] = Map([])
  let ns_decls : Array[XmlNamespaceDecl] = []
  let mut empty = false
  for ;; {
    self.cancel.check()
    let had_ws = self.pos < self.len && is_ws_cu(self.source[self.pos])
    self.skip_ws()
    if self.starts_with("/>") {
      self.pos += 2
      empty = true
      break
    }
    if self.pos < self.len && self.source[self.pos] == '>' {
      self.pos += 1
      break
    }
    guard had_ws else {
      raise @base.CorruptFormat(
        part="xml",
        reason="missing whitespace between XML attributes at offset \{self.pos}",
      )
    }
    let name_start = self.pos
    let attr_qname = self.read_name()
    let name_end = self.pos
    guard !seen_raw_attr_names.contains(attr_qname) else {
      raise @base.CorruptFormat(
        part="xml",
        reason="duplicate XML attribute: \{attr_qname}",
      )
    }
    seen_raw_attr_names[attr_qname] = true
    self.skip_ws()
    guard self.pos < self.len && self.source[self.pos] == '=' else {
      raise @base.CorruptFormat(
        part="xml",
        reason="expected '=' after XML attribute \{attr_qname}",
      )
    }
    self.pos += 1
    self.skip_ws()
    guard self.pos < self.len &&
      (self.source[self.pos] == '"' || self.source[self.pos] == '\'') else {
      raise @base.CorruptFormat(
        part="xml",
        reason="expected quoted XML attribute value for \{attr_qname}",
      )
    }
    let quote = self.source[self.pos]
    self.pos += 1
    let value_start = self.pos
    while self.pos < self.len && self.source[self.pos] != quote {
      if (self.pos & 255) == 0 {
        self.cancel.check()
      }
      guard self.source[self.pos] != '<' else {
        raise @base.CorruptFormat(
          part="xml",
          reason="'<' not allowed in XML attribute value",
        )
      }
      self.pos += 1
    }
    guard self.pos < self.len else {
      raise @base.CorruptFormat(
        part="xml",
        reason="unterminated XML attribute value",
      )
    }
    let value_end = self.pos
    self.pos += 1
    let value = unescape_xml(self.source[value_start:value_end])
    if attr_qname == "xmlns" {
      scope[""] = value
      ns_decls.push(XmlNamespaceDecl::{ prefix: None, uri: value, })
    } else if attr_qname.has_prefix("xmlns:") {
      let ns_prefix = attr_qname[6:].to_owned()
      guard !ns_prefix.is_empty() && !ns_prefix.contains(":") else {
        raise @base.CorruptFormat(
          part="xml",
          reason="invalid xmlns prefix: \{attr_qname}",
        )
      }
      guard !value.is_empty() else {
        raise @base.CorruptFormat(
          part="xml",
          reason="empty namespace URI for prefix \{ns_prefix}",
        )
      }
      scope[ns_prefix] = value
      ns_decls.push(XmlNamespaceDecl::{ prefix: Some(ns_prefix), uri: value, })
    } else {
      raw_attrs.push(
        (attr_qname, value, name_start, name_end, value_start, value_end),
      )
    }
  }
  guard self.stack.length() < self.max_depth else {
    raise @base.BudgetExceeded(
      kind="xml_depth",
      actual=self.stack.length() + 1,
      limit=self.max_depth,
    )
  }
  guard self.nodes.length() < self.max_nodes else {
    raise @base.BudgetExceeded(
      kind="xml_nodes",
      actual=self.nodes.length() + 1,
      limit=self.max_nodes,
    )
  }
  self.ns_scopes.push(scope)
  let elem_ns = self.resolve_ns(prefix, false)
  let resolved_attrs : Array[XmlAttribute] = []
  let seen_expanded : Map[String, Bool] = Map([])
  for entry in raw_attrs {
    let (aqname, value, name_start, name_end, value_start, value_end) = entry
    let (aprefix, alocal) = split_qname(aqname)
    let ans = self.resolve_ns(aprefix, true)
    let expanded_key = "\{ans}\u0000\{alocal}"
    guard !seen_expanded.contains(expanded_key) else {
      raise @base.CorruptFormat(
        part="xml",
        reason="duplicate expanded XML attribute: \{aqname}",
      )
    }
    seen_expanded[expanded_key] = true
    resolved_attrs.push(XmlAttribute::{
      prefix: aprefix,
      local_name: alocal,
      qualified_name: aqname,
      namespace_uri: ans,
      value,
      name_start,
      name_end,
      value_start,
      value_end,
    })
  }
  let id = self.nodes.length()
  let parent = self.stack.last().unwrap_or(-1)
  if parent >= 0 {
    self.nodes[parent].children.push(id)
  }
  let opening_end = self.pos
  self.nodes.push(MutableNode::{
    id,
    parent,
    prefix,
    local_name,
    qualified_name: qname,
    namespace_uri: elem_ns,
    raw_start,
    opening_end,
    closing_start: opening_end,
    raw_end: opening_end,
    empty,
    text: StringBuilder(),
    text_spans: [],
    attributes: resolved_attrs,
    namespaces: ns_decls,
    children: [],
  })
  if empty {
    ignore(self.ns_scopes.pop())
  } else {
    self.stack.push(id)
  }
}

///|
fn ParserState::parse_end_tag(self : ParserState) -> Unit raise @base.CoreError {
  self.cancel.check()
  let closing_start = self.pos
  self.pos += 2
  let qname = self.read_name()
  self.skip_ws()
  guard self.pos < self.len && self.source[self.pos] == '>' else {
    raise @base.CorruptFormat(
      part="xml",
      reason="expected '>' in closing tag </\{qname}>",
    )
  }
  self.pos += 1
  guard self.stack.pop() is Some(id) else {
    raise @base.CorruptFormat(
      part="xml",
      reason="unmatched closing XML tag </\{qname}>",
    )
  }
  ignore(self.ns_scopes.pop())
  let node = self.nodes[id]
  guard node.qualified_name == qname else {
    raise @base.CorruptFormat(
      part="xml",
      reason="mismatched XML tag: expected </\{node.qualified_name}>, got </\{qname}>",
    )
  }
  node.closing_start = closing_start
  node.raw_end = self.pos
}

///|
fn ParserState::parse_cdata(self : ParserState) -> Unit raise @base.CoreError {
  self.pos += 9
  let start = self.pos
  while self.pos + 2 < self.len {
    if (self.pos & 255) == 0 {
      self.cancel.check()
    }
    if self.source[self.pos] == ']' &&
      self.source[self.pos + 1] == ']' &&
      self.source[self.pos + 2] == '>' {
      if self.stack.last() is Some(id) {
        self.nodes[id].text.write_view(self.source[start:self.pos])
        self.nodes[id].text_spans.push((start, self.pos))
      }
      self.pos += 3
      return
    }
    self.pos += 1
  }
  raise @base.CorruptFormat(part="xml", reason="unterminated XML CDATA section")
}

///|
/// Parse raw XML bytes into a slice-preserving `XmlDocument` enforcing `budget` and `cancel`.
pub fn XmlDocument::parse_bytes(
  bytes : Bytes,
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
  max_depth~ : Int32 = DEFAULT_MAX_XML_DEPTH,
) -> XmlDocument raise @base.CoreError {
  let active_cancel = match cancel {
    Some(c) => c
    None => @base.CancellationToken::new()
  }
  active_cancel.check()
  if budget is Some(b) {
    @base.BudgetUsage::new(b).check_bytes(bytes.length())
  }
  let (source, encoding) = decode_xml_bytes(bytes)
  parse_decoded(source, encoding, budget, active_cancel, max_depth)
}

///|
/// Parse an already-decoded XML string into a slice-preserving `XmlDocument`.
pub fn XmlDocument::parse_string(
  source : String,
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
  max_depth~ : Int32 = DEFAULT_MAX_XML_DEPTH,
) -> XmlDocument raise @base.CoreError {
  let active_cancel = match cancel {
    Some(c) => c
    None => @base.CancellationToken::new()
  }
  active_cancel.check()
  guard is_valid_xml_text(source) else {
    raise @base.InvalidTarget(
      reason="invalid XML 1.0 character in source string",
    )
  }
  if budget is Some(b) {
    @base.BudgetUsage::new(b).check_bytes(source.length() * 2)
  }
  parse_decoded(source, Utf8, budget, active_cancel, max_depth)
}

///|
fn parse_decoded(
  source : String,
  encoding : XmlEncoding,
  budget : @base.Budget?,
  cancel : @base.CancellationToken,
  max_depth : Int32,
) -> XmlDocument raise @base.CoreError {
  guard max_depth >= 0 else {
    raise @base.BudgetExceeded(
      kind="negative_limit:xml_depth",
      actual=max_depth,
      limit=0,
    )
  }
  let max_nodes = match budget {
    Some(b) => b.max_nodes()
    None => 1000000
  }
  let state = ParserState::{
    source,
    len: source.length(),
    pos: 0,
    nodes: [],
    stack: [],
    ns_scopes: [],
    max_depth,
    max_nodes,
    cancel,
  }
  let mut declaration_end = 0
  let mut seen_root = false
  let mut root_closed = false
  if state.starts_with("<?xml") && state.len > 5 && is_ws_cu(state.source[5]) {
    if state.skip_pi(true) is Some(end_pos) {
      declaration_end = end_pos
    }
  }
  while state.pos < state.len {
    cancel.check()
    if state.source[state.pos] == '<' {
      if state.starts_with("<!--") {
        state.skip_comment()
      } else if state.starts_with("<![CDATA[") {
        guard state.stack.length() > 0 else {
          raise @base.CorruptFormat(
            part="xml",
            reason="CDATA section outside XML root element",
          )
        }
        state.parse_cdata()
      } else if state.starts_with("<!DOCTYPE") {
        raise @base.UnsupportedConstruct(reason="XML DOCTYPE/DTD is disabled")
      } else if state.starts_with("<?") {
        ignore(state.skip_pi(false))
      } else if state.starts_with("</") {
        state.parse_end_tag()
        if state.stack.is_empty() {
          root_closed = true
        }
      } else {
        guard !root_closed else {
          raise @base.CorruptFormat(
            part="xml",
            reason="multiple root elements in XML document",
          )
        }
        state.parse_start_or_empty()
        seen_root = true
        if state.stack.is_empty() {
          root_closed = true
        }
      }
    } else {
      let text_start = state.pos
      while state.pos < state.len && state.source[state.pos] != '<' {
        if (state.pos & 255) == 0 {
          cancel.check()
        }
        state.pos += 1
      }
      let raw_text = state.source[text_start:state.pos]
      if state.stack.last() is Some(id) {
        let decoded = unescape_xml(raw_text)
        state.nodes[id].text.write_string(decoded)
        state.nodes[id].text_spans.push((text_start, state.pos))
      } else {
        for i in 0..<raw_text.length() {
          guard is_ws_cu(raw_text[i]) else {
            raise @base.CorruptFormat(
              part="xml",
              reason="unexpected text outside XML root element",
            )
          }
        }
      }
    }
  }
  guard seen_root && root_closed && state.stack.is_empty() else {
    raise @base.CorruptFormat(
      part="xml",
      reason="incomplete or empty XML document",
    )
  }
  let frozen : Array[XmlNode] = state.nodes.map(n => XmlNode::{
    id: n.id,
    parent: n.parent,
    prefix: n.prefix,
    local_name: n.local_name,
    qualified_name: n.qualified_name,
    namespace_uri: n.namespace_uri,
    raw_start: n.raw_start,
    opening_end: n.opening_end,
    closing_start: n.closing_start,
    raw_end: n.raw_end,
    empty: n.empty,
    text: n.text.to_string(),
    text_spans: ReadOnlyArray::from_array(n.text_spans),
    attributes: ReadOnlyArray::from_array(n.attributes),
    namespaces: ReadOnlyArray::from_array(n.namespaces),
    children: ReadOnlyArray::from_array(n.children),
  })
  XmlDocument::{
    source,
    encoding,
    declaration_end,
    nodes: ReadOnlyArray::from_array(frozen),
  }
}

///|
/// Return the original decoded XML source string verbatim.
pub fn XmlDocument::source(self : XmlDocument) -> String {
  self.source
}

///|
/// Return the detected input encoding.
pub fn XmlDocument::encoding(self : XmlDocument) -> XmlEncoding {
  self.encoding
}

///|
/// Return the end offset of the XML declaration, or `0` if absent.
pub fn XmlDocument::declaration_end(self : XmlDocument) -> Int32 {
  self.declaration_end
}

///|
/// Return all parsed element nodes in document pre-order.
pub fn XmlDocument::nodes(self : XmlDocument) -> ReadOnlyArray[XmlNode] {
  self.nodes
}

///|
/// Return the root element node.
pub fn XmlDocument::root(self : XmlDocument) -> XmlNode {
  self.nodes[0]
}

///|
/// Return the node with `id`, or `None` if out of bounds.
pub fn XmlDocument::node(self : XmlDocument, id : Int32) -> XmlNode? {
  self.nodes.get(id)
}

///|
/// Return the exact raw XML slice of element `id` from `source()`.
pub fn XmlDocument::raw_slice(
  self : XmlDocument,
  id : Int32,
) -> StringView raise @base.CoreError {
  guard self.nodes.get(id) is Some(node) else {
    raise @base.OutOfBounds(index=id, len=self.nodes.length())
  }
  self.source[node.raw_start:node.raw_end]
}

///|
/// Resolve all active namespace prefix -> URI bindings visible at element `node_id`.
pub fn XmlDocument::namespace_bindings(
  self : XmlDocument,
  node_id : Int32,
) -> Map[String, String] raise @base.CoreError {
  guard self.nodes.get(node_id) is Some(_) else {
    raise @base.OutOfBounds(index=node_id, len=self.nodes.length())
  }
  let chain : Array[Int32] = []
  let mut curr = node_id
  while curr >= 0 {
    chain.push(curr)
    curr = self.nodes[curr].parent
  }
  let bindings : Map[String, String] = Map([])
  bindings["xml"] = XML_NS_URI
  for i = chain.length() - 1; i >= 0; i = i - 1 {
    let node = self.nodes[chain[i]]
    for decl in node.namespaces {
      match decl.prefix {
        None =>
          if decl.uri.is_empty() {
            bindings.remove("")
          } else {
            bindings[""] = decl.uri
          }
        Some(p) => bindings[p] = decl.uri
      }
    }
  }
  bindings
}
