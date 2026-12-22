///|
let p26_p28_handlers : Map[
  String,
  (Context, @model.Session, Json) -> Json raise @failure.Failure,
] = {
  "inspectPptxFull": (_context, session, input) => {
    let command : @proto.InspectPptxFullRequest = @common.request(input)
    session.inspect_full(
      quick_only=command.quickOnly.unwrap_or(false),
      max_metadata_inflate_bytes?=command.maxMetadataInflateBytes.map(v => {
        v.value
      }),
      max_read_bytes?=command.maxReadBytes.map(v => v.value),
    )
  },
  "renderPptxTarget": (context, session, input) => {
    let command : @proto.RenderPptxTargetRequest = @common.request(input)
    let slide = match command.slide {
      Some(slide) => slide.value
      None =>
        match session.first_visible_slide_index() {
          Some(slide) => slide
          None =>
            @failure.reject(
              "no-visible-target", "No visible slide available to render",
            )
        }
    }
    let rect = command.rect.map(r => {
      (r.x.value, r.y.value, r.width.value, r.height.value)
    })
    let allow_hidden = command.allowHidden.unwrap_or(false)
    let transparent = command.transparent.unwrap_or(false)
    let strict_fonts = command.strictFonts.unwrap_or(false)
    let profile = command.profile.map(p => p.value)
    let (meta, scene_bytes) = session.render_target(
      slide,
      rect?,
      allow_hidden~,
      transparent~,
      strict_fonts~,
      probe=context.probe,
      profile?,
      images=context.images,
    )
    let slot = context.output.add(scene_bytes)
    { "sceneSlot": Json(slot), "meta": meta }
  },
  "decodePptxImageRgba": (context, session, input) => {
    let command : @proto.DecodePptxImageRequest = @common.request(input)
    guard !command.key.is_empty() && command.key.length() <= 1024 else {
      @failure.reject("invalid-image", "Invalid presentation image key")
    }
    let max_bytes = command.maxBytes.map(v => v.value)
    if max_bytes is Some(limit) && limit < 0 {
      @failure.reject("invalid-operation", "maxBytes must be non-negative")
    }
    let image = match context.images.get_by_identity(command.key) {
      Some(resource) => {
        if max_bytes is Some(limit) &&
          !resource.identity.has_prefix("unavailable:") &&
          resource.width > 0 &&
          resource.height > 0 &&
          resource.width.to_int64() * resource.height.to_int64() * 4L >
          limit.to_int64() {
          @failure.reject(
            "limit-exceeded",
            "Decoded image exceeds maxBytes budget",
            part=command.key,
          )
        }
        if !resource.rgba.is_empty() {
          resource
        } else {
          let key = context.images
            .source_key(command.key)
            .unwrap_or(command.key)
          let (_, prepared) = session.prepare_image(
            key,
            context.images,
            max_bytes?,
          )
          match prepared {
            Some(res) => res
            None =>
              if context.images.has_pixels(key) {
                context.images.get(key)
              } else {
                @failure.reject(
                  "unsupported-image",
                  "Image cannot be decoded to RGBA",
                  part=key,
                )
              }
          }
        }
      }
      None => {
        let key = context.images.source_key(command.key).unwrap_or(command.key)
        let (_, prepared) = session.prepare_image(
          key,
          context.images,
          max_bytes?,
        )
        match prepared {
          Some(resource) => resource
          None =>
            if context.images.has_pixels(key) {
              context.images.get(key)
            } else {
              @failure.reject(
                "unsupported-image",
                "Image cannot be decoded to RGBA",
                part=key,
              )
            }
        }
      }
    }
    if max_bytes is Some(limit) &&
      image.rgba.length().to_int64() > limit.to_int64() {
      @failure.reject(
        "limit-exceeded",
        "Decoded image exceeds maxBytes budget",
        part=command.key,
      )
    }
    guard !image.rgba.is_empty() &&
      image.width > 0 &&
      image.height > 0 &&
      image.width.to_int64() * image.height.to_int64() * 4L ==
      image.rgba.length().to_int64() else {
      @failure.reject(
        "unsupported-image",
        "Image has no decoded RGBA pixels",
        part=command.key,
      )
    }
    let slot = context.output.add(image.rgba)
    let result : @proto.DecodePptxImageResult = {
      width: image.width,
      height: image.height,
      bytes: { slot, },
    }
    ToJson::to_json(result)
  },
  "extractPptxBlocks": (context, session, input) => {
    let command : @proto.ExtractPptxBlocksRequest = @common.request(input)
    let result = session.extract_blocks(
      start_slide?=command.startSlide.map(v => v.value),
      limit?=command.limit.map(v => v.value),
      max_bytes?=command.maxBytes.map(v => v.value),
      include_hidden?=command.includeHidden,
      include_notes?=command.includeNotes,
      include_master?=command.includeMaster,
    )
    match command.measureRange {
      Some(mr) => {
        let rects = session.measure_text_range(
          mr.slideIndex.value,
          mr.objectPath,
          mr.startUtf16.value,
          mr.endUtf16.value,
          probe=context.probe,
          profile?=command.profile.map(p => p.value),
        )
        match result {
          Object(fields) => {
            let next = fields.copy()
            next["measuredRects"] = Json::array(rects)
            Json::object(next)
          }
          _ => result
        }
      }
      None => result
    }
  },
  "searchPptxStructured": (_context, session, input) => {
    let command : @proto.SearchPptxStructuredRequest = @common.request(input)
    session.search_structured(
      command.query,
      match_case?=command.matchCase,
      limit?=command.limit.map(v => v.value),
      include_hidden?=command.includeHidden,
      include_notes?=command.includeNotes,
    )
  },
}
