///|
fn put_i32_le(buf : FixedArray[Byte], offset : Int32, value : Int32) -> Unit {
  put32(buf, offset, value.reinterpret_as_uint())
}

///|
fn write_ole_name(
  buf : FixedArray[Byte],
  entry_offset : Int32,
  name : String,
) -> Unit {
  for i = 0; i < name.length(); i = i + 1 {
    put16(buf, entry_offset + i * 2, name[i].to_int())
  }
  put16(buf, entry_offset + name.length() * 2, 0)
  put16(buf, entry_offset + 64, (name.length() + 1) * 2)
}

///|
fn make_ole_fixture(
  include_storage~ : Bool = true,
  include_large~ : Bool = true,
  encrypted~ : Bool = false,
  missing_half~ : Bool = false,
  loop_fat~ : Bool = false,
  duplicate_name~ : Bool = false,
) -> Bytes {
  // v3 compound file, 512-byte sectors.
  // Sector layout:
  //   0: FAT
  //   1: Directory (4 entries per sector; use 2 sectors = 1 & 2)
  //   2: Directory continuation
  //   3: MiniFAT
  //   4: Root mini-stream (holds mini streams up to 512 bytes)
  //   5..13: Large stream (9 sectors = 4608 bytes >= 4096)
  let sector_size = 512
  let total_sectors = 14
  let buf = FixedArray::make((total_sectors + 1) * sector_size, b'\x00')
  let sig : Bytes = b"\xd0\xcf\x11\xe0\xa1\xb1\x1a\xe1"
  buf.blit_from_bytesview(0, sig[:])
  put16(buf, 26, 3)
  put16(buf, 28, 0xfffe)
  put16(buf, 30, 9)
  put16(buf, 32, 6)
  put32(buf, 44, 1U) // fat_count
  put32(buf, 48, 1U) // first_dir_sector
  put32(buf, 56, 4096U) // mini cutoff
  put32(buf, 60, 3U) // first_minifat_sector
  put32(buf, 64, 1U) // minifat_count
  put_i32_le(buf, 68, -2) // first_difat = ENDOFCHAIN
  put32(buf, 72, 0U) // difat_count
  put32(buf, 76, 0U) // DIFAT[0] = sector 0
  for i in 1..<109 {
    put_i32_le(buf, 76 + i * 4, -1)
  }
  // FAT (sector 0)
  let fat_base = sector_size
  for i in 0..<128 {
    put_i32_le(buf, fat_base + i * 4, -1)
  }
  put_i32_le(buf, fat_base + 0 * 4, -3) // FATSECT
  put_i32_le(buf, fat_base + 1 * 4, 2) // dir 1 -> dir 2
  put_i32_le(buf, fat_base + 2 * 4, if loop_fat { 1 } else { -2 })
  put_i32_le(buf, fat_base + 3 * 4, -2) // MiniFAT
  put_i32_le(buf, fat_base + 4 * 4, -2) // Root mini-stream
  for s in 5..<13 {
    put_i32_le(buf, fat_base + s * 4, s + 1)
  }
  put_i32_le(buf, fat_base + 13 * 4, -2)
  // MiniFAT (sector 3): mini-sector 0 -> 1 -> -2, mini-sector 2 -> -2
  let mfat_base = (3 + 1) * sector_size
  for i in 0..<128 {
    put_i32_le(buf, mfat_base + i * 4, -1)
  }
  put_i32_le(buf, mfat_base + 0 * 4, 1)
  put_i32_le(buf, mfat_base + 1 * 4, -2)
  put_i32_le(buf, mfat_base + 2 * 4, -2)
  // Mini-stream payload (sector 4)
  let mini_base = (4 + 1) * sector_size
  let mini_payload = b"hello-mini-stream-payload-0123456789abcdefghijklmnopqrstuvwxyz!!OK"
  buf.blit_from_bytesview(mini_base, mini_payload[:])
  let enc_info = b"ENC-INFO"
  buf.blit_from_bytesview(mini_base + 128, enc_info[:])
  // Large stream payload (sectors 5..13, 4608 bytes)
  let large_base = (5 + 1) * sector_size
  for i in 0..<4608 {
    buf[large_base + i] = ((i * 7 + 3) & 0xff).to_byte()
  }
  // Directory sector 1 (entries 0..3) and sector 2 (entries 4..7)
  let dir = (1 + 1) * sector_size
  let dir2 = (2 + 1) * sector_size
  let entry_off = (id : Int32) => {
    if id < 4 {
      dir + id * 128
    } else {
      dir2 + (id - 4) * 128
    }
  }
  let init_empty_links = (off : Int32) => {
    put_i32_le(buf, off + 68, -1)
    put_i32_le(buf, off + 72, -1)
    put_i32_le(buf, off + 76, -1)
  }
  for id in 0..<8 {
    init_empty_links(entry_off(id))
  }
  // Entry 0: Root Entry
  write_ole_name(buf, entry_off(0), "Root Entry")
  buf[entry_off(0) + 66] = b'\x05'
  put_i32_le(buf, entry_off(0) + 76, 1) // child = 1
  put_i32_le(buf, entry_off(0) + 116, 4) // root mini-stream starts at sector 4
  put32(buf, entry_off(0) + 120, 512U) // root mini-stream size
  if encrypted {
    write_ole_name(buf, entry_off(1), "EncryptionInfo")
    buf[entry_off(1) + 66] = b'\x02'
    if !missing_half {
      put_i32_le(buf, entry_off(1) + 72, 2)
    }
    put_i32_le(buf, entry_off(1) + 116, 2)
    put32(buf, entry_off(1) + 120, enc_info.length().reinterpret_as_uint())
    if !missing_half {
      write_ole_name(buf, entry_off(2), "EncryptedPackage")
      buf[entry_off(2) + 66] = b'\x02'
      put_i32_le(buf, entry_off(2) + 116, 5)
      put32(buf, entry_off(2) + 120, 4608U)
    }
    return Bytes::from_array(buf)
  }
  // Entry 1: MiniStream (or duplicate check)
  write_ole_name(buf, entry_off(1), "MiniA")
  buf[entry_off(1) + 66] = b'\x02'
  put_i32_le(buf, entry_off(1) + 68, if include_large { 2 } else { -1 })
  put_i32_le(buf, entry_off(1) + 72, if include_storage { 3 } else { -1 })
  put_i32_le(buf, entry_off(1) + 116, 0)
  put32(buf, entry_off(1) + 120, mini_payload.length().reinterpret_as_uint())
  if include_large {
    write_ole_name(
      buf,
      entry_off(2),
      if duplicate_name {
        "minia"
      } else {
        "LargeB"
      },
    )
    buf[entry_off(2) + 66] = b'\x02'
    put_i32_le(buf, entry_off(2) + 116, 5)
    put32(buf, entry_off(2) + 120, 4608U)
  }
  if include_storage {
    write_ole_name(buf, entry_off(3), "Sub")
    buf[entry_off(3) + 66] = b'\x01'
    put_i32_le(buf, entry_off(3) + 76, 4) // child = 4
    write_ole_name(buf, entry_off(4), "Child")
    buf[entry_off(4) + 66] = b'\x02'
    put_i32_le(buf, entry_off(4) + 116, 2)
    put32(buf, entry_off(4) + 120, enc_info.length().reinterpret_as_uint())
  }
  Bytes::from_array(buf)
}

///|
test "CompoundDocument enumerates nested storages and reads MiniFAT and FAT streams" {
  let bytes = make_ole_fixture()
  let doc = CompoundDocument::open(bytes, Budget::default())
  let paths = doc.entries().iter().map(e => e.path).collect()
  assert_true(paths.contains("MiniA"))
  assert_true(paths.contains("LargeB"))
  assert_true(paths.contains("Sub"))
  assert_true(paths.contains("Sub/Child"))
  assert_true(doc.has_stream("Sub/Child"))
  assert_true(!doc.has_stream("Sub"))
  assert_true(doc.find_ci("sub/child") is Some(_))
  let mini = doc.read_stream("MiniA")
  assert_eq(
    mini, b"hello-mini-stream-payload-0123456789abcdefghijklmnopqrstuvwxyz!!OK",
  )
  // Repeated read returns cached bytes cleanly without sector-reuse errors.
  assert_eq(doc.read_stream("MiniA"), mini)
  let child = doc.read_stream("Sub/Child")
  assert_eq(child, b"ENC-INFO")
  let large = doc.read_stream("LargeB")
  assert_eq(large.length(), 4608)
  assert_eq(large[0], 3)
  assert_eq(large[100], ((100 * 7 + 3) & 0xff).to_byte())
}

///|
test "CompoundDocument rejects sector loops, duplicates, and budget overflows" {
  let looped = try {
    ignore(
      CompoundDocument::open(make_ole_fixture(loop_fat=true), Budget::default()),
    )
    false
  } catch {
    @failure.Failure(code="malformed-package", ..) => true
    _ => false
  }
  assert_true(looped)

  let dup = try {
    ignore(
      CompoundDocument::open(
        make_ole_fixture(duplicate_name=true),
        Budget::default(),
      ),
    )
    false
  } catch {
    @failure.Failure(code="malformed-package", ..) => true
    _ => false
  }
  assert_true(dup)

  let tight_entries = { ..Budget::default(), entries: 2, }
  let over_entries = try {
    ignore(CompoundDocument::open(make_ole_fixture(), tight_entries))
    false
  } catch {
    @failure.Failure(code="limit-exceeded", ..) => true
    _ => false
  }
  assert_true(over_entries)

  let tight_total = { ..Budget::default(), total_bytes: 100L, }
  let doc = CompoundDocument::open(make_ole_fixture(), tight_total)
  let over_total = try {
    ignore(doc.read_stream("LargeB"))
    false
  } catch {
    @failure.Failure(code="limit-exceeded", ..) => true
    _ => false
  }
  assert_true(over_total)
}

///|
test "encrypted_office_streams reuses CompoundDocument for mini and FAT streams" {
  let enc = make_ole_fixture(encrypted=true)
  guard encrypted_office_streams(enc, Budget::default()) is Some((info, pkg)) else {
    fail("expected encrypted streams")
  }
  assert_eq(info, b"ENC-INFO")
  assert_eq(pkg.length(), 4608)
  assert_true(
    encrypted_office_streams(make_ole_fixture(), Budget::default()) is None,
  )
  let incomplete = try {
    ignore(
      encrypted_office_streams(
        make_ole_fixture(encrypted=true, missing_half=true),
        Budget::default(),
      ),
    )
    false
  } catch {
    @failure.Failure(code="malformed-package", ..) => true
    _ => false
  }
  assert_true(incomplete)
}
