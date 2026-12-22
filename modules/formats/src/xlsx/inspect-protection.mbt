///|
priv struct ProtectionScanState {
  revision : Int32
  stream : @archive.EntryStream
  mut carry : Bytes
  mut scanned : Int64
  mut in_sheet_data : Bool
  mut sheet_data_depth : Int32
}

///|
fn scan_protection_chunk(
  state_carry : Bytes,
  in_sheet_data : Bool,
  sheet_data_depth : Int32,
  done : Bool,
) -> ((Bool, Bool, String?)?, Bytes, Bool, Int32) {
  let mut carry = state_carry
  let mut in_data = in_sheet_data
  let mut depth = sheet_data_depth
  let mut cursor = 0
  while cursor < carry.length() {
    guard find_from(carry, b"<", cursor) is Some(lt) else {
      cursor = carry.length()
      break
    }
    guard complete_markup_end(carry, lt) is Some(end) else {
      cursor = lt
      break
    }
    if starts_with(carry, lt, b"<!--") ||
      starts_with(carry, lt, b"<?") ||
      starts_with(carry, lt, b"<![CDATA[") {
      cursor = end
      continue
    }
    if starts_with(carry, lt, b"</") {
      let name = local_xml_name(tag_token(carry, lt + 1))
      if in_data {
        if name == "sheetData" && depth == 0 {
          in_data = false
        } else if depth > 0 {
          depth -= 1
        }
      }
      cursor = end
      continue
    }
    let name = local_xml_name(tag_token(carry, lt))
    let self_closing = end >= 2 && carry[end - 2] == b'/'
    if in_data {
      if !self_closing {
        depth += 1
      }
    } else if name == "sheetData" {
      if !self_closing {
        in_data = true
        depth = 0
      }
    } else if name == "sheetProtection" {
      let attrs = scan_tag_attributes(carry, lt + 1, end) catch {
        @failure.Failure(message~, ..) =>
          return (Some((false, false, Some(message))), b"", in_data, depth)
      }
      for (an, av, _) in attrs {
        if an == "sheet" {
          return (
            Some((av == "1" || av == "true", true, None)),
            b"",
            in_data,
            depth,
          )
        }
      }
      return (Some((false, true, None)), b"", in_data, depth)
    }
    cursor = end
  }
  if cursor > 0 {
    carry = if cursor >= carry.length() {
      b""
    } else {
      carry[cursor:].to_owned()
    }
  }
  if carry.length() > RowBlockBudget {
    return (
      Some((false, false, Some("Worksheet markup exceeds scan buffer"))),
      b"",
      in_data,
      depth,
    )
  }
  if done {
    return (Some((false, true, None)), b"", in_data, depth)
  }
  (None, carry, in_data, depth)
}

///|
/// A-27: For Stored worksheets, read only the bounded tail slice (64 KiB) to
/// inspect trailing <sheetProtection> in O(1) bytes instead of streaming from byte 0.
fn Session::scan_stored_protection_tail(
  self : Session,
  part : String,
) -> (Bool, Bool, String?)? raise @failure.Failure {
  let entry_size = self.opc.entry_size(part) catch {
    @failure.Failure(code="source-range-required", ..) as err => raise err
    @failure.Failure(message~, ..) => return Some((false, false, Some(message)))
  }
  if entry_size > self.budget.entry_bytes {
    return Some(
      (false, false, Some("Worksheet exceeds protection scan budget")),
    )
  }
  let tail_len = entry_size.min(SparseTailMetaBytes).to_int()
  let tail_start = entry_size - tail_len.to_int64()
  let stream = self.opc.open_entry_stream_at_offset(part, tail_start) catch {
    @failure.Failure(code="source-range-required", ..) as err => raise err
    @failure.Failure(message~, ..) => return Some((false, false, Some(message)))
  }
  let parts : Array[Bytes] = []
  for ;; {
    let (chunk, done) = stream.pull() catch {
      @failure.Failure(code="source-range-required", ..) as err => raise err
      @failure.Failure(message~, ..) =>
        return Some((false, false, Some(message)))
    }
    if !chunk.is_empty() {
      parts.push(chunk)
    }
    if done {
      break
    }
  }
  let tail_bytes = join_raw_bytes(parts)
  let slice = if tail_start == 0L {
    tail_bytes
  } else {
    let mut last_close : Int32? = None
    let mut scan_pos = 0
    while scan_pos < tail_bytes.length() {
      guard find_from(tail_bytes, b"</", scan_pos) is Some(lt) else { break }
      guard complete_markup_end(tail_bytes, lt) is Some(end) else { break }
      if local_xml_name(tag_token(tail_bytes, lt + 1)) == "sheetData" {
        last_close = Some(end)
      }
      scan_pos = end
    }
    match last_close {
      Some(end) => tail_bytes[end:].to_owned()
      // Trailing XML after </sheetData> exceeded 64 KiB; fall back to resumable stream.
      None => return None
    }
  }
  let (result, _, _, _) = scan_protection_chunk(slice, false, 0, true)
  result
}

///|
/// A-20 / A-27: Scan worksheet XML stream non-destructively for trailing <sheetProtection>
/// without loading cell records or mutating sparse row_blocks.
/// Stored entries read only the tail 64 KiB; Deflate entries persist resumable state
/// across `source-range-required` retries so scanning never restarts from byte 0.
fn Session::scan_sheet_protection_stream(
  self : Session,
  part : String,
) -> (Bool, Bool, String?) raise @failure.Failure {
  let is_stored = self.opc.entry_is_stored(part) catch {
    @failure.Failure(code="source-range-required", ..) as err => raise err
    @failure.Failure(message~, ..) => return (false, false, Some(message))
  }
  if is_stored && !self.protection_scans.contains(part) {
    if self.scan_stored_protection_tail(part) is Some(res) {
      return res
    }
  }
  let state = match self.protection_scans.get(part) {
    Some(existing) if existing.revision == self.revision => existing
    _ => {
      let stream = self.opc.open_entry_stream(part) catch {
        @failure.Failure(code="source-range-required", ..) as err => raise err
        @failure.Failure(message~, ..) => return (false, false, Some(message))
      }
      let fresh : ProtectionScanState = {
        revision: self.revision,
        stream,
        carry: b"",
        scanned: 0L,
        in_sheet_data: false,
        sheet_data_depth: 0,
      }
      self.protection_scans[part] = fresh
      fresh
    }
  }
  let max_bytes = self.budget.entry_bytes
  for ;; {
    let (chunk, done) = state.stream.pull() catch {
      @failure.Failure(code="source-range-required", ..) as err => raise err
      @failure.Failure(message~, ..) => {
        self.protection_scans.remove(part)
        return (false, false, Some(message))
      }
    }
    state.scanned += chunk.length().to_int64()
    if state.scanned > max_bytes {
      self.protection_scans.remove(part)
      return (false, false, Some("Worksheet exceeds protection scan budget"))
    }
    if chunk.length() > 0 {
      state.carry = state.carry + chunk
    }
    let (found, next_carry, next_in_data, next_depth) = scan_protection_chunk(
      state.carry,
      state.in_sheet_data,
      state.sheet_data_depth,
      done,
    )
    state.carry = next_carry
    state.in_sheet_data = next_in_data
    state.sheet_data_depth = next_depth
    if found is Some(result) {
      self.protection_scans.remove(part)
      return result
    }
  }
}

///|
fn Session::inspect_sheet_locked(
  self : Session,
  sheet : Sheet,
) -> (Bool, Bool, String?) raise @failure.Failure {
  if sheet.locked {
    return (true, true, None)
  }
  if self.protection_cache.get(sheet.id) is Some((rev, locked, known, diag)) &&
    rev == self.revision {
    return (locked, known, diag)
  }
  let result = if self.is_sparse_sheet(sheet.id) &&
    self.row_blocks is Some(blocks) {
    let cached_doc = if blocks.complete {
      blocks.ensure_meta_doc(self.budget.xml_depth, self.budget.entry_bytes) catch {
        @failure.Failure(code="source-range-required", ..) as err => raise err
        @failure.Failure(message~, ..) => return (false, false, Some(message))
      }
    } else {
      blocks.tail_meta_doc
    }
    match cached_doc {
      Some(doc) =>
        try {
          let tree = Tree::new(doc)
          let root = tree.sheet_root()
          let locked = tree
            .one(root.id, "sheetProtection")
            .map(node => flag(node, "sheet"))
            .unwrap_or(false)
          (locked, true, None)
        } catch {
          @failure.Failure(code="source-range-required", ..) as err => raise err
          @failure.Failure(message~, ..) => (false, false, Some(message))
        }
      None => self.scan_sheet_protection_stream(sheet.id)
    }
  } else if sheet.deferred {
    self.scan_sheet_protection_stream(sheet.id)
  } else {
    (false, true, None)
  }
  self.protection_cache[sheet.id] = (
    self.revision,
    result.0,
    result.1,
    result.2,
  )
  result
}
