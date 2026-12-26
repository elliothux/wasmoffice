///|
let p40_handlers : Map[
  String,
  (Context, @model.PdfSession, Json) -> String raise @failure.Failure,
] = {
  "applyPdfOcrLayer": (context, session, input) => {
    let command : @proto.ApplyPdfOcrLayerRequest = @common.request(input)
    let items = command.items.map(item => {
      (
        {
          pageId: item.pageId,
          text: item.text,
          readingOrder: item.readingOrder.value,
          confidence: item.confidence.value,
          quad: item.quad.map(v => v.value),
          coordSpace: item.coordSpace,
          imageWidth: item.imageWidth.map(v => v.value),
          imageHeight: item.imageHeight.map(v => v.value),
          language: item.language,
        } : @model.PdfOcrInputItem)
    })
    let result = session.apply_ocr_layer(
      command.revision.value,
      command.pageId,
      items,
      context.probe,
      command.profile.value,
      language=command.language,
    )
    let out : @proto.ApplyPdfOcrLayerResult = {
      pageId: result.pageId,
      revision: result.revision,
      acceptedCount: result.acceptedCount,
      droppedDuplicates: result.droppedDuplicates,
      totalItems: result.totalItems,
    }
    ToJson::to_json(out).stringify()
  },
  "clearPdfOcrLayer": (_context, session, input) => {
    let command : @proto.ClearPdfOcrLayerRequest = @common.request(input)
    let cleared = session.clear_ocr_layer(
      command.revision.value,
      page_id=command.pageId,
    )
    let out : @proto.ClearPdfOcrLayerResult = {
      revision: session.revision,
      clearedPages: cleared,
    }
    ToJson::to_json(out).stringify()
  },
  "exportSearchablePdf": (context, session, input) => {
    let command : @proto.ExportSearchablePdfRequest = @common.request(input)
    let result = session.export_searchable_pdf(command.revision.value)
    let out : @proto.ExportSearchablePdfResult = {
      revision: result.revision,
      bytes: { slot: context.output.add(result.bytes), },
      addedItems: result.addedItems,
      warnings: result.warnings,
    }
    ToJson::to_json(out).stringify()
  },
}
