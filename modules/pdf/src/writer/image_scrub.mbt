///|
/// Black-box overlay emission, user-space-to-image CTM inversion, and image /
/// `/SMask` / `/Mask` pixel scrubbing for irreversible physical redaction (`OP-PDF-004`).

///|
/// Build an opaque black overlay drawing snippet for the given PDF user-space rectangles.
pub fn build_black_boxes_overlay(rects : Array[@model.PdfRect]) -> Bytes {
  if rects.is_empty() {
    return b""
  }
  let sb = StringBuilder()
  sb.write_string("\nq 0 0 0 rg")
  for r in rects {
    let nr = r.normalized()
    let w = (nr.urx - nr.llx).max(1.0)
    let h = (nr.ury - nr.lly).max(1.0)
    sb.write_string(
      " \{@model.format_pdf_num(nr.llx)} \{@model.format_pdf_num(nr.lly)} \{@model.format_pdf_num(w)} \{@model.format_pdf_num(h)} re f",
    )
  }
  sb.write_string(" Q\n")
  @model.string_to_utf8_bytes(sb.to_string())
}

///|
/// Transform a PDF user-space rectangle into the intersecting image unit-square
/// rectangle within `[0, 1] x [0, 1]` via the inverse of the active `Do` CTM.
fn user_rect_to_unit_rect(
  user_rect : @model.PdfRect,
  ctm : Mat6,
) -> @model.PdfRect? {
  guard ctm.invert() is Some(inv) else { return None }
  let nr = user_rect.normalized()
  let (u0, v0) = inv.apply(nr.llx, nr.lly)
  let (u1, v1) = inv.apply(nr.urx, nr.lly)
  let (u2, v2) = inv.apply(nr.urx, nr.ury)
  let (u3, v3) = inv.apply(nr.llx, nr.ury)
  let min_u = u0.min(u1).min(u2).min(u3).max(0.0).min(1.0)
  let max_u = u0.max(u1).max(u2).max(u3).max(0.0).min(1.0)
  let min_v = v0.min(v1).min(v2).min(v3).max(0.0).min(1.0)
  let max_v = v0.max(v1).max(v2).max(v3).max(0.0).min(1.0)
  if max_u <= min_u + 1.0e-9 || max_v <= min_v + 1.0e-9 {
    None
  } else {
    Some({ llx: min_u, lly: min_v, urx: max_u, ury: max_v, })
  }
}

///|
fn clamp_pixel_range(
  px0 : Int32,
  py0 : Int32,
  px1 : Int32,
  py1 : Int32,
  width : Int32,
  height : Int32,
) -> (Int32, Int32, Int32, Int32) {
  let x0 = if px0 < 0 { 0 } else if px0 > width { width } else { px0 }
  let y0 = if py0 < 0 { 0 } else if py0 > height { height } else { py0 }
  let x1 = if px1 < x0 { x0 } else if px1 > width { width } else { px1 }
  let y1 = if py1 < y0 { y0 } else if py1 > height { height } else { py1 }
  (x0, y0, x1, y1)
}

///|
fn unit_rect_to_pixel_box(
  u : @model.PdfRect,
  width : Int32,
  height : Int32,
) -> (Int32, Int32, Int32, Int32) {
  let nu = u.normalized()
  clamp_pixel_range(
    (nu.llx * width.to_double()).floor().to_int(),
    ((1.0 - nu.ury) * height.to_double()).floor().to_int(),
    (nu.urx * width.to_double()).ceil().to_int(),
    ((1.0 - nu.lly) * height.to_double()).ceil().to_int(),
    width,
    height,
  )
}

///|
fn filter_absent_sigs(sigs : Array[Bytes], result : Bytes) -> Array[Bytes] {
  let filtered : Array[Bytes] = []
  for sig in sigs {
    if sig.length() <= result.length() {
      let mut found = false
      let last = result.length() - sig.length()
      let mut i = 0
      while i <= last {
        if result[i] == sig[0] {
          let mut ok = true
          for j in 1..<sig.length() {
            if result[i + j] != sig[j] {
              ok = false
              break
            }
          }
          if ok {
            found = true
            break
          }
        }
        i += 1
      }
      if !found {
        filtered.push(sig)
      }
    } else {
      filtered.push(sig)
    }
  }
  filtered
}

///|
fn is_full_unit_rect(u : @model.PdfRect) -> Bool {
  let nu = u.normalized()
  nu.llx <= 1.0e-9 &&
  nu.lly <= 1.0e-9 &&
  nu.urx >= 1.0 - 1.0e-9 &&
  nu.ury >= 1.0 - 1.0e-9
}

///|
/// Scrub an image pixel buffer over one or more normalized `[0, 1]^2` unit rectangles
/// (or a direct fallback pixel rect when no `Do` CTM placement exists).
/// Returns `(scrubbed_bytes, effective_unit_rects, absent_signatures)`.
fn scrub_image_pixels_at_units(
  decoded : Bytes,
  width : Int32,
  height : Int32,
  components : Int32,
  bpc : Int32,
  unit_rects : Array[@model.PdfRect],
  fallback_rect : @model.PdfRect?,
) -> (Bytes, Array[@model.PdfRect], Array[Bytes]) {
  let sigs : Array[Bytes] = []
  let comps = if components > 0 { components } else { 3 }
  let is_cmyk = comps == 4
  let bytes_per_pixel = if bpc == 16 { comps * 2 } else { comps }
  let row_bytes = width * bytes_per_pixel
  let buf : Array[Byte] = Array(capacity=decoded.length())
  for i in 0..<decoded.length() {
    buf.push(decoded[i])
  }
  let write_black_pixel = (idx : Int32) => {
    if is_cmyk && idx + 3 < buf.length() {
      buf[idx] = 0
      buf[idx + 1] = 0
      buf[idx + 2] = 0
      buf[idx + 3] = 0xFF
    } else {
      let mut k = 0
      while k < bytes_per_pixel && idx + k < buf.length() {
        buf[idx + k] = 0
        k += 1
      }
    }
  }
  let eff_units : Array[@model.PdfRect] = []
  let pixel_boxes : Array[(Int32, Int32, Int32, Int32)] = []
  let mut has_full = false
  if !unit_rects.is_empty() {
    for ur in unit_rects {
      let nu = ur.normalized()
      eff_units.push(nu)
      if is_full_unit_rect(nu) {
        has_full = true
      } else {
        pixel_boxes.push(unit_rect_to_pixel_box(nu, width, height))
      }
    }
  } else {
    match fallback_rect {
      None => {
        eff_units.push({ llx: 0.0, lly: 0.0, urx: 1.0, ury: 1.0, })
        has_full = true
      }
      Some(r) => {
        let nr = r.normalized()
        let (px0, py0, px1, py1) = if nr.urx <= 1.0 && nr.ury <= 1.0 {
          unit_rect_to_pixel_box(nr, width, height)
        } else {
          clamp_pixel_range(
            nr.llx.floor().to_int(),
            nr.lly.floor().to_int(),
            nr.urx.ceil().to_int(),
            nr.ury.ceil().to_int(),
            width,
            height,
          )
        }
        if px1 > px0 && py1 > py0 && width > 0 && height > 0 {
          pixel_boxes.push((px0, py0, px1, py1))
          eff_units.push({
            llx: px0.to_double() / width.to_double(),
            lly: 1.0 - py1.to_double() / height.to_double(),
            urx: px1.to_double() / width.to_double(),
            ury: 1.0 - py0.to_double() / height.to_double(),
          })
        }
      }
    }
  }
  if has_full {
    if decoded.length() >= 4 {
      sigs.push(decoded)
    }
    let mut i = 0
    while i < buf.length() {
      if is_cmyk && i + 3 < buf.length() {
        buf[i] = 0
        buf[i + 1] = 0
        buf[i + 2] = 0
        buf[i + 3] = 0xFF
        i += 4
      } else {
        buf[i] = 0
        i += 1
      }
    }
  } else if row_bytes > 0 {
    for box in pixel_boxes {
      let (x0, y0, x1, y1) = box
      for y in y0..<y1 {
        let row_start = y * row_bytes + x0 * bytes_per_pixel
        let row_end = y * row_bytes + x1 * bytes_per_pixel
        if row_start >= 0 && row_end <= decoded.length() && row_end > row_start {
          let seg = Bytes::from_iter(decoded[row_start:row_end].iter())
          if seg.length() >= 8 {
            let mut all_black = true
            for k in 0..<seg.length() {
              if seg[k] != 0 {
                all_black = false
                break
              }
            }
            if !all_black {
              sigs.push(seg)
            }
          }
          let mut x = x0
          while x < x1 {
            write_black_pixel(y * row_bytes + x * bytes_per_pixel)
            x += 1
          }
        }
      }
    }
  }
  let result = Bytes::from_array(buf[:])
  (result, eff_units, filter_absent_sigs(sigs, result))
}

///|
/// Scrub an `/SMask` or explicit image `/Mask` stream over normalized `[0, 1]^2` unit rects.
/// When `fill_one == true`, scrubbed samples are set to max (`0xFF` / bit `1`);
/// when `fill_one == false`, scrubbed samples are set to `0` (`0x00` / bit `0`).
fn scrub_mask_pixels(
  decoded : Bytes,
  width : Int32,
  height : Int32,
  bpc : Int32,
  unit_rects : Array[@model.PdfRect],
  fill_one : Bool,
) -> (Bytes, Array[Bytes]) {
  let fill_byte : Byte = if fill_one { 0xFF } else { 0x00 }
  let buf : Array[Byte] = Array(capacity=decoded.length())
  for i in 0..<decoded.length() {
    buf.push(decoded[i])
  }
  let sigs : Array[Bytes] = []
  let mut has_full = false
  for u in unit_rects {
    if is_full_unit_rect(u) {
      has_full = true
      break
    }
  }
  if has_full {
    if decoded.length() >= 4 {
      let mut all_fill = true
      for i in 0..<decoded.length() {
        if decoded[i] != fill_byte {
          all_fill = false
          break
        }
      }
      if !all_fill {
        sigs.push(decoded)
      }
    }
    for i in 0..<buf.length() {
      buf[i] = fill_byte
    }
  } else if bpc == 1 {
    let row_bytes = (width + 7) / 8
    for u in unit_rects {
      let (x0, y0, x1, y1) = unit_rect_to_pixel_box(u, width, height)
      for y in y0..<y1 {
        let row_off = y * row_bytes
        if row_off < 0 || row_off >= buf.length() {
          continue
        }
        for x in x0..<x1 {
          let bi = row_off + x / 8
          if bi >= buf.length() {
            break
          }
          let mask = (0x80 >> (x % 8)).to_byte()
          if fill_one {
            buf[bi] = buf[bi] | mask
          } else {
            buf[bi] = buf[bi] & mask.lnot()
          }
        }
      }
    }
  } else {
    let bytes_per_pixel = if bpc == 16 { 2 } else { 1 }
    let row_bytes = width * bytes_per_pixel
    if row_bytes > 0 {
      for u in unit_rects {
        let (x0, y0, x1, y1) = unit_rect_to_pixel_box(u, width, height)
        for y in y0..<y1 {
          let row_start = y * row_bytes + x0 * bytes_per_pixel
          let row_end = y * row_bytes + x1 * bytes_per_pixel
          if row_start >= 0 &&
            row_end <= decoded.length() &&
            row_end > row_start {
            let seg = Bytes::from_iter(decoded[row_start:row_end].iter())
            if seg.length() >= 8 {
              let mut all_fill = true
              for k in 0..<seg.length() {
                if seg[k] != fill_byte {
                  all_fill = false
                  break
                }
              }
              if !all_fill {
                sigs.push(seg)
              }
            }
            for idx in row_start..<row_end {
              buf[idx] = fill_byte
            }
          }
        }
      }
    }
  }
  let result = Bytes::from_array(buf[:])
  (result, filter_absent_sigs(sigs, result))
}

///|
/// Overwrite an image pixel buffer completely or within `rect` with opaque black bytes.
/// Returns `(scrubbed_pixels, signatures_to_verify_absent)`.
pub fn scrub_image_pixels(
  decoded : Bytes,
  width : Int32,
  height : Int32,
  components : Int32,
  bpc : Int32,
  rect : @model.PdfRect?,
) -> (Bytes, Array[Bytes]) {
  let (result, _, sigs) = scrub_image_pixels_at_units(
    decoded,
    width,
    height,
    components,
    bpc,
    [],
    rect,
  )
  (result, sigs)
}
