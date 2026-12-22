///|
let p26_p28_handlers : Map[
  String,
  (Context, @model.Session, Json) -> Json raise @failure.Failure,
] = {
  "inspectXlsxFull": (_context, session, input) => {
    let _ : @common.EmptyRequest = @common.request(input)
    session.inspect_full()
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
    )
    let slot = context.output.add(scene_bytes)
    { "sceneSlot": slot, "meta": meta }
  },
  "decodeXlsxImageRgba": (context, session, input) => {
    let command : @proto.DecodeXlsxImageRequest = @common.request(input)
    if context.images.has_pixels(command.key) {
      let image = context.images.get(command.key)
      return {
        "width": image.width,
        "height": image.height,
        "bytes": context.output.add(image.rgba),
      }
    }
    if context.images.get_by_identity(command.key) is Some(image) &&
      !image.rgba.is_empty() {
      return {
        "width": image.width,
        "height": image.height,
        "bytes": context.output.add(image.rgba),
      }
    }
    let key = context.images.source_key(command.key).unwrap_or(command.key)
    let (_source, prepared) = session.prepare_picture_image(
      session.current_revision(),
      key,
      context.images,
    )
    guard prepared is Some(image) else {
      @failure.reject(
        "invalid-image",
        "Image could not be decoded to RGBA",
        part=key,
      )
    }
    {
      "width": image.width,
      "height": image.height,
      "bytes": context.output.add(image.rgba),
    }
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
