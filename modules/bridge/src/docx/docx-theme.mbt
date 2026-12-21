///|
fn Context::docx_theme_fonts(
  self : Context,
  session : @model.Session,
  request : Json,
) -> Json raise @failure.Failure {
  guard request is { "fonts": Array(fonts), .. } &&
    !fonts.is_empty() &&
    fonts.length() <= 6 else {
    @failure.reject("invalid-operation", "Invalid DOCX theme font changes")
  }
  for font in fonts {
    guard font is Object(fields) && fields.length() == 3 else {
      @failure.reject("invalid-operation", "Invalid DOCX theme font change")
    }
  }
  let command : @proto.SetDocxThemeFontsRequest = @common.request(request)
  let changes = command.fonts.map(font => @model.ThemeFontEdit::{
    kind: font.kind,
    script: font.script,
    font: font.font,
  })
  let revision = command.revision.value
  let result = session.set_theme_fonts(
    revision,
    changes,
    self.probe,
    command.profile.value,
  )
  self.clear_edit_layout(result, previous=revision)
}
