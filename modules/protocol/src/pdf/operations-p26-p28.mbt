///|
fn p26_p28_operations() -> Array[@common.OperationSpec] {
  [
    fop("inspectPdfFull", "EmptyRequest", "InspectPdfFullResult"),
    fop("renderPdfTarget", "RenderPdfTargetRequest", "RenderPdfTargetResult"),
    fop("extractPdfBlocks", "ExtractPdfBlocksRequest", "ExtractPdfBlocksResult"),
    fop(
      "searchPdfStructured", "SearchPdfStructuredRequest", "SearchPdfStructuredResult",
    ),
  ]
}
