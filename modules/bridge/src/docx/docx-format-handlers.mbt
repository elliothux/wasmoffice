///|
let format_handlers : Map[
  String,
  (Context, @model.Session, Json) -> Json raise @failure.Failure,
] = {
  "docxRuler": (context, session, input) => {
    context.docx_ruler(session, input, false)
  },
  "editDocxRuler": (context, session, input) => {
    context.docx_ruler(session, input, true)
  },
  "styleCatalog": (_context, session, input) => {
    let command : @proto.DocxStyleCatalogRequest = @common.request(input)
    session.style_catalog(command.revision.value, command.kind)
  },
  "docxThemeColors": (_context, session, input) => {
    let revision = @common.request_revision(input)
    session.theme_colors(revision)
  },
  "docxThemeFonts": (_context, session, input) => {
    let revision = @common.request_revision(input)
    session.theme_fonts(revision)
  },
  "setDocxThemeFonts": (context, session, input) => {
    context.docx_theme_fonts(session, input)
  },
  "setDocxThemeColor": (context, session, input) => {
    let command : @proto.SetDocxThemeColorRequest = @common.request(input)
    let revision = command.revision.value
    context.clear_edit_layout(
      session.set_theme_color(revision, command.slot, command.color),
      previous=revision,
    )
  },
  "listCatalog": (_context, session, input) => {
    let revision = @common.request_revision(input)
    session.list_catalog(revision)
  },
  "updateListLevel": (context, session, input) => {
    let command : @proto.UpdateListLevelRequest = @common.request(input)
    context.clear_edit_layout(
      session.update_list_level(
        command.revision.value,
        command.listId.value,
        command.level.value,
        list_level_format(input),
      ),
    )
  },
  "editList": (context, session, input) => {
    let command : @proto.DocxSelectionChangeRequest = @common.request(input)
    context.clear_edit_layout(
      session.edit_list(
        command.revision.value,
        selection_value(command.selection),
        list_edit(command.change),
      ),
    )
  },
  "setDefaultTabStop": (context, session, input) => {
    let command : @proto.SetDefaultTabStopRequest = @common.request(input)
    context.clear_edit_layout(
      session.set_default_tab_stop(
        command.revision.value,
        command.interval.value.map(v => v.value),
      ),
    )
  },
  "createStyle": (context, session, input) => {
    let command : @proto.CreateStyleRequest = @common.request(input)
    context.clear_edit_layout(
      session.create_style(
        command.revision.value,
        command.name,
        command.kind,
        based_on=command.basedOn,
      ),
    )
  },
  "deleteStyle": (context, session, input) => {
    let command : @proto.DeleteStyleRequest = @common.request(input)
    context.clear_edit_layout(
      session.delete_style(
        command.revision.value,
        command.key,
        command.replacement,
      ),
    )
  },
  "captureFormat": (_context, session, input) => {
    let command : @proto.RevisionSelectionRequest = @common.request(input)
    session.capture_format(
      command.revision.value,
      selection_value(command.selection),
    )
  },
  "applyFormat": (context, session, input) => {
    context.edit_docx_style(session, input, false)
  },
  "updateStyle": (context, session, input) => {
    context.edit_docx_style(session, input, true)
  },
  "editBookmark": (context, session, input) => {
    let command : @proto.DocxRevisionChangeRequest = @common.request(input)
    let revision = command.revision.value
    context.clear_edit_layout(
      session.edit_bookmark(revision, bookmark_edit(command.change)),
      previous=revision,
    )
  },
  "editDocxComment": (context, session, input) => {
    let command : @proto.DocxRevisionChangeRequest = @common.request(input)
    let revision = command.revision.value
    context.clear_edit_layout(
      session.edit_comment(revision, docx_comment_edit(command.change)),
      previous=revision,
    )
  },
  "setHyperlink": (context, session, input) => {
    guard !(input is { "text": Null, .. }) else {
      @failure.reject("invalid-operation", "Invalid hyperlink display text")
    }
    let command : @proto.SetHyperlinkRequest = @common.request(input)
    let revision = command.revision.value
    context.clear_edit_layout(
      session.set_hyperlink(
        revision,
        selection_value(command.selection),
        command.target.value,
        text=command.text,
      ),
      previous=revision,
    )
  },
  "setCharacterFormat": (context, session, input) => {
    let command : @proto.FormatSelectionRequest = @common.request(input)
    let revision = command.revision.value
    context.clear_edit_layout(
      session.set_character_format(
        revision,
        selection_value(command.selection),
        character_format(command.format.unwrap_or(Json::null())),
        probe=context.probe,
        profile=command.profile.value,
        images=context.images,
      ),
      previous=revision,
    )
  },
  "setParagraphFormat": (context, session, input) => {
    let command : @proto.FormatSelectionRequest = @common.request(input)
    let revision = command.revision.value
    context.clear_edit_layout(
      session.set_paragraph_format(
        revision,
        selection_value(command.selection),
        paragraph_format(command.format.unwrap_or(Json::null())),
        probe=context.probe,
        profile=command.profile.value,
        images=context.images,
      ),
      previous=revision,
    )
  },
}
