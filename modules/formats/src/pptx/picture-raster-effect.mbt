///|
#derive(Eq)
pub(all) enum PictureRecolor {
  Grayscale
  Luminance(Int32, Int32)
  Bilevel(Int32)
  Duotone(String, String)
}

///|
pub impl ToJson for PictureRecolor with fn to_json(self) {
  match self {
    Grayscale => { "kind": "grayscale" }
    Luminance(bright, contrast) =>
      { "kind": "luminance", "bright": bright, "contrast": contrast }
    Bilevel(threshold) => { "kind": "bilevel", "threshold": threshold }
    Duotone(dark, light) => { "kind": "duotone", "dark": dark, "light": light }
  }
}

///|
fn picture_recolor_name(name : String) -> Bool {
  name is ("grayscl" | "lum" | "biLevel" | "duotone")
}

///|
fn read_picture_recolor(
  theme : Theme,
  blip : Ref,
) -> Array[PictureRecolor] raise @failure.Failure {
  let color_nodes = custom_geometry_children(blip).filter(ref_node => {
    ref_node.node.uri == drawing_uri && picture_recolor_name(ref_node.node.name)
  })
  guard color_nodes.length() <= 8 else {
    @failure.reject("limit-exceeded", "Picture recolor exceeds eight effects")
  }
  color_nodes.map(ref_node => {
    let node = ref_node.node
    if node.name == "duotone" {
      let colors = picture_duotone(theme, blip)
      return Duotone(
        rgb_hex(colors[0].map(v => v / 255)),
        rgb_hex(colors[1].map(v => v / 255)),
      )
    }
    let keys = match node.name {
      "lum" => ["bright", "contrast"]
      "biLevel" => ["thresh"]
      _ => []
    }
    guard node.attributes.all(attr => {
        attr.uri.is_empty() && keys.contains(attr.name)
      }) &&
      node.text.trim().is_empty() &&
      custom_geometry_children(ref_node).is_empty() else {
      @failure.reject(
        "unsupported-style", "Unsupported picture recolor metadata",
      )
    }
    match node.name {
      "lum" =>
        Luminance(
          number(node.attribute("bright").unwrap_or("0"), -100000, 100000).to_int(),
          number(node.attribute("contrast").unwrap_or("0"), -100000, 100000).to_int(),
        )
      "biLevel" =>
        Bilevel(
          number(node.attribute("thresh").unwrap_or(""), 0, 100000).to_int(),
        )
      _ => Grayscale
    }
  })
}

///|
fn PictureRecolor::token(self : PictureRecolor) -> String {
  match self {
    Grayscale => "g"
    Luminance(bright, contrast) => "l,\{bright},\{contrast}"
    Bilevel(threshold) => "b,\{threshold}"
    Duotone(dark, light) => "d,\{dark},\{light}"
  }
}

///|
fn raster_effect_key(
  key : String,
  theme : Theme,
  blip : Ref,
  report : (String) -> Unit,
) -> String {
  let effects = read_picture_recolor(theme, blip) catch {
    @failure.Failure(message~, ..) => {
      report(message)
      []
    }
  }
  if effects.is_empty() {
    key
  } else {
    "#recolor:\{effects.map(effect => effect.token()).join(";")}:\{key}"
  }
}

///|
fn raster_effect_parts(key : String) -> (String, String) {
  if key.has_prefix("#recolor:") && key[9:].find(":") is Some(end) {
    (key[9:9 + end].to_owned(), key[10 + end:].to_owned())
  } else {
    ("", key)
  }
}

///|
fn raster_source_key(key : String) -> String {
  raster_effect_parts(key).1
}

///|
fn raster_effects(key : String) -> Array[PictureRecolor] {
  let (encoded, _) = raster_effect_parts(key)
  encoded
  .split(";")
  .filter_map(effect => {
    try {
      match effect.split(",").to_array() {
        ["g"] => Some(Grayscale)
        ["l", bright, contrast] =>
          Some(
            Luminance(@string.parse_int(bright), @string.parse_int(contrast)),
          )
        ["b", threshold] => Some(Bilevel(@string.parse_int(threshold)))
        ["d", dark, light] => Some(Duotone(dark.to_owned(), light.to_owned()))
        _ => None
      }
    } catch {
      _ => None
    }
  })
  .to_array()
}

///|
fn raster_luma(rgba : Bytes, i : Int32) -> Int32 {
  (
    76 * rgba[i].to_int() +
    151 * rgba[i + 1].to_int() +
    29 * rgba[i + 2].to_int()
  ) /
  256
}

///|
fn raster_channel_ramp(
  effect : PictureRecolor,
) -> FixedArray[Byte] raise @failure.Failure {
  match effect {
    Grayscale => FixedArray::makei(768, i => (i / 3).to_byte())
    Bilevel(threshold) =>
      FixedArray::makei(768, i => {
        if i / 3 * 100000 >= threshold * 255 {
          b'\xff'
        } else {
          b'\x00'
        }
      })
    Duotone(dark, light) => {
      let dark = hex_color(dark).map(v => (v * 255).round().to_int())
      let light = hex_color(light).map(v => (v * 255).round().to_int())
      FixedArray::makei(768, i => {
        let value = i / 3
        let c = i % 3
        (dark[c] * (255 - value) / 255 + light[c] * value / 255).to_byte()
      })
    }
    Luminance(bright, contrast) => {
      let offset = bright.to_double() / 100000
      let amount = contrast.to_double() / 100000
      FixedArray::makei(768, i => {
        let channel = (i / 3).to_double() / 255 + offset / 2
        let adjusted = if amount == 1 {
          if channel >= 0.5 {
            1.0
          } else {
            0.0
          }
        } else {
          let factor = if amount >= 0 {
            1.0 / (1 - amount)
          } else {
            1.0 + amount
          }
          0.5 + (channel - 0.5) * factor
        }
        ((adjusted + offset / 2).clamp(min=0, max=1) * 255)
        .round()
        .to_int()
        .to_byte()
      })
    }
  }
}

///|
fn apply_raster_effects(
  key : String,
  rgba : Bytes,
) -> Bytes raise @failure.Failure {
  let mut current = rgba
  for effect in raster_effects(key) {
    let ramp = raster_channel_ramp(effect)
    let luminance = effect is Luminance(_, _)
    current = Bytes::makei(current.length(), i => {
      let c = i & 3
      if c == 3 {
        current[i]
      } else {
        let value = if luminance {
          current[i].to_int()
        } else {
          raster_luma(current, i - c)
        }
        ramp[value * 3 + c]
      }
    })
  }
  current
}
