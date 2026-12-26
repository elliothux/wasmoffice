///|
/// Request payload for `inspectPdfSignatures`.
#derive(@json.FromJson)
pub(all) struct InspectPdfSignaturesRequest {
  revision : @common.RequestInt
}

///|
pub extend InspectPdfSignaturesRequest with @json.FromJson::{from_json}

///|
/// One visual mark, empty signature field, or digital signature entry.
pub(all) struct PdfSignatureInfo {
  id : String
  index : Int32
  kind : String
  fieldName : String
  pageId : @common.RequiredNullable[String]
  rect : @common.RequiredNullable[Array[Double]]
  filter : @common.RequiredNullable[String]
  subFilter : @common.RequiredNullable[String]
  name : @common.RequiredNullable[String]
  signingReason : @common.RequiredNullable[String]
  location : @common.RequiredNullable[String]
  signingTime : @common.RequiredNullable[String]
  byteRange : @common.RequiredNullable[Array[Int32]]
  contentsLength : Int32
  coveredLength : Int32
  coversFullDocument : Bool
  incrementalUpdatesAfter : Bool
  uncoveredTailBytes : Int32
  permissionLevel : String
  hasDocMdp : Bool
  docMdpP : @common.RequiredNullable[Int32]
  hasFieldMdp : Bool
  fieldMdpAction : @common.RequiredNullable[String]
  hasPermsRef : Bool
  structureStatus : String
  reason : String
}

///|
/// Result payload returned by `inspectPdfSignatures`.
pub(all) struct PdfSignatureReportResult {
  revision : Int32
  fileSize : Int32
  sourceDigest : String
  hasUnsavedEdits : Bool
  encrypted : Bool
  certified : Bool
  hasSignature : Bool
  signatures : Array[PdfSignatureInfo]
  warnings : Array[String]
}

///|
/// Request payload for `extractPdfSignatureMaterial`.
#derive(@json.FromJson)
pub(all) struct ExtractPdfSignatureMaterialRequest {
  revision : @common.RequestInt
  signatureId : String?
  index : @common.RequestInt?
  digestOnly : Bool?
  maxBytes : @common.RequestInt?
}

///|
pub extend ExtractPdfSignatureMaterialRequest with @json.FromJson::{from_json}

///|
/// Result payload returned by `extractPdfSignatureMaterial`.
pub(all) struct ExtractPdfSignatureMaterialResult {
  signatureId : String
  index : Int32
  filter : @common.RequiredNullable[String]
  subFilter : @common.RequiredNullable[String]
  name : @common.RequiredNullable[String]
  signingReason : @common.RequiredNullable[String]
  location : @common.RequiredNullable[String]
  signingTime : @common.RequiredNullable[String]
  byteRange : Array[Int32]
  coveredLength : Int32
  coversFullDocument : Bool
  incrementalUpdatesAfter : Bool
  permissionLevel : String
  structureStatus : String
  reason : String
  digestSha256 : String
  digestOnly : Bool
  contentsSlot : @common.OutputSlot
  signedDataSlot : @common.OutputSlot
  contentsBytes : Int32
  signedDataBytes : Int32
}

///|
/// Request payload for `preparePdfIncrementalSign`.
#derive(@json.FromJson)
pub(all) struct PreparePdfIncrementalSignRequest {
  revision : @common.RequestInt
  fieldName : String?
  pageId : String?
  rect : Array[@common.RequestNumber]?
  reason : String?
  location : String?
  signerName : String?
  signingTime : String?
  filter : String?
  subFilter : String?
  docMdpP : @common.RequestInt?
  reservedContentsBytes : @common.RequestInt?
  requestId : String?
}

///|
pub extend PreparePdfIncrementalSignRequest with @json.FromJson::{from_json}

///|
/// Result payload returned by `preparePdfIncrementalSign`.
#derive(ToJson)
pub(all) struct PreparePdfIncrementalSignResult {
  requestId : String
  sourceDigest : String
  revision : Int32
  byteRange : Array[Int32]
  reservedContentsBytes : Int32
  digestSha256 : String
  signedDataSlot : @common.OutputSlot
  signedDataBytes : Int32
}

///|
/// Request payload for `commitPdfIncrementalSign`.
#derive(@json.FromJson)
pub(all) struct CommitPdfIncrementalSignRequest {
  revision : @common.RequestInt
  requestId : String
  sourceDigest : String
  signatureDer : @common.AttachmentSlot
}

///|
pub extend CommitPdfIncrementalSignRequest with @json.FromJson::{from_json}

///|
/// Result payload returned by `commitPdfIncrementalSign`.
#derive(ToJson)
pub(all) struct CommitPdfIncrementalSignResult {
  requestId : String
  sourceDigest : String
  revision : Int32
  byteRange : Array[Int32]
  contentsLength : Int32
  bytes : @common.OutputSlot
}

///|
/// Request payload for `cancelPdfIncrementalSign`.
#derive(@json.FromJson)
pub(all) struct CancelPdfIncrementalSignRequest {
  revision : @common.RequestInt?
  requestId : String?
}

///|
pub extend CancelPdfIncrementalSignRequest with @json.FromJson::{from_json}

///|
/// Result payload returned by `cancelPdfIncrementalSign`.
#derive(ToJson)
pub(all) struct CancelPdfIncrementalSignResult {
  cancelled : Bool
}
