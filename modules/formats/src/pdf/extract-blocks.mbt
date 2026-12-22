///|
priv struct ExtractedGlyph {
  text : String
  startUtf16 : Int32
  endUtf16 : Int32
  displayStartUtf16 : Int32
  displayEndUtf16 : Int32
  quad : Array[Double]
  mapped : Bool
  invisible : Bool
}

///|
priv struct ExtractedLine {
  text : String
  startUtf16 : Int32
  endUtf16 : Int32
  quad : Array[Double]
  left : Double
  top : Double
  right : Double
  bottom : Double
  d_left : Double
  d_top : Double
  d_right : Double
  d_bottom : Double
  height : Double
  glyphs : Array[ExtractedGlyph]
}

///|
priv struct ExtractedBlock {
  id : String
  kind : String
  text : String
  quad : Array[Double]
  lines : Array[ExtractedLine]
}

///|
priv struct ExtractedPageData {
  page : Int32
  pageId : String
  revision : Int32
  width : Double
  height : Double
  cropBox : Array[Double]
  rotation : Int32
  displayMatrix : @layout.Matrix
  blocks : Array[ExtractedBlock]
  reason : String?
  uncertainColumns : Bool
  diagnostics : Array[String]
  textComplete : Bool
  displayComplete : Bool
}

///|
priv struct FilteredSpan {
  text : String
  displayStart : Int32
  displayEnd : Int32
  left : Double
  top : Double
  right : Double
  bottom : Double
  d_left : Double
  d_top : Double
  d_right : Double
  d_bottom : Double
  em : Double
  userQuad : Array[Double]
  mapped : Bool
  invisible : Bool
}

///|
fn unrotate_display_point(
  x : Double,
  y : Double,
  rotate : Int32,
) -> (Double, Double) {
  match rotate {
    90 => (y, -x)
    180 => (-x, -y)
    270 => (-y, x)
    _ => (x, y)
  }
}

///|
fn unrotated_quad_bounds(
  quad : Array[Double],
  rotate : Int32,
) -> (Double, Double, Double, Double) {
  if quad.length() < 2 {
    return (0.0, 0.0, 0.0, 0.0)
  }
  let (x0, y0) = unrotate_display_point(quad[0], quad[1], rotate)
  let mut left = x0
  let mut right = x0
  let mut top = y0
  let mut bottom = y0
  for i = 2; i + 1 < quad.length(); i = i + 2 {
    let (ux, uy) = unrotate_display_point(quad[i], quad[i + 1], rotate)
    left = left.min(ux)
    right = right.max(ux)
    top = top.min(uy)
    bottom = bottom.max(uy)
  }
  (left, top, right, bottom)
}

///|
fn display_quad_bounds(
  quad : Array[Double],
) -> (Double, Double, Double, Double) {
  if quad.length() < 2 {
    return (0.0, 0.0, 0.0, 0.0)
  }
  let mut left = quad[0]
  let mut right = quad[0]
  let mut top = quad[1]
  let mut bottom = quad[1]
  for i = 2; i + 1 < quad.length(); i = i + 2 {
    left = left.min(quad[i])
    right = right.max(quad[i])
    top = top.min(quad[i + 1])
    bottom = bottom.max(quad[i + 1])
  }
  (left, top, right, bottom)
}

///|
fn display_quad_to_user_space(
  quad : Array[Double],
  inverse : @layout.Matrix,
) -> Array[Double] {
  let out : Array[Double] = []
  for i = 0; i + 1 < quad.length(); i = i + 2 {
    let (ux, uy) = inverse.point(quad[i], quad[i + 1])
    out.push(ux)
    out.push(uy)
  }
  out
}

///|
fn display_bounds_to_user_quad(
  left : Double,
  top : Double,
  right : Double,
  bottom : Double,
  inverse : @layout.Matrix,
) -> Array[Double] {
  display_quad_to_user_space(
    [left, top, right, top, right, bottom, left, bottom],
    inverse,
  )
}

///|
fn display_has_graphics(display : PageDisplay, page : SourcePage) -> Bool {
  if !display.images.is_empty() {
    return true
  }
  for command in display.region.commands {
    match command {
      ClipRect(r) if r.x == 0.0 &&
        r.y == 0.0 &&
        r.width == page.width &&
        r.height == page.height => ()
      FillRect(r, screen_fractional=false) if r.x == 0.0 &&
        r.y == 0.0 &&
        r.width == page.width &&
        r.height == page.height &&
        r.color == "ffffff" => ()
      Restore | Transform(_) | Style(_) | PixelCenters | IntegerScreenGlyphs =>
        ()
      _ => return true
    }
  }
  false
}

///|
fn finish_extracted_line(
  spans : Array[FilteredSpan],
  inverse : @layout.Matrix,
) -> ExtractedLine {
  let text_builder = StringBuilder()
  let glyphs : Array[ExtractedGlyph] = []
  let first = spans[0]
  let mut left = first.left
  let mut top = first.top
  let mut right = first.right
  let mut bottom = first.bottom
  let mut d_left = first.d_left
  let mut d_top = first.d_top
  let mut d_right = first.d_right
  let mut d_bottom = first.d_bottom
  let mut max_em = first.em
  let mut line_offset : Int32 = 0
  for index, span in spans {
    if index > 0 {
      let prev = spans[index - 1]
      let gap = span.left - prev.right
      let threshold = (span.em.max(prev.em) * 0.16).max(1.0)
      if gap > threshold &&
        !prev.text.has_suffix(" ") &&
        !span.text.has_prefix(" ") {
        text_builder.write_string(" ")
        line_offset += 1
      }
    }
    let start_utf16 = line_offset
    text_builder.write_string(span.text)
    line_offset += span.text.length()
    glyphs.push({
      text: span.text,
      startUtf16: start_utf16,
      endUtf16: line_offset,
      displayStartUtf16: span.displayStart,
      displayEndUtf16: span.displayEnd,
      quad: span.userQuad,
      mapped: span.mapped,
      invisible: span.invisible,
    })
    left = left.min(span.left)
    top = top.min(span.top)
    right = right.max(span.right)
    bottom = bottom.max(span.bottom)
    d_left = d_left.min(span.d_left)
    d_top = d_top.min(span.d_top)
    d_right = d_right.max(span.d_right)
    d_bottom = d_bottom.max(span.d_bottom)
    max_em = max_em.max(span.em)
  }
  {
    text: text_builder.to_string(),
    startUtf16: 0,
    endUtf16: line_offset,
    quad: display_bounds_to_user_quad(d_left, d_top, d_right, d_bottom, inverse),
    left,
    top,
    right,
    bottom,
    d_left,
    d_top,
    d_right,
    d_bottom,
    height: (bottom - top).max(max_em).max(1.0),
    glyphs,
  }
}

///|
fn finish_extracted_block(
  id : String,
  lines : Array[ExtractedLine],
  inverse : @layout.Matrix,
) -> ExtractedBlock {
  let text_builder = StringBuilder()
  let rebased_lines : Array[ExtractedLine] = []
  let first = lines[0]
  let mut d_left = first.d_left
  let mut d_top = first.d_top
  let mut d_right = first.d_right
  let mut d_bottom = first.d_bottom
  let mut block_offset : Int32 = 0
  for index, line in lines {
    if index > 0 {
      text_builder.write_string("\n")
      block_offset += 1
    }
    let line_start = block_offset
    let rebased_glyphs = line.glyphs.map(g => {
      (
        {
          ..g,
          startUtf16: line_start + g.startUtf16,
          endUtf16: line_start + g.endUtf16,
        } : ExtractedGlyph)
    })
    text_builder.write_string(line.text)
    block_offset += line.text.length()
    rebased_lines.push({
      ..line,
      startUtf16: line_start,
      endUtf16: block_offset,
      glyphs: rebased_glyphs,
    })
    d_left = d_left.min(line.d_left)
    d_top = d_top.min(line.d_top)
    d_right = d_right.max(line.d_right)
    d_bottom = d_bottom.max(line.d_bottom)
  }
  {
    id,
    kind: "paragraph",
    text: text_builder.to_string(),
    quad: display_bounds_to_user_quad(d_left, d_top, d_right, d_bottom, inverse),
    lines: rebased_lines,
  }
}

///|
fn PdfSession::extract_page_blocks_data(
  self : PdfSession,
  page_1based : Int32,
  include_hidden : Bool,
) -> ExtractedPageData raise @failure.Failure {
  self.require_extract_permission("extract page blocks")
  self.check(self.revision)
  guard page_1based >= 1 && page_1based <= self.pages.length() else {
    @failure.reject(
      "invalid-page",
      "PDF page index \{page_1based} is out of range 1..\{self.pages.length()}",
    )
  }
  let page = self.pages[page_1based - 1]
  let supplied = @layout.TextProbe::new()
  defer supplied.close()
  let images_store = @layout.Images::new()
  let display = self.build_display(page.id, supplied, Map([]), images_store)
  defer {
    display.probe.close()
    images_store.clear()
  }
  let inverse = page.matrix.inverse()
  let visible = crop_visible_ranges(display)
  let filtered : Array[FilteredSpan] = []
  for span in display.spans {
    if span.end <= span.start {
      continue
    }
    if !include_hidden &&
      (span.invisible || !visible.contains((span.start, span.end))) {
      continue
    }
    if span.text.is_empty() {
      // ActualText continuation span sharing the same semantic range.
      if filtered.last() is Some(prev) &&
        prev.displayStart == span.start &&
        prev.displayEnd == span.end {
        let (sl, st, sr, sb) = unrotated_quad_bounds(span.quad, page.rotate)
        let (dsl, dst, dsr, dsb) = display_quad_bounds(span.quad)
        let nl = prev.left.min(sl)
        let nt = prev.top.min(st)
        let nr = prev.right.max(sr)
        let nb = prev.bottom.max(sb)
        let ndl = prev.d_left.min(dsl)
        let ndt = prev.d_top.min(dst)
        let ndr = prev.d_right.max(dsr)
        let ndb = prev.d_bottom.max(dsb)
        filtered[filtered.length() - 1] = {
          ..prev,
          left: nl,
          top: nt,
          right: nr,
          bottom: nb,
          d_left: ndl,
          d_top: ndt,
          d_right: ndr,
          d_bottom: ndb,
          userQuad: display_bounds_to_user_quad(ndl, ndt, ndr, ndb, inverse),
        }
      }
      continue
    }
    let (left, top, right, bottom) = unrotated_quad_bounds(
      span.quad,
      page.rotate,
    )
    let (d_left, d_top, d_right, d_bottom) = display_quad_bounds(span.quad)
    let em = span.horizontalEm.max((bottom - top).abs()).max(1.0)
    filtered.push({
      text: span.text,
      displayStart: span.start,
      displayEnd: span.end,
      left,
      top,
      right,
      bottom,
      d_left,
      d_top,
      d_right,
      d_bottom,
      em,
      userQuad: display_quad_to_user_space(span.quad, inverse),
      mapped: span.mapped,
      invisible: span.invisible,
    })
  }
  let mut uncertain_columns = false
  let lines : Array[ExtractedLine] = []
  let mut active_line : Array[FilteredSpan] = []
  for span in filtered {
    if active_line.last() is Some(prev) {
      let overlap = span.bottom.min(prev.bottom) - span.top.max(prev.top)
      let min_h = (span.bottom - span.top).min(prev.bottom - prev.top).max(1.0)
      let same_band = (span.top - prev.top).abs() <= span.em.max(prev.em) * 0.5 ||
        overlap >= min_h * 0.25
      let h_gap = span.left - prev.right
      let column_threshold = (span.em.max(prev.em) * 2.5).max(24.0)
      if same_band {
        if h_gap > column_threshold || span.left < prev.left - prev.em * 0.5 {
          uncertain_columns = true
          lines.push(finish_extracted_line(active_line, inverse))
          active_line = [span]
        } else {
          active_line.push(span)
        }
      } else {
        if span.top < prev.top - min_h * 0.5 {
          uncertain_columns = true
        }
        lines.push(finish_extracted_line(active_line, inverse))
        active_line = [span]
      }
    } else {
      active_line.push(span)
    }
  }
  if !active_line.is_empty() {
    lines.push(finish_extracted_line(active_line, inverse))
  }
  let blocks : Array[ExtractedBlock] = []
  let mut active_block : Array[ExtractedLine] = []
  for line in lines {
    if active_block.last() is Some(prev) {
      let overlap = line.bottom.min(prev.bottom) - line.top.max(prev.top)
      let min_h = line.height.min(prev.height).max(1.0)
      let same_band = overlap >= min_h * 0.35
      let v_gap = line.top - prev.bottom
      let upward_jump = line.top < prev.top - prev.height * 0.3
      let horiz_overlap = line.left < prev.right && line.right > prev.left
      let aligned_left = (line.left - prev.left).abs() <=
        (prev.height * 2.5).max(32.0)
      if same_band || upward_jump {
        uncertain_columns = true
        blocks.push(
          finish_extracted_block(
            "p\{page_1based}-b\{blocks.length()}",
            active_block,
            inverse,
          ),
        )
        active_block = [line]
      } else if v_gap <= (prev.height * 1.6).max(12.0) &&
        (aligned_left || horiz_overlap) {
        active_block.push(line)
      } else {
        blocks.push(
          finish_extracted_block(
            "p\{page_1based}-b\{blocks.length()}",
            active_block,
            inverse,
          ),
        )
        active_block = [line]
      }
    } else {
      active_block.push(line)
    }
  }
  if !active_block.is_empty() {
    blocks.push(
      finish_extracted_block(
        "p\{page_1based}-b\{blocks.length()}",
        active_block,
        inverse,
      ),
    )
  }
  let has_text = blocks.any(b => b.text.iter().any(c => !c.is_whitespace()))
  let has_graphics = display_has_graphics(display, page)
  let diagnostics : Array[String] = display.diagnostics.copy()
  let reason = if has_text {
    None
  } else if has_graphics {
    diagnostics.push(
      "scanned-page: Page \{page_1based} contains images or graphics with no extractable text",
    )
    Some("scanned-page")
  } else {
    Some("empty-page")
  }
  if uncertain_columns {
    diagnostics.push(
      "uncertain-column: Page \{page_1based} has multi-column or non-monotonic text order",
    )
  }
  let (mx, my, mr, mt) = rectangle(page.media)
  let (cx, cy, cr, ct) = rectangle(page.crop)
  let crop_box = [cx.max(mx), cy.max(my), cr.min(mr), ct.min(mt)]
  {
    page: page_1based,
    pageId: page.id,
    revision: self.revision,
    width: page.width,
    height: page.height,
    cropBox: crop_box,
    rotation: page.rotate,
    displayMatrix: page.matrix,
    blocks,
    reason,
    uncertainColumns: uncertain_columns,
    diagnostics,
    textComplete: display.textComplete,
    displayComplete: display.displayComplete,
  }
}

///|
fn extracted_glyph_to_json(glyph : ExtractedGlyph) -> Json {
  {
    "text": glyph.text,
    "startUtf16": glyph.startUtf16,
    "endUtf16": glyph.endUtf16,
    "displayStartUtf16": glyph.displayStartUtf16,
    "displayEndUtf16": glyph.displayEndUtf16,
    "quad": glyph.quad,
    "mapped": glyph.mapped,
    "invisible": glyph.invisible,
  }
}

///|
fn extracted_line_to_json(line : ExtractedLine) -> Json {
  {
    "text": line.text,
    "startUtf16": line.startUtf16,
    "endUtf16": line.endUtf16,
    "quad": line.quad,
    "glyphs": line.glyphs.map(extracted_glyph_to_json),
  }
}

///|
fn extracted_block_to_json(block : ExtractedBlock) -> Json {
  {
    "id": block.id,
    "kind": block.kind,
    "text": block.text,
    "quad": block.quad,
    "lines": block.lines.map(extracted_line_to_json),
  }
}

///|
fn build_extract_blocks_response(
  data : ExtractedPageData,
  blocks : Array[Json],
  next_index : Int32?,
  has_more : Bool,
  truncated : Bool,
  end_reason : String,
) -> Json {
  {
    "page": data.page,
    "pageId": data.pageId,
    "revision": data.revision,
    "width": data.width,
    "height": data.height,
    "cropBox": data.cropBox,
    "rotation": data.rotation,
    "displayMatrix": ToJson::to_json(data.displayMatrix),
    "blocks": Json::array(blocks),
    "nextIndex": match next_index {
      Some(v) => Json(v)
      None => Json::null()
    },
    "hasMore": has_more,
    "truncated": truncated,
    "endReason": end_reason,
    "reason": match data.reason {
      Some(value) => Json::string(value)
      None => Json::null()
    },
    "uncertainColumns": data.uncertainColumns,
    "diagnostics": data.diagnostics,
    "textComplete": data.textComplete,
    "displayComplete": data.displayComplete,
  }
}

///|
/// Extract structured blocks, lines, glyph UTF-16 ranges, and PDF user-space quads
/// for one 1-based page without mutating active page, selection, or history.
pub fn PdfSession::extract_blocks_page(
  self : PdfSession,
  page_1based : Int32,
  include_hidden~ : Bool = false,
  start_index~ : Int32 = 0,
  limit~ : Int32 = 256,
  max_bytes~ : Int32 = 1_048_576,
) -> Json raise @failure.Failure {
  guard start_index >= 0 else {
    @failure.reject("invalid-operation", "start_index must be non-negative")
  }
  guard limit >= 1 && limit <= 1024 else {
    @failure.reject("invalid-operation", "limit must be between 1 and 1024")
  }
  guard max_bytes >= 1 && max_bytes <= 1_048_576 else {
    @failure.reject(
      "invalid-operation", "max_bytes must be between 1 and 1048576",
    )
  }
  let data = self.extract_page_blocks_data(page_1based, include_hidden)
  let total = data.blocks.length()
  if start_index >= total {
    let response = build_extract_blocks_response(
      data,
      [],
      None,
      false,
      false,
      "complete",
    )
    guard @utf8.encode(response.stringify()).length() <= max_bytes else {
      @failure.reject(
        "limit-exceeded", "Extracted PDF response exceeds max_bytes budget",
      )
    }
    return response
  }
  let reserve_more = build_extract_blocks_response(
    data,
    [],
    Some(total),
    true,
    true,
    "max-bytes",
  )
  let reserve_complete = build_extract_blocks_response(
    data,
    [],
    None,
    false,
    false,
    "complete",
  )
  let base_bytes = @utf8.encode(reserve_more.stringify())
    .length()
    .max(@utf8.encode(reserve_complete.stringify()).length())
  let emitted : Array[Json] = []
  let mut used_bytes = base_bytes
  let mut cursor = start_index
  let mut hit_max_bytes = false
  while cursor < total && emitted.length() < limit {
    let block_json = extracted_block_to_json(data.blocks[cursor])
    let block_bytes = @utf8.encode(block_json.stringify()).length() +
      (if emitted.is_empty() { 0 } else { 1 })
    if used_bytes + block_bytes > max_bytes {
      if emitted.is_empty() {
        @failure.reject(
          "limit-exceeded", "Extracted PDF block exceeds max_bytes budget",
        )
      }
      hit_max_bytes = true
      break
    }
    used_bytes += block_bytes
    emitted.push(block_json)
    cursor += 1
  }
  let has_more = cursor < total
  let next_index = if has_more { Some(cursor) } else { None }
  let end_reason = if !has_more {
    "complete"
  } else if hit_max_bytes {
    "max-bytes"
  } else {
    "limit"
  }
  let response = build_extract_blocks_response(
    data, emitted, next_index, has_more, has_more, end_reason,
  )
  guard @utf8.encode(response.stringify()).length() <= max_bytes else {
    @failure.reject(
      "limit-exceeded", "Extracted PDF response exceeds max_bytes budget",
    )
  }
  response
}

///|
fn search_is_ws(ch : Char) -> Bool {
  ch == ' ' || ch == '\n' || ch == '\r' || ch == '\t' || ch == '\u{00a0}'
}

///|
fn normalize_search_text(
  text : String,
  match_case : Bool,
) -> Array[(Int32, Int32, Char)] {
  let out : Array[(Int32, Int32, Char)] = []
  let mut offset : Int32 = 0
  for ch in text {
    let step : Int32 = if ch.to_int() > 0xffff { 2 } else { 1 }
    let next_offset = offset + step
    if search_is_ws(ch) {
      if out.last() is Some((ws_start, _, ' ')) {
        out[out.length() - 1] = (ws_start, next_offset, ' ')
      } else {
        out.push((offset, next_offset, ' '))
      }
    } else if match_case {
      out.push((offset, next_offset, ch))
    } else {
      for lch in ch.to_string().to_lower() {
        out.push((offset, next_offset, lch))
      }
    }
    offset = next_offset
  }
  out
}

///|
fn snap_boundary_floor(boundaries : Array[Int32], target : Int32) -> Int32 {
  let mut best : Int32 = 0
  for b in boundaries {
    if b <= target {
      best = b
    } else {
      break
    }
  }
  best
}

///|
fn snap_boundary_ceil(
  boundaries : Array[Int32],
  target : Int32,
  max_len : Int32,
) -> Int32 {
  for b in boundaries {
    if b >= target {
      return b
    }
  }
  max_len
}

///|
fn build_bounded_excerpt(
  text : String,
  boundaries : Array[Int32],
  start_utf16 : Int32,
  end_utf16 : Int32,
) -> String {
  let context : Int32 = 40
  let raw_start = (start_utf16 - context).max(0)
  let raw_end = (end_utf16 + context).min(text.length())
  let ex_start = snap_boundary_floor(boundaries, raw_start)
  let ex_end = snap_boundary_ceil(boundaries, raw_end, text.length())
  let core = text[ex_start:ex_end].to_owned()
  let prefix = if ex_start > 0 { "..." } else { "" }
  let suffix = if ex_end < text.length() { "..." } else { "" }
  prefix + core + suffix
}

///|
/// Literal search across extracted blocks with normalized-to-original UTF-16 mapping.
pub fn PdfSession::search_structured(
  self : PdfSession,
  query : String,
  match_case~ : Bool = false,
  limit~ : Int32 = 50,
  start_page~ : Int32 = 1,
  end_page? : Int32,
) -> Json raise @failure.Failure {
  self.require_extract_permission("search document text")
  self.check(self.revision)
  guard !query.is_empty() && query.length() <= SearchTextUnits else {
    @failure.reject(
      "invalid-operation",
      "PDF query must contain 1 through \{SearchTextUnits} UTF-16 units",
    )
  }
  guard limit >= 1 && limit <= 1000 else {
    @failure.reject(
      "limit-exceeded", "PDF structured search limit must be between 1 and 1000",
    )
  }
  guard start_page >= 1 && start_page <= self.pages.length() else {
    @failure.reject(
      "invalid-page",
      "PDF start page \{start_page} is out of range 1..\{self.pages.length()}",
    )
  }
  let final_page = match end_page {
    Some(ep) =>
      if ep < start_page {
        start_page
      } else if ep > self.pages.length() {
        self.pages.length()
      } else {
        ep
      }
    None => self.pages.length()
  }
  let q_norm = normalize_search_text(query, match_case).map(item => item.2)
  guard !q_norm.is_empty() else {
    @failure.reject("invalid-operation", "PDF search query must not be empty")
  }
  let q_len = q_norm.length()
  let hits : Array[Json] = []
  let mut truncated = false
  for page_1based = start_page
      page_1based <= final_page && !truncated
      page_1based = page_1based + 1 {
    let page_data = self.extract_page_blocks_data(page_1based, false)
    for block_index, block in page_data.blocks {
      if truncated {
        break
      }
      let norm = normalize_search_text(block.text, match_case)
      if norm.length() < q_len {
        continue
      }
      let boundaries = @layout.grapheme_boundaries(block.text)
      let mut i = 0
      while i + q_len <= norm.length() {
        let mut matched = true
        for j in 0..<q_len {
          if norm[i + j].2 != q_norm[j] {
            matched = false
            break
          }
        }
        if matched {
          let start_utf16 = norm[i].0
          let end_utf16 = norm[i + q_len - 1].1
          if boundaries.binary_search(start_utf16) is Ok(_) &&
            boundaries.binary_search(end_utf16) is Ok(_) {
            let quads : Array[Array[Double]] = []
            for line in block.lines {
              if line.endUtf16 <= start_utf16 || line.startUtf16 >= end_utf16 {
                continue
              }
              for glyph in line.glyphs {
                if glyph.endUtf16 > start_utf16 && glyph.startUtf16 < end_utf16 {
                  quads.push(glyph.quad)
                }
              }
            }
            if hits.length() >= limit {
              truncated = true
              break
            }
            let excerpt = build_bounded_excerpt(
              block.text,
              boundaries,
              start_utf16,
              end_utf16,
            )
            let anchor : Json = {
              "part": "page:\{page_1based}",
              "page": page_1based,
              "pageId": page_data.pageId,
              "blockId": block.id,
              "blockIndex": block_index,
              "startUtf16": start_utf16,
              "endUtf16": end_utf16,
            }
            hits.push({
              "anchor": anchor,
              "excerpt": excerpt,
              "page": page_1based,
              "pageId": page_data.pageId,
              "startUtf16": start_utf16,
              "endUtf16": end_utf16,
              "quads": quads,
            })
            i += q_len
            continue
          }
        }
        i += 1
      }
    }
  }
  {
    "hits": hits,
    "truncated": truncated,
    "endReason": if truncated {
      "limit-reached"
    } else {
      "completed"
    },
    "revision": self.revision,
  }
}
