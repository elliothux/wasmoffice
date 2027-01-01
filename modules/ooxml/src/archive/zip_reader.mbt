///|
const SIG_LOCAL_HEADER : UInt32 = 0x04034b50U

///|
const SIG_CENTRAL_HEADER : UInt32 = 0x02014b50U

///|
const SIG_EOCD : UInt32 = 0x06054b50U

///|
const SIG_ZIP64_EOCD : UInt32 = 0x06064b50U

///|
const SIG_ZIP64_LOCATOR : UInt32 = 0x07064b50U

///|
const SIG_DATA_DESCRIPTOR : UInt32 = 0x08074b50U

///|
const ZIP64_EXTRA_ID : Int32 = 0x0001

///|
const FLAG_ENCRYPTED : Int32 = 0x0001

///|
const FLAG_DATA_DESCRIPTOR : Int32 = 0x0008

///|
const FLAG_UTF8 : Int32 = 0x0800

///|
const FLAG_ALLOWED_MASK : Int32 = 0x080e

///|
const MAX_ZIP_COMMENT : Int32 = 65535

///|
const EOCD_PROBE_BYTES : Int32 = 4096

///|
const FLAG_COMPRESSION_HINT_MASK : Int32 = 0x0006

///|
const ZIP_IO_CHUNK : Int32 = 256 * 1024

///|
/// Compression method used by a ZIP entry.
#derive(Debug, Eq)
pub(all) enum Compression {
  Store
  Deflate
}

///|
/// Immutable central-directory metadata for one ZIP entry.
#derive(Debug, Eq)
pub struct ZipEntryInfo {
  name : String
  compression : Compression
  crc32 : UInt32
  compressed_size : Int32
  uncompressed_size : Int32
  local_header_offset : Int32
  is_zip64 : Bool
  is_directory : Bool
}

///|
priv struct ZipEntryRecord {
  info : ZipEntryInfo
  flags : Int32
  raw_name_bytes : Bytes
  central_extra_offset : Int32
  central_extra_len : Int32
  central_record : Bytes
}

///|
/// Lazy ZIP32/ZIP64 reader that parses only EOCD and central directory on open.
struct ZipArchive {
  source : ByteSource
  budget : @base.Budget
  entries_in_order : Array[ZipEntryRecord]
  sorted_by_offset : Array[Int32]
  by_name : Map[String, Int32]
  by_normalized : Map[String, Int32]
  decoded_sizes : Map[String, Int32]
  mut cumulative_decoded : Int32
  central_dir_offset : Int32
  comment : Bytes
  is_zip64_archive : Bool
}

///|
fn default_budget() -> @base.Budget raise @base.CoreError {
  @base.Budget::new(
    max_ops=65535,
    max_nodes=1000000,
    max_bytes=134217728,
    max_resources=65535,
  )
}

///|
fn validate_entry_name(
  name : String,
  allow_directory~ : Bool = false,
) -> Unit raise @base.CoreError {
  guard !name.is_empty() else {
    raise @base.InvalidTarget(reason="ZIP entry name must not be empty")
  }
  guard !name.has_prefix("/") else {
    raise @base.InvalidTarget(reason="invalid ZIP entry path: \{name}")
  }
  guard !name.contains("\u0000") && !name.contains("\\") else {
    raise @base.InvalidTarget(
      reason="forbidden character in ZIP entry: \{name}",
    )
  }
  let body = if name.has_suffix("/") {
    guard allow_directory && name.length() > 1 else {
      raise @base.InvalidTarget(reason="invalid ZIP directory path: \{name}")
    }
    name[:name.length() - 1]
  } else {
    name[:]
  }
  for segment in body.split("/") {
    if segment.is_empty() || segment == "." || segment == ".." {
      raise @base.InvalidTarget(reason="path traversal in ZIP entry: \{name}")
    }
  }
}

///|
fn find_zip64_extra(
  data : BytesView,
  offset : Int32,
  length : Int32,
) -> BytesView? raise @base.CoreError {
  ignore(check_span(data, offset, length))
  let end = offset + length
  let mut found : BytesView? = None
  for cursor = offset; cursor < end; {
    guard end - cursor >= 4 else {
      raise @base.InvalidTarget(reason="truncated ZIP extra field")
    }
    let id = read_u16_le(data, cursor)
    let field_len = read_u16_le(data, cursor + 2)
    guard field_len <= end - cursor - 4 else {
      raise @base.InvalidTarget(reason="invalid ZIP extra field length")
    }
    if id == ZIP64_EXTRA_ID {
      guard found is None else {
        raise @base.InvalidTarget(reason="duplicate ZIP64 extra field")
      }
      found = Some(data[cursor + 4:cursor + 4 + field_len])
    }
    continue cursor + 4 + field_len
  }
  found
}

///|
priv struct Zip64Sizes {
  compressed : Int32
  uncompressed : Int32
  local_offset : Int32
  is_zip64 : Bool
}

///|
fn resolve_zip64_sizes(
  compressed32 : UInt32,
  uncompressed32 : UInt32,
  offset32 : UInt32,
  extra : BytesView?,
  require_offset : Bool,
) -> Zip64Sizes raise @base.CoreError {
  let need_compressed = compressed32 == 0xffffffffU
  let need_uncompressed = uncompressed32 == 0xffffffffU
  let need_offset = require_offset && offset32 == 0xffffffffU
  let mut compressed = compressed32.to_uint64()
  let mut uncompressed = uncompressed32.to_uint64()
  let mut local_offset = offset32.to_uint64()
  let mut is_zip64 = false
  if need_compressed || need_uncompressed || need_offset {
    guard extra is Some(field) else {
      raise @base.InvalidTarget(reason="missing required ZIP64 extra field")
    }
    let mut at = 0
    if need_uncompressed {
      guard at + 8 <= field.length() else {
        raise @base.InvalidTarget(reason="truncated ZIP64 uncompressed size")
      }
      uncompressed = read_u64_le(field, at)
      at += 8
    }
    if need_compressed {
      guard at + 8 <= field.length() else {
        raise @base.InvalidTarget(reason="truncated ZIP64 compressed size")
      }
      compressed = read_u64_le(field, at)
      at += 8
    }
    if need_offset {
      guard at + 8 <= field.length() else {
        raise @base.InvalidTarget(reason="truncated ZIP64 local header offset")
      }
      local_offset = read_u64_le(field, at)
      at += 8
    }
    is_zip64 = true
  } else if extra is Some(field) && !field.is_empty() {
    guard field.length() == 16 else {
      raise @base.InvalidTarget(reason="invalid local ZIP64 extra field size")
    }
    let uncomp64 = read_u64_le(field, 0)
    let comp64 = read_u64_le(field, 8)
    let both_zero = uncomp64 == 0UL && comp64 == 0UL
    guard both_zero || (uncomp64 == uncompressed && comp64 == compressed) else {
      raise @base.InvalidTarget(
        reason="local ZIP64 sizes conflict with ZIP32 fields",
      )
    }
    is_zip64 = true
  }
  Zip64Sizes::{
    compressed: u64_to_nonneg_int(compressed, "compressed_size"),
    uncompressed: u64_to_nonneg_int(uncompressed, "uncompressed_size"),
    local_offset: u64_to_nonneg_int(local_offset, "local_header_offset"),
    is_zip64,
  }
}

///|
priv struct EndDirectory {
  entry_count : Int32
  central_start : Int32
  central_size : Int32
  is_zip64 : Bool
}

///|
fn scan_tail_for_eocd(
  source : ByteSource,
  window_bytes : Int32,
  cancel : @base.CancellationToken,
) -> (Int32, Bytes, Bytes)? raise @base.CoreError {
  let size = source.length()
  let scan_start = (size - window_bytes).max(0)
  let tail_len = size - scan_start
  let tail = source.read(scan_start, tail_len)
  let last_rel = tail_len - 22
  for cursor = last_rel; cursor >= 0; cursor = cursor - 1 {
    if (cursor & 4095) == 0 {
      cancel.check()
    }
    if read_u32_le(tail, cursor) == SIG_EOCD {
      let comment_len = read_u16_le(tail, cursor + 20)
      if comment_len == tail_len - cursor - 22 {
        let eocd = tail[cursor:cursor + 22].to_owned()
        let comment = if comment_len == 0 {
          b""
        } else {
          tail[cursor + 22:cursor + 22 + comment_len].to_owned()
        }
        return Some((scan_start + cursor, eocd, comment))
      }
    }
  }
  None
}

///|
fn find_eocd(
  source : ByteSource,
  cancel : @base.CancellationToken,
) -> (Int32, Bytes, Bytes) raise @base.CoreError {
  cancel.check()
  let size = source.length()
  guard size >= 22 else {
    raise @base.InvalidTarget(reason="truncated archive: smaller than EOCD")
  }
  let last = size - 22
  let tail_min = source.read(last, 22)
  if read_u32_le(tail_min, 0) == SIG_EOCD && read_u16_le(tail_min, 20) == 0 {
    return (last, tail_min, b"")
  }
  // Probe the trailing 4 KiB first so archives with short comments avoid a 65 KiB read.
  if scan_tail_for_eocd(source, EOCD_PROBE_BYTES, cancel) is Some(found) {
    return found
  }
  if size > EOCD_PROBE_BYTES {
    if scan_tail_for_eocd(source, MAX_ZIP_COMMENT + 22, cancel) is Some(found) {
      return found
    }
  }
  raise @base.InvalidTarget(reason="missing ZIP end of central directory")
}

///|
fn read_directory_info(
  source : ByteSource,
  eocd_offset : Int32,
  eocd : Bytes,
) -> EndDirectory raise @base.CoreError {
  let disk = read_u16_le(eocd, 4)
  let disk_cd = read_u16_le(eocd, 6)
  let entries_here = read_u16_le(eocd, 8)
  let entries_total = read_u16_le(eocd, 10)
  let cd_size32 = read_u32_le(eocd, 12)
  let cd_offset32 = read_u32_le(eocd, 16)
  let sentinel = disk == 65535 ||
    disk_cd == 65535 ||
    entries_here == 65535 ||
    entries_total == 65535 ||
    cd_size32 == 0xffffffffU ||
    cd_offset32 == 0xffffffffU
  if !sentinel {
    guard disk == 0 && disk_cd == 0 && entries_here == entries_total else {
      raise @base.InvalidTarget(
        reason="multi-disk ZIP archives are unsupported",
      )
    }
    let central_start = u64_to_nonneg_int(
      cd_offset32.to_uint64(),
      "central_dir_offset",
    )
    let central_size = u64_to_nonneg_int(
      cd_size32.to_uint64(),
      "central_dir_size",
    )
    if central_start <= eocd_offset &&
      central_size == eocd_offset - central_start {
      return EndDirectory::{
        entry_count: entries_total,
        central_start,
        central_size,
        is_zip64: false,
      }
    }
  }
  guard eocd_offset >= 20 else {
    raise @base.InvalidTarget(reason="missing ZIP64 EOCD locator")
  }
  let locator = source.read(eocd_offset - 20, 20)
  guard read_u32_le(locator, 0) == SIG_ZIP64_LOCATOR else {
    raise @base.InvalidTarget(reason="invalid ZIP64 EOCD locator signature")
  }
  guard read_u32_le(locator, 4) == 0U && read_u32_le(locator, 16) == 1U else {
    raise @base.InvalidTarget(reason="multi-disk ZIP64 archive is unsupported")
  }
  let rec_offset = u64_to_nonneg_int(
    read_u64_le(locator, 8),
    "zip64_eocd_offset",
  )
  guard rec_offset >= 0 && rec_offset <= eocd_offset - 20 - 56 else {
    raise @base.InvalidTarget(reason="invalid ZIP64 EOCD offset")
  }
  let rec = source.read(rec_offset, 56)
  guard read_u32_le(rec, 0) == SIG_ZIP64_EOCD else {
    raise @base.InvalidTarget(reason="invalid ZIP64 EOCD signature")
  }
  let rec_size = read_u64_le(rec, 4)
  guard rec_size >= 44UL &&
    rec_size <= (eocd_offset - 20 - rec_offset - 12).to_uint64() else {
    raise @base.InvalidTarget(reason="invalid ZIP64 EOCD size")
  }
  guard read_u32_le(rec, 16) == 0U && read_u32_le(rec, 20) == 0U else {
    raise @base.InvalidTarget(reason="multi-disk ZIP64 EOCD is unsupported")
  }
  let entries_here64 = read_u64_le(rec, 24)
  let entries_total64 = read_u64_le(rec, 32)
  guard entries_here64 == entries_total64 else {
    raise @base.InvalidTarget(reason="ZIP64 entry count mismatch")
  }
  let central_size = u64_to_nonneg_int(
    read_u64_le(rec, 40),
    "zip64_central_dir_size",
  )
  let central_start = u64_to_nonneg_int(
    read_u64_le(rec, 48),
    "zip64_central_dir_offset",
  )
  guard central_start <= rec_offset &&
    central_size == rec_offset - central_start else {
    raise @base.InvalidTarget(reason="invalid ZIP64 central directory range")
  }
  EndDirectory::{
    entry_count: u64_to_nonneg_int(entries_total64, "zip64_entry_count"),
    central_start,
    central_size,
    is_zip64: true,
  }
}

///|
/// Lazily open a ZIP32/ZIP64 archive from `source`, reading only EOCD and central directory.
pub fn ZipArchive::open(
  source : ByteSource,
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> ZipArchive raise @base.CoreError {
  let active_budget = match budget {
    Some(b) => b
    None => default_budget()
  }
  let active_cancel = match cancel {
    Some(c) => c
    None => @base.CancellationToken::new()
  }
  active_cancel.check()
  let (eocd_offset, eocd, comment) = find_eocd(source, active_cancel)
  let dir = read_directory_info(source, eocd_offset, eocd)
  let usage = @base.BudgetUsage::new(active_budget)
  usage.check_resources(dir.entry_count)
  usage.check_bytes(dir.central_size)
  let central = source.read(dir.central_start, dir.central_size)
  let entries : Array[ZipEntryRecord] = []
  let by_name : Map[String, Int32] = Map([])
  let by_normalized : Map[String, Int32] = Map([])
  let mut cursor = 0
  let mut total_declared_decoded = 0
  for i in 0..<dir.entry_count {
    active_cancel.check()
    guard dir.central_size - cursor >= 46 &&
      read_u32_le(central, cursor) == SIG_CENTRAL_HEADER else {
      raise @base.InvalidTarget(
        reason="corrupt central directory record at index \{i}",
      )
    }
    let flags = read_u16_le(central, cursor + 8)
    let comp_code = read_u16_le(central, cursor + 10)
    let disk_start = read_u16_le(central, cursor + 34)
    if (flags & FLAG_ENCRYPTED) != 0 {
      raise @base.PermissionDenied(
        permission=@base.Permission::Read,
        detail="encrypted ZIP entries are unsupported",
      )
    }
    guard (flags & FLAG_ALLOWED_MASK.lnot()) == 0 && disk_start == 0 else {
      raise @base.InvalidTarget(
        reason="unsupported ZIP entry flags (\{flags}) or disk (\{disk_start})",
      )
    }
    let compression = match comp_code {
      0 => Store
      8 => Deflate
      _ =>
        raise @base.InvalidTarget(
          reason="unsupported ZIP compression method: \{comp_code}",
        )
    }
    let crc = read_u32_le(central, cursor + 16)
    let comp32 = read_u32_le(central, cursor + 20)
    let uncomp32 = read_u32_le(central, cursor + 24)
    let name_len = read_u16_le(central, cursor + 28)
    let extra_len = read_u16_le(central, cursor + 30)
    let comment_len = read_u16_le(central, cursor + 32)
    let offset32 = read_u32_le(central, cursor + 42)
    let record_size = 46 + name_len + extra_len + comment_len
    guard record_size <= dir.central_size - cursor else {
      raise @base.InvalidTarget(reason="central directory record truncated")
    }
    let extra_rel = cursor + 46 + name_len
    let zip64_field = find_zip64_extra(central, extra_rel, extra_len)
    let sizes = resolve_zip64_sizes(
      comp32, uncomp32, offset32, zip64_field, true,
    )
    if compression is Store && sizes.compressed != sizes.uncompressed {
      raise @base.InvalidTarget(reason="stored ZIP entry sizes disagree")
    }
    usage.check_bytes(sizes.uncompressed)
    if sizes.uncompressed > active_budget.max_bytes() - total_declared_decoded {
      raise @base.BudgetExceeded(
        kind="zip_total_uncompressed_bytes",
        actual=active_budget.max_bytes(),
        limit=active_budget.max_bytes(),
      )
    }
    total_declared_decoded += sizes.uncompressed
    let raw_name = check_span(central, cursor + 46, name_len).to_owned()
    let name = @utf8.decode(raw_name[:]) catch {
      _ => raise @base.InvalidTarget(reason="invalid UTF-8 ZIP entry name")
    }
    validate_entry_name(name, allow_directory=true)
    let is_directory = name.has_suffix("/")
    if is_directory {
      guard compression is Store &&
        sizes.uncompressed == 0 &&
        sizes.compressed == 0 else {
        raise @base.InvalidTarget(
          reason="directory ZIP entry must be 0-byte STORE: \{name}",
        )
      }
    }
    let normalized = name.to_lower()
    guard !by_normalized.contains(normalized) else {
      raise @base.InvalidTarget(reason="duplicate ZIP entry name: \{name}")
    }
    let min_local_len = 30 + name_len
    guard sizes.local_offset >= 0 &&
      sizes.local_offset <= dir.central_start &&
      min_local_len <= dir.central_start - sizes.local_offset &&
      sizes.compressed <= dir.central_start - sizes.local_offset - min_local_len else {
      raise @base.InvalidTarget(
        reason="ZIP entry range overlaps central directory: \{name}",
      )
    }
    let idx = entries.length()
    entries.push(ZipEntryRecord::{
      info: ZipEntryInfo::{
        name,
        compression,
        crc32: crc,
        compressed_size: sizes.compressed,
        uncompressed_size: sizes.uncompressed,
        local_header_offset: sizes.local_offset,
        is_zip64: sizes.is_zip64,
        is_directory,
      },
      flags,
      raw_name_bytes: raw_name,
      central_extra_offset: 46 + name_len,
      central_extra_len: extra_len,
      central_record: central[cursor:cursor + record_size].to_owned(),
    })
    by_name[name] = idx
    by_normalized[normalized] = idx
    cursor += record_size
  }
  guard cursor == dir.central_size else {
    raise @base.InvalidTarget(
      reason="central directory size does not match entry count",
    )
  }
  let sorted_by_offset = Array::makei(entries.length(), i => i)
  sorted_by_offset.sort_by((a, b) => {
    entries[a].info.local_header_offset.compare(
      entries[b].info.local_header_offset,
    )
  })
  for pos in 0..<sorted_by_offset.length() {
    let curr = entries[sorted_by_offset[pos]]
    let min_end = curr.info.local_header_offset +
      30 +
      curr.raw_name_bytes.length() +
      curr.info.compressed_size
    let upper = if pos + 1 < sorted_by_offset.length() {
      entries[sorted_by_offset[pos + 1]].info.local_header_offset
    } else {
      dir.central_start
    }
    if min_end > upper {
      raise @base.InvalidTarget(
        reason="overlapping ZIP entry data range for \{curr.info.name}",
      )
    }
  }
  ZipArchive::{
    source,
    budget: active_budget,
    entries_in_order: entries,
    sorted_by_offset,
    by_name,
    by_normalized,
    decoded_sizes: Map([]),
    cumulative_decoded: 0,
    central_dir_offset: dir.central_start,
    comment,
    is_zip64_archive: dir.is_zip64,
  }
}

///|
/// Return the underlying `ByteSource` for version checks and telemetry.
pub fn ZipArchive::source(self : ZipArchive) -> ByteSource {
  self.source
}

///|
/// Return the cumulative bytes read from the backing source so far.
pub fn ZipArchive::bytes_read(self : ZipArchive) -> Int32 {
  self.source.bytes_read()
}

///|
/// Return the number of range reads issued against the backing source so far.
pub fn ZipArchive::read_count(self : ZipArchive) -> Int32 {
  self.source.read_count()
}

///|
/// Return the archive comment bytes.
pub fn ZipArchive::comment(self : ZipArchive) -> Bytes {
  self.comment
}

///|
/// Return whether the archive used ZIP64 end-of-central-directory records.
pub fn ZipArchive::is_zip64(self : ZipArchive) -> Bool {
  self.is_zip64_archive
}

///|
/// Return entry names in central-directory order.
pub fn ZipArchive::entry_names(self : ZipArchive) -> Array[String] {
  self.entries_in_order.map(e => e.info.name)
}

///|
/// Return central-directory metadata for `name` (case-sensitive match).
pub fn ZipArchive::entry(self : ZipArchive, name : String) -> ZipEntryInfo? {
  self.by_name.get(name).map(idx => self.entries_in_order[idx].info)
}

///|
/// Return central-directory metadata matching `name` case-insensitively.
pub fn ZipArchive::entry_ci(self : ZipArchive, name : String) -> ZipEntryInfo? {
  self.by_normalized
  .get(name.to_lower())
  .map(idx => self.entries_in_order[idx].info)
}

///|
/// Return whether an entry with `name` exists (exact match).
pub fn ZipArchive::has_entry(self : ZipArchive, name : String) -> Bool {
  self.by_name.contains(name)
}

///|
/// Return the configured `Budget`.
pub fn ZipArchive::budget(self : ZipArchive) -> @base.Budget {
  self.budget
}

///|
/// Return a deterministic FNV-128a digest (`"zip-cd:<32-hex>"`) from already-loaded
/// central-directory metadata without issuing any reads against `self.source`.
pub fn ZipArchive::central_directory_digest(self : ZipArchive) -> String {
  let hasher = Fnv128a::new()
  hasher.write_len_bytes(b"zip-cd-v1"[:])
  hasher.write_i32_le(self.source.length())
  hasher.write_bool(self.is_zip64_archive)
  hasher.write_len_bytes(self.comment[:])
  hasher.write_i32_le(self.entries_in_order.length())
  for rec in self.entries_in_order {
    let info = rec.info
    hasher.write_len_bytes(rec.raw_name_bytes[:])
    let comp_tag : Byte = match info.compression {
      Store => 0
      Deflate => 1
    }
    hasher.write_byte(comp_tag)
    hasher.write_u32_le(info.crc32)
    hasher.write_i32_le(info.compressed_size)
    hasher.write_i32_le(info.uncompressed_size)
    hasher.write_i32_le(info.local_header_offset)
    hasher.write_bool(info.is_zip64)
    hasher.write_bool(info.is_directory)
    hasher.write_i32_le(rec.flags)
  }
  "zip-cd:" + hasher.to_hex()
}

///|
fn ZipArchive::upper_bound_for(self : ZipArchive, entry_idx : Int32) -> Int32 {
  for pos in 0..<self.sorted_by_offset.length() {
    if self.sorted_by_offset[pos] == entry_idx {
      if pos + 1 < self.sorted_by_offset.length() {
        return self.entries_in_order[self.sorted_by_offset[pos + 1]].info.local_header_offset
      }
      return self.central_dir_offset
    }
  }
  self.central_dir_offset
}

///|
priv struct LocalEntrySpan {
  payload_offset : Int32
  local_end : Int32
}

///|
fn descriptor_len(
  bytes : BytesView,
  crc : UInt32,
  compressed : Int32,
  uncompressed : Int32,
  wide : Bool,
  wide_required : Bool,
) -> Int32? raise @base.CoreError {
  let comp_u64 = compressed.to_uint64()
  let uncomp_u64 = uncompressed.to_uint64()
  let comp_u32 = compressed.reinterpret_as_uint()
  let uncomp_u32 = uncompressed.reinterpret_as_uint()
  for start in [0, 4] {
    if start == 4 &&
      (bytes.length() < 4 || read_u32_le(bytes, 0) != SIG_DATA_DESCRIPTOR) {
      continue
    }
    if bytes.length() < start + 12 {
      continue
    }
    if read_u32_le(bytes, start) != crc {
      continue
    }
    if wide &&
      bytes.length() >= start + 20 &&
      read_u64_le(bytes, start + 4) == comp_u64 &&
      read_u64_le(bytes, start + 12) == uncomp_u64 {
      return Some(start + 20)
    }
    if !wide_required &&
      read_u32_le(bytes, start + 4) == comp_u32 &&
      read_u32_le(bytes, start + 8) == uncomp_u32 {
      return Some(start + 12)
    }
  }
  None
}

///|
fn ZipArchive::validate_local_span(
  self : ZipArchive,
  entry_idx : Int32,
) -> LocalEntrySpan raise @base.CoreError {
  let rec = self.entries_in_order[entry_idx]
  let info = rec.info
  let upper = self.upper_bound_for(entry_idx)
  let name_len = rec.raw_name_bytes.length()
  guard info.local_header_offset <= upper - 30 - name_len else {
    raise @base.InvalidTarget(
      reason="overlapping ZIP local header for \{info.name}",
    )
  }
  let header = self.source.read(info.local_header_offset, 30 + name_len)
  guard read_u32_le(header, 0) == SIG_LOCAL_HEADER else {
    raise @base.InvalidTarget(
      reason="invalid local header signature for \{info.name}",
    )
  }
  let local_flags = read_u16_le(header, 6)
  let local_method = read_u16_le(header, 8)
  let expected_method = match info.compression {
    Store => 0
    Deflate => 8
  }
  let compare_mask = FLAG_COMPRESSION_HINT_MASK.lnot()
  guard (local_flags & compare_mask) == (rec.flags & compare_mask) &&
    local_method == expected_method else {
    raise @base.InvalidTarget(
      reason="local/central header flags or method mismatch for \{info.name}",
    )
  }
  let local_name_len = read_u16_le(header, 26)
  guard local_name_len == name_len &&
    header[30:30 + name_len] == rec.raw_name_bytes[:] else {
    raise @base.InvalidTarget(
      reason="local/central entry name mismatch for \{info.name}",
    )
  }
  let local_extra_len = read_u16_le(header, 28)
  let extra_start = info.local_header_offset + 30 + name_len
  guard local_extra_len <= upper - extra_start &&
    info.compressed_size <= upper - extra_start - local_extra_len else {
    raise @base.InvalidTarget(
      reason="overlapping ZIP entry payload for \{info.name}",
    )
  }
  let local_zip64 = if local_extra_len == 0 {
    None
  } else {
    let extra_bytes = self.source.read(extra_start, local_extra_len)
    find_zip64_extra(extra_bytes[:], 0, local_extra_len)
  }
  let payload_offset = extra_start + local_extra_len
  let mut local_end = payload_offset + info.compressed_size
  if (rec.flags & FLAG_DATA_DESCRIPTOR) == 0 {
    let local_crc = read_u32_le(header, 14)
    let local_sizes = resolve_zip64_sizes(
      read_u32_le(header, 18),
      read_u32_le(header, 22),
      0U,
      local_zip64,
      false,
    )
    guard local_crc == info.crc32 &&
      local_sizes.compressed == info.compressed_size &&
      local_sizes.uncompressed == info.uncompressed_size else {
      raise @base.InvalidTarget(
        reason="local/central size or CRC mismatch for \{info.name}",
      )
    }
  } else {
    let has_zip64 = local_zip64 is Some(_)
    let wide_required = has_zip64 &&
      (
        read_u32_le(header, 18) == 0xffffffffU ||
        read_u32_le(header, 22) == 0xffffffffU
      )
    let wide = has_zip64 || read_u16_le(header, 4) >= 45
    let local_crc = read_u32_le(header, 14)
    guard local_crc == 0U || local_crc == info.crc32 else {
      raise @base.InvalidTarget(
        reason="local/central CRC mismatch for streamed entry \{info.name}",
      )
    }
    let avail = upper - local_end
    guard avail >= 12 else {
      raise @base.InvalidTarget(
        reason="truncated or overlapping data descriptor for \{info.name}",
      )
    }
    let probe_len = avail.min(if wide { 24 } else { 16 })
    let desc = self.source.read(local_end, probe_len)
    guard descriptor_len(
        desc[:],
        info.crc32,
        info.compressed_size,
        info.uncompressed_size,
        wide,
        wide_required,
      )
      is Some(desc_size) else {
      raise @base.InvalidTarget(
        reason="invalid data descriptor for \{info.name}",
      )
    }
    local_end += desc_size
  }
  LocalEntrySpan::{ payload_offset, local_end, }
}

///|
/// Decompress and CRC-verify one entry on demand, respecting `budget` and `cancel`.
pub fn ZipArchive::read_entry(
  self : ZipArchive,
  name : String,
  cancel? : @base.CancellationToken,
) -> Bytes raise @base.CoreError {
  let active_cancel = match cancel {
    Some(c) => c
    None => @base.CancellationToken::new()
  }
  active_cancel.check()
  guard self.by_name.get(name) is Some(idx) else {
    raise @base.InvalidTarget(reason="ZIP entry not found: \{name}")
  }
  let info = self.entries_in_order[idx].info
  let usage = @base.BudgetUsage::new(self.budget)
  usage.check_bytes(info.uncompressed_size)
  let already_counted = self.decoded_sizes.get(name).unwrap_or(0)
  let delta = info.uncompressed_size - already_counted
  if delta > 0 && delta > self.budget.max_bytes() - self.cumulative_decoded {
    raise @base.BudgetExceeded(
      kind="zip_cumulative_decoded_bytes",
      actual=self.budget.max_bytes(),
      limit=self.budget.max_bytes(),
    )
  }
  let span = self.validate_local_span(idx)
  let compressed = self.source.read(span.payload_offset, info.compressed_size)
  active_cancel.check()
  let decoded = match info.compression {
    Store => compressed
    Deflate =>
      @flate.inflate_exact(
        compressed[:],
        max_output_bytes=self.budget.max_bytes().min(info.uncompressed_size),
        cancelled=() => active_cancel.is_cancelled(),
      ) catch {
        @flate.InflateError(@flate.Cancelled, reason) =>
          raise @base.Cancelled(reason~)
        @flate.InflateError(@flate.OutputLimitExceeded(..), _) =>
          raise @base.BudgetExceeded(
            kind="zip_inflate_bytes",
            actual=self.budget.max_bytes(),
            limit=self.budget.max_bytes(),
          )
        @flate.InflateError(_, reason) =>
          raise @base.InvalidTarget(
            reason="corrupt DEFLATE stream in \{name}: \{reason}",
          )
      }
  }
  active_cancel.check()
  if decoded.length() != info.uncompressed_size {
    raise @base.InvalidTarget(
      reason="decompressed length mismatch for \{name}: expected \{info.uncompressed_size}, got \{decoded.length()}",
    )
  }
  let actual_crc = crc32(decoded[:])
  if actual_crc != info.crc32 {
    raise @base.InvalidTarget(
      reason="CRC-32 mismatch for \{name}: expected \{info.crc32}, got \{actual_crc}",
    )
  }
  if delta > 0 {
    self.decoded_sizes[name] = info.uncompressed_size
    self.cumulative_decoded += delta
  }
  decoded
}

///|
/// Return the exact raw local-entry range (header + payload + optional descriptor) for `name`.
pub fn ZipArchive::read_raw_entry_bytes(
  self : ZipArchive,
  name : String,
) -> Bytes raise @base.CoreError {
  guard self.by_name.get(name) is Some(idx) else {
    raise @base.InvalidTarget(reason="ZIP entry not found: \{name}")
  }
  let rec = self.entries_in_order[idx]
  let span = self.validate_local_span(idx)
  self.source.read(
    rec.info.local_header_offset,
    span.local_end - rec.info.local_header_offset,
  )
}
