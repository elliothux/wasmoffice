///|
/// Resolved style property paired with its origin layer.
#derive(@json.FromJson, ToJson)
pub(all) struct ScopeStyleSource {
  property : String
  value : Json
  source : String
}

///|
pub extend ScopeStyleSource with @json.FromJson::{from_json}

///|
pub extend ScopeStyleSource with ToJson::{to_json}

///|
/// Pagination controls shared by `read*Scope` operations.
#derive(@json.FromJson, ToJson)
pub(all) struct ScopePagination {
  maxObjects : RequestInt?
  maxBytes : RequestInt?
  cursor : String?
}

///|
pub extend ScopePagination with @json.FromJson::{from_json}

///|
pub extend ScopePagination with ToJson::{to_json}

///|
/// Budget bounds shared by deterministic `audit*` operations.
#derive(@json.FromJson, ToJson)
pub(all) struct AuditBudget {
  maxFindings : RequestInt?
  maxObjects : RequestInt?
  maxBytes : RequestInt?
}

///|
pub extend AuditBudget with @json.FromJson::{from_json}

///|
pub extend AuditBudget with ToJson::{to_json}

///|
/// Single deterministic finding returned by `audit*` operations.
#derive(ToJson)
pub(all) struct AuditFinding {
  id : String
  code : String
  severity : String
  classification : String
  objectId : String
  location : Json
  unit : String
  reason : String
  evidence : Json
  hiddenTainted : Bool
  taintedSources : Array[String]
  suggestedBatch : Json?
}

///|
pub extend AuditFinding with ToJson::{to_json}

///|
/// Envelope returned by deterministic `audit*` operations.
#derive(ToJson)
pub(all) struct AuditReport {
  revision : Int32
  unit : String
  findings : Array[AuditFinding]
  truncated : Bool
  scannedObjects : Int32
}

///|
pub extend AuditReport with ToJson::{to_json}

///|
/// Item returned by `read*Scope` operations.
#derive(ToJson)
pub(all) struct ScopeItem {
  objectId : String
  kind : String
  location : Json
  unit : String
  hidden : Bool
  hiddenTainted : Bool
  taintedSources : Array[String]
  effectiveStyles : Array[ScopeStyleSource]
  content : Json
  notes : Array[Json]
  media : Array[Json]
}

///|
pub extend ScopeItem with ToJson::{to_json}

///|
/// Envelope returned by `read*Scope` operations.
#derive(ToJson)
pub(all) struct ScopeReadResult {
  revision : Int32
  unit : String
  items : Array[ScopeItem]
  nextCursor : String?
  truncated : Bool
  bytesUsed : Int32
}

///|
pub extend ScopeReadResult with ToJson::{to_json}

///|
/// Compact document outline returned by `outline*` operations.
#derive(ToJson)
pub(all) struct DocumentOutlineResult {
  format : String
  revision : Int32
  contentRevision : Int32
  entries : Array[Json]
  counts : Json
  hiddenSummary : Json
}

///|
pub extend DocumentOutlineResult with ToJson::{to_json}
