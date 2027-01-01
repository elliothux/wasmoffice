///|
/// PDF stream filter decoders: FlateDecode (zlib + raw deflate + TIFF/PNG predictors),
/// ASCIIHexDecode, ASCII85Decode, and RunLengthDecode.
///
/// Unknown filters fail cleanly with `UnsupportedFilter(name)`. All decoders enforce `max_bytes`.

///|
fn adler32(data : BytesView) -> UInt32 {
  let mut s1 = 1U
  let mut s2 = 0U
  for i in 0..<data.length() {
    s1 = (s1 + data[i].to_uint()) % 65521U
    s2 = (s2 + s1) % 65521U
  }
  (s2 << 16) | s1
}

///|
fn read_u32_be(data : BytesView, pos : Int32) -> UInt32 {
  (data[pos].to_uint() << 24) |
  (data[pos + 1].to_uint() << 16) |
  (data[pos + 2].to_uint() << 8) |
  data[pos + 3].to_uint()
}

///|
fn map_inflate_error(
  err : @flate.InflateError,
  max_bytes : Int32,
) -> @model.PdfError {
  match err {
    @flate.InflateError(@flate.Cancelled, reason) => @model.Cancelled(reason~)
    @flate.InflateError(@flate.OutputLimitExceeded(observed~, ..), _) => {
      let actual = if observed > 2147483647UL {
        2147483647
      } else {
        observed.to_int()
      }
      @model.BudgetExceeded(
        kind="stream_decode_bytes",
        actual~,
        limit=max_bytes,
      )
    }
    @flate.InflateError(_, reason) =>
      @model.InvalidSyntax(reason="FlateDecode failed: \{reason}", offset=0)
  }
}

///|
fn is_zlib_header(data : BytesView) -> Bool {
  if data.length() < 2 {
    return false
  }
  let cmf = data[0].to_uint()
  let flg = data[1].to_uint()
  (cmf & 0x0FU) == 8U && cmf >> 4 <= 7U && ((cmf << 8) | flg) % 31U == 0U
}

///|
fn decode_zlib_or_raw_deflate(
  data : BytesView,
  max_bytes : Int32,
  cancel : @base.CancellationToken,
) -> Bytes raise @model.PdfError {
  if max_bytes < 0 {
    raise @model.BudgetExceeded(kind="stream_decode_bytes", actual=0, limit=0)
  }
  if cancel.is_cancelled() {
    raise @model.Cancelled(
      reason=match cancel.reason() {
        Some(r) => r
        None => "cancelled"
      },
    )
  }
  let cancelled_fn = () => cancel.is_cancelled()
  if is_zlib_header(data) {
    let flg = data[1].to_uint()
    if (flg & 0x20U) != 0U {
      raise @model.UnsupportedConstruct(
        reason="FlateDecode zlib preset dictionary is not supported",
      )
    }
    let body = data[2:]
    let try_zlib = try {
      let dec = @flate.inflate_prefix(
        body,
        max_output_bytes=max_bytes,
        cancelled=cancelled_fn,
      )
      Ok(dec)
    } catch {
      err => Err(err)
    }
    match try_zlib {
      Ok(dec) => {
        let consumed = dec.consumed
        if consumed + 4 <= body.length() {
          let expected = read_u32_be(body, consumed)
          let actual = adler32(dec.data[:])
          if actual != expected {
            raise @model.InvalidSyntax(
              reason="FlateDecode Adler-32 checksum mismatch",
              offset=2 + consumed,
            )
          }
        }
        return dec.data
      }
      Err(@flate.InflateError(@flate.Cancelled, reason)) =>
        raise @model.Cancelled(reason~)
      Err(@flate.InflateError(@flate.OutputLimitExceeded(..), _) as e) =>
        raise map_inflate_error(e, max_bytes)
      Err(_) => ()
    }
  }
  @flate.inflate_exact(data, max_output_bytes=max_bytes, cancelled=cancelled_fn) catch {
    err => raise map_inflate_error(err, max_bytes)
  }
}

///|
fn paeth_predictor(a : Int32, b : Int32, c : Int32) -> Int32 {
  let p = a + b - c
  let pa = (p - a).abs()
  let pb = (p - b).abs()
  let pc = (p - c).abs()
  if pa <= pb && pa <= pc {
    a
  } else if pb <= pc {
    b
  } else {
    c
  }
}

///|
fn decode_parms_int(
  parms : Array[(String, @model.PdfValue)],
  key : String,
  default_val : Int32,
) -> Int32 raise @model.PdfError {
  match @model.dict_entries_get(parms, key) {
    None => default_val
    Some(@model.Int(n)) if n >= 0L && n <= 2147483647L => n.to_int()
    _ =>
      raise @model.InvalidSyntax(
        reason="invalid /DecodeParms /\{key}",
        offset=0,
      )
  }
}

///|
fn apply_tiff_predictor2(
  data : Bytes,
  columns : Int32,
  colors : Int32,
  bpc : Int32,
  max_bytes : Int32,
) -> Bytes raise @model.PdfError {
  if data.length() > max_bytes {
    raise @model.BudgetExceeded(
      kind="stream_decode_bytes",
      actual=data.length(),
      limit=max_bytes,
    )
  }
  if columns <= 0 || colors <= 0 {
    raise @model.InvalidSyntax(
      reason="TIFF predictor requires positive /Columns and /Colors",
      offset=0,
    )
  }
  if bpc != 8 && bpc != 16 {
    raise @model.UnsupportedConstruct(
      reason="TIFF predictor /BitsPerComponent=\{bpc} is not supported",
    )
  }
  let bytes_per_sample = bpc / 8
  let samples_per_row = columns * colors
  let row_bytes = samples_per_row * bytes_per_sample
  if row_bytes <= 0 || data.length() % row_bytes != 0 {
    raise @model.InvalidSyntax(
      reason="TIFF predictor input length is not a multiple of row width",
      offset=0,
    )
  }
  let out : Array[Byte] = Array(capacity=data.length())
  for i in 0..<data.length() {
    out.push(data[i])
  }
  let rows = data.length() / row_bytes
  for row in 0..<rows {
    let base = row * row_bytes
    if bpc == 8 {
      for x in colors..<row_bytes {
        let sum = (out[base + x].to_int() + out[base + x - colors].to_int()) &
          0xFF
        out[base + x] = sum.to_byte()
      }
    } else {
      let step = colors * 2
      let mut x = step
      while x + 1 < row_bytes {
        let cur = (out[base + x].to_int() << 8) | out[base + x + 1].to_int()
        let prev = (out[base + x - step].to_int() << 8) |
          out[base + x - step + 1].to_int()
        let sum = (cur + prev) & 0xFFFF
        out[base + x] = ((sum >> 8) & 0xFF).to_byte()
        out[base + x + 1] = (sum & 0xFF).to_byte()
        x += 2
      }
    }
  }
  Bytes::from_array(out[:])
}

///|
fn apply_png_predictor(
  data : Bytes,
  columns : Int32,
  colors : Int32,
  bpc : Int32,
  max_bytes : Int32,
) -> Bytes raise @model.PdfError {
  if columns <= 0 || colors <= 0 || bpc <= 0 {
    raise @model.InvalidSyntax(
      reason="PNG predictor requires positive /Columns, /Colors, and /BitsPerComponent",
      offset=0,
    )
  }
  let bits_per_pixel_64 = colors.to_int64() * bpc.to_int64()
  let bits_per_row_64 = columns.to_int64() * bits_per_pixel_64
  let row_bytes_64 = (bits_per_row_64 + 7L) / 8L
  let bpp_64 = (bits_per_pixel_64 + 7L) / 8L
  if row_bytes_64 <= 0L || row_bytes_64 > 2147483646L || bpp_64 > 2147483646L {
    raise @model.BudgetExceeded(
      kind="stream_decode_bytes",
      actual=2147483647,
      limit=max_bytes,
    )
  }
  let row_bytes = row_bytes_64.to_int()
  let bpp = bpp_64.to_int()
  let stride = row_bytes + 1
  if data.is_empty() {
    return b""
  }
  if data.length() % stride != 0 {
    raise @model.InvalidSyntax(
      reason="PNG predictor data length \{data.length()} is not aligned to stride \{stride}",
      offset=0,
    )
  }
  let rows = data.length() / stride
  let out_len_64 = rows.to_int64() * row_bytes.to_int64()
  if out_len_64 > max_bytes.to_int64() {
    raise @model.BudgetExceeded(
      kind="stream_decode_bytes",
      actual=if out_len_64 > 2147483647L {
        2147483647
      } else {
        out_len_64.to_int()
      },
      limit=max_bytes,
    )
  }
  let out_len = out_len_64.to_int()
  let out : Array[Byte] = Array(capacity=out_len)
  for r in 0..<rows {
    let src_row = r * stride
    let filter = data[src_row].to_int()
    let dst_row = r * row_bytes
    for x in 0..<row_bytes {
      let raw = data[src_row + 1 + x].to_int()
      let left = if x >= bpp { out[dst_row + x - bpp].to_int() } else { 0 }
      let up = if r > 0 { out[dst_row - row_bytes + x].to_int() } else { 0 }
      let up_left = if r > 0 && x >= bpp {
        out[dst_row - row_bytes + x - bpp].to_int()
      } else {
        0
      }
      let decoded = match filter {
        0 => raw
        1 => (raw + left) & 0xFF
        2 => (raw + up) & 0xFF
        3 => (raw + ((left + up) >> 1)) & 0xFF
        4 => (raw + paeth_predictor(left, up, up_left)) & 0xFF
        _ =>
          raise @model.InvalidSyntax(
            reason="invalid PNG predictor row filter \{filter}",
            offset=src_row,
          )
      }
      out.push(decoded.to_byte())
    }
  }
  Bytes::from_array(out[:])
}

///|
fn apply_decode_parms(
  data : Bytes,
  parms : @model.PdfValue?,
  max_bytes : Int32,
) -> Bytes raise @model.PdfError {
  match parms {
    None | Some(@model.Null) => data
    Some(@model.Dict(entries)) => {
      let predictor = decode_parms_int(entries, "Predictor", 1)
      if predictor == 1 {
        return data
      }
      let columns = decode_parms_int(entries, "Columns", 1)
      let colors = decode_parms_int(entries, "Colors", 1)
      let bpc = decode_parms_int(entries, "BitsPerComponent", 8)
      if predictor == 2 {
        return apply_tiff_predictor2(data, columns, colors, bpc, max_bytes)
      }
      if predictor >= 10 && predictor <= 15 {
        return apply_png_predictor(data, columns, colors, bpc, max_bytes)
      }
      raise @model.UnsupportedConstruct(
        reason="unsupported FlateDecode predictor \{predictor}",
      )
    }
    _ =>
      raise @model.InvalidSyntax(
        reason="invalid /DecodeParms entry (expected dictionary)",
        offset=0,
      )
  }
}

///|
fn decode_ascii_hex(
  data : BytesView,
  max_bytes : Int32,
) -> Bytes raise @model.PdfError {
  let out : Array[Byte] = []
  let mut pending : Int32? = None
  for i in 0..<data.length() {
    let b = data[i]
    if b == b'>' {
      break
    }
    if @model.is_pdf_ws(b) {
      continue
    }
    match @model.pdf_hex_nibble(b) {
      Some(n) =>
        match pending {
          None => pending = Some(n)
          Some(hi) => {
            if out.length() >= max_bytes {
              raise @model.BudgetExceeded(
                kind="stream_decode_bytes",
                actual=out.length() + 1,
                limit=max_bytes,
              )
            }
            out.push(((hi << 4) | n).to_byte())
            pending = None
          }
        }
      None =>
        raise @model.InvalidSyntax(
          reason="invalid hex character in ASCIIHexDecode stream",
          offset=i,
        )
    }
  }
  if pending is Some(hi) {
    if out.length() >= max_bytes {
      raise @model.BudgetExceeded(
        kind="stream_decode_bytes",
        actual=out.length() + 1,
        limit=max_bytes,
      )
    }
    out.push((hi << 4).to_byte())
  }
  Bytes::from_array(out[:])
}

///|
fn push_checked(
  out : Array[Byte],
  b : Byte,
  max_bytes : Int32,
) -> Unit raise @model.PdfError {
  if out.length() >= max_bytes {
    raise @model.BudgetExceeded(
      kind="stream_decode_bytes",
      actual=out.length() + 1,
      limit=max_bytes,
    )
  }
  out.push(b)
}

///|
fn decode_ascii85(
  data : BytesView,
  max_bytes : Int32,
) -> Bytes raise @model.PdfError {
  let out : Array[Byte] = []
  let tuple : Array[UInt64] = []
  let mut i = 0
  let n = data.length()
  while i < n {
    let b = data[i]
    i += 1
    if @model.is_pdf_ws(b) {
      continue
    }
    if b == b'~' {
      if i < n && data[i] == b'>' {
        break
      }
      raise @model.InvalidSyntax(
        reason="invalid '~' sequence in ASCII85Decode stream",
        offset=i - 1,
      )
    }
    if b == b'z' {
      if !tuple.is_empty() {
        raise @model.InvalidSyntax(
          reason="'z' inside ASCII85Decode group",
          offset=i - 1,
        )
      }
      for _ in 0..<4 {
        push_checked(out, 0, max_bytes)
      }
      continue
    }
    if b < b'!' || b > b'u' {
      raise @model.InvalidSyntax(
        reason="invalid byte \{b.to_int()} in ASCII85Decode stream",
        offset=i - 1,
      )
    }
    tuple.push((b - b'!').to_uint64())
    if tuple.length() == 5 {
      let val = tuple[0] * 52200625UL +
        tuple[1] * 614125UL +
        tuple[2] * 7225UL +
        tuple[3] * 85UL +
        tuple[4]
      if val > 0xFFFFFFFFUL {
        raise @model.InvalidSyntax(
          reason="ASCII85Decode tuple overflow",
          offset=i - 1,
        )
      }
      push_checked(out, ((val >> 24) & 0xFFUL).to_byte(), max_bytes)
      push_checked(out, ((val >> 16) & 0xFFUL).to_byte(), max_bytes)
      push_checked(out, ((val >> 8) & 0xFFUL).to_byte(), max_bytes)
      push_checked(out, (val & 0xFFUL).to_byte(), max_bytes)
      tuple.clear()
    }
  }
  if tuple.length() == 1 {
    raise @model.InvalidSyntax(
      reason="truncated 1-byte final group in ASCII85Decode stream",
      offset=i,
    )
  }
  if tuple.length() >= 2 {
    let orig_len = tuple.length()
    while tuple.length() < 5 {
      tuple.push(84UL)
    }
    let val = tuple[0] * 52200625UL +
      tuple[1] * 614125UL +
      tuple[2] * 7225UL +
      tuple[3] * 85UL +
      tuple[4]
    let emit = orig_len - 1
    for k in 0..<emit {
      let shift = (3 - k) * 8
      push_checked(out, ((val >> shift) & 0xFFUL).to_byte(), max_bytes)
    }
  }
  Bytes::from_array(out[:])
}

///|
fn decode_run_length(
  data : BytesView,
  max_bytes : Int32,
) -> Bytes raise @model.PdfError {
  let out : Array[Byte] = []
  let mut i = 0
  let n = data.length()
  while i < n {
    let length_byte = data[i].to_int()
    i += 1
    if length_byte == 128 {
      break
    }
    if length_byte < 128 {
      let count = length_byte + 1
      if i + count > n {
        raise @model.InvalidSyntax(
          reason="truncated literal run in RunLengthDecode stream",
          offset=i,
        )
      }
      for k in 0..<count {
        push_checked(out, data[i + k], max_bytes)
      }
      i += count
    } else {
      let count = 257 - length_byte
      if i >= n {
        raise @model.InvalidSyntax(
          reason="truncated repeat run in RunLengthDecode stream",
          offset=i,
        )
      }
      let val = data[i]
      i += 1
      for _ in 0..<count {
        push_checked(out, val, max_bytes)
      }
    }
  }
  Bytes::from_array(out[:])
}

///|
/// Decode a PDF stream payload according to its `/Filter` and `/DecodeParms`.
fn decode_stream_bytes(
  dict : Array[(String, @model.PdfValue)],
  raw : BytesView,
  max_bytes : Int32,
  cancel : @base.CancellationToken,
) -> Bytes raise @model.PdfError {
  let filters : Array[String] = []
  match @model.dict_entries_get(dict, "Filter") {
    None | Some(@model.Null) => {
      if raw.length() > max_bytes {
        raise @model.BudgetExceeded(
          kind="stream_decode_bytes",
          actual=raw.length(),
          limit=max_bytes,
        )
      }
      return Bytes::from_iter(raw.iter())
    }
    Some(@model.Name(name)) => filters.push(name)
    Some(@model.Array(items)) =>
      for item in items {
        match item {
          @model.Name(name) => filters.push(name)
          _ =>
            raise @model.InvalidSyntax(
              reason="/Filter array entry must be a PDF name",
              offset=0,
            )
        }
      }
    _ =>
      raise @model.InvalidSyntax(
        reason="/Filter must be a name or array of names",
        offset=0,
      )
  }
  let parms_list : Array[@model.PdfValue?] = []
  match @model.dict_entries_get(dict, "DecodeParms") {
    None | Some(@model.Null) =>
      for _ in 0..<filters.length() {
        parms_list.push(None)
      }
    Some(@model.Dict(_) as d) => {
      parms_list.push(Some(d))
      for _ in 1..<filters.length() {
        parms_list.push(None)
      }
    }
    Some(@model.Array(items)) =>
      for i in 0..<filters.length() {
        if i < items.length() {
          parms_list.push(Some(items[i]))
        } else {
          parms_list.push(None)
        }
      }
    _ =>
      raise @model.InvalidSyntax(
        reason="/DecodeParms must be a dictionary or array",
        offset=0,
      )
  }
  let mut cur : Bytes = Bytes::from_iter(raw.iter())
  for i in 0..<filters.length() {
    if cancel.is_cancelled() {
      raise @model.Cancelled(
        reason=match cancel.reason() {
          Some(r) => r
          None => "cancelled"
        },
      )
    }
    let name = filters[i]
    let parms = parms_list[i]
    cur = match name {
      "FlateDecode" | "Fl" => {
        let inflated = decode_zlib_or_raw_deflate(cur[:], max_bytes, cancel)
        apply_decode_parms(inflated, parms, max_bytes)
      }
      "ASCIIHexDecode" | "AHx" => decode_ascii_hex(cur[:], max_bytes)
      "ASCII85Decode" | "A85" => decode_ascii85(cur[:], max_bytes)
      "RunLengthDecode" | "RL" => decode_run_length(cur[:], max_bytes)
      other => raise @model.UnsupportedFilter(name=other)
    }
  }
  cur
}
