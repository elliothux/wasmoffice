///|
fn wb_push_bytes(out : Array[Byte], bytes : Bytes) -> Unit {
  for b in bytes {
    out.push(b)
  }
}

///|
fn wb_push_u16be(out : Array[Byte], value : Int32) -> Unit {
  out.push(((value >> 8) & 0xff).to_byte())
  out.push((value & 0xff).to_byte())
}

///|
fn wb_push_u32be(out : Array[Byte], value : Int32) -> Unit {
  out.push(((value >> 24) & 0xff).to_byte())
  out.push(((value >> 16) & 0xff).to_byte())
  out.push(((value >> 8) & 0xff).to_byte())
  out.push((value & 0xff).to_byte())
}

///|
fn wb_push_u16le(out : Array[Byte], value : Int32) -> Unit {
  out.push((value & 0xff).to_byte())
  out.push(((value >> 8) & 0xff).to_byte())
}

///|
fn wb_push_u32le(out : Array[Byte], value : Int32) -> Unit {
  out.push((value & 0xff).to_byte())
  out.push(((value >> 8) & 0xff).to_byte())
  out.push(((value >> 16) & 0xff).to_byte())
  out.push(((value >> 24) & 0xff).to_byte())
}

///|
fn wb_make_dc_dht(th : Int32) -> Bytes {
  let out : Array[Byte] = [0xff, 0xc4, 0x00, 0x1c, th.to_byte()]
  // 9 codes of length 4 bits (categories 0..8)
  wb_push_bytes(
    out, b"\x00\x00\x00\x09\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00",
  )
  for c in 0..<9 {
    out.push(c.to_byte())
  }
  Bytes::from_array(out)
}

///|
fn wb_make_ac_dht(th : Int32) -> Bytes {
  let out : Array[Byte] = [0xff, 0xc4, 0x00, 0x14, (0x10 | th).to_byte()]
  // 1 code of length 1 bit: symbol 0 (EOB)
  wb_push_bytes(
    out, b"\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00",
  )
  Bytes::from_array(out)
}

///|
fn wb_encode_dc_only_blocks(
  dc_values_per_block : Array[(Int32, Int32)],
  nc : Int32,
) -> Bytes {
  let out : Array[Byte] = []
  let mut bits = 0
  let mut count = 0
  let emit = (code : Int32, len : Int32) => {
    bits = (bits << len) | code
    count += len
    while count >= 8 {
      count -= 8
      let b = (bits >> count) & 0xff
      out.push(b.to_byte())
      if b == 0xff {
        out.push(b'\x00')
      }
    }
  }
  let prev = Array::make(nc, 0)
  for item in dc_values_per_block {
    let (ci, target) = item
    let diff = target - prev[ci]
    prev[ci] = target
    let mut cat = 0
    let mut tmp = if diff < 0 { -diff } else { diff }
    while tmp > 0 {
      cat += 1
      tmp = tmp >> 1
    }
    emit(cat, 4)
    if cat > 0 {
      emit(if diff > 0 { diff } else { diff + ((1 << cat) - 1) }, cat)
    }
    emit(0, 1)
  }
  if count > 0 {
    let pad = 8 - count
    let b = ((bits << pad) | ((1 << pad) - 1)) & 0xff
    out.push(b.to_byte())
    if b == 0xff {
      out.push(b'\x00')
    }
  }
  Bytes::from_array(out)
}

///|
fn wb_make_app_segment(marker : Byte, payload : Bytes) -> Bytes {
  let out : Array[Byte] = [0xff, marker]
  wb_push_u16be(out, payload.length() + 2)
  wb_push_bytes(out, payload)
  Bytes::from_array(out)
}

///|
fn wb_make_camera_exif_app1(orientation : Int32) -> Bytes {
  // TIFF LE header with IFD0 containing Orientation (0x0112), XResolution=300dpi (0x011a),
  // ResolutionUnit=2 (0x0128), plus a non-zero next-IFD pointer (IFD1 thumbnail).
  let tiff : Array[Byte] = []
  wb_push_bytes(tiff, b"II\x2a\x00")
  wb_push_u32le(tiff, 8)
  wb_push_u16le(tiff, 3)
  // Entry 0: Orientation (SHORT, count=1, value=orientation)
  wb_push_u16le(tiff, 0x0112)
  wb_push_u16le(tiff, 3)
  wb_push_u32le(tiff, 1)
  wb_push_u16le(tiff, orientation)
  wb_push_u16le(tiff, 0)
  // Entry 1: XResolution (RATIONAL, count=1, offset=50)
  wb_push_u16le(tiff, 0x011a)
  wb_push_u16le(tiff, 5)
  wb_push_u32le(tiff, 1)
  wb_push_u32le(tiff, 50)
  // Entry 2: ResolutionUnit (SHORT, count=1, value=2)
  wb_push_u16le(tiff, 0x0128)
  wb_push_u16le(tiff, 3)
  wb_push_u32le(tiff, 1)
  wb_push_u16le(tiff, 2)
  wb_push_u16le(tiff, 0)
  // Next IFD offset = 58 (IFD1 present)
  wb_push_u32le(tiff, 58)
  // Offset 50: 300/1
  wb_push_u32le(tiff, 300)
  wb_push_u32le(tiff, 1)
  // Offset 58: IFD1 with 0 entries + next=0
  wb_push_u16le(tiff, 0)
  wb_push_u32le(tiff, 0)
  let payload : Array[Byte] = []
  wb_push_bytes(payload, b"Exif\x00\x00")
  wb_push_bytes(payload, Bytes::from_array(tiff))
  wb_make_app_segment(0xe1, Bytes::from_array(payload))
}

///|
fn wb_make_dqt_ones() -> Bytes {
  let out : Array[Byte] = [0xff, 0xdb, 0x00, 0x43, 0x00]
  for _ in 0..<64 {
    out.push(b'\x08')
  }
  Bytes::from_array(out)
}

///|
fn wb_make_jpeg_solid(
  width : Int32,
  height : Int32,
  sof_marker : Byte,
  ids : Array[Int32],
  sampling : Array[Int32],
  dc_values : Array[Int32],
  extra_markers : Array[Bytes],
  dht_selector~ : Int32 = 0,
  trailing~ : Bytes = b"",
  non_interleaved~ : Bool = false,
) -> Bytes {
  let nc = ids.length()
  let out : Array[Byte] = [0xff, 0xd8]
  for seg in extra_markers {
    wb_push_bytes(out, seg)
  }
  wb_push_bytes(out, wb_make_dqt_ones())
  wb_push_bytes(out, [0xff, sof_marker])
  wb_push_u16be(out, 8 + nc * 3)
  out.push(b'\x08')
  wb_push_u16be(out, height)
  wb_push_u16be(out, width)
  out.push(nc.to_byte())
  let mut max_h = 1
  let mut max_v = 1
  for i in 0..<nc {
    let sh = sampling[i] >> 4
    let sv = sampling[i] & 0x0f
    max_h = max_h.max(sh)
    max_v = max_v.max(sv)
    out.push(ids[i].to_byte())
    out.push(sampling[i].to_byte())
    out.push(b'\x00')
  }
  wb_push_bytes(out, wb_make_dc_dht(dht_selector))
  wb_push_bytes(out, wb_make_ac_dht(dht_selector))
  if non_interleaved {
    for ci in 0..<nc {
      wb_push_bytes(out, [0xff, 0xda])
      wb_push_u16be(out, 8)
      out.push(b'\x01')
      out.push(ids[ci].to_byte())
      out.push(((dht_selector << 4) | dht_selector).to_byte())
      wb_push_bytes(out, b"\x00\x3f\x00")
      let sh = sampling[ci] >> 4
      let sv = sampling[ci] & 0x0f
      let cw = (width * sh + max_h - 1) / max_h
      let ch = (height * sv + max_v - 1) / max_v
      let bx = (cw + 7) / 8
      let by = (ch + 7) / 8
      let blocks : Array[(Int32, Int32)] = []
      for _ in 0..<(bx * by) {
        blocks.push((0, dc_values[ci]))
      }
      wb_push_bytes(out, wb_encode_dc_only_blocks(blocks, 1))
    }
  } else {
    let mx = (width + max_h * 8 - 1) / (max_h * 8)
    let my = (height + max_v * 8 - 1) / (max_v * 8)
    wb_push_bytes(out, [0xff, 0xda])
    wb_push_u16be(out, 6 + nc * 2)
    out.push(nc.to_byte())
    for ci in 0..<nc {
      out.push(ids[ci].to_byte())
      out.push(((dht_selector << 4) | dht_selector).to_byte())
    }
    wb_push_bytes(out, b"\x00\x3f\x00")
    let blocks : Array[(Int32, Int32)] = []
    for _ in 0..<(mx * my) {
      for ci in 0..<nc {
        let count = (sampling[ci] >> 4) * (sampling[ci] & 0x0f)
        for _ in 0..<count {
          blocks.push((ci, dc_values[ci]))
        }
      }
    }
    wb_push_bytes(out, wb_encode_dc_only_blocks(blocks, nc))
  }
  wb_push_bytes(out, b"\xff\xd9")
  wb_push_bytes(out, trailing)
  Bytes::from_array(out)
}

///|
fn wb_make_png_chunk(tag : Bytes, data : Bytes) -> Bytes {
  let out : Array[Byte] = []
  wb_push_u32be(out, data.length())
  let body : Array[Byte] = []
  wb_push_bytes(body, tag)
  wb_push_bytes(body, data)
  wb_push_bytes(out, Bytes::from_array(body))
  let crc = @checksum.Crc32()
  crc.update(Bytes::from_array(body)[:])
  wb_push_u32be(out, crc.finish().reinterpret_as_int())
  Bytes::from_array(out)
}

///|
fn wb_insert_png_chunks(png : Bytes, extra : Array[Bytes]) -> Bytes {
  let out : Array[Byte] = []
  // Keep signature (8) + IHDR chunk (25) = 33 bytes
  wb_push_bytes(out, png[0:33].to_owned())
  for chunk in extra {
    wb_push_bytes(out, chunk)
  }
  wb_push_bytes(out, png[33:].to_owned())
  Bytes::from_array(out)
}

///|
test "decode_raster decodes camera EXIF, XMP, ICC, Photoshop, and trailing JPEG while decode_plain_raster stays strict" {
  let xmp = wb_make_app_segment(
    0xe1, b"http://ns.adobe.com/xap/1.0/\x00<x:xmpmeta/>",
  )
  let icc = wb_make_app_segment(0xe2, b"ICC_PROFILE\x00\x01\x01dummy-icc")
  let iptc = wb_make_app_segment(0xed, b"Photoshop 3.0\x008BIM")
  let exif6 = wb_make_camera_exif_app1(6)
  // Build 16x8 solid-left-dark/right-bright image via two MCUs (or 16x8 solid red-ish YCbCr).
  // DC = 128 => pixel = 128 + 128 = 256 -> wait, quantization=8 so dc_val = -32 => -256?
  // With qt=8: coeff = dc_val * 8; DC pixel = 128 + coeff / 8 = 128 + dc_val.
  // So dc_val = [0, -64, 96] gives Y=128, Cb=64, Cr=224 -> strong red/orange.
  let jpg = wb_make_jpeg_solid(
    16,
    8,
    0xc0,
    [1, 2, 3],
    [0x11, 0x11, 0x11],
    [0, -64, 96],
    [exif6, xmp, icc, iptc],
    trailing=b"\x0d\x0a",
  )
  // Browser parity invariant: decode_plain_raster MUST keep deferring ICC/XMP/camera EXIF JPEGs.
  assert_true(decode_plain_raster(jpg, exif_orientation=true) is None)
  // Lenient EXIF orientation reads 6 despite IFD1 & 300dpi density tags.
  assert_eq(lenient_exif_orientation(jpg), 6)
  assert_eq(
    raster_display_dimensions(jpg, exif_orientation=true),
    Some((8, 16)),
  )
  // Headless decode rotates 16x8 -> 8x16 with expected reddish pixel.
  guard decode_raster(jpg, exif_orientation=true) is Some((w, h, rgba)) else {
    fail("Expected decode_raster to decode ICC/XMP/EXIF/trailing JPEG")
  }
  assert_eq((w, h, rgba.length()), (8, 16, 8 * 16 * 4))
  assert_true(rgba[0].to_int() > 220)
  assert_true(rgba[2].to_int() < 50)
  assert_eq(rgba[3], b'\xff')
}

///|
test "decode_raster decodes component IDs [0,1,2], SOF1, Adobe RGB, RGB IDs, CMYK, YCCK, 4:4:0, and multi-scan JPEGs" {
  // 1) Component IDs [0, 1, 2] YCbCr
  let ids012 = wb_make_jpeg_solid(
    8,
    8,
    0xc0,
    [0, 1, 2],
    [0x11, 0x11, 0x11],
    [0, -64, 96],
    [],
  )
  guard decode_raster(ids012) is Some((w1, h1, p1)) else {
    fail("Failed to decode [0,1,2] JPEG")
  }
  assert_eq((w1, h1), (8, 8))
  assert_true(p1[0].to_int() > 220 && p1[2].to_int() < 50)

  // 2) SOF1 (0xC1) with Huffman table selector 2
  let sof1 = wb_make_jpeg_solid(
    8,
    8,
    0xc1,
    [1, 2, 3],
    [0x11, 0x11, 0x11],
    [0, -64, 96],
    [],
    dht_selector=2,
  )
  guard decode_raster(sof1) is Some((w2, h2, p2)) else {
    fail("Failed to decode SOF1 with th=2 JPEG")
  }
  assert_eq((w2, h2), (8, 8))
  assert_true(p2[0].to_int() > 220 && p2[2].to_int() < 50)

  // 3) Adobe APP14 RGB (transform = 0): DC=[100, -100, -80] -> RGB=(228, 28, 48)
  let adobe_rgb = wb_make_app_segment(
    0xee, b"Adobe\x00\x64\x00\x00\x00\x00\x00",
  )
  let rgb_jpg = wb_make_jpeg_solid(
    8,
    8,
    0xc0,
    [1, 2, 3],
    [0x11, 0x11, 0x11],
    [100, -100, -80],
    [adobe_rgb],
  )
  guard decode_raster(rgb_jpg) is Some((w3, h3, p3)) else {
    fail("Failed to decode Adobe RGB JPEG")
  }
  assert_eq((w3, h3), (8, 8))
  assert_true(
    p3[0].to_int() > 210 && p3[1].to_int() < 50 && p3[2].to_int() < 70,
  )

  // 4) Unmarked ['R','G','B'] JPEG: DC=[-100, 100, -100] -> RGB=(28, 228, 28)
  let rgb_ids_jpg = wb_make_jpeg_solid(
    8,
    8,
    0xc0,
    [82, 71, 66],
    [0x11, 0x11, 0x11],
    [-100, 100, -100],
    [],
  )
  guard decode_raster(rgb_ids_jpg) is Some((_, _, p4)) else {
    fail("Failed to decode RGB component ID JPEG")
  }
  assert_true(
    p4[0].to_int() < 50 && p4[1].to_int() > 210 && p4[2].to_int() < 50,
  )

  // 5) 4-component CMYK (transform=0): pure cyan ink => C_inv=0, M_inv=255, Y_inv=255, K_inv=255
  let cmyk_jpg = wb_make_jpeg_solid(
    8,
    8,
    0xc0,
    [1, 2, 3, 4],
    [0x11, 0x11, 0x11, 0x11],
    [-128, 127, 127, 127],
    [adobe_rgb],
  )
  guard decode_raster(cmyk_jpg) is Some((_, _, p5)) else {
    fail("Failed to decode CMYK JPEG")
  }
  assert_true(
    p5[0].to_int() < 15 && p5[1].to_int() > 240 && p5[2].to_int() > 240,
  )

  // 6) 4-component YCCK (transform=2): white paper => Y=255(127), Cb=128(0), Cr=128(0), K_inv=255(127)
  let adobe_ycck = wb_make_app_segment(
    0xee, b"Adobe\x00\x64\x00\x00\x00\x00\x02",
  )
  let ycck_jpg = wb_make_jpeg_solid(
    8,
    8,
    0xc0,
    [1, 2, 3, 4],
    [0x11, 0x11, 0x11, 0x11],
    [127, 0, 0, 127],
    [adobe_ycck],
  )
  guard decode_raster(ycck_jpg) is Some((_, _, p6)) else {
    fail("Failed to decode YCCK JPEG")
  }
  assert_true(
    p6[0].to_int() > 240 && p6[1].to_int() > 240 && p6[2].to_int() > 240,
  )

  // 7) 4:4:0 sampling (1x2)
  let s440 = wb_make_jpeg_solid(
    8,
    16,
    0xc0,
    [1, 2, 3],
    [0x12, 0x11, 0x11],
    [0, 96, -64],
    [],
  )
  guard decode_raster(s440) is Some((w7, h7, p7)) else {
    fail("Failed to decode 4:4:0 JPEG")
  }
  assert_eq((w7, h7), (8, 16))
  assert_true(p7[2].to_int() > 220 && p7[0].to_int() < 50)

  // 8) Non-interleaved multi-scan baseline JPEG
  let multiscan = wb_make_jpeg_solid(
    8,
    8,
    0xc0,
    [1, 2, 3],
    [0x11, 0x11, 0x11],
    [0, -64, 96],
    [],
    non_interleaved=true,
  )
  guard decode_raster(multiscan) is Some((w8, h8, p8)) else {
    fail("Failed to decode non-interleaved multi-scan JPEG")
  }
  assert_eq((w8, h8), (8, 8))
  assert_true(p8[0].to_int() > 220 && p8[2].to_int() < 50)
}

///|
test "decode_raster decodes PNG with iCCP/iDOT/gAMA/alpha-tie/trailing, GIF, BMP, and downsamples oversized images" {
  // Semi-transparent pixel where alpha rounding tie occurs: (1, 0, 0, 128)
  let base_png = encode_png(
    2, 2, b"\x20\x80\xe0\x80\x20\x80\xe0\x80\x20\x80\xe0\x80\x20\x80\xe0\x80",
  )
  let rich_png_body = wb_insert_png_chunks(base_png, [
    wb_make_png_chunk(b"iCCP", b"sRGB\x00\x00\x78\x9c\x03\x00\x00\x00\x00\x01"),
    wb_make_png_chunk(b"iDOT", b"\x00\x00\x00\x02\x00\x00\x00\x00"),
    wb_make_png_chunk(b"gAMA", b"\x00\x00\x7a\x26"),
  ])
  let rich_png : Array[Byte] = []
  wb_push_bytes(rich_png, rich_png_body)
  wb_push_bytes(rich_png, b"\x00\x00")
  let rich_png_bytes = Bytes::from_array(rich_png)
  // Browser parity invariant: decode_plain_raster MUST return None for iCCP/gAMA/trailing PNG.
  assert_true(decode_plain_raster(rich_png_bytes) is None)
  guard decode_raster(rich_png_bytes) is Some((pw, ph, prgba)) else {
    fail("Expected decode_raster to decode iCCP/iDOT/gAMA/trailing PNG")
  }
  assert_eq((pw, ph), (2, 2))
  assert_eq(
    (prgba[0], prgba[1], prgba[2], prgba[3]),
    (b'\x20', b'\x80', b'\xe0', b'\x80'),
  )

  // GIF89a 1x1 red pixel
  let gif = b"GIF89a\x01\x00\x01\x00\x80\x00\x00\xff\x00\x00\x00\x00\x00\x2c\x00\x00\x00\x00\x01\x00\x01\x00\x00\x02\x02\x44\x01\x00\x3b"
  guard decode_raster(gif) is Some((gw, gh, grgba)) else {
    fail("Expected decode_raster to decode GIF")
  }
  assert_eq((gw, gh), (1, 1))
  assert_eq(
    (grgba[0], grgba[1], grgba[2], grgba[3]),
    (b'\xff', b'\x00', b'\x00', b'\xff'),
  )

  // 24-bit uncompressed BMP 1x1 blue pixel (BGR = 255, 0, 0)
  let bmp = b"BM\x3a\x00\x00\x00\x00\x00\x00\x00\x36\x00\x00\x00\x28\x00\x00\x00\x01\x00\x00\x00\x01\x00\x00\x00\x01\x00\x18\x00\x00\x00\x00\x00\x04\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\xff\x00\x00\x00"
  guard decode_raster(bmp) is Some((bw, bh, brgba)) else {
    fail("Expected decode_raster to decode BMP")
  }
  assert_eq((bw, bh), (1, 1))
  assert_eq(
    (brgba[0], brgba[1], brgba[2], brgba[3]),
    (b'\x00', b'\x00', b'\xff', b'\xff'),
  )

  // Aspect-preserving fit & downsample
  let (fw, fh) = fit_raster_dimensions(4000, 2000, 1000, 1_000_000)
  assert_eq((fw, fh), (1000, 500))
  let (fw2, fh2) = fit_raster_dimensions(4000, 4000, 4096, 1_000_000)
  assert_true(fw2.to_int64() * fh2.to_int64() <= 1_000_000L && fw2 == fh2)
  let down = downsample_rgba(2, 1, b"\xff\x00\x00\xff\x00\x00\xff\xff", 1, 1)
  assert_eq(down.length(), 4)
  assert_true(
    down[0].to_int() >= 127 && down[2].to_int() >= 127 && down[3] == b'\xff',
  )
}
