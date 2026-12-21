///|
/// Request payload for `tabDocx`.
#derive(@json.FromJson)
pub(all) struct TabDocxRequest {
  revision : @common.RequestInt
  backward : Bool
}

///|
pub extend TabDocxRequest with @json.FromJson::{from_json}

///|
/// Request payload for `cancelComposition`.
#derive(@json.FromJson)
pub(all) struct CompositionRequest {
  revision : @common.RequestInt
  compositionId : @common.RequestInt
}

///|
pub extend CompositionRequest with @json.FromJson::{from_json}

///|
/// Request payload for `updateComposition` and `commitComposition`.
#derive(@json.FromJson)
pub(all) struct CompositionTextRequest {
  revision : @common.RequestInt
  compositionId : @common.RequestInt
  text : String
}

///|
pub extend CompositionTextRequest with @json.FromJson::{from_json}

///|
/// Request payload for `replaceRange`.
#derive(@json.FromJson)
pub(all) struct ReplaceRangeRequest {
  revision : @common.RequestInt
  selection : DocxSelection
  text : String
  inputGroup : @common.RequestInt?
}

///|
pub extend ReplaceRangeRequest with @json.FromJson::{from_json}

///|
/// Request payload for `replaceNode`.
#derive(@json.FromJson)
pub(all) struct ReplaceNodeRequest {
  revision : @common.RequestInt
  node : @common.RequestInt
  text : String
}

///|
pub extend ReplaceNodeRequest with @json.FromJson::{from_json}

///|
/// Request payload for `clipboard`, `tableClipboard`, and `selectedText`.
#derive(@json.FromJson)
pub(all) struct DocxClipboardRequest {
  revision : @common.RequestInt
  selection : DocxSelection
  cut : Bool
}

///|
pub extend DocxClipboardRequest with @json.FromJson::{from_json}

///|
/// Request payload for `bodyFragmentImages` and `tableFragmentImages`.
#derive(@json.FromJson)
pub(all) struct DocxFragmentImagesRequest {
  revision : @common.RequestInt
  fragment : String
  preparePixels : Bool?
}

///|
pub extend DocxFragmentImagesRequest with @json.FromJson::{from_json}

///|
/// Request payload for `markupImages`.
#derive(@json.FromJson)
pub(all) struct MarkupImagesRequest {
  revision : @common.RequestInt
  kind : String
  input : String
  mode : String
  preparePixels : Bool?
}

///|
pub extend MarkupImagesRequest with @json.FromJson::{from_json}

///|
/// Request payload for `pasteHtml`.
#derive(@json.FromJson)
pub(all) struct PasteHtmlRequest {
  revision : @common.RequestInt
  selection : DocxSelection
  html : String
  profile : @common.RequestProfile
  mode : String
}

///|
pub extend PasteHtmlRequest with @json.FromJson::{from_json}

///|
/// Request payload for `pasteMarkdown`.
#derive(@json.FromJson)
pub(all) struct PasteMarkdownRequest {
  revision : @common.RequestInt
  selection : DocxSelection
  markdown : String
  profile : @common.RequestProfile
  mode : String
}

///|
pub extend PasteMarkdownRequest with @json.FromJson::{from_json}

///|
/// Request payload for `pasteBodyFragment`.
#derive(@json.FromJson)
pub(all) struct PasteBodyFragmentRequest {
  revision : @common.RequestInt
  selection : DocxSelection
  fragment : String
  profile : @common.RequestProfile
}

///|
pub extend PasteBodyFragmentRequest with @json.FromJson::{from_json}

///|
/// Request payload for `findDocx`.
#derive(@json.FromJson)
pub(all) struct FindDocxRequest {
  revision : @common.RequestInt
  text : String
  options : Map[String, Bool]
}

///|
pub extend FindDocxRequest with @json.FromJson::{from_json}

///|
/// Request payload for `replaceDocxMatches`.
#derive(@json.FromJson)
pub(all) struct ReplaceDocxMatchesRequest {
  revision : @common.RequestInt
  text : String
  matches : Array[DocxSelection]
}

///|
pub extend ReplaceDocxMatchesRequest with @json.FromJson::{from_json}

///|
/// Request payload for `setThemeColor`.
#derive(@json.FromJson)
pub(all) struct SetDocxThemeColorRequest {
  revision : @common.RequestInt
  slot : String
  color : String
}

///|
pub extend SetDocxThemeColorRequest with @json.FromJson::{from_json}

///|
/// Single font slot override inside `SetDocxThemeFontsRequest`.
#derive(@json.FromJson)
pub(all) struct DocxThemeFontEdit {
  kind : String
  script : String
  font : String
}

///|
pub extend DocxThemeFontEdit with @json.FromJson::{from_json}

///|
/// Request payload for `setThemeFonts`.
#derive(@json.FromJson)
pub(all) struct SetDocxThemeFontsRequest {
  revision : @common.RequestInt
  fonts : Array[DocxThemeFontEdit]
  profile : @common.RequestProfile
}

///|
pub extend SetDocxThemeFontsRequest with @json.FromJson::{from_json}

///|
/// Request payload for `updateListLevel`.
#derive(@json.FromJson)
pub(all) struct UpdateListLevelRequest {
  revision : @common.RequestInt
  listId : @common.RequestInt
  level : @common.RequestInt
  definition : Json
}

///|
pub extend UpdateListLevelRequest with @json.FromJson::{from_json}

///|
/// Request payload for `editList` and `editTable`.
#derive(@json.FromJson)
pub(all) struct DocxSelectionChangeRequest {
  revision : @common.RequestInt
  selection : DocxSelection
  change : Json
}

///|
pub extend DocxSelectionChangeRequest with @json.FromJson::{from_json}

///|
/// Request payload for `setDefaultTabStop`.
#derive(@json.FromJson)
pub(all) struct SetDefaultTabStopRequest {
  revision : @common.RequestInt
  interval : @common.RequiredNullable[@common.RequestNumber]
}

///|
pub extend SetDefaultTabStopRequest with @json.FromJson::{from_json}

///|
/// Request payload for `createStyle`.
#derive(@json.FromJson)
pub(all) struct CreateStyleRequest {
  revision : @common.RequestInt
  name : String
  kind : String
  basedOn : String?
}

///|
pub extend CreateStyleRequest with @json.FromJson::{from_json}

///|
/// Request payload for `deleteStyle`.
#derive(@json.FromJson)
pub(all) struct DeleteStyleRequest {
  revision : @common.RequestInt
  key : String
  replacement : String
}

///|
pub extend DeleteStyleRequest with @json.FromJson::{from_json}

///|
/// Request payload for `updateStyle`.
#derive(@json.FromJson)
pub(all) struct UpdateStyleRequest {
  revision : @common.RequestInt
  key : String
  format : Json
}

///|
pub extend UpdateStyleRequest with @json.FromJson::{from_json}

///|
/// Request payload for `setCharacterFormat`, `setParagraphFormat`, and `applyFormat`.
#derive(@json.FromJson)
pub(all) struct FormatSelectionRequest {
  revision : @common.RequestInt
  selection : DocxSelection
  profile : @common.RequestProfile
  format : Json?
}

///|
pub extend FormatSelectionRequest with @json.FromJson::{from_json}

///|
/// Request payload for `setHyperlink`.
#derive(@json.FromJson)
pub(all) struct SetHyperlinkRequest {
  revision : @common.RequestInt
  selection : DocxSelection
  target : @common.RequiredNullable[String]
  text : String?
}

///|
pub extend SetHyperlinkRequest with @json.FromJson::{from_json}

///|
/// Request payload pairing an explicit revision with a polymorphic change payload.
#derive(@json.FromJson)
pub(all) struct DocxRevisionChangeRequest {
  revision : @common.RequestInt
  change : Json
}

///|
pub extend DocxRevisionChangeRequest with @json.FromJson::{from_json}

///|
/// Request payload for `editRuler` (wire `editDocxRuler`).
#derive(@json.FromJson)
pub(all) struct EditDocxRulerRequest {
  revision : @common.RequestInt
  layoutId : @common.RequestInt
  selection : DocxSelection
  change : Json
}

///|
pub extend EditDocxRulerRequest with @json.FromJson::{from_json}
