///|
#derive(@json.FromJson)
pub(all) struct OpenPdfRequest {
  bytes : @common.AttachmentSlot
  budget : @common.PdfBudget
  password : String?
}

///|
pub extend OpenPdfRequest with @json.FromJson::{from_json}

///|
#derive(@json.FromJson)
pub(all) struct CreatePdfRequest {
  budget : @common.PdfBudget
  width : @common.RequestNumber
  height : @common.RequestNumber
}

///|
pub extend CreatePdfRequest with @json.FromJson::{from_json}

///|
#derive(@json.FromJson)
pub(all) struct SavePdfRequest {
  revision : @common.RequestInt
  maxBytes : @common.RequestInt?
}

///|
pub extend SavePdfRequest with @json.FromJson::{from_json}

///|
#derive(ToJson)
pub(all) struct SavePdfResult {
  revision : Int32
  bytes : @common.OutputSlot
}

///|
#derive(@json.FromJson)
pub(all) struct RotatePdfPagesRequest {
  revision : @common.RequestInt
  pages : Array[String]
  degrees : @common.RequestNumber
}

///|
pub extend RotatePdfPagesRequest with @json.FromJson::{from_json}

///|
#derive(@json.FromJson)
pub(all) struct SearchPdfPageRequest {
  revision : @common.RequestInt
  page : String
  query : String
  profile : @common.RequestProfile
  matchCase : Bool?
}

///|
pub extend SearchPdfPageRequest with @json.FromJson::{from_json}

///|
#derive(@json.FromJson)
pub(all) struct ExtractPdfTextRequest {
  revision : @common.RequestInt
  page : String
  profile : @common.RequestProfile
}

///|
pub extend ExtractPdfTextRequest with @json.FromJson::{from_json}

///|
#derive(@json.FromJson)
pub(all) struct ExtractPdfDocumentTextRequest {
  revision : @common.RequestInt?
  page : @common.RequestInt?
  pageId : String?
  profile : @common.RequestProfile?
}

///|
pub extend ExtractPdfDocumentTextRequest with @json.FromJson::{from_json}

///|
pub(all) struct ExtractPdfDocumentTextResult {
  text : String
}

///|
#derive(@json.FromJson)
pub(all) struct SearchPdfDocumentRequest {
  revision : @common.RequestInt?
  query : String
  page : @common.RequestInt?
  pageId : String?
  matchCase : Bool?
  profile : @common.RequestProfile?
}

///|
pub extend SearchPdfDocumentRequest with @json.FromJson::{from_json}

///|
pub(all) struct PdfDocumentSearchHit {
  page : Int32
  pageId : String
  start : Int32
  end : Int32
  quads : Array[Array[Double]]
}

///|
pub(all) struct SearchPdfDocumentResult {
  hits : Array[PdfDocumentSearchHit]
}

///|
/// A PDF page reference: string page ID or non-negative integer page index.
pub(all) enum PdfPageRef {
  Index(Int32)
  Id(String)
}

///|
pub extend PdfPageRef with @json.FromJson::{from_json}

///|
pub impl @json.FromJson for PdfPageRef with fn from_json(input, path) {
  match input {
    String(id) => Id(id)
    Number(value, ..) => {
      let index = value.to_int()
      guard value >= 0.0 && value <= 2147483647.0 && value == index.to_double() else {
        raise @json.JsonDecodeError(
          (path, "Expected a nonnegative integer page index"),
        )
      }
      Index(index)
    }
    _ =>
      raise @json.JsonDecodeError(
        (path, "Expected a PDF page string ID or nonnegative integer index"),
      )
  }
}

///|
pub impl ToJson for PdfPageRef with fn to_json(self) {
  match self {
    Id(id) => Json(id)
    Index(index) => Json(index.to_double())
  }
}

///|
#derive(@json.FromJson)
pub(all) struct RotatePdfDocumentPagesRequest {
  revision : @common.RequestInt
  pages : Array[PdfPageRef]
  degrees : @common.RequestNumber
}

///|
pub extend RotatePdfDocumentPagesRequest with @json.FromJson::{from_json}
