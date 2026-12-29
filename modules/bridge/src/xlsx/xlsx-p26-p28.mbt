///|
let p26_p28_handlers : Map[
  String,
  (Context, @model.Session, Json) -> Json raise @failure.Failure,
] = {
  "inspectXlsxFull": (_context, session, input) => {
    let command : @proto.InspectXlsxFullRequest = @common.request(input)
    session.inspect_full(
      quick_only=command.quickOnly.unwrap_or(false),
      max_metadata_inflate_bytes?=command.maxMetadataInflateBytes.map(v => {
        v.value
      }),
      max_read_bytes?=command.maxReadBytes.map(v => v.value),
    )
  },
  "renderXlsxTarget": (context, session, input) => {
    let command : @proto.RenderXlsxTargetRequest = @common.request(input)
    let sheet_id = match command.sheetId {
      Some(id) => id
      None =>
        match session.first_visible_sheet_id() {
          Some(id) => id
          None =>
            @failure.reject(
              "no-visible-target", "Workbook has no visible worksheets",
            )
        }
    }
    let (meta, scene_bytes) = session.render_sheet_target(
      sheet_id,
      range?=command.range,
      page_1based?=command.page.map(p => p.value),
      allow_hidden?=command.allowHidden,
      transparent?=command.transparent,
      strict_fonts?=command.strictFonts,
      max_rows?=command.maxRows.map(v => v.value),
      max_cols?=command.maxCols.map(v => v.value),
      images=context.images,
    )
    let slot = context.output.add(scene_bytes)
    { "sceneSlot": slot, "meta": meta }
  },
  "decodeXlsxImageRgba": (context, session, input) => {
    let command : @proto.DecodeXlsxImageRequest = @common.request(input)
    let max_bytes = command.maxBytes.map(v => v.value)
    if max_bytes is Some(limit) && limit < 0 {
      @failure.reject("invalid-operation", "maxBytes must be non-negative")
    }
    if command.key.has_prefix("bmp:") {
      let (width, height, rgba) = @model.decode_bitmap_glyph_rgba(
        context.probe,
        command.key,
        max_bytes?,
      )
      return {
        "width": width,
        "height": height,
        "bytes": context.output.add(rgba),
      }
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
    let (width, height, rgba) = session.decode_picture_rgba(
      session.current_revision(),
      key,
      max_bytes?,
    )
    { "width": width, "height": height, "bytes": context.output.add(rgba) }
  },
  "extractXlsxRows": (_context, session, input) => {
    let command : @proto.ExtractXlsxRowsRequest = @common.request(input)
    session.extract_rows_batch(
      command.sheetId,
      range?=command.range,
      sparse?=command.sparse,
      batch_size?=command.batchSize.map(v => v.value),
      start_row?=command.startRow.map(v => v.value),
      start_col?=command.startCol.map(v => v.value),
      start_segment_index?=command.startSegmentIndex.map(v => v.value),
      max_bytes?=command.maxBytes.map(v => v.value),
      allow_hidden?=command.allowHidden,
    )
  },
  "extractXlsxBlocks": (_context, session, input) => {
    let command : @proto.ExtractXlsxBlocksRequest = @common.request(input)
    session.extract_blocks(
      start_sheet_index?=command.startSheetIndex.map(v => v.value),
      start_row?=command.startRow.map(v => v.value),
      start_col?=command.startCol.map(v => v.value),
      start_segment_index?=command.startSegmentIndex.map(v => v.value),
      limit?=command.limit.map(v => v.value),
      max_bytes?=command.maxBytes.map(v => v.value),
      allow_hidden?=command.allowHidden,
    )
  },
  "searchXlsxStructured": (_context, session, input) => {
    let command : @proto.SearchXlsxStructuredRequest = @common.request(input)
    session.search_structured(
      command.query,
      match_case?=command.matchCase,
      limit?=command.limit.map(v => v.value),
      allow_hidden?=command.allowHidden,
    )
  },
}
