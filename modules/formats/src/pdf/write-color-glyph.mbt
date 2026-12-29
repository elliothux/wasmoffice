///|
fn decode_bitmap_glyph_for_pdf(
  image_key : String,
  images : @layout.Images,
  probe : @layout.TextProbe,
  output_limit : Int32,
) -> PdfEncodedImage raise @failure.Failure {
  if images.has_pixels(image_key) {
    return encode_image_for_pdf(
      images.get(image_key),
      output_limit,
      white_transparent_rgb=false,
    )
  }
  guard probe.bitmap_glyph_bytes(image_key) is Some(png_bytes) else {
    @failure.reject(
      "invalid-image", "Bitmap glyph pixel resource is unavailable",
    )
  }
  let (max_pixels, max_batch_bytes) = probe.bitmap_budget()
  guard png_bytes.length() > 0 &&
    png_bytes.length() <= max_batch_bytes &&
    png_bytes.length() <= @layout.BitmapMaxCompressedBytes else {
    @failure.reject(
      "bitmap-budget-exceeded", "Bitmap glyph compressed bytes exceed budget",
    )
  }
  guard @layout.raster_header(png_bytes) is Some(("png", w64, h64)) &&
    w64 > 0L &&
    h64 > 0L &&
    w64 <= @layout.BitmapMaxEdge.to_int64() &&
    h64 <= @layout.BitmapMaxEdge.to_int64() &&
    w64 * h64 <= max_pixels.to_int64() else {
    @failure.reject(
      "bitmap-budget-exceeded", "Bitmap glyph PNG dimensions exceed budget",
    )
  }
  let decoded = @jpeg.decode_png(png_bytes) catch {
    _ =>
      @failure.reject(
        "invalid-image", "Failed to decode bitmap glyph PNG bytes",
      )
  }
  let rgba = decoded.to_rgba8()
  let resource : @layout.ImageResource = {
    identity: image_key,
    width: rgba.width,
    height: rgba.height,
    rgba: rgba.data,
  }
  encode_image_for_pdf(resource, output_limit, white_transparent_rgb=false)
}

///|
fn emit_pdf_image_op(
  document : @pdflite.PdfDocument,
  installed_images : Map[(String, Bool), (String, @syntax.PdfObject)],
  image_objects : Array[(String, @syntax.PdfObject)],
  alpha_states : Map[String, (String, @syntax.PdfObject)],
  ops : Array[@content.PdfContentOp],
  image : @layout.PlacedImage,
  opacity : Double,
  frame_height : Double,
  image_smoothing : Bool,
  white : Bool,
  resolve_encoded : () -> PdfEncodedImage raise @failure.Failure,
) -> Unit raise @failure.Failure {
  guard !opacity.is_nan() && !opacity.is_inf() && opacity >= 0 && opacity <= 1 else {
    @failure.reject("invalid-drawing", "Invalid positioned image opacity")
  }
  let key = (image.key, white)
  let entry = if installed_images.get(key) is Some(entry) {
    entry
  } else {
    let encoded = resolve_encoded()
    let id = "I\{installed_images.length()}"
    let common : Array[(String, @syntax.PdfObject)] = [
      ("Type", tag("XObject")),
      ("Subtype", tag("Image")),
      ("Width", @syntax.PdfInteger(encoded.width)),
      ("Height", @syntax.PdfInteger(encoded.height)),
      ("BitsPerComponent", @syntax.PdfInteger(8)),
      ("Interpolate", @syntax.PdfBoolean(image_smoothing)),
      ("Filter", tag("FlateDecode")),
    ]
    let rgb_fields : Array[(String, @syntax.PdfObject)] = common +
      [("ColorSpace", tag("DeviceRGB"))]
    if encoded.alpha_flate is Some(alpha_bytes) {
      let mask = document.add_object(
        stream(alpha_bytes, common + [("ColorSpace", tag("DeviceGray"))]),
      )
      rgb_fields.push(("SMask", @syntax.PdfIndirect(mask)))
    }
    let object = document.add_object(stream(encoded.rgb_flate, rgb_fields))
    let entry = (id, @syntax.PdfIndirect(object))
    installed_images[key] = entry
    entry
  }
  if !image_objects.iter().any(item => item.0 == entry.0) {
    image_objects.push(entry)
  }
  ops.push(@content.Op_q)
  if opacity != 1 {
    ops.push(@content.Op_gs(name(positioned_alpha(alpha_states, opacity, 1))))
  }
  ops.push(
    @content.Op_cm({
      a: image.width,
      b: 0,
      c: 0,
      d: image.height,
      e: image.x,
      f: frame_height - image.y - image.height,
    }),
  )
  ops.push(@content.Op_Do(name(entry.0)))
  ops.push(@content.Op_Q)
}

///|
fn emit_pdf_colr_primitive(
  primitive : @layout.PositionedPrimitive,
  frame_height : Double,
  ops : Array[@content.PdfContentOp],
  alpha_states : Map[String, (String, @syntax.PdfObject)],
  document : @pdflite.PdfDocument,
  gradients : Map[String, (String, @syntax.PdfObject)],
  gradient_masks : Map[String, @syntax.PdfObject],
  shading_objects : Map[String, @syntax.PdfObject],
) -> Unit raise @failure.Failure {
  match primitive {
    Transform(matrix) => {
      ops.push(@content.Op_q)
      ops.push(
        @content.Op_cm({
          a: matrix.a,
          b: -matrix.b,
          c: -matrix.c,
          d: matrix.d,
          e: matrix.c * frame_height + matrix.e,
          f: frame_height * (1 - matrix.d) - matrix.f,
        }),
      )
    }
    ClipPath(path, even_odd) => {
      ops.push(@content.Op_q)
      ops.append(positioned_path(path, frame_height))
      ops.push(if even_odd { @content.Op_Wstar } else { @content.Op_W })
      ops.push(@content.Op_n)
    }
    Restore => ops.push(@content.Op_Q)
    Path(path, fill, stroke, width, pen) => {
      pen.validate()
      ops.push(@content.Op_q)
      if pen.fillAlpha != 1 || pen.strokeAlpha != 1 {
        ops.push(
          @content.Op_gs(
            name(positioned_alpha(alpha_states, pen.fillAlpha, pen.strokeAlpha)),
          ),
        )
      }
      if !fill.is_empty() {
        ops.push(
          @content.Op_rg(channel(fill, 0), channel(fill, 2), channel(fill, 4)),
        )
      }
      if !stroke.is_empty() {
        ops.push(
          @content.Op_RG(
            channel(stroke, 0),
            channel(stroke, 2),
            channel(stroke, 4),
          ),
        )
        ops.push(@content.Op_w(width))
      }
      ops.append(positioned_path(path, frame_height))
      if !fill.is_empty() {
        ops.push(if pen.evenOdd { @content.Op_fstar } else { @content.Op_f })
      } else {
        ops.push(@content.Op_n)
      }
      ops.push(@content.Op_Q)
    }
    GradientRectangle(rect, stops) | RadialGradientRectangle(rect, stops) => {
      @layout.validate_gradient(rect, stops)
      if rect.width == 0 || rect.height == 0 {
        return
      }
      let radial = primitive is RadialGradientRectangle(_, _)
      let side = rect.width.max(rect.height)
      let area : @layout.Border = if radial {
        {
          x: rect.x + (rect.width - side) / 2,
          y: rect.y + (rect.height - side) / 2,
          width: side,
          height: side,
        }
      } else {
        rect
      }
      let inner = if radial {
        @layout.RADIAL_GRADIENT_INNER_RADIUS / side
      } else {
        0.0
      }
      let key = radial.to_string() + inner.to_string() + Json(stops).stringify()
      let entry = gradients
        .get(key)
        .unwrap_or_else(() => {
          guard gradients.length() < 4096 else {
            @failure.reject("limit-exceeded", "PDF gradients exceed 4096")
          }
          let entry = (
            "G\{gradients.length()}",
            @syntax.PdfIndirect(
              document.add_object(gradient_shading(stops, inner~, radial~)),
            ),
          )
          gradients[key] = entry
          entry
        })
      shading_objects[entry.0] = entry.1
      ops.push(@content.Op_q)
      ops.push(
        @content.Op_cm({
          a: area.width,
          b: 0,
          c: 0,
          d: area.height,
          e: area.x,
          f: frame_height - area.y - area.height,
        }),
      )
      ops.push(
        @content.Op_re(
          (rect.x - area.x) / area.width,
          (area.height - rect.y + area.y - rect.height) / area.height,
          rect.width / area.width,
          rect.height / area.height,
        ),
      )
      ops.push(@content.Op_W)
      ops.push(@content.Op_n)
      if stops.any(stop => stop.opacity != 1) {
        let mask = gradient_masks
          .get(key)
          .unwrap_or_else(() => {
            let mask = gradient_mask(document, stops, inner~, radial~)
            gradient_masks[key] = mask
            mask
          })
        let state = "M" + entry.0
        alpha_states[state] = (state, mask)
        ops.push(@content.Op_gs(name(state)))
      }
      ops.push(@content.Op_sh(name(entry.0)))
      ops.push(@content.Op_Q)
    }
    _ => ()
  }
}
