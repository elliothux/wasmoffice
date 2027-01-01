///|
/// PDF content stream operator dispatch and color-space application.
fn pop_num(ops : Array[ContentToken], idx : Int32) -> Double? {
  if idx < 0 || idx >= ops.length() {
    None
  } else {
    tok_as_number(ops[idx])
  }
}

///|
fn pop_mat(ops : Array[ContentToken], n : Int32) -> @scene.Mat2D? {
  if n < 6 {
    return None
  }
  match
    (
      pop_num(ops, n - 6),
      pop_num(ops, n - 5),
      pop_num(ops, n - 4),
      pop_num(ops, n - 3),
      pop_num(ops, n - 2),
      pop_num(ops, n - 1),
    ) {
    (Some(a), Some(b), Some(c), Some(d), Some(e), Some(f)) =>
      Some({ a, b, c, d, e, f, })
    _ => None
  }
}

///|
fn InterpContext::dispatch_op(
  self : InterpContext,
  op : String,
  ops : Array[ContentToken],
  resources : @pdf_model.PdfValue,
  font_cache : Map[String, ResolvedPdfFont],
  form_depth : Int32,
) -> Result[Unit, String] {
  let n = ops.length()
  match op {
    "q" => {
      if self.gs_stack.length() >= MAX_GRAPHICS_STATE_DEPTH {
        self.diagnostics.push(
          MalformedContentStream(detail="graphics state stack overflow"),
        )
        return Ok(())
      }
      self.gs_stack.push(self.gs.clone())
    }
    "Q" =>
      if self.gs_stack.length() > self.min_gs_depth {
        if self.unwind_to_save_level(self.gs_stack.length()) is Err(e) {
          return Err(e)
        }
        if self.gs_stack.pop() is Some(prev) {
          self.gs = prev
        }
      }
    "cm" =>
      if pop_mat(ops, n) is Some(m) {
        self.gs = { ..self.gs, ctm: self.gs.ctm.multiply(m), }
      }
    "gs" =>
      if n >= 1 && ops[n - 1] is Name(gs_name) {
        return self.apply_ext_gstate(resources, gs_name, form_depth)
      }
    "g" =>
      if n >= 1 && pop_num(ops, n - 1) is Some(g) {
        let v = unit_to_u8(g)
        self.gs = { ..self.gs, fill_cs: DeviceGray, fill_rgb: (v, v, v), }
      }
    "G" =>
      if n >= 1 && pop_num(ops, n - 1) is Some(g) {
        let v = unit_to_u8(g)
        self.gs = { ..self.gs, stroke_cs: DeviceGray, stroke_rgb: (v, v, v), }
      }
    "rg" =>
      if n >= 3 {
        match (pop_num(ops, n - 3), pop_num(ops, n - 2), pop_num(ops, n - 1)) {
          (Some(r), Some(g), Some(b)) =>
            self.gs = {
              ..self.gs,
              fill_cs: DeviceRGB,
              fill_rgb: (unit_to_u8(r), unit_to_u8(g), unit_to_u8(b)),
            }
          _ => ()
        }
      }
    "RG" =>
      if n >= 3 {
        match (pop_num(ops, n - 3), pop_num(ops, n - 2), pop_num(ops, n - 1)) {
          (Some(r), Some(g), Some(b)) =>
            self.gs = {
              ..self.gs,
              stroke_cs: DeviceRGB,
              stroke_rgb: (unit_to_u8(r), unit_to_u8(g), unit_to_u8(b)),
            }
          _ => ()
        }
      }
    "k" | "K" => {
      let is_stroke = op == "K"
      self.record_unsupported_cs(
        "/DeviceCMYK",
        if is_stroke {
          "stroke"
        } else {
          "fill"
        },
      )
      if n >= 4 {
        match
          (
            pop_num(ops, n - 4),
            pop_num(ops, n - 3),
            pop_num(ops, n - 2),
            pop_num(ops, n - 1),
          ) {
          (Some(c), Some(m), Some(y), Some(k)) => {
            let rgb = approximate_cmyk_to_rgb(c, m, y, k)
            let cs = PdfColorSpace::Unsupported("/DeviceCMYK")
            self.gs = if is_stroke {
              { ..self.gs, stroke_cs: cs, stroke_rgb: rgb, }
            } else {
              { ..self.gs, fill_cs: cs, fill_rgb: rgb, }
            }
          }
          _ => ()
        }
      }
    }
    "cs" | "CS" =>
      if n >= 1 && ops[n - 1] is Name(cs_name) {
        let is_stroke = op == "CS"
        let cs = resolve_color_space_spec(self.container, resources, cs_name)
        if cs is Unsupported(name) {
          self.record_unsupported_cs(
            name,
            if is_stroke {
              "stroke"
            } else {
              "fill"
            },
          )
        }
        self.gs = if is_stroke {
          { ..self.gs, stroke_cs: cs, }
        } else {
          { ..self.gs, fill_cs: cs, }
        }
      }
    "sc" | "scn" => self.apply_sc_color(ops, is_stroke=false)
    "SC" | "SCN" => self.apply_sc_color(ops, is_stroke=true)
    "w" =>
      if n >= 1 && pop_num(ops, n - 1) is Some(lw) {
        self.gs = { ..self.gs, line_width: lw.max(0.0), }
      }
    "d" =>
      if n >= 2 && ops[n - 2] is Array(arr) && pop_num(ops, n - 1) is Some(ph) {
        let dashes : Array[Double] = []
        for item in arr {
          if tok_as_number(item) is Some(v) {
            dashes.push(v.max(0.0))
          }
        }
        self.gs = { ..self.gs, dash_array: dashes, dash_phase: ph, }
      }
    "m" =>
      if n >= 2 {
        if (pop_num(ops, n - 2), pop_num(ops, n - 1)) is (Some(x), Some(y)) {
          let (vx, vy) = mat_apply(self.gs.ctm, x, y)
          self.path_segs.push(@scene.Move(vx, vy))
          self.path_subpath_count += 1
          self.path_rect_only = None
          self.cur_x = x
          self.cur_y = y
          self.start_x = x
          self.start_y = y
        }
      }
    "l" =>
      if n >= 2 {
        if (pop_num(ops, n - 2), pop_num(ops, n - 1)) is (Some(x), Some(y)) {
          let (vx, vy) = mat_apply(self.gs.ctm, x, y)
          self.path_segs.push(@scene.Line(vx, vy))
          self.path_rect_only = None
          self.cur_x = x
          self.cur_y = y
        }
      }
    "c" =>
      if n >= 6 {
        match
          (
            pop_num(ops, n - 6),
            pop_num(ops, n - 5),
            pop_num(ops, n - 4),
            pop_num(ops, n - 3),
            pop_num(ops, n - 2),
            pop_num(ops, n - 1),
          ) {
          (Some(x1), Some(y1), Some(x2), Some(y2), Some(x3), Some(y3)) => {
            let (vx1, vy1) = mat_apply(self.gs.ctm, x1, y1)
            let (vx2, vy2) = mat_apply(self.gs.ctm, x2, y2)
            let (vx3, vy3) = mat_apply(self.gs.ctm, x3, y3)
            self.path_segs.push(@scene.Cubic(vx1, vy1, vx2, vy2, vx3, vy3))
            self.path_rect_only = None
            self.cur_x = x3
            self.cur_y = y3
          }
          _ => ()
        }
      }
    "v" =>
      if n >= 4 {
        match
          (
            pop_num(ops, n - 4),
            pop_num(ops, n - 3),
            pop_num(ops, n - 2),
            pop_num(ops, n - 1),
          ) {
          (Some(x2), Some(y2), Some(x3), Some(y3)) => {
            let (vx1, vy1) = mat_apply(self.gs.ctm, self.cur_x, self.cur_y)
            let (vx2, vy2) = mat_apply(self.gs.ctm, x2, y2)
            let (vx3, vy3) = mat_apply(self.gs.ctm, x3, y3)
            self.path_segs.push(@scene.Cubic(vx1, vy1, vx2, vy2, vx3, vy3))
            self.path_rect_only = None
            self.cur_x = x3
            self.cur_y = y3
          }
          _ => ()
        }
      }
    "y" =>
      if n >= 4 {
        match
          (
            pop_num(ops, n - 4),
            pop_num(ops, n - 3),
            pop_num(ops, n - 2),
            pop_num(ops, n - 1),
          ) {
          (Some(x1), Some(y1), Some(x3), Some(y3)) => {
            let (vx1, vy1) = mat_apply(self.gs.ctm, x1, y1)
            let (vx3, vy3) = mat_apply(self.gs.ctm, x3, y3)
            self.path_segs.push(@scene.Cubic(vx1, vy1, vx3, vy3, vx3, vy3))
            self.path_rect_only = None
            self.cur_x = x3
            self.cur_y = y3
          }
          _ => ()
        }
      }
    "h" =>
      if !self.path_segs.is_empty() {
        self.path_segs.push(@scene.Close)
        self.cur_x = self.start_x
        self.cur_y = self.start_y
      }
    "re" =>
      if n >= 4 {
        match
          (
            pop_num(ops, n - 4),
            pop_num(ops, n - 3),
            pop_num(ops, n - 2),
            pop_num(ops, n - 1),
          ) {
          (Some(x), Some(y), Some(w), Some(h)) => {
            let (vx0, vy0) = mat_apply(self.gs.ctm, x, y)
            let (vx1, vy1) = mat_apply(self.gs.ctm, x + w, y)
            let (vx2, vy2) = mat_apply(self.gs.ctm, x + w, y + h)
            let (vx3, vy3) = mat_apply(self.gs.ctm, x, y + h)
            let is_only = self.path_segs.is_empty() &&
              self.path_subpath_count == 0
            self.path_segs.push(@scene.Move(vx0, vy0))
            self.path_segs.push(@scene.Line(vx1, vy1))
            self.path_segs.push(@scene.Line(vx2, vy2))
            self.path_segs.push(@scene.Line(vx3, vy3))
            self.path_segs.push(@scene.Close)
            self.path_subpath_count += 1
            self.path_rect_only = if is_only {
              try_axis_aligned_rect(self.gs.ctm, x, y, w, h)
            } else {
              None
            }
            self.cur_x = x
            self.cur_y = y
            self.start_x = x
            self.start_y = y
          }
          _ => ()
        }
      }
    "W" => self.pending_clip_even_odd = Some(false)
    "W*" => self.pending_clip_even_odd = Some(true)
    "S" => return self.paint_path(false, false, true, false)
    "s" => return self.paint_path(true, false, true, false)
    "f" | "F" => return self.paint_path(false, true, false, false)
    "f*" => return self.paint_path(false, true, false, true)
    "B" => return self.paint_path(false, true, true, false)
    "B*" => return self.paint_path(false, true, true, true)
    "b" => return self.paint_path(true, true, true, false)
    "b*" => return self.paint_path(true, true, true, true)
    "n" => return self.paint_path(false, false, false, false)
    "Do" =>
      if n >= 1 && ops[n - 1] is Name(xname) {
        return self.exec_do(resources, xname, form_depth)
      }
    "BT" => {
      self.tm = @scene.Mat2D::identity()
      self.tlm = @scene.Mat2D::identity()
    }
    "ET" => ()
    "Tf" =>
      if n >= 2 && ops[n - 2] is Name(fname) && pop_num(ops, n - 1) is Some(sz) {
        self.gs = { ..self.gs, font_res_name: Some(fname), font_size: sz, }
      }
    "Tm" =>
      if pop_mat(ops, n) is Some(m) {
        self.tm = m
        self.tlm = m
      }
    "Td" =>
      if n >= 2 &&
        (pop_num(ops, n - 2), pop_num(ops, n - 1)) is (Some(tx), Some(ty)) {
        self.tlm = self.tlm.multiply(@scene.Mat2D::translate(tx, ty))
        self.tm = self.tlm
      }
    "TD" =>
      if n >= 2 &&
        (pop_num(ops, n - 2), pop_num(ops, n - 1)) is (Some(tx), Some(ty)) {
        self.gs = { ..self.gs, leading: -ty, }
        self.tlm = self.tlm.multiply(@scene.Mat2D::translate(tx, ty))
        self.tm = self.tlm
      }
    "T*" => {
      self.tlm = self.tlm.multiply(
        @scene.Mat2D::translate(0.0, -self.gs.leading),
      )
      self.tm = self.tlm
    }
    "TL" =>
      if n >= 1 && pop_num(ops, n - 1) is Some(v) {
        self.gs = { ..self.gs, leading: v, }
      }
    "Tc" =>
      if n >= 1 && pop_num(ops, n - 1) is Some(v) {
        self.gs = { ..self.gs, char_spacing: v, }
      }
    "Tw" =>
      if n >= 1 && pop_num(ops, n - 1) is Some(v) {
        self.gs = { ..self.gs, word_spacing: v, }
      }
    "Tz" =>
      if n >= 1 && pop_num(ops, n - 1) is Some(v) {
        self.gs = { ..self.gs, horiz_scale: v, }
      }
    "Tr" =>
      if n >= 1 && pop_num(ops, n - 1) is Some(v) {
        self.gs = { ..self.gs, render_mode: v.to_int(), }
      }
    "Ts" =>
      if n >= 1 && pop_num(ops, n - 1) is Some(v) {
        self.gs = { ..self.gs, rise: v, }
      }
    "Tj" =>
      if n >= 1 && ops[n - 1] is Str(raw) {
        return self.draw_text_bytes(raw, resources, font_cache)
      }
    "TJ" =>
      if n >= 1 && ops[n - 1] is Array(items) {
        for item in items {
          match item {
            Str(raw) =>
              if self.draw_text_bytes(raw, resources, font_cache) is Err(e) {
                return Err(e)
              }
            Int(adj) => {
              let shift = -adj.to_double() /
                1000.0 *
                self.gs.font_size.abs() *
                (self.gs.horiz_scale / 100.0)
              self.tm = self.tm.multiply(@scene.Mat2D::translate(shift, 0.0))
            }
            Real(adj) => {
              let shift = -adj /
                1000.0 *
                self.gs.font_size.abs() *
                (self.gs.horiz_scale / 100.0)
              self.tm = self.tm.multiply(@scene.Mat2D::translate(shift, 0.0))
            }
            _ => ()
          }
        }
      }
    "'" => {
      self.tlm = self.tlm.multiply(
        @scene.Mat2D::translate(0.0, -self.gs.leading),
      )
      self.tm = self.tlm
      if n >= 1 && ops[n - 1] is Str(raw) {
        return self.draw_text_bytes(raw, resources, font_cache)
      }
    }
    "\"" =>
      if n >= 3 && ops[n - 1] is Str(raw) {
        if pop_num(ops, n - 3) is Some(aw) {
          self.gs = { ..self.gs, word_spacing: aw, }
        }
        if pop_num(ops, n - 2) is Some(ac) {
          self.gs = { ..self.gs, char_spacing: ac, }
        }
        self.tlm = self.tlm.multiply(
          @scene.Mat2D::translate(0.0, -self.gs.leading),
        )
        self.tm = self.tlm
        return self.draw_text_bytes(raw, resources, font_cache)
      }
    "J"
    | "j"
    | "M"
    | "ri"
    | "i"
    | "BMC"
    | "BDC"
    | "EMC"
    | "MP"
    | "DP"
    | "BX"
    | "EX" => ()
    other => self.record_unsupported_op(other)
  }
  Ok(())
}

///|
fn InterpContext::apply_sc_color(
  self : InterpContext,
  ops : Array[ContentToken],
  is_stroke~ : Bool,
) -> Unit {
  let cs = if is_stroke { self.gs.stroke_cs } else { self.gs.fill_cs }
  let nums : Array[Double] = []
  for tok in ops {
    if tok_as_number(tok) is Some(v) {
      nums.push(v)
    }
  }
  let rgb = match cs {
    DeviceGray =>
      if !nums.is_empty() {
        let v = unit_to_u8(nums[0])
        (v, v, v)
      } else {
        return
      }
    DeviceRGB =>
      if nums.length() >= 3 {
        (unit_to_u8(nums[0]), unit_to_u8(nums[1]), unit_to_u8(nums[2]))
      } else {
        return
      }
    Unsupported(name) => {
      self.record_unsupported_cs(
        name,
        if is_stroke {
          "stroke"
        } else {
          "fill"
        },
      )
      if nums.length() >= 4 {
        approximate_cmyk_to_rgb(nums[0], nums[1], nums[2], nums[3])
      } else if nums.length() >= 3 {
        (unit_to_u8(nums[0]), unit_to_u8(nums[1]), unit_to_u8(nums[2]))
      } else if !nums.is_empty() {
        let v = unit_to_u8(nums[0])
        (v, v, v)
      } else {
        return
      }
    }
  }
  self.gs = if is_stroke {
    { ..self.gs, stroke_rgb: rgb, }
  } else {
    { ..self.gs, fill_rgb: rgb, }
  }
}
