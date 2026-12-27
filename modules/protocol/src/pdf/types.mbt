///|
/// Five-field placement geometry for PDF text, images, fields, and annotations.
#derive(@json.FromJson)
pub(all) struct PdfPlacement {
  x : @common.RequestNumber
  y : @common.RequestNumber
  width : @common.RequestNumber
  height : @common.RequestNumber
  rotation : @common.RequestNumber
}

///|
pub extend PdfPlacement with @json.FromJson::{from_json}

///|
/// Normalized crop window applied to a PDF image object.
#derive(@json.FromJson)
pub(all) struct PdfCropWindow {
  x : @common.RequestNumber
  y : @common.RequestNumber
  width : @common.RequestNumber
  height : @common.RequestNumber
}

///|
pub extend PdfCropWindow with @json.FromJson::{from_json}

///|
/// Request payload initializing a ranged PDF reader.
#derive(@json.FromJson)
pub(all) struct StartPdfReaderRequest {
  size : @common.RequestInt
  budget : @common.PdfBudget
}

///|
pub extend StartPdfReaderRequest with @json.FromJson::{from_json}

///|
/// Request payload inspecting an upload raster window (and optionally decoding).
#derive(@json.FromJson)
pub(all) struct PdfRasterHeaderRequest {
  bytes : @common.AttachmentSlot
  offset : @common.RequestNumber
  total : @common.RequestNumber
  decode : Bool?
}

///|
pub extend PdfRasterHeaderRequest with @json.FromJson::{from_json}

///|
/// Request payload fetching optional page-scoped PDF navigation links/outlines.
#derive(@json.FromJson)
pub(all) struct PdfNavigationRequest {
  page : String?
}

///|
pub extend PdfNavigationRequest with @json.FromJson::{from_json}

///|
/// Request payload reading page text or objects with a font profile.
#derive(@json.FromJson)
pub(all) struct PdfPageReadRequest {
  revision : @common.RequestInt
  page : String
  profile : @common.RequestProfile
}

///|
pub extend PdfPageReadRequest with @json.FromJson::{from_json}

///|
/// Request payload selecting a cross-page text range.
#derive(@json.FromJson)
pub(all) struct SelectPdfRangeRequest {
  revision : @common.RequestInt
  anchorPage : String
  anchor : @common.RequestInt
  focusPage : String
  focus : @common.RequestInt
  profile : @common.RequestProfile
}

///|
pub extend SelectPdfRangeRequest with @json.FromJson::{from_json}

///|
/// Request payload reading revision-scoped PDF data with a font profile.
#derive(@json.FromJson)
pub(all) struct PdfRevisionProfileRequest {
  revision : @common.RequestInt
  profile : @common.RequestProfile
}

///|
pub extend PdfRevisionProfileRequest with @json.FromJson::{from_json}

///|
/// Request payload hit-testing coordinates inside a rendered PDF view.
#derive(@json.FromJson)
pub(all) struct HitTestPdfRequest {
  layoutId : @common.RequestInt
  x : @common.RequestNumber
  y : @common.RequestNumber
}

///|
pub extend HitTestPdfRequest with @json.FromJson::{from_json}

///|
/// Request payload updating text selection within a rendered PDF view.
#derive(@json.FromJson)
pub(all) struct SelectPdfRequest {
  layoutId : @common.RequestInt
  anchor : @common.RequestInt
  focus : @common.RequestInt
}

///|
pub extend SelectPdfRequest with @json.FromJson::{from_json}

///|
/// Request payload saving an encrypted PDF with user/owner passwords.
#derive(@json.FromJson)
pub(all) struct SaveEncryptedPdfRequest {
  revision : @common.RequestInt
  userPassword : String
  ownerPassword : String
  restrictions : Array[String]
  bytes : @common.AttachmentSlot
}

///|
pub extend SaveEncryptedPdfRequest with @json.FromJson::{from_json}

///|
/// Request payload placing a sticky note annotation on a PDF page.
#derive(@json.FromJson)
pub(all) struct AddPdfNoteRequest {
  revision : @common.RequestInt
  page : String
  x : @common.RequestNumber
  y : @common.RequestNumber
  text : String
}

///|
pub extend AddPdfNoteRequest with @json.FromJson::{from_json}

///|
/// Request payload highlighting the selection of a rendered PDF view.
#derive(@json.FromJson)
pub(all) struct HighlightPdfTextRequest {
  revision : @common.RequestInt
  layoutId : @common.RequestInt
}

///|
pub extend HighlightPdfTextRequest with @json.FromJson::{from_json}

///|
/// Request payload marking selected PDF text with highlight, underline, or strikeout.
#derive(@json.FromJson)
pub(all) struct MarkPdfTextRequest {
  revision : @common.RequestInt
  layoutId : @common.RequestInt
  kind : String
}

///|
pub extend MarkPdfTextRequest with @json.FromJson::{from_json}

///|
/// Request payload operating on an ordered list of PDF page IDs.
#derive(@json.FromJson)
pub(all) struct PdfPageOrderRequest {
  revision : @common.RequestInt
  pages : Array[String]
}

///|
pub extend PdfPageOrderRequest with @json.FromJson::{from_json}

///|
/// Request payload cropping a single PDF page.
#derive(@json.FromJson)
pub(all) struct CropPdfPageRequest {
  revision : @common.RequestInt
  page : String
  x : @common.RequestNumber
  y : @common.RequestNumber
  width : @common.RequestNumber
  height : @common.RequestNumber
}

///|
pub extend CropPdfPageRequest with @json.FromJson::{from_json}

///|
/// Request payload resizing a single PDF page with optional content scaling.
#derive(@json.FromJson)
pub(all) struct ResizePdfPageRequest {
  revision : @common.RequestInt
  page : String
  width : @common.RequestNumber
  height : @common.RequestNumber
  scaleContent : Bool
  anchor : String
}

///|
pub extend ResizePdfPageRequest with @json.FromJson::{from_json}

///|
/// Request payload importing pages from another PDF byte buffer.
#derive(@json.FromJson)
pub(all) struct InsertPdfPagesRequest {
  bytes : @common.AttachmentSlot
  revision : @common.RequestInt
  pages : Array[String]
  index : @common.RequestInt
}

///|
pub extend InsertPdfPagesRequest with @json.FromJson::{from_json}

///|
/// Request payload replacing pages with pages imported from another PDF.
#derive(@json.FromJson)
pub(all) struct ReplacePdfPagesRequest {
  bytes : @common.AttachmentSlot
  revision : @common.RequestInt
  pages : Array[String]
  index : @common.RequestInt
  replace : Array[String]
}

///|
pub extend ReplacePdfPagesRequest with @json.FromJson::{from_json}

///|
/// Request payload inserting a blank page at an index.
#derive(@json.FromJson)
pub(all) struct InsertBlankPdfPageRequest {
  revision : @common.RequestInt
  index : @common.RequestInt
  width : @common.RequestNumber
  height : @common.RequestNumber
}

///|
pub extend InsertBlankPdfPageRequest with @json.FromJson::{from_json}

///|
/// Request payload splitting a PDF into named files by page groups.
#derive(@json.FromJson)
pub(all) struct SplitPdfFilesRequest {
  revision : @common.RequestInt
  groups : Array[Array[String]]
}

///|
pub extend SplitPdfFilesRequest with @json.FromJson::{from_json}

///|
/// Request payload exporting selected PDF pages to HTML or Markdown.
#derive(@json.FromJson)
pub(all) struct ExportPdfTextRequest {
  revision : @common.RequestInt
  pages : Array[String]
  format : String
  profile : @common.RequestProfile
}

///|
pub extend ExportPdfTextRequest with @json.FromJson::{from_json}

///|
/// Request payload updating PDF document metadata fields.
#derive(@json.FromJson)
pub(all) struct SetPdfMetadataRequest {
  revision : @common.RequestInt
  fields : Map[String, String]
}

///|
pub extend SetPdfMetadataRequest with @json.FromJson::{from_json}

///|
/// Request payload splitting one PDF page into explicit rectangular regions.
#derive(@json.FromJson)
pub(all) struct SplitPdfPageRequest {
  revision : @common.RequestInt
  page : Json?
  regions : Array[PdfPlacement]
}

///|
pub extend SplitPdfPageRequest with @json.FromJson::{from_json}

///|
/// Request payload splitting one PDF page into a uniform grid.
#derive(@json.FromJson)
pub(all) struct SplitPdfPageGridRequest {
  revision : @common.RequestInt
  page : Json?
  columns : @common.RequestInt
  rows : @common.RequestInt
}

///|
pub extend SplitPdfPageGridRequest with @json.FromJson::{from_json}

///|
/// Request payload imposing multiple PDF pages onto N-up sheets.
#derive(@json.FromJson)
pub(all) struct NupPdfPagesRequest {
  revision : @common.RequestInt
  pages : Array[String]
  columns : @common.RequestInt
  rows : @common.RequestInt
  width : @common.RequestNumber
  height : @common.RequestNumber
}

///|
pub extend NupPdfPagesRequest with @json.FromJson::{from_json}

///|
/// Request payload rendering a PDF page into display commands and text spans.
#derive(@json.FromJson)
pub(all) struct RenderPdfPageRequest {
  revision : @common.RequestInt
  page : String
  profile : @common.RequestProfile
  activate : Bool?
  reuse : Bool?
}

///|
pub extend RenderPdfPageRequest with @json.FromJson::{from_json}

///|
/// Optional target pixel size when reading a PDF image resource.
#derive(@json.FromJson)
pub(all) struct PdfImageSize {
  width : @common.RequestInt
  height : @common.RequestInt
}

///|
pub extend PdfImageSize with @json.FromJson::{from_json}

///|
/// Request payload fetching an encoded or decoded image referenced by a view.
#derive(@json.FromJson)
pub(all) struct ImagePdfRequest {
  layoutId : @common.RequestInt
  key : String
  size : PdfImageSize?
  maxBytes : @common.RequestInt?
  requireRgba : Bool?
}

///|
pub extend ImagePdfRequest with @json.FromJson::{from_json}

///|
/// Request payload uploading decoded RGBA pixels for a PDF image resource.
#derive(@json.FromJson)
pub(all) struct DecodedImagePdfRequest {
  bytes : @common.AttachmentSlot
  layoutId : @common.RequestInt
  key : String
  width : @common.RequestInt
  height : @common.RequestInt
}

///|
pub extend DecodedImagePdfRequest with @json.FromJson::{from_json}

///|
/// Request payload converting PDF pages to DOCX, XLSX, or PPTX.
#derive(@json.FromJson)
pub(all) struct ConvertPdfOfficeRequest {
  revision : @common.RequestInt
  pages : Array[String]
  format : String
  acceptLoss : Bool
  budget : @common.ArchiveBudget
  profile : @common.RequestProfile
}

///|
pub extend ConvertPdfOfficeRequest with @json.FromJson::{from_json}

///|
/// Redaction rectangle scoped to a PDF page ID.
#derive(@json.FromJson)
pub(all) struct PdfRedactionRegion {
  page : String
  x : @common.RequestNumber
  y : @common.RequestNumber
  width : @common.RequestNumber
  height : @common.RequestNumber
}

///|
pub extend PdfRedactionRegion with @json.FromJson::{from_json}

///|
/// Request payload previewing or exporting PDF redaction regions.
#derive(@json.FromJson)
pub(all) struct PdfRedactionRequest {
  revision : @common.RequestInt
  regions : Array[PdfRedactionRegion]
  profile : @common.RequestProfile
}

///|
pub extend PdfRedactionRequest with @json.FromJson::{from_json}

///|
/// Request payload targeting one PDF annotation by page and ID.
#derive(@json.FromJson)
pub(all) struct PdfAnnotationRequest {
  revision : @common.RequestInt
  page : String
  annotation : String
}

///|
pub extend PdfAnnotationRequest with @json.FromJson::{from_json}

///|
/// Visual style input for PDF annotations.
#derive(@json.FromJson)
pub(all) struct PdfAnnotationStyleInput {
  placement : PdfPlacement
  color : String
  opacity : @common.RequestNumber
  border : @common.RequestNumber
  author : String
  text : String
  appearance : Json?
}

///|
pub extend PdfAnnotationStyleInput with @json.FromJson::{from_json}

///|
/// Request payload editing style or appearance of an existing annotation.
#derive(@json.FromJson)
pub(all) struct EditPdfAnnotationRequest {
  revision : @common.RequestInt
  page : String
  annotation : String
  style : PdfAnnotationStyleInput
}

///|
pub extend EditPdfAnnotationRequest with @json.FromJson::{from_json}

///|
/// Request payload replying to an annotation thread.
#derive(@json.FromJson)
pub(all) struct ReplyPdfAnnotationRequest {
  revision : @common.RequestInt
  page : String
  annotation : String
  text : String
  author : String
}

///|
pub extend ReplyPdfAnnotationRequest with @json.FromJson::{from_json}

///|
/// Request payload updating text content on an existing annotation.
#derive(@json.FromJson)
pub(all) struct UpdatePdfAnnotationRequest {
  revision : @common.RequestInt
  page : String
  annotation : String
  text : String
}

///|
pub extend UpdatePdfAnnotationRequest with @json.FromJson::{from_json}

///|
/// Request payload adding an ink stroke or handwritten signature annotation.
#derive(@json.FromJson)
pub(all) struct AddPdfInkAnnotationRequest {
  revision : @common.RequestInt
  page : String
  style : PdfAnnotationStyleInput
  strokes : Array[Array[@common.RequestNumber]]
  signature : Bool
}

///|
pub extend AddPdfInkAnnotationRequest with @json.FromJson::{from_json}

///|
/// Request payload adding a raster stamp or signature annotation.
#derive(@json.FromJson)
pub(all) struct AddPdfStampAnnotationRequest {
  bytes : @common.AttachmentSlot
  revision : @common.RequestInt
  page : String
  style : PdfAnnotationStyleInput
  pixelWidth : @common.RequestInt
  pixelHeight : @common.RequestInt
  signature : Bool
}

///|
pub extend AddPdfStampAnnotationRequest with @json.FromJson::{from_json}

///|
/// Drawing annotation specification input.
#derive(@json.FromJson)
pub(all) struct PdfDrawingAnnotationInput {
  kind : String
  placement : PdfPlacement
  points : Array[@common.RequestNumber]
  color : String
  opacity : @common.RequestNumber
  border : @common.RequestNumber
  author : String
  text : String
  arrow : Bool
  appearance : Json?
}

///|
pub extend PdfDrawingAnnotationInput with @json.FromJson::{from_json}

///|
/// Request payload adding a geometric or free-text annotation.
#derive(@json.FromJson)
pub(all) struct AddPdfDrawingAnnotationRequest {
  revision : @common.RequestInt
  page : String
  spec : PdfDrawingAnnotationInput
}

///|
pub extend AddPdfDrawingAnnotationRequest with @json.FromJson::{from_json}

///|
/// Choice or list option pair for a PDF form field.
#derive(@json.FromJson)
pub(all) struct PdfFieldOption {
  value : String
  label : String
}

///|
pub extend PdfFieldOption with @json.FromJson::{from_json}

///|
/// Form field design specification input.
#derive(@json.FromJson)
pub(all) struct PdfFieldSpecInput {
  name : String
  tooltip : String
  kind : String
  placement : PdfPlacement
  options : Array[PdfFieldOption]
  value : Json
  defaultValue : Json
  readOnly : Bool
  required : Bool
  multiline : Bool
  multiSelect : Bool
  maxLength : @common.RequestInt
  font : String
  size : @common.RequestNumber
  color : String
  background : String
  border : @common.RequestNumber
}

///|
pub extend PdfFieldSpecInput with @json.FromJson::{from_json}

///|
/// Form field widget design specification input.
#derive(@json.FromJson)
pub(all) struct PdfFieldWidgetInput {
  id : String
  page : String
  placement : PdfPlacement
  border : @common.RequestNumber
  borderColor : String
  background : String
  exportValue : String
}

///|
pub extend PdfFieldWidgetInput with @json.FromJson::{from_json}

///|
/// Request payload targeting a PDF form field by ID.
#derive(@json.FromJson)
pub(all) struct PdfFieldRequest {
  revision : @common.RequestInt
  field : String
}

///|
pub extend PdfFieldRequest with @json.FromJson::{from_json}

///|
/// Request payload renaming a PDF form field.
#derive(@json.FromJson)
pub(all) struct RenamePdfFieldRequest {
  revision : @common.RequestInt
  field : String
  name : String
}

///|
pub extend RenamePdfFieldRequest with @json.FromJson::{from_json}

///|
/// Request payload duplicating a PDF form field with an offset.
#derive(@json.FromJson)
pub(all) struct DuplicatePdfFieldRequest {
  revision : @common.RequestInt
  field : String
  name : String
  dx : @common.RequestNumber
  dy : @common.RequestNumber
}

///|
pub extend DuplicatePdfFieldRequest with @json.FromJson::{from_json}

///|
/// Request payload creating a new PDF form field on a page.
#derive(@json.FromJson)
pub(all) struct CreatePdfFieldRequest {
  revision : @common.RequestInt
  page : String
  spec : PdfFieldSpecInput
  profile : @common.RequestProfile
}

///|
pub extend CreatePdfFieldRequest with @json.FromJson::{from_json}

///|
/// Request payload updating a PDF form field and its widgets.
#derive(@json.FromJson)
pub(all) struct UpdatePdfFieldDesignRequest {
  revision : @common.RequestInt
  field : String
  spec : PdfFieldSpecInput
  widgets : Array[PdfFieldWidgetInput]
  profile : @common.RequestProfile
}

///|
pub extend UpdatePdfFieldDesignRequest with @json.FromJson::{from_json}

///|
/// Request payload updating the value of a PDF form field.
#derive(@json.FromJson)
pub(all) struct SetPdfFieldValueRequest {
  revision : @common.RequestInt
  field : String
  value : Json
  profile : @common.RequestProfile
}

///|
pub extend SetPdfFieldValueRequest with @json.FromJson::{from_json}

///|
/// Text, watermark, header, footer, or page-number specification input.
#derive(@json.FromJson)
pub(all) struct PdfTextSpecInput {
  placement : PdfPlacement
  text : String
  font : String
  size : @common.RequestNumber
  color : String
  role : String
  foreground : Bool
}

///|
pub extend PdfTextSpecInput with @json.FromJson::{from_json}

///|
/// Request payload adding text or page numbers across PDF pages.
#derive(@json.FromJson)
pub(all) struct PdfAddTextRequest {
  revision : @common.RequestInt
  pages : Array[String]
  spec : PdfTextSpecInput
  profile : @common.RequestProfile
}

///|
pub extend PdfAddTextRequest with @json.FromJson::{from_json}

///|
/// Request payload replacing an existing PDF text object.
#derive(@json.FromJson)
pub(all) struct ReplacePdfTextRequest {
  revision : @common.RequestInt
  page : String
  object : String
  spec : PdfTextSpecInput
  profile : @common.RequestProfile
}

///|
pub extend ReplacePdfTextRequest with @json.FromJson::{from_json}

///|
/// Request payload inserting or replacing an image object on a PDF page.
#derive(@json.FromJson)
pub(all) struct AddPdfImageRequest {
  bytes : @common.AttachmentSlot
  revision : @common.RequestInt
  page : String
  placement : PdfPlacement
  pixelWidth : @common.RequestInt
  pixelHeight : @common.RequestInt
  profile : @common.RequestProfile
  replace : String?
}

///|
pub extend AddPdfImageRequest with @json.FromJson::{from_json}

///|
/// Request payload moving or resizing a PDF page object.
#derive(@json.FromJson)
pub(all) struct MovePdfObjectRequest {
  revision : @common.RequestInt
  page : String
  object : String
  placement : PdfPlacement
  profile : @common.RequestProfile
}

///|
pub extend MovePdfObjectRequest with @json.FromJson::{from_json}

///|
/// Request payload deleting a PDF page object.
#derive(@json.FromJson)
pub(all) struct DeletePdfObjectRequest {
  revision : @common.RequestInt
  page : String
  object : String
  profile : @common.RequestProfile
}

///|
pub extend DeletePdfObjectRequest with @json.FromJson::{from_json}

///|
/// Request payload cropping a PDF image object.
#derive(@json.FromJson)
pub(all) struct CropPdfImageRequest {
  revision : @common.RequestInt
  page : String
  object : String
  crop : PdfCropWindow
  profile : @common.RequestProfile
}

///|
pub extend CropPdfImageRequest with @json.FromJson::{from_json}
