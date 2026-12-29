import "./singleton.js";

export { mountProduct, ProductEditor } from "./editor.js";
export type * from "./types.js";
export {
  CommandUnavailable,
  EditorCommandButton,
  EditorCommandProvider,
  useEditorCommand,
  type CommandState,
  type CommandTarget,
  type EditorCommandApi,
} from "./commands.js";
export { Group as EditorToolbarGroup } from "./controls.js";
export { useEditorSlice } from "./use-editor-slice.js";
export { useTargetDraft, useTargetDraftState } from "./target-draft.js";
export { EditorPanel, type EditorPanelProps } from "./ribbon.js";
export { EditorPanelHeading } from "./panel-heading.js";
export {
  EditorColorPalette,
  type EditorColorPaletteProps,
} from "./color-palette.js";
export { AccentIcon, type AccentIconName } from "./accent-icons.js";
export {
  EditorSymbolPicker,
  type EditorSymbolPickerProps,
} from "./symbol-picker.js";
export {
  EditorTablePicker,
  type EditorTablePickerProps,
} from "./table-grid.js";
export {
  EditorFontControls,
  type EditorFontControlsProps,
  type EditorFontChange,
} from "./font-controls.js";
export {
  REACT_PLUGIN_CAPABILITIES,
  type PluginHost,
  type ReactEditorPluginAdditions,
} from "./plugin-react.js";
export {
  deriveExternalImportNoticeModel,
  type DeriveExternalImportNoticeOptions,
  type DerivedExternalImportNotice,
  type ExternalImportDifferenceItem,
  type ExternalImportNotice,
} from "./import-notice-model.js";
export {
  ExternalImportNoticeDialog,
  type CreateEditableCopyHandler,
  type ExternalImportNoticeDialogProps,
} from "./import-notice.js";
