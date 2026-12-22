///|
/// Producer supplying a streamed replacement entry in bounded chunks.
/// When `verifies_original` is true, Phase 0 skips redundant pre-verification
/// because the producer reads the full original entry from offset 0 to EOF.
pub(all) struct StreamReplacement {
  next_chunk : () -> (Bytes, Bool) raise @failure.Failure
  cancel : () -> Unit
  verifies_original : Bool
}

///|
/// Host output boundary. Rewritten entry, central, and end records emit ZIP64
/// when sizes or offsets reach the 0xffffffffL sentinel.
pub fn StreamWriter::write_next(
  self : StreamWriter,
  sink : (Int64, BytesView) -> Unit raise @failure.Failure,
) -> Bool raise @failure.Failure {
  self.guard_open()
  while self.pending is None && self.host_length == 0 && self.phase < 4 {
    self.produce()
  }
  if self.host_length > 0 {
    return true
  }
  if self.pending is Some(bytes) {
    let rest = bytes.length() - self.pending_at
    let length = rest.min(EntryChunkBytes)
    guard self.cursor + length.to_int64() <= self.archive.budget.output_bytes else {
      self.cancel()
      @failure.reject("limit-exceeded", "Saved package exceeds output budget")
    }
    sink(self.cursor, bytes[self.pending_at:self.pending_at + length])
    self.pending_at += length
    self.cursor += length.to_int64()
    if self.pending_at == bytes.length() {
      self.pending = None
      self.pending_at = 0
    }
  }
  if self.phase == 4 && self.pending is None {
    self.validated = true
    return false
  }
  true
}

///|
pub fn StreamWriter::cancel(self : StreamWriter) -> Unit {
  if !self.cancelled {
    for _, producer in self.streamed {
      (producer.cancel)()
    }
  }
  self.cancelled = true
  self.validated = false
  self.pending = None
  self.pending_at = 0
  self.host_length = 0
}

///|
pub(all) struct HostSpan {
  offset : Int64
  at : Int64
  length : Int32
  part : String
}

///|
/// The next external payload window. The host copies those file bytes into the package.
pub fn StreamWriter::take_host(
  self : StreamWriter,
) -> HostSpan? raise @failure.Failure {
  if self.host_length == 0 {
    return None
  }
  guard self.cursor + self.host_length.to_int64() <=
    self.archive.budget.output_bytes else {
    self.cancel()
    @failure.reject("limit-exceeded", "Saved package exceeds output budget")
  }
  let span : HostSpan = {
    offset: self.cursor,
    at: self.host_at,
    length: self.host_length,
    part: self.host_part,
  }
  self.cursor += self.host_length.to_int64()
  self.host_length = 0
  Some(span)
}

///|
pub fn StreamWriter::is_validated(self : StreamWriter) -> Bool {
  self.validated && !self.cancelled
}

///|
struct StreamWriter {
  archive : Package
  preserve_source : Bool
  originals : Array[String]
  entries : Array[String]
  replacements : Map[String, Bytes]
  streamed : Map[String, StreamReplacement]
  streamed_meta : Map[String, (Int64, UInt32, Bool)]
  mut verified : Int64
  mut verify_index : Int32
  mut verifier : EntryVerifier?
  mut cursor : Int64
  offsets : Array[Int64]
  mut local_index : Int32
  mut local_offset : Int64
  mut local_header_size : Int64
  mut central_start : Int64
  mut central_index : Int32
  mut phase : Int32
  mut pending : Bytes?
  mut pending_at : Int32
  mut validated : Bool
  mut cancelled : Bool
  mut source_at : Int64
  externals : Map[String, (Int64, UInt32)]
  mut host_part : String
  mut host_at : Int64
  mut host_length : Int32
  mut stream_crc : @checksum.Crc32
  mut stream_size : Int64
  mut stream_done : Bool
  mut stream_descriptor : Bool
  mut stream_zip64 : Bool
  mut stream_central_zip64_counted : Bool
  mut streamed_decoded : Int64
  mut streamed_payload_bytes : Int64
  mut extra_output_bytes : Int64
  fixed_output_bytes : Int64
  fixed_decoded : Int64
}

///|
pub fn Package::start_stream(
  self : Package,
  replacements : Map[String, Bytes],
  removed~ : Array[String] = [],
  external~ : Map[String, (Int64, UInt32)] = Map([]),
  streamed~ : Map[String, StreamReplacement] = Map([]),
) -> StreamWriter raise @failure.Failure {
  self.check()
  let preserve_source = replacements.is_empty() &&
    removed.is_empty() &&
    external.is_empty() &&
    streamed.is_empty()
  let sizes = Map::from_iter(
    replacements.iter().map(pair => (pair.0, pair.1.length().to_int64())),
  )
  for name, value in external {
    guard !sizes.contains(name) else {
      @failure.reject(
        "invalid-operation",
        "External media replaces a buffered part",
        part=name,
      )
    }
    sizes[name] = value.0
  }
  for name, _ in streamed {
    guard !sizes.contains(name) && !removed.contains(name) else {
      @failure.reject(
        "invalid-operation",
        "Streamed part conflicts with another change",
        part=name,
      )
    }
    guard !name.is_empty() &&
      !name.contains("\u0000") &&
      name.length() <= 65535 &&
      @utf8.encode(name).length() <= 65535 else {
      @failure.reject("malformed-package", "Invalid entry name", part=name)
    }
  }
  ignore(self.validate_change_sizes(sizes, removed~))
  let entries = if preserve_source { [] } else { self.names() }
  for name, _ in replacements {
    if !self.index.contains(name) {
      entries.push(name)
    }
  }
  for name, _ in external {
    if !self.index.contains(name) && !entries.contains(name) {
      entries.push(name)
    }
  }
  for name, _ in streamed {
    if !self.index.contains(name) && !entries.contains(name) {
      entries.push(name)
    }
  }
  let entries = entries.filter(name => !removed.contains(name))
  guard entries.length() <= self.budget.entries && entries.length() < 65535 else {
    @failure.reject("limit-exceeded", "Saved entry count budget exceeded")
  }
  let mut fixed_decoded = 0L
  let mut fixed_output_bytes = 0L
  for name in entries {
    let encoded_len = @utf8.encode(name).length().to_int64()
    let central_len = match self.index.get(name) {
      Some(entry) => entry.central_size.to_int64()
      None => 46L + encoded_len
    }
    fixed_output_bytes += central_len
    if streamed.contains(name) {
      fixed_output_bytes += 30L + encoded_len + 16L
      continue
    }
    let entry_output = match replacements.get(name) {
      Some(bytes) => {
        let size = bytes.length().to_int64()
        fixed_decoded += size
        let central_extra = if size >= 0xffffffffL &&
          self.index.get(name) is None {
          20L
        } else {
          0L
        }
        let local_extra = if size >= 0xffffffffL { 20L } else { 0L }
        30L + encoded_len + local_extra + size + central_extra
      }
      None =>
        match external.get(name) {
          Some((size, _)) => {
            fixed_decoded += size
            let central_extra = if size >= 0xffffffffL &&
              self.index.get(name) is None {
              20L
            } else {
              0L
            }
            let local_extra = if size >= 0xffffffffL { 20L } else { 0L }
            30L + encoded_len + local_extra + size + central_extra
          }
          None => {
            let entry = self.index[name]
            fixed_decoded += entry.decoded
            entry.local_end - entry.local_start
          }
        }
    }
    fixed_output_bytes += entry_output
  }
  if !preserve_source && !streamed.is_empty() {
    let end_bytes = if entries.length() > 65534 ||
      fixed_output_bytes >= 0xffffffffL {
      98L
    } else {
      22L
    }
    guard fixed_output_bytes + end_bytes <= self.budget.output_bytes else {
      @failure.reject("limit-exceeded", "Saved package exceeds output budget")
    }
  }
  let originals = self
    .names()
    .filter(name => {
      if self.cache.contains(name) {
        return false
      }
      if streamed.get(name) is Some(producer) && producer.verifies_original {
        return false
      }
      true
    })
  {
    archive: self,
    preserve_source,
    originals,
    entries,
    replacements: replacements.copy(),
    streamed: streamed.copy(),
    streamed_meta: Map([]),
    verified: self.inflated.to_int64(),
    verify_index: 0,
    verifier: None,
    cursor: 0L,
    offsets: Array::make(entries.length(), 0L),
    local_index: 0,
    local_offset: 0L,
    local_header_size: 0L,
    central_start: -1L,
    central_index: 0,
    phase: 0,
    pending: None,
    pending_at: 0,
    validated: false,
    cancelled: false,
    source_at: 0L,
    externals: external.copy(),
    host_part: "",
    host_at: 0L,
    host_length: 0,
    stream_crc: @checksum.Crc32(),
    stream_size: 0L,
    stream_done: false,
    stream_descriptor: false,
    stream_zip64: false,
    stream_central_zip64_counted: false,
    streamed_decoded: 0L,
    streamed_payload_bytes: 0L,
    extra_output_bytes: 0L,
    fixed_output_bytes,
    fixed_decoded,
  }
}

///|
fn StreamWriter::guard_open(self : StreamWriter) -> Unit raise @failure.Failure {
  guard !self.cancelled else {
    @failure.reject("invalid-operation", "Save was cancelled")
  }
  self.archive.check()
}

///|
fn StreamWriter::queue(self : StreamWriter, bytes : Bytes) -> Unit {
  self.pending = Some(bytes)
  self.pending_at = 0
}

///|
fn StreamWriter::produce(self : StreamWriter) -> Unit raise @failure.Failure {
  self.guard_open()
  if self.phase == 0 {
    if self.verify_index < self.originals.length() {
      self.verify_one()
    } else {
      self.phase = 1
    }
    return
  }
  if self.preserve_source {
    self.produce_source()
    return
  }
  if self.phase == 1 {
    self.produce_local()
  } else if self.phase == 2 {
    self.produce_central()
  } else if self.phase == 3 {
    self.queue(
      end_record(self.entries.length(), self.central_start, self.cursor),
    )
    self.phase = 4
  }
}

///|
fn StreamWriter::verify_one(self : StreamWriter) -> Unit raise @failure.Failure {
  let archive = self.archive
  let name = self.originals[self.verify_index]
  let entry = archive.index[name]
  let ceiling = archive.budget.entry_bytes.min(
    archive.budget.total_bytes - self.verified,
  )
  guard entry.decoded <= ceiling else {
    @failure.reject(
      "limit-exceeded",
      "Entry or cumulative decode budget exceeded",
      part=name,
    )
  }
  if entry.compression != 0 && entry.decoded > 268435456L {
    @failure.reject(
      "limit-exceeded",
      "Deflated entry exceeds the in-memory inflate budget",
      part=name,
    )
  }
  let verifier = self.verifier.unwrap_or_else(() => {
    let verifier = {
      crc: @checksum.Crc32(),
      inflater: if entry.compression == 0 {
        None
      } else {
        Some(EntryInflater::new(entry.decoded.to_int()))
      },
      offset: 0L,
    }
    self.verifier = Some(verifier)
    verifier
  })
  verifier.finish(archive.source, entry, ceiling, name, () => ())
  self.verified += entry.decoded
  self.verify_index += 1
  self.verifier = None
}

///|
fn StreamWriter::produce_source(
  self : StreamWriter,
) -> Unit raise @failure.Failure {
  let size = self.archive.source.size
  if self.source_at >= size {
    self.phase = 4
    return
  }
  let length = (size - self.source_at).min(EntryChunkBytes.to_int64()).to_int()
  let bytes = self.archive.source.read(self.source_at, length).to_owned()
  self.source_at += length.to_int64()
  self.queue(bytes)
  if self.source_at >= size {
    self.phase = 4
  }
}

///|
fn StreamWriter::produce_local(
  self : StreamWriter,
) -> Unit raise @failure.Failure {
  if self.local_index >= self.entries.length() {
    self.central_start = self.cursor
    self.phase = 2
    return
  }
  let name = self.entries[self.local_index]
  if self.local_offset == 0 {
    self.offsets[self.local_index] = self.cursor
    if self.cursor >= 0xffffffffL {
      self.extra_output_bytes += 12L
    }
  }
  if self.streamed.get(name) is Some(producer) {
    if self.local_offset == 0L {
      self.stream_crc = @checksum.Crc32()
      self.stream_size = 0L
      self.stream_done = false
      self.stream_descriptor = false
      self.stream_central_zip64_counted = false
      let zip64 = self.stream_needs_zip64()
      self.stream_zip64 = zip64
      if zip64 {
        self.extra_output_bytes += 28L
      }
      self.queue_local_header(streamed_local(self.archive, name, zip64~))
      return
    }
    if !self.stream_done {
      let (chunk, done) = (producer.next_chunk)()
      let len = chunk.length().to_int64()
      let next_size = self.stream_size + len
      let next_decoded = self.fixed_decoded + self.streamed_decoded + len
      let next_streamed = self.streamed_payload_bytes + len
      if next_size >= 0xffffffffL && !self.stream_central_zip64_counted {
        self.stream_central_zip64_counted = true
        self.extra_output_bytes += if self.offsets[self.local_index] >=
          0xffffffffL {
          16L
        } else {
          20L
        }
      }
      let projected_before_end = self.fixed_output_bytes +
        self.extra_output_bytes +
        next_streamed
      let end_bytes = if self.entries.length() > 65534 ||
        projected_before_end >= 0xffffffffL {
        98L
      } else {
        22L
      }
      guard next_size <= self.archive.budget.entry_bytes &&
        next_decoded <= self.archive.budget.total_bytes &&
        projected_before_end + end_bytes <= self.archive.budget.output_bytes else {
        self.cancel()
        @failure.reject(
          "limit-exceeded",
          "Streamed entry exceeds output or decode budget",
          part=name,
        )
      }
      if chunk.length() > 0 {
        self.stream_crc.update(chunk)
        self.stream_size = next_size
        self.streamed_decoded += len
        self.streamed_payload_bytes = next_streamed
        self.local_offset += len
        measure_reader_payload(output_buffer=chunk.length())
        self.queue(chunk)
      }
      if done {
        let crc = self.stream_crc.finish()
        self.streamed_meta[name] = (self.stream_size, crc, self.stream_zip64)
        self.stream_done = true
        self.stream_descriptor = true
      }
      return
    }
    if self.stream_descriptor {
      let (size, crc, zip64) = self.streamed_meta[name]
      self.stream_descriptor = false
      let descriptor = data_descriptor(crc, size, zip64~)
      self.local_offset += descriptor.length().to_int64()
      self.queue(descriptor)
      return
    }
  } else if self.externals.get(name) is Some((size, crc)) {
    if self.local_offset == 0L {
      self.queue_local_header(external_local(name, size, crc))
      return
    }
    let payload_at = self.local_offset - self.local_header_size
    if payload_at < size {
      let length = (size - payload_at).min(EntryChunkBytes.to_int64()).to_int()
      self.host_part = name
      self.host_at = payload_at
      self.host_length = length
      self.local_offset += length.to_int64()
      return
    }
  } else if self.replacements.get(name) is Some(payload) {
    if self.local_offset == 0L {
      self.queue_local_header(replacement_local(self.archive, name, payload))
      return
    }
    let payload_at = self.local_offset - self.local_header_size
    if payload_at < payload.length().to_int64() {
      let length = (payload.length().to_int64() - payload_at)
        .min(EntryChunkBytes.to_int64())
        .to_int()
      let at = payload_at.to_int()
      self.queue(payload[at:at + length].to_owned())
      self.local_offset += length.to_int64()
      return
    }
  } else {
    let entry = self.archive.index[name]
    let size = entry.local_end - entry.local_start
    if self.local_offset < size {
      let length = (size - self.local_offset)
        .min(EntryChunkBytes.to_int64())
        .to_int()
      let bytes = self.archive.source
        .read(entry.local_start + self.local_offset, length)
        .to_owned()
      self.queue(bytes)
      self.local_offset += length.to_int64()
      return
    }
  }
  self.local_index += 1
  self.local_offset = 0L
}

///|
fn StreamWriter::queue_local_header(
  self : StreamWriter,
  header : Bytes,
) -> Unit {
  self.local_header_size = header.length().to_int64()
  self.local_offset = self.local_header_size
  self.queue(header)
}

///|
fn StreamWriter::stream_needs_zip64(self : StreamWriter) -> Bool {
  let max_decoded = self.archive.budget.total_bytes -
    self.fixed_decoded -
    self.streamed_decoded
  let max_output = self.archive.budget.output_bytes -
    self.fixed_output_bytes -
    self.extra_output_bytes -
    self.streamed_payload_bytes -
    98L
  self.archive.budget.entry_bytes >= 0xffffffffL &&
  max_decoded >= 0xffffffffL &&
  max_output >= 0xffffffffL
}

///|
fn StreamWriter::produce_central(
  self : StreamWriter,
) -> Unit raise @failure.Failure {
  if self.central_index >= self.entries.length() {
    self.phase = 3
    return
  }
  let name = self.entries[self.central_index]
  let (streamed, stream_zip64) = match self.streamed_meta.get(name) {
    Some((size, crc, zip64)) => (Some((size, crc)), zip64)
    None => (None, false)
  }
  let record = central_record(
    self.archive,
    name,
    self.replacements.get(name),
    self.offsets[self.central_index],
    external=self.externals.get(name),
    streamed~,
    stream_zip64~,
  )
  self.queue(record)
  self.central_index += 1
}

///|
fn zip64_extra_field(
  decoded : Int64?,
  compressed : Int64?,
  offset : Int64?,
) -> Bytes {
  let payload_len = (if decoded is Some(_) { 8 } else { 0 }) +
    (if compressed is Some(_) { 8 } else { 0 }) +
    (if offset is Some(_) { 8 } else { 0 })
  if payload_len == 0 {
    return b""
  }
  let out = FixedArray::make(4 + payload_len, b'\x00')
  put16(out, 0, 1)
  put16(out, 2, payload_len)
  let mut at = 4
  if decoded is Some(value) {
    put64(out, at, value)
    at += 8
  }
  if compressed is Some(value) {
    put64(out, at, value)
    at += 8
  }
  if offset is Some(value) {
    put64(out, at, value)
  }
  Bytes::from_array(out)
}

///|
fn strip_zip64_extra(extra : BytesView) -> Bytes raise @failure.Failure {
  if extra.is_empty() {
    return b""
  }
  let kept : Array[Byte] = []
  for cursor = 0; cursor < extra.length(); {
    guard extra.length() - cursor >= 4 else {
      @failure.reject("malformed-package", "Truncated ZIP extra field")
    }
    let id = u16(extra, cursor)
    let length = u16(extra, cursor + 2)
    guard length <= extra.length() - cursor - 4 else {
      @failure.reject("malformed-package", "Invalid ZIP extra field length")
    }
    if id != 1 {
      for i in cursor..<(cursor + 4 + length) {
        kept.push(extra[i])
      }
    }
    continue cursor + 4 + length
  }
  Bytes::from_array(kept)
}

///|
fn streamed_local(
  archive : Package,
  name : String,
  zip64~ : Bool = false,
) -> Bytes raise @failure.Failure {
  let encoded = @utf8.encode(name)
  let entry = archive.index.get(name)
  let timestamp = match entry {
    Some(entry) => archive.source.read(entry.central + 12, 4)
    None => b"\x00\x00\x21\x00"[:]
  }
  let extra = if zip64 {
    zip64_extra_field(Some(0L), Some(0L), None)
  } else {
    b""
  }
  let header = FixedArray::make(30 + encoded.length() + extra.length(), b'\x00')
  put32(header, 0, 0x04034b50U)
  put16(header, 4, if zip64 { 45 } else { 20 })
  put16(header, 6, 0x808)
  header.blit_from_bytesview(10, timestamp)
  if zip64 {
    put32(header, 18, 0xffffffffU)
    put32(header, 22, 0xffffffffU)
  }
  put16(header, 26, encoded.length())
  put16(header, 28, extra.length())
  header.blit_from_bytesview(30, encoded)
  if !extra.is_empty() {
    header.blit_from_bytesview(30 + encoded.length(), extra[:])
  }
  Bytes::from_array(header)
}

///|
fn data_descriptor(
  crc : UInt32,
  size : Int64,
  zip64~ : Bool = false,
) -> Bytes raise @failure.Failure {
  guard size >= 0L else {
    @failure.reject("invalid-operation", "Entry size must be nonnegative")
  }
  if !zip64 && size < 0xffffffffL {
    let stored = u32_le(size)
    let record = FixedArray::make(16, b'\x00')
    put32(record, 0, 0x08074b50U)
    put32(record, 4, crc)
    put32(record, 8, stored)
    put32(record, 12, stored)
    return Bytes::from_array(record)
  }
  let record = FixedArray::make(24, b'\x00')
  put32(record, 0, 0x08074b50U)
  put32(record, 4, crc)
  put64(record, 8, size)
  put64(record, 16, size)
  Bytes::from_array(record)
}

///|
fn local_header_with_timestamp(
  name : String,
  size : Int64,
  crc : UInt32,
  timestamp : BytesView,
) -> Bytes raise @failure.Failure {
  guard size >= 0L else {
    @failure.reject("invalid-operation", "Entry size must be nonnegative")
  }
  let encoded = @utf8.encode(name)
  let zip64 = size >= 0xffffffffL
  let extra = if zip64 {
    zip64_extra_field(Some(size), Some(size), None)
  } else {
    b""
  }
  let header = FixedArray::make(30 + encoded.length() + extra.length(), b'\x00')
  put32(header, 0, 0x04034b50U)
  put16(header, 4, if zip64 { 45 } else { 20 })
  put16(header, 6, 0x800)
  header.blit_from_bytesview(10, timestamp)
  put32(header, 14, crc)
  let stored = if zip64 { 0xffffffffU } else { u32_le(size) }
  put32(header, 18, stored)
  put32(header, 22, stored)
  put16(header, 26, encoded.length())
  put16(header, 28, extra.length())
  header.blit_from_bytesview(30, encoded)
  if !extra.is_empty() {
    header.blit_from_bytesview(30 + encoded.length(), extra[:])
  }
  Bytes::from_array(header)
}

///|
fn replacement_local_header(
  archive : Package,
  name : String,
  size : Int64,
  crc : UInt32,
) -> Bytes raise @failure.Failure {
  let timestamp = match archive.index.get(name) {
    Some(entry) => archive.source.read(entry.central + 12, 4)
    None => b"\x00\x00\x21\x00"[:]
  }
  local_header_with_timestamp(name, size, crc, timestamp)
}

///|
fn replacement_local(
  archive : Package,
  name : String,
  payload : Bytes,
) -> Bytes raise @failure.Failure {
  replacement_local_header(
    archive,
    name,
    payload.length().to_int64(),
    @checksum.crc32(payload),
  )
}

///|
fn external_local(
  name : String,
  size : Int64,
  crc : UInt32,
) -> Bytes raise @failure.Failure {
  local_header_with_timestamp(name, size, crc, b"\x00\x00\x21\x00"[:])
}

///|
fn central_record(
  archive : Package,
  name : String,
  payload : Bytes?,
  offset : Int64,
  external~ : (Int64, UInt32)? = None,
  streamed~ : (Int64, UInt32)? = None,
  stream_zip64~ : Bool = false,
) -> Bytes raise @failure.Failure {
  guard offset >= 0L else {
    @failure.reject("invalid-operation", "Entry offset must be nonnegative")
  }
  let encoded = @utf8.encode(name)
  let (
    base,
    name_bytes,
    kept_extra,
    comment,
    orig_version,
    orig_flags,
    orig_compression,
    orig_crc,
    orig_compressed,
    orig_decoded,
  ) = if archive.index.get(name) is Some(entry) {
    let orig = archive.source.read(entry.central, entry.central_size)
    let name_len = u16(orig, 28)
    let extra_len = u16(orig, 30)
    let comment_len = u16(orig, 32)
    let kept = strip_zip64_extra(orig[46 + name_len:46 + name_len + extra_len])
    (
      orig[0:46].to_owned(),
      orig[46:46 + name_len].to_owned(),
      kept,
      orig[46 + name_len + extra_len:46 + name_len + extra_len + comment_len].to_owned(),
      u16(orig, 6),
      u16(orig, 8),
      u16(orig, 10),
      entry.crc,
      entry.compressed,
      entry.decoded,
    )
  } else {
    let created = FixedArray::make(46, b'\x00')
    put32(created, 0, 0x02014b50U)
    put16(created, 4, 20)
    put16(created, 14, 0x21)
    put16(created, 28, encoded.length())
    (Bytes::from_array(created), encoded, b"", b"", 20, 0x800, 0, 0U, 0L, 0L)
  }
  let (base_version, flags, compression, crc, compressed, decoded) = if payload
    is Some(payload) {
    let size = payload.length().to_int64()
    (20, 0x800, 0, @checksum.crc32(payload), size, size)
  } else if external is Some((size, ext_crc)) {
    guard size >= 0L else {
      @failure.reject("invalid-operation", "Entry size must be nonnegative")
    }
    (20, 0x800, 0, ext_crc, size, size)
  } else if streamed is Some((size, stream_crc)) {
    guard size >= 0L else {
      @failure.reject("invalid-operation", "Entry size must be nonnegative")
    }
    let ver = if stream_zip64 || size >= 0xffffffffL { 45 } else { 20 }
    (ver, 0x808, 0, stream_crc, size, size)
  } else {
    (
      orig_version, orig_flags, orig_compression, orig_crc, orig_compressed, orig_decoded,
    )
  }
  let decoded_wide = decoded >= 0xffffffffL
  let compressed_wide = compressed >= 0xffffffffL
  let offset_wide = offset >= 0xffffffffL
  let need_zip64 = decoded_wide || compressed_wide || offset_wide
  let zip64_extra = zip64_extra_field(
    if decoded_wide {
      Some(decoded)
    } else {
      None
    },
    if compressed_wide {
      Some(compressed)
    } else {
      None
    },
    if offset_wide {
      Some(offset)
    } else {
      None
    },
  )
  let extra_len = kept_extra.length() + zip64_extra.length()
  guard extra_len <= 65535 else {
    @failure.reject(
      "malformed-package",
      "Central extra field exceeds 65535 bytes",
      part=name,
    )
  }
  let version_needed = if need_zip64 && base_version < 45 {
    45
  } else {
    base_version
  }
  let out = FixedArray::make(
    46 + name_bytes.length() + extra_len + comment.length(),
    b'\x00',
  )
  out.blit_from_bytesview(0, base[:])
  put16(out, 6, version_needed)
  put16(out, 8, flags)
  put16(out, 10, compression)
  put32(out, 16, crc)
  put32(out, 20, if compressed_wide { 0xffffffffU } else { u32_le(compressed) })
  put32(out, 24, if decoded_wide { 0xffffffffU } else { u32_le(decoded) })
  put16(out, 30, extra_len)
  put32(out, 42, if offset_wide { 0xffffffffU } else { u32_le(offset) })
  let mut at = 46
  out.blit_from_bytesview(at, name_bytes[:])
  at += name_bytes.length()
  if !kept_extra.is_empty() {
    out.blit_from_bytesview(at, kept_extra[:])
    at += kept_extra.length()
  }
  if !zip64_extra.is_empty() {
    out.blit_from_bytesview(at, zip64_extra[:])
    at += zip64_extra.length()
  }
  if !comment.is_empty() {
    out.blit_from_bytesview(at, comment[:])
  }
  Bytes::from_array(out)
}

///|
fn end_record(
  count : Int32,
  central_start : Int64,
  end : Int64,
) -> Bytes raise @failure.Failure {
  let central_size = end - central_start
  guard central_start >= 0L && central_size >= 0L else {
    @failure.reject("invalid-operation", "Central directory range is invalid")
  }
  let zip64 = count > 65534 ||
    central_size >= 0xffffffffL ||
    central_start >= 0xffffffffL
  if !zip64 {
    let record = FixedArray::make(22, b'\x00')
    put32(record, 0, 0x06054b50U)
    put16(record, 8, count)
    put16(record, 10, count)
    put32(record, 12, u32_le(central_size))
    put32(record, 16, u32_le(central_start))
    return Bytes::from_array(record)
  }
  let record = FixedArray::make(56 + 20 + 22, b'\x00')
  put32(record, 0, 0x06064b50U)
  put64(record, 4, 44L)
  put16(record, 12, 45)
  put16(record, 14, 45)
  put64(record, 24, count.to_int64())
  put64(record, 32, count.to_int64())
  put64(record, 40, central_size)
  put64(record, 48, central_start)
  put32(record, 56, 0x07064b50U)
  put64(record, 64, end)
  put32(record, 72, 1U)
  put32(record, 76, 0x06054b50U)
  put16(record, 84, 65535)
  put16(record, 86, 65535)
  put32(record, 88, 0xffffffffU)
  put32(record, 92, 0xffffffffU)
  Bytes::from_array(record)
}

///|
fn u32_le(value : Int64) -> UInt32 {
  let mut out = 0U
  for i in 0..<4 {
    let byte = ((value >> (i * 8)) & 0xffL).to_int()
    out = out | (byte.reinterpret_as_uint() << (i * 8))
  }
  out
}
