///|
/// Request payload for `outlineXlsx`.
#derive(@json.FromJson)
pub(all) struct OutlineXlsxRequest {
  revision : @common.RequestInt
  maxEntries : @common.RequestInt?
}

///|
pub extend OutlineXlsxRequest with @json.FromJson::{from_json}

///|
/// Request payload for `readXlsxScope`.
#derive(@json.FromJson)
pub(all) struct ReadXlsxScopeRequest {
  revision : @common.RequestInt
  sheet : String?
  range : String?
  selection : Bool?
  includeHidden : Bool?
  pagination : @common.ScopePagination?
}

///|
pub extend ReadXlsxScopeRequest with @json.FromJson::{from_json}

///|
/// Request payload for `auditXlsx`.
#derive(@json.FromJson)
pub(all) struct AuditXlsxRequest {
  revision : @common.RequestInt
  sheet : String?
  budget : @common.AuditBudget?
}

///|
pub extend AuditXlsxRequest with @json.FromJson::{from_json}
