///|
fn ContentContext::tint_space(
  self : ContentContext,
  resources : @syntax.PdfObject,
  source : @syntax.PdfObject,
  names : @syntax.PdfObject,
  alternate : @syntax.PdfObject,
  function : @syntax.PdfObject,
  depth : Int32,
) -> InputColorSpace raise {
  let document = self.session.document
  let names = resolve(document, names)
  let colorants = match (source, names) {
    (PdfArray([kind, _, _, _]), PdfNameObject(name)) if is_name(
        resolve(document, kind),
        "Separation",
      ) => [name]
    (PdfArray([kind, _, _, _, ..]), PdfArray(entries)) if is_name(
        resolve(document, kind),
        "DeviceN",
      ) => {
      let names : Array[@pdfcore.PdfName] = []
      guard source is PdfArray(values) && values.length() <= 5 else {
        @failure.reject("invalid-pdf", "Invalid PDF DeviceN declaration")
      }
      guard entries.length() >= 1 && entries.length() <= 8 else {
        @failure.reject(
          "unsupported-pdf", "PDF DeviceN component count exceeds bounds",
        )
      }
      for entry in entries {
        guard resolve(document, entry) is PdfNameObject(name) &&
          !names.contains(name) else {
          @failure.reject("invalid-pdf", "Invalid PDF DeviceN colorant")
        }
        names.push(name)
      }
      names
    }
    _ => @failure.reject("invalid-pdf", "Invalid PDF tint color space")
  }
  let alternate = self.color_space(resources, alternate, depth=depth + 1)
  guard !(alternate is (IndexedColor(_) | PatternColor(_) | TintColor(_, _, _))) else {
    @failure.reject("invalid-pdf", "Invalid PDF tint alternate color space")
  }
  let function = pdf_input_function(
    document,
    function,
    colorants.length(),
    alternate.components(),
  )
  TintColor(colorants.length(), alternate, function)
}

///|
fn packed_pdf_color(
  space : InputColorSpace,
  values : Array[Double],
) -> Int32 raise {
  @string.parse_int(space.color(values), radix=16)
}

///|
fn tint_rgba(
  space : InputColorSpace,
  pixels : Int32,
  sample : (Int32, Int32) -> Byte,
  decode : Array[Double],
  alpha : Bytes?,
  matte : Array[Double]?,
) -> Bytes raise {
  let channels = space.components()
  @pdfcore.sdk_decoded(pixels * 4)
  let mut color = 0
  Bytes::makei(pixels * 4, i => {
    let pixel = i / 4
    let channel = i % 4
    let opacity = alpha.map(mask => mask[pixel]).unwrap_or(255)
    if channel == 3 {
      return opacity
    }
    if channel == 0 {
      let values = Array::makei(channels, c => {
        let raw = sample(pixel, c).to_int().to_double() / 255
        let value = decode[c * 2] + raw * (decode[c * 2 + 1] - decode[c * 2])
        if matte is Some(matte) && alpha is Some(_) {
          if opacity == 0 {
            0.0
          } else {
            matte[c] + (value - matte[c]) * 255 / opacity.to_int().to_double()
          }
        } else {
          value
        }
      })
      color = packed_pdf_color(space, values)
    }
    (color >> (16 - channel * 8)).to_byte()
  })
}
