///|
priv struct ZipEntry {
  name : String
  flags : Int32
  compression : Int32
  crc : UInt32
  compressed : Int64
  decoded : Int64
  local_offset : Int64
}

///|
priv enum EntryReadResult {
  Ok(Bytes)
  BudgetExceeded
  EncryptedEntry
  UnsupportedCompression
  Corrupt(String)
}

///|
priv struct ZipDirectoryInfo {
  count : Int64
  central_start : Int64
  central_size : Int64
}

///|
fn zip64_extra_slice(
  data : BytesView,
  offset : Int32,
  size : Int32,
) -> BytesView? {
  if offset < 0 || size < 0 || offset + size > data.length() {
    return None
  }
  let end = offset + size
  let mut cursor = offset
  let mut found : BytesView? = None
  while cursor < end {
    if end - cursor < 4 {
      return None
    }
    let id = u16_le(data, cursor)
    let len = u16_le(data, cursor + 2)
    if len < 0 || len > end - cursor - 4 {
      return None
    }
    if id == 1 {
      if found is Some(_) {
        return None
      }
      found = Some(data[cursor + 4:cursor + 4 + len])
    }
    cursor += 4 + len
  }
  found
}

///|
fn resolve_zip64_entry_sizes(
  compressed32 : UInt32,
  decoded32 : UInt32,
  offset32 : UInt32,
  extra : BytesView?,
) -> (Int64, Int64, Int64)? {
  let c_wide = compressed32 == 0xffffffffU
  let d_wide = decoded32 == 0xffffffffU
  let o_wide = offset32 == 0xffffffffU
  let mut compressed = compressed32.to_int64()
  let mut decoded = decoded32.to_int64()
  let mut local_offset = offset32.to_int64()
  if c_wide || d_wide || o_wide {
    guard extra is Some(data) else { return None }
    let mut at = 0
    if d_wide {
      if at + 8 > data.length() {
        return None
      }
      guard u64_le_nonneg(data, at) is Some(v) else { return None }
      decoded = v
      at += 8
    }
    if c_wide {
      if at + 8 > data.length() {
        return None
      }
      guard u64_le_nonneg(data, at) is Some(v) else { return None }
      compressed = v
      at += 8
    }
    if o_wide {
      if at + 8 > data.length() {
        return None
      }
      guard u64_le_nonneg(data, at) is Some(v) else { return None }
      local_offset = v
    }
  }
  Some((compressed, decoded, local_offset))
}

///|
fn locate_zip_eocd(
  reader : ProbeReader,
) -> (Int64, BytesView, ProbeStatus?, String) raise @failure.Failure {
  if reader.size < 22L {
    return (0L, b""[:], Some(Corrupt), "truncated-zip")
  }
  let last = reader.size - 22L
  match reader.read_window(last, 22, "zip-central-directory") {
    Ok(end22) =>
      if u32_le(end22, 0) == 0x06054b50U && u16_le(end22, 20) == 0 {
        return (last, end22, None, "")
      }
    BudgetExceeded =>
      return (0L, b""[:], Some(Incomplete), "probe-budget-exceeded")
    Truncated => return (0L, b""[:], Some(Corrupt), "truncated-zip")
  }
  let start = (last - 65535L).max(0L)
  let tail_len = (reader.size - start).to_int()
  let tail = match
    reader.read_window(start, tail_len, "zip-central-directory") {
    Ok(bytes) => bytes
    BudgetExceeded =>
      return (0L, b""[:], Some(Incomplete), "probe-budget-exceeded")
    Truncated => return (0L, b""[:], Some(Corrupt), "truncated-zip")
  }
  let last_at = (last - start).to_int()
  for cursor = last_at - 1; cursor >= 0; cursor = cursor - 1 {
    if u32_le(tail, cursor) == 0x06054b50U &&
      u16_le(tail, cursor + 20) == tail.length() - cursor - 22 {
      return (start + cursor.to_int64(), tail[cursor:cursor + 22], None, "")
    }
  }
  (0L, b""[:], Some(Corrupt), "missing-zip-eocd")
}

///|
fn resolve_zip_directory(
  reader : ProbeReader,
  end_offset : Int64,
  end_record : BytesView,
) -> (ZipDirectoryInfo?, ProbeStatus?, String) raise @failure.Failure {
  let disk = u16_le(end_record, 4)
  let disk_central = u16_le(end_record, 6)
  let entries_here = u16_le(end_record, 8)
  let entries_total = u16_le(end_record, 10)
  let central_size32 = u32_le(end_record, 12)
  let central_start32 = u32_le(end_record, 16)
  let zip64 = disk == 65535 ||
    disk_central == 65535 ||
    entries_here == 65535 ||
    entries_total == 65535 ||
    central_size32 == 0xffffffffU ||
    central_start32 == 0xffffffffU
  if !zip64 {
    if disk != 0 || disk_central != 0 || entries_here != entries_total {
      return (None, Some(Unsupported), "multi-disk-zip")
    }
    let central_start = central_start32.to_int64()
    let central_size = central_size32.to_int64()
    if central_start <= end_offset && central_size == end_offset - central_start {
      return (
        Some({ count: entries_total.to_int64(), central_start, central_size, }),
        None,
        "",
      )
    }
  }
  if end_offset < 20L {
    return (None, Some(Corrupt), "missing-zip64-locator")
  }
  let locator = match
    reader.read_window(end_offset - 20L, 20, "zip-central-directory") {
    Ok(bytes) => bytes
    BudgetExceeded => return (None, Some(Incomplete), "probe-budget-exceeded")
    Truncated => return (None, Some(Corrupt), "missing-zip64-locator")
  }
  if u32_le(locator, 0) != 0x07064b50U {
    return (None, Some(Corrupt), "missing-zip64-locator")
  }
  if u32_le(locator, 4) != 0U || u32_le(locator, 16) != 1U {
    return (None, Some(Unsupported), "multi-disk-zip")
  }
  guard u64_le_nonneg(locator, 8) is Some(record_at) else {
    return (None, Some(Corrupt), "invalid-zip64-record")
  }
  let record = match
    reader.read_window(record_at, 56, "zip-central-directory") {
    Ok(bytes) => bytes
    BudgetExceeded => return (None, Some(Incomplete), "probe-budget-exceeded")
    Truncated => return (None, Some(Corrupt), "invalid-zip64-record")
  }
  if u32_le(record, 0) != 0x06064b50U ||
    u32_le(record, 16) != 0U ||
    u32_le(record, 20) != 0U {
    return (None, Some(Corrupt), "invalid-zip64-record")
  }
  guard u64_le_nonneg(record, 32) is Some(count) &&
    u64_le_nonneg(record, 40) is Some(central_size) &&
    u64_le_nonneg(record, 48) is Some(central_start) else {
    return (None, Some(Corrupt), "invalid-zip64-record")
  }
  if central_start > record_at || central_size != record_at - central_start {
    return (None, Some(Corrupt), "invalid-central-directory")
  }
  (Some({ count, central_start, central_size, }), None, "")
}

///|
fn parse_central_directory(
  central : BytesView,
  count : Int64,
  central_start : Int64,
) -> Result[(Map[String, ZipEntry], Map[String, String]), (String, String)] {
  let entries : Map[String, ZipEntry] = Map([])
  let lower_names : Map[String, String] = Map([])
  let central_len = central.length()
  let mut cursor = 0
  let mut index = 0L
  while index < count {
    if central_len - cursor < 46 || u32_le(central, cursor) != 0x02014b50U {
      return Err(
        ("malformed-central-directory", "Malformed ZIP central directory entry"),
      )
    }
    let version_made_by = u16_le(central, cursor + 4)
    let flags = u16_le(central, cursor + 8)
    let compression = u16_le(central, cursor + 10)
    let crc = u32_le(central, cursor + 16)
    let compressed32 = u32_le(central, cursor + 20)
    let decoded32 = u32_le(central, cursor + 24)
    let name_size = u16_le(central, cursor + 28)
    let extra_size = u16_le(central, cursor + 30)
    let comment_size = u16_le(central, cursor + 32)
    let disk_start = u16_le(central, cursor + 34)
    let external_attrs = u32_le(central, cursor + 38)
    let offset32 = u32_le(central, cursor + 42)
    let record_size = 46 + name_size + extra_size + comment_size
    if record_size > central_len - cursor || disk_start != 0 {
      return Err(
        ("malformed-central-directory", "Invalid ZIP central directory record"),
      )
    }
    if version_made_by >> 8 == 3 &&
      ((external_attrs >> 16) & 0o170000U) == 0o120000U {
      return Err(("zip-symlink-entry", "ZIP archive contains a symlink entry"))
    }
    let extra = zip64_extra_slice(central, cursor + 46 + name_size, extra_size)
    guard resolve_zip64_entry_sizes(compressed32, decoded32, offset32, extra)
      is Some((compressed, decoded, local_offset)) else {
      return Err(("malformed-central-directory", "Invalid ZIP64 entry sizes"))
    }
    let encoded_name = central[cursor + 46:cursor + 46 + name_size]
    let name = @utf8.decode(encoded_name) catch {
      _ =>
        return Err(
          ("malformed-central-directory", "Invalid UTF-8 ZIP entry name"),
        )
    }
    if !is_safe_zip_path(name) {
      return Err(("zip-path-traversal", "ZIP entry path escapes package root"))
    }
    if local_offset < 0L || local_offset > central_start - 30L {
      return Err(
        ("malformed-central-directory", "ZIP entry offset out of bounds"),
      )
    }
    let lower = name.to_lower()
    if entries.contains(name) ||
      (!name.has_suffix("/") && lower_names.contains(lower)) {
      return Err(
        ("duplicate-zip-entry", "ZIP archive contains duplicate entry paths"),
      )
    }
    entries[name] = {
      name,
      flags,
      compression,
      crc,
      compressed,
      decoded,
      local_offset,
    }
    lower_names[lower] = name
    cursor += record_size
    index += 1L
  }
  if cursor != central_len {
    return Err(
      ("malformed-central-directory", "Trailing bytes in ZIP central directory"),
    )
  }
  Ok((entries, lower_names))
}

///|
fn zip_entry_cache_key(entry : ZipEntry) -> String {
  entry.name +
  "@" +
  entry.local_offset.to_string() +
  ":" +
  entry.compressed.to_string() +
  ":" +
  entry.decoded.to_string() +
  ":" +
  entry.crc.to_string()
}

///|
fn read_zip_entry(
  reader : ProbeReader,
  entry : ZipEntry,
  central_start : Int64,
) -> EntryReadResult raise @failure.Failure {
  let cache_key = zip_entry_cache_key(entry)
  if reader.cache is Some(cache) &&
    cache.inflated_entries.get(cache_key) is Some(cached) {
    return Ok(cached)
  }
  if (entry.flags & 1) != 0 {
    return EncryptedEntry
  }
  if entry.compression != 0 && entry.compression != 8 {
    return UnsupportedCompression
  }
  if entry.compression == 0 && entry.compressed != entry.decoded {
    return Corrupt("stored-size-mismatch")
  }
  let remaining_inflate = reader.remaining_inflate()
  if entry.decoded < 0L || entry.decoded > remaining_inflate.to_int64() {
    reader.add_missing(entry.name)
    return BudgetExceeded
  }
  let lh = match reader.read_window(entry.local_offset, 30, entry.name) {
    Ok(bytes) => bytes
    BudgetExceeded => return BudgetExceeded
    Truncated => return Corrupt("truncated-local-header")
  }
  if u32_le(lh, 0) != 0x04034b50U {
    return Corrupt("invalid-local-header")
  }
  let local_name_size = u16_le(lh, 26)
  let local_extra_size = u16_le(lh, 28)
  let payload_offset = entry.local_offset +
    30L +
    local_name_size.to_int64() +
    local_extra_size.to_int64()
  if entry.compressed < 0L ||
    payload_offset > central_start ||
    entry.compressed > central_start - payload_offset ||
    entry.compressed > 2147483647L {
    return Corrupt("invalid-zip-entry-range")
  }
  let payload = match
    reader.read_window(payload_offset, entry.compressed.to_int(), entry.name) {
    Ok(bytes) => bytes
    BudgetExceeded => return BudgetExceeded
    Truncated => return Corrupt("truncated-zip-entry")
  }
  if entry.compression == 0 {
    let decoded = payload.to_owned()
    if @checksum.crc32(decoded) != entry.crc {
      return Corrupt("crc-mismatch")
    }
    reader.metadata_inflated_bytes += decoded.length()
    if reader.cache is Some(cache) {
      cache.metadata_inflated_bytes = reader.metadata_inflated_bytes
      cache.inflated_entries[cache_key] = decoded
    }
    return Ok(decoded)
  }
  let expected_len = entry.decoded.to_int()
  let output = FixedArray::make(expected_len, b'\x00')
  let inflater = @flate.Inflater()
  let scratch = FixedArray::make(expected_len.min(32768).max(1), b'\x00')
  let mut written = 0
  let mut consumed = 0
  for ;; {
    let status = inflater.step_into(payload[consumed:], scratch, end=true) catch {
      @flate.InflateError(_, _) => return Corrupt("inflate-error")
    }
    let produced = inflater.last_produced()
    if produced > remaining_inflate - written {
      reader.add_missing(entry.name)
      return BudgetExceeded
    }
    if produced > expected_len - written {
      return Corrupt("entry-size-mismatch")
    }
    if produced > 0 {
      scratch.blit_to(output, len=produced, dst_offset=written)
      written += produced
    }
    match status {
      @flate.Done => break
      @flate.NeedMoreOutput => {
        consumed += inflater.last_consumed()
        continue
      }
      @flate.NeedMoreInput => return Corrupt("truncated-deflate-stream")
    }
  }
  if written != expected_len {
    return Corrupt("entry-size-mismatch")
  }
  let decoded = Bytes::from_array(output)
  if @checksum.crc32(decoded) != entry.crc {
    return Corrupt("crc-mismatch")
  }
  reader.metadata_inflated_bytes += written
  if reader.cache is Some(cache) {
    cache.metadata_inflated_bytes = reader.metadata_inflated_bytes
    cache.inflated_entries[cache_key] = decoded
  }
  Ok(decoded)
}

///|
fn resolve_opc_target(target : String) -> String? {
  let clean = if target.has_prefix("/") { target[1:] } else { target[:] }
  let parts : Array[String] = []
  for seg in clean.split("/") {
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
fn is_office_doc_rel(kind : String) -> Bool {
  kind ==
  "http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" ||
  kind ==
  "http://purl.oclc.org/ooxml/officeDocument/relationships/officeDocument"
}

///|
fn is_core_props_rel(kind : String) -> Bool {
  kind ==
  "http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties"
}

///|
fn is_app_props_rel(kind : String) -> Bool {
  kind ==
  "http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties" ||
  kind ==
  "http://purl.oclc.org/ooxml/officeDocument/relationships/extendedProperties"
}

///|
fn extension_of_part(name : String) -> String {
  let slash_pos = name.rev_find("/")
  let leaf = match slash_pos {
    Some(idx) => name[idx + 1:].to_owned()
    None => name
  }
  match leaf.rev_find(".") {
    Some(dot) => leaf[dot + 1:].to_lower().to_owned()
    None => ""
  }
}

///|
fn parse_core_props(
  bytes : Bytes,
  part : String,
  limit : Int64,
) -> ProbeMetadata? {
  let doc = @xml.Document::parse(bytes, part, 64, limit) catch {
    _ => return None
  }
  let mut title : MetadataField? = None
  let mut author : MetadataField? = None
  let mut subject : MetadataField? = None
  let mut created : MetadataField? = None
  let mut modified : MetadataField? = None
  for node in doc.nodes() {
    if node.parent != 0 {
      continue
    }
    let text = node.text.trim(chars=" \t\r\n").to_owned()
    if text.is_empty() {
      continue
    }
    match node.name {
      "title" => title = Some({ value: text, source: "package-property", })
      "creator" => author = Some({ value: text, source: "package-property", })
      "subject" => subject = Some({ value: text, source: "package-property", })
      "created" => created = Some({ value: text, source: "package-property", })
      "modified" =>
        modified = Some({ value: text, source: "package-property", })
      _ => ()
    }
  }
  Some({ ..ProbeMetadata::empty(), title, author, subject, created, modified, })
}

///|
fn merge_app_props(
  base : ProbeMetadata,
  bytes : Bytes,
  part : String,
  limit : Int64,
) -> ProbeMetadata {
  let doc = @xml.Document::parse(bytes, part, 64, limit) catch {
    _ => return base
  }
  let mut creator = base.creator
  let mut application = base.application
  let mut reported_pages = base.reported_pages
  let mut reported_slides = base.reported_slides
  for node in doc.nodes() {
    if node.parent != 0 {
      continue
    }
    let text = node.text.trim(chars=" \t\r\n").to_owned()
    if text.is_empty() {
      continue
    }
    match node.name {
      "Application" => {
        application = Some({ value: text, source: "package-property", })
        if creator is None {
          creator = Some({ value: text, source: "package-property", })
        }
      }
      "Pages" =>
        reported_pages = Some({ value: text, source: "package-property", })
      "Slides" =>
        reported_slides = Some({ value: text, source: "package-property", })
      _ => ()
    }
  }
  { ..base, creator, application, reported_pages, reported_slides, }
}

///|
fn fail_zip(
  reader : ProbeReader,
  status : ProbeStatus,
  code : String,
  part : String,
  message : String,
  encrypted~ : Bool? = None,
) -> ProbeReport {
  let severity = match status {
    Incomplete => "warning"
    Unsupported | Encrypted => "info"
    _ => "error"
  }
  let action = match status {
    Incomplete => "increase-budget"
    Encrypted => "decrypt"
    _ => "reject"
  }
  reader.add_diagnostic(code, severity, part, message, action)
  reader.report(Unknown, status, encrypted, "zip", ProbeMetadata::empty())
}

///|
fn report_entry_read_failure(
  reader : ProbeReader,
  res_status : EntryReadResult,
  part : String,
) -> ProbeReport {
  match res_status {
    BudgetExceeded =>
      fail_zip(
        reader,
        Incomplete,
        "probe-budget-exceeded",
        part,
        "Probe budget exceeded while reading OOXML metadata entry",
      )
    EncryptedEntry => {
      reader.add_risk(
        "write-blocked", part, "Encrypted ZIP entry cannot be read without credentials",
      )
      fail_zip(
        reader,
        Encrypted,
        "encrypted-zip-entry",
        part,
        "ZIP metadata entry is encrypted",
        encrypted=Some(true),
      )
    }
    UnsupportedCompression =>
      fail_zip(
        reader,
        Unsupported,
        "unsupported-zip-compression",
        part,
        "ZIP entry uses an unsupported compression method",
        encrypted=Some(false),
      )
    Corrupt(code) =>
      fail_zip(reader, Corrupt, code, part, "Corrupt ZIP entry payload")
    Ok(_) =>
      fail_zip(
        reader,
        Corrupt,
        "corrupt-zip-entry",
        part,
        "Corrupt ZIP entry payload",
      )
  }
}

///|
fn probe_ooxml(
  reader : ProbeReader,
  hint : ProbeHint,
) -> ProbeReport raise @failure.Failure {
  let (end_offset, end_record, eocd_err, eocd_code) = locate_zip_eocd(reader)
  if eocd_err is Some(status) {
    let msg = if status == Incomplete {
      "Read budget exceeded before locating ZIP end-of-central-directory"
    } else {
      "Invalid or truncated ZIP end-of-central-directory"
    }
    return fail_zip(reader, status, eocd_code, "", msg)
  }
  let (dir_opt, dir_err, dir_code) = resolve_zip_directory(
    reader, end_offset, end_record,
  )
  guard dir_opt is Some(dir) else {
    let status = dir_err.unwrap_or(Corrupt)
    let msg = if status == Incomplete {
      "Read budget exceeded while resolving ZIP central directory"
    } else {
      "Invalid ZIP central directory header"
    }
    return fail_zip(reader, status, dir_code, "", msg)
  }
  if dir.central_start < 0L ||
    dir.central_size < 0L ||
    dir.central_start > end_offset ||
    dir.central_size > end_offset - dir.central_start ||
    dir.central_size > 2147483647L {
    return fail_zip(
      reader,
      Corrupt,
      "invalid-central-directory",
      "",
      "ZIP central directory bounds are invalid",
    )
  }
  let central = match
    reader.read_window(
      dir.central_start,
      dir.central_size.to_int(),
      "zip-central-directory",
    ) {
    Ok(bytes) => bytes
    BudgetExceeded =>
      return fail_zip(
        reader,
        Incomplete,
        "probe-budget-exceeded",
        "",
        "Read budget exceeded while reading ZIP central directory",
      )
    Truncated =>
      return fail_zip(
        reader,
        Corrupt,
        "truncated-central-directory",
        "",
        "ZIP central directory is truncated",
      )
  }
  let (entries, lower_names) = match
    parse_central_directory(central, dir.count, dir.central_start) {
    Ok(parsed) => parsed
    Err((code, msg)) => return fail_zip(reader, Corrupt, code, "", msg)
  }
  guard lower_names.get("_rels/.rels") is Some(rels_name) else {
    return probe_non_ooxml_zip(
      reader,
      entries,
      lower_names,
      dir.central_start,
      hint,
    )
  }
  let rels_bytes = match
    read_zip_entry(reader, entries[rels_name], dir.central_start) {
    Ok(bytes) => bytes
    other => return report_entry_read_failure(reader, other, rels_name)
  }
  let inflate_limit = reader.budget.max_metadata_inflate_bytes.to_int64()
  let rels_doc = @xml.Document::parse(rels_bytes, rels_name, 64, inflate_limit) catch {
    _ =>
      return fail_zip(
        reader,
        Corrupt,
        "malformed-ooxml-metadata",
        rels_name,
        "Malformed _rels/.rels XML",
        encrypted=Some(false),
      )
  }
  let rels_ns = "http://schemas.openxmlformats.org/package/2006/relationships"
  let rel_nodes = rels_doc.nodes()
  if rel_nodes.is_empty() ||
    rel_nodes[0].name != "Relationships" ||
    rel_nodes[0].uri != rels_ns {
    return fail_zip(
      reader,
      Corrupt,
      "malformed-ooxml-metadata",
      rels_name,
      "Invalid _rels/.rels root element",
      encrypted=Some(false),
    )
  }
  let office_targets : Array[String] = []
  let mut core_target : String? = None
  let mut app_target : String? = None
  for node in rel_nodes {
    if node.parent != 0 || node.name != "Relationship" || node.uri != rels_ns {
      continue
    }
    guard node.attribute("Target") is Some(raw_target) else { continue }
    if node.attribute("TargetMode").unwrap_or("Internal") == "External" {
      reader.add_risk(
        "external-resource", rels_name, "Package contains external relationship target (never fetched)",
      )
      continue
    }
    if has_uri_scheme(raw_target) {
      return fail_zip(
        reader,
        Corrupt,
        "implicit-external-reference",
        rels_name,
        "Internal relationship target uses an external URI scheme",
        encrypted=Some(false),
      )
    }
    guard resolve_opc_target(raw_target) is Some(resolved) else {
      return fail_zip(
        reader,
        Corrupt,
        "relationship-path-traversal",
        rels_name,
        "Relationship target escapes package root",
        encrypted=Some(false),
      )
    }
    if resolved.to_lower() == "_rels/.rels" {
      return fail_zip(
        reader,
        Corrupt,
        "cyclic-relationship",
        rels_name,
        "Root relationship points back to _rels/.rels",
        encrypted=Some(false),
      )
    }
    guard node.attribute("Type") is Some(kind) else { continue }
    if is_office_doc_rel(kind) {
      office_targets.push(resolved)
    } else if is_core_props_rel(kind) {
      core_target = Some(resolved)
    } else if is_app_props_rel(kind) {
      app_target = Some(resolved)
    }
  }
  if office_targets.is_empty() {
    return fail_zip(
      reader,
      Unsupported,
      "non-ooxml-zip",
      rels_name,
      "ZIP package has no OOXML officeDocument relationship",
      encrypted=Some(false),
    )
  }
  if office_targets.length() > 1 {
    return fail_zip(
      reader,
      Conflict,
      "multiple-main-parts",
      rels_name,
      "Package declares multiple officeDocument relationships",
      encrypted=Some(false),
    )
  }
  let main_target = office_targets[0]
  guard lower_names.get(main_target.to_lower()) is Some(main_part) else {
    return fail_zip(
      reader,
      Corrupt,
      "missing-main-part",
      main_target,
      "Declared officeDocument target part is missing from ZIP directory",
      encrypted=Some(false),
    )
  }
  guard lower_names.get("[content_types].xml") is Some(ct_name) else {
    return fail_zip(
      reader,
      Corrupt,
      "missing-content-types",
      "[Content_Types].xml",
      "OOXML package is missing [Content_Types].xml",
      encrypted=Some(false),
    )
  }
  let ct_bytes = match
    read_zip_entry(reader, entries[ct_name], dir.central_start) {
    Ok(bytes) => bytes
    other => return report_entry_read_failure(reader, other, ct_name)
  }
  let ct_doc = @xml.Document::parse(ct_bytes, ct_name, 64, inflate_limit) catch {
    _ =>
      return fail_zip(
        reader,
        Corrupt,
        "malformed-ooxml-metadata",
        ct_name,
        "Malformed [Content_Types].xml",
        encrypted=Some(false),
      )
  }
  let ct_ns = "http://schemas.openxmlformats.org/package/2006/content-types"
  let ct_nodes = ct_doc.nodes()
  if ct_nodes.is_empty() ||
    ct_nodes[0].name != "Types" ||
    ct_nodes[0].uri != ct_ns {
    return fail_zip(
      reader,
      Corrupt,
      "malformed-ooxml-metadata",
      ct_name,
      "Invalid [Content_Types].xml root element",
      encrypted=Some(false),
    )
  }
  let defaults : Map[String, String] = Map([])
  let overrides : Map[String, String] = Map([])
  let main_formats : Array[ProbeFormat] = []
  for node in ct_nodes {
    if node.parent != 0 || node.uri != ct_ns {
      continue
    }
    guard node.attribute("ContentType") is Some(ctype) && !ctype.is_empty() else {
      continue
    }
    if node.name == "Default" {
      if node.attribute("Extension") is Some(ext) && !ext.is_empty() {
        defaults[ext.to_lower()] = ctype
      }
    } else if node.name == "Override" {
      if node.attribute("PartName") is Some(part_name) &&
        resolve_opc_target(part_name) is Some(resolved) {
        let lower_part = resolved.to_lower()
        overrides[lower_part] = ctype
        if lower_names.contains(lower_part) &&
          classify_main_content_type(ctype) is Some((fmt, _)) &&
          !main_formats.contains(fmt) {
          main_formats.push(fmt)
        }
      }
    }
  }
  if main_formats.length() > 1 {
    return fail_zip(
      reader,
      Conflict,
      "multiple-main-parts",
      ct_name,
      "Package declares conflicting main parts for multiple Office formats",
      encrypted=Some(false),
    )
  }
  let main_ct = match overrides.get(main_part.to_lower()) {
    Some(value) => Some(value)
    None => defaults.get(extension_of_part(main_part))
  }
  guard main_ct is Some(ctype) &&
    classify_main_content_type(ctype) is Some((format, macro_enabled)) else {
    return fail_zip(
      reader,
      Unsupported,
      "non-ooxml-zip",
      main_part,
      "Main part content type is not a supported Word, Excel, or PowerPoint format",
      encrypted=Some(false),
    )
  }
  let has_vba = lower_names
    .keys()
    .any(k => k == "vbaproject.bin" || k.has_suffix("/vbaproject.bin"))
  let is_macro = macro_enabled || has_vba
  if is_macro {
    reader.add_risk(
      "preserve-only", main_part, "Macro-enabled package parts are preserved without execution",
    )
    reader.add_diagnostic(
      "macro-enabled-ignored", "warning", main_part, "Macro-enabled OOXML content type detected; macros are ignored",
      "preserve",
    )
  }
  let main_rels_part = match main_part.rev_find("/") {
    Some(idx) =>
      main_part[:idx + 1].to_owned() +
      "_rels/" +
      main_part[idx + 1:].to_owned() +
      ".rels"
    None => "_rels/" + main_part + ".rels"
  }
  let visited_rels : Set[String] = Set(["_rels/.rels"])
  if check_rels_entry_safety(
      reader,
      entries,
      lower_names,
      dir.central_start,
      main_part,
      main_rels_part,
      visited_rels,
    )
    is Some(err_report) {
    return err_report
  }
  if format == Vsdx || format == Xlsb {
    reader.add_risk(
      "fidelity-loss", main_part, "External OPC format requires importer conversion with possible fidelity loss",
    )
  }
  let mut metadata = ProbeMetadata::empty()
  let mut metadata_incomplete = false
  let core_key = core_target.unwrap_or("docProps/core.xml").to_lower()
  if lower_names.get(core_key) is Some(actual_core) {
    match read_zip_entry(reader, entries[actual_core], dir.central_start) {
      Ok(bytes) =>
        if parse_core_props(bytes, actual_core, inflate_limit) is Some(parsed) {
          metadata = parsed
        }
      BudgetExceeded => {
        reader.add_missing(actual_core)
        reader.add_diagnostic(
          "probe-budget-exceeded", "warning", actual_core, "Probe budget exceeded while reading OOXML metadata entry",
          "increase-budget",
        )
        metadata_incomplete = true
      }
      _ => ()
    }
  }
  let app_key = app_target.unwrap_or("docProps/app.xml").to_lower()
  if lower_names.get(app_key) is Some(actual_app) {
    match read_zip_entry(reader, entries[actual_app], dir.central_start) {
      Ok(bytes) =>
        metadata = merge_app_props(metadata, bytes, actual_app, inflate_limit)
      BudgetExceeded => {
        reader.add_missing(actual_app)
        reader.add_diagnostic(
          "probe-budget-exceeded", "warning", actual_app, "Probe budget exceeded while reading OOXML metadata entry",
          "increase-budget",
        )
        metadata_incomplete = true
      }
      _ => ()
    }
  }
  reader.report(
    format,
    if metadata_incomplete {
      Incomplete
    } else {
      Ok
    },
    Some(false),
    "zip",
    metadata,
    macro_enabled=is_macro,
  )
}
