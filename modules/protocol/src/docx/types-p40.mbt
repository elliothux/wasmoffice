///|
/// Request payload for `prepareDocxProofingScope`.
#derive(@json.FromJson)
pub(all) struct PrepareDocxProofingScopeRequest {
  revision : @common.RequestInt
  requestId : String?
  selection : Bool?
  paragraphIds : Array[@common.RequestInt]?
  language : String?
  maxParagraphs : @common.RequestInt?
  maxChars : @common.RequestInt?
}

///|
pub extend PrepareDocxProofingScopeRequest with @json.FromJson::{from_json}

///|
/// Mapping between provider fragment UTF-16 offsets and paragraph UTF-16 offsets.
#derive(@json.FromJson, ToJson)
pub(all) struct DocxProofingOffsetSegment {
  fragmentStartUtf16 : @common.RequestInt
  fragmentEndUtf16 : @common.RequestInt
  paragraphStartUtf16 : @common.RequestInt
  paragraphEndUtf16 : @common.RequestInt
}

///|
pub extend DocxProofingOffsetSegment with @json.FromJson::{from_json}

///|
/// Extracted proofing fragment returned by `prepareDocxProofingScope`.
#derive(ToJson)
pub(all) struct DocxProofingFragment {
  fragmentId : String
  story : String
  part : String
  paragraphId : Int32
  path : Array[Int32]
  language : String
  text : String
  docStartUtf16 : Int32
  docEndUtf16 : Int32
  segments : Array[DocxProofingOffsetSegment]
  editable : Bool
  protectedReason : String
}

///|
/// Result payload returned by `prepareDocxProofingScope`.
#derive(ToJson)
pub(all) struct DocxProofingScopeResult {
  revision : Int32
  requestId : String
  part : String
  story : String
  language : String
  totalChars : Int32
  fragments : Array[DocxProofingFragment]
}

///|
/// Anchor mapping passed back to `validateDocxProofingSuggestions`.
#derive(@json.FromJson)
pub(all) struct DocxProofingFragmentAnchor {
  fragmentId : String
  paragraphId : @common.RequestInt
  segments : Array[DocxProofingOffsetSegment]
}

///|
pub extend DocxProofingFragmentAnchor with @json.FromJson::{from_json}

///|
/// Single proofing suggestion candidate from a host provider.
#derive(@json.FromJson)
pub(all) struct DocxProofingSuggestionInput {
  id : String
  fragmentId : String
  startUtf16 : @common.RequestInt
  endUtf16 : @common.RequestInt
  originalText : String
  replacement : String
  kind : String?
  message : String?
}

///|
pub extend DocxProofingSuggestionInput with @json.FromJson::{from_json}

///|
/// Request payload for `validateDocxProofingSuggestions`.
#derive(@json.FromJson)
pub(all) struct ValidateDocxProofingSuggestionsRequest {
  revision : @common.RequestInt
  requestId : String?
  fragments : Array[DocxProofingFragmentAnchor]
  suggestions : Array[DocxProofingSuggestionInput]
}

///|
pub extend ValidateDocxProofingSuggestionsRequest with @json.FromJson::{
  from_json,
}

///|
/// Deduplicated duplicate suggestion reference returned by `validateDocxProofingSuggestions`.
#derive(ToJson)
pub(all) struct DocxProofingDuplicate {
  id : String
  duplicateOf : String
}

///|
/// Group of overlapping valid proofing suggestions on a single paragraph.
#derive(ToJson)
pub(all) struct DocxProofingConflictGroup {
  groupId : String
  paragraphId : Int32
  startUtf16 : Int32
  endUtf16 : Int32
  suggestionIds : Array[String]
}

///|
/// Validated proofing suggestion mapped to current document UTF-16 coordinates.
#derive(ToJson)
pub(all) struct DocxProofingValidatedSuggestion {
  id : String
  fragmentId : String
  paragraphId : Int32
  docStartUtf16 : Int32
  docEndUtf16 : Int32
  originalText : String
  replacement : String
  kind : String
  message : String
  valid : Bool
  reasonCode : String
  reason : String
  conflictGroup : @common.RequiredNullable[String]
}

///|
/// Result payload returned by `validateDocxProofingSuggestions`.
#derive(ToJson)
pub(all) struct ValidateDocxProofingSuggestionsResult {
  revision : Int32
  requestId : String
  duplicateCount : Int32
  droppedDuplicates : Array[DocxProofingDuplicate]
  conflictGroups : Array[DocxProofingConflictGroup]
  suggestions : Array[DocxProofingValidatedSuggestion]
}

///|
/// Request payload for `applyDocxProofingSuggestion`.
#derive(@json.FromJson)
pub(all) struct ApplyDocxProofingSuggestionRequest {
  revision : @common.RequestInt
  paragraphId : @common.RequestInt
  startUtf16 : @common.RequestInt
  endUtf16 : @common.RequestInt
  originalText : String
  replacement : String
  trackAuthor : String?
  trackDate : String?
}

///|
pub extend ApplyDocxProofingSuggestionRequest with @json.FromJson::{from_json}

///|
/// Request payload for `insertDocxProviderCitation`.
#derive(@json.FromJson)
pub(all) struct InsertDocxProviderCitationRequest {
  revision : @common.RequestInt
  sourceId : String
  tag : String?
  kind : String?
  author : String
  title : String
  year : String
  publisher : String
  url : String
  displayText : String
  allowStaticFallback : Bool?
  profile : @common.RequestProfile
}

///|
pub extend InsertDocxProviderCitationRequest with @json.FromJson::{from_json}

///|
/// Result payload returned by `insertDocxProviderCitation`.
pub(all) struct InsertDocxProviderCitationResult {
  inserted : Bool
  updatable : Bool
  deduplicated : Bool
  sourceId : String
  tag : String
  insertedText : String
  warning : String
  state : DocxEditResult
}
