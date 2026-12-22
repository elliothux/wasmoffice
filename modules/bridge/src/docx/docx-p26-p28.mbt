///|
let p26_p28_handlers : Map[
  String,
  (Context, @model.Session, Json) -> Json raise @failure.Failure,
] = {
  "inspectDocxFull": (_context, session, input) => {
    let command : @proto.InspectDocxFullRequest = @common.request(input)
    session.inspect_full(
      profile?=command.profile.map(p => p.value),
      quick_only=command.quickOnly.unwrap_or(false),
      max_metadata_inflate_bytes?=command.maxMetadataInflateBytes.map(v => {
        v.value
      }),
      max_read_bytes?=command.maxReadBytes.map(v => v.value),
    )
  },
  "renderDocxTarget": (context, session, input) => {
    let command : @proto.RenderDocxTargetRequest = @common.request(input)
    let (meta, scene_bytes) = session.render_target(
      command.page.value,
      profile?=command.profile.map(p => p.value),
      rect?=command.rect.map(r => {
        (r.x.value, r.y.value, r.width.value, r.height.value)
      }),
      transparent?=command.transparent,
      strict_fonts?=command.strictFonts,
      probe=context.probe,
      images=context.images,
    )
    let slot = context.output.add(scene_bytes)
    { "sceneSlot": slot, "meta": meta }
  },
  "decodeDocxImageRgba": (context, session, input) => {
    let command : @proto.DecodeDocxImageRequest = @common.request(input)
    let max_bytes = command.maxBytes.map(v => v.value)
    if max_bytes is Some(limit) && limit < 0 {
      @failure.reject("invalid-operation", "maxBytes must be non-negative")
    }
    if context.images.has_pixels(command.key) {
      let image = context.images.get(command.key)
      if max_bytes is Some(limit) &&
        image.rgba.length().to_int64() > limit.to_int64() {
        @failure.reject(
          "limit-exceeded",
          "Decoded image exceeds maxBytes budget",
          part=command.key,
        )
      }
      return {
        "width": image.width,
        "height": image.height,
        "bytes": context.output.add(image.rgba),
      }
    }
    if context.images.get_by_identity(command.key) is Some(image) {
      if max_bytes is Some(limit) &&
        !image.identity.has_prefix("unavailable:") &&
        image.width > 0 &&
        image.height > 0 &&
        image.width.to_int64() * image.height.to_int64() * 4L > limit.to_int64() {
        @failure.reject(
          "limit-exceeded",
          "Decoded image exceeds maxBytes budget",
          part=command.key,
        )
      }
      if !image.rgba.is_empty() {
        return {
          "width": image.width,
          "height": image.height,
          "bytes": context.output.add(image.rgba),
        }
      }
    }
    let key = context.images.source_key(command.key).unwrap_or(command.key)
    ignore(session.image_bytes(key))
    let decoded = @layout.Images::new()
    guard session.prepare_image(key, decoded, max_bytes?) else {
      @failure.reject(
        "invalid-image",
        "Image could not be decoded to RGBA",
        part=key,
      )
    }
    let image = decoded.get(key)
    {
      "width": image.width,
      "height": image.height,
      "bytes": context.output.add(image.rgba),
    }
  },
  "extractDocxBlocks": (_context, session, input) => {
    let command : @proto.ExtractDocxBlocksRequest = @common.request(input)
    session.extract_blocks(
      start_index?=command.startIndex.map(v => v.value),
      limit?=command.limit.map(v => v.value),
      max_bytes?=command.maxBytes.map(v => v.value),
      include_headers_footers?=command.includeHeadersFooters,
      include_footnotes?=command.includeFootnotes,
      include_comments?=command.includeComments,
      include_deleted?=command.includeDeleted,
    )
  },
  "searchDocxStructured": (_context, session, input) => {
    let command : @proto.SearchDocxStructuredRequest = @common.request(input)
    session.search_structured(
      command.query,
      match_case?=command.matchCase,
      limit?=command.limit.map(v => v.value),
      include_headers_footers?=command.includeHeadersFooters,
      include_footnotes?=command.includeFootnotes,
    )
  },
}
