///|
/// Returns the same committed pages as PDF without changing the editing layout.
pub fn Session::print_drawing(
  self : Session,
  revision : Int32,
  all : Bool,
  hidden : Bool,
  probe : @layout.TextProbe,
  profile : Map[String, String],
  images : @layout.Images,
  paper? : PrintPaper,
  save_scene? : (Bytes) -> Int32,
) -> Json raise @failure.Failure {
  let document = self.print_layout(
    revision,
    all,
    hidden,
    probe,
    profile,
    paper?,
  )
  drawing_batch(
    document,
    self.revision,
    self.image_keys(all, hidden),
    probe,
    images,
    save_scene?,
  )
}

///|
/// Lists the resources used by one committed slide, master, or layout.
pub fn Session::preview_keys(
  self : Session,
  revision : Int32,
  part : String,
) -> Array[String] raise @failure.Failure {
  self.check_revision(revision)
  self.source_slide(part).image_keys(visible_only=true)
}

///|
/// Paints a committed slide, master, or layout without updating editing geometry.
pub fn Session::preview_drawing(
  self : Session,
  revision : Int32,
  part : String,
  probe : @layout.TextProbe,
  profile : Map[String, String],
  images : @layout.Images,
  save_scene? : (Bytes) -> Int32,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  let slide = self.source_slide(part)
  self.preview_slide_drawing(
    slide,
    revision,
    probe,
    profile,
    images,
    save_scene?,
  )
}

///|
/// Paints a temporary opacity override for the current selection.
pub fn Session::preview_opacity(
  self : Session,
  revision : Int32,
  part : String,
  action : String,
  opacity : Double,
  probe : @layout.TextProbe,
  profile : Map[String, String],
  images : @layout.Images,
  save_scene? : (Bytes) -> Int32,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  guard part == self.selection.slide else {
    @failure.reject(
      "invalid-slide", "Opacity preview requires the current slide",
    )
  }
  guard self.selection.mode == "object" && !self.selection.objects.is_empty() else {
    @failure.reject(
      "invalid-operation", "Opacity preview requires selected objects",
    )
  }
  guard opacity >= 0 && opacity <= 1 else {
    @failure.reject("invalid-operation", "Opacity must be between zero and one")
  }
  guard ["fillOpacity", "strokeOpacity", "imageOpacity"].contains(action) else {
    @failure.reject("invalid-operation", "Unknown opacity preview action")
  }
  let slide = self.current()
  if action == "imageOpacity" {
    let reason = self.opacity_reason(self.selected_image(false))
    guard reason.is_empty() else {
      @failure.reject("protected-content", reason)
    }
  } else {
    for id in self.selection.objects {
      let reason = self.paint_opacity_reason(
        slide.object(id),
        action == "strokeOpacity",
      )
      guard reason.is_empty() else {
        @failure.reject("protected-content", reason)
      }
    }
  }
  let objects = slide.objects.map(object => {
    if !self.selection.objects.contains(object.id) {
      return object
    }
    match action {
      "strokeOpacity" => { ..object, stroke_alpha: opacity, }
      "imageOpacity" => { ..object, opacity, }
      _ =>
        {
          ..object,
          fill_alpha: opacity,
          opacity: if object.fill_source is Some((source, _)) &&
            source.node.name == "blipFill" {
            opacity
          } else {
            object.opacity
          },
        }
    }
  })
  self.preview_slide_drawing(
    { ..slide, objects, },
    revision,
    probe,
    profile,
    images,
    save_scene?,
  )
}

///|
/// Paints a temporary native adjustment for the selected shapes.
pub fn Session::preview_shape_adjustment(
  self : Session,
  revision : Int32,
  part : String,
  name : String,
  value : Double?,
  probe : @layout.TextProbe,
  profile : Map[String, String],
  images : @layout.Images,
  save_scene? : (Bytes) -> Int32,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  self.check_idle()
  guard part == self.selection.slide else {
    @failure.reject(
      "invalid-slide", "Shape adjustment preview requires the current slide",
    )
  }
  let original = self.current()
  guard original.read_only.is_empty() else {
    @failure.reject("protected-content", original.read_only)
  }
  let changes = self.adjust_shape(name, value)
  let slide = if changes.is_empty() {
    original
  } else {
    let (fitted, _) = self.prepare_fitted(
      original,
      changes,
      self.selection.objects,
      probe,
      profile,
    )
    let index = self.source_index(part)
    let (bounded, _) = self.normalize_groups(
      fitted,
      self.main,
      index,
      self.parts,
    )
    let (connected, _) = self.normalize_connectors(
      bounded,
      self.main,
      index,
      self.parts,
    )
    connected
  }
  self.preview_slide_drawing(
    slide,
    revision,
    probe,
    profile,
    images,
    save_scene?,
  )
}

///|
/// Paints a temporary crop for the selected picture.
pub fn Session::preview_crop(
  self : Session,
  revision : Int32,
  part : String,
  crop : Array[Double],
  probe : @layout.TextProbe,
  profile : Map[String, String],
  images : @layout.Images,
  resize_frame~ : Bool = false,
  save_scene? : (Bytes) -> Int32,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  guard part == self.selection.slide else {
    @failure.reject("invalid-slide", "Crop preview requires the current slide")
  }
  let crop = normalized_image_crop(crop)
  let selected = self.selected_image(true)
  let next = self.cropped_picture(selected, crop, resize_frame~)
  let slide = self.current()
  let objects = slide.objects.map(object => {
    if object.id == selected.id {
      next
    } else {
      object
    }
  })
  let preview = { ..slide, objects, }
  self.preview_slide_drawing(
    if resize_frame {
      preview.group_bounds([selected.id]).connector_bounds(slide)
    } else {
      preview
    },
    revision,
    probe,
    profile,
    images,
    save_scene?,
  )
}

///|
fn Session::preview_slide_drawing(
  self : Session,
  slide : Slide,
  revision : Int32,
  probe : @layout.TextProbe,
  profile : Map[String, String],
  images : @layout.Images,
  keys? : Array[String],
  save_scene? : (Bytes) -> Int32,
) -> Json raise @failure.Failure {
  let (page, _, _) = paint_slide(
    slide,
    self.width,
    self.height,
    probe,
    profile,
    self.tile_sizes(slide),
    missing_glyphs=true,
  )
  guard page.primitives.length() <= 1048576 else {
    @failure.reject("limit-exceeded", "Slide preview primitives exceed budget")
  }
  let document : @layout.PositionedDocument = {
    pages: [page],
    fonts: probe.font_info(),
    links: [],
  }
  drawing_batch(
    document,
    revision,
    keys.unwrap_or_else(() => slide.image_keys(visible_only=true)),
    probe,
    images,
    save_scene?,
    wide=false,
  )
}

///|
fn drawing_batch(
  document : @layout.PositionedDocument,
  revision : Int32,
  keys : Array[String],
  probe : @layout.TextProbe,
  images : @layout.Images,
  save_scene? : (Bytes) -> Int32,
  wide~ : Bool = true,
) -> Json raise @failure.Failure {
  let resources : Array[String] = []
  for key in keys {
    let identity = images.get(key).identity
    if !resources.contains(identity) {
      resources.push(identity)
    }
  }
  let regions = document.drawing(images, glyph_raster=FractionalGlyphs, probe~)
  @layout.append_bitmap_glyph_images(resources, regions)
  let result : Map[String, Json] = {
    "revision": revision,
    "outlines": probe.drawing_outlines(regions),
    "images": resources,
  }
  match save_scene {
    Some(save) =>
      result["sceneSlot"] = Json(save(@layout.flat_scene(regions, wide~)))
    None => result["regions"] = Json(regions)
  }
  Json::object(result)
}
