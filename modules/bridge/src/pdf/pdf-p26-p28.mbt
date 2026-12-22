///|
let p26_p28_handlers : Map[
  String,
  (Context, @model.PdfSession, Json) -> String raise @failure.Failure,
] = {
  "inspectPdfFull": (_context, session, _input) => {
    session.inspect_full().stringify()
  },
  "renderPdfTarget": (context, session, input) => {
    let command : @proto.RenderPdfTargetRequest = @common.request(input)
    let page = command.page.map(p => p.value).unwrap_or(1)
    let rect = command.rect.map(r => {
      (r.x.value, r.y.value, r.width.value, r.height.value)
    })
    let transparent = command.transparent.unwrap_or(false)
    let strict_fonts = command.strictFonts.unwrap_or(false)
    let profile = command.profile.map(p => p.value).unwrap_or(Map([]))
    let max_image_bytes = command.maxImageBytes.map(v => v.value)
    let max_scene_bytes = command.maxSceneBytes.map(v => v.value)
    let defer_flate_decode = command.deferFlateDecode.unwrap_or(false)
    let (meta, scene_bytes) = session.render_target(
      page,
      rect?,
      transparent~,
      strict_fonts~,
      probe=context.probe,
      profile~,
      images=context.images,
      max_image_bytes?,
      max_scene_bytes?,
      defer_flate_decode~,
    )
    let slot = context.output.add(scene_bytes)
    let result : Json = { "sceneSlot": slot, "meta": meta }
    result.stringify()
  },
  "extractPdfBlocks": (_context, session, input) => {
    let command : @proto.ExtractPdfBlocksRequest = @common.request(input)
    let include_hidden = command.includeHidden.unwrap_or(false)
    session
    .extract_blocks_page(
      command.page.value,
      include_hidden~,
      start_index?=command.startIndex.map(v => v.value),
      limit?=command.limit.map(v => v.value),
      max_bytes?=command.maxBytes.map(v => v.value),
    )
    .stringify()
  },
  "searchPdfStructured": (_context, session, input) => {
    let command : @proto.SearchPdfStructuredRequest = @common.request(input)
    let match_case = command.matchCase.unwrap_or(false)
    let limit = command.limit.map(v => v.value).unwrap_or(50)
    let start_page = command.startPage.map(v => v.value).unwrap_or(1)
    session
    .search_structured(
      command.query,
      match_case~,
      limit~,
      start_page~,
      end_page?=command.endPage.map(v => v.value),
    )
    .stringify()
  },
}
