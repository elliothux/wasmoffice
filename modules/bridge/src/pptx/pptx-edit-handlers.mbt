///|
let edit_handlers : Map[
  String,
  (Context, @model.Session, Json) -> Json raise @failure.Failure,
] = {
  "editPptxSlides": (context, session, input) => {
    let command : @proto.EditPptxSlidesRequest = @common.request(input)
    session.edit_slides(
      command.revision.value,
      command.slide,
      pptx_slide_edit(context.inputs, command.change),
      probe=context.probe,
      profile=command.profile.value,
    )
  },
  "editPptxObjects": (context, session, input) => {
    let command : @proto.EditPptxObjectsRequest = @common.request(input)
    session.edit_objects(
      command.revision.value,
      pptx_object_edit(context.inputs, command.change),
      context.probe,
      command.profile.value,
    )
  },
  "replacePptxObjectImage": (context, _session, input) => {
    let command : @proto.ReplacePptxObjectImageRequest = @common.request(input)
    guard context.pptx is Some(host) else {
      @failure.reject("session-required", "Open a PPTX presentation first")
    }
    host.replace_image(
      command.slide,
      command.object,
      context.inputs.read(command.bytes.slot, 33554432),
      revision=command.revision.value,
    )
  },
  "selectPptx": (_context, session, input) => {
    guard input is { "objects": raw_objects, .. } else {
      @failure.reject(
        "invalid-object", "A bounded object selection is required",
      )
    }
    let objects : ObjectSelectionRequest = @common.request(raw_objects)
    let command : @proto.SelectPptxRequest = @common.request(input)
    session.select(
      command.revision.value,
      command.slide,
      command.object,
      command.mode,
      command.anchor.value,
      command.focus.value,
      objects=Some(objects.identities()),
    )
  },
  "replacePptx": (context, session, input) => {
    let command : @proto.ReplacePptxRequest = @common.request(input)
    session.replace(
      command.revision.value,
      command.text,
      context.probe,
      command.profile.value,
      candidate_id=command.candidateId.map(value => value.value),
      input_group=command.inputGroup.map(value => value.value),
    )
  },
  "deletePptx": (context, session, input) => {
    let command : @proto.DeletePptxRequest = @common.request(input)
    session.delete(
      command.revision.value,
      command.backward,
      context.probe,
      command.profile.value,
    )
  },
  "undoPptx": (context, _session, input) => {
    let revision = @common.request_revision(input)
    guard context.pptx is Some(host) else {
      @failure.reject("session-required", "Open a PPTX presentation first")
    }
    host.undo(revision~)
  },
  "redoPptx": (context, _session, input) => {
    let revision = @common.request_revision(input)
    guard context.pptx is Some(host) else {
      @failure.reject("session-required", "Open a PPTX presentation first")
    }
    host.redo(revision~)
  },
  "dateTimePptx": (context, session, input) => {
    let command : @proto.DateTimePptxRequest = @common.request(input)
    session.set_date_time(
      command.revision.value,
      command.dateTime,
      context.probe,
      command.profile.value,
    )
  },
  "followPptxHyperlink": (_context, session, input) => {
    let revision = @common.request_revision(input)
    session.follow_hyperlink(revision)
  },
  "copyPptx": (_context, session, input) => {
    let revision = @common.request_revision(input)
    session.copy(revision)
  },
  "pastePptxFragment": (context, session, input) => {
    let command : @proto.PastePptxFragmentRequest = @common.request(input)
    session.paste_text_fragment(
      command.revision.value,
      command.fragment,
      context.probe,
      command.profile.value,
    )
  },
  "pastePptxObjects": (context, session, input) => {
    let command : @proto.PastePptxFragmentRequest = @common.request(input)
    session.paste_object_fragment(
      command.revision.value,
      command.fragment,
      context.probe,
      command.profile.value,
    )
  },
  "objectFragmentImagesPptx": (context, session, input) => {
    let command : @proto.ObjectFragmentImagesPptxRequest = @common.request(
      input,
    )
    let images = session.object_fragment_images(
      command.revision.value,
      command.fragment,
    )
    if command.prepareImages == Some(true) {
      Json(
        images.map(bytes => @common.image_response(context.output, bytes, None)),
      )
    } else {
      Json(images.map(bytes => context.output.add(bytes)))
    }
  },
  "objectFragmentMediaPptx": (context, session, input) => {
    let command : @proto.ObjectFragmentMediaPptxRequest = @common.request(input)
    Json(
      session.object_fragment_media(command.revision.value, command.fragment, encode_media=bytes => {
        Json(context.output.add(bytes))
      }),
    )
  },
  "objectFragmentResourcesPptx": (context, session, input) => {
    let command : @proto.ObjectFragmentResourcesPptxRequest = @common.request(
      input,
    )
    let verify = if command.verifyImages == Some(true) {
      Some(@model.verifies_upload_raster)
    } else {
      None
    }
    session.object_fragment_resources(
      command.revision.value,
      command.fragment,
      bytes => @common.image_response(context.output, bytes, None, verify?),
      bytes => Json(context.output.add(bytes)),
    )
  },
}
