///|
/// OOXML conformance flavor of a namespace or relationship URI.
#derive(Debug, Eq)
pub(all) enum OoxmlConformance {
  Transitional
  Strict
  Other
}

///|
const STRICT_REL_PREFIX : String = "http://purl.oclc.org/ooxml/officeDocument/relationships/"

///|
const TRANS_REL_PREFIX : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/"

///|
/// Return whether `uri` belongs to the ISO/IEC 29500 Strict OOXML namespace family.
pub fn is_strict_namespace(uri : String) -> Bool {
  uri.has_prefix("http://purl.oclc.org/ooxml/")
}

///|
/// Classify an OOXML namespace or relationship URI as Strict, Transitional, or Other.
pub fn classify_ooxml_uri(uri : String) -> OoxmlConformance {
  if uri.has_prefix("http://purl.oclc.org/ooxml/") {
    Strict
  } else if uri.has_prefix("http://schemas.openxmlformats.org/") {
    Transitional
  } else {
    Other
  }
}

///|
/// Normalize an OOXML Strict namespace or relationship URI to its canonical Transitional equivalent.
/// Non-Strict URIs are returned unchanged. Callers should keep the original URI for faithful write-back.
pub fn normalize_ooxml_uri(uri : String) -> String {
  if uri.has_prefix(STRICT_REL_PREFIX) {
    return TRANS_REL_PREFIX + uri[STRICT_REL_PREFIX.length():].to_owned()
  }
  match uri {
    "http://purl.oclc.org/ooxml/wordprocessingml/main" =>
      "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
    "http://purl.oclc.org/ooxml/spreadsheetml/main" =>
      "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
    "http://purl.oclc.org/ooxml/presentationml/main" =>
      "http://schemas.openxmlformats.org/presentationml/2006/main"
    "http://purl.oclc.org/ooxml/drawingml/main" =>
      "http://schemas.openxmlformats.org/drawingml/2006/main"
    "http://purl.oclc.org/ooxml/drawingml/wordprocessingDrawing" =>
      "http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing"
    "http://purl.oclc.org/ooxml/drawingml/spreadsheetDrawing" =>
      "http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing"
    "http://purl.oclc.org/ooxml/drawingml/chart" =>
      "http://schemas.openxmlformats.org/drawingml/2006/chart"
    "http://purl.oclc.org/ooxml/drawingml/chartDrawing" =>
      "http://schemas.openxmlformats.org/drawingml/2006/chartDrawing"
    "http://purl.oclc.org/ooxml/drawingml/diagram" =>
      "http://schemas.openxmlformats.org/drawingml/2006/diagram"
    "http://purl.oclc.org/ooxml/drawingml/picture" =>
      "http://schemas.openxmlformats.org/drawingml/2006/picture"
    "http://purl.oclc.org/ooxml/drawingml/lockedCanvas" =>
      "http://schemas.openxmlformats.org/drawingml/2006/lockedCanvas"
    "http://purl.oclc.org/ooxml/drawingml/compatibility" =>
      "http://schemas.openxmlformats.org/drawingml/2006/compatibility"
    "http://purl.oclc.org/ooxml/officeDocument/math" =>
      "http://schemas.openxmlformats.org/officeDocument/2006/math"
    "http://purl.oclc.org/ooxml/officeDocument/relationships" =>
      "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    "http://purl.oclc.org/ooxml/officeDocument/docPropsVTypes" =>
      "http://schemas.openxmlformats.org/officeDocument/2006/docPropsVTypes"
    "http://purl.oclc.org/ooxml/officeDocument/extendedProperties" =>
      "http://schemas.openxmlformats.org/officeDocument/2006/extended-properties"
    "http://purl.oclc.org/ooxml/officeDocument/customProperties" =>
      "http://schemas.openxmlformats.org/officeDocument/2006/custom-properties"
    "http://purl.oclc.org/ooxml/officeDocument/bibliography" =>
      "http://schemas.openxmlformats.org/officeDocument/2006/bibliography"
    "http://purl.oclc.org/ooxml/officeDocument/customXml" =>
      "http://schemas.openxmlformats.org/officeDocument/2006/customXml"
    "http://purl.oclc.org/ooxml/officeDocument/sharedTypes" =>
      "http://schemas.openxmlformats.org/officeDocument/2006/sharedTypes"
    "http://purl.oclc.org/ooxml/schemaLibrary/main" =>
      "http://schemas.openxmlformats.org/schemaLibrary/2006/main"
    _ => uri
  }
}

///|
/// Return the canonical namespace URI for `node` (mapping Strict to Transitional).
pub fn XmlNode::canonical_namespace_uri(self : XmlNode) -> String {
  normalize_ooxml_uri(self.namespace_uri)
}

///|
/// Return whether two namespace or relationship URIs are semantically equivalent under Strict/Transitional mapping.
pub fn equivalent_ooxml_uri(a : String, b : String) -> Bool {
  normalize_ooxml_uri(a) == normalize_ooxml_uri(b)
}
