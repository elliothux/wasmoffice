///|
/// Request payload for `outlinePdf`.
#derive(@json.FromJson)
pub(all) struct OutlinePdfRequest {
  revision : @common.RequestInt
  maxEntries : @common.RequestInt?
}

///|
pub extend OutlinePdfRequest with @json.FromJson::{from_json}

///|
/// Request payload for `readPdfScope`.
#derive(@json.FromJson)
pub(all) struct ReadPdfScopeRequest {
  revision : @common.RequestInt
  page : @common.RequestInt?
  pageId : String?
  pagination : @common.ScopePagination?
}

///|
pub extend ReadPdfScopeRequest with @json.FromJson::{from_json}

///|
/// Request payload for `auditPdf`.
#derive(@json.FromJson)
pub(all) struct AuditPdfRequest {
  revision : @common.RequestInt
  page : @common.RequestInt?
  budget : @common.AuditBudget?
}

///|
pub extend AuditPdfRequest with @json.FromJson::{from_json}
