///|
/// Entry classification in an OLE2 compound file directory tree.
#derive(Eq, Debug)
pub(all) enum CompoundEntryKind {
  Root
  Storage
  Stream
}

///|
/// Normalized metadata for one entry inside an OLE2 compound file.
#derive(Eq, Debug)
pub(all) struct CompoundEntry {
  id : Int32
  name : String
  path : String
  kind : CompoundEntryKind
  size : Int32
  start_sector : Int32
  clsid : Bytes
}

///|
priv struct CompoundStorage {
  data : Bytes
  fat : Bytes
  block : Int32
  base : Int32
  used : Set[Int32]
}

///|
/// Bounded OLE2 (MS-CFB v3/v4) compound file reader with full directory enumeration
/// and lazy MiniFAT access.
struct CompoundDocument {
  data : Bytes
  storage : CompoundStorage
  mut mini : CompoundStorage?
  root_start : Int32
  root_size : Int32
  root_clsid : Bytes
  entries : Array[CompoundEntry]
  by_path : Map[String, CompoundEntry]
  by_lower_path : Map[String, CompoundEntry]
  cache : Map[String, Bytes]
  budget : Budget
  mut bytes_read : Int64
}

///|
fn compound_id(data : Bytes, offset : Int32) -> Int32 raise @failure.Failure {
  u32(data, offset).reinterpret_as_int()
}

///|
fn CompoundStorage::read(
  self : CompoundStorage,
  start : Int32,
  size? : Int32,
) -> Bytes raise @failure.Failure {
  if size == Some(0) {
    return b""
  }
  let out = Buffer(capacity=size.unwrap_or(0))
  let capacity = (self.data.length() - self.base) / self.block
  for sector = start; sector != -2; {
    guard sector >= 0 &&
      sector < capacity &&
      !self.used.contains(sector) &&
      size.unwrap_or(self.data.length()) > out.length() else {
      @failure.reject("malformed-package", "Invalid compound sector chain")
    }
    self.used.insert(sector)
    let offset = self.base + sector * self.block
    let length = size
      .map(n => (n - out.length()).min(self.block))
      .unwrap_or(self.block)
    out.write_bytesview(self.data[offset:offset + length])
    continue compound_id(self.fat, sector * 4)
  }
  guard size is None || size == Some(out.length()) else {
    @failure.reject("malformed-package", "Truncated compound sector chain")
  }
  out.to_bytes()
}

///|
fn compound_storage(data : Bytes) -> CompoundStorage raise @failure.Failure {
  let version = u16(data, 26)
  let shift = u16(data, 30)
  guard (version == 3 && shift == 9) || (version == 4 && shift == 12) else {
    @failure.reject("unsupported-package", "Unsupported compound sector format")
  }
  let block = 1 << shift
  let sectors = data.length() / block - 1
  guard sectors >= 2 &&
    data.length() % block == 0 &&
    u16(data, 28) == 0xfffe &&
    u16(data, 32) == 6 &&
    u32(data, 56) == 4096U else {
    @failure.reject("malformed-package", "Invalid compound file header")
  }
  let fat_count = compound_id(data, 44)
  let difat_count = compound_id(data, 72)
  guard fat_count > 0 &&
    fat_count <= sectors &&
    difat_count >= 0 &&
    difat_count <= sectors - fat_count &&
    fat_count >= (sectors - 1) / (block / 4) + 1 else {
    @failure.reject("malformed-package", "Invalid compound allocation tables")
  }
  let fat = Buffer(capacity=fat_count * block)
  let used : Set[Int32] = Set([])
  let allocation : Array[(Int32, Int32)] = []
  let add_fat = fn(sector : Int32) raise @failure.Failure {
    if sector == -1 {
      return
    }
    guard sector >= 0 &&
      sector < sectors &&
      !used.contains(sector) &&
      fat.length() / block < fat_count else {
      @failure.reject("malformed-package", "Invalid compound FAT sector")
    }
    used.insert(sector)
    allocation.push((sector, -3))
    let offset = (sector + 1) * block
    fat.write_bytesview(data[offset:offset + block])
  }
  for slot in 0..<109 {
    add_fat(compound_id(data, 76 + slot * 4))
  }
  let mut difat = compound_id(data, 68)
  for _ in 0..<difat_count {
    guard difat >= 0 && difat < sectors && !used.contains(difat) else {
      @failure.reject("malformed-package", "Invalid compound DIFAT sector")
    }
    used.insert(difat)
    allocation.push((difat, -4))
    let offset = (difat + 1) * block
    for slot in 0..<(block / 4 - 1) {
      add_fat(compound_id(data, offset + slot * 4))
    }
    difat = compound_id(data, offset + block - 4)
  }
  guard fat.length() / block == fat_count && difat == -2 else {
    @failure.reject("malformed-package", "Truncated compound allocation tables")
  }
  let fat = fat.to_bytes()
  for entry in allocation {
    guard compound_id(fat, entry.0 * 4) == entry.1 else {
      @failure.reject(
        "malformed-package", "Compound allocation sector is reused",
      )
    }
  }
  { data, fat, block, base: block, used, }
}

///|
fn compound_stream_size(
  directory : Bytes,
  entry : Int32,
  maximum : Int32,
) -> Int32 raise @failure.Failure {
  let low = compound_id(directory, entry + 120)
  guard u32(directory, entry + 124) == 0 && low >= 0 && low <= maximum else {
    @failure.reject("malformed-package", "Invalid compound stream size")
  }
  low
}

///|
fn decode_compound_name(
  directory : Bytes,
  offset : Int32,
) -> String raise @failure.Failure {
  let name_bytes = u16(directory, offset + 64)
  guard name_bytes >= 2 && name_bytes <= 64 && name_bytes % 2 == 0 else {
    @failure.reject("malformed-package", "Invalid compound entry name length")
  }
  let char_units = name_bytes / 2 - 1
  guard u16(directory, offset + char_units * 2) == 0 else {
    @failure.reject("malformed-package", "Unterminated compound entry name")
  }
  guard char_units > 0 else {
    @failure.reject("malformed-package", "Empty compound entry name")
  }
  let buf = StringBuilder()
  let mut i = 0
  while i < char_units {
    let unit = u16(directory, offset + i * 2)
    guard unit != 0 && unit != '/'.to_int() && unit != '\\'.to_int() else {
      @failure.reject(
        "malformed-package", "Invalid character in compound entry name",
      )
    }
    if unit >= 0xD800 && unit <= 0xDBFF {
      guard i + 1 < char_units else {
        @failure.reject(
          "malformed-package", "Unpaired UTF-16 high surrogate in compound name",
        )
      }
      let low = u16(directory, offset + (i + 1) * 2)
      guard low >= 0xDC00 && low <= 0xDFFF else {
        @failure.reject(
          "malformed-package", "Invalid UTF-16 low surrogate in compound name",
        )
      }
      let cp = 0x10000 + ((unit - 0xD800) << 10) + (low - 0xDC00)
      buf.write_char(cp.to_char().unwrap())
      i += 2
    } else if unit >= 0xDC00 && unit <= 0xDFFF {
      @failure.reject(
        "malformed-package", "Unpaired UTF-16 low surrogate in compound name",
      )
    } else {
      buf.write_char(unit.to_char().unwrap())
      i += 1
    }
  }
  let name = buf.to_string()
  guard name != "." && name != ".." else {
    @failure.reject("malformed-package", "Path traversal compound entry name")
  }
  name
}

///|
fn normalize_compound_path(path : String) -> String raise @failure.Failure {
  let trimmed = if path.has_prefix("/") { path[1:] } else { path[:] }
  guard !trimmed.is_empty() &&
    !trimmed.contains("\\") &&
    !trimmed.contains("\u0000") else {
    @failure.reject(
      "malformed-package",
      "Invalid compound stream path",
      part=path,
    )
  }
  let parts : Array[String] = []
  for seg in trimmed.split("/") {
    let s = seg.to_owned()
    guard !s.is_empty() && s != "." && s != ".." else {
      @failure.reject(
        "malformed-package",
        "Invalid compound path segment",
        part=path,
      )
    }
    parts.push(s)
  }
  parts.join("/")
}

///|
fn compound_clsid(directory : Bytes, offset : Int32) -> Bytes {
  directory[offset + 80:offset + 96].to_owned()
}

///|
/// Opens and validates an OLE2 compound document directory tree within `budget`.
pub fn CompoundDocument::open(
  data : Bytes,
  budget : Budget,
) -> CompoundDocument raise @failure.Failure {
  guard data.length() >= 8 && data[:8] == b"\xd0\xcf\x11\xe0\xa1\xb1\x1a\xe1" else {
    @failure.reject("malformed-package", "Missing OLE2 compound signature")
  }
  guard data.length().to_int64() <= budget.file_bytes &&
    data.length() <= budget.retained_bytes else {
    @failure.reject(
      "limit-exceeded", "Package or retained source budget exceeded",
    )
  }
  let storage = compound_storage(data)
  let directory = storage.read(compound_id(data, 48))
  guard directory.length() >= 128 && directory[66] == 5 else {
    @failure.reject("malformed-package", "Missing compound root directory")
  }
  let entry_count = directory.length() / 128
  let root_start = compound_id(directory, 116)
  let root_size = compound_stream_size(directory, 0, data.length())
  let root_clsid = compound_clsid(directory, 0)
  let entries : Array[CompoundEntry] = []
  let by_path : Map[String, CompoundEntry] = Map([])
  let by_lower_path : Map[String, CompoundEntry] = Map([])
  let seen_ids : Set[Int32] = Set([])
  // Queue of (first_child_id, parent_path) for each storage container.
  let storages : Array[(Int32, String)] = [(compound_id(directory, 76), "")]
  while storages.pop() is Some((first_child, parent_path)) {
    if first_child == -1 {
      continue
    }
    let siblings : Set[String] = Set([])
    let pending : Array[Int32] = [first_child]
    while pending.pop() is Some(id) {
      if id == -1 {
        continue
      }
      guard id > 0 && id < entry_count && !seen_ids.contains(id) else {
        @failure.reject("malformed-package", "Invalid compound directory tree")
      }
      guard seen_ids.length() < budget.entries else {
        @failure.reject(
          "limit-exceeded", "Compound directory entry budget exceeded",
        )
      }
      seen_ids.insert(id)
      let offset = id * 128
      pending.push(compound_id(directory, offset + 68))
      pending.push(compound_id(directory, offset + 72))
      let obj_type = directory[offset + 66]
      guard obj_type == 1 || obj_type == 2 else {
        @failure.reject(
          "malformed-package", "Unsupported compound directory entry type",
        )
      }
      let name = decode_compound_name(directory, offset)
      let lower_name = name.to_lower()
      guard !siblings.contains(lower_name) else {
        @failure.reject(
          "malformed-package",
          "Duplicate compound directory entry name",
          part=name,
        )
      }
      siblings.insert(lower_name)
      let path = if parent_path.is_empty() {
        name
      } else {
        parent_path + "/" + name
      }
      let kind = if obj_type == 1 { Storage } else { Stream }
      let start_sector = compound_id(directory, offset + 116)
      let size = match kind {
        Stream => compound_stream_size(directory, offset, data.length())
        _ => 0
      }
      let entry : CompoundEntry = {
        id,
        name,
        path,
        kind,
        size,
        start_sector,
        clsid: compound_clsid(directory, offset),
      }
      entries.push(entry)
      by_path[path] = entry
      by_lower_path[path.to_lower()] = entry
      if kind == Storage {
        storages.push((compound_id(directory, offset + 76), path))
      }
    }
  }
  {
    data,
    storage,
    mini: None,
    root_start,
    root_size,
    root_clsid,
    entries,
    by_path,
    by_lower_path,
    cache: Map([]),
    budget,
    bytes_read: 0L,
  }
}

///|
/// Returns all enumerated storage and stream entries in tree order.
pub fn CompoundDocument::entries(
  self : CompoundDocument,
) -> ReadOnlyArray[CompoundEntry] {
  ReadOnlyArray::from_array(self.entries)
}

///|
/// Returns the 16-byte Root Entry CLSID.
pub fn CompoundDocument::root_clsid(self : CompoundDocument) -> Bytes {
  self.root_clsid
}

///|
/// Looks up a directory entry by normalized slash-separated path (exact match).
pub fn CompoundDocument::find(
  self : CompoundDocument,
  path : String,
) -> CompoundEntry? {
  let norm = normalize_compound_path(path) catch { _ => return None }
  self.by_path.get(norm)
}

///|
/// Looks up a directory entry by normalized slash-separated path (case-insensitive).
pub fn CompoundDocument::find_ci(
  self : CompoundDocument,
  path : String,
) -> CompoundEntry? {
  let norm = normalize_compound_path(path) catch { _ => return None }
  self.by_lower_path.get(norm.to_lower())
}

///|
/// Checks whether a stream exists at the given normalized path.
pub fn CompoundDocument::has_stream(
  self : CompoundDocument,
  path : String,
) -> Bool {
  match self.find(path) {
    Some(entry) => entry.kind == Stream
    None => false
  }
}

///|
fn CompoundDocument::ensure_mini(
  self : CompoundDocument,
) -> CompoundStorage raise @failure.Failure {
  if self.mini is Some(mini) {
    return mini
  }
  let count = compound_id(self.data, 64)
  guard count > 0 && count < self.data.length() / self.storage.block else {
    @failure.reject("malformed-package", "Invalid compound mini FAT size")
  }
  let fat = self.storage.read(
    compound_id(self.data, 60),
    size=count * self.storage.block,
  )
  let root_stream = self.storage.read(self.root_start, size=self.root_size)
  let mini : CompoundStorage = {
    data: root_stream,
    fat,
    block: 64,
    base: 0,
    used: Set([]),
  }
  self.mini = Some(mini)
  mini
}

///|
/// Reads a stream entry's bytes, enforcing per-entry and cumulative budgets.
pub fn CompoundDocument::read_entry(
  self : CompoundDocument,
  entry : CompoundEntry,
) -> Bytes raise @failure.Failure {
  guard entry.kind == Stream else {
    @failure.reject(
      "invalid-operation",
      "Compound entry is not a stream",
      part=entry.path,
    )
  }
  if self.cache.get(entry.path) is Some(cached) {
    return cached
  }
  if entry.size == 0 {
    return b""
  }
  let size64 = entry.size.to_int64()
  guard size64 <= self.budget.entry_bytes &&
    size64 <= self.budget.total_bytes - self.bytes_read else {
    @failure.reject(
      "limit-exceeded",
      "Compound stream read budget exceeded",
      part=entry.path,
    )
  }
  let target = if entry.size < 4096 { self.ensure_mini() } else { self.storage }
  let bytes = target.read(entry.start_sector, size=entry.size)
  self.bytes_read += bytes.length().to_int64()
  self.cache[entry.path] = bytes
  bytes
}

///|
/// Reads a stream by normalized slash-separated path.
pub fn CompoundDocument::read_stream(
  self : CompoundDocument,
  path : String,
) -> Bytes raise @failure.Failure {
  let norm = normalize_compound_path(path)
  guard self.by_path.get(norm) is Some(entry) else {
    @failure.reject("missing-part", "Compound stream not found", part=norm)
  }
  self.read_entry(entry)
}

///|
/// Read the two root streams of an encrypted Office package within the input budget.
pub fn encrypted_office_streams(
  data : Bytes,
  budget : Budget,
) -> (Bytes, Bytes)? raise @failure.Failure {
  if data.length() < 8 || data[:8] != b"\xd0\xcf\x11\xe0\xa1\xb1\x1a\xe1" {
    return None
  }
  let doc = CompoundDocument::open(data, budget)
  let info = match doc.find("EncryptionInfo") {
    Some(entry) if entry.kind == Stream => Some(entry)
    _ => None
  }
  let payload = match doc.find("EncryptedPackage") {
    Some(entry) if entry.kind == Stream => Some(entry)
    _ => None
  }
  match (info, payload) {
    (None, None) => None
    (Some(info_entry), Some(payload_entry)) =>
      Some((doc.read_entry(info_entry), doc.read_entry(payload_entry)))
    _ =>
      @failure.reject(
        "malformed-package", "Incomplete encrypted Office container",
      )
  }
}
