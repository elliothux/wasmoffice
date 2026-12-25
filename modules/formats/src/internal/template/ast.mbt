///|
#derive(Eq, Debug, ToJson)
pub(all) struct TemplateSpan {
  startUtf16 : Int32
  endUtf16 : Int32
}

///|
pub extend TemplateSpan with Eq::{equal, not_equal}

///|
pub extend TemplateSpan with Debug::{to_repr}

///|
pub extend TemplateSpan with ToJson::{to_json}

///|
#derive(Eq, Debug, ToJson)
pub(all) struct TemplateLimits {
  maxDepth : Int32
  maxExpandedUnits : Int32
  maxDecodedImageBytes : Int32
  maxOutputBytes : Int32
}

///|
pub extend TemplateLimits with Eq::{equal, not_equal}

///|
pub extend TemplateLimits with Debug::{to_repr}

///|
pub extend TemplateLimits with ToJson::{to_json}

///|
pub fn TemplateLimits::default() -> TemplateLimits {
  {
    maxDepth: 8,
    maxExpandedUnits: 1000,
    maxDecodedImageBytes: 16777216,
    maxOutputBytes: 33554432,
  }
}

///|
pub fn TemplateLimits::validate(
  self : TemplateLimits,
) -> Unit raise @failure.Failure {
  guard self.maxDepth >= 1 && self.maxDepth <= 64 else {
    @failure.reject(
      "invalid-limit",
      "Template maxDepth must be between 1 and 64",
      part="limits.maxDepth",
      offset=0,
    )
  }
  guard self.maxExpandedUnits >= 1 && self.maxExpandedUnits <= 1_000_000 else {
    @failure.reject(
      "invalid-limit",
      "Template maxExpandedUnits must be between 1 and 1000000",
      part="limits.maxExpandedUnits",
      offset=0,
    )
  }
  guard self.maxDecodedImageBytes >= 1 &&
    self.maxDecodedImageBytes <= 268_435_456 else {
    @failure.reject(
      "invalid-limit",
      "Template maxDecodedImageBytes must be between 1 and 268435456",
      part="limits.maxDecodedImageBytes",
      offset=0,
    )
  }
  guard self.maxOutputBytes >= 1 && self.maxOutputBytes <= 268_435_456 else {
    @failure.reject(
      "invalid-limit",
      "Template maxOutputBytes must be between 1 and 268435456",
      part="limits.maxOutputBytes",
      offset=0,
    )
  }
}

///|
#derive(Eq, Debug, ToJson)
pub(all) enum MissingPolicy {
  Error
  Empty
}

///|
pub extend MissingPolicy with Eq::{equal, not_equal}

///|
pub extend MissingPolicy with Debug::{to_repr}

///|
pub extend MissingPolicy with ToJson::{to_json}

///|
#derive(Eq, Debug, ToJson)
pub(all) struct TemplateDiagnostic {
  code : String
  severity : String
  field : String
  message : String
  startUtf16 : Int32
  endUtf16 : Int32
}

///|
pub extend TemplateDiagnostic with Eq::{equal, not_equal}

///|
pub extend TemplateDiagnostic with Debug::{to_repr}

///|
pub extend TemplateDiagnostic with ToJson::{to_json}

///|
#derive(Eq, Debug, ToJson)
pub(all) struct TemplateSchemaField {
  path : String
  kind : String
  required : Bool
  spans : Array[TemplateSpan]
}

///|
pub extend TemplateSchemaField with Eq::{equal, not_equal}

///|
pub extend TemplateSchemaField with Debug::{to_repr}

///|
pub extend TemplateSchemaField with ToJson::{to_json}

///|
#derive(Eq, Debug, ToJson)
pub(all) struct TemplateFormatSpec {
  name : String
  arg : String?
}

///|
pub extend TemplateFormatSpec with Eq::{equal, not_equal}

///|
pub extend TemplateFormatSpec with Debug::{to_repr}

///|
pub extend TemplateFormatSpec with ToJson::{to_json}

///|
#derive(Eq, Debug, ToJson)
pub(all) enum TemplateLiteral {
  LitString(String)
  LitNumber(Double)
  LitBool(Bool)
  LitNull
}

///|
pub extend TemplateLiteral with Eq::{equal, not_equal}

///|
pub extend TemplateLiteral with Debug::{to_repr}

///|
pub extend TemplateLiteral with ToJson::{to_json}

///|
#derive(Eq, Debug, ToJson)
pub(all) enum TemplateCompareOp {
  Eq
  Ne
  Lt
  Le
  Gt
  Ge
}

///|
pub extend TemplateCompareOp with Eq::{equal, not_equal}

///|
pub extend TemplateCompareOp with Debug::{to_repr}

///|
pub extend TemplateCompareOp with ToJson::{to_json}

///|
#derive(Eq, Debug, ToJson)
pub(all) enum TemplateExpr {
  Path(Array[String])
  Literal(TemplateLiteral)
  Not(TemplateExpr)
  And(TemplateExpr, TemplateExpr)
  Or(TemplateExpr, TemplateExpr)
  Compare(TemplateCompareOp, TemplateExpr, TemplateLiteral)
}

///|
pub extend TemplateExpr with Eq::{equal, not_equal}

///|
pub extend TemplateExpr with Debug::{to_repr}

///|
pub extend TemplateExpr with ToJson::{to_json}

///|
#derive(Eq, Debug, ToJson)
pub(all) enum TemplateToken {
  Text(String, TemplateSpan)
  Value(Array[String], TemplateFormatSpec?, TemplateSpan)
  Image(String, TemplateSpan)
  IfOpen(TemplateExpr, TemplateSpan)
  Else(TemplateSpan)
  IfClose(TemplateSpan)
  EachOpen(Array[String], TemplateSpan)
  EachClose(TemplateSpan)
}

///|
pub extend TemplateToken with Eq::{equal, not_equal}

///|
pub extend TemplateToken with Debug::{to_repr}

///|
pub extend TemplateToken with ToJson::{to_json}

///|
#derive(Eq, Debug, ToJson)
pub(all) enum TemplateNode {
  LiteralText(String)
  Interp(Array[String], TemplateFormatSpec?, TemplateSpan)
  ImageRef(String, TemplateSpan)
  If(TemplateExpr, Array[TemplateNode], Array[TemplateNode], TemplateSpan)
  Each(Array[String], Array[TemplateNode], TemplateSpan)
}

///|
pub extend TemplateNode with Eq::{equal, not_equal}

///|
pub extend TemplateNode with Debug::{to_repr}

///|
pub extend TemplateNode with ToJson::{to_json}

///|
pub fn has_template_error_span(err : @failure.Failure) -> Bool {
  match err {
    @failure.Failure(offset~, ..) => offset >= 0
  }
}

///|
fn is_forbidden_segment(segment : String) -> Bool {
  segment == "__proto__" || segment == "constructor" || segment == "prototype"
}

///|
fn has_forbidden_path(path : Array[String]) -> Bool {
  path.any(is_forbidden_segment)
}

///|
fn is_allowed_formatter(name : String) -> Bool {
  match name {
    "number" | "date" | "upper" | "lower" | "currency" | "percent" => true
    _ => false
  }
}

///|
fn format_path(path : Array[String]) -> String {
  if path.is_empty() {
    "."
  } else {
    path.join(".")
  }
}

///|
fn[T] reject_at(
  code : String,
  field : String,
  message : String,
  span : TemplateSpan,
) -> T raise @failure.Failure {
  let detail = if field.is_empty() {
    "\{message} (at \{span.startUtf16}..\{span.endUtf16})"
  } else {
    "\{field}: \{message} (at \{span.startUtf16}..\{span.endUtf16})"
  }
  @failure.reject(code, detail, part=field, offset=span.startUtf16)
}

///|
fn split_dotted(text : String) -> Array[String] {
  text.split(".").map(s => s.to_owned()).to_array()
}

///|
priv enum SchemaBlock {
  IfBlock
  EachBlock
}

///|
priv struct SchemaCollector {
  fields : Array[TemplateSchemaField]
  index_by_path : Map[String, Int32]
  scopes : Array[String]
}

///|
fn merge_schema_kind(existing : String, incoming : String) -> String {
  if existing == "image" || incoming == "image" {
    "image"
  } else if existing == "array" || incoming == "array" {
    "array"
  } else if existing == "object" || incoming == "object" {
    "object"
  } else if existing == "bool" || incoming == "bool" {
    "bool"
  } else {
    "value"
  }
}

///|
fn SchemaCollector::record(
  self : SchemaCollector,
  path : String,
  kind : String,
  required : Bool,
  span : TemplateSpan,
) -> Unit {
  if path.is_empty() {
    return
  }
  match self.index_by_path.get(path) {
    Some(idx) => {
      let existing = self.fields[idx]
      let spans = existing.spans.copy()
      spans.push(span)
      self.fields[idx] = {
        path,
        kind: merge_schema_kind(existing.kind, kind),
        required: existing.required || required,
        spans,
      }
    }
    None => {
      self.index_by_path.set(path, self.fields.length())
      self.fields.push({ path, kind, required, spans: [span], })
    }
  }
}

///|
fn SchemaCollector::record_path(
  self : SchemaCollector,
  rel : Array[String],
  kind : String,
  required : Bool,
  span : TemplateSpan,
) -> String {
  let base = if self.scopes.is_empty() {
    ""
  } else {
    self.scopes[self.scopes.length() - 1]
  }
  let rel_str = rel.join(".")
  let full = if base.is_empty() {
    rel_str
  } else if rel_str.is_empty() {
    base
  } else {
    "\{base}.\{rel_str}"
  }
  if full.is_empty() {
    return ""
  }
  let parts = split_dotted(full)
  let mut prefix = ""
  for i = 0; i + 1 < parts.length(); i = i + 1 {
    prefix = if prefix.is_empty() { parts[i] } else { "\{prefix}.\{parts[i]}" }
    self.record(prefix, "object", required, span)
  }
  self.record(full, kind, required, span)
  full
}

///|
fn SchemaCollector::collect_expr(
  self : SchemaCollector,
  expr : TemplateExpr,
  in_bool : Bool,
  required : Bool,
  span : TemplateSpan,
) -> Unit {
  match expr {
    Path(rel) =>
      ignore(
        self.record_path(
          rel,
          if in_bool {
            "bool"
          } else {
            "value"
          },
          required,
          span,
        ),
      )
    Literal(_) => ()
    Not(inner) => self.collect_expr(inner, true, required, span)
    And(left, right) | Or(left, right) => {
      self.collect_expr(left, true, required, span)
      self.collect_expr(right, true, required, span)
    }
    Compare(_, left, _) => self.collect_expr(left, false, required, span)
  }
}

///|
pub fn extract_schema(
  tokens : Array[TemplateToken],
) -> Array[TemplateSchemaField] {
  let collector : SchemaCollector = {
    fields: [],
    index_by_path: {},
    scopes: [],
  }
  let blocks : Array[SchemaBlock] = []
  let mut cond_depth : Int32 = 0
  for token in tokens {
    let required = cond_depth == 0
    match token {
      Text(_, _) | Else(_) => ()
      Value(path, _, span) =>
        ignore(collector.record_path(path, "value", required, span))
      Image(name, span) =>
        ignore(
          collector.record_path(split_dotted(name), "image", required, span),
        )
      IfOpen(expr, span) => {
        collector.collect_expr(expr, true, required, span)
        blocks.push(IfBlock)
        cond_depth += 1
      }
      IfClose(_) =>
        if !blocks.is_empty() && blocks[blocks.length() - 1] is IfBlock {
          ignore(blocks.pop())
          if cond_depth > 0 {
            cond_depth -= 1
          }
        }
      EachOpen(path, span) => {
        let full = collector.record_path(path, "array", required, span)
        collector.scopes.push(full)
        blocks.push(EachBlock)
      }
      EachClose(_) =>
        if !blocks.is_empty() && blocks[blocks.length() - 1] is EachBlock {
          ignore(blocks.pop())
          ignore(collector.scopes.pop())
        }
    }
  }
  collector.fields
}
