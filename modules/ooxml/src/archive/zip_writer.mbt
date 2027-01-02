///|
/// Surgical modification to apply to a `ZipArchive`.
#derive(Debug, Eq)
pub(all) enum ArchivePatch {
  Replace(name~ : String, bytes~ : Bytes)
  Add(name~ : String, bytes~ : Bytes)
  Delete(name~ : String)
}

///|
/// Telemetry describing how a surgical ZIP write processed entries.
#derive(Debug, Eq)
pub struct ArchiveWriteMetrics {
  rewritten_entries : Int32
  passthrough_entries : Int32
  deleted_entries : Int32
  bytes_read : Int32
}

///|
priv enum WriteItem {
  Passthrough(Int32)
  Written(name~ : String, bytes~ : Bytes, existing_idx~ : Int32?)
}

///|
fn encode_entry_payload(
  bytes : Bytes,
  mode : Compression?,
) -> (Compression, Bytes) {
  match mode {
    Some(Store) => (Store, bytes)
    Some(Deflate) => (Deflate, @flate.deflate_all(bytes[:]))
    None =>
      if bytes.is_empty() {
        (Store, bytes)
      } else {
        let compressed = @flate.deflate_all(bytes[:])
        if compressed.length() < bytes.length() {
          (Deflate, compressed)
        } else {
          (Store, bytes)
        }
      }
  }
}

///|
fn copy_non_zip64_extra(
  record : Bytes,
  extra_offset : Int32,
  extra_len : Int32,
) -> Array[Byte] raise @base.CoreError {
  let out : Array[Byte] = []
  let end = extra_offset + extra_len
  for cursor = extra_offset; cursor < end; {
    let id = read_u16_le(record[:], cursor)
    let len = read_u16_le(record[:], cursor + 2)
    if id != ZIP64_EXTRA_ID {
      push_bytes(out, record[cursor:cursor + 4 + len])
    }
    continue cursor + 4 + len
  }
  out
}

///|
fn append_local_new(
  out : Array[Byte],
  name_bytes : Bytes,
  compression : Compression,
  crc : UInt32,
  compressed : Bytes,
  uncompressed_len : Int32,
  timestamp : BytesView,
  use_zip64 : Bool,
) -> Unit {
  let comp_code = match compression {
    Store => 0
    Deflate => 8
  }
  push_u32_le(out, SIG_LOCAL_HEADER)
  push_u16_le(out, if use_zip64 { 45 } else { 20 })
  push_u16_le(out, FLAG_UTF8)
  push_u16_le(out, comp_code)
  push_bytes(out, timestamp)
  push_u32_le(out, crc)
  if use_zip64 {
    push_u32_le(out, 0xffffffffU)
    push_u32_le(out, 0xffffffffU)
  } else {
    push_u32_le(out, compressed.length().reinterpret_as_uint())
    push_u32_le(out, uncompressed_len.reinterpret_as_uint())
  }
  push_u16_le(out, name_bytes.length())
  push_u16_le(out, if use_zip64 { 20 } else { 0 })
  push_bytes(out, name_bytes[:])
  if use_zip64 {
    push_u16_le(out, ZIP64_EXTRA_ID)
    push_u16_le(out, 16)
    push_u64_le(out, uncompressed_len.to_uint64())
    push_u64_le(out, compressed.length().to_uint64())
  }
  push_bytes(out, compressed[:])
}

///|
fn append_central_new(
  out : Array[Byte],
  name_bytes : Bytes,
  compression : Compression,
  crc : UInt32,
  compressed_len : Int32,
  uncompressed_len : Int32,
  local_offset : Int32,
  timestamp : BytesView,
  extra_tail : Array[Byte],
  use_zip64 : Bool,
  flags~ : Int32 = FLAG_UTF8,
) -> Unit {
  let comp_code = match compression {
    Store => 0
    Deflate => 8
  }
  let extra_len = extra_tail.length() + (if use_zip64 { 28 } else { 0 })
  push_u32_le(out, SIG_CENTRAL_HEADER)
  push_u16_le(out, if use_zip64 { 45 } else { 20 })
  push_u16_le(out, if use_zip64 { 45 } else { 20 })
  push_u16_le(out, flags)
  push_u16_le(out, comp_code)
  push_bytes(out, timestamp)
  push_u32_le(out, crc)
  if use_zip64 {
    push_u32_le(out, 0xffffffffU)
    push_u32_le(out, 0xffffffffU)
  } else {
    push_u32_le(out, compressed_len.reinterpret_as_uint())
    push_u32_le(out, uncompressed_len.reinterpret_as_uint())
  }
  push_u16_le(out, name_bytes.length())
  push_u16_le(out, extra_len)
  push_u16_le(out, 0)
  push_u16_le(out, 0)
  push_u16_le(out, 0)
  push_u32_le(out, 0U)
  if use_zip64 {
    push_u32_le(out, 0xffffffffU)
  } else {
    push_u32_le(out, local_offset.reinterpret_as_uint())
  }
  push_bytes(out, name_bytes[:])
  if use_zip64 {
    push_u16_le(out, ZIP64_EXTRA_ID)
    push_u16_le(out, 24)
    push_u64_le(out, uncompressed_len.to_uint64())
    push_u64_le(out, compressed_len.to_uint64())
    push_u64_le(out, local_offset.to_uint64())
  }
  for b in extra_tail {
    out.push(b)
  }
}

///|
fn append_eocd_trailer(
  out : Array[Byte],
  entry_count : Int32,
  cd_offset : Int32,
  cd_size : Int32,
  comment : Bytes,
  use_zip64 : Bool,
) -> Unit {
  if use_zip64 {
    let zip64_eocd_offset = out.length()
    push_u32_le(out, SIG_ZIP64_EOCD)
    push_u64_le(out, 44UL)
    push_u16_le(out, 45)
    push_u16_le(out, 45)
    push_u32_le(out, 0U)
    push_u32_le(out, 0U)
    push_u64_le(out, entry_count.to_uint64())
    push_u64_le(out, entry_count.to_uint64())
    push_u64_le(out, cd_size.to_uint64())
    push_u64_le(out, cd_offset.to_uint64())
    push_u32_le(out, SIG_ZIP64_LOCATOR)
    push_u32_le(out, 0U)
    push_u64_le(out, zip64_eocd_offset.to_uint64())
    push_u32_le(out, 1U)
  }
  push_u32_le(out, SIG_EOCD)
  push_u16_le(out, 0)
  push_u16_le(out, 0)
  if use_zip64 {
    push_u16_le(out, 0xffff)
    push_u16_le(out, 0xffff)
    push_u32_le(out, 0xffffffffU)
    push_u32_le(out, 0xffffffffU)
  } else {
    push_u16_le(out, entry_count)
    push_u16_le(out, entry_count)
    push_u32_le(out, cd_size.reinterpret_as_uint())
    push_u32_le(out, cd_offset.reinterpret_as_uint())
  }
  push_u16_le(out, comment.length())
  push_bytes(out, comment[:])
}

///|
fn check_output_capacity(
  out_len : Int32,
  add_len : Int32,
  limit : Int32,
) -> Unit raise @base.CoreError {
  if add_len < 0 || add_len > limit - out_len {
    raise @base.BudgetExceeded(kind="zip_output_bytes", actual=limit, limit~)
  }
}

///|
fn build_archive_bytes(
  entries : Array[(String, Bytes, Compression?)],
  comment : Bytes,
  force_zip64 : Bool,
  budget : @base.Budget,
  cancel : @base.CancellationToken,
) -> Bytes raise @base.CoreError {
  guard comment.length() <= MAX_ZIP_COMMENT else {
    raise @base.InvalidTarget(reason="ZIP comment exceeds 65535 bytes")
  }
  let usage = @base.BudgetUsage::new(budget)
  usage.check_resources(entries.length())
  let seen : Map[String, Bool] = Map([])
  let encoded : Array[(Bytes, Compression, UInt32, Bytes, Int32)] = []
  let mut total_uncompressed = 0
  for item in entries {
    cancel.check()
    let (name, payload, mode) = item
    let is_dir = name.has_suffix("/")
    validate_entry_name(name, allow_directory=is_dir)
    if is_dir {
      guard payload.is_empty() && !(mode is Some(Deflate)) else {
        raise @base.InvalidTarget(
          reason="directory ZIP entry must be 0-byte STORE: \{name}",
        )
      }
    }
    let normalized = name.to_lower()
    guard !seen.contains(normalized) else {
      raise @base.CorruptFormat(
        part=name,
        reason="duplicate ZIP entry name: \{name}",
      )
    }
    seen[normalized] = true
    usage.check_bytes(payload.length())
    if payload.length() > budget.max_bytes() - total_uncompressed {
      raise @base.BudgetExceeded(
        kind="zip_total_uncompressed_bytes",
        actual=budget.max_bytes(),
        limit=budget.max_bytes(),
      )
    }
    total_uncompressed += payload.length()
    let name_bytes = @utf8.encode(name)
    let crc = crc32(payload[:])
    let (compression, compressed) = encode_entry_payload(payload, mode)
    encoded.push((name_bytes, compression, crc, compressed, payload.length()))
  }
  let use_zip64 = force_zip64 || entries.length() >= 65535
  let out : Array[Byte] = []
  let offsets : Array[Int32] = []
  let default_ts = b"\x00\x00\x21\x00"[:]
  for item in encoded {
    cancel.check()
    let (name_bytes, compression, crc, compressed, uncomp_len) = item
    offsets.push(out.length())
    let local_overhead = 30 +
      name_bytes.length() +
      (if use_zip64 { 20 } else { 0 })
    check_output_capacity(
      out.length(),
      local_overhead + compressed.length(),
      budget.max_bytes(),
    )
    append_local_new(
      out, name_bytes, compression, crc, compressed, uncomp_len, default_ts, use_zip64,
    )
  }
  let cd_offset = out.length()
  for i, item in encoded {
    cancel.check()
    let (name_bytes, compression, crc, compressed, uncomp_len) = item
    let central_overhead = 46 +
      name_bytes.length() +
      (if use_zip64 { 28 } else { 0 })
    check_output_capacity(out.length(), central_overhead, budget.max_bytes())
    append_central_new(
      out,
      name_bytes,
      compression,
      crc,
      compressed.length(),
      uncomp_len,
      offsets[i],
      default_ts,
      [],
      use_zip64,
    )
  }
  let cd_size = out.length() - cd_offset
  let trailer_len = (if use_zip64 { 76 } else { 0 }) + 22 + comment.length()
  check_output_capacity(out.length(), trailer_len, budget.max_bytes())
  append_eocd_trailer(
    out,
    encoded.length(),
    cd_offset,
    cd_size,
    comment,
    use_zip64,
  )
  Bytes::from_array(out)
}

///|
/// Build a new ZIP32/ZIP64 archive from `(name, bytes)` pairs.
pub fn create_zip(
  entries : Array[(String, Bytes)],
  comment~ : String = "",
  force_zip64~ : Bool = false,
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> Bytes raise @base.CoreError {
  let active_budget = match budget {
    Some(b) => b
    None => default_budget()
  }
  let active_cancel = match cancel {
    Some(c) => c
    None => @base.CancellationToken::new()
  }
  let typed = entries.map(item => (item.0, item.1, None))
  build_archive_bytes(
    typed,
    @utf8.encode(comment),
    force_zip64,
    active_budget,
    active_cancel,
  )
}

///|
/// Build a new ZIP32/ZIP64 archive with explicit per-entry compression choices.
pub fn create_zip_with_compression(
  entries : Array[(String, Bytes, Compression)],
  comment~ : String = "",
  force_zip64~ : Bool = false,
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> Bytes raise @base.CoreError {
  let active_budget = match budget {
    Some(b) => b
    None => default_budget()
  }
  let active_cancel = match cancel {
    Some(c) => c
    None => @base.CancellationToken::new()
  }
  let typed = entries.map(item => (item.0, item.1, Some(item.2)))
  build_archive_bytes(
    typed,
    @utf8.encode(comment),
    force_zip64,
    active_budget,
    active_cancel,
  )
}

///|
/// Surgically write a new ZIP archive copying unmodified entries raw without recompression.
pub fn ZipArchive::save_surgical(
  self : ZipArchive,
  patches : Array[ArchivePatch],
  force_zip64~ : Bool = false,
  cancel? : @base.CancellationToken,
) -> (Bytes, ArchiveWriteMetrics) raise @base.CoreError {
  let active_cancel = match cancel {
    Some(c) => c
    None => @base.CancellationToken::new()
  }
  active_cancel.check()
  self.source.verify_version()
  let bytes_before = self.source.bytes_read()
  let replaced_by_idx : Map[Int32, (String, Bytes)] = Map([])
  let deleted_by_idx : Map[Int32, Bool] = Map([])
  let added : Array[(String, Bytes)] = []
  let touched_normalized : Map[String, Bool] = Map([])
  for patch in patches {
    active_cancel.check()
    let (name, is_add, is_delete, payload) = match patch {
      Replace(name~, bytes~) => (name, false, false, Some(bytes))
      Add(name~, bytes~) => (name, true, false, Some(bytes))
      Delete(name~) => (name, false, true, None)
    }
    validate_entry_name(name)
    let normalized = name.to_lower()
    guard !touched_normalized.contains(normalized) else {
      raise @base.InvalidTarget(reason="duplicate archive patch for \{name}")
    }
    touched_normalized[normalized] = true
    if is_add {
      guard !self.by_normalized.contains(normalized) else {
        raise @base.InvalidTarget(
          reason="cannot add existing ZIP entry: \{name}",
        )
      }
      added.push((name, payload.unwrap()))
    } else {
      guard self.by_normalized.get(normalized) is Some(idx) else {
        raise @base.InvalidTarget(
          reason="ZIP entry not found for patch: \{name}",
        )
      }
      if is_delete {
        deleted_by_idx[idx] = true
      } else {
        let actual_name = self.entries_in_order[idx].info.name
        replaced_by_idx[idx] = (actual_name, payload.unwrap())
      }
    }
  }
  let plan : Array[WriteItem] = []
  let mut rewritten_entries = 0
  let mut passthrough_entries = 0
  for idx in 0..<self.entries_in_order.length() {
    if deleted_by_idx.contains(idx) {
      continue
    }
    match replaced_by_idx.get(idx) {
      Some((name, bytes)) => {
        plan.push(Written(name~, bytes~, existing_idx=Some(idx)))
        rewritten_entries += 1
      }
      None => {
        plan.push(Passthrough(idx))
        passthrough_entries += 1
      }
    }
  }
  for item in added {
    plan.push(Written(name=item.0, bytes=item.1, existing_idx=None))
    rewritten_entries += 1
  }
  let usage = @base.BudgetUsage::new(self.budget)
  usage.check_resources(plan.length())
  let use_zip64 = force_zip64 || self.is_zip64_archive || plan.length() >= 65535
  let out : Array[Byte] = []
  let offsets : Array[Int32] = []
  let written_meta : Map[
    Int32,
    (Bytes, Compression, UInt32, Bytes, Int32, BytesView),
  ] = Map([])
  let mut total_uncompressed = 0
  for i, item in plan {
    active_cancel.check()
    self.source.verify_version()
    offsets.push(out.length())
    match item {
      Passthrough(idx) => {
        let rec = self.entries_in_order[idx]
        let uncomp = rec.info.uncompressed_size
        if uncomp > self.budget.max_bytes() - total_uncompressed {
          raise @base.BudgetExceeded(
            kind="zip_total_uncompressed_bytes",
            actual=self.budget.max_bytes(),
            limit=self.budget.max_bytes(),
          )
        }
        total_uncompressed += uncomp
        let span = self.validate_local_span(idx)
        let local_start = rec.info.local_header_offset
        let raw_len = span.local_end - local_start
        check_output_capacity(out.length(), raw_len, self.budget.max_bytes())
        for offset = local_start; offset < span.local_end; {
          active_cancel.check()
          let chunk_len = (span.local_end - offset).min(ZIP_IO_CHUNK)
          let chunk = self.source.read(offset, chunk_len)
          push_bytes(out, chunk[:])
          continue offset + chunk_len
        }
      }
      Written(name~, bytes~, existing_idx~) => {
        usage.check_bytes(bytes.length())
        if bytes.length() > self.budget.max_bytes() - total_uncompressed {
          raise @base.BudgetExceeded(
            kind="zip_total_uncompressed_bytes",
            actual=self.budget.max_bytes(),
            limit=self.budget.max_bytes(),
          )
        }
        total_uncompressed += bytes.length()
        let name_bytes = @utf8.encode(name)
        let crc = crc32(bytes[:])
        let (compression, compressed) = encode_entry_payload(bytes, None)
        let timestamp = match existing_idx {
          Some(idx) => self.entries_in_order[idx].central_record[12:16]
          None => b"\x00\x00\x21\x00"[:]
        }
        let local_overhead = 30 +
          name_bytes.length() +
          (if use_zip64 { 20 } else { 0 })
        check_output_capacity(
          out.length(),
          local_overhead + compressed.length(),
          self.budget.max_bytes(),
        )
        append_local_new(
          out,
          name_bytes,
          compression,
          crc,
          compressed,
          bytes.length(),
          timestamp,
          use_zip64,
        )
        written_meta[i] = (
          name_bytes,
          compression,
          crc,
          compressed,
          bytes.length(),
          timestamp,
        )
      }
    }
  }
  let cd_offset = out.length()
  for i, item in plan {
    active_cancel.check()
    match item {
      Passthrough(idx) => {
        let rec = self.entries_in_order[idx]
        if use_zip64 && rec.info.is_zip64 {
          let extra_tail = copy_non_zip64_extra(
            rec.central_record,
            rec.central_extra_offset,
            rec.central_extra_len,
          )
          check_output_capacity(
            out.length(),
            46 + rec.raw_name_bytes.length() + extra_tail.length() + 28,
            self.budget.max_bytes(),
          )
          append_central_new(
            out,
            rec.raw_name_bytes,
            rec.info.compression,
            rec.info.crc32,
            rec.info.compressed_size,
            rec.info.uncompressed_size,
            offsets[i],
            rec.central_record[12:16],
            extra_tail,
            true,
            flags=rec.flags,
          )
        } else {
          check_output_capacity(
            out.length(),
            rec.central_record.length(),
            self.budget.max_bytes(),
          )
          let cd_start = out.length()
          push_bytes(out, rec.central_record[:])
          write_u32_le_at(out, cd_start + 42, offsets[i].reinterpret_as_uint())
        }
      }
      Written(existing_idx~, ..) => {
        let (name_bytes, compression, crc, compressed, uncomp_len, timestamp) = written_meta[i]
        let extra_tail = match existing_idx {
          Some(idx) => {
            let rec = self.entries_in_order[idx]
            copy_non_zip64_extra(
              rec.central_record,
              rec.central_extra_offset,
              rec.central_extra_len,
            )
          }
          None => []
        }
        check_output_capacity(
          out.length(),
          46 +
          name_bytes.length() +
          extra_tail.length() +
          (if use_zip64 { 28 } else { 0 }),
          self.budget.max_bytes(),
        )
        append_central_new(
          out,
          name_bytes,
          compression,
          crc,
          compressed.length(),
          uncomp_len,
          offsets[i],
          timestamp,
          extra_tail,
          use_zip64,
        )
      }
    }
  }
  let cd_size = out.length() - cd_offset
  let trailer_len = (if use_zip64 { 76 } else { 0 }) +
    22 +
    self.comment.length()
  check_output_capacity(out.length(), trailer_len, self.budget.max_bytes())
  append_eocd_trailer(
    out,
    plan.length(),
    cd_offset,
    cd_size,
    self.comment,
    use_zip64,
  )
  self.source.verify_version()
  active_cancel.check()
  let bytes_read = self.source.bytes_read() - bytes_before
  (
    Bytes::from_array(out),
    ArchiveWriteMetrics::{
      rewritten_entries,
      passthrough_entries,
      deleted_entries: deleted_by_idx.length(),
      bytes_read,
    },
  )
}
