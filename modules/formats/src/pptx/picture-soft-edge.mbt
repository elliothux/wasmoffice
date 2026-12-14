///|
fn Session::soft_picture_pixels(
  self : Session,
  key : String,
  frame : @layout.Border,
  clip : @layout.Border,
  mask_bounds : @layout.Border,
  width : Int32,
  height : Int32,
  mask : Bytes,
) -> Bytes raise @failure.Failure {
  let bytes = self.image_content(key)
  guard self.decode_native_image(key, bytes, () => @layout.ImageBytes / 4)
    is Some((source_width, source_height, source)) else {
    @failure.reject(
      "invalid-image",
      "Soft edge picture cannot be decoded",
      part=key,
    )
  }
  let source = apply_raster_effects(key, source)
  let output = @buffer.Buffer(capacity=mask.length())
  for row in 0..<height {
    let y = mask_bounds.y +
      (row.to_double() + 0.5) * mask_bounds.height / height.to_double()
    for column in 0..<width {
      let x = mask_bounds.x +
        (column.to_double() + 0.5) * mask_bounds.width / width.to_double()
      let alpha = mask[(row * width + column) * 4 + 3].to_int()
      let u = (x - frame.x) / frame.width
      let v = (y - frame.y) / frame.height
      if alpha == 0 ||
        x < clip.x ||
        x >= clip.x + clip.width ||
        y < clip.y ||
        y >= clip.y + clip.height ||
        u < 0 ||
        u >= 1 ||
        v < 0 ||
        v >= 1 {
        output.write_bytesview(b"\x00\x00\x00\x00")
        continue
      }
      let sx = (u * source_width.to_double()).to_int()
      let sy = (v * source_height.to_double()).to_int()
      let index = (sy * source_width + sx) * 4
      output.write_bytesview(source[index:index + 3])
      output.write_byte(
        ((source[index + 3].to_int() * alpha + 127) / 255).to_byte(),
      )
    }
  }
  output.to_bytes()
}
