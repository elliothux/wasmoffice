///|
priv struct PdfOverlayIndex {
  pages : Map[String, PageAnnotationIndex]
  summaries : Map[String, PageAnnotationSummary]
  widget_placements : Map[(Int32, String), WidgetPlacementSummary]
  mut query_pages : Json?
  mut fields : (Array[FormField], Map[String, FormField])?
}

///|
priv struct PageAnnotationIndex {
  references : Array[@syntax.PdfObject]
  mut indirect : Map[String, Int32]?
}

///|
fn PdfOverlayIndex::new() -> PdfOverlayIndex {
  {
    pages: Map([]),
    summaries: Map([]),
    widget_placements: Map([]),
    query_pages: None,
    fields: None,
  }
}

///|
fn PdfSession::candidate_overlay_index(
  self : PdfSession,
  pages : Array[SourcePage],
  changes : Array[ObjectChange],
) -> PdfOverlayIndex {
  let result = PdfOverlayIndex::new()
  if physical_equal(pages, self.pages) {
    result.query_pages = self.overlayIndex.query_pages
    for page, summary in self.overlayIndex.summaries {
      if changes.all(change => !summary.dependencies.contains(change.number)) {
        result.summaries[page] = summary
        if self.overlayIndex.pages.get(page) is Some(index) {
          result.pages[page] = { ..index, indirect: index.indirect, }
        }
      }
    }
    for key, summary in self.overlayIndex.widget_placements {
      if changes.all(change => !summary.dependencies.contains(change.number)) {
        result.widget_placements[key] = summary
      }
    }
  }
  result
}

///|
fn PdfSession::page_annotation_index(
  self : PdfSession,
  page : SourcePage,
) -> PageAnnotationIndex raise @failure.Failure {
  if self.ranged is None && self.overlayIndex.pages.get(page.id) is Some(index) {
    return index
  }
  let references = annotation_refs(
    self.document,
    self.document.lookup_object_or_null(page.number),
  )
  let index = { references, indirect: None, }
  if self.ranged is None {
    self.overlayIndex.pages[page.id] = index
  }
  index
}

///|
fn PdfSession::page_annotation_number(
  self : PdfSession,
  page : SourcePage,
  identity : String,
) -> Int32? raise @failure.Failure {
  let index = self.page_annotation_index(page)
  let indirect = index.indirect.unwrap_or_else(() => {
    let result : Map[String, Int32] = Map([])
    for reference in index.references {
      if reference is PdfIndirect(number) {
        result["\{number}:\{self.generations.get(number).unwrap_or(0)}"] = number
      }
    }
    index.indirect = Some(result)
    result
  })
  indirect.get(identity)
}

///|
fn PdfSession::field_index(
  self : PdfSession,
) -> (Array[FormField], Map[String, FormField]) raise @failure.Failure {
  if self.ranged is None && self.overlayIndex.fields is Some(index) {
    return index
  }
  let fields = self.read_fields()
  let index = (
    fields,
    Map::from_iter(fields.iter().map(field => (field.id, field))),
  )
  if self.ranged is None {
    self.overlayIndex.fields = Some(index)
  }
  index
}

///|
fn PdfSession::fields(
  self : PdfSession,
) -> Array[FormField] raise @failure.Failure {
  self.field_index().0
}
