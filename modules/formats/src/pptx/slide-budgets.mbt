///|
priv struct SlideStats {
  slide : Slide
  media : Map[String, Bytes]
  dimensions : (Double, Double)
  units : Int32
  fonts : Array[String]
  tiles : Map[String, (Int32, Int32)]
}

///|
fn Session::cached_font_keys(
  self : Session,
  slides : Array[Slide],
) -> Array[String] raise @failure.Failure {
  let fonts : Map[String, Unit] = Map([])
  for slide in slides {
    let keys = match self.slide_stats.get(slide.tree.part) {
      Some(stats) if physical_equal(stats.slide, slide) => stats.fonts
      _ => slide_font_keys([slide])
    }
    for key in keys {
      fonts[key] = ()
    }
    guard fonts.length() <= 256 else {
      @failure.reject("limit-exceeded", "Font keys exceed 256")
    }
  }
  fonts.keys().to_array()
}

///|
fn Session::check_slide_budgets(
  self : Session,
  main : Tree,
  slides : Array[Slide],
  media : Map[String, Bytes],
) -> Map[String, SlideStats] raise @failure.Failure {
  let (width, height) = presentation_size(main)
  let next : Map[String, SlideStats] = Map([])
  let fonts = self.cached_font_keys(slides)
  ignore(fonts)
  let mut count = 0
  let mut units = 0
  for slide in slides {
    let stats = match self.slide_stats.get(slide.tree.part) {
      Some(stats) if physical_equal(stats.slide, slide) &&
        physical_equal(stats.media, media) &&
        stats.dimensions == (width, height) => stats
      _ => {
        let tiles = self.tile_sizes(slide, media~, width~, height~)
        if slide.background is Picture(_, crop, _, None, insets) {
          check_image_crop_bounds(width, height, crop, insets~)
        }
        {
          slide,
          media,
          dimensions: (width, height),
          units: slide.objects.fold(init=0, (sum, object) => {
            sum + object.text().length()
          }),
          fonts: slide_font_keys([slide]),
          tiles,
        }
      }
    }
    next[slide.tree.part] = stats
    count += slide.objects.length()
    units += stats.units
  }
  guard count <= 16384 && units <= 1048576 else {
    @failure.reject(
      "limit-exceeded", "Presentation objects or text exceed budget",
    )
  }
  next
}

///|
fn Session::view_tile_sizes(
  self : Session,
  slide : Slide,
) -> Map[String, (Int32, Int32)] raise @failure.Failure {
  if self.slide_stats.get(slide.tree.part) is Some(stats) &&
    physical_equal(stats.slide, slide) &&
    physical_equal(stats.media, self.media) &&
    stats.dimensions == (self.width, self.height) {
    return stats.tiles
  }
  self.tile_sizes(slide)
}
