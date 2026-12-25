///|
fn u16_le(data : BytesView, offset : Int32) -> Int32 {
  data[offset].to_int() | (data[offset + 1].to_int() << 8)
}

///|
fn u32_le(data : BytesView, offset : Int32) -> UInt32 {
  data[offset].to_uint() |
  (data[offset + 1].to_uint() << 8) |
  (data[offset + 2].to_uint() << 16) |
  (data[offset + 3].to_uint() << 24)
}

///|
fn is_safe_path(name : String) -> Bool {
  if name.is_empty() ||
    name.has_prefix("/") ||
    name.contains("\\") ||
    name.contains("\u0000") {
    return false
  }
  let trimmed = if name.has_suffix("/") {
    name[:name.length() - 1]
  } else {
    name[:]
  }
  if trimmed.is_empty() {
    return false
  }
  for seg in trimmed.split("/") {
    if seg.is_empty() || seg == "." || seg == ".." {
      return false
    }
  }
  true
}

///|
/// Resolves a relative reference inside a ZIP archive while rejecting schemes,
/// backslashes, NUL bytes, leading slashes, and escapes above the package root.
pub fn resolve_zip_path(base_dir : String, raw_target : String) -> String? {
  let hash_cut = match raw_target.find("#") {
    Some(i) => raw_target[:i]
    None => raw_target[:]
  }
  let query_cut = match hash_cut.find("?") {
    Some(i) => hash_cut[:i]
    None => hash_cut
  }
  let target = query_cut.trim(chars=" \t\r\n").to_owned()
  if target.is_empty() ||
    target.contains("\\") ||
    target.contains("\u0000") ||
    target.has_prefix("//") {
    return None
  }
  let lower = target.to_lower()
  if lower.contains(":") {
    return None
  }
  let parts : Array[String] = []
  let rel = if target.has_prefix("/") {
    target[1:]
  } else {
    if !base_dir.is_empty() {
      for seg in base_dir.split("/") {
        let s = seg.to_owned()
        if !s.is_empty() {
          parts.push(s)
        }
      }
    }
    target[:]
  }
  for seg in rel.split("/") {
    let s = seg.to_owned()
    if s.is_empty() || s == "." {
      continue
    }
    if s == ".." {
      if parts.is_empty() {
        return None
      }
      ignore(parts.pop())
    } else {
      parts.push(s)
    }
  }
  if parts.is_empty() {
    None
  } else {
    Some(parts.join("/"))
  }
}

///|
/// Returns the directory prefix (without trailing slash) of a ZIP entry path.
pub fn zip_parent_dir(path : String) -> String {
  match path.rev_find("/") {
    Some(idx) => path[:idx].to_owned()
    None => ""
  }
}

///|
fn prescan_zip_central_dir(
  bytes : Bytes,
  budget : ImportBudget,
) -> Unit raise @failure.Failure {
  let len = bytes.length()
  guard len >= 22 else {
    @failure.reject("malformed-package", "Truncated ZIP archive")
  }
  let mut eocd = -1
  let min_pos = (len - 22 - 65535).max(0)
  for pos = len - 22; pos >= min_pos; pos = pos - 1 {
    if u32_le(bytes[:], pos) == 0x06054b50U &&
      u16_le(bytes[:], pos + 20) == len - pos - 22 {
      eocd = pos
      break
    }
  }
  guard eocd >= 0 else {
    @failure.reject("malformed-package", "Missing ZIP end-of-central-directory")
  }
  let entries_total = u16_le(bytes[:], eocd + 10)
  let cd_size = u32_le(bytes[:], eocd + 12)
  let cd_offset = u32_le(bytes[:], eocd + 16)
  // Let @archive.Package handle ZIP64 sentinel headers strictly.
  if entries_total == 65535 ||
    cd_size == 0xffffffffU ||
    cd_offset == 0xffffffffU {
    return
  }
  guard entries_total <= budget.entries else {
    @failure.reject("limit-exceeded", "ZIP entry count exceeds import budget")
  }
  let start = cd_offset.reinterpret_as_int()
  let size = cd_size.reinterpret_as_int()
  guard start >= 0 && size >= 0 && start <= eocd && size <= eocd - start else {
    @failure.reject("malformed-package", "Invalid ZIP central directory bounds")
  }
  let seen_lower : Set[String] = Set([])
  let mut cursor = start
  let end = start + size
  for _ in 0..<entries_total {
    guard end - cursor >= 46 && u32_le(bytes[:], cursor) == 0x02014b50U else {
      @failure.reject(
        "malformed-package", "Invalid ZIP central directory entry",
      )
    }
    let version_made_by = u16_le(bytes[:], cursor + 4)
    let flags = u16_le(bytes[:], cursor + 8)
    if (flags & 1) != 0 {
      @failure.reject("encrypted-package", "ZIP entry is encrypted")
    }
    let name_len = u16_le(bytes[:], cursor + 28)
    let extra_len = u16_le(bytes[:], cursor + 30)
    let comment_len = u16_le(bytes[:], cursor + 32)
    let external_attrs = u32_le(bytes[:], cursor + 38)
    let rec_len = 46 + name_len + extra_len + comment_len
    guard rec_len <= end - cursor else {
      @failure.reject("malformed-package", "Truncated ZIP central record")
    }
    if version_made_by >> 8 == 3 &&
      ((external_attrs >> 16) & 0o170000U) == 0o120000U {
      @failure.reject("malformed-package", "ZIP symlink entries are rejected")
    }
    let name = @utf8.decode(bytes[cursor + 46:cursor + 46 + name_len]) catch {
      _ => @failure.reject("malformed-package", "Invalid UTF-8 ZIP entry name")
    }
    guard is_safe_path(name) else {
      @failure.reject("malformed-package", "Unsafe ZIP entry path", part=name)
    }
    if !name.has_suffix("/") {
      let lower = name.to_lower()
      guard !seen_lower.contains(lower) else {
        @failure.reject(
          "malformed-package",
          "Duplicate ZIP entry path",
          part=name,
        )
      }
      seen_lower.insert(lower)
    }
    cursor += rec_len
  }
}

///|
/// Bounded ZIP archive reader enforcing path safety, duplicate rejection,
/// symlink rejection, and cumulative inflate accounting via `ImportBudget`.
pub struct SafeZip {
  pkg : @archive.Package
  budget : ImportBudget
  exact : Set[String]
  lower_map : Map[String, String]
  charged : Set[String]
}

///|
/// Opens and validates a ZIP byte buffer under `budget`.
pub fn SafeZip::open(
  bytes : Bytes,
  budget : ImportBudget,
) -> SafeZip raise @failure.Failure {
  guard bytes.length().to_int64() <= budget.file_bytes else {
    @failure.reject("limit-exceeded", "ZIP source exceeds import file budget")
  }
  prescan_zip_central_dir(bytes, budget)
  let pkg = @archive.Package::open(bytes, budget.to_archive_budget())
  errdefer pkg.close()
  let exact : Set[String] = Set([])
  let lower_map : Map[String, String] = Map([])
  for name in pkg.names() {
    guard is_safe_path(name) else {
      @failure.reject("malformed-package", "Unsafe ZIP entry path", part=name)
    }
    exact.insert(name)
    if !name.has_suffix("/") {
      let lower = name.to_lower()
      guard !lower_map.contains(lower) else {
        @failure.reject(
          "malformed-package",
          "Duplicate ZIP entry path",
          part=name,
        )
      }
      lower_map[lower] = name
    }
  }
  { pkg, budget, exact, lower_map, charged: Set([]), }
}

///|
pub fn SafeZip::close(self : SafeZip) -> Unit {
  self.pkg.close()
}

///|
pub fn SafeZip::names(self : SafeZip) -> Array[String] raise @failure.Failure {
  self.pkg.names()
}

///|
pub fn SafeZip::has(self : SafeZip, name : String) -> Bool {
  self.exact.contains(name)
}

///|
pub fn SafeZip::find_ci(self : SafeZip, name : String) -> String? {
  self.lower_map.get(name.to_lower())
}

///|
pub fn SafeZip::read(
  self : SafeZip,
  name : String,
) -> Bytes raise @failure.Failure {
  let decoded_size = self.pkg.entry_size(name)
  if !self.charged.contains(name) {
    guard decoded_size <= self.budget.entry_bytes else {
      @failure.reject(
        "limit-exceeded",
        "ZIP entry exceeds import entry budget",
        part=name,
      )
    }
    self.budget.charge_inflate(decoded_size, part=name)
    self.charged.insert(name)
  }
  self.pkg.read(name)
}

///|
pub fn SafeZip::read_ci(
  self : SafeZip,
  name : String,
) -> Bytes? raise @failure.Failure {
  match self.find_ci(name) {
    Some(actual) => Some(self.read(actual))
    None => None
  }
}

///|
pub fn SafeZip::read_xml(
  self : SafeZip,
  name : String,
) -> @xml.Document raise @failure.Failure {
  let data = self.read(name)
  @xml.Document::parse(
    data,
    name,
    self.budget.xml_depth,
    self.budget.entry_bytes,
  )
}

///|
pub fn SafeZip::read_xml_ci(
  self : SafeZip,
  name : String,
) -> @xml.Document? raise @failure.Failure {
  match self.find_ci(name) {
    Some(actual) => Some(self.read_xml(actual))
    None => None
  }
}
