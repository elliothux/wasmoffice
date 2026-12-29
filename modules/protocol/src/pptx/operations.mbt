///|
#derive(@json.FromJson)
pub(all) struct OpenPptxRequest {
  bytes : @common.AttachmentSlot
  budget : @common.ArchiveBudget
  dateTime : String?
}

///|
pub extend OpenPptxRequest with @json.FromJson::{from_json}

///|
#derive(@json.FromJson)
pub(all) struct CreatePptxRequest {
  budget : @common.ArchiveBudget
  dateTime : String?
}

///|
pub extend CreatePptxRequest with @json.FromJson::{from_json}

///|
#derive(@json.FromJson)
pub(all) struct SavePptxRequest {
  revision : @common.RequestInt
}

///|
pub extend SavePptxRequest with @json.FromJson::{from_json}

///|
pub(all) struct SavePptxResult {
  bytes : @common.OutputSlot
}

///|
#derive(@json.FromJson)
pub(all) struct ExportPptxPdfRequest {
  revision : @common.RequestInt
  all : Bool
  hidden : Bool
  paper : PptxPrintPaperInput?
  outputBytes : @common.RequestInt?
}

///|
pub extend ExportPptxPdfRequest with @json.FromJson::{from_json}

///|
#derive(@json.FromJson)
pub(all) struct ReplaceAllPptxRequest {
  revision : @common.RequestInt
  text : String
  replacement : String
  slide : String?
  matchCase : Bool?
  wholeWord : Bool?
}

///|
pub extend ReplaceAllPptxRequest with @json.FromJson::{from_json}

///|
pub(all) struct ReplaceAllPptxResult {
  replacements : Int32
  state : PptxQuery
}

///|
#derive(@json.FromJson)
pub(all) struct ReplacePptxObjectImageRequest {
  revision : @common.RequestInt
  slide : String
  object : String
  bytes : @common.AttachmentSlot
}

///|
pub extend ReplacePptxObjectImageRequest with @json.FromJson::{from_json}

///|
fn pop(
  operation : String,
  request_type : String,
  result_type : String,
  visibility~ : @common.OperationVisibility = PublicCommand,
  access~ : @common.OperationAccess = ReadOnly,
  revision~ : @common.RevisionPolicy = NoRevision,
  batchable~ : Bool = false,
  attachments~ : Array[@common.AttachmentField] = [],
  decode~ : @common.DecodeStrategy = JsonValue,
) -> @common.OperationSpec {
  @common.op(
    Pptx,
    operation,
    request_type,
    result_type,
    visibility~,
    access~,
    revision~,
    batchable~,
    attachments~,
    decode~,
  )
}

///|
pub fn operations() -> Array[@common.OperationSpec] {
  let out = [
    // Internal transport & lifecycle
    pop(
      "inputLimits",
      "EmptyRequest",
      "PptxInputLimits",
      visibility=InternalTransport,
      access=Lifecycle,
    ),
    pop(
      "budget",
      "EmptyRequest",
      "ArchiveBudget",
      visibility=InternalTransport,
      access=Lifecycle,
    ),
    pop(
      "fileBudgetPptx",
      "EmptyRequest",
      "ArchiveBudget",
      visibility=InternalTransport,
      access=Lifecycle,
    ),
    pop(
      "recoveryPoint",
      "EmptyRequest",
      "RecoveryPointResult",
      visibility=InternalTransport,
      access=Lifecycle,
    ),
    pop(
      "recoveryCheck",
      "RecoveryStepRequest",
      "RecoveryPointResult",
      visibility=InternalTransport,
      access=Lifecycle,
      revision=ExplicitRevision,
    ),
    pop(
      "recoveryAdvance",
      "RecoveryStepRequest",
      "RecoveryPointResult",
      visibility=InternalTransport,
      access=Lifecycle,
      revision=ExplicitRevision,
    ),
    pop(
      "setFontCatalog",
      "SetFontCatalogRequest",
      "SetFontCatalogResult",
      visibility=InternalTransport,
      access=Lifecycle,
    ),
    pop(
      "setFontPolicy",
      "SetFontPolicyRequest",
      "FontSnapshotResult",
      visibility=InternalTransport,
      access=Lifecycle,
    ),
    pop(
      "getFontSnapshot",
      "EmptyRequest",
      "FontSnapshotResult",
      visibility=InternalTransport,
      access=Lifecycle,
    ),
    pop(
      "supplyFontResource",
      "SupplyFontResourceRequest",
      "SupplyFontResourceResult",
      visibility=InternalTransport,
      access=Lifecycle,
      attachments=[{ field: "bytes", limit: "fileBytes", }],
    ),
    pop(
      "resumeFontOperation",
      "FontOperationRequest",
      "FontResumeResult",
      visibility=InternalTransport,
      access=Lifecycle,
    ),
    pop(
      "cancelFontOperation",
      "FontOperationRequest",
      "CancelFontOperationResult",
      visibility=InternalTransport,
      access=Lifecycle,
    ),
    pop(
      "startPptxReader",
      "StartReaderRequest",
      "UnitResult",
      visibility=InternalTransport,
      access=Lifecycle,
    ),
    pop(
      "openPptxReader",
      "EmptyRequest",
      "PptxQuery",
      visibility=InternalTransport,
      access=Lifecycle,
    ),
    pop(
      "readerMetricsPptx",
      "EmptyRequest",
      "ReaderMetricsResult",
      visibility=InternalTransport,
      access=Lifecycle,
    ),
    pop(
      "supplyPptxRange",
      "SupplyRangeRequest",
      "UnitResult",
      visibility=InternalTransport,
      access=Lifecycle,
      attachments=[{ field: "bytes", limit: "rangeBytes", }],
    ),
    pop(
      "cancelPptxRange",
      "EmptyRequest",
      "UnitResult",
      visibility=InternalTransport,
      access=Lifecycle,
    ),
    pop(
      "beginPptxStream",
      "RevisionRequest",
      "StreamBeginResult",
      visibility=InternalTransport,
      access=Lifecycle,
      revision=ExplicitRevision,
    ),
    pop(
      "pullPptxStream",
      "EmptyRequest",
      "StreamChunkResult",
      visibility=InternalTransport,
      access=Lifecycle,
      decode=OutputBytesField("bytes"),
    ),
    pop(
      "cancelPptxStream",
      "EmptyRequest",
      "UnitResult",
      visibility=InternalTransport,
      access=Lifecycle,
    ),
    // Public lifecycle
    pop("createPptx", "CreatePptxRequest", "PptxQuery", access=Lifecycle),
    pop("openPptx", "OpenPptxRequest", "PptxQuery", access=Lifecycle, attachments=[
      { field: "bytes", limit: "fileBytes", },
    ]),
    pop(
      "savePptx",
      "SavePptxRequest",
      "SavePptxResult",
      access=ReadOnly,
      revision=ExplicitRevision,
      decode=DirectOutputBytes,
    ),
    // Public queries & read-only
    pop("queryPptx", "EmptyRequest", "PptxQuery", access=ReadOnly),
    pop(
      "rasterHeaderPptx",
      "RasterHeaderRequest",
      "RasterHeader",
      access=ReadOnly,
      attachments=[{ field: "bytes", limit: "imageBytes", }],
    ),
    pop("layoutPptx", "LayoutPptxRequest", "PptxLayout", access=ReadOnly),
    pop(
      "layoutShowPptx",
      "LayoutShowPptxRequest",
      "PptxShowLayout",
      access=ReadOnly,
      revision=ExplicitRevision,
    ),
    pop(
      "printLayoutPptx",
      "PrintLayoutPptxRequest",
      "PptxPrintLayout",
      access=ReadOnly,
      revision=ExplicitRevision,
    ),
    pop(
      "exportPptxPdf",
      "ExportPptxPdfRequest",
      "BytesOutput",
      access=ReadOnly,
      revision=ExplicitRevision,
      decode=DirectOutputBytes,
    ),
    pop("hitPptx", "HitPptxRequest", "PptxHit", access=ReadOnly),
    pop(
      "selectionPptx",
      "SelectionPptxRequest",
      "PptxSelectionGeometry",
      access=ReadOnly,
    ),
    pop(
      "navigatePptx",
      "NavigatePptxRequest",
      "PptxQuery",
      access=ReadOnly,
      revision=ExplicitRevision,
    ),
    pop(
      "followPptxHyperlink",
      "RevisionRequest",
      "PptxQuery",
      access=ReadOnly,
      revision=ExplicitRevision,
    ),
    pop(
      "findPptx",
      "FindPptxRequest",
      "PptxFindResult",
      access=ReadOnly,
      revision=ExplicitRevision,
    ),
    pop(
      "copyPptx",
      "RevisionRequest",
      "PptxCopyResult",
      access=ReadOnly,
      revision=ExplicitRevision,
    ),
    pop(
      "objectFragmentImagesPptx",
      "ObjectFragmentImagesPptxRequest",
      "PptxFragmentImages",
      access=ReadOnly,
      revision=ExplicitRevision,
    ),
    pop(
      "objectFragmentMediaPptx",
      "ObjectFragmentMediaPptxRequest",
      "PptxFragmentMedia",
      access=ReadOnly,
      revision=ExplicitRevision,
    ),
    pop(
      "objectFragmentResourcesPptx",
      "ObjectFragmentResourcesPptxRequest",
      "PptxFragmentResources",
      access=ReadOnly,
      revision=ExplicitRevision,
    ),
    pop(
      "mediaBytesPptx",
      "PptxResourceKeyRequest",
      "BytesOutput",
      access=ReadOnly,
      decode=DirectOutputBytes,
    ),
    pop(
      "mediaSpanPptx",
      "PptxResourceKeyRequest",
      "PptxResourceSpan",
      access=ReadOnly,
    ),
    pop(
      "imageSpanPptx",
      "PptxResourceKeyRequest",
      "PptxResourceSpan",
      visibility=InternalTransport,
      access=ReadOnly,
    ),
    pop(
      "imageHeaderPptx",
      "PptxResourceKeyRequest",
      "PptxImageHeader",
      visibility=InternalTransport,
      access=ReadOnly,
    ),
    pop(
      "prepareImagePptx",
      "PrepareImagePptxRequest",
      "PreparedImageResult",
      access=ReadOnly,
      decode=OutputBytesField("bytes"),
    ),
    pop(
      "imagePptx",
      "ImagePptxRequest",
      "PptxImageResult",
      access=ReadOnly,
      attachments=[{ field: "bytes", limit: "rgbaBytes", }],
      decode=OutputBytesField("recolored"),
    ),
    pop(
      "imageKeysPptx",
      "ImageKeysPptxRequest",
      "PptxStringList",
      access=ReadOnly,
    ),
    pop("imageKeysShowPptx", "EmptyRequest", "PptxStringList", access=ReadOnly),
    pop(
      "previewKeysPptx",
      "PreviewKeysPptxRequest",
      "PptxStringList",
      access=ReadOnly,
      revision=ExplicitRevision,
    ),
    pop(
      "previewPptx",
      "PreviewPptxRequest",
      "PptxPrintLayout",
      access=ReadOnly,
      revision=ExplicitRevision,
    ),
    pop(
      "previewOpacityPptx",
      "PreviewOpacityPptxRequest",
      "PptxPrintLayout",
      access=ReadOnly,
      revision=ExplicitRevision,
    ),
    pop(
      "previewShapeAdjustmentPptx",
      "PreviewShapeAdjustmentPptxRequest",
      "PptxPrintLayout",
      access=ReadOnly,
      revision=ExplicitRevision,
    ),
    pop(
      "previewCropPptx",
      "PreviewCropPptxRequest",
      "PptxPrintLayout",
      access=ReadOnly,
      revision=ExplicitRevision,
    ),
    pop(
      "previewPointerPptx",
      "PreviewPointerPptxRequest",
      "PptxGestureResult",
      access=ReadOnly,
      revision=ExplicitRevision,
    ),
    pop(
      "previewTransformPptx",
      "DragPptxRequest",
      "PptxGestureResult",
      access=ReadOnly,
      revision=ExplicitRevision,
    ),
    pop(
      "previewAdjustmentPptx",
      "DragPptxRequest",
      "PptxGestureResult",
      access=ReadOnly,
      revision=ExplicitRevision,
    ),
    pop(
      "previewTableDividerPptx",
      "PptxTableDividerDragRequest",
      "PptxGestureResult",
      access=ReadOnly,
      revision=ExplicitRevision,
    ),
    pop(
      "inspectPptxSlides",
      "InspectPptxSlidesRequest",
      "PptxImportInfo",
      access=ReadOnly,
      revision=ExplicitRevision,
      attachments=[{ field: "bytes", limit: "importBytes", }],
    ),
    // Public mutations & interactive gestures
    pop(
      "editPptxSlides",
      "EditPptxSlidesRequest",
      "PptxQuery",
      access=Mutating,
      revision=ExplicitRevision,
      batchable=true,
      attachments=[{ field: "change.bytes", limit: "imageBytes", }],
    ),
    pop(
      "editPptxObjects",
      "EditPptxObjectsRequest",
      "PptxQuery",
      access=Mutating,
      revision=ExplicitRevision,
      batchable=true,
      attachments=[
        { field: "change.bytes", limit: "imageOrMediaBytes", },
        { field: "change.poster", limit: "imageBytes", },
        { field: "change.header", limit: "mediaHeaderBytes", },
      ],
    ),
    pop(
      "replacePptxObjectImage",
      "ReplacePptxObjectImageRequest",
      "PptxQuery",
      access=Mutating,
      revision=ExplicitRevision,
      batchable=true,
      attachments=[{ field: "bytes", limit: "pptxReplaceImageBytes", }],
    ),
    pop(
      "selectPptx",
      "SelectPptxRequest",
      "PptxQuery",
      access=Mutating,
      revision=ExplicitRevision,
    ),
    pop(
      "replacePptx",
      "ReplacePptxRequest",
      "PptxQuery",
      access=Mutating,
      revision=ExplicitRevision,
      batchable=true,
    ),
    pop(
      "deletePptx",
      "DeletePptxRequest",
      "PptxQuery",
      access=Mutating,
      revision=ExplicitRevision,
      batchable=true,
    ),
    pop(
      "dateTimePptx",
      "DateTimePptxRequest",
      "PptxQuery",
      access=Mutating,
      revision=ExplicitRevision,
      batchable=true,
    ),
    pop(
      "replacePptxMatches",
      "ReplacePptxMatchesRequest",
      "PptxQuery",
      access=Mutating,
      revision=ExplicitRevision,
      batchable=true,
    ),
    pop(
      "pastePptxFragment",
      "PastePptxFragmentRequest",
      "PptxQuery",
      access=Mutating,
      revision=ExplicitRevision,
      batchable=true,
    ),
    pop(
      "pastePptxObjects",
      "PastePptxFragmentRequest",
      "PptxQuery",
      access=Mutating,
      revision=ExplicitRevision,
      batchable=true,
    ),
    pop(
      "importPptxSlides",
      "ImportPptxSlidesRequest",
      "PptxQuery",
      access=Mutating,
      revision=ExplicitRevision,
      attachments=[{ field: "bytes", limit: "importBytes", }],
    ),
    pop(
      "undoPptx",
      "RevisionRequest",
      "PptxQuery",
      access=Mutating,
      revision=ExplicitRevision,
    ),
    pop(
      "redoPptx",
      "RevisionRequest",
      "PptxQuery",
      access=Mutating,
      revision=ExplicitRevision,
    ),
    pop(
      "beginPptx",
      "BeginPptxRequest",
      "PptxGestureResult",
      access=Mutating,
      revision=ExplicitRevision,
    ),
    pop(
      "beginGuidePptx",
      "BeginGuidePptxRequest",
      "PptxGestureResult",
      access=Mutating,
      revision=ExplicitRevision,
    ),
    pop(
      "beginTableDividerPptx",
      "BeginTableDividerPptxRequest",
      "PptxGestureResult",
      access=Mutating,
      revision=ExplicitRevision,
    ),
    pop(
      "dragPptx",
      "DragPptxRequest",
      "PptxGestureResult",
      access=Mutating,
      revision=ExplicitRevision,
    ),
    pop(
      "transformPptx",
      "TransformPptxRequest",
      "PptxQuery",
      access=Mutating,
      revision=ExplicitRevision,
    ),
    pop(
      "commitPptxDrag",
      "CommitPptxDragRequest",
      "PptxQuery",
      access=Mutating,
      revision=ExplicitRevision,
    ),
    pop(
      "commitPptxFrame",
      "CommitPptxFrameRequest",
      "PptxQuery",
      access=Mutating,
      revision=ExplicitRevision,
    ),
    pop(
      "commitPptxTableDivider",
      "PptxTableDividerDragRequest",
      "PptxQuery",
      access=Mutating,
      revision=ExplicitRevision,
    ),
    pop(
      "finishPptx",
      "FinishPptxRequest",
      "PptxQuery",
      access=Mutating,
      revision=ExplicitRevision,
    ),
    pop(
      "cancelPptx",
      "CancelPptxRequest",
      "PptxQuery",
      access=Mutating,
      revision=ExplicitRevision,
    ),
    pop(
      "controlShowPptx",
      "ControlShowPptxRequest",
      "PptxShowState",
      access=Mutating,
      revision=ExplicitRevision,
    ),
    pop(
      "inkShowPptx",
      "InkShowPptxRequest",
      "PptxShowState",
      access=Mutating,
      revision=ExplicitRevision,
    ),
    pop(
      "mediaShowPptx",
      "MediaShowPptxRequest",
      "PptxShowState",
      access=Mutating,
      revision=ExplicitRevision,
    ),
    pop(
      "replaceAllPptx",
      "ReplaceAllPptxRequest",
      "ReplaceAllPptxResult",
      access=Mutating,
      revision=ExplicitRevision,
    ),
  ]
  for spec in p26_p28_operations() {
    out.push(spec)
  }
  for spec in p31_p35_operations() {
    out.push(spec)
  }
  for spec in p36_operations() {
    out.push(spec)
  }
  for spec in p43_operations() {
    out.push(spec)
  }
  out
}
