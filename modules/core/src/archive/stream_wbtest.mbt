///|
fn make_test_zip(entries : Array[(String, Bytes, Bool)]) -> Bytes {
  let local_parts : Array[Bytes] = []
  let central_parts : Array[Bytes] = []
  let mut offset = 0
  for entry in entries {
    let (name, raw, deflate) = entry
    let encoded = @utf8.encode(name)
    let payload = if deflate {
      @flate.deflate_all_split(raw, level=6)
    } else {
      raw
    }
    let crc = @checksum.crc32(raw)
    let lh = FixedArray::make(30 + encoded.length(), b'\x00')
    put32(lh, 0, 0x04034b50U)
    put16(lh, 4, 20)
    put16(lh, 6, 0x800)
    put16(lh, 8, if deflate { 8 } else { 0 })
    put32(lh, 14, crc)
    put32(lh, 18, payload.length().reinterpret_as_uint())
    put32(lh, 22, raw.length().reinterpret_as_uint())
    put16(lh, 26, encoded.length())
    lh.blit_from_bytesview(30, encoded)
    local_parts.push(Bytes::from_array(lh))
    local_parts.push(payload)
    let cd = FixedArray::make(46 + encoded.length(), b'\x00')
    put32(cd, 0, 0x02014b50U)
    put16(cd, 4, 20)
    put16(cd, 6, 20)
    put16(cd, 8, 0x800)
    put16(cd, 10, if deflate { 8 } else { 0 })
    put32(cd, 16, crc)
    put32(cd, 20, payload.length().reinterpret_as_uint())
    put32(cd, 24, raw.length().reinterpret_as_uint())
    put16(cd, 28, encoded.length())
    put32(cd, 42, offset.reinterpret_as_uint())
    cd.blit_from_bytesview(46, encoded)
    central_parts.push(Bytes::from_array(cd))
    offset += 30 + encoded.length() + payload.length()
  }
  let central = join_bytes(central_parts)
  let end = FixedArray::make(22, b'\x00')
  put32(end, 0, 0x06054b50U)
  put16(end, 8, entries.length())
  put16(end, 10, entries.length())
  put32(end, 12, central.length().reinterpret_as_uint())
  put32(end, 16, offset.reinterpret_as_uint())
  join_bytes([..local_parts, central, Bytes::from_array(end)])
}

///|
test "EntryStream rejects deflate arbitrary seek, isolates identity, and checks CRC" {
  let raw = make_xml_sample(4000)
  let zip_bytes = make_test_zip([
    ("sheet.xml", raw, true),
    ("raw.xml", raw, false),
  ])
  let budget = Budget::default()
  let pkg = Package::open(zip_bytes, budget)
  defer pkg.close()
  let other_pkg = Package::open(zip_bytes, budget)
  defer other_pkg.close()
  // Arbitrary offset seek on deflated entry must be rejected.
  let deflated_seek_rejected = try {
    ignore(pkg.open_entry_stream_at_offset("sheet.xml", 128L))
    false
  } catch {
    @failure.Failure(code="invalid-operation", ..) => true
    err => raise err
  }
  assert_true(deflated_seek_rejected)
  // Stored entry seek works directly.
  let stored = pkg.open_entry_stream_at_offset("raw.xml", 100L)
  let stored_parts : Array[Bytes] = []
  for ;; {
    let (chunk, done) = stored.pull()
    stored_parts.push(chunk)
    if done {
      break
    }
  }
  assert_eq(join_bytes(stored_parts), raw[100:].to_owned())
  // Deflated entry checkpoint capture and resume works and rejects foreign identity.
  let stream = pkg.open_entry_stream("sheet.xml")
  stream.request_checkpoint()
  let mut point : InflatePoint? = None
  let full_parts : Array[Bytes] = []
  for ;; {
    let (chunk, done) = stream.pull()
    full_parts.push(chunk)
    if point is None && stream.take_checkpoint() is Some(pt) {
      point = Some(pt)
    }
    if done {
      break
    }
  }
  assert_eq(join_bytes(full_parts), raw)
  let pt = point.unwrap()
  assert_true(pt.identity == Some(pkg.entry_identity("sheet.xml")))
  assert_true(pt.crc_valid)
  assert_eq(pt.crc, @checksum.crc32(raw[:pt.decoded_offset.to_int()]))
  assert_eq(crc32_update(0U, raw), @checksum.crc32(raw))
  let wrong_id_rejected = try {
    ignore(other_pkg.open_entry_stream_at_point("sheet.xml", pt))
    false
  } catch {
    @failure.Failure(code="invalid-source", ..) => true
    err => raise err
  }
  assert_true(wrong_id_rejected)
  // Reusing entry A's recovery point on entry B in the same package must be rejected.
  let wrong_entry_rejected = try {
    ignore(pkg.open_entry_stream_at_point("raw.xml", pt))
    false
  } catch {
    @failure.Failure(code="invalid-source", ..) => true
    err => raise err
  }
  assert_true(wrong_entry_rejected)
  let resumed = pkg.open_entry_stream_at_point("sheet.xml", pt)
  let tail_parts : Array[Bytes] = []
  for ;; {
    let (chunk, done) = resumed.pull()
    tail_parts.push(chunk)
    if done {
      break
    }
  }
  assert_eq(join_bytes(tail_parts), raw[pt.decoded_offset.to_int():].to_owned())
  // A resumed stream with a corrupted running CRC must fail verification at EOF.
  let bad_crc_pt = { ..pt, crc: pt.crc ^ 1U, }
  let bad_crc_stream = pkg.open_entry_stream_at_point("sheet.xml", bad_crc_pt)
  let bad_crc_failed = try {
    for ;; {
      let (_, done) = bad_crc_stream.pull()
      if done {
        break
      }
    }
    false
  } catch {
    @failure.Failure(code="malformed-package", ..) => true
    err => raise err
  }
  assert_true(bad_crc_failed)
  // Corrupt CRC must fail on full stream even if partial seek succeeded.
  let bad_zip = FixedArray::make(zip_bytes.length(), b'\x00')
  bad_zip.blit_from_bytesview(0, zip_bytes[:])
  // Corrupt one byte of the raw DEFLATE payload inside sheet.xml local entry (offset 30+9 = 39).
  bad_zip[45] = (bad_zip[45].to_int() ^ 0xff).to_byte()
  let bad_pkg = Package::open(Bytes::from_array(bad_zip), budget)
  defer bad_pkg.close()
  let bad_stream = bad_pkg.open_entry_stream("sheet.xml")
  let bad_failed = try {
    for ;; {
      let (_, done) = bad_stream.pull()
      if done {
        break
      }
    }
    false
  } catch {
    @failure.Failure(code="malformed-package", ..) => true
    err => raise err
  }
  assert_true(bad_failed)
}

///|
test "StreamWriter supports streamed replacements with data descriptor and cancel" {
  let raw = b"hello-streamed-world"
  let other = b"keep-me-untouched"
  let zip_bytes = make_test_zip([("a.txt", raw, false), ("b.txt", other, true)])
  let budget = Budget::default()
  let pkg = Package::open(zip_bytes, budget)
  defer pkg.close()
  let pieces = [b"chunk1-", b"chunk2-", b"chunk3"]
  let idx = Ref(0)
  let cancelled = Ref(false)
  let producer : StreamReplacement = {
    next_chunk: () => {
      let i = idx.val
      idx.val += 1
      (pieces[i], i == pieces.length() - 1)
    },
    cancel: () => cancelled.val = true,
    verifies_original: true,
  }
  let writer = pkg.start_stream(Map([]), streamed=Map([("a.txt", producer)]))
  let out : Array[Bytes] = []
  for ;; {
    let more = writer.write_next((_, bytes) => out.push(bytes.to_owned()))
    if !more {
      break
    }
  }
  assert_true(writer.is_validated())
  let saved = join_bytes(out)
  let reopened = Package::open(saved, budget)
  defer reopened.close()
  assert_eq(reopened.read("a.txt"), b"chunk1-chunk2-chunk3")
  assert_eq(reopened.read("b.txt"), other)
  // Verify cancel triggers producer.cancel.
  let writer2 = pkg.start_stream(
    Map([]),
    streamed=Map([
      (
        "a.txt",
        {
          next_chunk: () => (b"x", false),
          cancel: () => cancelled.val = true,
          verifies_original: false,
        },
      ),
    ]),
  )
  writer2.cancel()
  assert_true(cancelled.val)
  assert_true(!writer2.is_validated())
  // Output budget must cover subsequent entries, central directory, and end record.
  let tight_budget = {
    ..budget,
    output_bytes: zip_bytes.length().to_int64() + 16L,
  }
  let tight_pkg = Package::open(zip_bytes, tight_budget)
  defer tight_pkg.close()
  let over_emitted = Ref(false)
  let over_writer = tight_pkg.start_stream(
    Map([]),
    streamed=Map([
      (
        "a.txt",
        {
          next_chunk: () => {
            over_emitted.val = true
            (Bytes::make(raw.length() + 40, b'x'), true)
          },
          cancel: () => (),
          verifies_original: true,
        },
      ),
    ]),
  )
  let over_rejected = try {
    for ;; {
      let more = over_writer.write_next((_, _) => ())
      if !more {
        break
      }
    }
    false
  } catch {
    @failure.Failure(code="limit-exceeded", ..) => true
    err => raise err
  }
  assert_true(over_emitted.val)
  assert_true(over_rejected)
  assert_true(!over_writer.is_validated())
  // measure_reader_payload without resident must preserve existing resident_bytes.
  start_reader_metrics()
  measure_reader_payload(row_blocks=100, resident=Some(512))
  measure_reader_payload(output_buffer=256)
  assert_eq(reader_metrics().resident_bytes, 512)
  assert_eq(reader_metrics().peak_output_buffer_bytes, 256)
}

///|
test "ZIP64 local headers, data descriptors, and central records at 0xffffffffL boundary" {
  let zip_bytes = make_test_zip([("a.txt", b"hello", false)])
  let budget = Budget::default()
  let pkg = Package::open(zip_bytes, budget)
  defer pkg.close()
  let crc = 0x12345678U
  // 1. replacement_local_header and external_local below vs at/above 0xffffffffL.
  let small_local = replacement_local_header(pkg, "big.bin", 0xfffffffeL, crc)
  assert_eq(small_local.length(), 30 + 7)
  assert_eq(u32(small_local, 0), 0x04034b50U)
  assert_eq(u16(small_local, 4), 20)
  assert_eq(u32(small_local, 18), 0xfffffffeU)
  assert_eq(u32(small_local, 22), 0xfffffffeU)
  assert_eq(u16(small_local, 28), 0)
  let exact_local = replacement_local_header(pkg, "big.bin", 0xffffffffL, crc)
  assert_eq(exact_local.length(), 30 + 7 + 20)
  assert_eq(u16(exact_local, 4), 45)
  assert_eq(u32(exact_local, 14), crc)
  assert_eq(u32(exact_local, 18), 0xffffffffU)
  assert_eq(u32(exact_local, 22), 0xffffffffU)
  assert_eq(u16(exact_local, 28), 20)
  assert_eq(u16(exact_local, 37), 1)
  assert_eq(u16(exact_local, 39), 16)
  assert_eq(u64(exact_local, 41), 0xffffffffL)
  assert_eq(u64(exact_local, 49), 0xffffffffL)
  let exact_extra = zip64_extra(exact_local[:], 37, 20)
  let exact_vals = zip64_values(
    u32(exact_local, 18),
    u32(exact_local, 22),
    0U,
    exact_extra,
    0L,
  )
  assert_eq(exact_vals.decoded, 0xffffffffL)
  assert_eq(exact_vals.compressed, 0xffffffffL)
  let ext_big = external_local("media/v.mp4", 0x1_2345_6789L, crc)
  assert_eq(ext_big.length(), 30 + 11 + 20)
  assert_eq(u16(ext_big, 4), 45)
  assert_eq(u32(ext_big, 18), 0xffffffffU)
  assert_eq(u32(ext_big, 22), 0xffffffffU)
  let ext_extra = zip64_extra(ext_big[:], 41, 20)
  let ext_vals = zip64_values(
    u32(ext_big, 18),
    u32(ext_big, 22),
    0U,
    ext_extra,
    0L,
  )
  assert_eq(ext_vals.decoded, 0x1_2345_6789L)
  assert_eq(ext_vals.compressed, 0x1_2345_6789L)
  let ext_small = external_local("media/s.mp4", 0xfffffffeL, crc)
  assert_eq(ext_small.length(), 30 + 11)
  assert_eq(u16(ext_small, 4), 20)
  assert_eq(u32(ext_small, 18), 0xfffffffeU)
  // 2. streamed_local and data_descriptor (16-byte ZIP32 vs 24-byte ZIP64).
  let s_local_32 = streamed_local(pkg, "s.xml")
  assert_eq(s_local_32.length(), 30 + 5)
  assert_eq(u16(s_local_32, 4), 20)
  assert_eq(u16(s_local_32, 6), 0x808)
  assert_eq(u16(s_local_32, 28), 0)
  let s_local_64 = streamed_local(pkg, "s.xml", zip64=true)
  assert_eq(s_local_64.length(), 30 + 5 + 20)
  assert_eq(u16(s_local_64, 4), 45)
  assert_eq(u16(s_local_64, 6), 0x808)
  assert_eq(u32(s_local_64, 18), 0xffffffffU)
  assert_eq(u32(s_local_64, 22), 0xffffffffU)
  assert_eq(u16(s_local_64, 28), 20)
  assert_eq(u16(s_local_64, 35), 1)
  assert_eq(u16(s_local_64, 37), 16)
  assert_eq(u64(s_local_64, 39), 0L)
  assert_eq(u64(s_local_64, 47), 0L)
  let dd_32 = data_descriptor(crc, 0xfffffffeL)
  assert_eq(dd_32.length(), 16)
  assert_eq(u32(dd_32, 0), 0x08074b50U)
  assert_eq(u32(dd_32, 4), crc)
  assert_eq(u32(dd_32, 8), 0xfffffffeU)
  assert_eq(u32(dd_32, 12), 0xfffffffeU)
  let dd_64_boundary = data_descriptor(crc, 0xffffffffL)
  assert_eq(dd_64_boundary.length(), 24)
  assert_eq(u32(dd_64_boundary, 0), 0x08074b50U)
  assert_eq(u32(dd_64_boundary, 4), crc)
  assert_eq(u64(dd_64_boundary, 8), 0xffffffffL)
  assert_eq(u64(dd_64_boundary, 16), 0xffffffffL)
  let dd_64_large = data_descriptor(crc, 0x1_0000_0001L)
  assert_eq(dd_64_large.length(), 24)
  assert_eq(u64(dd_64_large, 8), 0x1_0000_0001L)
  assert_eq(u64(dd_64_large, 16), 0x1_0000_0001L)
  let dd_64_forced = data_descriptor(crc, 42L, zip64=true)
  assert_eq(dd_64_forced.length(), 24)
  assert_eq(u64(dd_64_forced, 8), 42L)
  assert_eq(u64(dd_64_forced, 16), 42L)
  // 3. central_record: ZIP32, offset-only ZIP64, size-only ZIP64, and all-wide ZIP64.
  let cd_32 = central_record(
    pkg,
    "new.bin",
    None,
    0xfffffffeL,
    external=Some((0xfffffffeL, crc)),
  )
  assert_eq(cd_32.length(), 46 + 7)
  assert_eq(u16(cd_32, 6), 20)
  assert_eq(u16(cd_32, 30), 0)
  assert_eq(u32(cd_32, 20), 0xfffffffeU)
  assert_eq(u32(cd_32, 24), 0xfffffffeU)
  assert_eq(u32(cd_32, 42), 0xfffffffeU)
  let cd_offset_only = central_record(pkg, "a.txt", None, 0xffffffffL)
  assert_eq(cd_offset_only.length(), 46 + 5 + 12)
  assert_eq(u16(cd_offset_only, 6), 45)
  assert_eq(u32(cd_offset_only, 20), 5U)
  assert_eq(u32(cd_offset_only, 24), 5U)
  assert_eq(u16(cd_offset_only, 30), 12)
  assert_eq(u32(cd_offset_only, 42), 0xffffffffU)
  let cd_offset_extra = zip64_extra(cd_offset_only[:], 46 + 5, 12)
  let cd_offset_vals = zip64_values(
    u32(cd_offset_only, 20),
    u32(cd_offset_only, 24),
    u32(cd_offset_only, 42),
    cd_offset_extra,
    0L,
  )
  assert_eq(cd_offset_vals.decoded, 5L)
  assert_eq(cd_offset_vals.compressed, 5L)
  assert_eq(cd_offset_vals.offset, 0xffffffffL)
  let cd_size_only = central_record(
    pkg,
    "new.bin",
    None,
    128L,
    external=Some((0x1_0000_0000L, crc)),
  )
  assert_eq(cd_size_only.length(), 46 + 7 + 20)
  assert_eq(u16(cd_size_only, 6), 45)
  assert_eq(u32(cd_size_only, 20), 0xffffffffU)
  assert_eq(u32(cd_size_only, 24), 0xffffffffU)
  assert_eq(u16(cd_size_only, 30), 20)
  assert_eq(u32(cd_size_only, 42), 128U)
  let cd_size_extra = zip64_extra(cd_size_only[:], 46 + 7, 20)
  let cd_size_vals = zip64_values(
    u32(cd_size_only, 20),
    u32(cd_size_only, 24),
    u32(cd_size_only, 42),
    cd_size_extra,
    0L,
  )
  assert_eq(cd_size_vals.decoded, 0x1_0000_0000L)
  assert_eq(cd_size_vals.compressed, 0x1_0000_0000L)
  assert_eq(cd_size_vals.offset, 128L)
  let cd_all = central_record(
    pkg,
    "stream.bin",
    None,
    0x2_0000_0001L,
    streamed=Some((0x1_2345_6789L, crc)),
    stream_zip64=true,
  )
  assert_eq(cd_all.length(), 46 + 10 + 28)
  assert_eq(u16(cd_all, 6), 45)
  assert_eq(u16(cd_all, 8), 0x808)
  assert_eq(u32(cd_all, 20), 0xffffffffU)
  assert_eq(u32(cd_all, 24), 0xffffffffU)
  assert_eq(u16(cd_all, 30), 28)
  assert_eq(u32(cd_all, 42), 0xffffffffU)
  let cd_all_extra = zip64_extra(cd_all[:], 46 + 10, 28)
  let cd_all_vals = zip64_values(
    u32(cd_all, 20),
    u32(cd_all, 24),
    u32(cd_all, 42),
    cd_all_extra,
    0L,
  )
  assert_eq(cd_all_vals.decoded, 0x1_2345_6789L)
  assert_eq(cd_all_vals.compressed, 0x1_2345_6789L)
  assert_eq(cd_all_vals.offset, 0x2_0000_0001L)
  // 4. end_record switches to ZIP64 at 0xffffffffL.
  assert_eq(end_record(1, 100L, 160L).length(), 22)
  let eocd64 = end_record(1, 0xffffffffL, 0xffffffffL + 60L)
  assert_eq(eocd64.length(), 98)
  assert_eq(u32(eocd64, 0), 0x06064b50U)
  assert_eq(u64(eocd64, 48), 0xffffffffL)
}

///|
test "StreamWriter round-trips ZIP64 streamed local header and 8-byte data descriptor" {
  let zip_bytes = make_test_zip([("a.txt", b"old", false)])
  let big_budget = {
    ..Budget::range_file(),
    entry_bytes: 0x1_0000_0000L,
    total_bytes: 0x2_0000_0000L,
    output_bytes: 0x2_0000_0000L,
  }
  let pkg = Package::open(zip_bytes, big_budget)
  defer pkg.close()
  let sent = Ref(false)
  let writer = pkg.start_stream(
    Map([]),
    streamed=Map([
      (
        "a.txt",
        {
          next_chunk: () => {
            if sent.val {
              (b"", true)
            } else {
              sent.val = true
              (b"zip64-stream-ok", true)
            }
          },
          cancel: () => (),
          verifies_original: true,
        },
      ),
    ]),
  )
  let out : Array[Bytes] = []
  for ;; {
    let more = writer.write_next((_, bytes) => out.push(bytes.to_owned()))
    if !more {
      break
    }
  }
  assert_true(writer.is_validated())
  let saved = join_bytes(out)
  // Local header should declare version 45 + 20-byte ZIP64 extra field, and descriptor is 24 bytes.
  assert_eq(u16(saved[:], 4), 45)
  assert_eq(u16(saved[:], 28), 20)
  let reopened = Package::open(saved, big_budget)
  defer reopened.close()
  assert_eq(reopened.read("a.txt"), b"zip64-stream-ok")
  // strip_zip64_extra preserves non-ZIP64 extra subfields and drops 0x0001.
  let custom_plus_zip64 = b"\x55\x54\x04\x00\x01\x02\x03\x04\x01\x00\x08\x00\xaa\xbb\xcc\xdd\xee\xff\x00\x11"
  let stripped = strip_zip64_extra(custom_plus_zip64[:])
  assert_eq(stripped, b"\x55\x54\x04\x00\x01\x02\x03\x04")
}
