///|
/// Public types for true vector PDF 1.7 export (`OP-OUT-002`).
///
/// Consumes device-independent WOSC draw nodes, optional explicit text runs,
/// decoded RGBA image assets, and `@fonts` license metadata. Zero Office/OOXML
/// module dependencies and zero full-page rasterization.

///|
/// Explicit positioned text run emitting selectable PDF text operators directly.
#derive(Eq, Debug)
pub(all) struct VectorTextRun {
  face_id : UInt64
  font_size : Double
  x : Double
  y : Double
  text : String
  color : @scene.Rgba8
}

///|
/// Per-page input for `export_vector_pdf` in top-left y-down point coordinates.
#derive(Debug)
pub(all) struct VectorPdfPageInput {
  page_width_pt : Double
  page_height_pt : Double
  scene_nodes : ReadOnlyArray[@scene.DrawNode]
  text_runs : ReadOnlyArray[VectorTextRun]
  font_glyph_unicode : Map[UInt64, Map[UInt32, String]]?
  images : ReadOnlyArray[@print.OutputImageAsset]
}

///|
/// Raw SFNT/TTC font binary supplied for licensed TrueType embedding and reverse
/// OpenType GID-to-Unicode `/ToUnicode` generation.
#derive(Eq, Debug)
pub(all) struct VectorPdfFontProgram {
  face_id : UInt64
  sfnt_bytes : Bytes
  face_index : Int32
}

///|
/// Options controlling PDF 1.7 serialization and font export licensing checks.
#derive(Eq, Debug)
pub(all) struct VectorPdfOptions {
  title : String?
  producer : String
  compress_streams : Bool
  font_licenses : ReadOnlyArray[@print.OutputFontLicense]
  require_explicit_font_license : Bool
  embed_font_requested : Bool
  lossy_fallback : Bool
}

///|
/// Default vector PDF export options with FlateDecode stream compression enabled,
/// TrueType font embedding enabled when SFNT font programs are supplied, and
/// strict fail-closed Unicode font coverage (`lossy_fallback = false`).
pub fn VectorPdfOptions::default() -> VectorPdfOptions {
  {
    title: None,
    producer: "WasmOffice Vector PDF Exporter",
    compress_streams: true,
    font_licenses: [],
    require_explicit_font_license: false,
    embed_font_requested: true,
    lossy_fallback: false,
  }
}

///|
/// Quantitative vector-preservation telemetry reported for every exported PDF.
#derive(Eq, Debug)
pub(all) struct VectorPdfMetrics {
  page_count : Int32
  vector_path_ops : Int32
  vector_rect_ops : Int32
  text_draw_ops : Int32
  image_xobjects : Int32
  ext_gstate_count : Int32
  shading_count : Int32
  full_page_raster_fallbacks : Int32
  substituted_glyph_count : Int32
  missing_codepoints : ReadOnlyArray[Int32]
}

///|
/// Atomic result of `export_vector_pdf` containing complete `%PDF-1.7` bytes and metrics.
#derive(Eq, Debug)
pub(all) struct VectorPdfResult {
  pdf_bytes : Bytes
  metrics : VectorPdfMetrics
}
