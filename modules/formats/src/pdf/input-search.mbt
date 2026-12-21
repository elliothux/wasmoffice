///|
pub const SearchTextUnits : Int32 = 1024

///|
fn crop_visible_span_ranges(spans : Array[TextSpan]) -> Set[(Int32, Int32)] {
  let visible = Set([])
  for span in spans {
    if span.cropVisible {
      visible.insert((span.start, span.end))
    }
  }
  visible
}

///|
fn PdfSession::search_text(
  self : PdfSession,
  revision : Int32,
  page : String,
  supplied : @layout.TextProbe,
  profile : Map[String, String],
) -> PdfText raise @failure.Failure {
  if self.searchCache.get(page) is Some(cached) && cached.revision == revision {
    return cached
  }
  for _, view in self.views {
    if view.page == page && view.revision == revision {
      let result = text_result(view)
      if self.searchCache.length() < self.budget.pages {
        self.searchCache[page] = result
      }
      return result
    }
  }
  let display = self.build_display(
    page,
    supplied,
    profile,
    @layout.Images::new(),
    search_only=true,
  )
  let result = text_result(display)
  display.probe.close()
  if self.searchCache.length() < self.budget.pages {
    self.searchCache[page] = result
  }
  result
}

///|
fn ascii_fold_cu(cu : UInt16) -> UInt16 {
  if cu >= 65 && cu <= 90 {
    cu + 32
  } else {
    cu
  }
}

///|
fn slice_matches(
  haystack : String,
  offset : Int32,
  query : String,
  match_case : Bool,
) -> Bool {
  if match_case {
    return haystack[offset:offset + query.length()] == query
  }
  for i in 0..<query.length() {
    if ascii_fold_cu(haystack.code_unit_at(offset + i)) !=
      ascii_fold_cu(query.code_unit_at(i)) {
      return false
    }
  }
  true
}

///|
pub fn PdfSession::search(
  self : PdfSession,
  revision : Int32,
  page : String,
  query : String,
  supplied : @layout.TextProbe,
  profile : Map[String, String],
  match_case~ : Bool = true,
) -> PdfSearch raise @failure.Failure {
  self.check(revision)
  guard !query.is_empty() && query.length() <= SearchTextUnits else {
    @failure.reject(
      "limit-exceeded",
      "PDF query must contain 1 through \{SearchTextUnits} UTF-16 units",
    )
  }
  check_pdf_text(query)
  let text = self.search_text(revision, page, supplied, profile)
  search_result(text, query, match_case~)
}

///|
fn search_result(
  text : PdfText,
  query : String,
  match_case~ : Bool = true,
) -> PdfSearch raise @failure.Failure {
  let hits : Array[PdfSearchHit] = []
  let visible = crop_visible_span_ranges(text.spans)
  let mut offset = 0
  while offset + query.length() <= text.text.length() {
    let end = offset + query.length()
    if slice_matches(text.text, offset, query, match_case) &&
      !text.spans.any(span => {
        (!span.mapped || !visible.contains((span.start, span.end))) &&
        span.start < end &&
        span.end > offset
      }) {
      guard hits.length() < 10000 else {
        @failure.reject("limit-exceeded", "PDF search result exceeds budget")
      }
      hits.push({
        start: offset,
        end,
        quads: text.spans
        .filter(span => {
          span.cropVisible && span.start < end && span.end > offset
        })
        .map(span => span.quad),
      })
      offset = end
    } else {
      offset += 1
    }
  }
  {
    page: text.page,
    revision: text.revision,
    complete: text.complete,
    hits,
    diagnostics: text.diagnostics,
  }
}
