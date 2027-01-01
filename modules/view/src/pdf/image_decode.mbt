///|
/// Image XObject decoder with strict pre-allocation pixel/resource-byte budget
/// enforcement, raw/Flate/ASCIIHex/ASCII85/RunLength filter checks,
/// DeviceGray (8/1-bit) and DeviceRGB (8-bit) conversion, and optional `/SMask`.

///|
priv enum ImageColorKind {
  Gray
  Rgb
  Unsupported(String)
}

///|
fn pdf_cs_to_image_kind(cs : PdfColorSpace) -> ImageColorKind {
  match cs {
    DeviceGray => Gray
    DeviceRGB => Rgb
    Unsupported(name) => Unsupported(name)
  }
}

///|
fn resolve_image_color_kind(
  container : @pdf_reader.PdfContainer,
  resources : @pdf_model.PdfValue,
  dict : Array[(String, @pdf_model.PdfValue)],
  is_image_mask : Bool,
) -> ImageColorKind {
  if is_image_mask {
    return Gray
  }
  match @pdf_model.dict_entries_get(dict, "ColorSpace") {
    None => Gray
    Some(raw) =>
      match resolve_or_null(container, raw) {
        @pdf_model.Name(cs_name) =>
          pdf_cs_to_image_kind(
            resolve_color_space_spec(container, resources, cs_name),
          )
        @pdf_model.Array(items) if !items.is_empty() =>
          match resolve_or_null(container, items[0]) {
            @pdf_model.Name(head_name) =>
              pdf_cs_to_image_kind(
                resolve_color_space_spec(container, resources, head_name),
              )
            _ => Unsupported("/Unknown")
          }
        _ => Unsupported("/Unknown")
      }
  }
}

///|
fn is_inverted_decode_pair(
  container : @pdf_reader.PdfContainer,
  dict : Array[(String, @pdf_model.PdfValue)],
) -> Bool {
  match @pdf_model.dict_entries_get(dict, "Decode") {
    Some(raw) =>
      match resolve_or_null(container, raw) {
        @pdf_model.Array(items) if items.length() >= 2 =>
          match (items[0].as_number(), items[1].as_number()) {
            (Some(d0), Some(d1)) => d0 > d1
            _ => false
          }
        _ => false
      }
    None => false
  }
}

///|
fn PdfResourceCache::check_pixel_budget(
  self : PdfResourceCache,
  obj_ref : @pdf_model.PdfObjRef,
  width : Int32,
  height : Int32,
  extra_reserved_bytes : Int64,
  diagnostics : Array[PdfPreviewDiagnostic],
) -> Int64? {
  let w64 = width.to_int64()
  let h64 = height.to_int64()
  if w64 <= 0L || h64 <= 0L {
    diagnostics.push(
      MalformedContentStream(
        detail="image \{obj_ref.to_pdf_string()} has non-positive dimensions",
      ),
    )
    return None
  }
  let max_i64 = 0x7FFF_FFFF_FFFF_FFFFL
  if h64 > max_i64 / w64 {
    diagnostics.push(
      PixelBudgetExceeded(
        obj_ref~,
        required_pixels=max_i64,
        max_pixels=self.budget.max_image_pixels,
      ),
    )
    return None
  }
  let required_pixels = w64 * h64
  if required_pixels > self.budget.max_image_pixels {
    diagnostics.push(
      PixelBudgetExceeded(
        obj_ref~,
        required_pixels~,
        max_pixels=self.budget.max_image_pixels,
      ),
    )
    return None
  }
  if required_pixels > 0x7FFF_FFFFL / 4L {
    diagnostics.push(
      PixelBudgetExceeded(
        obj_ref~,
        required_pixels~,
        max_pixels=self.budget.max_image_pixels,
      ),
    )
    return None
  }
  let rgba_bytes = required_pixels * 4L
  let avail = self.budget.max_resource_bytes -
    self.metrics.active_resource_bytes -
    extra_reserved_bytes
  if avail < rgba_bytes {
    let max_px_by_bytes = if avail <= 0L { 0L } else { avail / 4L }
    let eff_max = self.budget.max_image_pixels.min(max_px_by_bytes)
    diagnostics.push(
      PixelBudgetExceeded(obj_ref~, required_pixels~, max_pixels=eff_max),
    )
    return None
  }
  Some(rgba_bytes)
}

///|
fn PdfResourceCache::decode_smask_alpha(
  self : PdfResourceCache,
  container : @pdf_reader.PdfContainer,
  smask_val : @pdf_model.PdfValue,
  parent_ref : @pdf_model.PdfObjRef,
  parent_rgba_bytes : Int64,
  diagnostics : Array[PdfPreviewDiagnostic],
) -> (Int32, Int32, Bytes)? {
  let (sm_ref, sm_stream) = match smask_val {
    @pdf_model.Ref(r) => {
      let resolved = container.resolve_object(r) catch {
        err => {
          diagnostics.push(MalformedContentStream(detail=err.message()))
          return None
        }
      }
      (r, resolved)
    }
    other => (parent_ref, other)
  }
  guard sm_stream is @pdf_model.Stream(dict~, ..) else { return None }
  if first_unsupported_filter(container, dict) is Some(filter) {
    diagnostics.push(UnsupportedDecoder(obj_ref=sm_ref, filter~))
    return None
  }
  let (w, h) = match
    (
      dict_positive_int(container, dict, "Width"),
      dict_positive_int(container, dict, "Height"),
    ) {
    (Some(sw), Some(sh)) => (sw, sh)
    _ => {
      diagnostics.push(
        MalformedContentStream(detail="/SMask missing /Width or /Height"),
      )
      return None
    }
  }
  let sm_pixels = w.to_int64() * h.to_int64()
  if sm_pixels > self.budget.max_image_pixels {
    diagnostics.push(
      PixelBudgetExceeded(
        obj_ref=sm_ref,
        required_pixels=sm_pixels,
        max_pixels=self.budget.max_image_pixels,
      ),
    )
    return None
  }
  let avail = self.budget.max_resource_bytes -
    self.metrics.active_resource_bytes -
    parent_rgba_bytes
  if sm_pixels > avail {
    diagnostics.push(
      PixelBudgetExceeded(
        obj_ref=sm_ref,
        required_pixels=sm_pixels,
        max_pixels=if avail <= 0L { 0L } else { avail },
      ),
    )
    return None
  }
  let decoded = container.decode_stream(
    sm_stream,
    max_bytes=self.budget.max_stream_bytes,
    is_image=true,
  ) catch {
    @pdf_model.UnsupportedFilter(name~) => {
      diagnostics.push(UnsupportedDecoder(obj_ref=sm_ref, filter=name))
      return None
    }
    err => {
      diagnostics.push(MalformedContentStream(detail=err.message()))
      return None
    }
  }
  self.metrics.decoded_image_streams += 1
  if decoded.length().to_int64() < sm_pixels {
    diagnostics.push(
      MalformedContentStream(detail="/SMask decoded stream is truncated"),
    )
    return None
  }
  Some((w, h, decoded))
}

///|
fn sample_smask_alpha(
  smask : (Int32, Int32, Bytes)?,
  x : Int32,
  y : Int32,
  dst_w : Int32,
  dst_h : Int32,
) -> Byte {
  match smask {
    None => b'\xFF'
    Some((sw, sh, data)) => {
      let sx = if sw == dst_w {
        x
      } else {
        (x.to_int64() * sw.to_int64() / dst_w.to_int64()).to_int()
      }
      let sy = if sh == dst_h {
        y
      } else {
        (y.to_int64() * sh.to_int64() / dst_h.to_int64()).to_int()
      }
      data[sy * sw + sx]
    }
  }
}

///|
/// Decode and cache an Image XObject, enforcing filter, color space, pixel, and
/// resource-byte budgets strictly before allocating any RGBA pixel buffer.
pub fn PdfResourceCache::get_or_decode_image(
  self : PdfResourceCache,
  container : @pdf_reader.PdfContainer,
  obj_ref : @pdf_model.PdfObjRef,
  page_index : Int32,
  diagnostics : Array[PdfPreviewDiagnostic],
  resources~ : @pdf_model.PdfValue = @pdf_model.Null,
) -> PdfDecodedImage? {
  if self.entries.get(obj_ref) is Some(CachedImage(img~, ..)) {
    self.retain_for_page(page_index, obj_ref)
    return Some(img)
  }
  let stream_val = container.resolve_object(obj_ref) catch {
    err => {
      diagnostics.push(MalformedContentStream(detail=err.message()))
      return None
    }
  }
  guard stream_val is @pdf_model.Stream(dict~, ..) else {
    diagnostics.push(
      MalformedContentStream(
        detail="image XObject \{obj_ref.to_pdf_string()} is not a stream",
      ),
    )
    return None
  }
  let (width, height) = match
    (
      dict_positive_int(container, dict, "Width"),
      dict_positive_int(container, dict, "Height"),
    ) {
    (Some(w), Some(h)) => (w, h)
    _ => {
      diagnostics.push(
        MalformedContentStream(
          detail="image \{obj_ref.to_pdf_string()} missing valid /Width or /Height",
        ),
      )
      return None
    }
  }
  if first_unsupported_filter(container, dict) is Some(filter) {
    diagnostics.push(UnsupportedDecoder(obj_ref~, filter~))
    return None
  }
  let is_image_mask = match @pdf_model.dict_entries_get(dict, "ImageMask") {
    Some(@pdf_model.Bool(true)) => true
    _ => false
  }
  let color_is_rgb = match
    resolve_image_color_kind(container, resources, dict, is_image_mask) {
    Gray => false
    Rgb => true
    Unsupported(cs_name) => {
      diagnostics.push(
        UnsupportedColorSpace(color_space=cs_name, context="image"),
      )
      return None
    }
  }
  let bpc = match dict_positive_int(container, dict, "BitsPerComponent") {
    Some(b) => b
    None => if is_image_mask { 1 } else { 8 }
  }
  let supported_bpc = if color_is_rgb { bpc == 8 } else { bpc == 8 || bpc == 1 }
  if !supported_bpc {
    diagnostics.push(UnsupportedDecoder(obj_ref~, filter="bpc=\{bpc}"))
    return None
  }
  let rgba_bytes = match
    self.check_pixel_budget(obj_ref, width, height, 0L, diagnostics) {
    Some(b) => b
    None => return None
  }
  let row_bytes_needed : Int64 = if color_is_rgb {
    width.to_int64() * 3L
  } else if bpc == 8 {
    width.to_int64()
  } else {
    (width.to_int64() + 7L) / 8L
  }
  let expected_raw_bytes = row_bytes_needed * height.to_int64()
  if expected_raw_bytes > self.budget.max_stream_bytes.to_int64() {
    diagnostics.push(
      PixelBudgetExceeded(
        obj_ref~,
        required_pixels=width.to_int64() * height.to_int64(),
        max_pixels=self.budget.max_image_pixels,
      ),
    )
    return None
  }
  let img_max_bytes = (expected_raw_bytes + 1024L)
    .min(self.budget.max_stream_bytes.to_int64())
    .to_int()
  let raw = container.decode_stream(
    stream_val,
    max_bytes=img_max_bytes,
    is_image=true,
  ) catch {
    @pdf_model.UnsupportedFilter(name~) => {
      diagnostics.push(UnsupportedDecoder(obj_ref~, filter=name))
      return None
    }
    @pdf_model.BudgetExceeded(..) => {
      diagnostics.push(
        PixelBudgetExceeded(
          obj_ref~,
          required_pixels=width.to_int64() * height.to_int64(),
          max_pixels=self.budget.max_image_pixels,
        ),
      )
      return None
    }
    err => {
      diagnostics.push(MalformedContentStream(detail=err.message()))
      return None
    }
  }
  self.metrics.decoded_image_streams += 1
  let invert = is_inverted_decode_pair(container, dict)
  let pixel_count = (width.to_int64() * height.to_int64()).to_int()
  if raw.length().to_int64() < expected_raw_bytes {
    diagnostics.push(
      MalformedContentStream(
        detail="image \{obj_ref.to_pdf_string()} decoded payload is truncated",
      ),
    )
    return None
  }
  let smask_opt = match @pdf_model.dict_entries_get(dict, "SMask") {
    Some(@pdf_model.Null) | None => None
    Some(sv) =>
      self.decode_smask_alpha(container, sv, obj_ref, rgba_bytes, diagnostics)
  }
  let rgba : Array[Byte] = Array(capacity=pixel_count * 4)
  if color_is_rgb {
    for y in 0..<height {
      let row_off = y * width * 3
      for x in 0..<width {
        let p = row_off + x * 3
        rgba.push(raw[p])
        rgba.push(raw[p + 1])
        rgba.push(raw[p + 2])
        rgba.push(sample_smask_alpha(smask_opt, x, y, width, height))
      }
    }
  } else if bpc == 8 {
    for y in 0..<height {
      let row_off = y * width
      for x in 0..<width {
        let v = raw[row_off + x]
        let g = if invert { (255 - v.to_int()).to_byte() } else { v }
        rgba.push(g)
        rgba.push(g)
        rgba.push(g)
        rgba.push(sample_smask_alpha(smask_opt, x, y, width, height))
      }
    }
  } else {
    let row_bytes = (width + 7) / 8
    for y in 0..<height {
      let row_off = y * row_bytes
      for x in 0..<width {
        let bit = (raw[row_off + (x >> 3)].to_int() >> (7 - (x & 7))) & 1
        let on = if invert { 1 - bit } else { bit }
        let g : Byte = if on != 0 { b'\xFF' } else { b'\x00' }
        let alpha = if is_image_mask {
          if on == 0 {
            b'\xFF'
          } else {
            b'\x00'
          }
        } else {
          sample_smask_alpha(smask_opt, x, y, width, height)
        }
        rgba.push(g)
        rgba.push(g)
        rgba.push(g)
        rgba.push(alpha)
      }
    }
  }
  let img : PdfDecodedImage = {
    img_id: pdf_image_id(obj_ref),
    img_ver: 1UL,
    obj_ref,
    width,
    height,
    rgba: Bytes::from_array(rgba[:]),
  }
  self.insert_entry(obj_ref, CachedImage(img~, byte_size=rgba_bytes))
  self.retain_for_page(page_index, obj_ref)
  Some(img)
}
