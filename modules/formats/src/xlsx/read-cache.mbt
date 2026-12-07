///|
priv struct ReadCache {
  revision : Int32
  workbook : @xml.Document
  sheets : Array[Sheet]
  parts : Map[String, @xml.Document]
  media : Map[String, Bytes]
  removed : Array[String]
  scrolls : Map[(String, String), Int32]
  mut relationships : ReadOnlyArray[@opc.Relationship]?
  mut pivots : Array[PivotLocation]?
  notes : Map[(String, Bool), SheetNotes?]
  threads : Map[String, SheetThreads]
  objects : Map[String, (Dimensions, Array[SheetObject], Array[String])]
  reference_sensitive : Map[String, Bool]
  mut conditional : ConditionalRead?
  mut chart_tiles : ChartTiles?
}

///|
fn Session::read_cache(self : Session) -> ReadCache {
  // Candidate transactions and slicer previews can change parts before revision.
  if self.read_cache is Some(cache) &&
    cache.revision == self.revision &&
    physical_equal(cache.workbook, self.workbook) &&
    cache.sheets.length() == self.sheets.length() &&
    cache.sheets
    .iter2()
    .iter()
    .all(pair => physical_equal(pair.1, self.sheets[pair.0])) &&
    same_read_parts(cache.parts, self.parts) &&
    same_read_parts(cache.media, self.media) &&
    cache.removed == self.removed &&
    cache.scrolls == self.slicer_scrolls {
    return cache
  }
  let cache : ReadCache = {
    revision: self.revision,
    workbook: self.workbook,
    sheets: self.sheets.copy(),
    parts: self.parts.copy(),
    media: self.media.copy(),
    removed: self.removed.copy(),
    scrolls: self.slicer_scrolls.copy(),
    relationships: None,
    pivots: None,
    notes: Map([]),
    threads: Map([]),
    objects: Map([]),
    reference_sensitive: Map([]),
    conditional: None,
    chart_tiles: None,
  }
  self.read_cache = Some(cache)
  cache
}

///|
fn[T] same_read_parts(before : Map[String, T], after : Map[String, T]) -> Bool {
  before.length() == after.length() &&
  before
  .iter()
  .all(pair => {
    after
    .get(pair.0)
    .map(value => physical_equal(value, pair.1))
    .unwrap_or(false)
  })
}

///|
fn Session::retain_cell_read_cache(self : Session, before : ReadCache) -> Unit {
  // Only sheet cell payloads and row/column geometry changed; the resources
  // and worksheet relationship markup still belong to the same package.
  guard physical_equal(before.workbook, self.workbook) &&
    same_read_parts(before.parts, self.parts) &&
    same_read_parts(before.media, self.media) &&
    before.removed == self.removed &&
    before.scrolls == self.slicer_scrolls else {
    return
  }
  let next = self.read_cache()
  next.relationships = before.relationships
  next.pivots = before.pivots
  for key, notes in before.notes {
    next.notes[key] = notes
  }
  for sheet, threads in before.threads {
    next.threads[sheet] = threads
  }
  for sheet, entry in before.objects {
    if entry.2.is_empty() &&
      entry.1.all(object => {
        object.chart is None && object.slicer is None && object.timeline is None
      }) {
      next.objects[sheet] = entry
    }
  }
}
