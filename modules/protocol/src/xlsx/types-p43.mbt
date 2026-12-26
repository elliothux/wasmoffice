///|
/// Parameter metadata describing one argument of a registered XLSX custom function.
#derive(@json.FromJson, ToJson)
pub(all) struct XlsxUdfParamInput {
  name : String
  description : String?
  optional : Bool?
  acceptRange : Bool?
}

///|
pub extend XlsxUdfParamInput with @json.FromJson::{from_json}

///|
pub extend XlsxUdfParamInput with ToJson::{to_json}

///|
/// Registration payload describing one structured XLSX custom function.
#derive(@json.FromJson(fields(ns(rename="namespace"), is_volatile(rename="volatile"))))
pub(all) struct XlsxUdfFunctionInput {
  format : String?
  ns : String
  name : String
  version : String
  minArgs : @common.RequestInt
  maxArgs : @common.RequestInt
  variadic : Bool?
  acceptRanges : Bool?
  returnKind : String
  is_volatile : Bool?
  allowPersistentCache : Bool?
  hasImplementation : Bool?
  description : String?
  params : Array[XlsxUdfParamInput]?
}

///|
pub extend XlsxUdfFunctionInput with @json.FromJson::{from_json}

///|
/// Public metadata entry returned for a registered XLSX custom function.
#derive(ToJson(fields(ns(rename="namespace"), is_volatile(rename="volatile"))))
pub(all) struct XlsxUdfFunctionInfo {
  format : String
  ns : String
  name : String
  qualifiedName : String
  version : String
  minArgs : Int32
  maxArgs : Int32
  variadic : Bool
  acceptRanges : Bool
  returnKind : String
  is_volatile : Bool
  allowPersistentCache : Bool
  description : String
  params : Array[XlsxUdfParamInput]
}

///|
pub extend XlsxUdfFunctionInfo with ToJson::{to_json}

///|
/// Optional budget overrides supplied via `setXlsxUdfCachePolicy`.
#derive(@json.FromJson)
pub(all) struct XlsxUdfBudgetsInput {
  maxFunctions : @common.RequestInt?
  maxCallsPerRound : @common.RequestInt?
  maxInputCells : @common.RequestInt?
  maxResultMatrixCells : @common.RequestInt?
  maxPendingBytes : @common.RequestInt?
}

///|
pub extend XlsxUdfBudgetsInput with @json.FromJson::{from_json}

///|
/// Active UDF runtime budgets reported by cache policy queries.
#derive(ToJson)
pub(all) struct XlsxUdfBudgetsInfo {
  maxFunctions : Int32
  maxCallsPerRound : Int32
  maxInputCells : Int32
  maxResultMatrixCells : Int32
  maxPendingBytes : Int32
}

///|
pub extend XlsxUdfBudgetsInfo with ToJson::{to_json}

///|
/// Active UDF cache policy and invalidation context.
#derive(ToJson)
pub(all) struct XlsxUdfCachePolicyInfo {
  allowPersistentCache : Bool
  modelConfigHash : String
  permissionScope : String
  budgets : XlsxUdfBudgetsInfo
}

///|
pub extend XlsxUdfCachePolicyInfo with ToJson::{to_json}

///|
/// Request payload for `registerXlsxFunctions`.
#derive(@json.FromJson)
pub(all) struct RegisterXlsxFunctionsRequest {
  revision : @common.RequestInt?
  functions : Array[XlsxUdfFunctionInput]
}

///|
pub extend RegisterXlsxFunctionsRequest with @json.FromJson::{from_json}

///|
/// Request payload for `unregisterXlsxFunctions`.
#derive(@json.FromJson(fields(ns(rename="namespace"))))
pub(all) struct UnregisterXlsxFunctionsRequest {
  revision : @common.RequestInt?
  ns : String?
  names : Array[String]?
  all : Bool?
}

///|
pub extend UnregisterXlsxFunctionsRequest with @json.FromJson::{from_json}

///|
/// Request payload for `listXlsxFunctions`.
#derive(@json.FromJson(fields(ns(rename="namespace"))))
pub(all) struct ListXlsxFunctionsRequest {
  revision : @common.RequestInt?
  ns : String?
}

///|
pub extend ListXlsxFunctionsRequest with @json.FromJson::{from_json}

///|
/// Result payload returned by `registerXlsxFunctions`, `unregisterXlsxFunctions`, and `listXlsxFunctions`.
#derive(ToJson)
pub(all) struct XlsxUdfFunctionListResult {
  registryEpoch : Int32
  functions : Array[XlsxUdfFunctionInfo]
  policy : XlsxUdfCachePolicyInfo
}

///|
pub extend XlsxUdfFunctionListResult with ToJson::{to_json}

///|
/// Request payload for `setXlsxUdfCachePolicy`.
#derive(@json.FromJson)
pub(all) struct SetXlsxUdfCachePolicyRequest {
  revision : @common.RequestInt?
  allowPersistentCache : Bool?
  modelConfigHash : String?
  permissionScope : String?
  budgets : XlsxUdfBudgetsInput?
}

///|
pub extend SetXlsxUdfCachePolicyRequest with @json.FromJson::{from_json}

///|
/// Structured scalar or matrix result value for a custom function call.
#derive(@json.FromJson)
pub(all) struct XlsxUdfResultInput {
  kind : String
  value : Json?
  rows : Array[Array[Json]]?
}

///|
pub extend XlsxUdfResultInput with @json.FromJson::{from_json}

///|
/// Result paired with one pending UDF call identifier.
#derive(@json.FromJson)
pub(all) struct XlsxUdfCallResultInput {
  callId : String
  result : XlsxUdfResultInput
}

///|
pub extend XlsxUdfCallResultInput with @json.FromJson::{from_json}

///|
/// Deterministic replay input matched by `callId` or `cacheKey`.
#derive(@json.FromJson)
pub(all) struct XlsxUdfReplayInput {
  callId : String?
  cacheKey : String?
  result : XlsxUdfResultInput
}

///|
pub extend XlsxUdfReplayInput with @json.FromJson::{from_json}

///|
/// Pending custom function call emitted when calculation pauses with `status: "udf-required"`.
#derive(ToJson(fields(ns(rename="namespace"), is_volatile(rename="volatile"))))
pub(all) struct XlsxUdfPendingCall {
  callId : String
  ns : String
  name : String
  version : String
  originCell : String
  sheetId : String
  args : Array[Json]
  is_volatile : Bool
  cacheKey : String
}

///|
pub extend XlsxUdfPendingCall with ToJson::{to_json}

///|
/// Request payload for `resumeXlsxUdfCalculation`.
#derive(@json.FromJson)
pub(all) struct ResumeXlsxUdfCalculationRequest {
  revision : @common.RequestInt
  generation : @common.RequestInt
  sessionId : String?
  results : Array[XlsxUdfCallResultInput]
  replayUdfInputs : Array[XlsxUdfReplayInput]?
}

///|
pub extend ResumeXlsxUdfCalculationRequest with @json.FromJson::{from_json}

///|
/// Result payload returned by `resumeXlsxUdfCalculation` (`"udf-required"` or `"ok"`).
#derive(ToJson)
pub(all) struct XlsxUdfCalculationResult {
  status : String
  sessionId : String
  revision : Int32
  generation : Int32
  round : Int32
  calls : Array[XlsxUdfPendingCall]?
  query : Json?
}

///|
pub extend XlsxUdfCalculationResult with ToJson::{to_json}

///|
/// Request payload for `cancelXlsxUdfCalculation`.
#derive(@json.FromJson)
pub(all) struct CancelXlsxUdfCalculationRequest {
  revision : @common.RequestInt
  generation : @common.RequestInt
  sessionId : String?
}

///|
pub extend CancelXlsxUdfCalculationRequest with @json.FromJson::{from_json}

///|
/// Result payload returned by `cancelXlsxUdfCalculation`.
#derive(ToJson)
pub(all) struct XlsxUdfCancelResult {
  cancelled : Bool
  revision : Int32
  generation : Int32
}

///|
pub extend XlsxUdfCancelResult with ToJson::{to_json}
