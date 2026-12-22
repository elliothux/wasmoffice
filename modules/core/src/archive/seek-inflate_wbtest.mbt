///|
fn make_xml_sample(rows : Int32) -> Bytes {
  let sb = StringBuilder()
  sb.write_string("<sheetData>")
  for i in 1..<=rows {
    sb.write_string("<row r=\"")
    sb.write_string(i.to_string())
    sb.write_string("\"><c r=\"A")
    sb.write_string(i.to_string())
    sb.write_string("\"><v>")
    sb.write_string((i * 17 % 9973).to_string())
    sb.write_string("</v></c><c r=\"B")
    sb.write_string(i.to_string())
    sb.write_string("\" t=\"inlineStr\"><is><t>item-")
    sb.write_string((i % 97).to_string())
    sb.write_string("-payload</t></is></c></row>")
  }
  sb.write_string("</sheetData>")
  @utf8.encode(sb.to_string())
}

///|
fn concat_chunks(chunks : Array[Bytes]) -> Bytes {
  let mut total = 0
  for c in chunks {
    total += c.length()
  }
  let out = FixedArray::make(total, b'\x00')
  let mut at = 0
  for c in chunks {
    out.blit_from_bytesview(at, c)
    at += c.length()
  }
  Bytes::from_array(out)
}

///|
fn decode_from_point(
  compressed : Bytes,
  point : InflatePoint,
  chunk_size : Int32,
  out_size : Int32,
) -> Bytes raise {
  let infl = SeekInflater::from_point(point)
  let out_buf = FixedArray::make(out_size, b'\x00')
  let parts : Array[Bytes] = []
  let mut pos = point.compressed_offset.to_int()
  for ;; {
    let end_pos = (pos + chunk_size).min(compressed.length())
    let is_end = end_pos == compressed.length()
    let slice = compressed[pos:end_pos]
    let mut sub = 0
    for ;; {
      let status = infl.step(slice[sub:], out_buf, end=is_end)
      let produced = infl.last_produced()
      let consumed = infl.last_consumed()
      if produced > 0 {
        let copy = FixedArray::make(produced, b'\x00')
        out_buf.blit_to(copy, len=produced)
        parts.push(Bytes::from_array(copy))
      }
      sub += consumed
      match status {
        Done => return concat_chunks(parts)
        NeedMoreOutput => continue
        NeedMoreInput => break
        BlockBoundary => continue
      }
    }
    pos = end_pos
    if is_end && pos == compressed.length() {
      fail("SeekInflater did not reach Done at EOF")
    }
  }
}

///|
fn test_seek_all_boundaries(
  raw : Bytes,
  compressed : Bytes,
  in_chunk : Int32,
  out_chunk : Int32,
) -> Int32 raise {
  let expected = @flate.inflate_all(compressed) catch {
    @flate.InflateError(_, msg) => fail("flate reference failed: " + msg)
  }
  assert_eq(expected, raw)
  let infl = SeekInflater::new()
  let out_buf = FixedArray::make(out_chunk, b'\x00')
  let parts : Array[Bytes] = []
  let points : Array[InflatePoint] = []
  let bit_counts : Set[Int32] = Set([])
  let mut pos = 0
  let mut finished = false
  while !finished {
    let end_pos = (pos + in_chunk).min(compressed.length())
    let is_end = end_pos == compressed.length()
    let slice = compressed[pos:end_pos]
    let mut sub = 0
    for ;; {
      let status = infl.step(
        slice[sub:],
        out_buf,
        end=is_end,
        stop_at_block=true,
      )
      let produced = infl.last_produced()
      let consumed = infl.last_consumed()
      if produced > 0 {
        let copy = FixedArray::make(produced, b'\x00')
        out_buf.blit_to(copy, len=produced)
        parts.push(Bytes::from_array(copy))
      }
      sub += consumed
      match status {
        BlockBoundary =>
          if infl.snapshot() is Some(pt) {
            points.push(pt)
            bit_counts.insert(pt.bit_count)
          }
        NeedMoreOutput => continue
        NeedMoreInput => break
        Done => {
          finished = true
          break
        }
      }
    }
    pos = end_pos
  }
  let full = concat_chunks(parts)
  if full != raw {
    let mut diff = 0
    let limit = full.length().min(raw.length())
    while diff < limit && full[diff] == raw[diff] {
      diff += 1
    }
    let fctx = @utf8.decode_lossy(
      full[(diff - 20).max(0):(diff + 40).min(full.length())],
    )
    let rctx = @utf8.decode_lossy(
      raw[(diff - 20).max(0):(diff + 40).min(raw.length())],
    )
    fail(
      "full != raw at \{diff}: full_len=\{full.length()} raw_len=\{raw.length()} pts=\{points.length()} full=\{fctx} raw=\{rctx}",
    )
  }
  for pt in points {
    let resumed = decode_from_point(compressed, pt, in_chunk, out_chunk)
    let tail = raw[pt.decoded_offset.to_int():].to_owned()
    if resumed != tail {
      fail(
        "resume mismatch at dec=\{pt.decoded_offset} comp=\{pt.compressed_offset} bits=\{pt.bit_count}",
      )
    }
  }
  points.length()
}

///|
test "SeekInflater matches flate and resumes at every block boundary" {
  let raw = make_xml_sample(3000)
  let deflated_split = @flate.deflate_all_split(raw, level=6)
  // First test single-shot full buffer (no chunk boundaries).
  let n_one = test_seek_all_boundaries(
    raw,
    deflated_split,
    deflated_split.length(),
    raw.length() + 64,
  ) catch {
    err => fail("single-shot split failed: " + err.to_string())
  }
  let n_split = test_seek_all_boundaries(raw, deflated_split, 1024, 4096) catch {
    err => fail("chunked split failed (n_one=\{n_one}): " + err.to_string())
  }
  assert_true(n_split > 0)
  // Tiny chunk sizes exercise mid-unit NeedMoreInput / NeedMoreOutput rewinding.
  let n_tiny = test_seek_all_boundaries(raw, deflated_split, 13, 37)
  assert_eq(n_tiny, n_split)
  // Also verify single-block fixed/dynamic and fast-store deflate outputs.
  let deflated_fast = @flate.deflate_all(raw, level=1, fast_store=true)
  ignore(test_seek_all_boundaries(raw, deflated_fast, 512, 1024))
  let deflated_opt = @flate.deflate_all(raw, level=6)
  ignore(test_seek_all_boundaries(raw, deflated_opt, 256, 512))
}

///|
test "SeekInflater resumes across stored, fixed, and dynamic mixed blocks" {
  // Build a multi-block raw DEFLATE stream manually with mixed block types:
  // Block 0: stored block ("hello ")
  // Block 1: non-final fixed Huffman block (padded to odd bit alignment)
  // Block 2: final dynamic Huffman block (from deflate_all)
  let part0 = b"stored-prefix-block-"
  let part1 = b"fixed-or-dynamic-middle-block-with-repeated-pattern-pattern-pattern-"
  let part2 = make_xml_sample(800)
  let d = @flate.Deflater(level=6)
  let buf : Array[Byte] = Array::make(part2.length() + 4096, b'\x00')
  let out : Array[Byte] = []
  // Append non-final stored block
  out.push(b'\x00')
  out.push((part0.length() & 0xff).to_byte())
  out.push(((part0.length() >> 8) & 0xff).to_byte())
  let nlen = part0.length() ^ 0xffff
  out.push((nlen & 0xff).to_byte())
  out.push(((nlen >> 8) & 0xff).to_byte())
  for i in 0..<part0.length() {
    out.push(part0[i])
  }
  // Append sync-flushed deflated middle + final blocks via Deflater
  ignore(d.step(part1[:], buf.mut_view(), action=SyncFlush))
  for i in 0..<d.last_produced() {
    out.push(buf[i])
  }
  ignore(d.step(part2[:], buf.mut_view(), action=Finish))
  for i in 0..<d.last_produced() {
    out.push(buf[i])
  }
  let compressed = Bytes::from_array(out)
  let expected = part0 + part1 + part2
  let count = test_seek_all_boundaries(expected, compressed, 257, 1021) catch {
    @failure.Failure(code~, message~, ..) =>
      fail("mixed test failed: " + code + ": " + message)
    err => fail("mixed test failed: " + err.to_string())
  }
  assert_true(count >= 2)
}

///|
test "SeekInflater rejects corrupt streams" {
  let bad_cases : Array[Bytes] = [
    b"", // truncated
     b"\x06", // reserved btype = 3
     b"\x01\x05\x00\x00\x00hello", // bad stored nlen
     b"\x01\x05\x00\xfa\xffhel", // truncated stored payload
     b"\x03\x00", // fixed empty ok? skip in check below
  ]
  for i in 0..<(bad_cases.length() - 1) {
    let infl = SeekInflater::new()
    let out = FixedArray::make(64, b'\x00')
    let failed = try {
      ignore(infl.step(bad_cases[i][:], out, end=true))
      false
    } catch {
      @failure.Failure(code="malformed-package", ..) => true
      err => raise err
    }
    assert_true(failed)
  }
  // Empty final fixed block must decode to empty bytes cleanly.
  let infl = SeekInflater::new()
  let out = FixedArray::make(64, b'\x00')
  let status = infl.step(bad_cases[4][:], out, end=true)
  assert_eq(status, Done)
  assert_eq(infl.last_produced(), 0)
}
