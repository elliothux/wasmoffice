///|
/// Pure, host-agnostic print job configuration, licensing, and page layout types
/// for `OP-OUT-001`.
///
/// Hosts own printer discovery, OS print dialogs, and job submission; this package
/// validates page selection, paper geometry, scaling, rotation, font print licenses,
/// and produces print-ready WOSC draw-node lists matching preview geometry.

///|
/// US Letter width in PDF points (`8.5 in * 72 pt/in`).
pub const LETTER_WIDTH_PT : Double = 612.0

///|
/// US Letter height in PDF points (`11 in * 72 pt/in`).
pub const LETTER_HEIGHT_PT : Double = 792.0

///|
/// ISO A4 width in PDF points (`210 mm`).
pub const A4_WIDTH_PT : Double = 595.28

///|
/// ISO A4 height in PDF points (`297 mm`).
pub const A4_HEIGHT_PT : Double = 841.89

///|
/// Target physical sheet size in points (`1 pt = 1/72 in`).
#derive(Eq, Debug)
pub(all) enum PrintPaperSize {
  Letter
  A4
  Custom(width_pt~ : Double, height_pt~ : Double)
}

///|
/// Returns `(width_pt, height_pt)` for this paper size before orientation swap.
pub fn PrintPaperSize::dimensions_pt(self : PrintPaperSize) -> (Double, Double) {
  match self {
    Letter => (LETTER_WIDTH_PT, LETTER_HEIGHT_PT)
    A4 => (A4_WIDTH_PT, A4_HEIGHT_PT)
    Custom(width_pt~, height_pt~) => (width_pt, height_pt)
  }
}

///|
/// Sheet orientation applied to the paper dimensions.
#derive(Eq, Debug)
pub(all) enum PrintOrientation {
  Portrait
  Landscape
}

///|
/// 1-based page selection applied to `PrintPageSource` inputs.
#derive(Eq, Debug)
pub(all) enum PrintPageRange {
  All
  Range(start_page~ : Int32, end_page~ : Int32)
  Explicit(ReadOnlyArray[Int32])
}

///|
/// Scaling strategy from source content coordinates to the printable content rect.
#derive(Eq, Debug)
pub(all) enum PrintScaleMode {
  ActualSize
  FitToPage
  Percent(Double)
}

///|
/// Decoded unpremultiplied RGBA8 image asset shared by print and vector PDF output.
#derive(Eq, Debug)
pub(all) struct OutputImageAsset {
  img_id : UInt64
  img_ver : UInt64
  width : Int32
  height : Int32
  rgba_pixels : Bytes
}

///|
/// Validates image dimensions and exact RGBA byte length (`width * height * 4`).
pub fn OutputImageAsset::validate(
  self : OutputImageAsset,
) -> Unit raise @base.CoreError {
  if self.width <= 0 || self.height <= 0 {
    raise @base.InvalidTarget(
      reason="image asset \{self.img_id}@\{self.img_ver} dimensions must be > 0, got \{self.width}x\{self.height}",
    )
  }
  let expected = self.width.to_int64() * self.height.to_int64() * 4L
  if self.rgba_pixels.length().to_int64() != expected {
    raise @base.CorruptFormat(
      part="output-image",
      reason="image asset \{self.img_id}@\{self.img_ver} byte length mismatch: expected \{expected}, got \{self.rgba_pixels.length()}",
    )
  }
}

///|
/// Font licensing decision for print and vector PDF export derived from `@fonts`.
#derive(Eq, Debug)
pub(all) struct OutputFontLicense {
  face_id : UInt64
  family : String
  permissions : @fonts.FontPermissions
  os2_version : Int32?
  fs_type_raw : Int32?
  print_allowed : Bool
  embed_allowed : Bool
}

///|
/// Derives print and embed permissions from OpenType `OS/2` version and `fsType` bits.
///
/// Restricted license fonts (`fsType & 0x0002 != 0`) forbid both printing and embedding.
/// Preview & Print (`0x0004`) permits printing and read-only embedding.
/// Editable (`0x0008`) and Installable (`0x0000`) permit printing and embedding.
/// Bitmap-only (`0x0200`) and collection fonts with no-subsetting (`0x0100`) forbid vector embedding.
pub fn OutputFontLicense::from_os2(
  face_id~ : UInt64,
  family~ : String,
  os2_version~ : Int32?,
  fs_type_raw~ : Int32?,
  is_collection~ : Bool = false,
) -> OutputFontLicense {
  let (permissions, _diagnostics) = @fonts.font_permissions_from_os2(
    os2_version,
    fs_type_raw,
    is_collection~,
  )
  let print_allowed = permissions.display_source
  let embed_allowed = permissions.embed_subset ||
    permissions.embed_full_single_face
  {
    face_id,
    family,
    permissions,
    os2_version,
    fs_type_raw,
    print_allowed,
    embed_allowed,
  }
}

///|
/// Builds a font license record from explicit `@fonts.FontPermissions` and optional overrides.
pub fn OutputFontLicense::from_permissions(
  face_id~ : UInt64,
  family~ : String,
  permissions~ : @fonts.FontPermissions,
  print_allowed? : Bool,
  embed_allowed? : Bool,
) -> OutputFontLicense {
  let p_ok = match print_allowed {
    Some(v) => v
    None => permissions.display_source
  }
  let e_ok = match embed_allowed {
    Some(v) => v
    None => permissions.embed_subset || permissions.embed_full_single_face
  }
  {
    face_id,
    family,
    permissions,
    os2_version: None,
    fs_type_raw: None,
    print_allowed: p_ok,
    embed_allowed: e_ok,
  }
}

///|
/// Builds a font license record from a catalog entry produced by `wasmoffice/fonts`.
pub fn OutputFontLicense::from_catalog_entry(
  face_id~ : UInt64,
  entry : @fonts.CatalogEntry,
) -> OutputFontLicense {
  let family = match entry.families.get(0) {
    Some(name) => name
    None => entry.source_face.face_id
  }
  let print_allowed = entry.permissions.display_source
  let embed_allowed = entry.permissions.embed_subset ||
    entry.permissions.embed_full_single_face
  {
    face_id,
    family,
    permissions: entry.permissions,
    os2_version: entry.os2_version,
    fs_type_raw: entry.fs_type_raw,
    print_allowed,
    embed_allowed,
  }
}

///|
/// Intersects two font licenses for the same face so the most restrictive permissions win.
pub fn OutputFontLicense::intersect(
  self : OutputFontLicense,
  other : OutputFontLicense,
) -> OutputFontLicense {
  let permissions = self.permissions.intersect(other.permissions)
  let os2_version = match (self.os2_version, other.os2_version) {
    (Some(v), _) => Some(v)
    (None, o) => o
  }
  let fs_type_raw = match (self.fs_type_raw, other.fs_type_raw) {
    (Some(v), _) => Some(v)
    (None, o) => o
  }
  {
    face_id: self.face_id,
    family: if self.family.is_empty() {
      other.family
    } else {
      self.family
    },
    permissions,
    os2_version,
    fs_type_raw,
    print_allowed: self.print_allowed && other.print_allowed,
    embed_allowed: self.embed_allowed && other.embed_allowed,
  }
}

///|
/// Merges base (e.g. SFNT-derived) and override license lists by `face_id`,
/// intersecting duplicate entries so overrides can only restrict permissions further.
pub fn merge_font_licenses(
  base : ReadOnlyArray[OutputFontLicense],
  overrides : ReadOnlyArray[OutputFontLicense],
) -> ReadOnlyArray[OutputFontLicense] {
  let by_id : Map[UInt64, OutputFontLicense] = Map([])
  let order : Array[UInt64] = []
  for lic in base {
    match by_id.get(lic.face_id) {
      Some(existing) => by_id[lic.face_id] = existing.intersect(lic)
      None => {
        by_id[lic.face_id] = lic
        order.push(lic.face_id)
      }
    }
  }
  for lic in overrides {
    match by_id.get(lic.face_id) {
      Some(existing) => by_id[lic.face_id] = existing.intersect(lic)
      None => {
        by_id[lic.face_id] = lic
        order.push(lic.face_id)
      }
    }
  }
  let out : Array[OutputFontLicense] = Array(capacity=order.length())
  for id in order {
    match by_id.get(id) {
      Some(lic) => out.push(lic)
      None => ()
    }
  }
  ReadOnlyArray::from_array(out)
}

///|
/// Print job configuration supplied by the caller or host print dialog.
#derive(Eq, Debug)
pub(all) struct PrintJobConfig {
  page_range : PrintPageRange
  paper_size : PrintPaperSize
  orientation : PrintOrientation
  scale : PrintScaleMode
  margin_pt : Double
  worksheet_print_area : @scene.Rect?
  slide_dimensions : (Double, Double)?
  pdf_rotation : Int32?
  font_licenses : ReadOnlyArray[OutputFontLicense]
}

///|
/// Default print configuration: all pages, US Letter, Portrait, FitToPage, 36 pt margin.
pub fn PrintJobConfig::default() -> PrintJobConfig {
  {
    page_range: All,
    paper_size: Letter,
    orientation: Portrait,
    scale: FitToPage,
    margin_pt: 36.0,
    worksheet_print_area: None,
    slide_dimensions: None,
    pdf_rotation: None,
    font_licenses: [],
  }
}

///|
/// Format-agnostic page input carrying WOSC draw nodes, glyph Unicode maps, and image assets.
#derive(Debug)
pub(all) struct PrintPageSource {
  page_index : Int32
  source_width_pt : Double
  source_height_pt : Double
  scene_nodes : ReadOnlyArray[@scene.DrawNode]
  font_glyph_unicode : Map[UInt64, Map[UInt32, String]]?
  images : ReadOnlyArray[OutputImageAsset]
}

///|
/// Computed layout mapping a source page rectangle into physical paper space (top-left y-down).
#derive(Eq, Debug)
pub(all) struct PrintPageLayout {
  source_page_index : Int32
  output_page_number : Int32
  paper_width_pt : Double
  paper_height_pt : Double
  content_rect : @scene.Rect
  source_rect : @scene.Rect
  pdf_rotation_deg : Int32
  scale_factor : Double
  offset_x_pt : Double
  offset_y_pt : Double
  transform : @scene.Mat2D
}

///|
/// One validated, transform-wrapped page ready for preview comparison, raster print, or PDF export.
#derive(Debug)
pub(all) struct PreparedPrintPage {
  layout : PrintPageLayout
  scene_nodes : ReadOnlyArray[@scene.DrawNode]
  font_glyph_unicode : Map[UInt64, Map[UInt32, String]]?
  images : ReadOnlyArray[OutputImageAsset]
}

///|
/// Complete atomic result of `prepare_print_job` (never emitted on error or cancellation).
#derive(Debug)
pub(all) struct PrintJobOutput {
  pages : ReadOnlyArray[PreparedPrintPage]
  total_source_pages : Int32
  selected_pages : Int32
  total_draw_ops : Int32
}
