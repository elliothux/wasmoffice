///|
/// One OCR text span supplied by a host `OcrProvider`.
#derive(@json.FromJson)
pub(all) struct PdfOcrItemInput {
  pageId : String
  text : String
  readingOrder : @common.RequestInt
  confidence : @common.RequestNumber
  quad : Array[@common.RequestNumber]
  coordSpace : String?
  imageWidth : @common.RequestNumber?
  imageHeight : @common.RequestNumber?
  language : String?
}

///|
pub extend PdfOcrItemInput with @json.FromJson::{from_json}

///|
/// Request payload for `applyPdfOcrLayer`.
#derive(@json.FromJson)
pub(all) struct ApplyPdfOcrLayerRequest {
  revision : @common.RequestInt
  pageId : String
  items : Array[PdfOcrItemInput]
  profile : @common.RequestProfile
  language : String?
}

///|
pub extend ApplyPdfOcrLayerRequest with @json.FromJson::{from_json}

///|
/// Result payload returned by `applyPdfOcrLayer`.
#derive(ToJson)
pub(all) struct ApplyPdfOcrLayerResult {
  pageId : String
  revision : Int32
  acceptedCount : Int32
  droppedDuplicates : Int32
  totalItems : Int32
}

///|
/// Request payload for `clearPdfOcrLayer`.
#derive(@json.FromJson)
pub(all) struct ClearPdfOcrLayerRequest {
  revision : @common.RequestInt
  pageId : String?
}

///|
pub extend ClearPdfOcrLayerRequest with @json.FromJson::{from_json}

///|
/// Result payload returned by `clearPdfOcrLayer`.
#derive(ToJson)
pub(all) struct ClearPdfOcrLayerResult {
  revision : Int32
  clearedPages : Int32
}

///|
/// Request payload for `exportSearchablePdf`.
#derive(@json.FromJson)
pub(all) struct ExportSearchablePdfRequest {
  revision : @common.RequestInt
}

///|
pub extend ExportSearchablePdfRequest with @json.FromJson::{from_json}

///|
/// Result payload returned by `exportSearchablePdf`.
#derive(ToJson)
pub(all) struct ExportSearchablePdfResult {
  revision : Int32
  bytes : @common.OutputSlot
  addedItems : Int32
  warnings : Array[String]
}
