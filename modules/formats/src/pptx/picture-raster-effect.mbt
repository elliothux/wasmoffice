///|
fn raster_duotone_key(
  key : String,
  theme : Theme,
  blip : Ref,
  report : (String) -> Unit,
) -> String {
  let colors = picture_duotone(theme, blip) catch {
    @failure.Failure(message~, ..) => {
      report(message)
      []
    }
  }
  if colors.is_empty() {
    key
  } else {
    let first = rgb_hex(colors[0].map(v => v / 255))
    let second = rgb_hex(colors[1].map(v => v / 255))
    "#duotone:" + first + second + ":" + key
  }
}

///|
fn raster_source_key(key : String) -> String {
  if key.has_prefix("#duotone:") {
    key[22:].to_owned()
  } else {
    key
  }
}

///|
fn raster_duotone(key : String, rgba : Bytes) -> Bytes raise @failure.Failure {
  guard key.has_prefix("#duotone:") else { return rgba }
  let dark = hex_color(key[9:15].to_owned()).map(v => (v * 255).round().to_int())
  let light = hex_color(key[15:21].to_owned()).map(v => {
    (v * 255).round().to_int()
  })
  let ramp = Array::makei(768, i => {
    let y = i / 3
    let c = i % 3
    (dark[c] * (255 - y) / 255 + light[c] * y / 255).to_byte()
  })
  Bytes::makei(rgba.length(), i => {
    let c = i & 3
    if c == 3 {
      rgba[i]
    } else {
      let p = i - c
      let y = (
          76 * rgba[p].to_int() +
          151 * rgba[p + 1].to_int() +
          29 * rgba[p + 2].to_int()
        ) /
        256
      ramp[y * 3 + c]
    }
  })
}
