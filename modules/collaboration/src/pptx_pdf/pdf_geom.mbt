///|
/// Restricted PDF collaboration engine for P50 (`pdf.annotations`, `pdf.forms`).
///
/// Default-denies body text edits, page swap/rotate, certificate signing, and
/// permanent redaction during active shared writes. Enforces source generation
/// binding, rotated/cropped/scaled `quadPoints` inverse transforms, orphaned
/// thread blocking on concurrent delete+reply, atomic multi-widget logical form
/// field commits with MV-Register conflicts, JS action rejection, and controlled
/// generation replacement with history stripping on redaction.

///|
pub const PdfMaxAnnotations : Int32 = 4096

///|
pub const PdfMaxFormWidgets : Int32 = 4096

///|
pub const PdfMaxFieldTextLen : Int32 = 65_536

///|
#derive(Eq, Debug)
pub(all) enum PdfScope {
  Annotations
  Forms
}

///|
pub fn PdfScope::as_str(self : PdfScope) -> String {
  match self {
    Annotations => "pdf.annotations"
    Forms => "pdf.forms"
  }
}

///|
#derive(Eq, Debug)
pub(all) enum PdfWriteKind {
  Annotation
  FormField
  BodyText
  PageSwap
  PageRotate
  CertificateSign
  PermanentRedaction
  ScriptAction
}

///|
#derive(Eq, Debug)
pub(all) struct PdfRect {
  x0 : Double
  y0 : Double
  x1 : Double
  y1 : Double
}

///|
pub fn PdfRect::width(self : PdfRect) -> Double {
  self.x1 - self.x0
}

///|
pub fn PdfRect::height(self : PdfRect) -> Double {
  self.y1 - self.y0
}

///|
pub fn PdfRect::validate(self : PdfRect) -> Unit raise PptxPdfError {
  guard is_finite_double(self.x0) &&
    is_finite_double(self.y0) &&
    is_finite_double(self.x1) &&
    is_finite_double(self.y1) else {
    raise PptxPdfError(
      code=Unsupported,
      message="PDF rectangle contains non-finite coordinate",
    )
  }
  guard self.x1 > self.x0 && self.y1 > self.y0 else {
    raise PptxPdfError(
      code=Unsupported,
      message="PDF rectangle must have positive width and height",
    )
  }
}

///|
/// Page geometry bound to a specific PDF source generation.
#derive(Eq, Debug)
pub(all) struct PdfPageGeometry {
  page_id : String
  media_box : PdfRect
  crop_box : PdfRect
  rotation : Int32
  scale : Double
}

///|
pub fn PdfPageGeometry::validate(
  self : PdfPageGeometry,
) -> Unit raise PptxPdfError {
  self.media_box.validate()
  self.crop_box.validate()
  let eps = 1.0e-4
  guard self.crop_box.x0 >= self.media_box.x0 - eps &&
    self.crop_box.y0 >= self.media_box.y0 - eps &&
    self.crop_box.x1 <= self.media_box.x1 + eps &&
    self.crop_box.y1 <= self.media_box.y1 + eps else {
    raise PptxPdfError(
      code=Unsupported,
      message="CropBox must lie within MediaBox for page '\{self.page_id}'",
    )
  }
  guard self.rotation == 0 ||
    self.rotation == 90 ||
    self.rotation == 180 ||
    self.rotation == 270 else {
    raise PptxPdfError(
      code=Unsupported,
      message="Unsupported PDF page rotation \{self.rotation}",
    )
  }
  guard is_finite_double(self.scale) && self.scale > 0.0 else {
    raise PptxPdfError(
      code=Unsupported,
      message="PDF viewport scale must be finite and positive",
    )
  }
}

///|
/// Returns the viewport dimensions `(width, height)` after crop, rotation, and scale.
pub fn PdfPageGeometry::viewport_size(
  self : PdfPageGeometry,
) -> (Double, Double) {
  let w = self.crop_box.width() * self.scale
  let h = self.crop_box.height() * self.scale
  if self.rotation == 90 || self.rotation == 270 {
    (h, w)
  } else {
    (w, h)
  }
}

///|
/// Transforms a PDF user-space point `(ux, uy)` into viewport coordinates `(vx, vy)`
/// using top-left viewport origin and clockwise PDF page rotation.
pub fn PdfPageGeometry::user_to_viewport(
  self : PdfPageGeometry,
  ux : Double,
  uy : Double,
) -> (Double, Double) raise PptxPdfError {
  self.validate()
  guard is_finite_double(ux) && is_finite_double(uy) else {
    raise PptxPdfError(
      code=Unsupported,
      message="Non-finite PDF user-space coordinate",
    )
  }
  let eps = 1.0e-4
  let c = self.crop_box
  guard ux >= c.x0 - eps &&
    ux <= c.x1 + eps &&
    uy >= c.y0 - eps &&
    uy <= c.y1 + eps else {
    raise PptxPdfError(
      code=Unsupported,
      message="PDF user-space point (\{ux}, \{uy}) out of CropBox bounds",
    )
  }
  let s = self.scale
  match self.rotation {
    0 => ((ux - c.x0) * s, (c.y1 - uy) * s)
    90 => ((uy - c.y0) * s, (ux - c.x0) * s)
    180 => ((c.x1 - ux) * s, (uy - c.y0) * s)
    _ => ((c.y1 - uy) * s, (c.x1 - ux) * s)
  }
}

///|
/// Inverse transforms a viewport point `(vx, vy)` into PDF user-space `(ux, uy)`.
/// Rejects non-finite or out-of-viewport coordinates.
pub fn PdfPageGeometry::viewport_to_user(
  self : PdfPageGeometry,
  vx : Double,
  vy : Double,
) -> (Double, Double) raise PptxPdfError {
  self.validate()
  guard is_finite_double(vx) && is_finite_double(vy) else {
    raise PptxPdfError(
      code=Unsupported,
      message="Non-finite viewport coordinate",
    )
  }
  let (vw, vh) = self.viewport_size()
  let eps = 1.0e-4
  guard vx >= -eps && vx <= vw + eps && vy >= -eps && vy <= vh + eps else {
    raise PptxPdfError(
      code=Unsupported,
      message="Viewport point (\{vx}, \{vy}) out of page bounds (0..\{vw}, 0..\{vh})",
    )
  }
  let c = self.crop_box
  let s = self.scale
  let (ux, uy) = match self.rotation {
    0 => (c.x0 + vx / s, c.y1 - vy / s)
    90 => (c.x0 + vy / s, c.y0 + vx / s)
    180 => (c.x1 - vx / s, c.y0 + vy / s)
    _ => (c.x1 - vy / s, c.y1 - vx / s)
  }
  (round_fixed(ux, 1.0e6), round_fixed(uy, 1.0e6))
}

///|
/// Inverse transforms viewport `quadPoints` (length multiple of 8) into PDF user-space.
pub fn PdfPageGeometry::viewport_quads_to_user(
  self : PdfPageGeometry,
  quads : Array[Double],
) -> Array[Double] raise PptxPdfError {
  guard !quads.is_empty() && quads.length() % 8 == 0 else {
    raise PptxPdfError(
      code=Unsupported,
      message="Highlight quadPoints must be non-empty and a multiple of 8",
    )
  }
  let out : Array[Double] = []
  let mut i = 0
  while i < quads.length() {
    let (ux, uy) = self.viewport_to_user(quads[i], quads[i + 1])
    out.push(ux)
    out.push(uy)
    i = i + 2
  }
  out
}

///|
/// Validates PDF user-space `quadPoints` against CropBox bounds and finiteness.
pub fn PdfPageGeometry::validate_user_quads(
  self : PdfPageGeometry,
  quads : Array[Double],
) -> Unit raise PptxPdfError {
  self.validate()
  guard !quads.is_empty() && quads.length() % 8 == 0 else {
    raise PptxPdfError(
      code=Unsupported,
      message="Highlight quadPoints must be non-empty and a multiple of 8",
    )
  }
  let mut i = 0
  while i < quads.length() {
    let _ = self.user_to_viewport(quads[i], quads[i + 1])
    i = i + 2
  }
}

///|
/// Converts PDF user-space `quadPoints` back to viewport coords.
pub fn PdfPageGeometry::user_quads_to_viewport(
  self : PdfPageGeometry,
  quads : Array[Double],
) -> Array[Double] raise PptxPdfError {
  self.validate_user_quads(quads)
  let out : Array[Double] = []
  let mut i = 0
  while i < quads.length() {
    let (vx, vy) = self.user_to_viewport(quads[i], quads[i + 1])
    out.push(vx)
    out.push(vy)
    i = i + 2
  }
  out
}

///|
/// Highlight/annotation anchor matching P50 `AnnotationTarget`.
#derive(Eq, Debug)
pub(all) struct AnnotationTarget {
  generation : String
  page_id : String
  annotation_id : String
  quad_points : Array[Double]
}

///|
#derive(Eq, Debug)
pub(all) struct HighlightAnnotation {
  annotation_id : String
  generation : String
  page_id : String
  quad_points : Array[Double]
  text_anchor : String
  color : String
  author_id : String
  op_id : String
  lamport : UInt64
  mut deleted : Bool
  mut deleted_by : String
}

///|
#derive(Eq, Debug)
pub(all) struct AnnotationReply {
  reply_id : String
  parent_id : String
  page_id : String
  generation : String
  author_id : String
  text : String
  op_id : @crdt.OpId
  lamport : UInt64
}

///|
#derive(Eq, Debug)
pub(all) struct OrphanThreadRecord {
  reply_id : String
  parent_id : String
  page_id : String
  reason : String
}

///|
#derive(Eq, Debug)
pub(all) enum PdfFormFieldKind {
  Text
  Checkbox
  Radio
  Choice
}

///|
#derive(Eq, Debug)
pub(all) enum PdfFormValue {
  TextValue(String)
  BoolValue(Bool)
  ChoiceValue(String)
}

///|
fn PdfFormValue::as_digest(self : PdfFormValue) -> String {
  match self {
    TextValue(s) => "txt:" + s
    BoolValue(b) => "bool:\{b}"
    ChoiceValue(c) => "choice:" + c
  }
}

///|
#derive(Eq, Debug)
pub(all) struct PdfFormFieldDef {
  field_id : String
  kind : PdfFormFieldKind
  widget_ids : Array[String]
  read_only : Bool
  max_length : Int32
  valid_options : Array[String]
  allow_custom_value : Bool
  has_script_action : Bool
}

///|
#derive(Eq, Debug)
pub(all) struct PdfWidgetState {
  widget_id : String
  field_id : String
  mut value : PdfFormValue
  mut appearance : String
}

///|
/// One MV-Register candidate retained when concurrent writes set distinct values.
#derive(Eq, Debug)
pub(all) struct FieldValueCandidate {
  op_id : @crdt.OpId
  lamport : UInt64
  author_id : String
  value : PdfFormValue
  appearance : String
}

///|
#derive(Eq, Debug)
pub(all) enum PdfReplacementReason {
  SourceReplaced
  RedactionReplacement
  SigningReplacement
}

///|
#derive(Eq, Debug)
pub(all) enum PdfOpKind {
  AddHighlight(
    target~ : AnnotationTarget,
    text_anchor~ : String,
    color~ : String,
    from_viewport~ : Bool,
  )
  AddReply(
    reply_id~ : String,
    parent_id~ : String,
    page_id~ : String,
    text~ : String,
  )
  DeleteAnnotation(annotation_id~ : String, page_id~ : String)
  SetFormField(
    field_id~ : String,
    value~ : PdfFormValue,
    appearance~ : String,
    action_script~ : String,
  )
  AttemptRestrictedWrite(kind~ : PdfWriteKind)
}

///|
#derive(Eq, Debug)
pub(all) struct PdfLogOp {
  id : @crdt.OpId
  lamport : UInt64
  preds : Array[@crdt.OpId]
  generation : String
  author_id : String
  kind : PdfOpKind
}

///|
#derive(Eq, Debug)
pub(all) struct PdfAttachmentRef {
  generation : String
  sha256 : String
  byte_len : Int64
}

///|
#derive(Eq, Debug)
pub(all) struct PdfExportStatus {
  generation : String
  can_export_lossless : Bool
  can_save_authoritative : Bool
  has_blocking_conflicts : Bool
  orphaned_threads : Array[OrphanThreadRecord]
  conflicted_fields : Array[String]
  history_stripped : Bool
  signed_locked : Bool
}
