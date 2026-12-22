///|
fn resized_rgba(
  image : @layout.ImageResource,
  width : Int32,
  height : Int32,
) -> Bytes raise {
  guard width >= 1 &&
    width <= image.width &&
    height >= 1 &&
    height <= image.height else {
    @failure.reject(
      "invalid-image", "PDF image downsampling requires bounded smaller dimensions",
    )
  }
  if width == image.width && height == image.height {
    return image.rgba
  }
  @pdfcore.sdk_decoded(width * height * 4)
  let output : Array[Byte] = Array::make(width * height * 4, 0)
  let dx = image.width.to_double() / width.to_double()
  let dy = image.height.to_double() / height.to_double()
  for y in 0..<height {
    let top = y.to_double() * dy
    let bottom = (y + 1).to_double() * dy
    for x in 0..<width {
      let left = x.to_double() * dx
      let right = (x + 1).to_double() * dx
      let sums = [0.0, 0.0, 0.0, 0.0]
      let mut area = 0.0
      for sy in top.floor().to_int()..<bottom.ceil().to_int().min(image.height) {
        let wy = bottom.min((sy + 1).to_double()) - top.max(sy.to_double())
        for sx in left.floor().to_int()..<right.ceil().to_int().min(image.width) {
          @pdfcore.sdk_check(1)
          let weight = wy *
            (right.min((sx + 1).to_double()) - left.max(sx.to_double()))
          let source = (sy * image.width + sx) * 4
          let alpha = image.rgba[source + 3].to_int().to_double() * weight
          for channel in 0..<3 {
            sums[channel] += image.rgba[source + channel].to_int().to_double() *
              alpha
          }
          sums[3] += alpha
          area += weight
        }
      }
      let target = (y * width + x) * 4
      for channel in 0..<3 {
        output[target + channel] = if sums[3] > 0 {
          (sums[channel] / sums[3]).round().to_int().max(0).min(255).to_byte()
        } else {
          0
        }
      }
      output[target + 3] = (sums[3] / area)
        .round()
        .to_int()
        .max(0)
        .min(255)
        .to_byte()
    }
  }
  Bytes::from_array(output)
}

///|
fn fitted_image_size(
  width : Int32,
  height : Int32,
  scale : Double,
) -> (Int32, Int32) {
  let scale = scale
    .min(@layout.ImageDimension.to_double() / width.to_double())
    .min(@layout.ImageDimension.to_double() / height.to_double())
  (
    (width.to_double() * scale).floor().to_int().max(1),
    (height.to_double() * scale).floor().to_int().max(1),
  )
}

///|
fn image_sample_index(
  pixel : Int32,
  source_width : Int32,
  source_height : Int32,
  width : Int32,
  height : Int32,
) -> Int64 {
  if (width, height) == (source_width, source_height) {
    return pixel.to_int64()
  }
  let (x, _, _) = image_sample(pixel % width, source_width, width)
  let (y, _, _) = image_sample(pixel / width, source_height, height)
  y.to_int64() * source_width.to_int64() + x.to_int64()
}

///|
fn sampled_mask(
  alpha : Bytes?,
  source_width : Int32,
  source_height : Int32,
  width : Int32,
  height : Int32,
) -> Bytes? {
  if (width, height) == (source_width, source_height) {
    return alpha
  }
  alpha.map(mask => {
    Bytes::makei(width * height, pixel => {
      mask[image_sample_index(pixel, source_width, source_height, width, height).to_int()]
    })
  })
}

///|
fn ContentContext::image_display_size(
  self : ContentContext,
  width : Int32,
  height : Int32,
  max_pixels~ : Double = (@layout.ImageBytes / 4).to_double(),
) -> (Int32, Int32) raise @failure.Failure {
  let area = width.to_double() * height.to_double()
  if self.extraction is Some(_) {
    guard width <= @layout.ImageDimension &&
      height <= @layout.ImageDimension &&
      area <= (@layout.ImageBytes / 4).to_double() else {
      @failure.reject(
        "unsupported-pdf", "Exact PDF image extraction requires original pixel storage",
      )
    }
    return (width, height)
  }
  let scale = (max_pixels / area).sqrt().min(1.0)
  fitted_image_size(width, height, scale)
}

///|
fn ContentContext::fit_image_budget(
  self : ContentContext,
  failed : Set[String],
) -> Int32 raise {
  let limit = (@layout.ImageBytes / 4).to_double()
  let mut pixels = 0L
  let mut demand = 0.0
  let mut oversized = false
  for key in self.imageKeys {
    let deferred = if self.jpeg.get(key) is Some(image) {
      Some((image.width, image.height))
    } else if self.flateImages.get(key) is Some(image) {
      Some((image.width, image.height))
    } else {
      self.deferredImages.get(key).map(image => (image.width, image.height))
    }
    if deferred is Some((width, height)) {
      let area = width.to_double() * height.to_double()
      demand += area.min(limit)
      oversized = oversized ||
        area > limit ||
        width > @layout.ImageDimension ||
        height > @layout.ImageDimension
    } else {
      pixels += (self.images.get(key).rgba.length() / 4).to_int64()
    }
  }
  let remaining = limit - pixels.to_double()
  // Leave room for a second page when deferred images need smaller previews.
  let available = if oversized || demand > remaining {
    remaining.min(limit / 2)
  } else {
    remaining
  }
  let share = if demand > available { available / demand } else { 1.0 }
  for key in self.imageKeys {
    if self.jpeg.get(key) is Some(image) {
      let area = image.width.to_double() * image.height.to_double()
      let cap = if image.flateMask is Some(_) {
        (@layout.ImageBytes / 12).to_double()
      } else {
        limit
      }
      let budget = (area.min(cap) * share).max(4096)
      let (width, height) = self.image_display_size(
        image.width,
        image.height,
        max_pixels=budget,
      )
      if (width, height) != (image.width, image.height) {
        self.jpeg[key] = {
          ..image,
          preview: Some((width, height)),
          alpha: sampled_mask(
            image.alpha,
            image.width,
            image.height,
            width,
            height,
          ),
        }
      }
      pixels += width.to_int64() * height.to_int64()
    } else if self.flateImages.get(key) is Some(image) {
      let area = image.width.to_double() * image.height.to_double()
      let budget = (area.min(limit) * share).max(4096)
      let (width, height) = self.image_display_size(
        image.width,
        image.height,
        max_pixels=budget,
      )
      if self.defer_flate_decode ||
        (width, height) != (image.width, image.height) {
        self.flateImages[key] = { ..image, preview: Some((width, height)), }
        pixels += width.to_int64() * height.to_int64()
        continue
      }
      self.flateImages.remove(key)
      let rgba_bytes = width.to_int64() * height.to_int64() * 4L
      self.check_image_bytes(checked_image_sum(image.raw_bytes(), rgba_bytes))
      self.reserve_image_bytes(rgba_bytes)
      try image.raster(width, height) catch {
        @failure.Failure(code="invalid-pdf", message~, ..) => {
          failed.insert(key)
          self.displayComplete = false
          self.diagnostics.push(message)
        }
        error => raise error
      } noraise {
        rgba => {
          self.images.add(key, width, height, rgba)
          pixels += width.to_int64() * height.to_int64()
        }
      }
    } else if self.deferredImages.get(key) is Some(image) {
      let area = image.width.to_double() * image.height.to_double()
      let budget = (area.min(limit) * share).max(4096)
      let (width, height) = self.image_display_size(
        image.width,
        image.height,
        max_pixels=budget,
      )
      self.deferredImages[key] = { ..image, preview: Some((width, height)), }
      pixels += width.to_int64() * height.to_int64()
    }
  }
  guard pixels <= limit.to_int64() else {
    @failure.reject("limit-exceeded", "PDF page decoded images exceed budget")
  }
  (pixels * 4L).to_int()
}
