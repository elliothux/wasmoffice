///|
/// Strict WOSC v2 little-endian binary decoder using checked internal errors.

///|
priv struct Reader {
  bytes : Bytes
  end : Int32
  mut pos : Int32
}

///|
fn Reader::remaining(self : Reader) -> Int32 {
  self.end - self.pos
}

///|
fn Reader::u8(self : Reader) -> Byte raise CodecErr {
  if self.remaining() < 1 {
    raise CodecMsg("unexpected_eof")
  }
  let v = self.bytes[self.pos]
  self.pos += 1
  v
}

///|
fn Reader::bool(self : Reader) -> Bool raise CodecErr {
  match self.u8() {
    b'\x00' => false
    b'\x01' => true
    _ => raise CodecMsg("invalid_bool")
  }
}

///|
fn Reader::u32(self : Reader) -> UInt32 raise CodecErr {
  if self.remaining() < 4 {
    raise CodecMsg("unexpected_eof")
  }
  let b0 = self.bytes[self.pos].to_uint()
  let b1 = self.bytes[self.pos + 1].to_uint()
  let b2 = self.bytes[self.pos + 2].to_uint()
  let b3 = self.bytes[self.pos + 3].to_uint()
  self.pos += 4
  b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
}

///|
fn Reader::i32(self : Reader) -> Int32 raise CodecErr {
  self.u32().reinterpret_as_int()
}

///|
fn Reader::count(
  self : Reader,
  limit : Int32,
  label : String,
) -> Int32 raise CodecErr {
  let v = self.u32()
  if v > limit.reinterpret_as_uint() {
    raise CodecMsg("\{label}_limit_exceeded")
  }
  v.reinterpret_as_int()
}

///|
fn Reader::u64(self : Reader) -> UInt64 raise CodecErr {
  if self.remaining() < 8 {
    raise CodecMsg("unexpected_eof")
  }
  let mut acc = 0UL
  for shift in 0..<8 {
    acc = acc | (self.bytes[self.pos + shift].to_uint64() << (shift * 8))
  }
  self.pos += 8
  acc
}

///|
fn Reader::f64(self : Reader) -> Double raise CodecErr {
  let v = self.u64().reinterpret_as_double()
  if !is_finite_double(v) {
    raise CodecMsg("non_finite_f64")
  }
  v
}

///|
fn Reader::f32(self : Reader) -> Double raise CodecErr {
  let v = Float::reinterpret_from_uint(self.u32()).to_double()
  if !is_finite_double(v) {
    raise CodecMsg("non_finite_f32")
  }
  v
}

///|
fn Reader::rgba(self : Reader) -> Rgba8 raise CodecErr {
  if self.remaining() < 4 {
    raise CodecMsg("unexpected_eof")
  }
  let c : Rgba8 = {
    r: self.bytes[self.pos],
    g: self.bytes[self.pos + 1],
    b: self.bytes[self.pos + 2],
    a: self.bytes[self.pos + 3],
  }
  self.pos += 4
  c
}

///|
fn Reader::rect(self : Reader) -> Rect raise CodecErr {
  let x = self.f64()
  let y = self.f64()
  let w = self.f64()
  let h = self.f64()
  { x, y, w, h, }
}

///|
fn Reader::mat2d(self : Reader) -> Mat2D raise CodecErr {
  let a = self.f64()
  let b = self.f64()
  let c = self.f64()
  let d = self.f64()
  let e = self.f64()
  let f = self.f64()
  { a, b, c, d, e, f, }
}

///|
fn Reader::resource(self : Reader) -> ResourceRef raise CodecErr {
  let id = self.u64()
  let version = self.u64()
  match ResourceKind::from_u8(self.u8()) {
    Some(kind) => { id, version, kind, }
    None => raise CodecMsg("invalid_resource_kind")
  }
}

///|
fn Reader::sample_mode(self : Reader) -> SampleMode raise CodecErr {
  match SampleMode::from_u8(self.u8()) {
    Some(m) => m
    None => raise CodecMsg("invalid_sample_mode")
  }
}

///|
fn Reader::blend_mode(self : Reader) -> BlendMode raise CodecErr {
  match BlendMode::from_u8(self.u8()) {
    Some(m) => m
    None => raise CodecMsg("invalid_blend_mode")
  }
}

///|
fn Reader::raster_mode(self : Reader) -> RasterMode raise CodecErr {
  match RasterMode::from_u8(self.u8()) {
    Some(m) => m
    None => raise CodecMsg("invalid_raster_mode")
  }
}

///|
fn Reader::stops(self : Reader) -> ReadOnlyArray[GradientStop] raise CodecErr {
  let n = self.count(MAX_STOPS, "stops")
  let out : Array[GradientStop] = Array(capacity=n)
  for _ in 0..<n {
    let offset = self.f32()
    let color = self.rgba()
    out.push({ offset, color, })
  }
  ReadOnlyArray::from_array(out)
}

///|
fn Reader::segs(self : Reader) -> ReadOnlyArray[PathSeg] raise CodecErr {
  let n = self.count(MAX_PATH_SEGS, "path_segs")
  let out : Array[PathSeg] = Array(capacity=n)
  for _ in 0..<n {
    match self.u8() {
      b'\x00' => {
        let x = self.f64()
        let y = self.f64()
        out.push(Move(x, y))
      }
      b'\x01' => {
        let x = self.f64()
        let y = self.f64()
        out.push(Line(x, y))
      }
      b'\x02' => {
        let x1 = self.f64()
        let y1 = self.f64()
        let x2 = self.f64()
        let y2 = self.f64()
        let x = self.f64()
        let y = self.f64()
        out.push(Cubic(x1, y1, x2, y2, x, y))
      }
      b'\x03' => out.push(Close)
      _ => raise CodecMsg("invalid_path_seg")
    }
  }
  ReadOnlyArray::from_array(out)
}

///|
fn Reader::dashes(self : Reader) -> ReadOnlyArray[Double] raise CodecErr {
  let n = self.count(MAX_DASHES, "dashes")
  let out : Array[Double] = Array(capacity=n)
  for _ in 0..<n {
    out.push(self.f64())
  }
  ReadOnlyArray::from_array(out)
}

///|
fn Reader::decode_mask(self : Reader) -> DrawOp raise CodecErr {
  let mask_kind = match MaskKind::from_u8(self.u8()) {
    Some(k) => k
    None => raise CodecMsg("invalid_mask_kind")
  }
  let mask_bounds = self.rect()
  let n = self.count(MAX_MASK_PRIMS, "mask_prims")
  let prims : Array[MaskPrim] = Array(capacity=n)
  for _ in 0..<n {
    match self.u8() {
      b'\x00' => {
        let x = self.f64()
        let y = self.f64()
        let w = self.f64()
        let h = self.f64()
        prims.push(Rect(x, y, w, h, self.rgba()))
      }
      b'\x01' => {
        let cx0 = self.f64()
        let cy0 = self.f64()
        let r0 = self.f64()
        let cx1 = self.f64()
        let cy1 = self.f64()
        let r1 = self.f64()
        prims.push(Radial(cx0, cy0, r0, cx1, cy1, r1, self.stops()))
      }
      b'\x02' => {
        let eo = self.bool()
        let color = self.rgba()
        prims.push(Path(eo, color, self.segs()))
      }
      _ => raise CodecMsg("invalid_mask_prim")
    }
  }
  Mask(mask_kind~, mask_bounds~, prims=ReadOnlyArray::from_array(prims))
}

///|
fn Reader::decode_chart_tile(self : Reader) -> DrawOp raise CodecErr {
  let chart_id = self.u64()
  let rect = self.rect()
  let n = self.count(MAX_CHART_BARS, "chart_bars")
  let bars : Array[ChartBar] = Array(capacity=n)
  for _ in 0..<n {
    let x = self.f64()
    let y = self.f64()
    let w = self.f64()
    let h = self.f64()
    bars.push({ x, y, w, h, color: self.rgba(), })
  }
  ChartTile(chart_id~, rect~, bars=ReadOnlyArray::from_array(bars))
}

///|
fn Reader::decode_image_row(self : Reader) -> DrawOp raise CodecErr {
  let x = self.f64()
  let y = self.f64()
  let item_w = self.f64()
  let item_h = self.f64()
  let gap = self.f64()
  let n = self.count(MAX_IMAGE_ROW_ITEMS, "image_row")
  let images : Array[(UInt64, UInt64)] = Array(capacity=n)
  for _ in 0..<n {
    let id = self.u64()
    let ver = self.u64()
    images.push((id, ver))
  }
  ImageRow(
    x~,
    y~,
    item_w~,
    item_h~,
    gap~,
    images=ReadOnlyArray::from_array(images),
  )
}

///|
fn Reader::draw_op(self : Reader) -> DrawOp raise CodecErr {
  match self.u8() {
    b'\x00' => FillRect(rect=self.rect(), color=self.rgba())
    b'\x01' => {
      let rect = self.rect()
      let x0 = self.f64()
      let y0 = self.f64()
      let x1 = self.f64()
      let y1 = self.f64()
      let has_clip_halfplane = self.bool()
      GradientRect(
        rect~,
        x0~,
        y0~,
        x1~,
        y1~,
        has_clip_halfplane~,
        stops=self.stops(),
      )
    }
    b'\x02' => {
      let rect = self.rect()
      let cx0 = self.f64()
      let cy0 = self.f64()
      let r0 = self.f64()
      let cx1 = self.f64()
      let cy1 = self.f64()
      let r1 = self.f64()
      RadialGradientRect(
        rect~,
        cx0~,
        cy0~,
        r0~,
        cx1~,
        cy1~,
        r1~,
        stops=self.stops(),
      )
    }
    b'\x03' => {
      let rect = self.rect()
      let img_id = self.u64()
      let img_ver = self.u64()
      let tile_w = self.f64()
      let tile_h = self.f64()
      PatternRect(
        rect~,
        img_id~,
        img_ver~,
        tile_w~,
        tile_h~,
        sample_mode=self.sample_mode(),
      )
    }
    b'\x04' => {
      let rect = self.rect()
      let stroke_w = self.f64()
      let color = self.rgba()
      StrokeRect(rect~, stroke_w~, color~, raster_mode=self.raster_mode())
    }
    b'\x05' => {
      let face_id = self.u64()
      let face_ver = self.u64()
      let font_size = self.f64()
      let color = self.rgba()
      let integer_snap = self.bool()
      let n = self.count(MAX_GLYPHS, "glyphs")
      let glyphs : Array[GlyphPos] = Array(capacity=n)
      for _ in 0..<n {
        let glyph_id = self.u32()
        let x = self.f64()
        let y = self.f64()
        glyphs.push({ glyph_id, x, y, })
      }
      Glyphs(
        face_id~,
        face_ver~,
        font_size~,
        color~,
        integer_snap~,
        glyphs=ReadOnlyArray::from_array(glyphs),
      )
    }
    b'\x06' => {
      let rect = self.rect()
      let img_id = self.u64()
      let img_ver = self.u64()
      Image(rect~, img_id~, img_ver~, sample_mode=self.sample_mode())
    }
    b'\x07' => {
      let is_stroke = self.bool()
      let even_odd = self.bool()
      let stroke_w = self.f64()
      let color = self.rgba()
      Path(is_stroke~, even_odd~, stroke_w~, color~, segs=self.segs())
    }
    b'\x08' => Transform(matrix=self.mat2d())
    b'\x09' => ClipRect(rect=self.rect())
    b'\x0A' => {
      let fill_alpha = self.f32()
      let stroke_alpha = self.f32()
      Style(fill_alpha~, stroke_alpha~, blend_mode=self.blend_mode())
    }
    b'\x0B' => PixelCenters(enabled=self.bool())
    b'\x0C' => IntegerScreenGlyphs(enabled=self.bool())
    b'\x0D' => Restore
    b'\x0E' => raise CodecMsg("illegal_reserved_opcode_14")
    b'\x0F' => {
      let even_odd = self.bool()
      ClipPath(even_odd~, segs=self.segs())
    }
    b'\x10' => {
      let opacity = self.f32()
      let blend_mode = self.blend_mode()
      Layer(opacity~, blend_mode~, clip_bounds=self.rect())
    }
    b'\x11' => self.decode_mask()
    b'\x12' => {
      let tile_id = self.u64()
      let rect = self.rect()
      let rx = self.u32()
      let ry = self.u32()
      Tile(tile_id~, rect~, rx~, ry~, color=self.rgba())
    }
    b'\x13' => self.decode_chart_tile()
    b'\x14' => {
      let stroke_w = self.f64()
      let fill_color = self.rgba()
      let stroke_color = self.rgba()
      let even_odd = self.bool()
      OutlinedPath(
        stroke_w~,
        fill_color~,
        stroke_color~,
        even_odd~,
        segs=self.segs(),
      )
    }
    b'\x15' => {
      let stroke_w = self.f64()
      let color = self.rgba()
      let dash_offset = self.f64()
      let dashes = self.dashes()
      DashedPath(stroke_w~, color~, dash_offset~, dashes~, segs=self.segs())
    }
    b'\x16' => {
      let rect = self.rect()
      let stroke_w = self.f64()
      let color = self.rgba()
      let dash_offset = self.f64()
      RectangleDashedPath(
        rect~,
        stroke_w~,
        color~,
        dash_offset~,
        dashes=self.dashes(),
      )
    }
    b'\x17' => {
      let x0 = self.f64()
      let y0 = self.f64()
      let x1 = self.f64()
      let y1 = self.f64()
      let thickness = self.f64()
      let color = self.rgba()
      TextRule(x0~, y0~, x1~, y1~, thickness~, color~, integer_snap=self.bool())
    }
    b'\x18' => self.decode_image_row()
    b'\x19' => {
      let x = self.f64()
      let y = self.f64()
      let w = self.f64()
      let h = self.f64()
      let border_w = self.f64()
      let border_color = self.rgba()
      let img_id = self.u64()
      let img_ver = self.u64()
      ImageFrame(
        x~,
        y~,
        w~,
        h~,
        border_w~,
        border_color~,
        img_id~,
        img_ver~,
        sample_mode=self.sample_mode(),
      )
    }
    b'\x1A' => {
      let rect = self.rect()
      let img_id = self.u64()
      let img_ver = self.u64()
      let color = self.rgba()
      BitmapGlyph(rect~, img_id~, img_ver~, color~, integer_snap=self.bool())
    }
    _ => raise CodecMsg("unknown_draw_opcode")
  }
}

///|
fn Reader::node(self : Reader) -> DrawNode raise CodecErr {
  let id = self.u64()
  let region_id = self.u64()
  let spatial_id = self.u32()
  let clip_id = self.u32()
  let style_id = self.u32()
  let z_order = self.i32()
  let bounds = self.rect()
  let res_n = self.count(MAX_NODE_RESOURCES, "node_resources")
  let refs : Array[ResourceRef] = Array(capacity=res_n)
  for _ in 0..<res_n {
    refs.push(self.resource())
  }
  {
    id,
    region_id,
    spatial_id,
    clip_id,
    style_id,
    z_order,
    bounds,
    resource_refs: ReadOnlyArray::from_array(refs),
    op: self.draw_op(),
  }
}

///|
fn Reader::delta_op(self : Reader) -> SceneDeltaOp raise CodecErr {
  match self.u8() {
    b'\x01' => {
      let scroll_x = self.f64()
      let scroll_y = self.f64()
      let width = self.f64()
      let height = self.f64()
      let zoom = self.f64()
      let prefetch_margin = self.f64()
      SetViewport({ scroll_x, scroll_y, width, height, zoom, prefetch_margin, })
    }
    b'\x02' => {
      let spatial_id = self.u32()
      UpsertSpatial(spatial_id~, matrix=self.mat2d())
    }
    b'\x03' => RemoveSpatial(spatial_id=self.u32())
    b'\x04' => {
      let clip_id = self.u32()
      let clip : ClipSpec = match self.u8() {
        b'\x00' => {
          let x = self.f64()
          let y = self.f64()
          let w = self.f64()
          Rect(x, y, w, self.f64())
        }
        b'\x01' => {
          let eo = self.bool()
          Path(eo, self.segs())
        }
        b'\x02' => {
          let x0 = self.f64()
          let y0 = self.f64()
          let x1 = self.f64()
          let y1 = self.f64()
          GradientHalfPlane(x0, y0, x1, y1, self.bool())
        }
        _ => raise CodecMsg("invalid_clip_kind")
      }
      UpsertClip(clip_id~, clip~)
    }
    b'\x05' => RemoveClip(clip_id=self.u32())
    b'\x06' => {
      let style_id = self.u32()
      let fill_alpha = self.f32()
      let stroke_alpha = self.f32()
      let blend_mode = self.blend_mode()
      let line_width = self.f64()
      let miter_limit = self.f64()
      let cap = self.u8()
      let join = self.u8()
      UpsertStyle(style_id~, style={
        fill_alpha,
        stroke_alpha,
        blend_mode,
        line_width,
        miter_limit,
        cap,
        join,
      })
    }
    b'\x07' => RemoveStyle(style_id=self.u32())
    b'\x08' => InsertNode(self.node())
    b'\x09' => UpdateNode(self.node())
    b'\x0A' => RemoveNode(node_id=self.u64())
    b'\x0B' => EvictRegion(region_id=self.u64())
    b'\x0C' => {
      let n = self.count(MAX_OVERLAYS, "overlays")
      let items : Array[OverlayItem] = Array(capacity=n)
      for _ in 0..<n {
        let kind = match OverlayKind::from_u8(self.u8()) {
          Some(k) => k
          None => raise CodecMsg("invalid_overlay_kind")
        }
        let x = self.f64()
        let y = self.f64()
        let w = self.f64()
        let h = self.f64()
        items.push({ kind, x, y, w, h, color: self.rgba(), })
      }
      UpdateOverlay(ReadOnlyArray::from_array(items))
    }
    _ => raise CodecMsg("unknown_delta_op")
  }
}

///|
/// Decodes and strictly validates a frozen WOSC v2 binary frame.
pub fn decode_scene_frame(bytes : Bytes) -> Result[SceneFrame, String] {
  try {
    if bytes.length() < WOSC_HEADER_BYTES {
      raise CodecMsg("frame_too_short")
    }
    let hdr : Reader = { bytes, end: WOSC_HEADER_BYTES, pos: 0, }
    if hdr.u32() != WOSC_MAGIC {
      raise CodecMsg("bad_magic")
    }
    if hdr.u32() != WOSC_VERSION {
      raise CodecMsg("unsupported_version")
    }
    let frame_kind = hdr.u32()
    if frame_kind != 0U && frame_kind != 1U {
      raise CodecMsg("invalid_frame_kind")
    }
    let base_generation = hdr.u64()
    let target_generation = hdr.u64()
    let doc_version = hdr.u64()
    let payload_len_u = hdr.u32()
    let expected_crc = hdr.u32()
    let actual_payload_len = bytes.length() - WOSC_HEADER_BYTES
    if payload_len_u != actual_payload_len.reinterpret_as_uint() {
      raise CodecMsg("payload_length_mismatch")
    }
    if crc32_ieee(bytes, WOSC_HEADER_BYTES, actual_payload_len) != expected_crc {
      raise CodecMsg("crc32_mismatch")
    }
    if frame_kind == 0U && base_generation != 0UL {
      raise CodecMsg("reset_nonzero_base_generation")
    }
    let reader : Reader = {
      bytes,
      end: bytes.length(),
      pos: WOSC_HEADER_BYTES,
    }
    let req_n = reader.count(MAX_REQUIRED_RESOURCES, "required_resources")
    let req : Array[ResourceRef] = Array(capacity=req_n)
    for _ in 0..<req_n {
      req.push(reader.resource())
    }
    let op_n = reader.count(MAX_OPS_PER_FRAME, "ops_per_frame")
    let ops : Array[SceneDeltaOp] = Array(capacity=op_n)
    for _ in 0..<op_n {
      ops.push(reader.delta_op())
    }
    if reader.remaining() != 0 {
      raise CodecMsg("trailing_payload_bytes")
    }
    let required_resources = ReadOnlyArray::from_array(req)
    let ops_ro = ReadOnlyArray::from_array(ops)
    if frame_kind == 0U {
      Ok(
        Reset(
          generation=target_generation,
          doc_version~,
          required_resources~,
          ops=ops_ro,
        ),
      )
    } else {
      Ok(
        Delta(
          base_generation~,
          target_generation~,
          doc_version~,
          required_resources~,
          ops=ops_ro,
        ),
      )
    }
  } catch {
    CodecMsg(msg) => Err(msg)
  }
}
