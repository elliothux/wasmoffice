///|
fn ole_stream_name_equals(
  dir_sector : BytesView,
  entry_offset : Int32,
  ascii_name : BytesView,
) -> Bool {
  let name_bytes = u16_le(dir_sector, entry_offset + 64)
  let count = ascii_name.length()
  if name_bytes != (count + 1) * 2 {
    return false
  }
  if u16_le(dir_sector, entry_offset + count * 2) != 0 {
    return false
  }
  for i in 0..<count {
    if u16_le(dir_sector, entry_offset + i * 2) != ascii_name[i].to_int() {
      return false
    }
  }
  true
}

///|
fn ole_read_sector(
  reader : ProbeReader,
  sector_id : Int32,
  sector_size : Int32,
  item : String,
) -> ProbeRead raise @failure.Failure {
  if sector_id < 0 {
    return Truncated
  }
  let offset = (sector_id.to_int64() + 1L) * sector_size.to_int64()
  reader.read(offset, sector_size, item)
}

///|
fn ole_fat_sector_id(
  reader : ProbeReader,
  header : BytesView,
  sector_size : Int32,
  fat_index : Int32,
  first_difat : Int32,
  difat_count : Int32,
  difat_cache : Map[Int32, BytesView],
) -> (Int32?, ProbeStatus?, String) raise @failure.Failure {
  if fat_index < 0 {
    return (None, Some(Corrupt), "malformed-ole-fat")
  }
  if fat_index < 109 {
    return (Some(i32_le(header, 76 + fat_index * 4)), None, "")
  }
  let per_difat = sector_size / 4 - 1
  if per_difat <= 0 {
    return (None, Some(Corrupt), "malformed-ole-fat")
  }
  let mut remaining = fat_index - 109
  let mut difat_sector = first_difat
  let visited : Set[Int32] = Set([])
  let mut step = 0
  while step < difat_count {
    if difat_sector < 0 || visited.contains(difat_sector) {
      return (None, Some(Corrupt), "malformed-ole-difat")
    }
    visited.insert(difat_sector)
    let buf = match difat_cache.get(difat_sector) {
      Some(cached) => cached
      None =>
        match ole_read_sector(reader, difat_sector, sector_size, "ole-fat") {
          Ok(bytes) => {
            difat_cache[difat_sector] = bytes
            bytes
          }
          BudgetExceeded =>
            return (None, Some(Incomplete), "probe-budget-exceeded")
          Truncated => return (None, Some(Corrupt), "truncated-ole-difat")
        }
    }
    if remaining < per_difat {
      return (Some(i32_le(buf, remaining * 4)), None, "")
    }
    remaining -= per_difat
    difat_sector = i32_le(buf, sector_size - 4)
    step += 1
  }
  (None, Some(Corrupt), "malformed-ole-difat")
}

///|
fn ole_next_sector(
  reader : ProbeReader,
  header : BytesView,
  sector_size : Int32,
  sector_id : Int32,
  first_difat : Int32,
  difat_count : Int32,
  fat_cache : Map[Int32, BytesView],
  difat_cache : Map[Int32, BytesView],
) -> (Int32?, ProbeStatus?, String) raise @failure.Failure {
  let per_fat = sector_size / 4
  let fat_index = sector_id / per_fat
  let fat_slot = sector_id % per_fat
  let (fat_sector_opt, err_status, err_code) = ole_fat_sector_id(
    reader, header, sector_size, fat_index, first_difat, difat_count, difat_cache,
  )
  guard fat_sector_opt is Some(fat_sector) else {
    return (None, err_status, err_code)
  }
  if fat_sector < 0 {
    return (None, Some(Corrupt), "malformed-ole-fat")
  }
  let fat_buf = match fat_cache.get(fat_sector) {
    Some(cached) => cached
    None =>
      match ole_read_sector(reader, fat_sector, sector_size, "ole-fat") {
        Ok(bytes) => {
          fat_cache[fat_sector] = bytes
          bytes
        }
        BudgetExceeded =>
          return (None, Some(Incomplete), "probe-budget-exceeded")
        Truncated => return (None, Some(Corrupt), "truncated-ole-fat")
      }
  }
  (Some(i32_le(fat_buf, fat_slot * 4)), None, "")
}

///|
fn probe_ole(
  reader : ProbeReader,
  header : BytesView,
) -> ProbeReport raise @failure.Failure {
  if reader.size < 512L || header.length() < 512 {
    reader.add_diagnostic(
      "truncated-ole-header", "error", "", "OLE compound file header is truncated",
      "reject",
    )
    return reader.report(Unknown, Corrupt, None, "ole", ProbeMetadata::empty())
  }
  let version = u16_le(header, 26)
  let byte_order = u16_le(header, 28)
  let shift = u16_le(header, 30)
  let mini_shift = u16_le(header, 32)
  let fat_count = i32_le(header, 44)
  let first_dir_sector = i32_le(header, 48)
  let mini_cutoff = u32_le(header, 56)
  let first_difat = i32_le(header, 68)
  let difat_count = i32_le(header, 72)
  let valid_version = (version == 3 && shift == 9) ||
    (version == 4 && shift == 12)
  if !valid_version ||
    byte_order != 0xfffe ||
    mini_shift != 6 ||
    mini_cutoff != 4096U ||
    fat_count <= 0 ||
    first_dir_sector < 0 ||
    difat_count < 0 {
    reader.add_diagnostic(
      "malformed-ole-header", "error", "", "Invalid OLE compound file header", "reject",
    )
    return reader.report(Unknown, Corrupt, None, "ole", ProbeMetadata::empty())
  }
  let sector_size = 1 << shift
  let entries_per_sector = sector_size / 128
  let fat_cache : Map[Int32, BytesView] = Map([])
  let difat_cache : Map[Int32, BytesView] = Map([])
  let visited_dir : Set[Int32] = Set([])
  let mut has_encryption_info = false
  let mut has_encrypted_package = false
  let mut has_word = false
  let mut has_xls = false
  let mut has_ppt = false
  let mut has_hwp_header = false
  let mut has_hwp_summary = false
  let mut has_hwp_body = false
  let mut has_msg = false
  let mut has_macro = false
  let mut entry_count = 0
  let max_entries = 4096
  let mut dir_sector = first_dir_sector
  let mut is_first_sector = true
  for ;; {
    if dir_sector < 0 || visited_dir.contains(dir_sector) {
      reader.add_diagnostic(
        "malformed-ole-directory", "error", "", "Invalid OLE directory sector chain",
        "reject",
      )
      return reader.report(
        Unknown,
        Corrupt,
        None,
        "ole",
        ProbeMetadata::empty(),
      )
    }
    visited_dir.insert(dir_sector)
    let sector_bytes = match
      ole_read_sector(reader, dir_sector, sector_size, "ole-directory") {
      Ok(bytes) => bytes
      BudgetExceeded => {
        reader.add_diagnostic(
          "probe-budget-exceeded", "warning", "", "Read budget exceeded while inspecting OLE directory",
          "increase-budget",
        )
        return reader.report(
          Unknown,
          Incomplete,
          None,
          "ole",
          ProbeMetadata::empty(),
        )
      }
      Truncated => {
        reader.add_diagnostic(
          "truncated-ole-directory", "error", "", "OLE directory sector is truncated",
          "reject",
        )
        return reader.report(
          Unknown,
          Corrupt,
          None,
          "ole",
          ProbeMetadata::empty(),
        )
      }
    }
    if is_first_sector && sector_bytes[66] != b'\x05' {
      reader.add_diagnostic(
        "malformed-ole-directory", "error", "", "Missing OLE root directory entry",
        "reject",
      )
      return reader.report(
        Unknown,
        Corrupt,
        None,
        "ole",
        ProbeMetadata::empty(),
      )
    }
    is_first_sector = false
    for idx in 0..<entries_per_sector {
      let entry_offset = idx * 128
      let obj_type = sector_bytes[entry_offset + 66]
      if obj_type != b'\x01' && obj_type != b'\x02' {
        continue
      }
      entry_count += 1
      if entry_count > max_entries {
        reader.add_diagnostic(
          "probe-budget-exceeded", "warning", "", "OLE directory entry budget exceeded",
          "increase-budget",
        )
        return reader.report(
          Unknown,
          Incomplete,
          None,
          "ole",
          ProbeMetadata::empty(),
        )
      }
      if obj_type == b'\x01' {
        if ole_stream_name_equals(sector_bytes, entry_offset, b"BodyText") {
          has_hwp_body = true
        } else if ole_stream_name_equals(sector_bytes, entry_offset, b"Macros") ||
          ole_stream_name_equals(
            sector_bytes, entry_offset, b"_VBA_PROJECT_CUR",
          ) {
          has_macro = true
        }
        continue
      }
      if ole_stream_name_equals(sector_bytes, entry_offset, b"EncryptionInfo") {
        has_encryption_info = true
      } else if ole_stream_name_equals(
          sector_bytes, entry_offset, b"EncryptedPackage",
        ) {
        has_encrypted_package = true
      } else if ole_stream_name_equals(
          sector_bytes, entry_offset, b"WordDocument",
        ) {
        has_word = true
      } else if ole_stream_name_equals(sector_bytes, entry_offset, b"Workbook") ||
        ole_stream_name_equals(sector_bytes, entry_offset, b"Book") {
        has_xls = true
      } else if ole_stream_name_equals(
          sector_bytes, entry_offset, b"PowerPoint Document",
        ) ||
        ole_stream_name_equals(sector_bytes, entry_offset, b"Current User") {
        has_ppt = true
      } else if ole_stream_name_equals(
          sector_bytes, entry_offset, b"FileHeader",
        ) {
        has_hwp_header = true
      } else if ole_stream_name_equals(
          sector_bytes, entry_offset, b"HwpSummaryInformation",
        ) {
        has_hwp_summary = true
      } else if ole_stream_name_equals(
          sector_bytes, entry_offset, b"__properties_version1.0",
        ) ||
        ole_stream_name_equals(
          sector_bytes, entry_offset, b"__substg1.0_0037001F",
        ) ||
        ole_stream_name_equals(
          sector_bytes, entry_offset, b"__substg1.0_0037001E",
        ) {
        has_msg = true
      }
    }
    if has_encryption_info && has_encrypted_package {
      break
    }
    let (next_opt, err_status, err_code) = ole_next_sector(
      reader, header, sector_size, dir_sector, first_difat, difat_count, fat_cache,
      difat_cache,
    )
    match next_opt {
      Some(-2) => break // ENDOFCHAIN
      Some(next) => dir_sector = next
      None => {
        let status = err_status.unwrap_or(Corrupt)
        reader.add_diagnostic(
          err_code,
          if status == Incomplete {
            "warning"
          } else {
            "error"
          },
          "",
          if status == Incomplete {
            "Read budget exceeded while walking OLE directory chain"
          } else {
            "Corrupt OLE allocation table"
          },
          if status == Incomplete {
            "increase-budget"
          } else {
            "reject"
          },
        )
        return reader.report(
          Unknown,
          status,
          None,
          "ole",
          ProbeMetadata::empty(),
        )
      }
    }
  }
  if has_encryption_info && has_encrypted_package {
    reader.add_risk(
      "write-blocked", "", "Encrypted Office package requires decryption before editing",
    )
    reader.add_diagnostic(
      "encrypted-office-container", "info", "", "OLE compound container holds EncryptionInfo and EncryptedPackage streams",
      "decrypt",
    )
    return reader.report(
      Unknown,
      Encrypted,
      Some(true),
      "ole",
      ProbeMetadata::empty(),
    )
  }
  if has_encryption_info || has_encrypted_package {
    reader.add_diagnostic(
      "incomplete-encrypted-ole", "error", "", "OLE container is missing one of EncryptionInfo or EncryptedPackage",
      "reject",
    )
    return reader.report(Unknown, Corrupt, None, "ole", ProbeMetadata::empty())
  }
  let detected = if has_word {
    Some(Doc)
  } else if has_xls {
    Some(Xls)
  } else if has_ppt {
    Some(Ppt)
  } else if has_hwp_header && (has_hwp_body || has_hwp_summary) {
    Some(Hwp)
  } else if has_msg {
    Some(Msg)
  } else {
    None
  }
  if detected is Some(fmt) {
    if has_macro {
      reader.add_risk(
        "macro-ignored", "", "Legacy OLE macros are reported for diagnostics only and never executed",
      )
      reader.add_diagnostic(
        "macro-enabled-ignored", "warning", "", "OLE container includes macro storage; macros are ignored",
        "preserve",
      )
    }
    reader.add_risk(
      "fidelity-loss", "", "Legacy binary OLE format requires external importer conversion with possible layout fidelity loss",
    )
    reader.add_diagnostic(
      "legacy-ole-format", "info", "", "Legacy binary OLE compound document requires legacy importer",
      "import",
    )
    return reader.report(
      fmt,
      Ok,
      Some(false),
      "ole",
      ProbeMetadata::empty(),
      macro_enabled=has_macro,
    )
  }
  reader.add_diagnostic(
    "legacy-ole-format", "info", "", "Legacy binary OLE compound document is unsupported",
    "convert-or-reject",
  )
  reader.report(
    Unknown,
    Unsupported,
    Some(false),
    "ole",
    ProbeMetadata::empty(),
  )
}
