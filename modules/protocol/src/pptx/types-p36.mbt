///|
/// Request payload for `outlinePptx`.
#derive(@json.FromJson)
pub(all) struct OutlinePptxRequest {
  revision : @common.RequestInt
  maxEntries : @common.RequestInt?
}

///|
pub extend OutlinePptxRequest with @json.FromJson::{from_json}

///|
/// Request payload for `readPptxScope`.
#derive(@json.FromJson)
pub(all) struct ReadPptxScopeRequest {
  revision : @common.RequestInt
  slide : String?
  slideIndex : @common.RequestInt?
  objectId : String?
  selection : Bool?
  includeHidden : Bool?
  profile : @common.RequestProfile?
  pagination : @common.ScopePagination?
}

///|
pub extend ReadPptxScopeRequest with @json.FromJson::{from_json}

///|
/// Request payload for `auditPptx`.
#derive(@json.FromJson)
pub(all) struct AuditPptxRequest {
  revision : @common.RequestInt
  slide : String?
  profile : @common.RequestProfile?
  budget : @common.AuditBudget?
}

///|
pub extend AuditPptxRequest with @json.FromJson::{from_json}
