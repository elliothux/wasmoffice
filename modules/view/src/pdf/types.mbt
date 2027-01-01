///|
/// Public types, preview budgets, diagnostics, metrics, and result invariants
/// for on-demand visible PDF page preview into WOSC v2 scenes.

///|
/// Preview completeness status.
/// Invariant: non-empty `diagnostics` MUST always yield `PartialWithDiagnostics`.
#derive(Eq, Debug)
pub(all) enum PdfPreviewStatus {
  Complete
  PartialWithDiagnostics
}

///|
/// Structured preview diagnostic emitted when PDF content cannot be decoded,
/// represented, or matched completely without weakening integrity or budgets.
#derive(Eq, Debug)
pub(all) enum PdfPreviewDiagnostic {
  UnsupportedDecoder(obj_ref~ : @pdf_model.PdfObjRef, filter~ : String)
  MissingFont(font_name~ : String)
  PixelBudgetExceeded(
    obj_ref~ : @pdf_model.PdfObjRef,
    required_pixels~ : Int64,
    max_pixels~ : Int64,
  )
  UnsupportedColorSpace(color_space~ : String, context~ : String)
  MalformedContentStream(detail~ : String)
  UnsupportedOperator(op~ : String)
}

///|
/// Resource, stream, nesting, and operator budgets enforced during PDF preview.
#derive(Eq, Debug)
pub(all) struct PdfPreviewBudget {
  max_image_pixels : Int64
  max_resource_bytes : Int64
  max_stream_bytes : Int32
  max_form_depth : Int32
  max_ops_per_page : Int32
}

///|
/// Default preview budget (16M px/image, 64 MiB cache, 16 MiB stream, depth 16, 250k ops).
pub fn PdfPreviewBudget::default() -> PdfPreviewBudget {
  {
    max_image_pixels: 16_777_216L,
    max_resource_bytes: 67_108_864L,
    max_stream_bytes: 16 * 1024 * 1024,
    max_form_depth: 16,
    max_ops_per_page: 250_000,
  }
}

///|
/// Decoded RGBA8 image payload keyed by its PDF indirect object reference.
#derive(Eq, Debug)
pub(all) struct PdfDecodedImage {
  img_id : UInt64
  img_ver : UInt64
  obj_ref : @pdf_model.PdfObjRef
  width : Int32
  height : Int32
  rgba : Bytes
}

///|
/// Live decode, cache residency, peak byte, and eviction counters.
#derive(Eq, Debug)
pub struct PdfPreviewMetrics {
  mut parsed_pages_count : Int32
  mut decoded_content_streams : Int32
  mut decoded_image_streams : Int32
  mut active_resource_count : Int32
  mut active_resource_bytes : Int64
  mut peak_resource_bytes : Int64
  mut evicted_resource_count : Int32
}

///|
pub fn PdfPreviewMetrics::new() -> PdfPreviewMetrics {
  {
    parsed_pages_count: 0,
    decoded_content_streams: 0,
    decoded_image_streams: 0,
    active_resource_count: 0,
    active_resource_bytes: 0L,
    peak_resource_bytes: 0L,
    evicted_resource_count: 0,
  }
}

///|
pub fn PdfPreviewMetrics::snapshot(
  self : PdfPreviewMetrics,
) -> PdfPreviewMetrics {
  {
    parsed_pages_count: self.parsed_pages_count,
    decoded_content_streams: self.decoded_content_streams,
    decoded_image_streams: self.decoded_image_streams,
    active_resource_count: self.active_resource_count,
    active_resource_bytes: self.active_resource_bytes,
    peak_resource_bytes: self.peak_resource_bytes,
    evicted_resource_count: self.evicted_resource_count,
  }
}

///|
/// Complete preview result for one visible PDF page.
/// `scene_delta` carries a WOSC v2 `@scene.SceneFrame` (`Reset` or `Delta`).
#derive(Debug)
pub(all) struct PdfPagePreviewResult {
  page_index : Int32
  page_id : @base.NodeId
  page_width : Double
  page_height : Double
  rotation : Int32
  status : PdfPreviewStatus
  diagnostics : ReadOnlyArray[PdfPreviewDiagnostic]
  scene_delta : @scene.SceneFrame
  images : ReadOnlyArray[PdfDecodedImage]
  referenced_resources : ReadOnlyArray[@pdf_model.PdfObjRef]
  metrics : PdfPreviewMetrics
  was_incremental : Bool
}

///|
/// Derive preview status from diagnostics so non-empty diagnostics never report `Complete`.
pub fn pdf_preview_status(
  diagnostics : ReadOnlyArray[PdfPreviewDiagnostic],
) -> PdfPreviewStatus {
  if diagnostics.is_empty() {
    Complete
  } else {
    PartialWithDiagnostics
  }
}

///|
/// Deterministic image resource ID derived from a PDF indirect object reference.
pub fn pdf_image_id(obj_ref : @pdf_model.PdfObjRef) -> UInt64 {
  ((obj_ref.gen_num.to_uint64() & 0xFFFFUL) << 32) |
  (obj_ref.obj_num.to_uint64() & 0xFFFFFFFFUL)
}
