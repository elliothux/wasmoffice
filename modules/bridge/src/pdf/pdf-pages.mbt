///|
let page_handlers : Map[
  String,
  (Context, @model.PdfSession, Json) -> String raise @failure.Failure,
] = {
  "cropPdfPage": (_context, session, input) => {
    let command : @proto.CropPdfPageRequest = @common.request(input)
    session
    .crop_page(
      command.revision.value,
      command.page,
      command.x.value,
      command.y.value,
      command.width.value,
      command.height.value,
    )
    .stringify()
  },
  "resizePdfPage": (_context, session, input) => {
    let command : @proto.ResizePdfPageRequest = @common.request(input)
    session
    .resize_page(
      command.revision.value,
      command.page,
      command.width.value,
      command.height.value,
      command.scaleContent,
      command.anchor,
    )
    .stringify()
  },
  "insertPdfPages": (context, session, input) => {
    check_pdf_pages_input(input, "pages")
    let command : @proto.InsertPdfPagesRequest = @common.request(input)
    session
    .insert_pages(
      command.revision.value,
      context.inputs.read(
        command.bytes.slot,
        @model.PdfBudget::default().fileBytes,
      ),
      check_pdf_pages(command.pages),
      command.index.value,
    )
    .stringify()
  },
  "replacePdfPages": (context, session, input) => {
    check_pdf_pages_input(input, "pages")
    check_pdf_pages_input(input, "replace")
    let command : @proto.ReplacePdfPagesRequest = @common.request(input)
    session
    .insert_pages(
      command.revision.value,
      context.inputs.read(
        command.bytes.slot,
        @model.PdfBudget::default().fileBytes,
      ),
      check_pdf_pages(command.pages),
      command.index.value,
      replace=check_pdf_pages(command.replace),
    )
    .stringify()
  },
  "insertBlankPdfPage": (_context, session, input) => {
    let command : @proto.InsertBlankPdfPageRequest = @common.request(input)
    session
    .insert_blank(
      command.revision.value,
      command.index.value,
      command.width.value,
      command.height.value,
    )
    .stringify()
  },
  "extractPdfPages": (context, session, input) => {
    check_pdf_pages_input(input, "pages")
    let command : @proto.PdfPageOrderRequest = @common.request(input)
    let result : @proto.SavePdfResult = {
      revision: command.revision.value,
      bytes: {
        slot: context.output.add(
          session.extract_pages(
            command.revision.value,
            check_pdf_pages(command.pages),
          ),
        ),
      },
    }
    ToJson::to_json(result).stringify()
  },
  "reorderPdfPages": (_context, session, input) => {
    check_pdf_pages_input(input, "pages")
    let command : @proto.PdfPageOrderRequest = @common.request(input)
    session
    .reorder(command.revision.value, check_pdf_pages(command.pages))
    .stringify()
  },
  "deletePdfPages": (_context, session, input) => {
    check_pdf_pages_input(input, "pages")
    let command : @proto.PdfPageOrderRequest = @common.request(input)
    session
    .delete_pages(command.revision.value, check_pdf_pages(command.pages))
    .stringify()
  },
  "rotatePdfDocumentPages": (context, _session, input) => {
    check_pdf_pages_input(input, "pages")
    let command : @proto.RotatePdfDocumentPagesRequest = @common.request(input)
    guard context.pdf is Some(host) else {
      @failure.reject("session-required", "Open a PDF first")
    }
    let degrees = command.degrees.value
    guard degrees >= -36000 &&
      degrees <= 36000 &&
      degrees == degrees.to_int().to_double() else {
      @failure.reject(
        "invalid-operation", "PDF rotation requires bounded integer degrees",
      )
    }
    host
    .rotate_page_refs(
      command.pages.map(ref_ => ToJson::to_json(ref_)),
      degrees.to_int(),
      revision=command.revision.value,
    )
    .stringify()
  },
  "rotatePdfPages": (context, _session, input) => {
    check_pdf_pages_input(input, "pages")
    let command : @proto.RotatePdfPagesRequest = @common.request(input)
    guard context.pdf is Some(host) else {
      @failure.reject("session-required", "Open a PDF first")
    }
    let degrees = command.degrees.value
    guard degrees >= -36000 &&
      degrees <= 36000 &&
      degrees == degrees.to_int().to_double() else {
      @failure.reject(
        "invalid-operation", "PDF rotation requires bounded integer degrees",
      )
    }
    host
    .rotate_pages(
      check_pdf_pages(command.pages),
      degrees.to_int(),
      revision=command.revision.value,
    )
    .stringify()
  },
  "splitPdfFiles": (context, session, input) => {
    check_pdf_groups_input(input)
    let command : @proto.SplitPdfFilesRequest = @common.request(input)
    let groups = check_pdf_page_groups(command.groups)
    let result : @proto.PdfSplitFilesResult = {
      revision: command.revision.value,
      files: session
      .split_files(command.revision.value, groups)
      .map(file => {
        name: file.0,
        bytes: { slot: context.output.add(file.1), },
      }),
    }
    ToJson::to_json(result).stringify()
  },
  "exportPdfText": (context, session, input) => {
    check_pdf_pages_input(input, "pages")
    let command : @proto.ExportPdfTextRequest = @common.request(input)
    let (bytes, warnings) = session.export_text(
      command.revision.value,
      check_pdf_pages(command.pages),
      command.format,
      context.probe,
      command.profile.value,
      decoded=context.images,
    )
    let result : @proto.PdfExportOutput = {
      revision: command.revision.value,
      bytes: { slot: context.output.add(bytes), },
      warnings,
    }
    ToJson::to_json(result).stringify()
  },
  "setPdfMetadata": (_context, session, input) => {
    let command : @proto.SetPdfMetadataRequest = @common.request(input)
    session.set_metadata(command.revision.value, command.fields).stringify()
  },
  "splitPdfPage": (_context, session, input) => {
    check_pdf_pages_input(input, "regions")
    let command : @proto.SplitPdfPageRequest = @common.request(input)
    session
    .split_page(
      command.revision.value,
      split_page_key(command.page),
      check_pdf_split_regions(command.regions),
    )
    .stringify()
  },
  "splitPdfPageGrid": (_context, session, input) => {
    let command : @proto.SplitPdfPageGridRequest = @common.request(input)
    session
    .split_page_grid(
      command.revision.value,
      split_page_key(command.page),
      command.columns.value,
      command.rows.value,
    )
    .stringify()
  },
  "nupPdfPages": (_context, session, input) => {
    check_pdf_pages_input(input, "pages")
    let command : @proto.NupPdfPagesRequest = @common.request(input)
    session
    .nup_pages(
      command.revision.value,
      check_pdf_pages(command.pages),
      command.columns.value,
      command.rows.value,
      command.width.value,
      command.height.value,
    )
    .stringify()
  },
  "renderPdfPage": (context, session, input) => {
    let command : @proto.RenderPdfPageRequest = @common.request(input)
    session.render_response(
      command.revision.value,
      command.page,
      context.probe,
      command.profile.value,
      context.images,
      activate=command.activate.unwrap_or(true),
      reuse=command.reuse.unwrap_or(false),
      save_scene=scene => context.output.add(scene),
      outline_delta=value => context.outlines.encode_string(value),
    )
  },
  "imagePdf": (context, session, input) => {
    if input is { "size": Null, .. } {
      @failure.reject("invalid-operation", "Image size must be an object")
    }
    let command : @proto.ImagePdfRequest = @common.request(input)
    let size = command.size.map(size => (size.width.value, size.height.value))
    let max_bytes = command.maxBytes.map(v => v.value)
    if max_bytes is Some(limit) && limit < 0 {
      @failure.reject("invalid-operation", "maxBytes must be non-negative")
    }
    let (kind, bytes, width, height, sourceSamples) = session.image(
      command.layoutId.value,
      command.key,
      context.images,
      size~,
      max_bytes?,
      require_rgba=command.requireRgba.unwrap_or(false),
    )
    let image : PdfImageOutput = {
      kind,
      bytes: context.output.add(bytes),
      width,
      height,
      sourceSamples,
      header: if kind == "jpeg" {
        guard @layout.raster_header(bytes)
          is Some(("jpeg", source_width, source_height)) else {
          @failure.reject("invalid-image", "Missing PDF JPEG dimensions")
        }
        Some(
          @common.ImageDimensions(
            source_width.to_int(),
            source_height.to_int(),
            transpose=false,
            verified=false,
          ),
        )
      } else {
        None
      },
    }
    ToJson::to_json(image).stringify()
  },
  "decodedImagePdf": (context, session, input) => {
    let command : @proto.DecodedImagePdfRequest = @common.request(input)
    let rgba = session.decoded_image(
      command.layoutId.value,
      command.key,
      command.width.value,
      command.height.value,
      context.inputs.read(command.bytes.slot, @layout.ImageBytes),
      context.images,
    )
    let result : PdfImageOutput = {
      kind: "rgba",
      bytes: context.output.add(rgba),
      width: command.width.value,
      height: command.height.value,
      sourceSamples: false,
      header: None,
    }
    ToJson::to_json(result).stringify()
  },
}
