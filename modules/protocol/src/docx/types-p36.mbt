///|
/// Request payload for `outlineDocx`.
#derive(@json.FromJson)
pub(all) struct OutlineDocxRequest {
  revision : @common.RequestInt
  maxEntries : @common.RequestInt?
}

///|
pub extend OutlineDocxRequest with @json.FromJson::{from_json}

///|
/// Request payload for `readDocxScope`.
#derive(@json.FromJson)
pub(all) struct ReadDocxScopeRequest {
  revision : @common.RequestInt
  selection : Bool?
  story : String?
  blockStart : @common.RequestInt?
  blockEnd : @common.RequestInt?
  bookmark : String?
  pagination : @common.ScopePagination?
}

///|
pub extend ReadDocxScopeRequest with @json.FromJson::{from_json}

///|
/// Request payload for `auditDocx`.
#derive(@json.FromJson)
pub(all) struct AuditDocxRequest {
  revision : @common.RequestInt
  budget : @common.AuditBudget?
}

///|
pub extend AuditDocxRequest with @json.FromJson::{from_json}
