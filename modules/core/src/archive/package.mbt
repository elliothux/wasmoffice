///|
pub(all) struct Budget {
  file_bytes : Int64
  entry_bytes : Int64
  total_bytes : Int64
  retained_bytes : Int32
  entries : Int32
  xml_depth : Int32
  output_bytes : Int64
}

///|
pub fn Budget::default() -> Budget {
  {
    file_bytes: 33554432L,
    entry_bytes: 16777216L,
    total_bytes: 134217728L,
    retained_bytes: 33554432,
    entries: 4096,
    xml_depth: 128,
    output_bytes: 67108864L,
  }
}

///|
/// Range-open ceiling for one 256 MiB image or one 2 GiB stored video.
/// The streaming sink addresses offsets as 64-bit values and writes ZIP64
/// when a field does not fit in an unsigned 32-bit ZIP32 slot.
pub fn Budget::range_file() -> Budget {
  {
    ..Budget::default(),
    file_bytes: 8L * 1024 * 1024 * 1024,
    entry_bytes: 2L * 1024 * 1024 * 1024,
    total_bytes: 8L * 1024 * 1024 * 1024,
    output_bytes: 8L * 1024 * 1024 * 1024,
  }
}

///|
struct Entry {
  compression : Int32
  crc : UInt32
  compressed : Int64
  decoded : Int64
  local_start : Int64
  local_end : Int64
  payload : Int64
  central : Int64
  central_size : Int32
}

///|
let next_source_id : Ref[Int64] = Ref(1L)

///|
/// Immutable identity isolating cached row/inflate indices to one archive entry version.
#derive(Eq)
pub(all) struct EntryIdentity {
  source_id : Int64
  part : String
  crc : UInt32
  compressed : Int64
  decoded : Int64
}

///|
pub extend EntryIdentity with Eq::{equal, not_equal}

///|
pub struct Package {
  mut source : Source
  source_id : Int64
  index : Map[String, Entry]
  cache : Map[String, Bytes]
  max_decoded : Map[String, Int64]
  verified_entries : Set[String]
  budget : Budget
  rewrite_size : Int64
  decoded_size : Int64
  mut inflated : Int32
  mut closed : Bool
}

///|
pub fn Package::open(
  source : Bytes,
  budget : Budget,
) -> Package raise @failure.Failure {
  let source = Source::memory(source)
  validate_budget(source.size, budget)
  guard source.size <= budget.retained_bytes.to_int64() else {
    @failure.reject("limit-exceeded", "Retained source budget exceeded")
  }
  Reader::begin(source, budget).finish()
}

///|
/// Opens a ZIP backed by a stable, random-access source. The reader receives
/// zero-based byte offsets and must return exactly the requested length.
/// The caller must keep the source available and unchanged until close.
pub fn Package::open_reader(
  size : Int64,
  read_at : (Int64, Int32) -> BytesView raise @failure.Failure,
  budget : Budget,
) -> Package raise @failure.Failure {
  Reader::open(size, read_at, budget).finish()
}

///|
fn validate_budget(
  size : Int64,
  budget : Budget,
) -> Unit raise @failure.Failure {
  guard budget.file_bytes >= 0L &&
    budget.entry_bytes >= 0L &&
    budget.total_bytes >= 0L &&
    budget.output_bytes >= 0L &&
    budget.retained_bytes >= 0 &&
    budget.entries >= 0 &&
    budget.xml_depth >= 0 else {
    @failure.reject("invalid-budget", "Budgets must be nonnegative")
  }
  guard size >= 0L else {
    @failure.reject("invalid-source", "Source size must be nonnegative")
  }
  guard size <= budget.file_bytes else {
    @failure.reject("limit-exceeded", "Package source budget exceeded")
  }
}

///|
struct Reader {
  source : Source
  budget : Budget
  central_start : Int64
  central : BytesView
  count : Int32
  index : Map[String, Entry]
  ranges : Array[(Int64, Int64)]
  mut cursor : Int32
  mut finished : Bool
}

///|
/// Reads the ZIP directory. The caller can resume local record checks with
/// `finish` if the byte source needs time to fetch a range.
pub fn Reader::open(
  size : Int64,
  read_at : (Int64, Int32) -> BytesView raise @failure.Failure,
  budget : Budget,
) -> Reader raise @failure.Failure {
  validate_budget(size, budget)
  Reader::begin({ size, read_at, }, budget)
}

///|
fn Reader::begin(
  source : Source,
  budget : Budget,
) -> Reader raise @failure.Failure {
  if source.size >= 512 &&
    source.read(0, 8) == b"\xd0\xcf\x11\xe0\xa1\xb1\x1a\xe1" {
    @failure.reject(
      "unsupported-package",
      "OLE compound files are unsupported. This container is used by legacy Office files and encrypted OOXML packages.",
      offset=0,
    )
  }
  let (end, end_record) = source.end_record()
  let directory = source.zip_directory(end, end_record)
  guard directory.count <= budget.entries.to_int64() else {
    @failure.reject("limit-exceeded", "Entry count budget exceeded")
  }
  guard directory.central_start >= 0L &&
    directory.central_size >= 0L &&
    directory.central_start <= end &&
    (
      directory.central_size == end - directory.central_start ||
      directory.central_start + directory.central_size < end
    ) else {
    @failure.reject("malformed-package", "Invalid central directory range")
  }
  guard directory.central_size <= budget.retained_bytes.to_int64() &&
    directory.central_size <= 2147483647L else {
    @failure.reject("limit-exceeded", "Central directory budget exceeded")
  }
  let central = source.read(
    directory.central_start,
    directory.central_size.to_int(),
  )
  {
    source,
    budget,
    central_start: directory.central_start,
    central,
    count: directory.count.to_int(),
    index: Map([]),
    ranges: [],
    cursor: 0,
    finished: false,
  }
}

///|
/// Validates local records and returns a package exactly once. A read failure
/// leaves completed records in place so a host can supply a missing range.
pub fn Reader::finish(self : Reader) -> Package raise @failure.Failure {
  guard !self.finished else {
    @failure.reject("invalid-operation", "ZIP reader already finished")
  }
  let { source, budget, central_start, central, count, index, ranges, .. } = self
  let central_size = central.length()
  while index.length() < count {
    let cursor = self.cursor
    let record_start = central_start + cursor.to_int64()
    guard central_size - cursor >= 46 && u32(central, cursor) == 0x02014b50U else {
      @failure.reject(
        "malformed-package",
        "Invalid central record",
        offset=fit_offset(record_start),
      )
    }
    let flags = u16(central, cursor + 8)
    let compression = u16(central, cursor + 10)
    guard (flags & 0xf7f1) == 0 &&
      (compression == 0 || compression == 8) &&
      u16(central, cursor + 34) == 0 else {
      @failure.reject(
        "unsupported-package",
        "Encrypted ZIP, compression or flags unsupported",
        offset=fit_offset(record_start),
      )
    }
    let crc = u32(central, cursor + 16)
    let extra_at = cursor + 46 + u16(central, cursor + 28)
    let central_extra = zip64_extra(
      central,
      extra_at,
      u16(central, cursor + 30),
      base=central_start,
    )
    let sizes = zip64_values(
      u32(central, cursor + 20),
      u32(central, cursor + 24),
      u32(central, cursor + 42),
      central_extra,
      record_start,
    )
    let compressed = sizes.compressed
    let decoded = sizes.decoded
    guard compression != 0 || compressed == decoded else {
      @failure.reject(
        "malformed-package",
        "Stored entry sizes differ",
        offset=fit_offset(record_start),
      )
    }
    let name_size = u16(central, cursor + 28)
    let extra_size = u16(central, cursor + 30)
    let record_size = 46 + name_size + extra_size + u16(central, cursor + 32)
    guard record_size <= central_size - cursor else {
      @failure.reject(
        "malformed-package",
        "Central record exceeds directory",
        offset=fit_offset(record_start),
      )
    }
    let encoded_name = span(central, cursor + 46, name_size)
    let name = @utf8.decode(encoded_name) catch {
      _ =>
        @failure.reject(
          "malformed-package",
          "Invalid UTF-8 entry name",
          offset=fit_offset(record_start),
        )
    }
    guard !name.is_empty() && !index.contains(name) else {
      @failure.reject(
        "malformed-package",
        "Empty or duplicate entry name",
        part=name,
      )
    }
    let local_start = sizes.offset
    guard local_start >= 0L &&
      local_start <= central_start - 30L - name_size.to_int64() else {
      @failure.reject(
        "malformed-package",
        "Local header overlaps directory",
        part=name,
        offset=fit_offset(local_start),
      )
    }
    let header = source.read(local_start, 30 + name_size)
    guard u32(header, 0) == 0x04034b50U &&
      u16(header, 6) == flags &&
      u16(header, 8) == compression else {
      @failure.reject(
        "malformed-package",
        "Local/central metadata mismatch",
        part=name,
        offset=fit_offset(local_start),
      )
    }
    let local_name_size = u16(header, 26)
    guard local_name_size == name_size && header[30:] == encoded_name else {
      @failure.reject(
        "malformed-package",
        "Local/central name mismatch",
        part=name,
        offset=fit_offset(local_start),
      )
    }
    let local_extra = u16(header, 28)
    let extra_start = local_start + 30L + name_size.to_int64()
    guard local_extra.to_int64() <= central_start - extra_start &&
      compressed <= central_start - extra_start - local_extra.to_int64() else {
      @failure.reject(
        "malformed-package",
        "Entry overlaps directory",
        part=name,
      )
    }
    let local_extra_bytes = if local_extra == 0 {
      None
    } else {
      zip64_extra(
        source.read(extra_start, local_extra),
        0,
        local_extra,
        base=extra_start,
      )
    }
    let payload = extra_start + local_extra.to_int64()
    let mut local_end = payload + compressed
    if (flags & 8) == 0 {
      let local_sizes = zip64_values(
        u32(header, 18),
        u32(header, 22),
        0U,
        local_extra_bytes,
        extra_start,
      )
      guard u32(header, 14) == crc &&
        local_sizes.compressed == compressed &&
        local_sizes.decoded == decoded else {
        @failure.reject(
          "malformed-package",
          "Local/central sizes or CRC differ",
          part=name,
        )
      }
    } else {
      let local_zip64 = local_extra_bytes is Some(_)
      let wide_required = local_zip64 &&
        (u32(header, 18) == 0xffffffffU || u32(header, 22) == 0xffffffffU)
      // Streaming ZIP64 writers can declare version 4.5 and emit a 64-bit
      // descriptor for small entries without reserving a local ZIP64 extra.
      let wide = local_zip64 || u16(header, 4) >= 45
      guard compressed <= 0xffffffffL &&
        decoded <= 0xffffffffL &&
        (u32(header, 14) == 0U || u32(header, 14) == crc) &&
        stream_size(header, 18, compressed, local_zip64, local_start) &&
        stream_size(header, 22, decoded, local_zip64, local_start) else {
        @failure.reject(
          "malformed-package",
          "Conflicting descriptor metadata",
          part=name,
        )
      }
      guard local_end <= central_start - 12L else {
        @failure.reject(
          "malformed-package",
          "Truncated data descriptor",
          part=name,
        )
      }
      let descriptor_length = (central_start - local_end).min(
        if wide {
          24L
        } else {
          16L
        },
      )
      let descriptor = source.read(local_end, descriptor_length.to_int())
      guard descriptor_size(
          descriptor,
          crc,
          compressed.to_uint(),
          decoded.to_uint(),
          wide,
          wide_required,
        )
        is Some(size) else {
        @failure.reject(
          "malformed-package",
          "Invalid data descriptor",
          part=name,
        )
      }
      local_end += size.to_int64()
    }
    ranges.push((local_start, local_end))
    index[name] = {
      compression,
      crc,
      compressed,
      decoded,
      local_start,
      local_end,
      payload,
      central: record_start,
      central_size: record_size,
    }
    self.cursor += record_size
  }
  guard self.cursor == central_size else {
    @failure.reject("malformed-package", "Directory size/count mismatch")
  }
  ranges.sort_by((a, b) => a.0.compare(b.0))
  for i in 1..<ranges.length() {
    guard ranges[i].0 >= ranges[i - 1].1 else {
      @failure.reject("malformed-package", "Overlapping ZIP entries")
    }
  }
  self.finished = true
  let mut rewrite_size = 22L
  let mut decoded_size = 0L
  for _, entry in index {
    rewrite_size += entry.local_end -
      entry.local_start +
      entry.central_size.to_int64()
    decoded_size += entry.decoded
  }
  let source_id = next_source_id.val
  next_source_id.val += 1L
  {
    source,
    source_id,
    index,
    cache: Map([]),
    max_decoded: Map([]),
    verified_entries: Set([]),
    budget,
    rewrite_size,
    decoded_size,
    inflated: 0,
    closed: false,
  }
}

///|
fn stream_size(
  header : BytesView,
  offset : Int32,
  expected : Int64,
  local_zip64 : Bool,
  _base : Int64,
) -> Bool raise @failure.Failure {
  let value = u32(header, offset)
  value == 0U ||
  (local_zip64 && value == 0xffffffffU) ||
  (value != 0xffffffffU && value.to_int64() == expected)
}

///|
fn descriptor_size(
  bytes : BytesView,
  crc : UInt32,
  compressed : UInt32,
  decoded : UInt32,
  wide : Bool,
  wide_required : Bool,
) -> Int32? raise @failure.Failure {
  for start in [0, 4] {
    if bytes.length() < start + 12 ||
      (start == 4 && u32(bytes, 0) != 0x08074b50U) ||
      u32(bytes, start) != crc ||
      u32(bytes, start + 4) != compressed {
      continue
    }
    if wide &&
      bytes.length() >= start + 20 &&
      u32(bytes, start + 8) == 0U &&
      u32(bytes, start + 12) == decoded &&
      u32(bytes, start + 16) == 0U {
      return Some(start + 20)
    }
    if !wide_required && u32(bytes, start + 8) == decoded {
      return Some(start + 12)
    }
  }
  None
}

///|
fn Package::check(self : Package) -> Unit raise @failure.Failure {
  guard !self.closed else {
    @failure.reject("closed-session", "Package is closed")
  }
}

///|
pub fn Package::names(self : Package) -> Array[String] raise @failure.Failure {
  self.check()
  self.index.keys().collect()
}

///|
pub fn Package::read(
  self : Package,
  name : String,
) -> Bytes raise @failure.Failure {
  self.check()
  if self.cache.get(name) is Some(bytes) {
    return bytes
  }
  guard self.index.get(name) is Some(entry) else {
    @failure.reject("missing-part", "Entry does not exist", part=name)
  }
  let ceiling = self.budget.entry_bytes.min(
    self.budget.total_bytes - self.inflated.to_int64(),
  )
  let decoded = self.source.read_checked(entry, ceiling, name)
  self.inflated += decoded.length()
  measure_reader_payload(cache=self.inflated)
  self.cache[name] = decoded
  decoded
}

///|
/// File offset and length of one stored entry. The bytes are not copied.
pub fn Package::entry_size(
  self : Package,
  name : String,
) -> Int64 raise @failure.Failure {
  self.check()
  guard self.index.get(name) is Some(entry) else {
    @failure.reject("missing-part", "Entry does not exist", part=name)
  }
  entry.decoded
}

///|
pub fn Package::entry_is_stored(
  self : Package,
  name : String,
) -> Bool raise @failure.Failure {
  self.check()
  guard self.index.get(name) is Some(entry) else {
    @failure.reject("missing-part", "Entry does not exist", part=name)
  }
  entry.compression == 0 && entry.compressed == entry.decoded
}

///|
pub fn Package::entry_identity(
  self : Package,
  name : String,
) -> EntryIdentity raise @failure.Failure {
  self.check()
  guard self.index.get(name) is Some(entry) else {
    @failure.reject("missing-part", "Entry does not exist", part=name)
  }
  {
    source_id: self.source_id,
    part: name,
    crc: entry.crc,
    compressed: entry.compressed,
    decoded: entry.decoded,
  }
}

///|
pub fn Package::stored_span(
  self : Package,
  name : String,
) -> (Int64, Int64) raise @failure.Failure {
  self.check()
  guard self.index.get(name) is Some(entry) else {
    @failure.reject("missing-part", "Entry does not exist", part=name)
  }
  guard entry.compression == 0 && entry.compressed == entry.decoded else {
    @failure.reject(
      "unsupported-package",
      "Only a stored entry can be served by range",
      part=name,
    )
  }
  guard entry.decoded <= self.budget.entry_bytes else {
    @failure.reject("limit-exceeded", "Entry decode budget exceeded", part=name)
  }
  (entry.payload, entry.decoded)
}

///|
/// Returns the decoded length and a reader valid until this package closes.
/// Uncached stored ranges bypass decoding and CRC checks. Deflated ranges use `read`.
pub fn Package::part_probe(
  self : Package,
  name : String,
) -> (Int64, (Int64, Int32) -> BytesView raise @failure.Failure) raise @failure.Failure {
  self.check()
  guard self.index.get(name) is Some(entry) else {
    @failure.reject("missing-part", "Entry does not exist", part=name)
  }
  let size = entry.decoded
  guard size <= self.budget.entry_bytes else {
    @failure.reject("limit-exceeded", "Entry decode budget exceeded", part=name)
  }
  let read_at = (offset, length) => {
    self.check()
    guard offset >= 0L &&
      length >= 0 &&
      offset <= size &&
      length.to_int64() <= size - offset else {
      @failure.reject(
        "malformed-package",
        "Truncated byte range",
        part=name,
        offset=fit_offset(offset),
      )
    }
    if self.cache.get(name) is Some(bytes) {
      guard offset <= 2147483647L else {
        @failure.reject("malformed-package", "Truncated byte range", part=name)
      }
      return bytes[offset.to_int():offset.to_int() + length]
    }
    if entry.compression == 0 {
      // The index has bounded the entire stored payload within the source.
      return self.source.read(entry.payload + offset, length)
    }
    let bytes = self.read(name)
    guard offset <= 2147483647L else {
      @failure.reject("malformed-package", "Truncated byte range", part=name)
    }
    bytes[offset.to_int():offset.to_int() + length]
  }
  (size, read_at)
}

///|
fn Source::read_checked(
  self : Source,
  entry : Entry,
  ceiling : Int64,
  name : String,
) -> Bytes raise @failure.Failure {
  guard entry.decoded <= ceiling else {
    @failure.reject(
      "limit-exceeded",
      "Entry or cumulative decode budget exceeded",
      part=name,
    )
  }
  let decoded = self.decode_entry(entry, ceiling, name)
  guard @checksum.crc32(decoded) == entry.crc else {
    @failure.reject(
      "malformed-package",
      "Entry size or CRC mismatch",
      part=name,
    )
  }
  decoded
}

///|
pub fn Package::decoded_bytes(self : Package) -> Int32 raise @failure.Failure {
  self.check()
  self.inflated
}

///|
/// Drops one decoded entry so a later range read can reuse the decode budget.
pub fn Package::release_cached(
  self : Package,
  name : String,
) -> Int32 raise @failure.Failure {
  self.check()
  match self.cache.get(name) {
    Some(bytes) => {
      let size = bytes.length()
      self.cache.remove(name)
      self.inflated -= size
      size
    }
    None => 0
  }
}

///|
pub fn Package::close(self : Package) -> Unit {
  self.closed = true
  self.source = Source::memory(b"")
  self.index.clear()
  self.cache.clear()
  self.max_decoded.clear()
  self.verified_entries.clear()
  self.inflated = 0
}
