import type {
  CreateEditableCopyHandler,
  EditorFormat,
  EditorMode,
  EditorResourceInput,
  ElementDocumentInput,
  ElementLocale,
  ElementPluginsInput,
  ElementTheme,
  EngineMode,
  ExternalImportNotice,
  RecoveryScope,
  SavedDocument,
  ElementSnapshot,
  WasmOfficeBeforeLeaveDetail,
  WasmOfficeChangeDetail,
  WasmOfficeCommandDetail,
  WasmOfficeErrorDetail,
  WasmOfficeImportDetail,
  WasmOfficeReadyDetail,
} from "./types.js";
import type { WasmOfficeEditorElementBase } from "./element-base.js";

export interface WasmOfficeEditorAttributes {
  format?: EditorFormat | undefined;
  theme?: ElementTheme | undefined;
  locale?: ElementLocale | undefined;
  mode?: EditorMode | undefined;
  "engine-mode"?: EngineMode | undefined;
  "style-nonce"?: string | undefined;
}

export interface WasmOfficeEditorEventMap {
  "wasmoffice-ready": CustomEvent<WasmOfficeReadyDetail>;
  "wasmoffice-change": CustomEvent<WasmOfficeChangeDetail>;
  "wasmoffice-command": CustomEvent<WasmOfficeCommandDetail>;
  "wasmoffice-error": CustomEvent<WasmOfficeErrorDetail>;
  "wasmoffice-before-leave": CustomEvent<WasmOfficeBeforeLeaveDetail>;
  "wasmoffice-import": CustomEvent<WasmOfficeImportDetail>;
}

export interface WasmOfficeEditorProps extends WasmOfficeEditorAttributes {
  document?: ElementDocumentInput | undefined;
  resources?: EditorResourceInput | undefined;
  plugins?: ElementPluginsInput | undefined;
  recovery?: RecoveryScope | undefined;
  onSave?: ((document: SavedDocument) => Promise<void> | void) | undefined;
  onError?: ((error: unknown) => void) | undefined;
  onReady?: ((instance: WasmOfficeEditorElementBase) => void) | undefined;
  onChange?: ((snapshot: ElementSnapshot) => void) | undefined;
  onImport?: ((notice: ExternalImportNotice) => void) | undefined;
  onCreateEditableCopy?: CreateEditableCopyHandler | undefined;
  showImportNotice?: boolean | undefined;
}
