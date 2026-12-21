///|
let clipboard_handlers : Map[
  String,
  (Context, @model.Session, Json) -> Json raise @failure.Failure,
] = {
  "selectedText": (context, session, input) => {
    let command : @proto.DocxClipboardRequest = @common.request(input)
    Json(
      session.selected_text(
        command.revision.value,
        selection_value(command.selection),
        cut=command.cut,
        layout?=context.layout,
      ),
    )
  },
  "tableClipboard": (context, session, input) => {
    let command : @proto.DocxClipboardRequest = @common.request(input)
    session.table_clipboard(
      command.revision.value,
      selection_value(command.selection),
      cut=command.cut,
      layout?=context.layout,
    )
  },
  "docxClipboard": (context, session, input) => {
    let command : @proto.DocxClipboardRequest = @common.request(input)
    session.clipboard(
      command.revision.value,
      selection_value(command.selection),
      cut=command.cut,
      layout?=context.layout,
    )
  },
  "tableFragmentImages": (context, session, input) => {
    let command : @proto.DocxFragmentImagesRequest = @common.request(input)
    session.table_fragment_images(
      command.revision.value,
      command.fragment,
      encode_image=bytes => Json(context.output.add(bytes)),
      prepare_pixels=command.preparePixels.unwrap_or(false),
    )
  },
  "bodyFragmentImages": (context, session, input) => {
    let command : @proto.DocxFragmentImagesRequest = @common.request(input)
    session.body_fragment_images(
      command.revision.value,
      command.fragment,
      encode_image=bytes => Json(context.output.add(bytes)),
      prepare_pixels=command.preparePixels.unwrap_or(false),
    )
  },
  "markupImages": (context, session, input) => {
    let command : @proto.MarkupImagesRequest = @common.request(input)
    session.markup_images(
      command.revision.value,
      command.kind,
      command.input,
      mode=command.mode,
      encode_image=bytes => Json(context.output.add(bytes)),
      prepare_pixels=command.preparePixels.unwrap_or(false),
    )
  },
  "pasteHtml": (context, session, input) => {
    let command : @proto.PasteHtmlRequest = @common.request(input)
    context.clear_edit_layout(
      session.paste_html(
        command.revision.value,
        selection_value(command.selection),
        command.html,
        context.probe,
        command.profile.value,
        images=Some(context.images),
        mode=command.mode,
      ),
    )
  },
  "pasteMarkdown": (context, session, input) => {
    let command : @proto.PasteMarkdownRequest = @common.request(input)
    context.clear_edit_layout(
      session.paste_markdown(
        command.revision.value,
        selection_value(command.selection),
        command.markdown,
        context.probe,
        command.profile.value,
        images=Some(context.images),
        mode=command.mode,
      ),
    )
  },
  "pasteBodyFragment": (context, session, input) => {
    let command : @proto.PasteBodyFragmentRequest = @common.request(input)
    context.clear_edit_layout(
      session.paste_body_fragment(
        command.revision.value,
        selection_value(command.selection),
        command.fragment,
        context.probe,
        command.profile.value,
        images=Some(context.images),
      ),
    )
  },
}
