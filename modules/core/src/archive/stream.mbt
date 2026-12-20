///|
/// Host output boundary. The end records can use ZIP64, while rewritten entry
/// records must keep sizes and offsets below the reserved ZIP32 sentinel.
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
  self.cancelled = true
  self.validated = false
  self.pending = None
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
pub fn StreamWriter::take_host(self : StreamWriter) -> HostSpan? {
  if self.host_length == 0 {
    return None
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
pub struct StreamWriter {
  priv archive : Package
  priv preserve_source : Bool
  priv originals : Array[String]
  priv entries : Array[String]
  priv replacements : Map[String, Bytes]
  priv mut verified : Int64
  priv mut verify_index : Int32
  priv mut verifier : EntryVerifier?
  priv mut cursor : Int64
  priv offsets : Array[Int64]
  priv mut local_index : Int32
  priv mut local_offset : Int64
  priv mut central_start : Int64
  priv mut central_index : Int32
  priv mut phase : Int32
  priv mut pending : Bytes?
  priv mut pending_at : Int32
  priv mut validated : Bool
  priv mut cancelled : Bool
  priv mut source_at : Int64
  priv externals : Map[String, (Int64, UInt32)]
  priv mut host_part : String
  priv mut host_at : Int64
  priv mut host_length : Int32
}

///|
pub fn Package::start_stream(
  self : Package,
  replacements : Map[String, Bytes],
  removed~ : Array[String] = [],
  external~ : Map[String, (Int64, UInt32)] = Map([]),
) -> StreamWriter raise @failure.Failure {
  self.check()
  let preserve_source = replacements.is_empty() &&
    removed.is_empty() &&
    external.is_empty()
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
  let entries = entries.filter(name => !removed.contains(name))
  {
    archive: self,
    preserve_source,
    originals: self.names().filter(name => !self.cache.contains(name)),
    entries,
    replacements: replacements.copy(),
    verified: self.inflated.to_int64(),
    verify_index: 0,
    verifier: None,
    cursor: 0L,
    offsets: Array::make(entries.length(), 0L),
    local_index: 0,
    local_offset: 0L,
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
  }
  if self.externals.get(name) is Some((size, crc)) {
    let header = external_local(name, size, crc)
    if self.local_offset < header.length().to_int64() {
      let length = (header.length().to_int64() - self.local_offset)
        .min(EntryChunkBytes.to_int64())
        .to_int()
      let at = self.local_offset.to_int()
      self.queue(header[at:at + length].to_owned())
      self.local_offset += length.to_int64()
      return
    }
    let payload_at = self.local_offset - header.length().to_int64()
    if payload_at < size {
      let length = (size - payload_at).min(EntryChunkBytes.to_int64()).to_int()
      self.host_part = name
      self.host_at = payload_at
      self.host_length = length
      self.local_offset += length.to_int64()
      return
    }
  } else if self.replacements.get(name) is Some(payload) {
    let header = replacement_local(self.archive, name, payload)
    if self.local_offset < header.length().to_int64() {
      let length = (header.length().to_int64() - self.local_offset)
        .min(EntryChunkBytes.to_int64())
        .to_int()
      let at = self.local_offset.to_int()
      self.queue(header[at:at + length].to_owned())
      self.local_offset += length.to_int64()
      return
    }
    let payload_at = self.local_offset - header.length().to_int64()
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
fn StreamWriter::produce_central(
  self : StreamWriter,
) -> Unit raise @failure.Failure {
  if self.central_index >= self.entries.length() {
    self.phase = 3
    return
  }
  let name = self.entries[self.central_index]
  let record = central_record(
    self.archive,
    name,
    self.replacements.get(name),
    self.offsets[self.central_index],
    external=self.externals.get(name),
  )
  self.queue(record)
  self.central_index += 1
}

///|
fn replacement_local(
  archive : Package,
  name : String,
  payload : Bytes,
) -> Bytes raise @failure.Failure {
  let encoded = @utf8.encode(name)
  let entry = archive.index.get(name)
  let timestamp = match entry {
    Some(entry) => archive.source.read(entry.central + 12, 4)
    None => b"\x00\x00\x21\x00"[:]
  }
  let header = FixedArray::make(30 + encoded.length(), b'\x00')
  put32(header, 0, 0x04034b50U)
  put16(header, 4, 20)
  put16(header, 6, 0x800)
  header.blit_from_bytesview(10, timestamp)
  put32(header, 14, @checksum.crc32(payload))
  let size = zip32(payload.length().to_int64())
  put32(header, 18, size)
  put32(header, 22, size)
  put16(header, 26, encoded.length())
  header.blit_from_bytesview(30, encoded)
  Bytes::from_array(header)
}

///|
fn external_local(
  name : String,
  size : Int64,
  crc : UInt32,
) -> Bytes raise @failure.Failure {
  let encoded = @utf8.encode(name)
  let header = FixedArray::make(30 + encoded.length(), b'\x00')
  put32(header, 0, 0x04034b50U)
  put16(header, 4, 20)
  put16(header, 6, 0x800)
  put16(header, 12, 0x21)
  put32(header, 14, crc)
  let stored = zip32(size)
  put32(header, 18, stored)
  put32(header, 22, stored)
  put16(header, 26, encoded.length())
  header.blit_from_bytesview(30, encoded)
  Bytes::from_array(header)
}

///|
fn central_record(
  archive : Package,
  name : String,
  payload : Bytes?,
  offset : Int64,
  external~ : (Int64, UInt32)? = None,
) -> Bytes raise @failure.Failure {
  let record = if archive.index.get(name) is Some(entry) {
    let copied = FixedArray::make(entry.central_size, b'\x00')
    copied.blit_from_bytesview(
      0,
      archive.source.read(entry.central, entry.central_size),
    )
    copied
  } else {
    let encoded = @utf8.encode(name)
    let created = FixedArray::make(46 + encoded.length(), b'\x00')
    put32(created, 0, 0x02014b50U)
    put16(created, 4, 20)
    put16(created, 14, 0x21)
    put16(created, 28, encoded.length())
    created.blit_from_bytesview(46, encoded)
    created
  }
  put32(record, 42, zip32(offset))
  if payload is Some(payload) {
    let size = zip32(payload.length().to_int64())
    put16(record, 6, 20)
    put16(record, 8, 0x800)
    put16(record, 10, 0)
    put32(record, 16, @checksum.crc32(payload))
    put32(record, 20, size)
    put32(record, 24, size)
  } else if external is Some((size, crc)) {
    let stored = zip32(size)
    put16(record, 6, 20)
    put16(record, 8, 0x800)
    put16(record, 10, 0)
    put32(record, 16, crc)
    put32(record, 20, stored)
    put32(record, 24, stored)
  }
  Bytes::from_array(record)
}

///|
fn end_record(
  count : Int32,
  central_start : Int64,
  end : Int64,
) -> Bytes raise @failure.Failure {
  let central_size = end - central_start
  let zip64 = count > 65534 ||
    central_size >= 0xffffffffL ||
    central_start >= 0xffffffffL
  if !zip64 {
    let record = FixedArray::make(22, b'\x00')
    put32(record, 0, 0x06054b50U)
    put16(record, 8, count)
    put16(record, 10, count)
    put32(record, 12, zip32(central_size))
    put32(record, 16, zip32(central_start))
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
fn zip32(value : Int64) -> UInt32 raise @failure.Failure {
  guard value >= 0L && value < 0xffffffffL else {
    @failure.reject("unsupported-package", "ZIP64 is unsupported")
  }
  let mut out = 0U
  for i in 0..<4 {
    let byte = ((value >> (i * 8)) & 0xffL).to_int()
    out = out | (byte.reinterpret_as_uint() << (i * 8))
  }
  out
}

///|
/// Sequential inflate of one entry. The caller keeps only the slices it still needs.
pub struct EntryStream {
  priv archive : Package
  priv name : String
  priv mut offset : Int64
  priv inflater : EntryInflater?
  priv crc : @checksum.Crc32
  priv mut done : Bool
}

///|
pub fn Package::open_entry_stream(
  self : Package,
  name : String,
) -> EntryStream raise @failure.Failure {
  self.check()
  guard self.index.get(name) is Some(entry) else {
    @failure.reject("missing-part", "Entry does not exist", part=name)
  }
  guard entry.decoded <= self.budget.entry_bytes else {
    @failure.reject("limit-exceeded", "Entry decode budget exceeded", part=name)
  }
  {
    archive: self,
    name,
    offset: 0L,
    inflater: if entry.compression == 0 {
      None
    } else if entry.decoded <= 268435456L {
      Some(EntryInflater::new(entry.decoded.to_int()))
    } else {
      @failure.reject(
        "limit-exceeded",
        "Deflated entry exceeds the in-memory inflate budget",
        part=name,
      )
    },
    crc: @checksum.Crc32(),
    done: false,
  }
}

///|
/// Returns inflated bytes from the next compressed chunk, and whether the entry ended.
pub fn EntryStream::pull(
  self : EntryStream,
) -> (Bytes, Bool) raise @failure.Failure {
  guard !self.done else { return (b"", true) }
  self.archive.check()
  let entry = self.archive.index[self.name]
  let ceiling = entry.decoded.min(268435456L).to_int()
  if self.offset >= entry.compressed {
    self.finish_crc(entry)
    return (b"", true)
  }
  let length = (entry.compressed - self.offset)
    .min(EntryChunkBytes.to_int64())
    .to_int()
  let input = self.archive.source.read(entry.payload + self.offset, length)
  let final_chunk = self.offset + length.to_int64() == entry.compressed
  let parts : Array[Bytes] = []
  let finished = match self.inflater {
    Some(inflater) =>
      inflater.consume(input, final_chunk, entry, ceiling, self.name, (
        scratch,
        _,
        produced,
      ) => {
        if produced > 0 {
          let copy = FixedArray::make(produced, b'\x00')
          scratch.blit_to(copy, len=produced)
          let owned = Bytes::from_array(copy)
          self.crc.update(owned)
          parts.push(owned)
        }
      })
    None => {
      let owned = input.to_owned()
      self.crc.update(owned)
      parts.push(owned)
      final_chunk
    }
  }
  self.offset += length.to_int64()
  if finished {
    self.finish_crc(entry)
  }
  (join_bytes(parts), self.done)
}

///|
fn EntryStream::finish_crc(
  self : EntryStream,
  entry : Entry,
) -> Unit raise @failure.Failure {
  guard !self.done else { return }
  guard self.crc.finish() == entry.crc else {
    @failure.reject(
      "malformed-package",
      "Entry size or CRC mismatch",
      part=self.name,
    )
  }
  self.done = true
}

///|
fn join_bytes(parts : Array[Bytes]) -> Bytes {
  let total = parts.fold(init=0, (size, part) => size + part.length())
  if total == 0 {
    return b""
  }
  let out = FixedArray::make(total, b'\x00')
  let mut at = 0
  for part in parts {
    out.blit_from_bytesview(at, part)
    at += part.length()
  }
  Bytes::from_array(out)
}
