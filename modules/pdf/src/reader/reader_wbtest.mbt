///|
/// White-box unit tests for PDF stream decoders, predictors, hybrid xref, and `/XRef` streams.

///|
fn wb_bytes(xs : Array[Int32]) -> Bytes {
  Bytes::from_array(xs.map(x => x.to_byte())[:])
}

///|
fn wb_zlib_compress(payload : Bytes) -> Bytes {
  let raw = @flate.deflate_all(payload[:])
  let sum = adler32(payload[:])
  let out : Array[Byte] = Array(capacity=raw.length() + 6)
  out.push(0x78)
  out.push(0x9C)
  for i in 0..<raw.length() {
    out.push(raw[i])
  }
  out.push(((sum >> 24) & 0xFFU).to_byte())
  out.push(((sum >> 16) & 0xFFU).to_byte())
  out.push(((sum >> 8) & 0xFFU).to_byte())
  out.push((sum & 0xFFU).to_byte())
  Bytes::from_array(out[:])
}

///|
fn wb_ascii_bytes(s : String) -> Bytes {
  let out : Array[Byte] = Array(capacity=s.length())
  for i in 0..<s.length() {
    out.push(s[i].to_int().to_byte())
  }
  Bytes::from_array(out[:])
}

///|
fn wb_concat_parts(parts : Array[Bytes]) -> Bytes {
  let out : Array[Byte] = []
  for p in parts {
    for i in 0..<p.length() {
      out.push(p[i])
    }
  }
  Bytes::from_array(out[:])
}

///|
fn wb_build_pdf_with_obj(
  objects : Array[(Int32, Bytes)],
  trailer_extras : String,
) -> (Bytes, Array[Int32]) {
  let buf : Array[Byte] = []
  let push_str = (s : String) => {
    for i in 0..<s.length() {
      buf.push(s[i].to_int().to_byte())
    }
  }
  let push_bytes = (b : Bytes) => {
    for i in 0..<b.length() {
      buf.push(b[i])
    }
  }
  push_str("%PDF-1.7\n")
  let offsets : Array[Int32] = []
  let mut max_num = 0
  for item in objects {
    let (num, body) = item
    if num > max_num {
      max_num = num
    }
    offsets.push(buf.length())
    push_str("\{num} 0 obj\n")
    push_bytes(body)
    push_str("\nendobj\n")
  }
  let xref_off = buf.length()
  push_str("xref\n0 \{max_num + 1}\n0000000000 65535 f\r\n")
  for off in offsets {
    let s = off.to_string()
    let mut pad = 10 - s.length()
    while pad > 0 {
      buf.push(b'0')
      pad -= 1
    }
    push_str("\{s} 00000 n\r\n")
  }
  push_str(
    "trailer\n<< /Size \{max_num + 1} \{trailer_extras} >>\nstartxref\n\{xref_off}\n%%EOF\n",
  )
  (Bytes::from_array(buf[:]), offsets)
}

///|
test "FlateDecode handles zlib, raw deflate fallback, PNG predictor 12, and TIFF predictor 2" {
  let cancel = @base.CancellationToken::new()
  let sample = wb_ascii_bytes("Hello WasmOffice PDF FlateDecode stream!")
  let zlib_bytes = wb_zlib_compress(sample)
  let raw_bytes = @flate.deflate_all(sample[:])
  let dict : Array[(String, @model.PdfValue)] = [
    ("Filter", @model.Name("FlateDecode")),
  ]
  assert_eq(decode_stream_bytes(dict, zlib_bytes[:], 1024, cancel), sample)
  assert_eq(decode_stream_bytes(dict, raw_bytes[:], 1024, cancel), sample)
  // PNG predictor 12 (Up): 2 rows of 4 bytes each.
  let png_encoded = wb_zlib_compress(
    wb_bytes([2, 1, 2, 3, 4, 2, 10, 20, 30, 40]),
  )
  let png_dict : Array[(String, @model.PdfValue)] = [
    ("Filter", @model.Name("FlateDecode")),
    (
      "DecodeParms",
      @model.Dict([
        ("Predictor", @model.Int(12L)),
        ("Columns", @model.Int(4L)),
        ("Colors", @model.Int(1L)),
        ("BitsPerComponent", @model.Int(8L)),
      ]),
    ),
  ]
  assert_eq(
    decode_stream_bytes(png_dict, png_encoded[:], 1024, cancel),
    wb_bytes([1, 2, 3, 4, 11, 22, 33, 44]),
  )
  // TIFF predictor 2 (8-bit horizontal differencing): 2 rows of 4 bytes each.
  let tiff_encoded = wb_zlib_compress(wb_bytes([10, 5, 2, 3, 1, 1, 1, 1]))
  let tiff_dict : Array[(String, @model.PdfValue)] = [
    ("Filter", @model.Name("FlateDecode")),
    (
      "DecodeParms",
      @model.Dict([
        ("Predictor", @model.Int(2L)),
        ("Columns", @model.Int(4L)),
        ("Colors", @model.Int(1L)),
        ("BitsPerComponent", @model.Int(8L)),
      ]),
    ),
  ]
  assert_eq(
    decode_stream_bytes(tiff_dict, tiff_encoded[:], 1024, cancel),
    wb_bytes([10, 15, 17, 20, 1, 2, 3, 4]),
  )
}

///|
test "ASCIIHexDecode, ASCII85Decode, RunLengthDecode, unsupported filters, and bomb budget" {
  let cancel = @base.CancellationToken::new()
  // ASCIIHexDecode with whitespace and odd trailing nibble.
  let hex_dict : Array[(String, @model.PdfValue)] = [
    ("Filter", @model.Name("ASCIIHexDecode")),
  ]
  assert_eq(
    decode_stream_bytes(
      hex_dict,
      wb_ascii_bytes("48 65 6c 6c 6f 5>")[:],
      64,
      cancel,
    ),
    wb_bytes([0x48, 0x65, 0x6c, 0x6c, 0x6f, 0x50]),
  )
  // ASCII85Decode with 'z' zero group and "Man " -> "9jqo^".
  let a85_dict : Array[(String, @model.PdfValue)] = [
    ("Filter", @model.Name("ASCII85Decode")),
  ]
  assert_eq(
    decode_stream_bytes(a85_dict, wb_ascii_bytes("9jqo^z~>")[:], 64, cancel),
    b"Man \x00\x00\x00\x00",
  )
  // RunLengthDecode: literal 2 bytes ("Hi"), repeat '!' 3 times, EOD 128.
  let rl_dict : Array[(String, @model.PdfValue)] = [
    ("Filter", @model.Name("RunLengthDecode")),
  ]
  assert_eq(
    decode_stream_bytes(
      rl_dict,
      wb_bytes([1, 72, 105, 254, 33, 128]),
      64,
      cancel,
    ),
    wb_ascii_bytes("Hi!!!"),
  )
  // Unknown filters return UnsupportedFilter cleanly without panic.
  for fname in ["JPXDecode", "JBIG2Decode", "CCITTFaxDecode", "DCTDecode"] {
    let udict : Array[(String, @model.PdfValue)] = [
      ("Filter", @model.Name(fname)),
    ]
    let res : Result[Bytes, @model.PdfError] = Ok(
      decode_stream_bytes(udict, b"abc"[:], 64, cancel),
    ) catch {
      err => Err(err)
    }
    assert_eq(res, Err(@model.UnsupportedFilter(name=fname)))
  }
  // Decompression bomb exceeding max_bytes raises BudgetExceeded.
  let big : Array[Byte] = Array(capacity=2048)
  for _ in 0..<2048 {
    big.push(b'A')
  }
  let compressed_big = wb_zlib_compress(Bytes::from_array(big[:]))
  let flate_dict : Array[(String, @model.PdfValue)] = [
    ("Filter", @model.Name("FlateDecode")),
  ]
  let bomb_res : Result[Bytes, @model.PdfError] = Ok(
    decode_stream_bytes(flate_dict, compressed_big[:], 128, cancel),
  ) catch {
    err => Err(err)
  }
  guard bomb_res is Err(@model.BudgetExceeded(..)) else {
    fail("expected BudgetExceeded for FlateDecode bomb")
  }
}

///|
test "FlateDecode + PNG predictor 12 XRef stream and compressed ObjStm" {
  // ObjStm (obj 4) holds Catalog (obj 1), Pages (obj 2), and Page 1 (obj 3).
  let obj1 = "<< /Type /Catalog /Pages 2 0 R >>"
  let obj2 = "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 500 700] >>"
  let obj3 = "<< /Type /Page /Parent 2 0 R /Rotate 90 >>"
  let header = "1 0 2 \{obj1.length() + 1} 3 \{obj1.length() + 1 + obj2.length() + 1} "
  let first = header.length()
  let objstm_raw = wb_ascii_bytes("\{header}\{obj1} \{obj2} \{obj3}")
  let objstm_z = wb_zlib_compress(objstm_raw)
  let buf : Array[Byte] = []
  let push_str = (s : String) => {
    for i in 0..<s.length() {
      buf.push(s[i].to_int().to_byte())
    }
  }
  let push_bytes = (b : Bytes) => {
    for i in 0..<b.length() {
      buf.push(b[i])
    }
  }
  push_str("%PDF-1.6\n")
  let off_objstm = buf.length()
  push_str(
    "4 0 obj\n<< /Type /ObjStm /N 3 /First \{first} /Filter /FlateDecode /Length \{objstm_z.length()} >>\nstream\n",
  )
  push_bytes(objstm_z)
  push_str("\nendstream\nendobj\n")
  let off_xref = buf.length()
  // Build XRef rows: [type, f1(2 bytes BE), f2(1 byte)] -> 4 bytes/row + 1 PNG filter byte (Up = 2).
  let raw_rows : Array[Byte] = [
    // obj 0: free
    0,
    0,
    0,
    255,
    // obj 1: compressed in obj 4 idx 0
    2,
    0,
    4,
    0,
    // obj 2: compressed in obj 4 idx 1
    2,
    0,
    4,
    1,
    // obj 3: compressed in obj 4 idx 2
    2,
    0,
    4,
    2,
    // obj 4: in use at off_objstm
    1,
    ((off_objstm >> 8) & 0xFF).to_byte(),
    (off_objstm & 0xFF).to_byte(),
    0,
    // obj 5: xref stream at off_xref
    1,
    ((off_xref >> 8) & 0xFF).to_byte(),
    (off_xref & 0xFF).to_byte(),
    0,
  ]
  let row_w = 4
  let png_rows : Array[Byte] = []
  for r in 0..<6 {
    png_rows.push(2) // PNG Up filter
    for c in 0..<row_w {
      let cur = raw_rows[r * row_w + c].to_int()
      let up = if r == 0 { 0 } else { raw_rows[(r - 1) * row_w + c].to_int() }
      png_rows.push(((cur - up) & 0xFF).to_byte())
    }
  }
  let xref_z = wb_zlib_compress(Bytes::from_array(png_rows[:]))
  push_str(
    "5 0 obj\n<< /Type /XRef /Size 6 /Root 1 0 R /W [1 2 1] /Filter /FlateDecode /DecodeParms << /Columns 4 /Predictor 12 >> /Length \{xref_z.length()} >>\nstream\n",
  )
  push_bytes(xref_z)
  push_str("\nendstream\nendobj\nstartxref\n\{off_xref}\n%%EOF\n")
  let pdf = Bytes::from_array(buf[:])
  let c = PdfContainer::open_bytes(pdf)
  assert_eq(c.pages().length(), 1)
  assert_eq(c.pages()[0].effective_rotate, 90)
  assert_eq(c.pages()[0].media_box.urx, 500.0)
  assert_eq(c.trailer().xref_style, @model.XRefStream)
  assert_eq(c.metrics().decoded_content_streams, 0)
  assert_eq(c.metrics().decoded_image_streams, 0)
  assert_eq(c.metrics().xref_sections_parsed, 1)
}

///|
test "hybrid-reference PDF with /XRefStm and cycle detection" {
  let obj1 = wb_ascii_bytes("<< /Type /Catalog /Pages 2 0 R >>")
  let obj2 = wb_ascii_bytes(
    "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 612 792] >>",
  )
  let obj3_raw = "<< /Type /Page /Parent 2 0 R /Rotate 180 >>"
  let header = "3 0 "
  let objstm_raw = wb_ascii_bytes("\{header}\{obj3_raw}")
  let buf : Array[Byte] = []
  let push_str = (s : String) => {
    for i in 0..<s.length() {
      buf.push(s[i].to_int().to_byte())
    }
  }
  let push_bytes = (b : Bytes) => {
    for i in 0..<b.length() {
      buf.push(b[i])
    }
  }
  push_str("%PDF-1.5\n")
  let off1 = buf.length()
  push_str("1 0 obj\n")
  push_bytes(obj1)
  push_str("\nendobj\n")
  let off2 = buf.length()
  push_str("2 0 obj\n")
  push_bytes(obj2)
  push_str("\nendobj\n")
  let off4 = buf.length()
  push_str(
    "4 0 obj\n<< /Type /ObjStm /N 1 /First \{header.length()} /Length \{objstm_raw.length()} >>\nstream\n",
  )
  push_bytes(objstm_raw)
  push_str("\nendstream\nendobj\n")
  let off_xref_stm = buf.length()
  // XRefStm defines only obj 3 (compressed in obj 4, idx 0).
  let stm_data = wb_bytes([2, 0, 4, 0])
  push_str(
    "5 0 obj\n<< /Type /XRef /Size 6 /Index [3 1] /W [1 2 1] /Length 4 >>\nstream\n",
  )
  push_bytes(stm_data)
  push_str("\nendstream\nendobj\n")
  let off_classic = buf.length()
  let pad10 = (v : Int32) => {
    let s = v.to_string()
    let sb = StringBuilder()
    let mut k = 10 - s.length()
    while k > 0 {
      sb.write_char('0')
      k -= 1
    }
    sb.write_string(s)
    sb.to_string()
  }
  push_str("xref\n0 6\n0000000000 65535 f\r\n")
  push_str("\{pad10(off1)} 00000 n\r\n")
  push_str("\{pad10(off2)} 00000 n\r\n")
  push_str("0000000000 65535 f\r\n")
  push_str("\{pad10(off4)} 00000 n\r\n")
  push_str("\{pad10(off_xref_stm)} 00000 n\r\n")
  push_str(
    "trailer\n<< /Size 6 /Root 1 0 R /XRefStm \{off_xref_stm} >>\nstartxref\n\{off_classic}\n%%EOF\n",
  )
  let pdf = Bytes::from_array(buf[:])
  let c = PdfContainer::open_bytes(pdf)
  assert_eq(c.trailer().is_hybrid, true)
  assert_eq(c.pages().length(), 1)
  assert_eq(c.pages()[0].effective_rotate, 180)
  assert_eq(c.metrics().xref_sections_parsed, 2)
  // Hybrid /XRefStm MUST count toward max_xref_sections.
  let lim_res : Result[PdfContainer, @model.PdfError] = Ok(
    PdfContainer::open_bytes(pdf, limits={
      ..@model.PdfLimits::default(),
      max_xref_sections: 1,
    }),
  ) catch {
    err => Err(err)
  }
  guard lim_res is Err(@model.BudgetExceeded(kind="pdf_xref_sections", ..)) else {
    fail("expected BudgetExceeded for hybrid /XRefStm section limit")
  }
  // Incremental update rotating obj 3 to 270 overrides older hybrid /XRefStm entry.
  let inc_buf : Array[Byte] = []
  for i in 0..<pdf.length() {
    inc_buf.push(pdf[i])
  }
  let push_inc = (s : String) => {
    for i in 0..<s.length() {
      inc_buf.push(s[i].to_int().to_byte())
    }
  }
  let off_obj3_new = inc_buf.length()
  push_inc("3 0 obj\n<< /Type /Page /Parent 2 0 R /Rotate 270 >>\nendobj\n")
  let off_xref_new = inc_buf.length()
  push_inc(
    "xref\n3 1\n\{pad10(off_obj3_new)} 00000 n\r\ntrailer\n<< /Size 6 /Root 1 0 R /Prev \{off_classic} >>\nstartxref\n\{off_xref_new}\n%%EOF\n",
  )
  let c_inc = PdfContainer::open_bytes(Bytes::from_array(inc_buf[:]))
  assert_eq(c_inc.trailer().is_hybrid, true)
  assert_eq(c_inc.pages().length(), 1)
  assert_eq(c_inc.pages()[0].effective_rotate, 270)
  assert_eq(c_inc.metrics().xref_sections_parsed, 3)
  // Incremental update freeing obj 3 MUST NOT let older /Prev /XRefStm resurrect it.
  let free_buf : Array[Byte] = []
  for i in 0..<pdf.length() {
    free_buf.push(pdf[i])
  }
  let push_free = (s : String) => {
    for i in 0..<s.length() {
      free_buf.push(s[i].to_int().to_byte())
    }
  }
  let off_xref_free = free_buf.length()
  push_free(
    "xref\n3 1\n0000000000 65535 f\r\ntrailer\n<< /Size 6 /Root 1 0 R /Prev \{off_classic} >>\nstartxref\n\{off_xref_free}\n%%EOF\n",
  )
  let free_res : Result[PdfContainer, @model.PdfError] = Ok(
    PdfContainer::open_bytes(Bytes::from_array(free_buf[:])),
  ) catch {
    err => Err(err)
  }
  guard free_res is Err(@model.InvalidObject(obj_num=3, ..)) else {
    fail("expected InvalidObject when newer revision frees obj 3")
  }
  // Cycle in /Pages tree must raise InvalidObject instead of looping.
  let (cyclic, _) = wb_build_pdf_with_obj(
    [
      (1, wb_ascii_bytes("<< /Type /Catalog /Pages 2 0 R >>")),
      (
        2,
        wb_ascii_bytes(
          "<< /Type /Pages /Kids [2 0 R] /Count 1 /MediaBox [0 0 100 100] >>",
        ),
      ),
    ],
    "/Root 1 0 R",
  )
  let cyc_res : Result[PdfContainer, @model.PdfError] = Ok(
    PdfContainer::open_bytes(cyclic),
  ) catch {
    err => Err(err)
  }
  guard cyc_res is Err(@model.InvalidObject(..)) else {
    fail("expected InvalidObject for /Pages cycle")
  }
  // Pre-cancelled open must fail with Cancelled.
  let cancel = @base.CancellationToken::new()
  cancel.cancel(reason="abort open")
  let can_res : Result[PdfContainer, @model.PdfError] = Ok(
    PdfContainer::open_bytes(wb_concat_parts([pdf]), cancel~),
  ) catch {
    err => Err(err)
  }
  guard can_res is Err(@model.Cancelled(..)) else {
    fail("expected Cancelled on open_bytes")
  }
}

///|
test "cyclic /Length and cyclic /ObjStm raise InvalidObject without stack overflow" {
  // Case 1: self-referential /Length 4 0 R on stream object 4.
  let (self_len_pdf, _) = wb_build_pdf_with_obj(
    [
      (1, wb_ascii_bytes("<< /Type /Catalog /Pages 2 0 R >>")),
      (
        2,
        wb_ascii_bytes(
          "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 100 100] >>",
        ),
      ),
      (3, wb_ascii_bytes("<< /Type /Page /Parent 2 0 R >>")),
      (4, wb_ascii_bytes("<< /Length 4 0 R >>\nstream\nabc\nendstream")),
    ],
    "/Root 1 0 R",
  )
  let c_len = PdfContainer::open_bytes(self_len_pdf)
  let r_len : Result[@model.PdfValue, @model.PdfError] = Ok(
    c_len.resolve_object(@model.PdfObjRef::new(4, 0)),
  ) catch {
    err => Err(err)
  }
  assert_eq(
    r_len,
    Err(
      @model.InvalidObject(
        obj_num=4,
        gen_num=0,
        reason="cyclic object resolution",
      ),
    ),
  )
  // Second call still fails cleanly with the same error (resolving marker cleared).
  let r_len2 : Result[@model.PdfValue, @model.PdfError] = Ok(
    c_len.resolve_object(@model.PdfObjRef::new(4, 0)),
  ) catch {
    err => Err(err)
  }
  assert_eq(r_len2, r_len)

  // Case 2: self-cyclic /ObjStm (4 -> 4) and mutually cyclic /ObjStm (4 <-> 5).
  let build_xref_stm_pdf = (rows : Array[Byte], size : Int32) => {
    let buf : Array[Byte] = []
    let push_s = (s : String) => {
      for i in 0..<s.length() {
        buf.push(s[i].to_int().to_byte())
      }
    }
    push_s("%PDF-1.5\n")
    let off1 = buf.length()
    push_s("1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n")
    let off2 = buf.length()
    push_s(
      "2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 100 100] >>\nendobj\n",
    )
    let off3 = buf.length()
    push_s("3 0 obj\n<< /Type /Page /Parent 2 0 R >>\nendobj\n")
    let off_xref = buf.length()
    let all_rows : Array[Byte] = [
      0,
      0,
      0,
      255,
      1,
      ((off1 >> 8) & 0xFF).to_byte(),
      (off1 & 0xFF).to_byte(),
      0,
      1,
      ((off2 >> 8) & 0xFF).to_byte(),
      (off2 & 0xFF).to_byte(),
      0,
      1,
      ((off3 >> 8) & 0xFF).to_byte(),
      (off3 & 0xFF).to_byte(),
      0,
    ]
    for b in rows {
      all_rows.push(b)
    }
    all_rows.push(1)
    all_rows.push(((off_xref >> 8) & 0xFF).to_byte())
    all_rows.push((off_xref & 0xFF).to_byte())
    all_rows.push(0)
    push_s(
      "\{size - 1} 0 obj\n<< /Type /XRef /Size \{size} /Root 1 0 R /W [1 2 1] /Length \{all_rows.length()} >>\nstream\n",
    )
    for b in all_rows {
      buf.push(b)
    }
    push_s("\nendstream\nendobj\nstartxref\n\{off_xref}\n%%EOF\n")
    Bytes::from_array(buf[:])
  }
  let self_objstm_pdf = build_xref_stm_pdf([2, 0, 4, 0], 6)
  let c_self = PdfContainer::open_bytes(self_objstm_pdf)
  let r_self : Result[@model.PdfValue, @model.PdfError] = Ok(
    c_self.resolve_object(@model.PdfObjRef::new(4, 0)),
  ) catch {
    err => Err(err)
  }
  assert_eq(
    r_self,
    Err(
      @model.InvalidObject(
        obj_num=4,
        gen_num=0,
        reason="cyclic object resolution",
      ),
    ),
  )
  let mutual_objstm_pdf = build_xref_stm_pdf([2, 0, 5, 0, 2, 0, 4, 0], 7)
  let c_mut = PdfContainer::open_bytes(mutual_objstm_pdf)
  let r_mut : Result[@model.PdfValue, @model.PdfError] = Ok(
    c_mut.resolve_object(@model.PdfObjRef::new(4, 0)),
  ) catch {
    err => Err(err)
  }
  assert_eq(
    r_mut,
    Err(
      @model.InvalidObject(
        obj_num=4,
        gen_num=0,
        reason="cyclic object resolution",
      ),
    ),
  )
}

///|
test "unsorted /ObjStm offsets parse accurately and clear_caches drops cached entries" {
  let obj1 = "<< /Type /Catalog /Pages 2 0 R >>"
  let obj2 = "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 200 300] >>"
  let obj3 = "<< /Type /Page /Parent 2 0 R /Rotate 90 >>"
  // Deliberately list header pairs out of offset order: obj3, obj1, obj2.
  let off_obj1 = 0
  let off_obj2 = obj1.length() + 1
  let off_obj3 = off_obj2 + obj2.length() + 1
  let header = "3 \{off_obj3} 1 \{off_obj1} 2 \{off_obj2} "
  let objstm_raw = wb_ascii_bytes("\{header}\{obj1} \{obj2} \{obj3}")
  let buf : Array[Byte] = []
  let push_s = (s : String) => {
    for i in 0..<s.length() {
      buf.push(s[i].to_int().to_byte())
    }
  }
  push_s("%PDF-1.5\n")
  let off4 = buf.length()
  push_s(
    "4 0 obj\n<< /Type /ObjStm /N 3 /First \{header.length()} /Length \{objstm_raw.length()} >>\nstream\n",
  )
  for i in 0..<objstm_raw.length() {
    buf.push(objstm_raw[i])
  }
  push_s("\nendstream\nendobj\n")
  let off_xref = buf.length()
  let rows : Array[Byte] = [
    0,
    0,
    0,
    255,
    2,
    0,
    4,
    1,
    2,
    0,
    4,
    2,
    2,
    0,
    4,
    0,
    1,
    ((off4 >> 8) & 0xFF).to_byte(),
    (off4 & 0xFF).to_byte(),
    0,
    1,
    ((off_xref >> 8) & 0xFF).to_byte(),
    (off_xref & 0xFF).to_byte(),
    0,
  ]
  push_s(
    "5 0 obj\n<< /Type /XRef /Size 6 /Root 1 0 R /W [1 2 1] /Length \{rows.length()} >>\nstream\n",
  )
  for b in rows {
    buf.push(b)
  }
  push_s("\nendstream\nendobj\nstartxref\n\{off_xref}\n%%EOF\n")
  let c = PdfContainer::open_bytes(Bytes::from_array(buf[:]))
  assert_eq(c.pages().length(), 1)
  assert_eq(c.pages()[0].effective_rotate, 90)
  assert_eq(c.pages()[0].media_box.ury, 300.0)
  assert_true(!c.object_cache.is_empty())
  assert_true(!c.objstm_cache.is_empty())
  c.clear_caches()
  assert_true(c.object_cache.is_empty())
  assert_true(c.raw_dict_cache.is_empty())
  assert_true(c.objstm_cache.is_empty())
  assert_true(c.resolving.is_empty())
  assert_eq(
    c.resolve_object(@model.PdfObjRef::new(3, 0)).dict_get("Rotate"),
    Some(@model.Int(90L)),
  )
}
