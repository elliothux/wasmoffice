///|
/// PDF 1.7 gradient shading functions and ISO 32000-1 §11.6.5.2 soft-mask
/// Form XObject builders for WOSC `GradientRect`, `RadialGradientRect`, and `Mask`.

///|
fn color_lum(c : @scene.Rgba8) -> Double {
  (
    0.2126 * c.r.to_int().to_double() +
    0.7152 * c.g.to_int().to_double() +
    0.0722 * c.b.to_int().to_double()
  ) /
  255.0
}

///|
fn build_stop_function(
  stops : ReadOnlyArray[@scene.GradientStop],
  is_gray : Bool,
) -> String {
  let sorted : Array[@scene.GradientStop] = Array(capacity=stops.length())
  for s in stops {
    sorted.push(s)
  }
  sorted.sort_by((a, b) => a.offset.compare(b.offset))
  let color_vec = (c : @scene.Rgba8) => {
    if is_gray {
      "[\{fmt_unit(color_lum(c))}]"
    } else {
      "[\{fmt_rgb(c)}]"
    }
  }
  if sorted.length() == 1 {
    let cv = color_vec(sorted[0].color)
    return "<< /FunctionType 2 /Domain [0 1] /C0 \{cv} /C1 \{cv} /N 1 >>"
  }
  if sorted.length() == 2 {
    return "<< /FunctionType 2 /Domain [0 1] /C0 \{color_vec(sorted[0].color)} /C1 \{color_vec(sorted[1].color)} /N 1 >>"
  }
  let funcs = StringBuilder()
  let bounds = StringBuilder()
  let encode = StringBuilder()
  for i in 0..<(sorted.length() - 1) {
    if i > 0 {
      funcs.write_char(' ')
      encode.write_char(' ')
    }
    let c0 = color_vec(sorted[i].color)
    let c1 = color_vec(sorted[i + 1].color)
    funcs.write_string(
      "<< /FunctionType 2 /Domain [0 1] /C0 \{c0} /C1 \{c1} /N 1 >>",
    )
    encode.write_string("0 1")
    if i < sorted.length() - 2 {
      if i > 0 {
        bounds.write_char(' ')
      }
      let b = sorted[i + 1].offset.max(0.0).min(1.0)
      bounds.write_string(fmt_unit(b))
    }
  }
  "<< /FunctionType 3 /Domain [0 1] /Functions [\{funcs.to_string()}] /Bounds [\{bounds.to_string()}] /Encode [\{encode.to_string()}] >>"
}

///|
fn PageEmitter::register_shading(
  self : PageEmitter,
  stops : ReadOnlyArray[@scene.GradientStop],
  coords : String,
  is_radial : Bool,
) -> String {
  let sh_type = if is_radial { 3 } else { 2 }
  let fn_dict = build_stop_function(stops, false)
  let dict = "<< /ShadingType \{sh_type} /ColorSpace /DeviceRGB /Coords [\{coords}] /Function \{fn_dict} /Extend [true true] >>"
  let id = self.doc.add_obj(ascii_bytes(dict))
  let name = "Sh\{self.doc.next_shading_idx}"
  self.doc.next_shading_idx += 1
  self.doc.shading_count += 1
  self.used_shadings[name] = id
  name
}

///|
fn PageEmitter::emit_gradient_rect(
  self : PageEmitter,
  rect : @scene.Rect,
  stops : ReadOnlyArray[@scene.GradientStop],
  coords : String,
  is_radial : Bool,
) -> Unit {
  if stops.is_empty() || rect.w <= 0.0 || rect.h <= 0.0 {
    return
  }
  if stops.length() == 1 {
    self.emit_fill_rect(rect, stops[0].color)
    return
  }
  let name = self.register_shading(stops, coords, is_radial)
  self.sb.write_string(
    "q\n\{fmt_num(rect.x)} \{fmt_num(rect.y)} \{fmt_num(rect.w)} \{fmt_num(rect.h)} re W n\n/\{name} sh\nQ\n",
  )
  self.vector_rect_ops += 1
}

///|
fn PageEmitter::emit_mask_scope(
  self : PageEmitter,
  mask_kind : @scene.MaskKind,
  mask_bounds : @scene.Rect,
  prims : ReadOnlyArray[@scene.MaskPrim],
) -> Unit {
  let msb = StringBuilder()
  let mask_gs : Map[String, Int32] = Map([])
  let mask_sh : Map[String, Int32] = Map([])
  let mut sh_seq = 1
  for prim in prims {
    match prim {
      Rect(x, y, w, h, color) => {
        let a = color.a.to_int().to_double() / 255.0
        let (gs_name, gs_id) = self.doc.get_or_create_ext_gstate(
          a,
          a,
          @scene.Normal,
        )
        mask_gs[gs_name] = gs_id
        let gray = match mask_kind {
          Alpha => 0.0
          Luminosity => color_lum(color)
        }
        msb.write_string(
          "q\n/\{gs_name} gs\n\{fmt_unit(gray)} g\n\{fmt_num(x)} \{fmt_num(y)} \{fmt_num(w)} \{fmt_num(h)} re f\nQ\n",
        )
      }
      Path(even_odd, color, segs) => {
        let a = color.a.to_int().to_double() / 255.0
        let (gs_name, gs_id) = self.doc.get_or_create_ext_gstate(
          a,
          a,
          @scene.Normal,
        )
        mask_gs[gs_name] = gs_id
        let gray = match mask_kind {
          Alpha => 0.0
          Luminosity => color_lum(color)
        }
        msb.write_string("q\n/\{gs_name} gs\n\{fmt_unit(gray)} g\n")
        write_path_segs(msb, segs)
        msb.write_string(if even_odd { "f*\nQ\n" } else { "f\nQ\n" })
      }
      Radial(cx0, cy0, r0, cx1, cy1, r1, stops) =>
        if !stops.is_empty() {
          let fn_dict = build_stop_function(stops, true)
          let sh_dict = "<< /ShadingType 3 /ColorSpace /DeviceGray /Coords [\{fmt_num(cx0)} \{fmt_num(cy0)} \{fmt_num(r0)} \{fmt_num(cx1)} \{fmt_num(cy1)} \{fmt_num(r1)}] /Function \{fn_dict} /Extend [true true] >>"
          let sh_id = self.doc.add_obj(ascii_bytes(sh_dict))
          let sh_name = "MSh\{sh_seq}"
          sh_seq += 1
          mask_sh[sh_name] = sh_id
          self.doc.shading_count += 1
          msb.write_string("q\n/\{sh_name} sh\nQ\n")
        }
    }
  }
  let res = StringBuilder()
  let mut has_res = false
  if !mask_gs.is_empty() {
    res.write_string("/ExtGState <<")
    for name, id in mask_gs {
      res.write_string(" /\{name} \{id} 0 R")
    }
    res.write_string(" >>")
    has_res = true
  }
  if !mask_sh.is_empty() {
    if has_res {
      res.write_char(' ')
    }
    res.write_string("/Shading <<")
    for name, id in mask_sh {
      res.write_string(" /\{name} \{id} 0 R")
    }
    res.write_string(" >>")
  }
  let (bx0, by0, bx1, by1) = if mask_bounds.w > 0.0 && mask_bounds.h > 0.0 {
    (
      mask_bounds.x,
      mask_bounds.y,
      mask_bounds.x + mask_bounds.w,
      mask_bounds.y + mask_bounds.h,
    )
  } else {
    (0.0, 0.0, 1.0, 1.0)
  }
  let form_dict = "/Type /XObject /Subtype /Form /FormType 1 /BBox [\{fmt_num(bx0)} \{fmt_num(by0)} \{fmt_num(bx1)} \{fmt_num(by1)}] /Matrix [1 0 0 1 0 0] /Group << /Type /Group /S /Transparency /CS /DeviceGray >> /Resources << \{res.to_string()} >>"
  let form_body = self.doc.build_stream_obj(
    form_dict,
    ascii_bytes(msb.to_string()),
  )
  let form_id = self.doc.add_obj(form_body)
  let (smask_name, smask_id) = self.doc.register_smask_ext_gstate(
    mask_kind, form_id,
  )
  self.used_gstates[smask_name] = smask_id
  self.push_gs()
  self.sb.write_string("/\{smask_name} gs\n")
}
