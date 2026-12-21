///|
const MaxExtractTextUnits : Int32 = 4194304

///|
const MaxSearchHitsTotal : Int32 = 10000

///|
const MaxSearchQuadsTotal : Int32 = 40000

///|
const MaxSearchOutputUnits : Int32 = 8388608

///|
priv struct ExtractProgress {
  revision : Int32
  profile_key : String
  page_ids : Array[String]
  mut next_index : Int32
  parts : Array[String]
  mut total_units : Int32
}

///|
/// Shared internal PDF session core used by both `wasmoffice/sdk/pdf` and `wasmoffice/sdk/host`.
struct PdfCore {
  mut session : @model.PdfSession?
  probe : @layout.TextProbe
  owns_probe : Bool
  mut closed : Bool
  mut extract_progress : ExtractProgress?
}

///|
pub fn pdf_budget_from_protocol(budget : @proto.PdfBudget) -> @model.PdfBudget {
  {
    fileBytes: budget.fileBytes.value,
    objects: budget.objects.value,
    objectNumber: budget.objectNumber.value,
    pages: budget.pages.value,
    revisions: budget.revisions.value,
    depth: budget.depth.value,
    streamBytes: budget.streamBytes.value,
    decodedBytes: budget.decodedBytes.value,
    steps: budget.steps.value,
    outputBytes: budget.outputBytes.value,
  }
}

///|
pub fn PdfCore::create(
  width~ : Double = 612.0,
  height~ : Double = 792.0,
  budget? : @proto.PdfBudget,
  native_budget? : @model.PdfBudget,
  probe? : @layout.TextProbe,
) -> PdfCore raise @failure.Failure {
  let effective = match (native_budget, budget) {
    (Some(value), _) => value
    (None, Some(value)) => pdf_budget_from_protocol(value)
    (None, None) => @model.PdfBudget::default()
  }
  let (resolved_probe, owns_probe) = match probe {
    Some(existing) => (existing, false)
    None => (@layout.TextProbe::new(), true)
  }
  {
    session: Some(@model.PdfSession::create(width, height, effective)),
    probe: resolved_probe,
    owns_probe,
    closed: false,
    extract_progress: None,
  }
}

///|
pub fn PdfCore::open(
  bytes : Bytes,
  budget? : @proto.PdfBudget,
  native_budget? : @model.PdfBudget,
  password? : String,
  probe? : @layout.TextProbe,
) -> PdfCore raise @failure.Failure {
  let effective = match (native_budget, budget) {
    (Some(value), _) => value
    (None, Some(value)) => pdf_budget_from_protocol(value)
    (None, None) => @model.PdfBudget::default()
  }
  let (resolved_probe, owns_probe) = match probe {
    Some(existing) => (existing, false)
    None => (@layout.TextProbe::new(), true)
  }
  {
    session: Some(@model.PdfSession::open(bytes, effective, password~)),
    probe: resolved_probe,
    owns_probe,
    closed: false,
    extract_progress: None,
  }
}

///|
pub fn PdfCore::from_model(
  session : @model.PdfSession,
  probe : @layout.TextProbe,
) -> PdfCore {
  {
    session: Some(session),
    probe,
    owns_probe: false,
    closed: false,
    extract_progress: None,
  }
}

///|
pub fn PdfCore::clear_extract_progress(self : PdfCore) -> Unit {
  self.extract_progress = None
}

///|
fn profile_cache_key(profile : Map[String, String]) -> String {
  let keys = profile.keys().to_array()
  keys.sort()
  let buf = StringBuilder()
  for key in keys {
    let value = profile.get(key).unwrap_or("")
    buf.write_string(key.length().to_string())
    buf.write_char(':')
    buf.write_string(key)
    buf.write_char('=')
    buf.write_string(value.length().to_string())
    buf.write_char(':')
    buf.write_string(value)
    buf.write_char(';')
  }
  buf.to_string()
}

///|
pub fn PdfCore::model(
  self : PdfCore,
) -> @model.PdfSession raise @failure.Failure {
  @common.ensure_open(self.closed)
  guard self.session is Some(session) else {
    @failure.reject("closed-session", "Session is closed")
  }
  session
}

///|
pub fn PdfCore::add_font(
  self : PdfCore,
  bytes : Bytes,
  identity : String,
) -> Int32 raise @failure.Failure {
  @common.ensure_open(self.closed)
  self.probe.add_font(bytes, identity)
}

///|
pub fn PdfCore::revision(self : PdfCore) -> Int32 raise @failure.Failure {
  self.model().current_revision()
}

///|
pub fn PdfCore::query(self : PdfCore) -> Json raise @failure.Failure {
  self.model().query()
}

///|
fn page_ids_from_query(
  session : @model.PdfSession,
) -> Array[String] raise @failure.Failure {
  let query = session.query()
  guard query is { "pages": Array(items), .. } else {
    @failure.reject("invalid-operation", "PDF page list is unavailable")
  }
  let ids : Array[String] = []
  for item in items {
    guard item is { "id": String(id), .. } else {
      @failure.reject("invalid-operation", "PDF page identity is unavailable")
    }
    ids.push(id)
  }
  ids
}

///|
pub fn PdfCore::pages(self : PdfCore) -> Json raise @failure.Failure {
  let query = self.model().query()
  guard query is { "pages": Array(items), .. } else {
    @failure.reject("invalid-operation", "PDF page list is unavailable")
  }
  let out : Array[Json] = []
  for idx in 0..<items.length() {
    if items[idx]
      is { "id": id, "width": width, "height": height, "rotate": rotate, .. } {
      out.push({
        "id": id,
        "index": idx,
        "width": width,
        "height": height,
        "rotation": rotate,
      })
    }
  }
  Json(out)
}

///|
pub fn PdfCore::extract_text(
  self : PdfCore,
  page? : Int32,
  page_id? : String,
  profile~ : Map[String, String] = Map([]),
  revision? : Int32,
) -> String raise @failure.Failure {
  let session = self.model()
  let rev = match revision {
    Some(v) => v
    None => session.current_revision()
  }
  match page_id {
    Some(id) => {
      self.extract_progress = None
      let text = session.extract(rev, id, self.probe, profile).text
      guard text.length() <= MaxExtractTextUnits else {
        @failure.reject(
          "limit-exceeded", "PDF extracted text exceeds output budget",
        )
      }
      text
    }
    None => {
      let ids = page_ids_from_query(session)
      match page {
        Some(index) => {
          self.extract_progress = None
          guard index >= 0 && index < ids.length() else {
            @failure.reject(
              "invalid-operation",
              "PDF page index out of range: \{index}",
            )
          }
          let text = session.extract(rev, ids[index], self.probe, profile).text
          guard text.length() <= MaxExtractTextUnits else {
            @failure.reject(
              "limit-exceeded", "PDF extracted text exceeds output budget",
            )
          }
          text
        }
        None => {
          let key = profile_cache_key(profile)
          let progress = match self.extract_progress {
            Some(saved) if saved.revision == rev &&
              saved.profile_key == key &&
              saved.page_ids == ids => saved
            _ => {
              let fresh : ExtractProgress = {
                revision: rev,
                profile_key: key,
                page_ids: ids,
                next_index: 0,
                parts: [],
                total_units: 0,
              }
              self.extract_progress = Some(fresh)
              fresh
            }
          }
          while progress.next_index < progress.page_ids.length() {
            let text = session.extract(
                rev,
                progress.page_ids[progress.next_index],
                self.probe,
                profile,
              ).text
            let sep_units = if progress.parts.is_empty() { 0 } else { 2 }
            let added = text.length() + sep_units
            guard added >= 0 &&
              progress.total_units <= MaxExtractTextUnits - added else {
              self.extract_progress = None
              @failure.reject(
                "limit-exceeded", "PDF extracted text exceeds output budget",
              )
            }
            progress.parts.push(text)
            progress.total_units += added
            progress.next_index += 1
          }
          self.extract_progress = None
          progress.parts.join("\u{0c}\n")
        }
      }
    }
  }
}

///|
pub fn PdfCore::search(
  self : PdfCore,
  query : String,
  page? : Int32,
  page_id? : String,
  match_case~ : Bool = true,
  profile~ : Map[String, String] = Map([]),
  revision? : Int32,
) -> Json raise @failure.Failure {
  guard !query.is_empty() else {
    @failure.reject("invalid-operation", "Search term must not be empty")
  }
  let session = self.model()
  let rev = match revision {
    Some(v) => v
    None => session.current_revision()
  }
  let ids = page_ids_from_query(session)
  let targets : Array[(Int32, String)] = []
  match page_id {
    Some(id) => {
      let mut found_idx = -1
      for idx in 0..<ids.length() {
        if ids[idx] == id {
          found_idx = idx
          break
        }
      }
      targets.push((found_idx, id))
    }
    None =>
      match page {
        Some(index) => {
          guard index >= 0 && index < ids.length() else {
            @failure.reject(
              "invalid-operation",
              "PDF page index out of range: \{index}",
            )
          }
          targets.push((index, ids[index]))
        }
        None =>
          for idx in 0..<ids.length() {
            targets.push((idx, ids[idx]))
          }
      }
  }
  let hits : Array[Json] = []
  let mut quad_count = 0
  let mut output_units = 2
  for target in targets {
    let (page_index, target_id) = target
    let res = session.search(
      rev,
      target_id,
      query,
      self.probe,
      profile,
      match_case~,
    )
    for hit in res.hits {
      guard hits.length() < MaxSearchHitsTotal else {
        @failure.reject("limit-exceeded", "PDF search result exceeds budget")
      }
      let next_quads = hit.quads.length()
      guard next_quads <= MaxSearchQuadsTotal - quad_count else {
        @failure.reject("limit-exceeded", "PDF search result exceeds budget")
      }
      let entry : Json = {
        "page": page_index,
        "pageId": target_id,
        "start": hit.start,
        "end": hit.end,
        "quads": ToJson::to_json(hit.quads),
      }
      let entry_units = entry.stringify().length() + 1
      guard entry_units >= 0 &&
        output_units <= MaxSearchOutputUnits - entry_units else {
        @failure.reject("limit-exceeded", "PDF search result exceeds budget")
      }
      hits.push(entry)
      quad_count += next_quads
      output_units += entry_units
    }
  }
  Json(hits)
}

///|
fn normalize_degrees(degrees : Int32) -> Int32 raise @failure.Failure {
  guard degrees == 90 || degrees == 180 || degrees == 270 || degrees == -90 else {
    @failure.reject(
      "invalid-operation",
      "Rotation degrees must be 90, 180, 270, or -90; got \{degrees}",
    )
  }
  (degrees % 360 + 360) % 360
}

///|
pub fn PdfCore::rotate_pages(
  self : PdfCore,
  pages : Array[String],
  degrees : Int32,
  revision? : Int32,
) -> Json raise @failure.Failure {
  let session = self.model()
  let rev = match revision {
    Some(v) => v
    None => session.current_revision()
  }
  guard degrees >= -36000 && degrees <= 36000 else {
    @failure.reject(
      "invalid-operation", "PDF rotation requires bounded integer degrees",
    )
  }
  session.rotate_pages(rev, pages, degrees)
}

///|
pub fn PdfCore::rotate_page_refs(
  self : PdfCore,
  refs : Array[Json],
  degrees : Int32,
  revision? : Int32,
) -> Json raise @failure.Failure {
  let normalized = normalize_degrees(degrees)
  let session = self.model()
  let ids = page_ids_from_query(session)
  let resolved : Array[String] = []
  for entry in refs {
    match entry {
      String(id) => resolved.push(id)
      Number(value, ..) => {
        let index = value.to_int()
        guard value >= 0.0 &&
          value == index.to_double() &&
          index >= 0 &&
          index < ids.length() else {
          @failure.reject(
            "invalid-operation",
            "PDF page index out of range: \{entry.stringify()}",
          )
        }
        resolved.push(ids[index])
      }
      _ =>
        @failure.reject(
          "invalid-operation", "PDF page reference must be a string ID or non-negative integer index",
        )
    }
  }
  let rev = match revision {
    Some(v) => v
    None => session.current_revision()
  }
  session.rotate_pages(rev, resolved, normalized)
}

///|
pub fn PdfCore::undo(
  self : PdfCore,
  redo~ : Bool = false,
  revision? : Int32,
) -> Json raise @failure.Failure {
  let session = self.model()
  let rev = match revision {
    Some(v) => v
    None => session.current_revision()
  }
  session.undo_edit(rev, redo)
}

///|
pub fn PdfCore::redo(
  self : PdfCore,
  revision? : Int32,
) -> Json raise @failure.Failure {
  self.undo(redo=true, revision?)
}

///|
pub fn PdfCore::save(
  self : PdfCore,
  revision? : Int32,
) -> Bytes raise @failure.Failure {
  let session = self.model()
  let rev = match revision {
    Some(v) => v
    None => session.current_revision()
  }
  session.save(rev)
}

///|
pub fn PdfCore::close(self : PdfCore) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  self.extract_progress = None
  if self.owns_probe {
    self.probe.close()
  }
  if self.session is Some(session) {
    session.close()
  }
  self.session = None
}
