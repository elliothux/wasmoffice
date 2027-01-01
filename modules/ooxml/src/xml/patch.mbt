///|
/// Surgical UTF-16 offset replacement applied verbatim to an XML source string.
#derive(Debug, Eq)
pub struct XmlPatch {
  start : Int32
  end : Int32
  replacement : String
}

///|
/// Construct a validated `XmlPatch`.
pub fn XmlPatch::new(
  start~ : Int32,
  end~ : Int32,
  replacement~ : String,
) -> XmlPatch {
  XmlPatch::{ start, end, replacement, }
}

///|
fn is_valid_utf16_cut(source : String, offset : Int32) -> Bool {
  if offset < 0 || offset > source.length() {
    return false
  }
  if offset == 0 || offset == source.length() {
    return true
  }
  !(is_high_surrogate_cu(source[offset - 1]) &&
  is_low_surrogate_cu(source[offset]))
}

///|
/// Apply non-overlapping `XmlPatch` edits to `source`, preserving all untouched ranges verbatim.
pub fn apply_text_patches(
  source : String,
  patches : Array[XmlPatch],
) -> String raise @base.CoreError {
  if patches.is_empty() {
    return source
  }
  let sorted = patches.copy()
  sorted.sort_by((a, b) => {
    if a.start != b.start {
      a.start.compare(b.start)
    } else {
      a.end.compare(b.end)
    }
  })
  let out = StringBuilder()
  let mut cursor = 0
  for patch in sorted {
    guard patch.start >= 0 &&
      patch.end >= patch.start &&
      patch.end <= source.length() else {
      raise @base.OutOfBounds(index=patch.end, len=source.length())
    }
    guard is_valid_utf16_cut(source, patch.start) &&
      is_valid_utf16_cut(source, patch.end) else {
      raise @base.InvalidTarget(
        reason="XML patch splits a UTF-16 surrogate pair",
      )
    }
    guard is_valid_xml_text(patch.replacement) else {
      raise @base.InvalidTarget(
        reason="XML patch replacement contains invalid XML 1.0 characters",
      )
    }
    guard patch.start >= cursor else {
      raise @base.InvalidTarget(
        reason="overlapping XML patches at offset \{patch.start}",
      )
    }
    if patch.start > cursor {
      out.write_view(source[cursor:patch.start])
    }
    out.write_string(patch.replacement)
    cursor = patch.end
  }
  if cursor < source.length() {
    out.write_view(source[cursor:source.length()])
  }
  out.to_string()
}

///|
/// Build an `XmlPatch` replacing the text content inside a leaf element `node_id`.
/// Untouched siblings, unknown extensions, attributes, and namespaces stay verbatim.
pub fn XmlDocument::replace_element_text_patch(
  self : XmlDocument,
  node_id : Int32,
  new_text : String,
) -> XmlPatch raise @base.CoreError {
  guard self.nodes.get(node_id) is Some(node) else {
    raise @base.OutOfBounds(index=node_id, len=self.nodes.length())
  }
  guard node.children.is_empty() else {
    raise @base.InvalidTarget(
      reason="cannot replace text of non-leaf XML element <\{node.qualified_name}>",
    )
  }
  let escaped = escape_xml_text(new_text)
  if node.empty {
    XmlPatch::{
      start: node.raw_end - 2,
      end: node.raw_end,
      replacement: ">" + escaped + "</" + node.qualified_name + ">",
    }
  } else {
    XmlPatch::{
      start: node.opening_end,
      end: node.closing_start,
      replacement: escaped,
    }
  }
}
