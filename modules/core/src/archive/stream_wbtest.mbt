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
