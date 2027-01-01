///|
/// Lazy OPC-backed XLSX container handling on-demand part loading and surgical saving.

///|
/// Metrics returned from `XlsxContainer::save`.
#derive(Debug, Eq)
pub struct XlsxSaveMetrics {
  rewritten_parts : Int32
  passthrough_parts : Int32
  deleted_parts : Int32
  serialized_xml_parts : Int32
  bytes_read : Int32
}

///|
/// Opaque lazy XLSX container backed by `@opc.OpcPackage`.
/// Opening parses only `[Content_Types].xml`, `_rels/.rels`, `xl/workbook.xml`,
/// and `xl/_rels/workbook.xml.rels`.
struct XlsxContainer {
  opc : @opc.OpcPackage
  shared_strings_path : String?
  styles_path : String?
  initial_state : @store.WorkbookState
  first_readable_bytes : Int32
  mut parsed_sst : ParsedSharedStrings?
  mut xf_locked : Array[Bool]?
  mut derived_deps : @store.DerivedDependencyIndex?
  parsed_sheets : Map[String, ParsedWorksheet]
}

///|
/// Lazily open an XLSX container from an existing `OpcPackage`.
pub fn XlsxContainer::open_package(
  opc : @opc.OpcPackage,
) -> XlsxContainer raise @base.CoreError {
  let index = parse_workbook_index(opc)
  let initial_state = @store.WorkbookState::new(
    sheets=index.sheets,
    has_shared_strings_part=index.shared_strings_path is Some(_),
    workbook_protected=index.workbook_protected,
    signed=opc.is_signed(),
  )
  XlsxContainer::{
    opc,
    shared_strings_path: index.shared_strings_path,
    styles_path: index.styles_path,
    initial_state,
    first_readable_bytes: opc.bytes_read(),
    parsed_sst: None,
    xf_locked: None,
    derived_deps: None,
    parsed_sheets: Map([]),
  }
}

///|
/// Lazily open an XLSX container from a versioned `ByteSource`.
pub fn XlsxContainer::open_source(
  source : @archive.ByteSource,
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> XlsxContainer raise @base.CoreError {
  let opc = @opc.OpcPackage::open_source(source, budget?, cancel?)
  XlsxContainer::open_package(opc)
}

///|
/// Lazily open an XLSX container from immutable in-memory bytes.
pub fn XlsxContainer::open_bytes(
  bytes : Bytes,
  source_id~ : String = "memory",
  source_version~ : UInt64 = 1UL,
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> XlsxContainer raise @base.CoreError {
  let opc = @opc.OpcPackage::open_bytes(
    bytes,
    source_id~,
    source_version~,
    budget?,
    cancel?,
  )
  XlsxContainer::open_package(opc)
}

///|
/// Return the initial lazy `WorkbookState` containing unloaded worksheet headers.
pub fn XlsxContainer::initial_state(
  self : XlsxContainer,
) -> @store.WorkbookState {
  self.initial_state
}

///|
/// Return the bound source identifier.
pub fn XlsxContainer::source_id(self : XlsxContainer) -> String {
  self.opc.archive().source().source_id()
}

///|
/// Return the expected source version.
pub fn XlsxContainer::source_version(self : XlsxContainer) -> UInt64 {
  self.opc.archive().source().expected_version()
}

///|
/// Return a zero-I/O origin digest derived from source metadata and the ZIP central directory.
pub fn XlsxContainer::origin_digest(self : XlsxContainer) -> String {
  "xlsx-origin:\{self.source_id()}:v\{self.source_version()}:\{self.opc.archive().central_directory_digest()}"
}

///|
/// Verify the underlying `ByteSource` version has not drifted.
pub fn XlsxContainer::verify_source_version(
  self : XlsxContainer,
) -> Unit raise @base.CoreError {
  self.opc.archive().source().verify_version()
}

///|
/// Return cumulative bytes read after workbook index parsing completed.
pub fn XlsxContainer::first_readable_bytes(self : XlsxContainer) -> Int32 {
  self.first_readable_bytes
}

///|
/// Return cumulative bytes read from the underlying `ByteSource`.
pub fn XlsxContainer::bytes_read(self : XlsxContainer) -> Int32 {
  self.opc.bytes_read()
}

///|
/// Return all XML parts parsed so far on this container.
pub fn XlsxContainer::parsed_xml_parts(self : XlsxContainer) -> Array[String] {
  self.opc.parsed_parts()
}

///|
/// Return whether the underlying OPC package carries digital signatures.
pub fn XlsxContainer::is_signed(self : XlsxContainer) -> Bool {
  self.opc.is_signed()
}

///|
/// Return whether `xl/sharedStrings.xml` is declared by the workbook.
pub fn XlsxContainer::has_shared_strings_part(self : XlsxContainer) -> Bool {
  self.shared_strings_path is Some(_)
}

///|
/// Lazily load and cache `xl/sharedStrings.xml`, returning its base entries if present.
pub fn XlsxContainer::ensure_shared_strings(
  self : XlsxContainer,
) -> ReadOnlyArray[@store.SharedStringEntry]? raise @base.CoreError {
  match self.shared_strings_path {
    None => None
    Some(path) =>
      match self.parsed_sst {
        Some(cached) => Some(cached.entries)
        None => {
          let parsed = parse_shared_strings(self.opc, path)
          self.parsed_sst = Some(parsed)
          Some(parsed.entries)
        }
      }
  }
}

///|
fn XlsxContainer::ensure_xf_locked(
  self : XlsxContainer,
) -> Array[Bool] raise @base.CoreError {
  match self.xf_locked {
    Some(cached) => cached
    None =>
      match self.styles_path {
        None => {
          let empty : Array[Bool] = []
          self.xf_locked = Some(empty)
          empty
        }
        Some(path) => {
          let table = parse_styles_xf_locked(self.opc, path)
          self.xf_locked = Some(table)
          table
        }
      }
  }
}

///|
/// Lazily load and cache one worksheet by its header `SheetState`.
/// Returns `(loaded_sheet, newly_loaded_shared_strings_if_any)`.
pub fn XlsxContainer::load_sheet(
  self : XlsxContainer,
  sheet_state : @store.SheetState,
) -> (@store.SheetState, ReadOnlyArray[@store.SharedStringEntry]?) raise @base.CoreError {
  if self.parsed_sheets.get(sheet_state.part_path) is Some(cached) {
    let sst = match self.parsed_sst {
      Some(p) => Some(p.entries)
      None => None
    }
    return (cached.sheet, sst)
  }
  let sst_before = self.parsed_sst is Some(_)
  let parsed = parse_worksheet(
    self.opc,
    sheet_state,
    () => {
      match self.ensure_shared_strings() {
        Some(entries) => entries
        None =>
          raise @base.InvalidTarget(
            reason="worksheet references shared string but workbook has no sharedStrings part",
          )
      }
    },
    () => self.ensure_xf_locked(),
  )
  self.parsed_sheets[sheet_state.part_path] = parsed
  let newly_loaded_sst : ReadOnlyArray[@store.SharedStringEntry]? = if !sst_before &&
    self.parsed_sst is Some(p) {
    Some(p.entries)
  } else {
    None
  }
  (parsed.sheet, newly_loaded_sst)
}

///|
/// Surgically save `state`, rewriting ONLY dirty worksheets and `xl/sharedStrings.xml`
/// (only when live dirty cells require new shared-string entries). All other parts pass through raw.
pub fn XlsxContainer::save(
  self : XlsxContainer,
  state : @store.WorkbookState,
  cancel? : @base.CancellationToken,
) -> (Bytes, XlsxSaveMetrics) raise @base.CoreError {
  let dirty_sheets : Array[(@store.SheetState, Array[@store.CellRecord])] = []
  let planned_new_strings : Array[String] = []
  let planned_index : Map[String, Int32] = Map([])
  let mut base_sst_len = 0
  let mut sst_loaded = false
  let mut loaded_sst : ParsedSharedStrings? = None
  for sheet_idx in 0..<state.sheet_count() {
    let sheet = state.sheet_at(sheet_idx)
    if !sheet.dirty {
      continue
    }
    guard self.parsed_sheets.get(sheet.part_path) is Some(_) else {
      raise @base.InvalidTarget(
        reason="cannot save dirty worksheet without cached XML: \{sheet.part_path}",
      )
    }
    let live_dirty : Array[@store.CellRecord] = []
    sheet.dirty_coords.each((coord, is_dirty) => {
      if !is_dirty {
        return
      }
      if sheet.cell(coord) is Some(rec) && rec.dirty {
        live_dirty.push(rec)
      }
    })
    live_dirty.sort_by((a, b) => {
      let c = a.coord.row.compare(b.coord.row)
      if c != 0 {
        c
      } else {
        a.coord.col.compare(b.coord.col)
      }
    })
    if self.shared_strings_path is Some(_) {
      for rec in live_dirty {
        match rec.value {
          @store.CellValue::Text(s) if rec.shared_string_index is None =>
            if !planned_index.contains(s) {
              if !sst_loaded {
                ignore(self.ensure_shared_strings())
                loaded_sst = self.parsed_sst
                if loaded_sst is Some(parsed_sst) {
                  base_sst_len = parsed_sst.entries.length()
                }
                sst_loaded = true
              }
              match loaded_sst {
                Some(parsed_sst) =>
                  match parsed_sst.plain_text_index.get(s) {
                    Some(existing_idx) => planned_index[s] = existing_idx
                    None => {
                      planned_index[s] = base_sst_len +
                        planned_new_strings.length()
                      planned_new_strings.push(s)
                    }
                  }
                None =>
                  raise @base.InvalidTarget(
                    reason="cannot plan shared string without loaded sharedStrings.xml",
                  )
              }
            }
          _ => ()
        }
      }
    }
    dirty_sheets.push((sheet, live_dirty))
  }
  let updates : Array[@opc.PartUpdate] = []
  let mut sst_ref_delta = 0
  for item in dirty_sheets {
    let (sheet, live_dirty) = item
    let parsed = self.parsed_sheets.get(sheet.part_path).unwrap()
    let sheet_bytes = serialize_worksheet_surgical(
      parsed.doc,
      sheet,
      live_dirty,
      planned_index,
    )
    updates.push(
      @opc.PartUpdate::SetPart(
        name=sheet.part_path,
        bytes=sheet_bytes,
        content_type=None,
      ),
    )
    for rec in live_dirty {
      let had_sst = match parsed.initial_sst_indices.get(rec.coord) {
        Some(Some(_)) => true
        _ => false
      }
      let has_sst = resolved_sst_index(rec, planned_index) is Some(_)
      if !had_sst && has_sst {
        sst_ref_delta += 1
      } else if had_sst && !has_sst {
        sst_ref_delta -= 1
      }
    }
  }
  let should_rewrite_sst = if !planned_new_strings.is_empty() {
    true
  } else if sst_ref_delta != 0 && self.shared_strings_path is Some(_) {
    if !sst_loaded {
      ignore(self.ensure_shared_strings())
      loaded_sst = self.parsed_sst
      if loaded_sst is Some(parsed_sst) {
        base_sst_len = parsed_sst.entries.length()
      }
      sst_loaded = true
    }
    match loaded_sst {
      Some(parsed_sst) => parsed_sst.base_ref_count is Some(_)
      None => false
    }
  } else {
    false
  }
  if should_rewrite_sst {
    guard self.shared_strings_path is Some(sst_path) &&
      loaded_sst is Some(parsed_sst) else {
      raise @base.InvalidTarget(
        reason="cannot serialize shared strings without loaded sharedStrings.xml",
      )
    }
    let sst_bytes = serialize_shared_strings_surgical(
      parsed_sst.doc,
      base_sst_len,
      planned_new_strings,
      parsed_sst.base_ref_count,
      sst_ref_delta,
    )
    updates.push(
      @opc.PartUpdate::SetPart(
        name=sst_path,
        bytes=sst_bytes,
        content_type=None,
      ),
    )
  }
  let serialized_xml_parts = updates.length()
  let (out_bytes, metrics) = self.opc.save_with_updates(updates, cancel?)
  (
    out_bytes,
    XlsxSaveMetrics::{
      rewritten_parts: metrics.rewritten_parts,
      passthrough_parts: metrics.passthrough_parts,
      deleted_parts: metrics.deleted_parts,
      serialized_xml_parts,
      bytes_read: metrics.bytes_read,
    },
  )
}
