///|
fn print_paper_value(
  paper : @proto.PptxPrintPaperInput?,
) -> @model.PrintPaper? raise @failure.Failure {
  paper.map(paper => {
    guard ["horizontal", "vertical"].contains(paper.order) &&
      ["landscape", "portrait"].contains(paper.orientation) else {
      @failure.reject(
        "invalid-operation", "Invalid presentation paper orientation or order",
      )
    }
    let narrow = paper.width.value.min(paper.height.value)
    let wide = paper.width.value.max(paper.height.value)
    let landscape = paper.orientation == "landscape"
    {
      mode: paper.mode,
      per_page: paper.perPage.value,
      vertical_order: paper.order == "vertical",
      width: if landscape {
        wide
      } else {
        narrow
      },
      height: if landscape {
        narrow
      } else {
        wide
      },
      margin: paper.margin.value,
    }
  })
}

///|
fn Context::retain_image_keys(
  self : Context,
  session : @model.Session,
  keys : Array[String],
) -> Json raise @failure.Failure {
  let retained = keys.copy()
  for key in session.image_keys(false, false) + session.show_image_keys() {
    if !retained.contains(key) {
      retained.push(key)
    }
  }
  // Keep recent slides warm in the bounded LRU cache while prioritizing the active batch.
  self.images.touch(retained)
  self.images.evict_unused(retained, 0)
  self.image_batch = Some(retained)
  Json(keys)
}

///|
fn add_pptx_image_source(
  images : @layout.Images,
  key : String,
  source : Bytes,
) -> @layout.ImageResource? raise @failure.Failure {
  if key.has_prefix("#recolor:") {
    None
  } else {
    images.add_source(key, source)
  }
}

///|
let view_handlers : Map[
  String,
  (Context, @model.Session, Json) -> Json raise @failure.Failure,
] = {
  "queryPptx": (context, session, _input) => {
    let value = session.query()
    if context.ranged is Some(ranged) {
      ranged.ranges.require_ranges()
    }
    value
  },
  "savePptx": (context, session, input) => {
    let revision = @common.request_revision(input)
    let bytes = match context.ranged {
      Some(ranged) => ranged.save(session, revision)
      None => session.save(revision)
    }
    { "bytes": context.output.add(bytes) }
  },
  "layoutPptx": (context, session, input) => {
    let command : @proto.LayoutPptxRequest = @common.request(input)
    if command.encodedImages.unwrap_or(false) {
      let keys = session.image_keys(false, false)
      ignore(context.retain_image_keys(session, keys))
      for key in keys {
        if !context.images.contains(key) {
          // A range-opened picture is decoded by the host from a file slice.
          if context.ranged is Some(_) {
            context.images.add_unavailable(key)
            continue
          }
          try {
            if add_pptx_image_source(
                context.images,
                key,
                session.image_bytes(key),
              )
              is None {
              ignore(session.prepare_image(key, context.images, batch=keys))
            }
          } catch {
            @failure.Failure(
              code="invalid-image"
              | "unsupported-image"
              | "missing-image"
              | "limit-exceeded",
              ..
            ) => ()
            error => raise error
          }
          context.images.add_unavailable(key)
        }
      }
    }
    let (layout, scene) = session.layout(context.probe, Map([]), context.images)
    if layout is Object(fields) {
      let response = fields.copy()
      response["sceneSlot"] = Json(context.output.add(scene))
      Json::object(response)
    } else {
      layout
    }
  },
  "printLayoutPptx": (context, session, input) => {
    let command : @proto.PrintLayoutPptxRequest = @common.request(input)
    session.print_drawing(
      command.revision.value,
      command.all,
      command.hidden,
      context.probe,
      Map([]),
      context.images,
      paper?=print_paper_value(command.paper),
      save_scene=bytes => context.output.add(bytes),
    )
  },
  "exportPptxPdf": (context, session, input) => {
    let command : @proto.ExportPptxPdfRequest = @common.request(input)
    let output_limit = match command.outputBytes {
      Some(limit) => limit.value
      None => @sdk_common.DefaultExportPdfBytes
    }
    {
      "bytes": context.output.add(
        context.export_pptx_pdf(session, command, output_limit),
      ),
    }
  },
  "hitPptx": (_context, session, input) => {
    let command : @proto.HitPptxRequest = @common.request(input)
    session.hit(
      command.layoutId.value,
      command.x.value,
      command.y.value,
      command.tolerance.value,
      text=command.text.unwrap_or(false),
    )
  },
  "selectionPptx": (_context, session, input) => {
    let command : @proto.SelectionPptxRequest = @common.request(input)
    session.selection_geometry(
      command.layoutId.value,
      grid_scale=command.gridScale.map(value => value.value),
    )
  },
  "navigatePptx": (_context, session, input) => {
    let command : @proto.NavigatePptxRequest = @common.request(input)
    session.navigate(
      command.revision.value,
      command.layoutId.value,
      command.direction,
      command.extend_flag,
    )
  },
  "mediaBytesPptx": (context, session, input) => {
    let command : @proto.PptxResourceKeyRequest = @common.request(input)
    { "bytes": context.output.add(session.media_bytes(command.key)) }
  },
  "mediaSpanPptx": (_context, session, input) => {
    let command : @proto.PptxResourceKeyRequest = @common.request(input)
    let (offset, length) = session.media_span(command.key)
    { "offset": offset.to_string(), "length": length.to_string() }
  },
  "imageSpanPptx": (_context, session, input) => {
    let command : @proto.PptxResourceKeyRequest = @common.request(input)
    let (offset, length) = session.image_span(command.key)
    { "offset": offset.to_string(), "length": length.to_string() }
  },
  "imageHeaderPptx": (_context, session, input) => {
    let command : @proto.PptxResourceKeyRequest = @common.request(input)
    let (width, height) = session.stored_image_header(command.key)
    { "width": width, "height": height }
  },
  "prepareImagePptx": (context, session, input) => {
    let command : @proto.PrepareImagePptxRequest = @common.request(input)
    if command.key.has_prefix("bmp:") {
      return @common.bitmap_glyph_response(
        context.output,
        context.probe,
        command.key,
      )
    }
    let preview = command.preview
    let (images, batch) = match preview {
      Some(_) => (context.preview_images, None)
      None => (context.images, context.image_batch)
    }
    if command.encodedImages == Some(true) {
      let source = session.image_bytes(command.key, preview?)
      if add_pptx_image_source(images, command.key, source) is Some(image) {
        if image.rgba.is_empty() {
          return @common.image_response(
            context.output,
            source,
            None,
            identity=image.identity,
          )
        }
        return @common.image_response(context.output, b"", Some(image))
      }
    }
    let (source, image) = session.prepare_image(
      command.key,
      images,
      preview?,
      batch?,
    )
    @common.image_response(context.output, source, image)
  },
  "imagePptx": (context, session, input) => {
    let command : @proto.ImagePptxRequest = @common.request(input)
    let preview = command.preview
    let images = if preview is Some(_) {
      context.preview_images
    } else {
      context.images
    }
    if context.ranged is Some(_) && preview is None {
      // The host already decoded a file slice. Do not copy the payload.
      ignore(session.image_span(command.key)) catch {
        @failure.Failure(code="unsupported-package", ..) =>
          ignore(session.image_bytes(command.key, preview?))
        err => raise err
      }
    } else {
      ignore(session.image_bytes(command.key, preview?))
    }
    let image = session.register_image(
      images,
      command.key,
      command.width.value,
      command.height.value,
      context.inputs.read(command.bytes.slot, @layout.ImageBytes),
      preview=preview is Some(_),
      batch?=if preview is Some(_) { None } else { context.image_batch },
      host_decoded=true,
    )
    if command.key.has_prefix("#recolor:") {
      { "key": image.identity, "recolored": context.output.add(image.rgba) }
    } else {
      { "key": image.identity }
    }
  },
  "previewKeysPptx": (context, session, input) => {
    let target : @proto.PreviewKeysPptxRequest = @common.request(input)
    let keys = session.preview_keys(target.revision.value, target.slide)
    context.preview_images.clear()
    Json(keys)
  },
  "previewPptx": (context, session, input) => {
    let command : @proto.PreviewPptxRequest = @common.request(input)
    if command.currentImages is Some(true) {
      for key in session.preview_keys(command.revision.value, command.slide) {
        context.images.add_unavailable(key)
      }
      return session.preview_drawing(
        command.revision.value,
        command.slide,
        context.probe,
        Map([]),
        context.images,
        save_scene=bytes => context.output.add(bytes),
      )
    }
    for key in session.preview_keys(command.revision.value, command.slide) {
      context.preview_images.add_unavailable(key)
    }
    let value = session.preview_drawing(
      command.revision.value,
      command.slide,
      context.probe,
      Map([]),
      context.preview_images,
      save_scene=bytes => context.output.add(bytes),
    ) catch {
      @failure.Failure(code="source-range-required", ..) as error => raise error
      error => {
        context.preview_images.clear()
        raise error
      }
    }
    context.preview_images.clear()
    value
  },
  "previewOpacityPptx": (context, session, input) => {
    let command : @proto.PreviewOpacityPptxRequest = @common.request(input)
    session.preview_opacity(
      command.revision.value,
      command.slide,
      command.action,
      command.opacity.value,
      context.probe,
      Map([]),
      context.images,
      save_scene=bytes => context.output.add(bytes),
    )
  },
  "previewShapeAdjustmentPptx": (context, session, input) => {
    let command : @proto.PreviewShapeAdjustmentPptxRequest = @common.request(
      input,
    )
    session.preview_shape_adjustment(
      command.revision.value,
      command.slide,
      command.name,
      command.value.value.map(value => value.value),
      context.probe,
      Map([]),
      context.images,
      save_scene=bytes => context.output.add(bytes),
    )
  },
  "previewCropPptx": (context, session, input) => {
    let command : @proto.PreviewCropPptxRequest = @common.request(input)
    session.preview_crop(
      command.revision.value,
      command.slide,
      command.crop.map(value => value.value),
      context.probe,
      Map([]),
      context.images,
      resize_frame=command.resizeFrame.unwrap_or(false),
      save_scene=bytes => context.output.add(bytes),
    )
  },
  "imageKeysPptx": (context, session, input) => {
    let command : @proto.ImageKeysPptxRequest = @common.request(input)
    let keys = if input is Object(fields) &&
      fields.get("reveal") is Some(reveal) {
      guard !command.all &&
        !command.hidden &&
        fields.length() == 4 &&
        reveal is Object(target) &&
        target.length() == 3 else {
        @failure.reject(
          "invalid-operation", "Invalid PPTX object reveal image request",
        )
      }
      let request : @proto.PptxRevealImageTarget = @common.request(reveal)
      guard !request.slide.is_empty() &&
        request.slide.length() <= 1024 &&
        !request.object.is_empty() &&
        request.object.length() <= 1024 else {
        @failure.reject(
          "invalid-operation", "Invalid PPTX object reveal image request",
        )
      }
      let keys = session.revealed_image_keys(
        request.revision.value,
        request.slide,
        request.object,
      )
      if context.ranged is Some(ranged) {
        ranged.ranges.require_ranges()
      }
      keys
    } else {
      session.image_keys(command.all, command.hidden)
    }
    context.retain_image_keys(session, keys)
  },
  "imageKeysShowPptx": (context, session, _input) => {
    context.retain_image_keys(session, session.show_image_keys())
  },
}
