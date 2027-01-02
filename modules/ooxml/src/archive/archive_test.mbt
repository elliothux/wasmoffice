///|
fn repeat_bytes(pattern : Bytes, count : Int32) -> Bytes {
  let out : Array[Byte] = []
  for _ in 0..<count {
    for b in pattern {
      out.push(b)
    }
  }
  Bytes::from_array(out)
}

///|
fn make_comment(length : Int32) -> String {
  let sb = StringBuilder()
  for i in 0..<length {
    sb.write_char((65 + i % 26).to_char().unwrap())
  }
  sb.to_string()
}

///|
fn patch_u32_le(bytes : Bytes, offset : Int32, value : UInt32) -> Bytes {
  let arr = bytes.to_array()
  arr[offset] = (value & 0xffU).to_byte()
  arr[offset + 1] = ((value >> 8) & 0xffU).to_byte()
  arr[offset + 2] = ((value >> 16) & 0xffU).to_byte()
  arr[offset + 3] = ((value >> 24) & 0xffU).to_byte()
  Bytes::from_array(arr)
}

///|
fn patch_u16_le(bytes : Bytes, offset : Int32, value : Int32) -> Bytes {
  let arr = bytes.to_array()
  arr[offset] = (value & 0xff).to_byte()
  arr[offset + 1] = ((value >> 8) & 0xff).to_byte()
  Bytes::from_array(arr)
}

///|
test "ZIP32 STORE and DEFLATE roundtrip plus flate/zip cross-check" {
  let compressible = repeat_bytes(b"Hello WasmOffice OOXML! ", 200)
  let raw_blob = b"\x89PNG\r\n\x1a\n\x00\x01\x02\x03\x04\x05"
  let archive_bytes = @archive.create_zip_with_compression([
    ("word/document.xml", compressible, @archive.Compression::Deflate),
    ("word/media/logo.png", raw_blob, @archive.Compression::Store),
  ])
  let src = @archive.ByteSource::from_bytes(archive_bytes, source_id="doc.zip")
  let arch = @archive.ZipArchive::open(src)
  assert_eq(arch.is_zip64(), false)
  assert_eq(arch.entry_names(), ["word/document.xml", "word/media/logo.png"])
  assert_eq(
    arch.entry("word/document.xml").unwrap().compression,
    @archive.Compression::Deflate,
  )
  assert_eq(
    arch.entry("word/media/logo.png").unwrap().compression,
    @archive.Compression::Store,
  )
  assert_eq(arch.read_entry("word/document.xml"), compressible)
  assert_eq(arch.read_entry("word/media/logo.png"), raw_blob)
  // Cross-check with independent moonbitlang/core/archive/zip reader.
  let ext = @zip.read_all(archive_bytes[:])
  assert_eq(ext.get("word/document.xml").unwrap().to_owned(), compressible)
  assert_eq(ext.get("word/media/logo.png").unwrap().to_owned(), raw_blob)
  // Also read a ZIP produced by independent archive/zip Writer (data descriptor bit 3).
  let buf : Array[Byte] = []
  let w = @zip.Writer(chunk => {
    for b in chunk {
      buf.push(b)
    }
  })
  w.begin_entry("a.txt", compression=@zip.Compression::Deflate)
  w.write(b"streamed content"[:])
  w.end_entry()
  w.insert("b.bin", b"\x01\x02\x03\x04"[:], compression=@zip.Compression::Store)
  w.finish()
  let ext_bytes = Bytes::from_array(buf)
  let reopened = @archive.ZipArchive::open(
    @archive.ByteSource::from_bytes(ext_bytes),
  )
  assert_eq(reopened.read_entry("a.txt"), b"streamed content")
  assert_eq(reopened.read_entry("b.bin"), b"\x01\x02\x03\x04")
  let (rewritten, metrics) = reopened.save_surgical([
    @archive.ArchivePatch::Replace(name="b.bin", bytes=b"\x09\x08"),
  ])
  assert_eq(metrics.rewritten_entries, 1)
  assert_eq(metrics.passthrough_entries, 1)
  let check_re = @archive.ZipArchive::open(
    @archive.ByteSource::from_bytes(rewritten),
  )
  assert_eq(check_re.read_entry("a.txt"), b"streamed content")
  assert_eq(check_re.read_entry("b.bin"), b"\x09\x08")
  assert_eq(
    check_re.read_raw_entry_bytes("a.txt"),
    reopened.read_raw_entry_bytes("a.txt"),
  )
}

///|
test "ZIP64 and long ZIP comments (4096 and 65535 bytes)" {
  let comment_4k = make_comment(4096)
  let zip64_bytes = @archive.create_zip(
    [
      ("xl/workbook.xml", b"<workbook/>"),
      ("xl/sharedStrings.xml", repeat_bytes(b"<si><t>item</t></si>", 100)),
    ],
    comment=comment_4k,
    force_zip64=true,
  )
  let arch = @archive.ZipArchive::open(
    @archive.ByteSource::from_bytes(zip64_bytes),
  )
  assert_eq(arch.is_zip64(), true)
  assert_eq(arch.entry("xl/workbook.xml").unwrap().is_zip64, true)
  assert_eq(arch.comment().length(), 4096)
  assert_eq(arch.read_entry("xl/workbook.xml"), b"<workbook/>")
  let ext = @zip.read_all(zip64_bytes[:])
  assert_eq(ext.get("xl/workbook.xml").unwrap().to_owned(), b"<workbook/>")
  let (patched, metrics) = arch.save_surgical([
    @archive.ArchivePatch::Replace(
      name="xl/workbook.xml",
      bytes=b"<workbook v=\"2\"/>",
    ),
  ])
  assert_eq(metrics.rewritten_entries, 1)
  assert_eq(metrics.passthrough_entries, 1)
  let reopened = @archive.ZipArchive::open(
    @archive.ByteSource::from_bytes(patched),
  )
  assert_eq(reopened.is_zip64(), true)
  assert_eq(reopened.comment().length(), 4096)
  assert_eq(reopened.read_entry("xl/workbook.xml"), b"<workbook v=\"2\"/>")
  assert_eq(
    reopened.read_raw_entry_bytes("xl/sharedStrings.xml"),
    arch.read_raw_entry_bytes("xl/sharedStrings.xml"),
  )
  // Maximum ZIP comment length: 65,535 bytes.
  let max_comment = make_comment(65535)
  let max_zip = @archive.create_zip([("a.txt", b"ok")], comment=max_comment)
  let max_arch = @archive.ZipArchive::open(
    @archive.ByteSource::from_bytes(max_zip),
  )
  assert_eq(max_arch.comment().length(), 65535)
  assert_eq(max_arch.read_entry("a.txt"), b"ok")
}

///|
test "lazy central-directory open avoids reading large untouched payload" {
  let big_media = repeat_bytes(b"\xde\xad\xbe\xef\x01\x23\x45\x67", 16384)
  let bytes = @archive.create_zip_with_compression([
    ("doc.xml", b"<doc/>", @archive.Compression::Store),
    ("media/large.bin", big_media, @archive.Compression::Store),
  ])
  let src = @archive.ByteSource::from_bytes(bytes, source_id="lazy.zip")
  let arch = @archive.ZipArchive::open(src)
  assert_true(arch.bytes_read() < 512)
  assert_true(arch.bytes_read() < big_media.length() / 100)
  assert_eq(arch.read_entry("doc.xml"), b"<doc/>")
  assert_true(arch.bytes_read() < 1024)
}

///|
test "surgical save copies unmodified compressed bytes verbatim without recompressing" {
  let original_media = repeat_bytes(b"IMGDATA-0123456789abcdef-", 400)
  let zip_bytes = @archive.create_zip_with_compression([
    ("word/document.xml", b"<p>hello</p>", @archive.Compression::Store),
    ("word/media/pic.bin", original_media, @archive.Compression::Deflate),
    ("word/obsolete.xml", b"<old/>", @archive.Compression::Store),
  ])
  let arch = @archive.ZipArchive::open(
    @archive.ByteSource::from_bytes(zip_bytes),
  )
  let before_raw = arch.read_raw_entry_bytes("word/media/pic.bin")
  let (saved, metrics) = arch.save_surgical([
    @archive.ArchivePatch::Replace(
      name="word/document.xml",
      bytes=b"<p>world</p>",
    ),
    @archive.ArchivePatch::Add(name="word/new.xml", bytes=b"<new/>"),
    @archive.ArchivePatch::Delete(name="word/obsolete.xml"),
  ])
  assert_eq(metrics.rewritten_entries, 2)
  assert_eq(metrics.passthrough_entries, 1)
  assert_eq(metrics.deleted_entries, 1)
  let reopened = @archive.ZipArchive::open(
    @archive.ByteSource::from_bytes(saved),
  )
  assert_eq(reopened.has_entry("word/obsolete.xml"), false)
  assert_eq(reopened.read_entry("word/document.xml"), b"<p>world</p>")
  assert_eq(reopened.read_entry("word/new.xml"), b"<new/>")
  assert_eq(reopened.read_entry("word/media/pic.bin"), original_media)
  assert_eq(reopened.read_raw_entry_bytes("word/media/pic.bin"), before_raw)
  let ext = @zip.read_all(saved[:])
  assert_eq(ext.get("word/media/pic.bin").unwrap().to_owned(), original_media)
}

///|
test "4 KiB EOCD probe reads short comments boundedly and tolerates compression hint bits" {
  let big_media = repeat_bytes(b"ABCDEFGHIJKLMNOP", 8192)
  let zip_bytes = @archive.create_zip_with_compression(
    [
      ("doc.xml", b"<doc/>", @archive.Compression::Store),
      ("media/big.bin", big_media, @archive.Compression::Store),
    ],
    comment=make_comment(500),
  )
  let arch = @archive.ZipArchive::open(
    @archive.ByteSource::from_bytes(zip_bytes),
  )
  assert_eq(arch.comment().length(), 500)
  // 22-byte tail check + <= 4096-byte EOCD probe + compact CD (far below 65 KiB and 128 KiB media).
  assert_true(arch.bytes_read() <= 4096 + 22 + 256)
  // Differing compression-level hint bits (0x0006) between local and central headers are accepted.
  let deflated = @archive.create_zip_with_compression([
    ("a.xml", repeat_bytes(b"compress-me-", 50), @archive.Compression::Deflate),
  ])
  let with_hint = patch_u16_le(deflated, 6, 0x0802)
  let hint_arch = @archive.ZipArchive::open(
    @archive.ByteSource::from_bytes(with_hint),
  )
  assert_eq(hint_arch.read_entry("a.xml"), repeat_bytes(b"compress-me-", 50))
}

///|
test "CRC-32 matches IEEE 802.3 standard vector" {
  let bytes = @archive.create_zip([("vec", b"123456789")])
  let arch = @archive.ZipArchive::open(@archive.ByteSource::from_bytes(bytes))
  assert_eq(arch.entry("vec").unwrap().crc32, 0xcbf43926U)
}

///|
test "0-byte STORE directory entries pass through while non-empty directory entries are rejected" {
  let bytes = @archive.create_zip_with_compression([
    ("xl/_rels/", b"", @archive.Compression::Store),
    ("xl/worksheets/", b"", @archive.Compression::Store),
    ("xl/workbook.xml", b"<workbook/>", @archive.Compression::Deflate),
  ])
  let arch = @archive.ZipArchive::open(@archive.ByteSource::from_bytes(bytes))
  assert_eq(arch.entry("xl/worksheets/").unwrap().is_directory, true)
  assert_eq(arch.entry("xl/workbook.xml").unwrap().is_directory, false)
  let (saved, metrics) = arch.save_surgical([
    @archive.ArchivePatch::Replace(name="xl/workbook.xml", bytes=b"<wb/>"),
  ])
  assert_eq(metrics.rewritten_entries, 1)
  assert_eq(metrics.passthrough_entries, 2)
  let reopened = @archive.ZipArchive::open(
    @archive.ByteSource::from_bytes(saved),
  )
  assert_eq(reopened.entry("xl/worksheets/").unwrap().is_directory, true)
  assert_eq(reopened.read_entry("xl/workbook.xml"), b"<wb/>")
  // Reject non-empty or deflated directory entries.
  try {
    ignore(
      @archive.create_zip_with_compression([
        ("xl/bad/", b"data", @archive.Compression::Store),
      ]),
    )
    fail("expected rejection for non-empty directory entry")
  } catch {
    @base.InvalidTarget(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
  try {
    ignore(
      @archive.create_zip_with_compression([
        ("xl/bad/", b"", @archive.Compression::Deflate),
      ]),
    )
    fail("expected rejection for deflated directory entry")
  } catch {
    @base.InvalidTarget(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
  // Reject directory path traversal like "../".
  try {
    ignore(
      @archive.create_zip_with_compression([
        ("xl/../", b"", @archive.Compression::Store),
      ]),
    )
    fail("expected rejection for directory traversal")
  } catch {
    @base.CorruptFormat(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
}

///|
test "rejects source version drift before, during, and on save" {
  let zip_bytes = @archive.create_zip([("a.txt", b"hello"), ("b.txt", b"world")])
  let version : Ref[UInt64] = Ref(1UL)
  let src = @archive.ByteSource::from_range(
    source_id="ver.zip",
    total_size=zip_bytes.length(),
    source_version=1UL,
    current_version=() => version.val,
    read_at=(offset, len) => zip_bytes[offset:offset + len].to_owned(),
  )
  let arch = @archive.ZipArchive::open(src)
  assert_eq(arch.read_entry("a.txt"), b"hello")
  version.val = 2UL
  try {
    ignore(arch.read_entry("b.txt"))
    fail("expected VersionMismatch on read")
  } catch {
    @base.VersionMismatch(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
  try {
    ignore(
      arch.save_surgical([
        @archive.ArchivePatch::Replace(name="a.txt", bytes=b"hi"),
      ]),
    )
    fail("expected VersionMismatch on save")
  } catch {
    @base.VersionMismatch(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
  // Mid-read version bump inside read_at callback.
  let mid_ver : Ref[UInt64] = Ref(10UL)
  let mid_src = @archive.ByteSource::from_range(
    source_id="mid.zip",
    total_size=zip_bytes.length(),
    source_version=10UL,
    current_version=() => mid_ver.val,
    read_at=(offset, len) => {
      mid_ver.val = 11UL
      zip_bytes[offset:offset + len].to_owned()
    },
  )
  try {
    ignore(mid_src.read(0, 4))
    fail("expected VersionMismatch mid-read")
  } catch {
    @base.VersionMismatch(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
}

///|
test "rejects truncated, corrupt CD, bad local sig, overlapping ranges, and CRC mismatch" {
  // Truncated archive.
  try {
    ignore(
      @archive.ZipArchive::open(@archive.ByteSource::from_bytes(b"PK\x05\x06")),
    )
    fail("expected truncated failure")
  } catch {
    @base.CorruptFormat(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
  // Corrupt CRC-32 mismatch inside stored entry.
  let stored = @archive.create_zip_with_compression([
    ("a.txt", b"abcdef", @archive.Compression::Store),
  ])
  let arch0 = @archive.ZipArchive::open(@archive.ByteSource::from_bytes(stored))
  let payload_off = arch0.entry("a.txt").unwrap().local_header_offset + 30 + 5
  let bad_crc_arr = stored.to_array()
  bad_crc_arr[payload_off] = b'Z'
  let bad_crc_arch = @archive.ZipArchive::open(
    @archive.ByteSource::from_bytes(Bytes::from_array(bad_crc_arr)),
  )
  try {
    ignore(bad_crc_arch.read_entry("a.txt"))
    fail("expected CRC mismatch")
  } catch {
    @base.CorruptFormat(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
  // Invalid local header signature.
  let bad_local = patch_u32_le(stored, 0, 0xdeadbeefU)
  let bad_local_arch = @archive.ZipArchive::open(
    @archive.ByteSource::from_bytes(bad_local),
  )
  try {
    ignore(bad_local_arch.read_entry("a.txt"))
    fail("expected bad local header signature")
  } catch {
    @base.CorruptFormat(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
  // Corrupt central directory signature.
  let cd_off = stored.length() - 22 - (46 + 5)
  let bad_cd = patch_u32_le(stored, cd_off, 0x00000000U)
  try {
    ignore(@archive.ZipArchive::open(@archive.ByteSource::from_bytes(bad_cd)))
    fail("expected corrupt CD")
  } catch {
    @base.CorruptFormat(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
  // Overlapping entry data ranges (point second entry local_offset to 0).
  let two = @archive.create_zip_with_compression([
    ("a.txt", b"11111111", @archive.Compression::Store),
    ("b.txt", b"22222222", @archive.Compression::Store),
  ])
  let b_cd_offset = two.length() - 22 - (46 + 5)
  let overlapping = patch_u32_le(two, b_cd_offset + 42, 0U)
  try {
    ignore(
      @archive.ZipArchive::open(@archive.ByteSource::from_bytes(overlapping)),
    )
    fail("expected overlapping entry rejection")
  } catch {
    @base.CorruptFormat(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
  // Encrypted entry flag rejected with PermissionDenied.
  let encrypted = patch_u16_le(stored, cd_off + 8, 0x0801)
  try {
    ignore(
      @archive.ZipArchive::open(@archive.ByteSource::from_bytes(encrypted)),
    )
    fail("expected encrypted entry rejection")
  } catch {
    @base.PermissionDenied(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
}

///|
test "rejects path traversal, duplicate normalized names, budget overflow, and cancellation" {
  let bad_paths = [
    "../evil.xml", "word/../evil.xml", "/abs.xml", "a//b.xml", "a\\b.xml", "./x.xml",
    "",
  ]
  for p in bad_paths {
    try {
      ignore(@archive.create_zip([(p, b"x")]))
      fail("expected rejection for path: \{p}")
    } catch {
      @base.CorruptFormat(..) => ()
      err => fail("unexpected error for \{p}: \{Repr(err)}")
    }
  }
  try {
    ignore(
      @archive.create_zip([("word/Doc.xml", b"1"), ("word/doc.xml", b"2")]),
    )
    fail("expected duplicate normalized entry rejection")
  } catch {
    @base.CorruptFormat(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
  // Zip bomb: 100 KiB of repeating bytes compressed small, opened with 4 KiB budget.
  let bomb = repeat_bytes(b"0000000000000000", 6400)
  let bomb_zip = @archive.create_zip_with_compression([
    ("bomb.xml", bomb, @archive.Compression::Deflate),
  ])
  let tiny_budget = @base.Budget::new(
    max_ops=100,
    max_nodes=100,
    max_bytes=4096,
    max_resources=10,
  )
  try {
    ignore(
      @archive.ZipArchive::open(
        @archive.ByteSource::from_bytes(bomb_zip),
        budget=tiny_budget,
      ),
    )
    fail("expected BudgetExceeded on zip bomb")
  } catch {
    @base.BudgetExceeded(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
  // Entry count limit.
  let many = @archive.create_zip([("a", b"1"), ("b", b"2"), ("c", b"3")])
  let res_budget = @base.Budget::new(
    max_ops=10,
    max_nodes=10,
    max_bytes=4096,
    max_resources=2,
  )
  try {
    ignore(
      @archive.ZipArchive::open(
        @archive.ByteSource::from_bytes(many),
        budget=res_budget,
      ),
    )
    fail("expected BudgetExceeded on entry count")
  } catch {
    @base.BudgetExceeded(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
  // Cancellation token check.
  let cancel = @base.CancellationToken::new()
  cancel.cancel(reason="aborted")
  try {
    ignore(
      @archive.ZipArchive::open(@archive.ByteSource::from_bytes(many), cancel~),
    )
    fail("expected Cancelled")
  } catch {
    @base.Cancelled(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
}

///|
test "central_directory_digest is deterministic, zero-I/O, and detects unread entry edits" {
  let zip_a = @archive.create_zip_with_compression([
    ("xl/workbook.xml", b"<workbook/>", @archive.Compression::Store),
    (
      "xl/worksheets/sheet2.xml",
      b"<c r=\"A1\"><v>1</v></c>",
      @archive.Compression::Deflate,
    ),
  ])
  let zip_a_copy = @archive.create_zip_with_compression([
    ("xl/workbook.xml", b"<workbook/>", @archive.Compression::Store),
    (
      "xl/worksheets/sheet2.xml",
      b"<c r=\"A1\"><v>1</v></c>",
      @archive.Compression::Deflate,
    ),
  ])
  let zip_b = @archive.create_zip_with_compression([
    ("xl/workbook.xml", b"<workbook/>", @archive.Compression::Store),
    (
      "xl/worksheets/sheet2.xml",
      b"<c r=\"A1\"><v>2</v></c>",
      @archive.Compression::Deflate,
    ),
  ])
  let arch_a = @archive.ZipArchive::open(@archive.ByteSource::from_bytes(zip_a))
  let arch_a_copy = @archive.ZipArchive::open(
    @archive.ByteSource::from_bytes(zip_a_copy),
  )
  let arch_b = @archive.ZipArchive::open(@archive.ByteSource::from_bytes(zip_b))
  let bytes_before = arch_a.bytes_read()
  let reads_before = arch_a.read_count()
  let digest_a = arch_a.central_directory_digest()
  assert_eq(arch_a.bytes_read(), bytes_before)
  assert_eq(arch_a.read_count(), reads_before)
  assert_true(digest_a.has_prefix("zip-cd:"))
  assert_eq(digest_a.length(), 7 + 32)
  assert_eq(digest_a, arch_a_copy.central_directory_digest())
  assert_true(digest_a != arch_b.central_directory_digest())
}
