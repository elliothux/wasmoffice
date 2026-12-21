///|
/// Request payload for `layoutPptx`.
#derive(@json.FromJson)
pub(all) struct LayoutPptxRequest {
  profile : @common.RequestProfile
  encodedImages : Bool?
}

///|
pub extend LayoutPptxRequest with @json.FromJson::{from_json}

///|
/// Print paper layout configuration for PPTX handouts and notes pages.
#derive(@json.FromJson)
pub(all) struct PptxPrintPaperInput {
  mode : String
  perPage : @common.RequestInt
  order : String
  orientation : String
  width : @common.RequestNumber
  height : @common.RequestNumber
  margin : @common.RequestNumber
}

///|
pub extend PptxPrintPaperInput with @json.FromJson::{from_json}

///|
/// Request payload for `printLayoutPptx`.
#derive(@json.FromJson)
pub(all) struct PrintLayoutPptxRequest {
  revision : @common.RequestInt
  all : Bool
  hidden : Bool
  profile : @common.RequestProfile
  paper : PptxPrintPaperInput?
}

///|
pub extend PrintLayoutPptxRequest with @json.FromJson::{from_json}

///|
/// Request payload for `hitPptx`.
#derive(@json.FromJson)
pub(all) struct HitPptxRequest {
  layoutId : @common.RequestInt
  x : @common.RequestNumber
  y : @common.RequestNumber
  tolerance : @common.RequestNumber
  text : Bool?
}

///|
pub extend HitPptxRequest with @json.FromJson::{from_json}

///|
/// Request payload for `selectionPptx`.
#derive(@json.FromJson)
pub(all) struct SelectionPptxRequest {
  layoutId : @common.RequestInt
  gridScale : @common.RequestNumber?
}

///|
pub extend SelectionPptxRequest with @json.FromJson::{from_json}

///|
/// Request payload for `navigatePptx` using wire field `extend`.
#derive(@json.FromJson(fields(extend_flag(rename="extend"))))
pub(all) struct NavigatePptxRequest {
  revision : @common.RequestInt
  layoutId : @common.RequestInt
  direction : String
  extend_flag : Bool
}

///|
pub extend NavigatePptxRequest with @json.FromJson::{from_json}

///|
/// Request payload targeting an embedded PPTX image or media key.
#derive(@json.FromJson)
pub(all) struct PptxResourceKeyRequest {
  key : String
  preview : String?
}

///|
pub extend PptxResourceKeyRequest with @json.FromJson::{from_json}

///|
/// Request payload for `prepareImagePptx`.
#derive(@json.FromJson)
pub(all) struct PrepareImagePptxRequest {
  key : String
  preview : String?
  encodedImages : Bool?
}

///|
pub extend PrepareImagePptxRequest with @json.FromJson::{from_json}

///|
/// Request payload for `imagePptx`.
#derive(@json.FromJson)
pub(all) struct ImagePptxRequest {
  bytes : @common.AttachmentSlot
  key : String
  width : @common.RequestInt
  height : @common.RequestInt
  preview : String?
}

///|
pub extend ImagePptxRequest with @json.FromJson::{from_json}

///|
/// Request payload for `previewKeysPptx`.
#derive(@json.FromJson)
pub(all) struct PreviewKeysPptxRequest {
  revision : @common.RequestInt
  slide : String
}

///|
pub extend PreviewKeysPptxRequest with @json.FromJson::{from_json}

///|
/// Request payload for `previewPptx`.
#derive(@json.FromJson)
pub(all) struct PreviewPptxRequest {
  revision : @common.RequestInt
  slide : String
  profile : @common.RequestProfile
  currentImages : Bool?
}

///|
pub extend PreviewPptxRequest with @json.FromJson::{from_json}

///|
/// Request payload for `previewCropPptx`.
#derive(@json.FromJson)
pub(all) struct PreviewCropPptxRequest {
  resizeFrame : Bool?
  revision : @common.RequestInt
  slide : String
  crop : Array[@common.RequestNumber]
  profile : @common.RequestProfile
}

///|
pub extend PreviewCropPptxRequest with @json.FromJson::{from_json}

///|
/// Request payload for `previewOpacityPptx`.
#derive(@json.FromJson)
pub(all) struct PreviewOpacityPptxRequest {
  revision : @common.RequestInt
  slide : String
  action : String
  opacity : @common.RequestNumber
  profile : @common.RequestProfile
}

///|
pub extend PreviewOpacityPptxRequest with @json.FromJson::{from_json}

///|
/// Request payload for `previewShapeAdjustmentPptx`.
#derive(@json.FromJson)
pub(all) struct PreviewShapeAdjustmentPptxRequest {
  revision : @common.RequestInt
  slide : String
  profile : @common.RequestProfile
  name : String
  value : @common.RequiredNullable[@common.RequestNumber]
}

///|
pub extend PreviewShapeAdjustmentPptxRequest with @json.FromJson::{from_json}

///|
/// Reveal target optionally attached to `imageKeysPptx`.
#derive(@json.FromJson)
pub(all) struct PptxRevealImageTarget {
  revision : @common.RequestInt
  slide : String
  object : String
}

///|
pub extend PptxRevealImageTarget with @json.FromJson::{from_json}

///|
/// Request payload for `imageKeysPptx`.
#derive(@json.FromJson)
pub(all) struct ImageKeysPptxRequest {
  all : Bool
  hidden : Bool
  reveal : PptxRevealImageTarget?
}

///|
pub extend ImageKeysPptxRequest with @json.FromJson::{from_json}

///|
/// Request payload for `editPptxSlides`.
#derive(@json.FromJson)
pub(all) struct EditPptxSlidesRequest {
  revision : @common.RequestInt
  slide : String
  change : Json
  profile : @common.RequestProfile
}

///|
pub extend EditPptxSlidesRequest with @json.FromJson::{from_json}

///|
/// Request payload for `editPptxObjects`.
#derive(@json.FromJson)
pub(all) struct EditPptxObjectsRequest {
  revision : @common.RequestInt
  change : Json
  profile : @common.RequestProfile
}

///|
pub extend EditPptxObjectsRequest with @json.FromJson::{from_json}

///|
/// Request payload for `selectPptx`.
#derive(@json.FromJson)
pub(all) struct SelectPptxRequest {
  revision : @common.RequestInt
  slide : String
  object : String
  mode : String
  anchor : @common.RequestInt
  focus : @common.RequestInt
  objects : Array[String]
}

///|
pub extend SelectPptxRequest with @json.FromJson::{from_json}

///|
/// Request payload for `replacePptx`.
#derive(@json.FromJson)
pub(all) struct ReplacePptxRequest {
  revision : @common.RequestInt
  text : String
  profile : @common.RequestProfile
  candidateId : @common.RequestInt?
  inputGroup : @common.RequestInt?
}

///|
pub extend ReplacePptxRequest with @json.FromJson::{from_json}

///|
/// Request payload for `deletePptx`.
#derive(@json.FromJson)
pub(all) struct DeletePptxRequest {
  revision : @common.RequestInt
  backward : Bool
  profile : @common.RequestProfile
}

///|
pub extend DeletePptxRequest with @json.FromJson::{from_json}

///|
/// Request payload for `dateTimePptx`.
#derive(@json.FromJson)
pub(all) struct DateTimePptxRequest {
  revision : @common.RequestInt
  dateTime : String
  profile : @common.RequestProfile
}

///|
pub extend DateTimePptxRequest with @json.FromJson::{from_json}

///|
/// Request payload for `pastePptxFragment` and `pastePptxObjects`.
#derive(@json.FromJson)
pub(all) struct PastePptxFragmentRequest {
  revision : @common.RequestInt
  fragment : String
  profile : @common.RequestProfile
}

///|
pub extend PastePptxFragmentRequest with @json.FromJson::{from_json}

///|
/// Request payload for `objectFragmentMediaPptx`.
#derive(@json.FromJson)
pub(all) struct ObjectFragmentMediaPptxRequest {
  revision : @common.RequestInt
  fragment : String
}

///|
pub extend ObjectFragmentMediaPptxRequest with @json.FromJson::{from_json}

///|
/// Request payload for `objectFragmentImagesPptx`.
#derive(@json.FromJson)
pub(all) struct ObjectFragmentImagesPptxRequest {
  revision : @common.RequestInt
  fragment : String
  prepareImages : Bool?
}

///|
pub extend ObjectFragmentImagesPptxRequest with @json.FromJson::{from_json}

///|
/// Request payload for `objectFragmentResourcesPptx`.
#derive(@json.FromJson)
pub(all) struct ObjectFragmentResourcesPptxRequest {
  revision : @common.RequestInt
  fragment : String
  verifyImages : Bool?
}

///|
pub extend ObjectFragmentResourcesPptxRequest with @json.FromJson::{from_json}

///|
/// Search options for `findPptx` and `replacePptxMatches`.
#derive(@json.FromJson)
pub(all) struct PptxFindOptions {
  matchCase : Bool?
  wholeWord : Bool?
  all : Bool?
}

///|
pub extend PptxFindOptions with @json.FromJson::{from_json}

///|
/// Request payload for `findPptx`.
#derive(@json.FromJson)
pub(all) struct FindPptxRequest {
  revision : @common.RequestInt
  slide : String
  text : String
  options : PptxFindOptions
}

///|
pub extend FindPptxRequest with @json.FromJson::{from_json}

///|
/// Request payload for `replacePptxMatches`.
#derive(@json.FromJson)
pub(all) struct ReplacePptxMatchesRequest {
  revision : @common.RequestInt
  slide : String
  text : String
  options : PptxFindOptions
  replacement : String
  index : @common.RequiredNullable[@common.RequestInt]?
  profile : @common.RequestProfile
}

///|
pub extend ReplacePptxMatchesRequest with @json.FromJson::{from_json}

///|
/// Request payload for `inspectPptxSlides`.
#derive(@json.FromJson)
pub(all) struct InspectPptxSlidesRequest {
  revision : @common.RequestInt
  bytes : @common.AttachmentSlot
  indices : Array[@common.RequestInt]
  prepareResources : Bool?
  prepareImages : Bool?
  verifyImages : Bool?
}

///|
pub extend InspectPptxSlidesRequest with @json.FromJson::{from_json}

///|
/// Request payload for `importPptxSlides`.
#derive(@json.FromJson)
pub(all) struct ImportPptxSlidesRequest {
  revision : @common.RequestInt
  bytes : @common.AttachmentSlot
  indices : Array[@common.RequestInt]
  after : String
  profile : @common.RequestProfile
}

///|
pub extend ImportPptxSlidesRequest with @json.FromJson::{from_json}

///|
/// Two-dimensional point used by PPTX pointer drag gestures.
#derive(@json.FromJson)
pub(all) struct PptxDragPoint {
  x : @common.RequestNumber
  y : @common.RequestNumber
}

///|
pub extend PptxDragPoint with @json.FromJson::{from_json}

///|
/// Request payload for `beginGuidePptx`.
#derive(@json.FromJson)
pub(all) struct BeginGuidePptxRequest {
  revision : @common.RequestInt
  x : @common.RequestNumber
  y : @common.RequestNumber
  tolerance : @common.RequestNumber
}

///|
pub extend BeginGuidePptxRequest with @json.FromJson::{from_json}

///|
/// Request payload for `beginPptx`.
#derive(@json.FromJson)
pub(all) struct BeginPptxRequest {
  revision : @common.RequestInt
  kind : String
  candidateOnly : Bool?
}

///|
pub extend BeginPptxRequest with @json.FromJson::{from_json}

///|
/// Request payload for `beginTableDividerPptx`.
#derive(@json.FromJson)
pub(all) struct BeginTableDividerPptxRequest {
  revision : @common.RequestInt
  layoutId : @common.RequestInt
  x : @common.RequestNumber
  y : @common.RequestNumber
  tolerance : @common.RequestNumber
}

///|
pub extend BeginTableDividerPptxRequest with @json.FromJson::{from_json}

///|
/// Request payload for `previewTableDividerPptx` and `commitPptxTableDivider`.
#derive(@json.FromJson)
pub(all) struct PptxTableDividerDragRequest {
  revision : @common.RequestInt
  candidateId : @common.RequestInt
  dx : @common.RequestNumber
  dy : @common.RequestNumber
  profile : @common.RequestProfile
}

///|
pub extend PptxTableDividerDragRequest with @json.FromJson::{from_json}

///|
/// Request payload for `transformPptx`.
#derive(@json.FromJson)
pub(all) struct TransformPptxRequest {
  revision : @common.RequestInt
  candidateId : @common.RequestInt
  x : @common.RequestNumber
  y : @common.RequestNumber
  width : @common.RequestNumber
  height : @common.RequestNumber
  slidePosition : Bool?
}

///|
pub extend TransformPptxRequest with @json.FromJson::{from_json}

///|
/// Request payload for `commitPptxFrame`.
#derive(@json.FromJson)
pub(all) struct CommitPptxFrameRequest {
  revision : @common.RequestInt
  x : @common.RequestNumber
  y : @common.RequestNumber
  width : @common.RequestNumber
  height : @common.RequestNumber
  profile : @common.RequestProfile
}

///|
pub extend CommitPptxFrameRequest with @json.FromJson::{from_json}

///|
/// Request payload for `dragPptx`, `previewTransformPptx`, and `previewAdjustmentPptx`.
#derive(@json.FromJson)
pub(all) struct DragPptxRequest {
  revision : @common.RequestInt
  candidateId : @common.RequestInt?
  kind : String?
  candidateOnly : Bool?
  dx : @common.RequestNumber
  dy : @common.RequestNumber
  handle : @common.RequestInt
  start : PptxDragPoint?
  shift : Bool?
  center : Bool?
  tolerance : @common.RequestNumber?
}

///|
pub extend DragPptxRequest with @json.FromJson::{from_json}

///|
/// Request payload for `commitPptxDrag`.
#derive(@json.FromJson)
pub(all) struct CommitPptxDragRequest {
  revision : @common.RequestInt
  candidateId : @common.RequestInt?
  kind : String?
  dx : @common.RequestNumber
  dy : @common.RequestNumber
  handle : @common.RequestInt
  start : PptxDragPoint?
  shift : Bool?
  center : Bool?
  tolerance : @common.RequestNumber?
  profile : @common.RequestProfile
}

///|
pub extend CommitPptxDragRequest with @json.FromJson::{from_json}

///|
/// Request payload for `previewPointerPptx`.
#derive(@json.FromJson)
pub(all) struct PreviewPointerPptxRequest {
  revision : @common.RequestInt
  layoutId : @common.RequestInt
  kind : String
  dx : @common.RequestNumber
  dy : @common.RequestNumber
  handle : @common.RequestInt
  start : PptxDragPoint?
  shift : Bool?
  center : Bool?
  tolerance : @common.RequestNumber?
  profile : @common.RequestProfile
}

///|
pub extend PreviewPointerPptxRequest with @json.FromJson::{from_json}

///|
/// Request payload for `finishPptx`.
#derive(@json.FromJson)
pub(all) struct FinishPptxRequest {
  revision : @common.RequestInt
  candidateId : @common.RequestInt
  profile : @common.RequestProfile
}

///|
pub extend FinishPptxRequest with @json.FromJson::{from_json}

///|
/// Request payload for `cancelPptx`.
#derive(@json.FromJson)
pub(all) struct CancelPptxRequest {
  revision : @common.RequestInt
  candidateId : @common.RequestInt
}

///|
pub extend CancelPptxRequest with @json.FromJson::{from_json}

///|
/// Request payload for `layoutShowPptx`.
#derive(@json.FromJson)
pub(all) struct LayoutShowPptxRequest {
  revision : @common.RequestInt
  time : @common.RequestNumber
  profile : @common.RequestProfile
}

///|
pub extend LayoutShowPptxRequest with @json.FromJson::{from_json}

///|
/// Request payload for `controlShowPptx`.
#derive(@json.FromJson)
pub(all) struct ControlShowPptxRequest {
  revision : @common.RequestInt
  action : String
  slide : String
  time : @common.RequestNumber
  custom : String?
  layoutId : @common.RequestInt?
  x : @common.RequestNumber?
  y : @common.RequestNumber?
}

///|
pub extend ControlShowPptxRequest with @json.FromJson::{from_json}

///|
/// Request payload for `inkShowPptx`.
#derive(@json.FromJson)
pub(all) struct InkShowPptxRequest {
  revision : @common.RequestInt
  layoutId : @common.RequestInt
  time : @common.RequestNumber
  change : Json
}

///|
pub extend InkShowPptxRequest with @json.FromJson::{from_json}

///|
/// Request payload for `mediaShowPptx`.
#derive(@json.FromJson)
pub(all) struct MediaShowPptxRequest {
  revision : @common.RequestInt
  layoutId : @common.RequestInt?
  time : @common.RequestNumber
  change : Json
}

///|
pub extend MediaShowPptxRequest with @json.FromJson::{from_json}
