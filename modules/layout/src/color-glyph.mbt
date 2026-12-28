///|
pub const ColrMaxNodes : Int32 = 128

///|
pub const ColrMaxDepth : Int32 = 16

///|
pub const BitmapMaxEdge : Int32 = 2048

///|
pub const BitmapMaxCompressedBytes : Int32 = 4194304

///|
#derive(Eq)
pub(all) struct BitmapGlyphKey {
  sfnt_key : String
  face_index : Int32
  glyph_id : UInt32
  strike_ppem_x : Int32
  strike_ppem_y : Int32
}

///|
pub fn BitmapGlyphKey::source_key(self : BitmapGlyphKey) -> String {
  "bmp:\{self.sfnt_key}:\{self.face_index}:\{self.glyph_id}:\{self.strike_ppem_x}x\{self.strike_ppem_y}"
}

///|
/// Build a renderer-level cache key combining the source bitmap key with target rendering policy.
pub fn bitmap_target_cache_key(
  source_key : String,
  target_size : Double,
  scale : Double,
  dpr : Double,
  filter : String,
  color_policy : String,
) -> String {
  "\{source_key}|sz=\{target_size}|sc=\{scale}|dpr=\{dpr}|f=\{filter}|c=\{color_policy}"
}

///|
pub(all) struct ExtractedBitmapGlyph {
  key : BitmapGlyphKey
  format : String
  is_sbix : Bool
  data : Bytes
  ppem_x : Int32
  ppem_y : Int32
  origin_x : Int32
  origin_y : Int32
  width : Int32
  height : Int32
}

///|
/// Convert an extracted bitmap glyph's OpenType strike metrics to a top-left page-space `PlacedImage`.
pub fn bitmap_glyph_placed_image(
  glyph : ExtractedBitmapGlyph,
  origin_x_pt : Double,
  baseline_y_pt : Double,
  glyph_scale : Double,
  upem : Int32,
) -> PlacedImage {
  let size_pt = glyph_scale * upem.to_double()
  let ppem_x = glyph.ppem_x.max(1).to_double()
  let ppem_y = glyph.ppem_y.max(1).to_double()
  let px_w = size_pt / ppem_x
  let px_h = size_pt / ppem_y
  let width = glyph.width.to_double() * px_w
  let height = glyph.height.to_double() * px_h
  let x = origin_x_pt + glyph.origin_x.to_double() * px_w
  // sbix originY measures baseline -> bottom edge (Y-up); CBDT bearingY measures baseline -> top edge.
  let y = if glyph.is_sbix {
    baseline_y_pt -
    (glyph.origin_y.to_double() + glyph.height.to_double()) * px_h
  } else {
    baseline_y_pt - glyph.origin_y.to_double() * px_h
  }
  { x, y, width, height, key: glyph.key.source_key(), interpolate: Some(true), }
}

///|
fn dedup_push(list : Array[String], code : String) -> Unit {
  if !list.contains(code) {
    list.push(code)
  }
}

///|
fn color_hex_byte(value : Int32) -> String {
  let clamped = value.clamp(min=0, max=255)
  clamped.to_string(radix=16).pad_start(2, '0')
}

///|
fn hb_color_hex(color : @hb_paint.Color) -> String {
  color_hex_byte(color.r) + color_hex_byte(color.g) + color_hex_byte(color.b)
}

///|
fn resolve_palette_color(
  cpal : @hb_color.CpalTable?,
  palette_index : Int32,
  fg_color : String,
) -> (String, Double) {
  if palette_index == 0xFFFF {
    return (fg_color, 1.0)
  }
  guard cpal is Some(table) else { return (fg_color, 1.0) }
  let colors = table.palette_colors(0)
  guard palette_index >= 0 && palette_index < colors.length() else {
    return (fg_color, 1.0)
  }
  let c = colors[palette_index]
  (hb_color_hex(c), c.a.to_double() / 255.0)
}

///|
fn font_glyph_segments(font : Font, glyph_id : UInt32) -> Array[PathSegment] {
  let segments : Array[PathSegment] = []
  let mut cx = 0.0
  let mut cy = 0.0
  let callbacks : OutlinePenCallbacks = {
    move_to: (x, y) => {
      cx = x
      cy = y
      segments.push(Move(x, y))
    },
    line_to: (x, y) => {
      cx = x
      cy = y
      segments.push(Line(x, y))
    },
    quad_to: (x1, y1, x, y) => {
      // Elevate quadratic Bézier to exact cubic Bézier for PathSegment.
      let c1x = cx + 2.0 / 3.0 * (x1 - cx)
      let c1y = cy + 2.0 / 3.0 * (y1 - cy)
      let c2x = x + 2.0 / 3.0 * (x1 - x)
      let c2y = y + 2.0 / 3.0 * (y1 - y)
      cx = x
      cy = y
      segments.push(Cubic(c1x, c1y, c2x, c2y, x, y))
    },
    curve_to: (x1, y1, x2, y2, x, y) => {
      cx = x
      cy = y
      segments.push(Cubic(x1, y1, x2, y2, x, y))
    },
    close: () => segments.push(Close),
  }
  match draw_font_glyph_outline(font, glyph_id, callbacks) {
    Ok(true) => segments
    _ => []
  }
}

///|
fn segments_bounds(segments : Array[PathSegment]) -> Border? {
  let mut has = false
  let mut min_x = 0.0
  let mut min_y = 0.0
  let mut max_x = 0.0
  let mut max_y = 0.0
  let visit = (x : Double, y : Double) => {
    if !has {
      min_x = x
      max_x = x
      min_y = y
      max_y = y
      has = true
    } else {
      min_x = min_x.min(x)
      max_x = max_x.max(x)
      min_y = min_y.min(y)
      max_y = max_y.max(y)
    }
  }
  for seg in segments {
    match seg {
      Move(x, y) | Line(x, y) => visit(x, y)
      Cubic(x1, y1, x2, y2, x, y) => {
        visit(x1, y1)
        visit(x2, y2)
        visit(x, y)
      }
      Close => ()
    }
  }
  if !has {
    None
  } else {
    Some({ x: min_x, y: min_y, width: max_x - min_x, height: max_y - min_y, })
  }
}

///|
fn normalize_color_line_stops(
  line : @hb_paint.ColorLine,
  cpal : @hb_color.CpalTable?,
  instancer : @hb_color.ColrVarInstancer,
  fg_color : String,
  diagnostics : Array[String],
) -> Array[GradientStop]? {
  if line.extendMode != 0 {
    dedup_push(diagnostics, "colr-unsupported-extend-mode")
  }
  if line.stops.is_empty() {
    return None
  }
  let raw : Array[GradientStop] = []
  for stop in line.stops {
    let pos = instancer
      .f2dot14(stop.offset, stop.var_idx_base, 0)
      .clamp(min=0.0, max=1.0)
    let alpha_scale = instancer
      .f2dot14(stop.alpha, stop.var_idx_base, 1)
      .clamp(min=0.0, max=1.0)
    let (color, base_alpha) = resolve_palette_color(
      cpal,
      stop.palette_index,
      fg_color,
    )
    raw.push({
      position: pos,
      color,
      opacity: (base_alpha * alpha_scale).clamp(min=0.0, max=1.0),
    })
  }
  raw.sort_by((a, b) => a.position.compare(b.position))
  if raw.length() == 1 {
    raw.push({ ..raw[0], position: 1.0, })
  }
  if raw.length() > GradientStopCount {
    dedup_push(diagnostics, "colr-gradient-stops-clamped")
    let trimmed : Array[GradientStop] = []
    for i in 0..<(GradientStopCount - 1) {
      trimmed.push(raw[i])
    }
    trimmed.push(raw[raw.length() - 1])
    return Some(trimmed)
  }
  Some(raw)
}

///|
fn colr_paint_transform(
  paint : @hb_paint.Paint,
  instancer : @hb_color.ColrVarInstancer,
) -> (Matrix, @hb_paint.Paint)? {
  match paint {
    @hb_paint.Transform(aff, child) => {
      let a = instancer.f16dot16(aff.xx, aff.var_idx_base, 0)
      let b = instancer.f16dot16(aff.yx, aff.var_idx_base, 1)
      let c = instancer.f16dot16(aff.xy, aff.var_idx_base, 2)
      let d = instancer.f16dot16(aff.yy, aff.var_idx_base, 3)
      let e = instancer.f16dot16(aff.dx, aff.var_idx_base, 4)
      let f = instancer.f16dot16(aff.dy, aff.var_idx_base, 5)
      Some(({ a, b, c, d, e, f, }, child))
    }
    @hb_paint.Translate(dx, dy, var_idx, child) =>
      Some(
        (
          {
            a: 1.0,
            b: 0.0,
            c: 0.0,
            d: 1.0,
            e: instancer.fword(dx, var_idx, 0),
            f: instancer.fword(dy, var_idx, 1),
          },
          child,
        ),
      )
    @hb_paint.Scale(sx, sy, var_idx, child) =>
      Some(
        (
          {
            a: instancer.f2dot14(sx, var_idx, 0),
            b: 0.0,
            c: 0.0,
            d: instancer.f2dot14(sy, var_idx, 1),
            e: 0.0,
            f: 0.0,
          },
          child,
        ),
      )
    @hb_paint.ScaleAroundCenter(sx, sy, cx, cy, var_idx, child) => {
      let fx = instancer.f2dot14(sx, var_idx, 0)
      let fy = instancer.f2dot14(sy, var_idx, 1)
      let px = instancer.fword(cx, var_idx, 2)
      let py = instancer.fword(cy, var_idx, 3)
      Some(
        (
          { a: fx, b: 0.0, c: 0.0, d: fy, e: px - fx * px, f: py - fy * py, },
          child,
        ),
      )
    }
    @hb_paint.ScaleUniform(s, var_idx, child) => {
      let f = instancer.f2dot14(s, var_idx, 0)
      Some(({ a: f, b: 0.0, c: 0.0, d: f, e: 0.0, f: 0.0, }, child))
    }
    @hb_paint.ScaleUniformAroundCenter(s, cx, cy, var_idx, child) => {
      let f = instancer.f2dot14(s, var_idx, 0)
      let px = instancer.fword(cx, var_idx, 1)
      let py = instancer.fword(cy, var_idx, 2)
      Some(
        ({ a: f, b: 0.0, c: 0.0, d: f, e: px - f * px, f: py - f * py, }, child),
      )
    }
    @hb_paint.Rotate(angle, var_idx, child) => {
      let rad = instancer.f2dot14(angle, var_idx, 0) * @math.PI
      let cos_a = @math.cos(rad)
      let sin_a = @math.sin(rad)
      Some(
        ({ a: cos_a, b: sin_a, c: -sin_a, d: cos_a, e: 0.0, f: 0.0, }, child),
      )
    }
    @hb_paint.RotateAroundCenter(angle, cx, cy, var_idx, child) => {
      let rad = instancer.f2dot14(angle, var_idx, 0) * @math.PI
      let px = instancer.fword(cx, var_idx, 1)
      let py = instancer.fword(cy, var_idx, 2)
      let cos_a = @math.cos(rad)
      let sin_a = @math.sin(rad)
      Some(
        (
          {
            a: cos_a,
            b: sin_a,
            c: -sin_a,
            d: cos_a,
            e: px - cos_a * px + sin_a * py,
            f: py - sin_a * px - cos_a * py,
          },
          child,
        ),
      )
    }
    @hb_paint.Skew(sx, sy, var_idx, child) => {
      let tx = @math.tan(-instancer.f2dot14(sx, var_idx, 0) * @math.PI)
      let ty = @math.tan(instancer.f2dot14(sy, var_idx, 1) * @math.PI)
      Some(({ a: 1.0, b: ty, c: tx, d: 1.0, e: 0.0, f: 0.0, }, child))
    }
    @hb_paint.SkewAroundCenter(sx, sy, cx, cy, var_idx, child) => {
      let tx = @math.tan(-instancer.f2dot14(sx, var_idx, 0) * @math.PI)
      let ty = @math.tan(instancer.f2dot14(sy, var_idx, 1) * @math.PI)
      let px = instancer.fword(cx, var_idx, 2)
      let py = instancer.fword(cy, var_idx, 3)
      Some(({ a: 1.0, b: ty, c: tx, d: 1.0, e: -tx * py, f: -ty * px, }, child))
    }
    _ => None
  }
}

///|
priv struct ColrEvalState {
  font : Font
  colr : @hb_color.ColrTable
  cpal : @hb_color.CpalTable?
  instancer : @hb_color.ColrVarInstancer
  fg_color : String
  mut nodes : Int32
  diagnostics : Array[String]
  visiting : Map[Int32, Bool]
  out : Array[PositionedPrimitive]
  mut degraded : Bool
}

///|
fn ColrEvalState::eval_clipped_fill(
  self : ColrEvalState,
  clip_path : Array[PathSegment],
  paint : @hb_paint.Paint,
  depth : Int32,
) -> Unit {
  if self.degraded || depth > ColrMaxDepth {
    if depth > ColrMaxDepth {
      dedup_push(self.diagnostics, "colr-depth-exceeded")
      self.degraded = true
    }
    return
  }
  self.nodes += 1
  if self.nodes > ColrMaxNodes {
    dedup_push(self.diagnostics, "colr-node-limit-exceeded")
    self.degraded = true
    return
  }
  match paint {
    @hb_paint.Solid(palette_index, alpha_raw, var_idx) => {
      let (color, base_alpha) = resolve_palette_color(
        self.cpal,
        palette_index,
        self.fg_color,
      )
      let alpha_scale = self.instancer
        .f2dot14(alpha_raw, var_idx, 0)
        .clamp(min=0.0, max=1.0)
      let alpha = (base_alpha * alpha_scale).clamp(min=0.0, max=1.0)
      if alpha > 0.0 && !clip_path.is_empty() {
        self.out.push(
          Path(clip_path, color, "", 0.0, {
            ..PathStyle::solid(),
            fillAlpha: alpha,
          }),
        )
      }
    }
    @hb_paint.LinearGradient(line, x0, y0, x1, y1, x2, y2, var_idx) => {
      guard normalize_color_line_stops(
          line,
          self.cpal,
          self.instancer,
          self.fg_color,
          self.diagnostics,
        )
        is Some(stops) else {
        return
      }
      let p0x = self.instancer.fword(x0, var_idx, 0)
      let p0y = self.instancer.fword(y0, var_idx, 1)
      let p1x = self.instancer.fword(x1, var_idx, 2)
      let p1y = self.instancer.fword(y1, var_idx, 3)
      let p2x = self.instancer.fword(x2, var_idx, 4)
      let p2y = self.instancer.fword(y2, var_idx, 5)
      // OpenType COLR v1 projects (p1 - p0) onto the perpendicular of (p2 - p0).
      let r0x = p2x - p0x
      let r0y = p2y - p0y
      let r_len_sq = r0x * r0x + r0y * r0y
      let (dx, dy) = if r_len_sq > 1.0e-9 {
        let nx = -r0y
        let ny = r0x
        let dot = ((p1x - p0x) * nx + (p1y - p0y) * ny) / r_len_sq
        (dot * nx, dot * ny)
      } else {
        (p1x - p0x, p1y - p0y)
      }
      let len = (dx * dx + dy * dy).sqrt()
      guard len > 1.0e-6 else {
        let last = stops[stops.length() - 1]
        self.out.push(
          Path(clip_path, last.color, "", 0.0, {
            ..PathStyle::solid(),
            fillAlpha: last.opacity,
          }),
        )
        return
      }
      guard segments_bounds(clip_path) is Some(bounds) else { return }
      let pad = (bounds.width.abs() + bounds.height.abs()).max(len) * 2.0
      self.out.push(ClipPath(clip_path, false))
      self.out.push(
        Transform({ a: dx, b: dy, c: -dy / len, d: dx / len, e: p0x, f: p0y, }),
      )
      self.out.push(
        GradientRectangle(
          { x: 0.0, y: -pad, width: 1.0, height: pad * 2.0, },
          stops,
        ),
      )
      self.out.push(Restore)
      self.out.push(Restore)
    }
    @hb_paint.RadialGradient(line, x0, y0, r0, x1, y1, r1, var_idx) => {
      guard normalize_color_line_stops(
          line,
          self.cpal,
          self.instancer,
          self.fg_color,
          self.diagnostics,
        )
        is Some(stops) else {
        return
      }
      let cx0 = self.instancer.fword(x0, var_idx, 0)
      let cy0 = self.instancer.fword(y0, var_idx, 1)
      let rad0 = self.instancer.fword(r0, var_idx, 2).max(0.0)
      let cx1 = self.instancer.fword(x1, var_idx, 3)
      let cy1 = self.instancer.fword(y1, var_idx, 4)
      let rad1 = self.instancer.fword(r1, var_idx, 5).max(1.0)
      if (cx0 - cx1).abs() > 1.0 || (cy0 - cy1).abs() > 1.0 || rad0 > 1.0 {
        dedup_push(self.diagnostics, "colr-radial-simplified")
      }
      let side = rad1.max(rad0) * 2.0
      self.out.push(ClipPath(clip_path, false))
      self.out.push(
        RadialGradientRectangle(
          {
            x: cx1 - side / 2.0,
            y: cy1 - side / 2.0,
            width: side,
            height: side,
          },
          stops,
        ),
      )
      self.out.push(Restore)
    }
    _ => {
      self.out.push(ClipPath(clip_path, false))
      self.eval_paint(paint, depth + 1)
      self.out.push(Restore)
    }
  }
}

///|
fn ColrEvalState::eval_paint(
  self : ColrEvalState,
  paint : @hb_paint.Paint,
  depth : Int32,
) -> Unit {
  if self.degraded {
    return
  }
  if depth > ColrMaxDepth {
    dedup_push(self.diagnostics, "colr-depth-exceeded")
    self.degraded = true
    return
  }
  self.nodes += 1
  if self.nodes > ColrMaxNodes {
    dedup_push(self.diagnostics, "colr-node-limit-exceeded")
    self.degraded = true
    return
  }
  if colr_paint_transform(paint, self.instancer) is Some((matrix, child)) {
    self.out.push(Transform(matrix))
    self.eval_paint(child, depth + 1)
    self.out.push(Restore)
    return
  }
  match paint {
    @hb_paint.ColrLayers(first, count) => {
      guard count >= 0 && count <= ColrMaxNodes else {
        dedup_push(self.diagnostics, "colr-node-limit-exceeded")
        self.degraded = true
        return
      }
      for i in 0..<count {
        match self.colr.layer_paint(first + i) {
          Ok(Some(child)) => self.eval_paint(child, depth + 1)
          Ok(None) => ()
          Err(_) => {
            dedup_push(self.diagnostics, "colr-invalid-layer")
            self.degraded = true
            return
          }
        }
        if self.degraded {
          return
        }
      }
    }
    @hb_paint.Glyph(gid, child) => {
      guard gid >= 0 else {
        dedup_push(self.diagnostics, "colr-invalid-glyph")
        self.degraded = true
        return
      }
      let path = font_glyph_segments(self.font, gid.reinterpret_as_uint())
      if !path.is_empty() {
        self.eval_clipped_fill(path, child, depth + 1)
      }
    }
    @hb_paint.ColrGlyph(gid) => {
      if self.visiting.contains(gid) {
        dedup_push(self.diagnostics, "colr-cycle-detected")
        self.degraded = true
        return
      }
      self.visiting[gid] = true
      match self.colr.paint_for_glyph(gid) {
        Ok(Some(child)) => self.eval_paint(child, depth + 1)
        Ok(None) => ()
        Err(_) => {
          dedup_push(self.diagnostics, "colr-invalid-glyph")
          self.degraded = true
        }
      }
      self.visiting.remove(gid)
    }
    @hb_paint.Composite(mode, src, backdrop) =>
      match mode {
        0 => () // Clear
        1 => self.eval_paint(src, depth + 1) // Src
        2 => self.eval_paint(backdrop, depth + 1) // Dest
        3 => {
          // SrcOver
          self.eval_paint(backdrop, depth + 1)
          self.eval_paint(src, depth + 1)
        }
        4 => {
          // DestOver
          self.eval_paint(src, depth + 1)
          self.eval_paint(backdrop, depth + 1)
        }
        _ => {
          dedup_push(self.diagnostics, "colr-unsupported-composite")
          self.degraded = true
        }
      }
    @hb_paint.Solid(_, _, _)
    | @hb_paint.LinearGradient(_, _, _, _, _, _, _, _)
    | @hb_paint.RadialGradient(_, _, _, _, _, _, _, _) => {
      let upem = self.font.upem.to_double()
      let box_path : Array[PathSegment] = [
        Move(0.0, 0.0),
        Line(upem, 0.0),
        Line(upem, upem),
        Line(0.0, upem),
        Close,
      ]
      self.eval_clipped_fill(box_path, paint, depth + 1)
    }
    @hb_paint.SweepGradient(_, _, _, _, _, _) => {
      dedup_push(self.diagnostics, "colr-unsupported-paint")
      self.degraded = true
    }
    _ => {
      dedup_push(self.diagnostics, "colr-unsupported-paint")
      self.degraded = true
    }
  }
}

///|
fn eval_colr_v0(
  font : Font,
  colr : @hb_color.ColrTable,
  cpal : @hb_color.CpalTable?,
  glyph_id : Int32,
  fg_color : String,
) -> Array[PositionedPrimitive]? {
  guard colr.glyph_layers(glyph_id) is Some(layers) else { return None }
  guard layers.length() <= ColrMaxNodes else { return None }
  let out : Array[PositionedPrimitive] = []
  for layer in layers {
    let (color, alpha) = resolve_palette_color(
      cpal,
      layer.color_index,
      fg_color,
    )
    if alpha <= 0.0 {
      continue
    }
    let path = font_glyph_segments(font, layer.glyph_id.reinterpret_as_uint())
    if !path.is_empty() {
      out.push(
        Path(path, color, "", 0.0, { ..PathStyle::solid(), fillAlpha: alpha, }),
      )
    }
  }
  Some(out)
}

///|
fn resolve_font_colr_primitives(
  font : Font,
  glyph_id : UInt32,
  fg_color : String,
  origin_x : Double,
  origin_y : Double,
  scale : Double,
) -> (Array[PositionedPrimitive]?, Array[String]) {
  let diagnostics : Array[String] = []
  guard font.colr is Some(colr) else { return (None, diagnostics) }
  let gid = glyph_id.reinterpret_as_int()
  let inner : Array[PositionedPrimitive]? = if colr.has_v1() {
    match colr.paint_for_glyph(gid) {
      Ok(Some(paint)) => {
        let state : ColrEvalState = {
          font,
          colr,
          cpal: font.cpal,
          instancer: colr.var_instancer(font.normalized_coords),
          fg_color,
          nodes: 0,
          diagnostics,
          visiting: Map([(gid, true)]),
          out: [],
          degraded: false,
        }
        state.eval_paint(paint, 0)
        if state.degraded {
          // Safe degradation: try v0 layers if present, else let caller fall back to monochrome outline.
          eval_colr_v0(font, colr, font.cpal, gid, fg_color)
        } else {
          Some(state.out)
        }
      }
      Ok(None) => eval_colr_v0(font, colr, font.cpal, gid, fg_color)
      Err(_) => {
        dedup_push(diagnostics, "colr-invalid-table")
        eval_colr_v0(font, colr, font.cpal, gid, fg_color)
      }
    }
  } else {
    eval_colr_v0(font, colr, font.cpal, gid, fg_color)
  }
  guard inner is Some(children) else { return (None, diagnostics) }
  if children.is_empty() {
    return (Some([]), diagnostics)
  }
  let wrapped : Array[PositionedPrimitive] = [
    Transform({ a: scale, b: 0.0, c: 0.0, d: -scale, e: origin_x, f: origin_y, }),
  ]
  wrapped.append(children)
  wrapped.push(Restore)
  (Some(wrapped), diagnostics)
}

///|
/// Resolve a COLR v0/v1 glyph into positioned vector primitives in page coordinates.
/// Returns `(Some(primitives), diagnostics)` when colored layers apply, or `(None, diagnostics)`
/// when the glyph has no COLR data or degraded due to budget/cycle/unsupported paint limits.
pub fn TextProbe::resolve_colr_glyph(
  self : TextProbe,
  font_index : Int32,
  glyph_id : UInt32,
  fg_color : String,
  origin_x : Double,
  origin_y : Double,
  scale : Double,
) -> (Array[PositionedPrimitive]?, Array[String]) raise @failure.Failure {
  self.check()
  guard font_index >= 0 && font_index < self.fonts.length() else {
    @failure.reject("missing-font", "Unknown font")
  }
  resolve_font_colr_primitives(
    self.fonts[font_index],
    glyph_id,
    fg_color,
    origin_x,
    origin_y,
    scale,
  )
}

///|
/// Select the best bitmap strike for `target_ppem` (smallest strike >= target, else largest).
fn select_bitmap_strike(
  strikes : @skrifa_core.BitmapStrikes,
  target_ppem : Int32,
) -> @skrifa_core.BitmapStrike? {
  let target = target_ppem.max(1)
  let all = strikes.iter()
  if all.is_empty() {
    return None
  }
  let mut best_ge : @skrifa_core.BitmapStrike? = None
  let mut best_max : @skrifa_core.BitmapStrike? = None
  for strike in all {
    let ppem = strike.ppem_x().max(strike.ppem_y())
    if ppem <= 0 {
      continue
    }
    if ppem >= target {
      if best_ge is None ||
        ppem < best_ge.unwrap().ppem_x().max(best_ge.unwrap().ppem_y()) {
        best_ge = Some(strike)
      }
    }
    if best_max is None ||
      ppem > best_max.unwrap().ppem_x().max(best_max.unwrap().ppem_y()) {
      best_max = Some(strike)
    }
  }
  match best_ge {
    Some(_) => best_ge
    None => best_max
  }
}

///|
fn validate_bitmap_png_bytes(
  bytes : Bytes,
  budget : @fonts.FontBudget,
) -> Result[(Int32, Int32), String] {
  let len = bytes.length()
  if len <= 0 ||
    len > BitmapMaxCompressedBytes ||
    len > budget.max_bitmap_batch_bytes {
    return Err("bitmap-budget-exceeded")
  }
  // Validate PNG signature and IHDR dimensions before any decoder allocation (PNG bomb guard).
  guard raster_header(bytes) is Some(("png", w64, h64)) else {
    return Err("bitmap-invalid-image")
  }
  guard w64 > 0L &&
    h64 > 0L &&
    w64 <= BitmapMaxEdge.to_int64() &&
    h64 <= BitmapMaxEdge.to_int64() else {
    return Err("bitmap-budget-exceeded")
  }
  guard w64 * h64 <= budget.max_bitmap_pixels.to_int64() else {
    return Err("bitmap-budget-exceeded")
  }
  Ok((w64.to_int(), h64.to_int()))
}

///|
fn validate_bitmap_payload(
  glyph : @skrifa_core.BitmapGlyph,
  budget : @fonts.FontBudget,
) -> Result[(Int32, Int32, Bytes), String] {
  guard glyph.format() is @skrifa_core.Png else {
    return Err("unsupported-bitmap-format")
  }
  let raw_view = glyph.data()
  let len = raw_view.length()
  if len <= 0 ||
    len > BitmapMaxCompressedBytes ||
    len > budget.max_bitmap_batch_bytes {
    return Err("bitmap-budget-exceeded")
  }
  let bytes = raw_view.to_owned()
  match validate_bitmap_png_bytes(bytes, budget) {
    Err(code) => Err(code)
    Ok((w, h)) => Ok((w, h, bytes))
  }
}

///|
/// Extract a bounded `sbix` or `CBDT/CBLC` bitmap glyph with strict `FontBudget` checks.
/// Rejects PNG bombs cleanly before caching or decoding.
pub fn TextProbe::extract_bitmap_glyph(
  self : TextProbe,
  font_index : Int32,
  glyph_id : UInt32,
  target_ppem : Int32,
) -> Result[ExtractedBitmapGlyph?, String] raise @failure.Failure {
  self.check()
  guard font_index >= 0 && font_index < self.fonts.length() else {
    @failure.reject("missing-font", "Unknown font")
  }
  let font = self.fonts[font_index]
  guard font.skrifa_bitmaps is Some(strikes) else { return Ok(None) }
  guard glyph_id <= 65535U else { return Ok(None) }
  guard select_bitmap_strike(strikes, target_ppem) is Some(strike) else {
    return Ok(None)
  }
  guard strike.get(@moon_skrifa.GlyphId(glyph_id.to_uint16())) is Some(glyph) else {
    return Ok(None)
  }
  match validate_bitmap_payload(glyph, self.budget) {
    Err(code) => {
      dedup_push(self.color_diagnostics, code)
      Err(code)
    }
    Ok((width, height, data)) => {
      let key : BitmapGlyphKey = {
        sfnt_key: font.sha256,
        face_index: font.face_index,
        glyph_id,
        strike_ppem_x: glyph.ppem_x(),
        strike_ppem_y: glyph.ppem_y(),
      }
      let source_key = key.source_key()
      if !self.bitmap_cache.contains(source_key) {
        if data.length() >
          self.budget.max_bitmap_batch_bytes - self.bitmap_cache_bytes {
          dedup_push(self.color_diagnostics, "bitmap-budget-exceeded")
          return Err("bitmap-budget-exceeded")
        }
        self.bitmap_cache[source_key] = data
        self.bitmap_cache_bytes += data.length()
      }
      let is_sbix = strike.format() is @skrifa_core.Sbix
      Ok(
        Some({
          key,
          format: "png",
          is_sbix,
          data,
          ppem_x: glyph.ppem_x(),
          ppem_y: glyph.ppem_y(),
          origin_x: glyph.origin_x(),
          origin_y: glyph.origin_y(),
          width,
          height,
        }),
      )
    }
  }
}

///|
/// Return validated compressed PNG bytes for a cached source bitmap glyph key.
pub fn TextProbe::bitmap_glyph_bytes(
  self : TextProbe,
  source_key : String,
) -> Bytes? {
  self.bitmap_cache.get(source_key)
}

///|
/// Return PNG dimensions and validated bytes for a cached `bmp:` glyph key under `self.budget`.
pub fn TextProbe::validated_bitmap_glyph(
  self : TextProbe,
  source_key : String,
) -> Result[(Int32, Int32, Bytes)?, String] {
  if !source_key.has_prefix("bmp:") {
    return Ok(None)
  }
  guard self.bitmap_cache.get(source_key) is Some(bytes) else {
    return Ok(None)
  }
  match validate_bitmap_png_bytes(bytes, self.budget) {
    Ok((w, h)) => Ok(Some((w, h, bytes)))
    Err(code) => Err(code)
  }
}

///|
/// Return validated PNG dimensions for a cached `bmp:` glyph key without allocating pixels.
pub fn TextProbe::bitmap_glyph_dimensions(
  self : TextProbe,
  source_key : String,
) -> (Int32, Int32)? {
  match self.validated_bitmap_glyph(source_key) {
    Ok(Some((w, h, _))) => Some((w, h))
    _ => None
  }
}

///|
/// Copy newly extracted `bmp:` glyph PNG entries from a forked render probe into `self`
/// while re-validating `FontBudget` and PNG `IHDR` bounds.
pub fn TextProbe::sync_bitmap_cache_from(
  self : TextProbe,
  source : TextProbe,
  keys : Array[String],
) -> Unit raise @failure.Failure {
  for key in keys {
    if !key.has_prefix("bmp:") || self.bitmap_cache.contains(key) {
      continue
    }
    guard source.bitmap_cache.get(key) is Some(bytes) else { continue }
    match validate_bitmap_png_bytes(bytes, self.budget) {
      Err(code) =>
        @failure.reject(
          code,
          "Bitmap glyph failed budget or PNG validation",
          part=key,
        )
      Ok(_) => {
        if bytes.length() >
          self.budget.max_bitmap_batch_bytes - self.bitmap_cache_bytes {
          dedup_push(self.color_diagnostics, "bitmap-budget-exceeded")
          @failure.reject(
            "bitmap-budget-exceeded",
            "Bitmap glyph batch byte budget exceeded",
            part=key,
          )
        }
        self.bitmap_cache[key] = bytes
        self.bitmap_cache_bytes += bytes.length()
      }
    }
  }
}

///|
/// Return the active `FontBudget` bitmap pixel limit and batch byte limit.
pub fn TextProbe::bitmap_budget(self : TextProbe) -> (Int32, Int32) {
  (self.budget.max_bitmap_pixels, self.budget.max_bitmap_batch_bytes)
}

///|
/// Return deduplicated color/bitmap glyph diagnostics collected on this probe.
pub fn TextProbe::color_glyph_diagnostics(self : TextProbe) -> Array[String] {
  self.color_diagnostics.copy()
}

///|
/// Assemble a HarfBuzz `Face` from individually range-fetched OpenType tables using `Face::set_table()`.
pub fn assemble_hb_face_from_tables(
  tables : Array[(String, Bytes)],
  index~ : Int32 = 0,
  upem~ : Int32 = 0,
) -> @face.Face raise @failure.Failure {
  let face = @face.Face::from_bytes(b"", index~)
  if upem > 0 {
    face.set_upem(upem)
  }
  for (tag_str, data) in tables {
    guard tag_str.length() == 4 else {
      @failure.reject("malformed-font", "Invalid SFNT table tag: " + tag_str)
    }
    face.set_table(
      @common.Tag::from_string(tag_str),
      @hb_blob.Blob::from_bytes(data),
    )
  }
  face
}
