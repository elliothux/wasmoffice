///|
/// Compiles device-independent WOSC `DrawNode` lists directly into PDF 1.7
/// vector content-stream operators.
///
/// Zero full-page rasterization: rectangles, paths, dashes, clips, transparency,
/// soft masks, gradients, images, and text emit native PDF operators.

///|
priv struct PageEmitter {
  doc : PdfDocBuilder
  font_env : @fonts.LayoutFontEnv?
  images_by_key : Map[(UInt64, UInt64), @print.OutputImageAsset]
  glyph_unicode : Map[UInt64, Map[UInt32, String]]?
  sb : StringBuilder
  used_fonts : Map[String, Int32]
  used_gstates : Map[String, Int32]
  used_images : Map[String, Int32]
  used_shadings : Map[String, Int32]
  gs_stack : Array[(Double, Double)]
  mut fill_alpha : Double
  mut stroke_alpha : Double
  mut vector_path_ops : Int32
  mut vector_rect_ops : Int32
  mut text_draw_ops : Int32
}

///|
fn PageEmitter::new(
  doc : PdfDocBuilder,
  font_env : @fonts.LayoutFontEnv?,
  images : ReadOnlyArray[@print.OutputImageAsset],
  glyph_unicode : Map[UInt64, Map[UInt32, String]]?,
) -> PageEmitter {
  let images_by_key : Map[(UInt64, UInt64), @print.OutputImageAsset] = Map([])
  for asset in images {
    images_by_key[(asset.img_id, asset.img_ver)] = asset
  }
  {
    doc,
    font_env,
    images_by_key,
    glyph_unicode,
    sb: StringBuilder(),
    used_fonts: Map([]),
    used_gstates: Map([]),
    used_images: Map([]),
    used_shadings: Map([]),
    gs_stack: [],
    fill_alpha: 1.0,
    stroke_alpha: 1.0,
    vector_path_ops: 0,
    vector_rect_ops: 0,
    text_draw_ops: 0,
  }
}

///|
fn PageEmitter::push_gs(self : PageEmitter) -> Unit {
  self.gs_stack.push((self.fill_alpha, self.stroke_alpha))
  self.sb.write_string("q\n")
}

///|
fn PageEmitter::pop_gs(self : PageEmitter) -> Unit {
  match self.gs_stack.pop() {
    Some((fa, sa)) => {
      self.fill_alpha = fa
      self.stroke_alpha = sa
      self.sb.write_string("Q\n")
    }
    None => ()
  }
}

///|
fn PageEmitter::use_ext_gstate(
  self : PageEmitter,
  fill_alpha : Double,
  stroke_alpha : Double,
  blend_mode : @scene.BlendMode,
) -> String {
  let (name, id) = self.doc.get_or_create_ext_gstate(
    fill_alpha, stroke_alpha, blend_mode,
  )
  self.used_gstates[name] = id
  name
}

///|
fn PageEmitter::emit_fill_color_scope(
  self : PageEmitter,
  color : @scene.Rgba8,
) -> Bool {
  let a = color.a.to_int().to_double() / 255.0
  let needs_gs = a < 0.9999
  if needs_gs {
    self.sb.write_string("q\n")
    let eff = self.fill_alpha * a
    let gs = self.use_ext_gstate(eff, self.stroke_alpha, @scene.Normal)
    self.sb.write_string("/\{gs} gs\n")
  }
  self.sb.write_string("\{fmt_rgb(color)} rg\n")
  needs_gs
}

///|
fn PageEmitter::emit_stroke_color_scope(
  self : PageEmitter,
  color : @scene.Rgba8,
) -> Bool {
  let a = color.a.to_int().to_double() / 255.0
  let needs_gs = a < 0.9999
  if needs_gs {
    self.sb.write_string("q\n")
    let eff = self.stroke_alpha * a
    let gs = self.use_ext_gstate(self.fill_alpha, eff, @scene.Normal)
    self.sb.write_string("/\{gs} gs\n")
  }
  self.sb.write_string("\{fmt_rgb(color)} RG\n")
  needs_gs
}

///|
fn write_path_segs(
  sb : StringBuilder,
  segs : ReadOnlyArray[@scene.PathSeg],
) -> Unit {
  for seg in segs {
    match seg {
      Move(x, y) => sb.write_string("\{fmt_num(x)} \{fmt_num(y)} m\n")
      Line(x, y) => sb.write_string("\{fmt_num(x)} \{fmt_num(y)} l\n")
      Cubic(x1, y1, x2, y2, x, y) =>
        sb.write_string(
          "\{fmt_num(x1)} \{fmt_num(y1)} \{fmt_num(x2)} \{fmt_num(y2)} \{fmt_num(x)} \{fmt_num(y)} c\n",
        )
      Close => sb.write_string("h\n")
    }
  }
}

///|
fn write_rounded_rect_segs(
  sb : StringBuilder,
  rect : @scene.Rect,
  rx_raw : Double,
  ry_raw : Double,
) -> Unit {
  let rx = rx_raw.min(rect.w * 0.5).max(0.0)
  let ry = ry_raw.min(rect.h * 0.5).max(0.0)
  let k = 0.5522847498
  let x = rect.x
  let y = rect.y
  let r = rect.x + rect.w
  let b = rect.y + rect.h
  let kx = rx * k
  let ky = ry * k
  sb.write_string("\{fmt_num(x + rx)} \{fmt_num(y)} m\n")
  sb.write_string("\{fmt_num(r - rx)} \{fmt_num(y)} l\n")
  sb.write_string(
    "\{fmt_num(r - rx + kx)} \{fmt_num(y)} \{fmt_num(r)} \{fmt_num(y + ry - ky)} \{fmt_num(r)} \{fmt_num(y + ry)} c\n",
  )
  sb.write_string("\{fmt_num(r)} \{fmt_num(b - ry)} l\n")
  sb.write_string(
    "\{fmt_num(r)} \{fmt_num(b - ry + ky)} \{fmt_num(r - rx + kx)} \{fmt_num(b)} \{fmt_num(r - rx)} \{fmt_num(b)} c\n",
  )
  sb.write_string("\{fmt_num(x + rx)} \{fmt_num(b)} l\n")
  sb.write_string(
    "\{fmt_num(x + rx - kx)} \{fmt_num(b)} \{fmt_num(x)} \{fmt_num(b - ry + ky)} \{fmt_num(x)} \{fmt_num(b - ry)} c\n",
  )
  sb.write_string("\{fmt_num(x)} \{fmt_num(y + ry)} l\n")
  sb.write_string(
    "\{fmt_num(x)} \{fmt_num(y + ry - ky)} \{fmt_num(x + rx - kx)} \{fmt_num(y)} \{fmt_num(x + rx)} \{fmt_num(y)} c\n",
  )
  sb.write_string("h\n")
}

///|
fn write_dash_array(
  sb : StringBuilder,
  dashes : ReadOnlyArray[Double],
  dash_offset : Double,
) -> Unit {
  sb.write_char('[')
  for i in 0..<dashes.length() {
    if i > 0 {
      sb.write_char(' ')
    }
    let d = if dashes[i] < 0.0 { 0.0 } else { dashes[i] }
    sb.write_string(fmt_num(d))
  }
  sb.write_string("] \{fmt_num(dash_offset)} d\n")
}

///|
fn PageEmitter::emit_fill_rect(
  self : PageEmitter,
  rect : @scene.Rect,
  color : @scene.Rgba8,
) -> Unit {
  let gs = self.emit_fill_color_scope(color)
  self.sb.write_string(
    "\{fmt_num(rect.x)} \{fmt_num(rect.y)} \{fmt_num(rect.w)} \{fmt_num(rect.h)} re f\n",
  )
  if gs {
    self.sb.write_string("Q\n")
  }
  self.vector_rect_ops += 1
}

///|
fn PageEmitter::emit_stroke_rect(
  self : PageEmitter,
  rect : @scene.Rect,
  stroke_w : Double,
  color : @scene.Rgba8,
) -> Unit {
  let gs = self.emit_stroke_color_scope(color)
  self.sb.write_string(
    "\{fmt_num(stroke_w.max(0.0))} w\n\{fmt_num(rect.x)} \{fmt_num(rect.y)} \{fmt_num(rect.w)} \{fmt_num(rect.h)} re S\n",
  )
  if gs {
    self.sb.write_string("Q\n")
  }
  self.vector_rect_ops += 1
}

///|
fn PageEmitter::emit_image(
  self : PageEmitter,
  rect : @scene.Rect,
  img_id : UInt64,
  img_ver : UInt64,
) -> Unit raise @base.CoreError {
  if rect.w <= 0.0 || rect.h <= 0.0 {
    return
  }
  match self.images_by_key.get((img_id, img_ver)) {
    Some(asset) => {
      let (name, obj_id) = self.doc.get_or_create_image_xobject(asset)
      self.used_images[name] = obj_id
      // Flip image Y locally so row 0 lands at WOSC top `rect.y`.
      self.sb.write_string(
        "q\n\{fmt_mat(rect.w)} 0 0 \{fmt_mat(-rect.h)} \{fmt_mat(rect.x)} \{fmt_mat(rect.y + rect.h)} cm\n/\{name} Do\nQ\n",
      )
    }
    None =>
      raise @base.InvalidTarget(
        reason="missing_image_asset: img_id=\{img_id}, img_ver=\{img_ver}",
      )
  }
}

///|
fn PageEmitter::emit_node(
  self : PageEmitter,
  node : @scene.DrawNode,
) -> Unit raise @base.CoreError {
  match node.op {
    FillRect(rect~, color~) => self.emit_fill_rect(rect, color)
    StrokeRect(rect~, stroke_w~, color~, ..) =>
      self.emit_stroke_rect(rect, stroke_w, color)
    GradientRect(rect~, x0~, y0~, x1~, y1~, stops~, ..) =>
      self.emit_gradient_rect(
        rect,
        stops,
        "\{fmt_num(x0)} \{fmt_num(y0)} \{fmt_num(x1)} \{fmt_num(y1)}",
        false,
      )
    RadialGradientRect(rect~, cx0~, cy0~, r0~, cx1~, cy1~, r1~, stops~) =>
      self.emit_gradient_rect(
        rect,
        stops,
        "\{fmt_num(cx0)} \{fmt_num(cy0)} \{fmt_num(r0)} \{fmt_num(cx1)} \{fmt_num(cy1)} \{fmt_num(r1)}",
        true,
      )
    PatternRect(rect~, img_id~, img_ver~, tile_w~, tile_h~, ..) => {
      if tile_w <= 0.0 || tile_h <= 0.0 || rect.w <= 0.0 || rect.h <= 0.0 {
        return
      }
      self.sb.write_string(
        "q\n\{fmt_num(rect.x)} \{fmt_num(rect.y)} \{fmt_num(rect.w)} \{fmt_num(rect.h)} re W n\n",
      )
      let mut py = rect.y
      let mut count = 0
      while py < rect.y + rect.h && count < 4096 {
        let mut px = rect.x
        while px < rect.x + rect.w && count < 4096 {
          self.emit_image(
            { x: px, y: py, w: tile_w, h: tile_h, },
            img_id,
            img_ver,
          )
          px += tile_w
          count += 1
        }
        py += tile_h
      }
      self.sb.write_string("Q\n")
    }
    Glyphs(face_id~, font_size~, color~, glyphs~, ..) =>
      self.emit_glyphs(face_id, font_size, color, glyphs)
    Image(rect~, img_id~, img_ver~, ..) =>
      self.emit_image(rect, img_id, img_ver)
    Path(is_stroke~, even_odd~, stroke_w~, color~, segs~) => {
      if segs.is_empty() {
        return
      }
      let gs = if is_stroke {
        self.emit_stroke_color_scope(color)
      } else {
        self.emit_fill_color_scope(color)
      }
      if is_stroke {
        self.sb.write_string("\{fmt_num(stroke_w.max(0.0))} w\n")
      }
      write_path_segs(self.sb, segs)
      self.sb.write_string(
        if is_stroke {
          "S\n"
        } else if even_odd {
          "f*\n"
        } else {
          "f\n"
        },
      )
      if gs {
        self.sb.write_string("Q\n")
      }
      self.vector_path_ops += 1
    }
    OutlinedPath(stroke_w~, fill_color~, stroke_color~, even_odd~, segs~) => {
      if segs.is_empty() {
        return
      }
      let same_alpha = fill_color.a == stroke_color.a
      if same_alpha {
        let fa = fill_color.a.to_int().to_double() / 255.0
        let needs_gs = fa < 0.9999
        if needs_gs {
          self.sb.write_string("q\n")
          let gs = self.use_ext_gstate(
            self.fill_alpha * fa,
            self.stroke_alpha * fa,
            @scene.Normal,
          )
          self.sb.write_string("/\{gs} gs\n")
        }
        self.sb.write_string(
          "\{fmt_rgb(fill_color)} rg\n\{fmt_rgb(stroke_color)} RG\n\{fmt_num(stroke_w.max(0.0))} w\n",
        )
        write_path_segs(self.sb, segs)
        self.sb.write_string(if even_odd { "B*\n" } else { "B\n" })
        if needs_gs {
          self.sb.write_string("Q\n")
        }
      } else {
        let gs_f = self.emit_fill_color_scope(fill_color)
        write_path_segs(self.sb, segs)
        self.sb.write_string(if even_odd { "f*\n" } else { "f\n" })
        if gs_f {
          self.sb.write_string("Q\n")
        }
        let gs_s = self.emit_stroke_color_scope(stroke_color)
        self.sb.write_string("\{fmt_num(stroke_w.max(0.0))} w\n")
        write_path_segs(self.sb, segs)
        self.sb.write_string("S\n")
        if gs_s {
          self.sb.write_string("Q\n")
        }
      }
      self.vector_path_ops += 1
    }
    DashedPath(stroke_w~, color~, dash_offset~, dashes~, segs~) => {
      if segs.is_empty() {
        return
      }
      self.sb.write_string("q\n")
      let a = color.a.to_int().to_double() / 255.0
      if a < 0.9999 {
        let gs = self.use_ext_gstate(
          self.fill_alpha,
          self.stroke_alpha * a,
          @scene.Normal,
        )
        self.sb.write_string("/\{gs} gs\n")
      }
      write_dash_array(self.sb, dashes, dash_offset)
      self.sb.write_string(
        "\{fmt_rgb(color)} RG\n\{fmt_num(stroke_w.max(0.0))} w\n",
      )
      write_path_segs(self.sb, segs)
      self.sb.write_string("S\nQ\n")
      self.vector_path_ops += 1
    }
    RectangleDashedPath(rect~, stroke_w~, color~, dash_offset~, dashes~) => {
      self.sb.write_string("q\n")
      let a = color.a.to_int().to_double() / 255.0
      if a < 0.9999 {
        let gs = self.use_ext_gstate(
          self.fill_alpha,
          self.stroke_alpha * a,
          @scene.Normal,
        )
        self.sb.write_string("/\{gs} gs\n")
      }
      write_dash_array(self.sb, dashes, dash_offset)
      self.sb.write_string(
        "\{fmt_rgb(color)} RG\n\{fmt_num(stroke_w.max(0.0))} w\n\{fmt_num(rect.x)} \{fmt_num(rect.y)} \{fmt_num(rect.w)} \{fmt_num(rect.h)} re S\nQ\n",
      )
      self.vector_path_ops += 1
      self.vector_rect_ops += 1
    }
    Transform(matrix~) => {
      self.push_gs()
      self.sb.write_string(
        "\{fmt_mat(matrix.a)} \{fmt_mat(matrix.b)} \{fmt_mat(matrix.c)} \{fmt_mat(matrix.d)} \{fmt_mat(matrix.e)} \{fmt_mat(matrix.f)} cm\n",
      )
    }
    ClipRect(rect~) => {
      self.push_gs()
      self.sb.write_string(
        "\{fmt_num(rect.x)} \{fmt_num(rect.y)} \{fmt_num(rect.w)} \{fmt_num(rect.h)} re W n\n",
      )
    }
    ClipPath(even_odd~, segs~) => {
      self.push_gs()
      if !segs.is_empty() {
        write_path_segs(self.sb, segs)
        self.sb.write_string(if even_odd { "W* n\n" } else { "W n\n" })
      }
    }
    Style(fill_alpha~, stroke_alpha~, blend_mode~) => {
      self.push_gs()
      self.fill_alpha = (self.fill_alpha * fill_alpha).max(0.0).min(1.0)
      self.stroke_alpha = (self.stroke_alpha * stroke_alpha).max(0.0).min(1.0)
      let gs = self.use_ext_gstate(
        self.fill_alpha,
        self.stroke_alpha,
        blend_mode,
      )
      self.sb.write_string("/\{gs} gs\n")
    }
    Layer(opacity~, blend_mode~, clip_bounds~) => {
      self.push_gs()
      let eff = opacity.max(0.0).min(1.0)
      self.fill_alpha = (self.fill_alpha * eff).max(0.0).min(1.0)
      self.stroke_alpha = (self.stroke_alpha * eff).max(0.0).min(1.0)
      let gs = self.use_ext_gstate(
        self.fill_alpha,
        self.stroke_alpha,
        blend_mode,
      )
      self.sb.write_string("/\{gs} gs\n")
      if clip_bounds.w > 0.0 && clip_bounds.h > 0.0 {
        self.sb.write_string(
          "\{fmt_num(clip_bounds.x)} \{fmt_num(clip_bounds.y)} \{fmt_num(clip_bounds.w)} \{fmt_num(clip_bounds.h)} re W n\n",
        )
      }
    }
    Mask(mask_kind~, mask_bounds~, prims~) =>
      self.emit_mask_scope(mask_kind, mask_bounds, prims)
    Restore => self.pop_gs()
    Tile(rect~, rx~, ry~, color~, ..) =>
      if rx > 0U || ry > 0U {
        let gs = self.emit_fill_color_scope(color)
        write_rounded_rect_segs(self.sb, rect, rx.to_double(), ry.to_double())
        self.sb.write_string("f\n")
        if gs {
          self.sb.write_string("Q\n")
        }
        self.vector_path_ops += 1
      } else {
        self.emit_fill_rect(rect, color)
      }
    ChartTile(bars~, ..) =>
      for bar in bars {
        self.emit_fill_rect(
          { x: bar.x, y: bar.y, w: bar.w, h: bar.h, },
          bar.color,
        )
      }
    TextRule(x0~, y0~, x1~, y1~, thickness~, color~, ..) => {
      let gs = self.emit_stroke_color_scope(color)
      self.sb.write_string(
        "\{fmt_num(thickness.max(0.0))} w\n\{fmt_num(x0)} \{fmt_num(y0)} m\n\{fmt_num(x1)} \{fmt_num(y1)} l\nS\n",
      )
      if gs {
        self.sb.write_string("Q\n")
      }
      self.vector_path_ops += 1
    }
    ImageRow(x~, y~, item_w~, item_h~, gap~, images~) => {
      let mut cx = x
      for pair in images {
        self.emit_image({ x: cx, y, w: item_w, h: item_h, }, pair.0, pair.1)
        cx += item_w + gap
      }
    }
    ImageFrame(x~, y~, w~, h~, border_w~, border_color~, img_id~, img_ver~, ..) => {
      let rect : @scene.Rect = { x, y, w, h, }
      self.emit_image(rect, img_id, img_ver)
      if border_w > 0.0 {
        self.emit_stroke_rect(rect, border_w, border_color)
      }
    }
    BitmapGlyph(rect~, img_id~, img_ver~, ..) =>
      self.emit_image(rect, img_id, img_ver)
    PixelCenters(..) | IntegerScreenGlyphs(..) => ()
  }
}

///|
fn PageEmitter::build_resources_dict(self : PageEmitter) -> String {
  let sb = StringBuilder()
  sb.write_string("<<")
  if !self.used_fonts.is_empty() {
    sb.write_string(" /Font <<")
    for name, id in self.used_fonts {
      sb.write_string(" /\{name} \{id} 0 R")
    }
    sb.write_string(" >>")
  }
  if !self.used_gstates.is_empty() {
    sb.write_string(" /ExtGState <<")
    for name, id in self.used_gstates {
      sb.write_string(" /\{name} \{id} 0 R")
    }
    sb.write_string(" >>")
  }
  if !self.used_images.is_empty() {
    sb.write_string(" /XObject <<")
    for name, id in self.used_images {
      sb.write_string(" /\{name} \{id} 0 R")
    }
    sb.write_string(" >>")
  }
  if !self.used_shadings.is_empty() {
    sb.write_string(" /Shading <<")
    for name, id in self.used_shadings {
      sb.write_string(" /\{name} \{id} 0 R")
    }
    sb.write_string(" >>")
  }
  sb.write_string(" >>")
  sb.to_string()
}
