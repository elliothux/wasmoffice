///|
pub const OcrMaxItemsPerPage : Int32 = 8192

///|
pub const OcrMaxTextUnitsPerItem : Int32 = 4096

///|
pub const OcrMaxTextUnitsPerPage : Int32 = 131072

///|
pub const OcrMaxTotalTextUnits : Int32 = 1048576

///|
pub const OcrMaxImageDimension : Int32 = 16384

///|
pub const OcrMaxImagePixels : Int64 = 64000000L

///|
pub(all) struct PdfOcrInputItem {
  pageId : String
  text : String
  readingOrder : Int32
  confidence : Double
  quad : Array[Double]
  coordSpace : String?
  imageWidth : Double?
  imageHeight : Double?
  language : String?
}

///|
pub(all) struct PdfOcrApplyResult {
  pageId : String
  revision : Int32
  acceptedCount : Int32
  droppedDuplicates : Int32
  totalItems : Int32
}

///|
priv struct PdfOcrItem {
  text : String
  readingOrder : Int32
  /// Corners in PDF user space: [tl.x, tl.y, tr.x, tr.y, br.x, br.y, bl.x, bl.y].
  userQuad : Array[Double]
  /// Corners in display space: [tl.x, tl.y, tr.x, tr.y, br.x, br.y, bl.x, bl.y].
  displayQuad : Array[Double]
  /// Bounding box in display space: (left, top, right, bottom).
  displayBounds : (Double, Double, Double, Double)
}

///|
priv struct PdfOcrPageLayer {
  revision : Int32
  items : Array[PdfOcrItem]
}

///|
fn ocr_is_finite(value : Double) -> Bool {
  !value.is_nan() && !value.is_inf()
}

///|
fn ocr_quad_area(quad : Array[Double]) -> Double {
  let mut sum = 0.0
  for i in 0..<4 {
    let j = (i + 1) % 4
    sum += quad[i * 2] * quad[j * 2 + 1] - quad[j * 2] * quad[i * 2 + 1]
  }
  (sum * 0.5).abs()
}

///|
fn ocr_quad_bounds(quad : Array[Double]) -> (Double, Double, Double, Double) {
  let mut left = quad[0]
  let mut top = quad[1]
  let mut right = quad[0]
  let mut bottom = quad[1]
  for i = 2; i + 1 < quad.length(); i = i + 2 {
    left = left.min(quad[i])
    top = top.min(quad[i + 1])
    right = right.max(quad[i])
    bottom = bottom.max(quad[i + 1])
  }
  (left, top, right, bottom)
}

///|
fn ocr_box_area(box : (Double, Double, Double, Double)) -> Double {
  (box.2 - box.0).max(0.0) * (box.3 - box.1).max(0.0)
}

///|
fn ocr_box_intersection(
  a : (Double, Double, Double, Double),
  b : (Double, Double, Double, Double),
) -> Double {
  let iw = (a.2.min(b.2) - a.0.max(b.0)).max(0.0)
  let ih = (a.3.min(b.3) - a.1.max(b.1)).max(0.0)
  iw * ih
}

///|
fn ocr_box_iou(
  a : (Double, Double, Double, Double),
  b : (Double, Double, Double, Double),
) -> Double {
  let inter = ocr_box_intersection(a, b)
  if inter <= 0.0 {
    return 0.0
  }
  let union = ocr_box_area(a) + ocr_box_area(b) - inter
  if union <= 0.0 {
    0.0
  } else {
    inter / union
  }
}

///|
fn ocr_box_containment(
  inner : (Double, Double, Double, Double),
  outer : (Double, Double, Double, Double),
) -> Double {
  let area = ocr_box_area(inner)
  if area <= 0.0 {
    return 0.0
  }
  ocr_box_intersection(inner, outer) / area
}

///|
fn ocr_normalize_text(text : String) -> String {
  let out = StringBuilder()
  for ch in text.to_lower() {
    if !ch.is_whitespace() {
      out.write_char(ch)
    }
  }
  out.to_string()
}

///|
fn ocr_span_quad_to_text_span_quad(
  display_quad : Array[Double],
) -> Array[Double] {
  // Input OCR quad is [tl, tr, br, bl]; TextSpan/pdflite uses [bl, tl, tr, br].
  [
    display_quad[6],
    display_quad[7],
    display_quad[0],
    display_quad[1],
    display_quad[2],
    display_quad[3],
    display_quad[4],
    display_quad[5],
  ]
}

///|
fn ocr_item_em_size(display_quad : Array[Double]) -> Double {
  let dx = display_quad[6] - display_quad[0]
  let dy = display_quad[7] - display_quad[1]
  let left_edge = (dx * dx + dy * dy).sqrt()
  let dx2 = display_quad[4] - display_quad[2]
  let dy2 = display_quad[5] - display_quad[3]
  let right_edge = (dx2 * dx2 + dy2 * dy2).sqrt()
  let avg = (left_edge + right_edge) * 0.5
  if avg > 1.0 {
    avg
  } else {
    1.0
  }
}

///|
fn ocr_item_baseline_angle_deg(display_quad : Array[Double]) -> Double {
  let dx = display_quad[4] - display_quad[6]
  let dy = display_quad[5] - display_quad[7]
  if dx.abs() < 1.0e-9 && dy.abs() < 1.0e-9 {
    return 0.0
  }
  let deg = @math.atan2(dy, dx) * 180.0 / 3.141592653589793
  if deg.abs() < 0.05 {
    0.0
  } else {
    deg
  }
}

///|
fn ocr_transform_quad(
  page : SourcePage,
  input : PdfOcrInputItem,
) -> (Array[Double], Array[Double], (Double, Double, Double, Double)) raise @failure.Failure {
  guard input.quad.length() == 8 else {
    @failure.reject(
      "invalid-position", "OCR quad must contain exactly 8 finite numbers",
    )
  }
  for coord in input.quad {
    guard ocr_is_finite(coord) else {
      @failure.reject(
        "invalid-position", "OCR quad contains non-finite coordinates",
      )
    }
  }
  let coord_space = input.coordSpace.unwrap_or("display")
  guard coord_space == "display" || coord_space == "image" else {
    @failure.reject(
      "invalid-operation", "OCR coordSpace must be \"display\" or \"image\"",
    )
  }
  let eps = 1.0e-3
  let display_quad : Array[Double] = []
  if coord_space == "image" {
    guard input.imageWidth is Some(iw) &&
      input.imageHeight is Some(ih) &&
      ocr_is_finite(iw) &&
      ocr_is_finite(ih) &&
      iw > 0.0 &&
      ih > 0.0 else {
      @failure.reject(
        "invalid-position", "OCR image coordSpace requires positive finite imageWidth and imageHeight",
      )
    }
    guard iw <= OcrMaxImageDimension.to_double() &&
      ih <= OcrMaxImageDimension.to_double() &&
      iw * ih <= OcrMaxImagePixels.to_double() else {
      @failure.reject(
        "limit-exceeded", "OCR image dimensions exceed pixel budget",
      )
    }
    let sx = page.width / iw
    let sy = page.height / ih
    for i in 0..<4 {
      let ix = input.quad[i * 2]
      let iy = input.quad[i * 2 + 1]
      guard ix >= -eps && ix <= iw + eps && iy >= -eps && iy <= ih + eps else {
        @failure.reject(
          "invalid-position", "OCR quad lies outside image bounds",
        )
      }
      let dx = ix.max(0.0).min(iw) * sx
      let dy = iy.max(0.0).min(ih) * sy
      display_quad.push(dx)
      display_quad.push(dy)
    }
  } else {
    for i in 0..<4 {
      let dx = input.quad[i * 2]
      let dy = input.quad[i * 2 + 1]
      guard dx >= -eps &&
        dx <= page.width + eps &&
        dy >= -eps &&
        dy <= page.height + eps else {
        @failure.reject("invalid-position", "OCR quad lies outside page bounds")
      }
      display_quad.push(dx.max(0.0).min(page.width))
      display_quad.push(dy.max(0.0).min(page.height))
    }
  }
  let (left, top, right, bottom) = ocr_quad_bounds(display_quad)
  guard right - left > 1.0e-3 &&
    bottom - top > 1.0e-3 &&
    ocr_quad_area(display_quad) > 1.0e-4 else {
    @failure.reject("invalid-position", "OCR quad is degenerate")
  }
  let inverse = page.matrix.inverse()
  let user_quad : Array[Double] = []
  for i in 0..<4 {
    let (ux, uy) = inverse.point(display_quad[i * 2], display_quad[i * 2 + 1])
    guard ocr_is_finite(ux) && ocr_is_finite(uy) else {
      @failure.reject(
        "invalid-position", "OCR inverse transform produced non-finite coordinates",
      )
    }
    user_quad.push(ux)
    user_quad.push(uy)
  }
  (user_quad, display_quad, (left, top, right, bottom))
}

///|
fn ocr_is_duplicate_of_native(
  item : PdfOcrItem,
  native_spans : Array[TextSpan],
) -> Bool {
  let norm_ocr = ocr_normalize_text(item.text)
  if norm_ocr.is_empty() {
    return true
  }
  let ob = item.displayBounds
  let pad_y = ((ob.3 - ob.1) * 0.15).max(1.0).min(8.0)
  let pad_x = ((ob.3 - ob.1) * 0.15).max(1.0).min(8.0)
  let expanded = (ob.0 - pad_x, ob.1 - pad_y, ob.2 + pad_x, ob.3 + pad_y)
  let overlapping : Array[
    (Double, Double, TextSpan, (Double, Double, Double, Double)),
  ] = []
  for span in native_spans {
    if !span.cropVisible ||
      span.text.is_empty() ||
      span.source.has_prefix("ocr:") {
      continue
    }
    let sb = ocr_quad_bounds(span.quad)
    let norm_span = ocr_normalize_text(span.text)
    if !norm_span.is_empty() && norm_span == norm_ocr {
      let iou = ocr_box_iou(ob, sb)
      let c1 = ocr_box_containment(ob, sb)
      let c2 = ocr_box_containment(sb, ob)
      if iou >= 0.3 || c1 >= 0.5 || c2 >= 0.5 {
        return true
      }
    }
    if ocr_box_containment(sb, expanded) >= 0.5 || ocr_box_iou(ob, sb) >= 0.3 {
      overlapping.push((sb.1, sb.0, span, sb))
    }
  }
  if overlapping.is_empty() {
    return false
  }
  overlapping.sort_by((a, b) => {
    if (a.0 - b.0).abs() > 2.0 {
      a.0.compare(b.0)
    } else {
      a.1.compare(b.1)
    }
  })
  let merged_text = StringBuilder()
  let mut u_left = overlapping[0].3.0
  let mut u_top = overlapping[0].3.1
  let mut u_right = overlapping[0].3.2
  let mut u_bottom = overlapping[0].3.3
  for entry in overlapping {
    merged_text.write_string(entry.2.text)
    u_left = u_left.min(entry.3.0)
    u_top = u_top.min(entry.3.1)
    u_right = u_right.max(entry.3.2)
    u_bottom = u_bottom.max(entry.3.3)
  }
  let norm_native = ocr_normalize_text(merged_text.to_string())
  if norm_native.is_empty() {
    return false
  }
  let union_box = (u_left, u_top, u_right, u_bottom)
  let iou = ocr_box_iou(ob, union_box)
  let cont_ocr = ocr_box_containment(ob, union_box)
  let cont_native = ocr_box_containment(union_box, ob)
  let geom_match = iou >= 0.25 || cont_ocr >= 0.5 || cont_native >= 0.5
  geom_match &&
  (
    norm_native == norm_ocr ||
    norm_native.contains(norm_ocr) ||
    (
      norm_native.length() >= 3 &&
      norm_ocr.contains(norm_native) &&
      cont_native >= 0.7 &&
      iou >= 0.5
    )
  )
}

///|
fn PdfSession::validate_ocr_item_text(
  text : String,
) -> Unit raise @failure.Failure {
  guard !text.is_empty() && text.length() <= OcrMaxTextUnitsPerItem else {
    @failure.reject(
      "limit-exceeded",
      "OCR item text must contain 1 through \{OcrMaxTextUnitsPerItem} UTF-16 units",
    )
  }
  guard text.iter().any(ch => !ch.is_whitespace()) else {
    @failure.reject(
      "invalid-operation", "OCR item text cannot be whitespace only",
    )
  }
  for i in 0..<text.length() {
    let cu = text.code_unit_at(i).to_int()
    guard cu != 0 else {
      @failure.reject(
        "invalid-operation", "OCR item text cannot contain NUL bytes",
      )
    }
  }
}

///|
fn PdfSession::native_display_spans_for_ocr(
  self : PdfSession,
  page_id : String,
  supplied : @layout.TextProbe,
  profile : Map[String, String],
) -> Array[TextSpan] raise @failure.Failure {
  let saved = self.ocrLayers.get(page_id)
  if saved is Some(_) {
    self.ocrLayers.remove(page_id)
  }
  defer (if saved is Some(layer) { self.ocrLayers[page_id] = layer })
  let display = self.build_display(
    page_id,
    supplied,
    profile,
    @layout.Images::new(),
    search_only=true,
  )
  let spans = display.spans.copy()
  display.probe.close()
  spans
}

///|
/// Apply validated OCR text items onto one page at the current revision.
/// Does not mutate source PDF bytes, revision, selection, or undo history.
pub fn PdfSession::apply_ocr_layer(
  self : PdfSession,
  revision : Int32,
  page_id : String,
  items : Array[PdfOcrInputItem],
  supplied : @layout.TextProbe,
  profile : Map[String, String],
  language~ : String? = None,
) -> PdfOcrApplyResult raise @failure.Failure {
  self.check(revision)
  let page = self.page(page_id)
  guard items.length() <= OcrMaxItemsPerPage else {
    @failure.reject(
      "limit-exceeded",
      "OCR item count exceeds per-page limit of \{OcrMaxItemsPerPage}",
    )
  }
  if language is Some(lang) {
    guard lang.length() <= 64 else {
      @failure.reject(
        "limit-exceeded", "OCR language tag exceeds 64 UTF-16 units",
      )
    }
  }
  let mut other_units = 0
  for id, layer in self.ocrLayers {
    if id != page_id && layer.revision == self.revision {
      for item in layer.items {
        other_units += item.text.length()
      }
    }
  }
  let mut page_units = 0
  let prepared : Array[(Int32, Int32, PdfOcrItem)] = []
  for index, input in items {
    guard input.pageId == page_id else {
      @failure.reject(
        "invalid-page",
        "OCR item pageId \{input.pageId} does not match requested page \{page_id}",
      )
    }
    guard input.readingOrder >= 0 else {
      @failure.reject(
        "invalid-operation", "OCR readingOrder must be non-negative",
      )
    }
    guard ocr_is_finite(input.confidence) &&
      input.confidence >= 0.0 &&
      input.confidence <= 1.0 else {
      @failure.reject(
        "invalid-operation", "OCR confidence must be finite and within [0, 1]",
      )
    }
    if input.language is Some(lang) {
      guard lang.length() <= 64 else {
        @failure.reject(
          "limit-exceeded", "OCR item language tag exceeds 64 UTF-16 units",
        )
      }
    }
    PdfSession::validate_ocr_item_text(input.text)
    page_units += input.text.length()
    guard page_units <= OcrMaxTextUnitsPerPage else {
      @failure.reject("limit-exceeded", "OCR text exceeds per-page budget")
    }
    guard other_units + page_units <= OcrMaxTotalTextUnits else {
      @failure.reject("limit-exceeded", "OCR text exceeds session budget")
    }
    let (user_quad, display_quad, display_bounds) = ocr_transform_quad(
      page, input,
    )
    prepared.push(
      (
        input.readingOrder,
        index,
        {
          text: input.text,
          readingOrder: input.readingOrder,
          userQuad: user_quad,
          displayQuad: display_quad,
          displayBounds: display_bounds,
        },
      ),
    )
  }
  prepared.sort_by((a, b) => {
    if a.0 != b.0 {
      a.0.compare(b.0)
    } else {
      a.1.compare(b.1)
    }
  })
  let native_spans = self.native_display_spans_for_ocr(
    page_id, supplied, profile,
  )
  let kept : Array[PdfOcrItem] = []
  let mut dropped = 0
  for entry in prepared {
    if ocr_is_duplicate_of_native(entry.2, native_spans) {
      dropped += 1
    } else {
      kept.push(entry.2)
    }
  }
  self.ocrLayers[page_id] = { revision: self.revision, items: kept, }
  self.invalidate()
  {
    pageId: page_id,
    revision: self.revision,
    acceptedCount: kept.length(),
    droppedDuplicates: dropped,
    totalItems: items.length(),
  }
}

///|
/// Clear session OCR layer for one page (when `page_id` is given) or all pages.
pub fn PdfSession::clear_ocr_layer(
  self : PdfSession,
  revision : Int32,
  page_id~ : String? = None,
) -> Int32 raise @failure.Failure {
  self.check(revision)
  let removed = match page_id {
    Some(id) => {
      ignore(self.page(id))
      if self.ocrLayers.contains(id) {
        self.ocrLayers.remove(id)
        1
      } else {
        0
      }
    }
    None => {
      let count = self.ocrLayers.length()
      self.ocrLayers.clear()
      count
    }
  }
  if removed > 0 {
    self.invalidate()
  }
  removed
}

///|
fn PdfSession::append_ocr_spans(
  self : PdfSession,
  page : SourcePage,
  context : ContentContext,
) -> Unit raise @failure.Failure {
  guard self.ocrLayers.get(page.id) is Some(layer) &&
    layer.revision == self.revision &&
    !layer.items.is_empty() else {
    return
  }
  for index, item in layer.items {
    let text_quad = ocr_span_quad_to_text_span_quad(item.displayQuad)
    let em = ocr_item_em_size(item.displayQuad)
    if !context.chunks.is_empty() {
      let last = context.chunks[context.chunks.length() - 1]
      if !last.has_suffix("\n") && !last.has_suffix(" ") {
        context.append("\n")
      }
    }
    let start = context.units
    context.append(item.text)
    context.spans.push({
      start,
      end: context.units,
      text: item.text,
      quad: text_quad,
      horizontalEm: em,
      source: "ocr:\{item.readingOrder}:\{index}",
      mapped: true,
      invisible: false,
      cropVisible: crop_intersects(page, text_quad),
    })
  }
}

///|
/// Return deduplicated session OCR items as reading lines for HTML/Markdown/DOCX export.
pub fn PdfSession::ocr_read_lines(
  self : PdfSession,
  page_id : String,
  font_name~ : String = "Arial",
  font_identity~ : String = "",
) -> Array[PdfReadLine] {
  guard self.ocrLayers.get(page_id) is Some(layer) &&
    layer.revision == self.revision &&
    !layer.items.is_empty() else {
    return []
  }
  let lines : Array[PdfReadLine] = []
  for item in layer.items {
    let (left, top, right, bottom) = item.displayBounds
    let size = ocr_item_em_size(item.displayQuad)
    let rotation = ocr_item_baseline_angle_deg(item.displayQuad)
    lines.push({
      runs: [
        {
          text: item.text,
          font: font_name,
          identity: font_identity,
          size,
          color: "000000",
          bold: false,
          italic: false,
        },
      ],
      x: left,
      y: top,
      width: (right - left).max(0.1),
      height: (bottom - top).max(size),
      rotation,
      primitive: -1,
      lastPrimitive: -1,
    })
  }
  lines
}

///|
fn PdfSession::ocr_redaction_affected(
  self : PdfSession,
  page_id : String,
  selected : Array[PdfRedactionRegion],
) -> Array[PdfRedactionAffected] {
  guard self.ocrLayers.get(page_id) is Some(layer) &&
    layer.revision == self.revision &&
    !layer.items.is_empty() else {
    return []
  }
  let out : Array[PdfRedactionAffected] = []
  for item in layer.items {
    let (left, top, right, bottom) = item.displayBounds
    let bounds : RedactionBounds = {
      x: left,
      y: top,
      width: right - left,
      height: bottom - top,
    }
    if selected.any(region => redaction_intersects(bounds, region)) {
      out.push(redaction_affected(page_id, "ocr-text", bounds))
    }
  }
  out
}

///|
fn PdfSession::ocr_has_active_items(self : PdfSession) -> Bool {
  for _, layer in self.ocrLayers {
    if layer.revision == self.revision && !layer.items.is_empty() {
      return true
    }
  }
  false
}

///|
/// Return active OCR layer count and item count for diagnostics/tests.
pub fn PdfSession::ocr_item_count(self : PdfSession, page_id : String) -> Int32 {
  match self.ocrLayers.get(page_id) {
    Some(layer) if layer.revision == self.revision => layer.items.length()
    _ => 0
  }
}
