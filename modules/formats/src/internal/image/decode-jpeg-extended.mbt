///|
let jpeg_ext_zigzag : Array[Int32] = [
  0, 1, 8, 16, 9, 2, 3, 10, 17, 24, 32, 25, 18, 11, 4, 5, 12, 19, 26, 33, 40, 48,
  41, 34, 27, 20, 13, 6, 7, 14, 21, 28, 35, 42, 49, 56, 57, 50, 43, 36, 29, 22, 15,
  23, 30, 37, 44, 51, 58, 59, 52, 45, 38, 31, 39, 46, 53, 60, 61, 54, 47, 55, 62,
  63,
]

///|
let jpeg_ext_max_dim : Int32 = 16384

///|
let jpeg_ext_max_pixels : Int64 = 67_108_864L

///|
let jpeg_ext_max_bytes : Int64 = 268_435_456L

///|
priv struct JpegExtHuff {
  counts : Array[Int32]
  first_code : Array[Int32]
  first_symbol : Array[Int32]
  symbols : Array[Int32]
  max_bits : Int32
}

///|
fn jpeg_ext_empty_huff() -> JpegExtHuff {
  { counts: [], first_code: [], first_symbol: [], symbols: [], max_bits: 0, }
}

///|
fn jpeg_ext_build_huff(
  counts : Array[Int32],
  symbols : Array[Int32],
) -> JpegExtHuff? {
  let mut max_bits = 0
  let mut remaining = 1
  for i in 0..<16 {
    if counts[i] > 0 {
      max_bits = i + 1
    }
    remaining = (remaining << 1) - counts[i]
    if remaining < 0 {
      return None
    }
  }
  if max_bits == 0 {
    return None
  }
  let first_code = Array::make(16, 0)
  let first_symbol = Array::make(16, 0)
  let mut code = 0
  let mut sym = 0
  for i in 0..<16 {
    first_code[i] = code
    first_symbol[i] = sym
    sym += counts[i]
    code = (code + counts[i]) << 1
  }
  Some({ counts, first_code, first_symbol, symbols, max_bits, })
}

///|
priv struct JpegExtBits {
  data : Bytes
  mut pos : Int32
  mut bit_pos : Int32
}

///|
fn JpegExtBits::read_bits(self : JpegExtBits, count : Int32) -> Int32? {
  if count == 0 {
    return Some(0)
  }
  let mut needed = count
  let mut result = 0
  while needed > 0 {
    if self.pos >= self.data.length() {
      return None
    }
    let byte = self.data[self.pos].to_int()
    let left = 8 - self.bit_pos
    let take = if needed < left { needed } else { left }
    let val = (byte >> (left - take)) & ((1 << take) - 1)
    result = (result << take) | val
    needed -= take
    if take == left {
      self.pos += 1
      self.bit_pos = 0
    } else {
      self.bit_pos += take
    }
  }
  Some(result)
}

///|
fn jpeg_ext_huff_decode(ht : JpegExtHuff, reader : JpegExtBits) -> Int32? {
  let mut code = 0
  for i in 0..<ht.max_bits {
    guard reader.read_bits(1) is Some(bit) else { return None }
    code = (code << 1) | bit
    let index = code - ht.first_code[i]
    if index >= 0 && index < ht.counts[i] {
      return Some(ht.symbols[ht.first_symbol[i] + index])
    }
  }
  None
}

///|
fn jpeg_ext_segment(data : Bytes, offset : Int32) -> (Int32, Int32, Int32)? {
  let mut pos = offset
  guard pos < data.length() && data[pos] == b'\xff' else { return None }
  while pos < data.length() && data[pos] == b'\xff' {
    pos += 1
  }
  guard pos < data.length() else { return None }
  let marker = data[pos].to_int()
  pos += 1
  if marker == 0xd9 {
    return Some((marker, pos, pos))
  }
  if marker == 0 ||
    marker == 0xd8 ||
    marker == 0x01 ||
    (marker >= 0xd0 && marker <= 0xd7) {
    return None
  }
  guard data.length() - pos >= 2 else { return None }
  let length = (data[pos].to_int() << 8) | data[pos + 1].to_int()
  guard length >= 2 && length <= data.length() - pos else { return None }
  Some((marker, pos + 2, pos + length))
}

///|
fn jpeg_ext_scan_entropy(
  data : Bytes,
  start : Int32,
  restart_interval : Int32,
) -> (Array[Bytes], Int32)? {
  let segments : Array[Bytes] = []
  let mut buf : Array[Byte] = []
  let mut pos = start
  let mut next_restart = 0
  let mut total_bytes = 0L
  while pos < data.length() {
    let b = data[pos]
    if b != b'\xff' {
      total_bytes += 1L
      if total_bytes > jpeg_ext_max_bytes {
        return None
      }
      buf.push(b)
      pos += 1
      continue
    }
    let marker_start = pos
    pos += 1
    if pos >= data.length() {
      return None
    }
    if data[pos] == b'\x00' {
      total_bytes += 1L
      if total_bytes > jpeg_ext_max_bytes {
        return None
      }
      buf.push(b'\xff')
      pos += 1
      continue
    }
    while pos < data.length() && data[pos] == b'\xff' {
      pos += 1
    }
    if pos >= data.length() {
      return None
    }
    let marker = data[pos].to_int()
    pos += 1
    if marker >= 0xd0 && marker <= 0xd7 {
      if restart_interval > 0 && marker == 0xd0 + next_restart {
        segments.push(Bytes::from_array(buf))
        buf = []
        next_restart = (next_restart + 1) % 8
      } else {
        return None
      }
    } else {
      segments.push(Bytes::from_array(buf))
      return Some((segments, marker_start))
    }
  }
  None
}

///|
fn jpeg_ext_decode_block(
  reader : JpegExtBits,
  dc_ht : JpegExtHuff,
  ac_ht : JpegExtHuff,
  qt : Array[Int32],
  pred : Int32,
  extended : Bool,
) -> (Int32, Array[Int32])? {
  let block = Array::make(64, 0)
  guard jpeg_ext_huff_decode(dc_ht, reader) is Some(cat) else { return None }
  let max_dc = if extended { 15 } else { 11 }
  guard cat <= max_dc else { return None }
  let dc_val = if cat == 0 {
    pred
  } else {
    guard reader.read_bits(cat) is Some(bits) else { return None }
    let half = 1 << (cat - 1)
    let diff = if bits < half { bits - ((1 << cat) - 1) } else { bits }
    pred + diff
  }
  block[0] = dc_val * qt[0]
  let mut k = 1
  while k < 64 {
    guard jpeg_ext_huff_decode(ac_ht, reader) is Some(sym) else { return None }
    if sym == 0 {
      break
    }
    let rs = sym >> 4
    let sz = sym & 0x0f
    if sz == 0 {
      if rs != 15 {
        return None
      }
      k += 16
      if k > 64 {
        return None
      }
      continue
    }
    if sz > 10 && !extended {
      return None
    }
    if sz > 14 {
      return None
    }
    k += rs
    if k >= 64 {
      return None
    }
    guard reader.read_bits(sz) is Some(bits) else { return None }
    let half = 1 << (sz - 1)
    let val = if bits < half { bits - ((1 << sz) - 1) } else { bits }
    let zi = jpeg_ext_zigzag[k]
    block[zi] = val * qt[zi]
    k += 1
  }
  Some((dc_val, jpeg_idct(block)))
}

///|
fn jpeg_ext_ycbcr_to_rgb(
  y : Int32,
  cb : Int32,
  cr : Int32,
) -> (Int32, Int32, Int32) {
  let cb_off = cb - 128
  let cr_off = cr - 128
  let r = y + ((91881 * cr_off + 32768) >> 16)
  let g = y + ((-22554 * cb_off - 46802 * cr_off + 32768) >> 16)
  let b = y + ((116130 * cb_off + 32768) >> 16)
  (r.max(0).min(255), g.max(0).min(255), b.max(0).min(255))
}

///|
fn jpeg_ext_sample_plane(
  plane : FixedArray[Byte],
  stride : Int32,
  plane_w : Int32,
  plane_h : Int32,
  x : Int32,
  y : Int32,
  ch : Int32,
  cv : Int32,
  max_h : Int32,
  max_v : Int32,
) -> Int32 {
  if ch == max_h && cv == max_v {
    return plane[y * stride + x].to_int()
  }
  let fx = if plane_w <= 1 {
    0.0
  } else {
    ((x.to_double() + 0.5) * ch.to_double() / max_h.to_double() - 0.5)
    .max(0.0)
    .min((plane_w - 1).to_double())
  }
  let fy = if plane_h <= 1 {
    0.0
  } else {
    ((y.to_double() + 0.5) * cv.to_double() / max_v.to_double() - 0.5)
    .max(0.0)
    .min((plane_h - 1).to_double())
  }
  let x0 = fx.floor().to_int()
  let y0 = fy.floor().to_int()
  let x1 = (x0 + 1).min(plane_w - 1)
  let y1 = (y0 + 1).min(plane_h - 1)
  let dx = fx - x0.to_double()
  let dy = fy - y0.to_double()
  let p00 = plane[y0 * stride + x0].to_int().to_double()
  let p10 = plane[y0 * stride + x1].to_int().to_double()
  let p01 = plane[y1 * stride + x0].to_int().to_double()
  let p11 = plane[y1 * stride + x1].to_int().to_double()
  let top = p00 + (p10 - p00) * dx
  let bottom = p01 + (p11 - p01) * dx
  (top + (bottom - top) * dy).round().to_int().max(0).min(255)
}

///|
fn jpeg_ext_assemble_rgba(
  width : Int32,
  height : Int32,
  ids : Array[Int32],
  hs : Array[Int32],
  vs : Array[Int32],
  max_h : Int32,
  max_v : Int32,
  strides : Array[Int32],
  planes : Array[FixedArray[Byte]],
  adobe_transform : Int32,
) -> Bytes {
  let nc = ids.length()
  let plane_ws = Array::makei(nc, ci => (width * hs[ci] + max_h - 1) / max_h)
  let plane_hs = Array::makei(nc, ci => (height * vs[ci] + max_v - 1) / max_v)
  let is_rgb = nc == 3 &&
    (adobe_transform == 0 || (adobe_transform == -1 && ids == [82, 71, 66]))
  let out = FixedArray::make(width * height * 4, b'\xff')
  for y in 0..<height {
    for x in 0..<width {
      let off = (y * width + x) * 4
      if nc == 1 {
        let v = planes[0][y * strides[0] + x]
        out[off] = v
        out[off + 1] = v
        out[off + 2] = v
      } else if nc == 3 {
        let c0 = jpeg_ext_sample_plane(
          planes[0],
          strides[0],
          plane_ws[0],
          plane_hs[0],
          x,
          y,
          hs[0],
          vs[0],
          max_h,
          max_v,
        )
        let c1 = jpeg_ext_sample_plane(
          planes[1],
          strides[1],
          plane_ws[1],
          plane_hs[1],
          x,
          y,
          hs[1],
          vs[1],
          max_h,
          max_v,
        )
        let c2 = jpeg_ext_sample_plane(
          planes[2],
          strides[2],
          plane_ws[2],
          plane_hs[2],
          x,
          y,
          hs[2],
          vs[2],
          max_h,
          max_v,
        )
        let (r, g, b) = if is_rgb {
          (c0, c1, c2)
        } else {
          jpeg_ext_ycbcr_to_rgb(c0, c1, c2)
        }
        out[off] = r.to_byte()
        out[off + 1] = g.to_byte()
        out[off + 2] = b.to_byte()
      } else {
        let c0 = jpeg_ext_sample_plane(
          planes[0],
          strides[0],
          plane_ws[0],
          plane_hs[0],
          x,
          y,
          hs[0],
          vs[0],
          max_h,
          max_v,
        )
        let c1 = jpeg_ext_sample_plane(
          planes[1],
          strides[1],
          plane_ws[1],
          plane_hs[1],
          x,
          y,
          hs[1],
          vs[1],
          max_h,
          max_v,
        )
        let c2 = jpeg_ext_sample_plane(
          planes[2],
          strides[2],
          plane_ws[2],
          plane_hs[2],
          x,
          y,
          hs[2],
          vs[2],
          max_h,
          max_v,
        )
        let k_inv = jpeg_ext_sample_plane(
          planes[3],
          strides[3],
          plane_ws[3],
          plane_hs[3],
          x,
          y,
          hs[3],
          vs[3],
          max_h,
          max_v,
        )
        let (ri, gi, bi) = if adobe_transform == 2 {
          jpeg_ext_ycbcr_to_rgb(c0, c1, c2)
        } else {
          (c0, c1, c2)
        }
        out[off] = ((ri * k_inv + 127) / 255).to_byte()
        out[off + 1] = ((gi * k_inv + 127) / 255).to_byte()
        out[off + 2] = ((bi * k_inv + 127) / 255).to_byte()
      }
      out[off + 3] = b'\xff'
    }
  }
  Bytes::from_array(out)
}

///|
/// Bounded 8-bit baseline (SOF0) and extended-sequential (SOF1) JPEG decoder
/// supporting arbitrary component IDs, 4 Huffman tables, non-interleaved
/// multi-scan files, general sampling factors (e.g. 4:4:0, 4:1:1), Adobe RGB,
/// CMYK, and YCCK.
fn decode_jpeg_extended(data : Bytes) -> (Int32, Int32, Bytes)? {
  guard data.length() >= 4 && data[0] == b'\xff' && data[1] == b'\xd8' else {
    return None
  }
  let mut pos = 2
  let mut width = 0
  let mut height = 0
  let mut extended = false
  let mut ids : Array[Int32] = []
  let mut hs : Array[Int32] = []
  let mut vs : Array[Int32] = []
  let mut q_sel : Array[Int32] = []
  let mut max_h = 1
  let mut max_v = 1
  let mut strides : Array[Int32] = []
  let mut planes : Array[FixedArray[Byte]] = []
  let mut seen_comp : Array[Bool] = []
  let qt = Array::make(4, Array::make(0, 0))
  let dc_ht = Array::make(4, jpeg_ext_empty_huff())
  let ac_ht = Array::make(4, jpeg_ext_empty_huff())
  let mut restart_interval = 0
  let mut adobe_transform = -1
  let mut total_plane_bytes = 0L
  while pos < data.length() {
    guard jpeg_ext_segment(data, pos) is Some((marker, start, end)) else {
      return None
    }
    if marker == 0xd9 {
      break
    } else if marker == 0xdb {
      let mut p = start
      if p == end {
        return None
      }
      while p < end {
        let info = data[p].to_int()
        p += 1
        let pq = info >> 4
        let tq = info & 0x0f
        let elem_size = if pq == 0 {
          1
        } else if pq == 1 {
          2
        } else {
          return None
        }
        if tq >= 4 || end - p < 64 * elem_size {
          return None
        }
        let table = Array::make(64, 0)
        for i in 0..<64 {
          let v = if pq == 0 {
            data[p + i].to_int()
          } else {
            (data[p + i * 2].to_int() << 8) | data[p + i * 2 + 1].to_int()
          }
          if v == 0 {
            return None
          }
          table[jpeg_ext_zigzag[i]] = v
        }
        qt[tq] = table
        p += 64 * elem_size
      }
      pos = end
    } else if marker == 0xc0 || marker == 0xc1 {
      guard width == 0 && end - start >= 6 && data[start] == b'\x08' else {
        return None
      }
      let h = (data[start + 1].to_int() << 8) | data[start + 2].to_int()
      let w = (data[start + 3].to_int() << 8) | data[start + 4].to_int()
      let nc = data[start + 5].to_int()
      guard (nc == 1 || nc == 3 || nc == 4) &&
        end - start == 6 + nc * 3 &&
        w > 0 &&
        h > 0 &&
        w <= jpeg_ext_max_dim &&
        h <= jpeg_ext_max_dim &&
        w.to_int64() * h.to_int64() <= jpeg_ext_max_pixels else {
        return None
      }
      extended = marker == 0xc1
      width = w
      height = h
      ids = Array::make(nc, 0)
      hs = Array::make(nc, 1)
      vs = Array::make(nc, 1)
      q_sel = Array::make(nc, 0)
      max_h = 1
      max_v = 1
      for i in 0..<nc {
        let base = start + 6 + i * 3
        let id = data[base].to_int()
        let samp = data[base + 1].to_int()
        let ch = samp >> 4
        let cv = samp & 0x0f
        let tq = data[base + 2].to_int()
        guard ch >= 1 && ch <= 4 && cv >= 1 && cv <= 4 && tq < 4 else {
          return None
        }
        for j in 0..<i {
          if ids[j] == id {
            return None
          }
        }
        ids[i] = id
        hs[i] = ch
        vs[i] = cv
        q_sel[i] = tq
        max_h = max_h.max(ch)
        max_v = max_v.max(cv)
      }
      if nc == 1 {
        hs[0] = 1
        vs[0] = 1
        max_h = 1
        max_v = 1
      }
      let mcus_x = (width + max_h * 8 - 1) / (max_h * 8)
      let mcus_y = (height + max_v * 8 - 1) / (max_v * 8)
      strides = Array::make(nc, 0)
      planes = Array::make(nc, FixedArray::make(0, b'\x00'))
      seen_comp = Array::make(nc, false)
      for i in 0..<nc {
        let sw = mcus_x * hs[i] * 8
        let sh = mcus_y * vs[i] * 8
        let plane_bytes = sw.to_int64() * sh.to_int64()
        total_plane_bytes += plane_bytes
        if total_plane_bytes > jpeg_ext_max_bytes {
          return None
        }
        strides[i] = sw
        planes[i] = FixedArray::make(plane_bytes.to_int(), b'\x00')
      }
      pos = end
    } else if marker == 0xc4 {
      let mut p = start
      if p == end {
        return None
      }
      while p < end {
        if end - p < 17 {
          return None
        }
        let info = data[p].to_int()
        p += 1
        let tc = info >> 4
        let th = info & 0x0f
        if tc > 1 || th > 3 {
          return None
        }
        let counts = Array::make(16, 0)
        let mut total = 0
        for i in 0..<16 {
          counts[i] = data[p + i].to_int()
          total += counts[i]
        }
        p += 16
        if total > 256 || total > end - p {
          return None
        }
        let syms = Array::make(total, 0)
        for i in 0..<total {
          syms[i] = data[p + i].to_int()
        }
        p += total
        guard jpeg_ext_build_huff(counts, syms) is Some(table) else {
          return None
        }
        if tc == 0 {
          dc_ht[th] = table
        } else {
          ac_ht[th] = table
        }
      }
      pos = end
    } else if marker == 0xdd {
      guard end - start == 2 else { return None }
      restart_interval = (data[start].to_int() << 8) | data[start + 1].to_int()
      pos = end
    } else if marker == 0xee &&
      end - start >= 12 &&
      data[start:start + 5] == b"Adobe" {
      adobe_transform = data[start + 11].to_int()
      pos = end
    } else if marker == 0xda {
      let nc = ids.length()
      guard width > 0 && nc > 0 && end - start >= 6 else { return None }
      let scan_nc = data[start].to_int()
      guard scan_nc >= 1 &&
        scan_nc <= nc &&
        end - start == 4 + scan_nc * 2 &&
        data[end - 3] == b'\x00' &&
        data[end - 2] == b'\x3f' &&
        data[end - 1] == b'\x00' else {
        return None
      }
      let scan_ci = Array::make(scan_nc, 0)
      let scan_dc = Array::make(scan_nc, 0)
      let scan_ac = Array::make(scan_nc, 0)
      let mut blocks_per_mcu = 0
      for sc in 0..<scan_nc {
        let id = data[start + 1 + sc * 2].to_int()
        let sel = data[start + 2 + sc * 2].to_int()
        let dc = sel >> 4
        let ac = sel & 0x0f
        let mut found = -1
        for j in 0..<nc {
          if ids[j] == id {
            found = j
          }
        }
        guard found >= 0 &&
          dc < 4 &&
          ac < 4 &&
          dc_ht[dc].max_bits > 0 &&
          ac_ht[ac].max_bits > 0 &&
          qt[q_sel[found]].length() == 64 else {
          return None
        }
        for prev in 0..<sc {
          if scan_ci[prev] == found {
            return None
          }
        }
        scan_ci[sc] = found
        scan_dc[sc] = dc
        scan_ac[sc] = ac
        seen_comp[found] = true
        blocks_per_mcu += if scan_nc == 1 { 1 } else { hs[found] * vs[found] }
      }
      if scan_nc > 1 && blocks_per_mcu > 10 {
        return None
      }
      guard jpeg_ext_scan_entropy(data, end, restart_interval)
        is Some((segments, next_pos)) else {
        return None
      }
      let (mcus_x, mcus_y) = if scan_nc == 1 {
        let ci = scan_ci[0]
        let comp_w = (width * hs[ci] + max_h - 1) / max_h
        let comp_h = (height * vs[ci] + max_v - 1) / max_v
        ((comp_w + 7) / 8, (comp_h + 7) / 8)
      } else {
        (
          (width + max_h * 8 - 1) / (max_h * 8),
          (height + max_v * 8 - 1) / (max_v * 8),
        )
      }
      let preds = Array::make(nc, 0)
      let mut seg_idx = 0
      if segments.is_empty() {
        return None
      }
      let mut reader : JpegExtBits = { data: segments[0], pos: 0, bit_pos: 0, }
      let mut mcu_count = 0
      let total_mcus = mcus_x * mcus_y
      for my in 0..<mcus_y {
        for mx in 0..<mcus_x {
          for sc in 0..<scan_nc {
            let ci = scan_ci[sc]
            let v_blocks = if scan_nc == 1 { 1 } else { vs[ci] }
            let h_blocks = if scan_nc == 1 { 1 } else { hs[ci] }
            for vy in 0..<v_blocks {
              for vx in 0..<h_blocks {
                guard jpeg_ext_decode_block(
                    reader,
                    dc_ht[scan_dc[sc]],
                    ac_ht[scan_ac[sc]],
                    qt[q_sel[ci]],
                    preds[ci],
                    extended,
                  )
                  is Some((ndc, pixels)) else {
                  return None
                }
                preds[ci] = ndc
                let bx = (mx * h_blocks + vx) * 8
                let by = (my * v_blocks + vy) * 8
                let stride = strides[ci]
                let plane = planes[ci]
                for py in 0..<8 {
                  for px in 0..<8 {
                    plane[(by + py) * stride + bx + px] = pixels[py * 8 + px].to_byte()
                  }
                }
              }
            }
          }
          mcu_count += 1
          if restart_interval > 0 &&
            mcu_count % restart_interval == 0 &&
            mcu_count < total_mcus {
            seg_idx += 1
            if seg_idx >= segments.length() {
              return None
            }
            reader = { data: segments[seg_idx], pos: 0, bit_pos: 0, }
            for i in 0..<nc {
              preds[i] = 0
            }
          }
        }
      }
      pos = next_pos
    } else if (marker >= 0xe0 && marker <= 0xef) || marker == 0xfe {
      pos = end
    } else {
      return None
    }
  }
  guard width > 0 && !seen_comp.is_empty() && seen_comp.all(s => s) else {
    return None
  }
  Some(
    (
      width,
      height,
      jpeg_ext_assemble_rgba(
        width, height, ids, hs, vs, max_h, max_v, strides, planes, adobe_transform,
      ),
    ),
  )
}
