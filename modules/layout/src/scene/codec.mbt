///|
/// Frozen WOSC v2 little-endian binary encoder with 44-byte header, IEEE CRC32,
/// and strict finite/bounds validation.

///|
pub const WOSC_MAGIC : UInt32 = 0x43534F57U

///|
pub const WOSC_VERSION : UInt32 = 2U

///|
pub const WOSC_HEADER_BYTES : Int32 = 44

///|
pub const MAX_REQUIRED_RESOURCES : Int32 = 65536

///|
pub const MAX_OPS_PER_FRAME : Int32 = 65536

///|
pub const MAX_NODE_RESOURCES : Int32 = 1024

///|
pub const MAX_PATH_SEGS : Int32 = 65536

///|
pub const MAX_STOPS : Int32 = 4096

///|
pub const MAX_GLYPHS : Int32 = 65536

///|
pub const MAX_DASHES : Int32 = 1024

///|
pub const MAX_MASK_PRIMS : Int32 = 4096

///|
pub const MAX_CHART_BARS : Int32 = 16384

///|
pub const MAX_IMAGE_ROW_ITEMS : Int32 = 4096

///|
pub const MAX_OVERLAYS : Int32 = 4096

///|
priv suberror CodecErr {
  CodecMsg(String)
}

///|
/// Computes standard IEEE CRC32 (`0xEDB88320`) over `bytes[offset ..< offset + len]`.
pub fn crc32_ieee(bytes : Bytes, offset : Int32, len : Int32) -> UInt32 {
  let mut crc : UInt32 = 0xFFFFFFFFU
  let end = offset + len
  for i in offset..<end {
    crc = crc ^ bytes[i].to_uint()
    for _ in 0..<8 {
      if (crc & 1U) != 0U {
        crc = (crc >> 1) ^ 0xEDB88320U
      } else {
        crc = crc >> 1
      }
    }
  }
  crc ^ 0xFFFFFFFFU
}

///|
priv struct Writer {
  buf : Array[Byte]
}

///|
fn Writer::new() -> Writer {
  { buf: Array(capacity=128), }
}

///|
fn Writer::u8(self : Writer, v : Byte) -> Unit {
  self.buf.push(v)
}

///|
fn Writer::bool(self : Writer, v : Bool) -> Unit {
  self.u8(if v { b'\x01' } else { b'\x00' })
}

///|
fn Writer::u32(self : Writer, v : UInt32) -> Unit {
  self.u8((v & 0xFFU).to_byte())
  self.u8(((v >> 8) & 0xFFU).to_byte())
  self.u8(((v >> 16) & 0xFFU).to_byte())
  self.u8(((v >> 24) & 0xFFU).to_byte())
}

///|
fn Writer::i32(self : Writer, v : Int32) -> Unit {
  self.u32(v.reinterpret_as_uint())
}

///|
fn Writer::u64(self : Writer, v : UInt64) -> Unit {
  for shift in 0..<8 {
    self.u8(((v >> (shift * 8)) & 0xFFUL).to_byte())
  }
}

///|
fn Writer::f64(self : Writer, v : Double) -> Unit raise CodecErr {
  if !is_finite_double(v) {
    raise CodecMsg("non_finite_f64")
  }
  self.u64(v.reinterpret_as_uint64())
}

///|
fn Writer::f32(self : Writer, v : Double) -> Unit raise CodecErr {
  if !is_finite_f32_double(v) {
    raise CodecMsg("non_finite_f32")
  }
  self.u32(Float::from_double(v).reinterpret_as_uint())
}

///|
fn Writer::rgba(self : Writer, c : Rgba8) -> Unit {
  self.u8(c.r)
  self.u8(c.g)
  self.u8(c.b)
  self.u8(c.a)
}

///|
fn Writer::rect(self : Writer, r : Rect) -> Unit raise CodecErr {
  self.f64(r.x)
  self.f64(r.y)
  self.f64(r.w)
  self.f64(r.h)
}

///|
fn Writer::mat2d(self : Writer, m : Mat2D) -> Unit raise CodecErr {
  self.f64(m.a)
  self.f64(m.b)
  self.f64(m.c)
  self.f64(m.d)
  self.f64(m.e)
  self.f64(m.f)
}

///|
fn Writer::resource(self : Writer, r : ResourceRef) -> Unit {
  self.u64(r.id)
  self.u64(r.version)
  self.u8(r.kind.to_u8())
}

///|
fn Writer::stops(
  self : Writer,
  stops : ReadOnlyArray[GradientStop],
) -> Unit raise CodecErr {
  if stops.length() > MAX_STOPS {
    raise CodecMsg("stops_limit_exceeded")
  }
  self.u32(stops.length().reinterpret_as_uint())
  for s in stops {
    self.f32(s.offset)
    self.rgba(s.color)
  }
}

///|
fn Writer::segs(
  self : Writer,
  segs : ReadOnlyArray[PathSeg],
) -> Unit raise CodecErr {
  if segs.length() > MAX_PATH_SEGS {
    raise CodecMsg("path_segs_limit_exceeded")
  }
  self.u32(segs.length().reinterpret_as_uint())
  for seg in segs {
    match seg {
      Move(x, y) => {
        self.u8(b'\x00')
        self.f64(x)
        self.f64(y)
      }
      Line(x, y) => {
        self.u8(b'\x01')
        self.f64(x)
        self.f64(y)
      }
      Cubic(x1, y1, x2, y2, x, y) => {
        self.u8(b'\x02')
        self.f64(x1)
        self.f64(y1)
        self.f64(x2)
        self.f64(y2)
        self.f64(x)
        self.f64(y)
      }
      Close => self.u8(b'\x03')
    }
  }
}

///|
fn Writer::dashes(
  self : Writer,
  dashes : ReadOnlyArray[Double],
) -> Unit raise CodecErr {
  if dashes.length() > MAX_DASHES {
    raise CodecMsg("dashes_limit_exceeded")
  }
  self.u32(dashes.length().reinterpret_as_uint())
  for d in dashes {
    self.f64(d)
  }
}

///|
fn Writer::draw_op(self : Writer, op : DrawOp) -> Unit raise CodecErr {
  self.u8(op.opcode())
  match op {
    FillRect(rect~, color~) => {
      self.rect(rect)
      self.rgba(color)
    }
    GradientRect(rect~, x0~, y0~, x1~, y1~, has_clip_halfplane~, stops~) => {
      self.rect(rect)
      self.f64(x0)
      self.f64(y0)
      self.f64(x1)
      self.f64(y1)
      self.bool(has_clip_halfplane)
      self.stops(stops)
    }
    RadialGradientRect(rect~, cx0~, cy0~, r0~, cx1~, cy1~, r1~, stops~) => {
      self.rect(rect)
      self.f64(cx0)
      self.f64(cy0)
      self.f64(r0)
      self.f64(cx1)
      self.f64(cy1)
      self.f64(r1)
      self.stops(stops)
    }
    PatternRect(rect~, img_id~, img_ver~, tile_w~, tile_h~, sample_mode~) => {
      self.rect(rect)
      self.u64(img_id)
      self.u64(img_ver)
      self.f64(tile_w)
      self.f64(tile_h)
      self.u8(sample_mode.to_u8())
    }
    StrokeRect(rect~, stroke_w~, color~, raster_mode~) => {
      self.rect(rect)
      self.f64(stroke_w)
      self.rgba(color)
      self.u8(raster_mode.to_u8())
    }
    Glyphs(face_id~, face_ver~, font_size~, color~, integer_snap~, glyphs~) => {
      if glyphs.length() > MAX_GLYPHS {
        raise CodecMsg("glyphs_limit_exceeded")
      }
      self.u64(face_id)
      self.u64(face_ver)
      self.f64(font_size)
      self.rgba(color)
      self.bool(integer_snap)
      self.u32(glyphs.length().reinterpret_as_uint())
      for g in glyphs {
        self.u32(g.glyph_id)
        self.f64(g.x)
        self.f64(g.y)
      }
    }
    Image(rect~, img_id~, img_ver~, sample_mode~) => {
      self.rect(rect)
      self.u64(img_id)
      self.u64(img_ver)
      self.u8(sample_mode.to_u8())
    }
    Path(is_stroke~, even_odd~, stroke_w~, color~, segs~) => {
      self.bool(is_stroke)
      self.bool(even_odd)
      self.f64(stroke_w)
      self.rgba(color)
      self.segs(segs)
    }
    Transform(matrix~) => self.mat2d(matrix)
    ClipRect(rect~) => self.rect(rect)
    Style(fill_alpha~, stroke_alpha~, blend_mode~) => {
      self.f32(fill_alpha)
      self.f32(stroke_alpha)
      self.u8(blend_mode.to_u8())
    }
    PixelCenters(enabled~) | IntegerScreenGlyphs(enabled~) => self.bool(enabled)
    Restore => ()
    ClipPath(even_odd~, segs~) => {
      self.bool(even_odd)
      self.segs(segs)
    }
    Layer(opacity~, blend_mode~, clip_bounds~) => {
      self.f32(opacity)
      self.u8(blend_mode.to_u8())
      self.rect(clip_bounds)
    }
    Mask(mask_kind~, mask_bounds~, prims~) => {
      if prims.length() > MAX_MASK_PRIMS {
        raise CodecMsg("mask_prims_limit_exceeded")
      }
      self.u8(mask_kind.to_u8())
      self.rect(mask_bounds)
      self.u32(prims.length().reinterpret_as_uint())
      for p in prims {
        match p {
          Rect(x, y, w, h, color) => {
            self.u8(b'\x00')
            self.f64(x)
            self.f64(y)
            self.f64(w)
            self.f64(h)
            self.rgba(color)
          }
          Radial(cx0, cy0, r0, cx1, cy1, r1, stops) => {
            self.u8(b'\x01')
            self.f64(cx0)
            self.f64(cy0)
            self.f64(r0)
            self.f64(cx1)
            self.f64(cy1)
            self.f64(r1)
            self.stops(stops)
          }
          Path(eo, color, segs) => {
            self.u8(b'\x02')
            self.bool(eo)
            self.rgba(color)
            self.segs(segs)
          }
        }
      }
    }
    Tile(tile_id~, rect~, rx~, ry~, color~) => {
      self.u64(tile_id)
      self.rect(rect)
      self.u32(rx)
      self.u32(ry)
      self.rgba(color)
    }
    ChartTile(chart_id~, rect~, bars~) => {
      if bars.length() > MAX_CHART_BARS {
        raise CodecMsg("chart_bars_limit_exceeded")
      }
      self.u64(chart_id)
      self.rect(rect)
      self.u32(bars.length().reinterpret_as_uint())
      for b in bars {
        self.f64(b.x)
        self.f64(b.y)
        self.f64(b.w)
        self.f64(b.h)
        self.rgba(b.color)
      }
    }
    OutlinedPath(stroke_w~, fill_color~, stroke_color~, even_odd~, segs~) => {
      self.f64(stroke_w)
      self.rgba(fill_color)
      self.rgba(stroke_color)
      self.bool(even_odd)
      self.segs(segs)
    }
    DashedPath(stroke_w~, color~, dash_offset~, dashes~, segs~) => {
      self.f64(stroke_w)
      self.rgba(color)
      self.f64(dash_offset)
      self.dashes(dashes)
      self.segs(segs)
    }
    RectangleDashedPath(rect~, stroke_w~, color~, dash_offset~, dashes~) => {
      self.rect(rect)
      self.f64(stroke_w)
      self.rgba(color)
      self.f64(dash_offset)
      self.dashes(dashes)
    }
    TextRule(x0~, y0~, x1~, y1~, thickness~, color~, integer_snap~) => {
      self.f64(x0)
      self.f64(y0)
      self.f64(x1)
      self.f64(y1)
      self.f64(thickness)
      self.rgba(color)
      self.bool(integer_snap)
    }
    ImageRow(x~, y~, item_w~, item_h~, gap~, images~) => {
      if images.length() > MAX_IMAGE_ROW_ITEMS {
        raise CodecMsg("image_row_limit_exceeded")
      }
      self.f64(x)
      self.f64(y)
      self.f64(item_w)
      self.f64(item_h)
      self.f64(gap)
      self.u32(images.length().reinterpret_as_uint())
      for img in images {
        self.u64(img.0)
        self.u64(img.1)
      }
    }
    ImageFrame(
      x~,
      y~,
      w~,
      h~,
      border_w~,
      border_color~,
      img_id~,
      img_ver~,
      sample_mode~,
    ) => {
      self.f64(x)
      self.f64(y)
      self.f64(w)
      self.f64(h)
      self.f64(border_w)
      self.rgba(border_color)
      self.u64(img_id)
      self.u64(img_ver)
      self.u8(sample_mode.to_u8())
    }
    BitmapGlyph(rect~, img_id~, img_ver~, color~, integer_snap~) => {
      self.rect(rect)
      self.u64(img_id)
      self.u64(img_ver)
      self.rgba(color)
      self.bool(integer_snap)
    }
  }
}

///|
fn Writer::node(self : Writer, n : DrawNode) -> Unit raise CodecErr {
  if n.resource_refs.length() > MAX_NODE_RESOURCES {
    raise CodecMsg("node_resources_limit_exceeded")
  }
  self.u64(n.id)
  self.u64(n.region_id)
  self.u32(n.spatial_id)
  self.u32(n.clip_id)
  self.u32(n.style_id)
  self.i32(n.z_order)
  self.rect(n.bounds)
  self.u32(n.resource_refs.length().reinterpret_as_uint())
  for r in n.resource_refs {
    self.resource(r)
  }
  self.draw_op(n.op)
}

///|
fn Writer::delta_op(self : Writer, op : SceneDeltaOp) -> Unit raise CodecErr {
  self.u8(op.tag())
  match op {
    SetViewport(vp) => {
      self.f64(vp.scroll_x)
      self.f64(vp.scroll_y)
      self.f64(vp.width)
      self.f64(vp.height)
      self.f64(vp.zoom)
      self.f64(vp.prefetch_margin)
    }
    UpsertSpatial(spatial_id~, matrix~) => {
      self.u32(spatial_id)
      self.mat2d(matrix)
    }
    RemoveSpatial(spatial_id~) => self.u32(spatial_id)
    UpsertClip(clip_id~, clip~) => {
      self.u32(clip_id)
      match clip {
        Rect(x, y, w, h) => {
          self.u8(b'\x00')
          self.f64(x)
          self.f64(y)
          self.f64(w)
          self.f64(h)
        }
        Path(eo, segs) => {
          self.u8(b'\x01')
          self.bool(eo)
          self.segs(segs)
        }
        GradientHalfPlane(x0, y0, x1, y1, keep_pos) => {
          self.u8(b'\x02')
          self.f64(x0)
          self.f64(y0)
          self.f64(x1)
          self.f64(y1)
          self.bool(keep_pos)
        }
      }
    }
    RemoveClip(clip_id~) => self.u32(clip_id)
    UpsertStyle(style_id~, style~) => {
      self.u32(style_id)
      self.f32(style.fill_alpha)
      self.f32(style.stroke_alpha)
      self.u8(style.blend_mode.to_u8())
      self.f64(style.line_width)
      self.f64(style.miter_limit)
      self.u8(style.cap)
      self.u8(style.join)
    }
    RemoveStyle(style_id~) => self.u32(style_id)
    InsertNode(n) | UpdateNode(n) => self.node(n)
    RemoveNode(node_id~) => self.u64(node_id)
    EvictRegion(region_id~) => self.u64(region_id)
    UpdateOverlay(items) => {
      if items.length() > MAX_OVERLAYS {
        raise CodecMsg("overlays_limit_exceeded")
      }
      self.u32(items.length().reinterpret_as_uint())
      for item in items {
        self.u8(item.kind.to_u8())
        self.f64(item.x)
        self.f64(item.y)
        self.f64(item.w)
        self.f64(item.h)
        self.rgba(item.color)
      }
    }
  }
}

///|
/// Encodes a `SceneFrame` into frozen WOSC v2 little-endian bytes with IEEE CRC32.
pub fn encode_scene_frame(frame : SceneFrame) -> Result[Bytes, String] {
  try {
    let req = frame.required_resources()
    let ops = frame.ops()
    if req.length() > MAX_REQUIRED_RESOURCES {
      raise CodecMsg("required_resources_limit_exceeded")
    }
    if ops.length() > MAX_OPS_PER_FRAME {
      raise CodecMsg("ops_per_frame_limit_exceeded")
    }
    let payload = Writer::new()
    payload.u32(req.length().reinterpret_as_uint())
    for r in req {
      payload.resource(r)
    }
    payload.u32(ops.length().reinterpret_as_uint())
    for op in ops {
      payload.delta_op(op)
    }
    let payload_bytes = Bytes::from_array(payload.buf)
    let payload_len = payload_bytes.length()
    let crc = crc32_ieee(payload_bytes, 0, payload_len)
    let frame_kind : UInt32 = match frame {
      Reset(..) => 0U
      Delta(..) => 1U
    }
    let hdr = Writer::new()
    hdr.u32(WOSC_MAGIC)
    hdr.u32(WOSC_VERSION)
    hdr.u32(frame_kind)
    hdr.u64(frame.base_generation())
    hdr.u64(frame.target_generation())
    hdr.u64(frame.doc_version())
    hdr.u32(payload_len.reinterpret_as_uint())
    hdr.u32(crc)
    let total = Array(capacity=WOSC_HEADER_BYTES + payload_len)
    for b in hdr.buf {
      total.push(b)
    }
    for b in payload.buf {
      total.push(b)
    }
    Ok(Bytes::from_array(total))
  } catch {
    CodecMsg(msg) => Err(msg)
  }
}

///|
/// Measures exact encoded bytes attributable to non-overlay ops in `frame`.
pub fn measure_content_bytes(frame : SceneFrame) -> Result[Int32, String] {
  try {
    let mut total = 0
    for op in frame.ops() {
      if !op.is_overlay() {
        let w = Writer::new()
        w.delta_op(op)
        total += w.buf.length()
      }
    }
    Ok(total)
  } catch {
    CodecMsg(msg) => Err(msg)
  }
}
