///|
/// Shared internal XLSX session core used by both `wasmoffice/sdk/xlsx` and `wasmoffice/sdk/host`.
struct XlsxCore {
  mut session : @model.Session?
  probe : @layout.TextProbe
  owns_probe : Bool
  mut closed : Bool
}

///|
pub fn XlsxCore::create(
  budget? : @proto.ArchiveBudget,
  native_budget? : @archive.Budget,
  date? : String,
  random_seed? : Bytes?,
  probe? : @layout.TextProbe,
) -> XlsxCore raise @failure.Failure {
  let effective = match (native_budget, budget) {
    (Some(value), _) => value
    (None, Some(value)) => @common.archive_budget_from_protocol(value)
    (None, None) => @common.default_archive_budget()
  }
  let (resolved_probe, owns_probe) = match probe {
    Some(existing) => (existing, false)
    None => (@layout.TextProbe::new(), true)
  }
  let seed = random_seed.unwrap_or(None)
  {
    session: Some(@model.Session::create(effective, date~, random_seed=seed)),
    probe: resolved_probe,
    owns_probe,
    closed: false,
  }
}

///|
pub fn XlsxCore::open(
  bytes : Bytes,
  budget? : @proto.ArchiveBudget,
  native_budget? : @archive.Budget,
  date? : String,
  random_seed? : Bytes?,
  probe? : @layout.TextProbe,
) -> XlsxCore raise @failure.Failure {
  let effective = match (native_budget, budget) {
    (Some(value), _) => value
    (None, Some(value)) => @common.archive_budget_from_protocol(value)
    (None, None) => @common.default_archive_budget()
  }
  let (resolved_probe, owns_probe) = match probe {
    Some(existing) => (existing, false)
    None => (@layout.TextProbe::new(), true)
  }
  let seed = random_seed.unwrap_or(None)
  {
    session: Some(
      @model.Session::open(bytes, effective, date~, random_seed=seed),
    ),
    probe: resolved_probe,
    owns_probe,
    closed: false,
  }
}

///|
pub fn XlsxCore::from_model(
  session : @model.Session,
  probe : @layout.TextProbe,
) -> XlsxCore {
  { session: Some(session), probe, owns_probe: false, closed: false, }
}

///|
pub fn XlsxCore::model(
  self : XlsxCore,
) -> @model.Session raise @failure.Failure {
  @common.ensure_open(self.closed)
  guard self.session is Some(session) else {
    @failure.reject("closed-session", "Session is closed")
  }
  session
}

///|
pub fn XlsxCore::add_font(
  self : XlsxCore,
  bytes : Bytes,
  identity : String,
) -> Int32 raise @failure.Failure {
  @common.ensure_open(self.closed)
  self.probe.add_font(bytes, identity)
}

///|
pub fn XlsxCore::revision(self : XlsxCore) -> Int32 raise @failure.Failure {
  self.model().current_revision()
}

///|
pub fn XlsxCore::query(
  self : XlsxCore,
  sheet? : String,
  range? : String,
) -> Json raise @failure.Failure {
  self.model().query(sheet~, range~)
}

///|
fn normalize_a1_address(address : String) -> String raise @failure.Failure {
  let trimmed = address.trim().to_owned().to_upper()
  let mut letters = 0
  let mut digits = 0
  let mut in_digits = false
  for i in 0..<trimmed.length() {
    let cu = trimmed.code_unit_at(i).to_int()
    if !in_digits && cu >= 65 && cu <= 90 {
      letters += 1
      if letters > 3 {
        @failure.reject(
          "invalid-operation",
          "Invalid A1 cell address: \"\{address}\"",
        )
      }
    } else if cu >= 48 && cu <= 57 {
      if !in_digits && cu == 48 {
        @failure.reject(
          "invalid-operation",
          "Invalid A1 cell address: \"\{address}\"",
        )
      }
      in_digits = true
      digits += 1
    } else {
      @failure.reject(
        "invalid-operation",
        "Invalid A1 cell address: \"\{address}\"",
      )
    }
  }
  guard letters >= 1 && digits >= 1 else {
    @failure.reject(
      "invalid-operation",
      "Invalid A1 cell address: \"\{address}\"",
    )
  }
  trimmed
}

///|
fn resolve_sheet_id(
  session : @model.Session,
  sheet : String,
) -> String raise @failure.Failure {
  let query = session.query()
  guard query is { "sheets": Array(items), .. } else {
    @failure.reject("invalid-operation", "Worksheet list is unavailable")
  }
  for item in items {
    if item is { "id": String(id), .. } && id == sheet {
      return id
    }
  }
  for item in items {
    if item is { "id": String(id), "name": String(name), .. } && name == sheet {
      return id
    }
  }
  @failure.reject("invalid-operation", "Worksheet not found: \"\{sheet}\"")
}

///|
fn display_json_value(value : Json) -> String {
  match value {
    Null => ""
    String(s) => s
    True => "true"
    False => "false"
    Number(n, ..) => n.to_string()
    other => other.stringify()
  }
}

///|
fn cell_snapshot_from_query(query : Json, cell_addr : String) -> Json {
  if query is { "cells": Array(cells), .. } {
    for cell in cells {
      if cell
        is {
          "address": String(addr),
          "value": { "kind": String(kind), "value": raw_val, .. },
          "formula": formula,
          ..
        } &&
        addr.to_upper() == cell_addr {
        let display = match cell {
          { "display": String(formatted), .. } => formatted
          _ => display_json_value(raw_val)
        }
        return {
          "address": addr,
          "kind": kind,
          "value": raw_val,
          "formula": formula,
          "display": display,
        }
      }
    }
  }
  {
    "address": cell_addr,
    "kind": "blank",
    "value": Json::null(),
    "formula": Json::null(),
    "display": "",
  }
}

///|
pub fn XlsxCore::sheets(self : XlsxCore) -> Json raise @failure.Failure {
  let query = self.model().query()
  guard query is { "sheets": Array(items), .. } else {
    @failure.reject("invalid-operation", "Worksheet list is unavailable")
  }
  let out : Array[Json] = []
  for item in items {
    if item is { "id": String(id), "name": String(name), "state": state, .. } {
      out.push({ "id": id, "name": name, "visible": state })
    }
  }
  Json(out)
}

///|
pub fn XlsxCore::get_cell(
  self : XlsxCore,
  sheet : String,
  address : String,
) -> Json raise @failure.Failure {
  let cell_addr = normalize_a1_address(address)
  let session = self.model()
  let sheet_id = resolve_sheet_id(session, sheet)
  let anchor = session.cell_anchor(sheet_id, cell_addr)
  let query = session.query(sheet=Some(sheet_id), range=Some(anchor))
  cell_snapshot_from_query(query, anchor)
}

///|
pub fn XlsxCore::set_cell(
  self : XlsxCore,
  sheet : String,
  address : String,
  value : String,
  literal~ : Bool = false,
  revision? : Int32,
) -> Json raise @failure.Failure {
  let cell_addr = normalize_a1_address(address)
  let session = self.model()
  let sheet_id = resolve_sheet_id(session, sheet)
  let anchor = session.cell_anchor(sheet_id, cell_addr)
  let rev = match revision {
    Some(v) => v
    None => session.current_revision()
  }
  let query = session.replace(rev, sheet_id, anchor, [[value]], literal~)
  let next_rev = match query {
    { "revision": Number(r, ..), .. } => r.to_int()
    _ => session.current_revision()
  }
  { "revision": next_rev, "cell": cell_snapshot_from_query(query, anchor) }
}

///|
pub fn XlsxCore::set_formula(
  self : XlsxCore,
  sheet : String,
  address : String,
  formula : String,
  revision? : Int32,
) -> Json raise @failure.Failure {
  let cell_addr = normalize_a1_address(address)
  let trimmed = formula.trim().to_owned()
  guard !trimmed.is_empty() && trimmed != "=" else {
    @failure.reject("invalid-operation", "Formula expression must not be empty")
  }
  let expression = if trimmed.has_prefix("=") { trimmed } else { "=\{trimmed}" }
  self.set_cell(sheet, cell_addr, expression, literal=false, revision?)
}

///|
pub fn XlsxCore::replace_cell(
  self : XlsxCore,
  sheet : String,
  address : String,
  value : String,
  literal~ : Bool = false,
) -> Json raise @failure.Failure {
  let session = self.model()
  session.replace(
    session.current_revision(),
    sheet,
    address,
    [[value]],
    literal~,
  )
}

///|
pub fn XlsxCore::recalculate(
  self : XlsxCore,
  date? : String,
  revision? : Int32,
) -> Json raise @failure.Failure {
  let session = self.model()
  let rev = match revision {
    Some(v) => v
    None => session.current_revision()
  }
  session.recalculate(rev, date~)
}

///|
pub fn XlsxCore::export_pdf(
  self : XlsxCore,
  sheet? : String,
  profile~ : Map[String, String] = Map([]),
  output_bytes~ : Int32 = @common.DefaultExportPdfBytes,
  revision? : Int32,
  images? : @layout.Images,
) -> Bytes raise @failure.Failure {
  let session = self.model()
  let active_images = match images {
    Some(existing) => existing
    None => @layout.Images::new()
  }
  let sheet_id = match sheet {
    Some(target) => resolve_sheet_id(session, target)
    None => {
      let query = session.query()
      guard query is { "sheet": String(active), .. } else {
        @failure.reject("invalid-operation", "Active worksheet is unavailable")
      }
      active
    }
  }
  let rev = match revision {
    Some(v) => v
    None => session.current_revision()
  }
  let document = session.print_layout(rev, sheet_id, None, self.probe, profile)
  let image_keys = @pdf.collect_document_images(document)
  let mut export_images = active_images
  let mut copied = false
  let prepared : Set[String] = Set([])
  for key in image_keys {
    if !prepared.contains(key.0) && !export_images.has_pixels(key.0) {
      if !copied {
        export_images = active_images.copy()
        copied = true
      }
      ignore(session.prepare_picture_image(rev, key.0, export_images))
      prepared.insert(key.0)
    }
  }
  @pdf.write(document, self.probe, export_images, output_bytes)
}

///|
pub fn XlsxCore::undo(
  self : XlsxCore,
  redo~ : Bool = false,
  revision? : Int32,
) -> Json raise @failure.Failure {
  let session = self.model()
  let rev = match revision {
    Some(v) => v
    None => session.current_revision()
  }
  session.undo(rev, redo~)
}

///|
pub fn XlsxCore::redo(
  self : XlsxCore,
  revision? : Int32,
) -> Json raise @failure.Failure {
  self.undo(redo=true, revision?)
}

///|
pub fn XlsxCore::save(self : XlsxCore) -> Bytes raise @failure.Failure {
  self.model().save()
}

///|
pub fn XlsxCore::close(self : XlsxCore) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  if self.owns_probe {
    self.probe.close()
  }
  if self.session is Some(session) {
    session.close()
  }
  self.session = None
}
