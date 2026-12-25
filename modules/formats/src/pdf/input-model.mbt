///|
pub const PageOperationCount : Int32 = 1024

///|
const PdfFileBytes : Int32 = 67108864

///|
pub const PdfRangeFileBytes : Int32 = 536870912

///|
#derive(ToJson)
pub(all) struct PdfBudget {
  fileBytes : Int32
  objects : Int32
  objectNumber : Int32
  pages : Int32
  revisions : Int32
  depth : Int32
  streamBytes : Int32
  decodedBytes : Int32
  steps : Int32
  outputBytes : Int32
}

///|
pub extend PdfBudget with ToJson::{to_json}

///|
pub fn PdfBudget::default() -> PdfBudget {
  {
    fileBytes: PdfFileBytes,
    objects: 100000,
    objectNumber: 1000000,
    pages: 1024,
    revisions: 128,
    depth: 64,
    streamBytes: 16777216,
    decodedBytes: 67108864,
    steps: 10000000,
    outputBytes: 67108864,
  }
}

///|
/// Defaults for a seekable PDF source and streamed output.
pub fn PdfBudget::range_default() -> PdfBudget {
  {
    ..PdfBudget::default(),
    fileBytes: PdfRangeFileBytes,
    outputBytes: PdfRangeFileBytes,
  }
}

///|
fn PdfBudget::validate(
  self : PdfBudget,
  defaults : PdfBudget,
) -> Unit raise @failure.Failure {
  guard self.to_json() is Object(values) && defaults.to_json() is Object(maxima) else {
    @failure.reject("invalid-budget", "Invalid PDF budget")
  }
  for key, value in values {
    guard value is Number(n, ..) &&
      maxima.get(key) is Some(Number(maximum, ..)) &&
      n > 0 &&
      n <= maximum else {
      @failure.reject(
        "invalid-budget",
        "PDF budget must be positive and bounded: " + key,
      )
    }
  }
}

///|
struct SourcePage {
  number : Int32
  generation : Int32
  id : String
  resources : @syntax.PdfObject
  media : @syntax.PdfObject
  crop : @syntax.PdfObject
  rotate : Int32
  unit : Double
  width : Double
  height : Double
  matrix : @layout.Matrix
}

///|
priv struct TextSpan {
  start : Int32
  end : Int32
  text : String
  quad : Array[Double]
  horizontalEm : Double
  source : String
  mapped : Bool
  invisible : Bool
  cropVisible : Bool
}

///|
#derive(ToJson)
pub struct PdfText {
  page : String
  revision : Int32
  text : String
  priv spans : Array[TextSpan]
  complete : Bool
  diagnostics : Array[String]
}

///|
pub extend PdfText with ToJson::{to_json}

///|
#derive(ToJson)
pub struct PdfSearchHit {
  start : Int32
  end : Int32
  quads : Array[Array[Double]]
}

///|
pub extend PdfSearchHit with ToJson::{to_json}

///|
#derive(ToJson)
pub struct PdfSearch {
  page : String
  revision : Int32
  complete : Bool
  hits : Array[PdfSearchHit]
  diagnostics : Array[String]
}

///|
pub extend PdfSearch with ToJson::{to_json}

///|
#derive(ToJson)
pub struct PdfSelection {
  page : String
  layoutId : Int32
  revision : Int32
  anchor : Int32
  focus : Int32
  quads : Array[Array[Double]]
}

///|
pub extend PdfSelection with ToJson::{to_json}

///|
pub struct PdfHit {
  page : String
  layoutId : Int32
  revision : Int32
  offset : Int32
  annotation : String?
}

///|
pub impl ToJson for PdfHit with fn to_json(self) {
  {
    "page": self.page,
    "layoutId": self.layoutId,
    "revision": self.revision,
    "offset": self.offset,
    "annotation": self.annotation.map(Json::string).unwrap_or(Json::null()),
  }
}

///|
pub extend PdfHit with ToJson::{to_json}

///|
impl ToJson for TextSpan with fn to_json(self) {
  {
    "start": self.start,
    "end": self.end,
    "text": self.text,
    "quad": self.quad,
    "source": self.source,
    "mapped": self.mapped,
    "invisible": self.invisible,
  }
}

///|
type PdfDisplaySpan = (Int32, Int32, String, Array[Double], String, Bool, Bool)

///|
fn TextSpan::display_span(self : TextSpan) -> PdfDisplaySpan {
  let quad = match self.quad {
    [x0, y0, x1, y1, x2, y2, x3, y3] if x0.reinterpret_as_uint64() ==
      x1.reinterpret_as_uint64() &&
      y1.reinterpret_as_uint64() == y2.reinterpret_as_uint64() &&
      x2.reinterpret_as_uint64() == x3.reinterpret_as_uint64() &&
      y3.reinterpret_as_uint64() == y0.reinterpret_as_uint64() =>
      [x0, y0, x2, y2]
    _ => self.quad
  }
  (
    self.start,
    self.end,
    self.text,
    quad,
    self.source,
    self.mapped,
    self.invisible,
  )
}

///|
#derive(ToJson)
priv struct PdfDisplayContent {
  revision : Int32
  page : String
  images : Array[String]
  text : String
  spans : Array[PdfDisplaySpan]
  textComplete : Bool
  displayComplete : Bool
  diagnostics : Array[String]
}

///|
struct PageDisplay {
  mut response : (PdfDisplayContent, Json, Bytes)?
  extraction : PdfExtractionData?
  sources : Array[PdfSourceObject]
  profile : Map[String, String]
  supplied_fonts : String
  resources : @layout.Images
  imageBytes : Int32
  page : String
  id : Int32
  revision : Int32
  region : @layout.DrawingRegion
  text : String
  spans : Array[TextSpan]
  annotationHits : Array[PdfAnnotationHit]
  textComplete : Bool
  displayComplete : Bool
  diagnostics : Array[String]
  images : Array[String]
  jpeg : Map[String, JpegImage]
  flateImages : Map[String, FlateImage]
  deferredImages : Map[String, DeferredPdfImage]
  temporary : Bool
  probe : @layout.TextProbe
  outlines : Array[@layout.Outline]
}

///|
priv struct PdfAnnotationHit {
  id : String
  bounds : @layout.Border
}

///|
priv struct JpegImage {
  bytes : Bytes
  width : Int32
  height : Int32
  preview : (Int32, Int32)?
  blocks : Int32
  decode : Array[Double]
  alpha : Bytes?
  flateMask : (@syntax.PdfObject, Array[Double])?
  matte : Array[Double]?
  profile : IccProfile?
}

///|
priv struct ObjectChange {
  number : Int32
  generation : Int32
  before : @syntax.PdfObject?
  after : @syntax.PdfObject
}

///|
struct PdfHistory {
  beforeTrailer : @syntax.PdfObject
  afterTrailer : @syntax.PdfObject
  changes : Array[ObjectChange]
  bytes : Int32
  beforePage : String
  afterPage : String
  beforeSelection : (Int32, Int32)
  beforeState : Int32
  afterState : Int32
  overlay_only : Bool
}

///|
pub struct PdfSession {
  document : @pdflite.PdfDocument
  mut original : Bytes
  priv mut ranged : PdfRangeDocument?
  budget : PdfBudget
  generations : Map[Int32, Int32]
  mut pages : Array[SourcePage]
  priv mut page_dependencies : PageTreeDependencies
  mut revision : Int32
  mut layoutId : Int32
  mut display : PageDisplay?
  views : Map[Int32, PageDisplay]
  priv searchCache : Map[String, PdfText]
  priv mut encodedDisplay : (PdfDisplayContent, String)?
  priv mut baseDisplay : PdfBaseDisplay?
  priv mut overlayIndex : PdfOverlayIndex
  priv mut editView : @pdflite.PdfDocument?
  mut current : String
  mut selection : (Int32, Int32)
  mut textRange : (String, Int32, String, Int32)?
  mut nextObject : Int32
  mut stateId : Int32
  mut nextState : Int32
  undo : Array[PdfHistory]
  redo : Array[PdfHistory]
  mut historyBytes : Int32
  mut readOnlyReason : String
  permissions : PdfPermissions
  priv recoveryDiagnostics : Array[String]
  priv mut sourceWritesChecked : Bool
  priv ocrLayers : Map[String, PdfOcrPageLayer]
  priv mut pendingSign : PdfPendingSign?
  priv mut nextSignRequest : Int32
  mut closed : Bool
}

///|
let pdf_layout_serial : Ref[Int32] = Ref(0)

///|
fn[T] pdf_bound(
  budget : PdfBudget,
  operation : () -> T raise,
  headroom~ : Ref[(Int32, Int32)?]? = None,
) -> T raise @failure.Failure {
  let owner = !@pdfcore.sdk_active()
  if owner {
    @pdfcore.sdk_begin(
      budget.streamBytes,
      budget.decodedBytes,
      budget.steps,
      budget.depth,
      budget.objects,
      budget.objectNumber,
      budget.revisions,
    )
  }
  let result = operation() catch {
    error => {
      let exceeded = if owner {
        @pdfcore.sdk_end()
      } else {
        @pdfcore.sdk_exhausted()
      }
      if exceeded {
        @failure.reject("limit-exceeded", "PDF operation budget exceeded")
      }
      match error {
        @failure.Failure(..) as failure => raise failure
        @pdfcore.PdfError::FlateOutputLimitExceeded(_) =>
          @failure.reject("limit-exceeded", "PDF decoded stream exceeds budget")
        @pdfcore.PdfError::SoftError(message)
        | @pdfcore.PdfError::HardError(message) =>
          @failure.reject("invalid-pdf", message)
        _ =>
          @failure.reject(
            "invalid-pdf",
            "PDF operation failed: " + error.to_string(),
          )
      }
    }
  }
  let exhausted = @pdfcore.sdk_exhausted()
  if owner {
    if !exhausted && headroom is Some(headroom) {
      // Sample only after the complete render. A failed sample must not change its outcome.
      let steps = budget.steps / 2
      let decoded = @pdfcore.sdk_decode_limit(budget.decodedBytes)
      if steps > 0 && decoded > 0 && @pdfcore.sdk_allow(steps) {
        headroom.val = Some((steps, decoded))
      }
    }
    ignore(@pdfcore.sdk_end())
  }
  guard !exhausted else {
    @failure.reject("limit-exceeded", "PDF operation budget exceeded")
  }
  result
}

///|
fn PdfSession::check(
  self : PdfSession,
  revision : Int32,
) -> Unit raise @failure.Failure {
  guard !self.closed else {
    @failure.reject("closed-session", "PDF session is closed")
  }
  guard revision == self.revision else {
    @failure.reject("stale-revision", "PDF revision changed")
  }
}

///|
pub fn PdfSession::close(self : PdfSession) -> Unit {
  self.closed = true
  self.original = b""
  self.ranged = None
  self.pages = []
  self.undo.clear()
  self.redo.clear()
  for _, display in self.views {
    display.probe.close()
  }
  self.views.clear()
  self.searchCache.clear()
  self.encodedDisplay = None
  self.clear_base_display()
  self.overlayIndex = PdfOverlayIndex::new()
  self.editView = None
  self.display = None
  self.document.sdk_clear()
  self.generations.clear()
  self.ocrLayers.clear()
  self.pendingSign = None
  self.historyBytes = 0
}
