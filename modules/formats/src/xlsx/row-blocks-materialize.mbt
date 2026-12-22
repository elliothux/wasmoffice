///|
const MaxMaterializeBytes : Int64 = 134217728L

///|
priv struct MaterializeState {
  sheet_id : String
  revision : Int32
  has_sparse : Bool
  merger : SheetMergeStream?
  stream : @archive.EntryStream?
  parts : Array[Bytes]
  mut total_bytes : Int64
}

///|
pub fn Session::finish_row_blocks(
  self : Session,
) -> Unit raise @failure.Failure {
  guard self.row_blocks is Some(blocks) else { return }
  let mut found = -1
  for i, sheet in self.sheets {
    if sheet.id == blocks.part {
      found = i
      break
    }
  }
  guard found >= 0 else { return }
  let index = found
  let sheet = self.sheets[index]
  if blocks.complete && !sheet.deferred {
    return
  }
  for other_idx in 0..<self.sheets.length() {
    if other_idx != index {
      let other = self.sheets[other_idx]
      if other.deferred && other.cells.is_empty() {
        self.load_deferred_sheet(other_idx)
      }
    }
  }
  @archive.mark_sheet_materialized()
  let has_sparse = sheet.has_sparse_changes()
  let mat = match self.materialize {
    Some(existing) if existing.sheet_id == sheet.id &&
      existing.revision == self.revision &&
      existing.has_sparse == has_sparse => existing
    _ => {
      let fresh : MaterializeState = if has_sparse {
        let (writes, bounds) = sheet.sparse_write_list()
        let merger = SheetMergeStream::new(
          self.opc,
          blocks.part,
          writes,
          dimension_bounds=bounds,
        )
        {
          sheet_id: sheet.id,
          revision: self.revision,
          has_sparse,
          merger: Some(merger),
          stream: None,
          parts: [],
          total_bytes: 0L,
        }
      } else {
        let stream = self.opc.open_entry_stream(blocks.part)
        {
          sheet_id: sheet.id,
          revision: self.revision,
          has_sparse,
          merger: None,
          stream: Some(stream),
          parts: [],
          total_bytes: 0L,
        }
      }
      self.materialize = Some(fresh)
      fresh
    }
  }
  let exact = try {
    if mat.merger is Some(merger) {
      for ;; {
        let (chunk, done) = merger.next_chunk()
        if chunk.length() > 0 {
          mat.total_bytes += chunk.length().to_int64()
          guard mat.total_bytes <= self.budget.entry_bytes &&
            mat.total_bytes <= MaxMaterializeBytes else {
            @failure.reject(
              "limit-exceeded",
              "Worksheet exceeds materialized entry budget",
              part=blocks.part,
            )
          }
          mat.parts.push(chunk)
        }
        if done {
          break
        }
      }
    } else if mat.stream is Some(stream) {
      for ;; {
        let (chunk, done) = stream.pull()
        if chunk.length() > 0 {
          mat.total_bytes += chunk.length().to_int64()
          guard mat.total_bytes <= self.budget.entry_bytes &&
            mat.total_bytes <= MaxMaterializeBytes else {
            @failure.reject(
              "limit-exceeded",
              "Worksheet exceeds materialized entry budget",
              part=blocks.part,
            )
          }
          mat.parts.push(chunk)
        }
        if done {
          break
        }
      }
    }
    join_raw_bytes(mat.parts)
  } catch {
    @failure.Failure(code="source-range-required", ..) as err => raise err
    err => {
      self.materialize = None
      raise err
    }
  }
  self.materialize = None
  if has_sparse {
    self.materialized_sparse_sheets.insert(sheet.id)
  }
  self.install_sheet_bytes(index, exact, deferred=false)
  blocks.complete = true
  blocks.stream = None
  blocks.revisit = None
  blocks.carry = b""
  blocks.carry_at = 0
  for block in blocks.blocks {
    block.xml = None
  }
  blocks.row_bytes_used = 0
  blocks.checkpoints.clear()
  blocks.dict_bytes_used = 0
  blocks.record_metrics()
  self.row_blocks = None
  self.calculate_loaded()
}

///|
fn join_raw_bytes(
  parts : Array[Bytes],
  limit~ : Int64 = MaxMaterializeBytes,
) -> Bytes raise @failure.Failure {
  let mut total = 0L
  for p in parts {
    total += p.length().to_int64()
    guard total <= limit && total <= 2147483647L else {
      @failure.reject(
        "limit-exceeded", "Worksheet exceeds materialized byte limit",
      )
    }
  }
  if total == 0L {
    return b""
  }
  let out = FixedArray::make(total.to_int(), b'\x00')
  let mut at = 0
  for p in parts {
    out.blit_from_bytesview(at, p)
    at += p.length()
  }
  Bytes::from_array(out)
}

///|
fn Session::calculate_for_sheets(
  self : Session,
  sheets : Array[Sheet],
) -> (Calculation?, String) raise @failure.Failure {
  if self.row_blocks is Some(blocks) &&
    !(blocks.all_resident() &&
    sheets.all(s => !s.deferred || s.id == blocks.part)) {
    return (None, "")
  }
  let calc = Some(self.calculate(sheets, None, [], self.workbook)) catch {
    @failure.Failure(code~, message~, ..) if code == "unsupported-formula" ||
      code == "formula-syntax" ||
      code == "invalid-address" ||
      code == "circular-reference" => return (None, message)
    error => raise error
  }
  (calc, "")
}

///|
fn Session::calculate_loaded(self : Session) -> Unit raise @failure.Failure {
  let (calc, message) = self.calculate_for_sheets(self.sheets)
  self.calculation = calc
  if !message.is_empty() && self.read_only.is_empty() {
    self.read_only = message
  }
}

///|
fn Session::install_sheet_bytes(
  self : Session,
  index : Int32,
  bytes : Bytes,
  deferred~ : Bool,
) -> Unit raise @failure.Failure {
  let current = self.sheets[index]
  let document = @xml.Document::parse(
    bytes,
    current.id,
    self.budget.xml_depth,
    self.budget.entry_bytes,
  )
  let loaded = Sheet::read(
    current.id,
    current.name,
    current.state,
    document,
    self.strings,
    self.styles.length(),
  )
  self.sheets[index] = { ..loaded, deferred, }
}

///|
fn Session::sheet_index_loaded(
  self : Session,
  part : String,
) -> Int32 raise @failure.Failure {
  for index, sheet in self.sheets {
    if sheet.id == part {
      return index
    }
  }
  @failure.reject("invalid-sheet", "Unknown worksheet identity")
}

///|
fn Session::read_opc_xml_resumable(
  self : Session,
  part : String,
) -> @xml.Document raise @failure.Failure {
  let (stream, parts, saved_total) = match self.xml_load {
    Some((saved_part, saved_stream, saved_parts, saved_total)) if saved_part ==
      part => (saved_stream, saved_parts, saved_total)
    _ => {
      let opened = self.opc.open_entry_stream(part)
      let fresh_parts : Array[Bytes] = []
      self.xml_load = Some((part, opened, fresh_parts, 0L))
      (opened, fresh_parts, 0L)
    }
  }
  let mut total_bytes = saved_total
  let raw = try {
    for ;; {
      let (chunk, done) = stream.pull()
      if chunk.length() > 0 {
        total_bytes += chunk.length().to_int64()
        guard total_bytes <= self.budget.entry_bytes &&
          total_bytes <= MaxMaterializeBytes else {
          @failure.reject(
            "limit-exceeded",
            "Worksheet exceeds materialized entry budget",
            part~,
          )
        }
        parts.push(chunk)
        self.xml_load = Some((part, stream, parts, total_bytes))
      }
      if done {
        break
      }
    }
    join_raw_bytes(parts)
  } catch {
    @failure.Failure(code="source-range-required", ..) as err => raise err
    err => {
      self.xml_load = None
      raise err
    }
  }
  self.xml_load = None
  @xml.Document::parse(
    raw,
    part,
    self.budget.xml_depth,
    self.budget.entry_bytes,
  )
}

///|
fn Session::load_deferred_sheet(
  self : Session,
  index : Int32,
) -> Unit raise @failure.Failure {
  let current = self.sheets[index]
  guard current.deferred && current.cells.is_empty() else { return }
  let document = self.read_opc_xml_resumable(current.id)
  let loaded = Sheet::read(
    current.id,
    current.name,
    current.state,
    document,
    self.strings,
    self.styles.length(),
  )
  self.sheets[index] = loaded
}

///|
fn placeholder_sheet(
  id : String,
  name : String,
  state : String,
  strings : Array[(String, Bool)],
  style_count : Int32,
  depth : Int32,
  limit : Int64,
) -> Sheet raise @failure.Failure {
  let document = @xml.Document::parse(
    @utf8.encode(
      "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData/></worksheet>",
    ),
    id,
    depth,
    limit,
  )
  {
    ..Sheet::read(id, name, state, document, strings, style_count),
    deferred: true,
    sparse_edits: @sorted_map.SortedMap([]),
    sparse_cache_edits: @sorted_map.SortedMap([]),
    sparse_audit: None,
  }
}
