import { WasmOfficeEditorElementBase } from "./element-base.js";
import { mountXlsxAdapter } from "./loader-xlsx.js";
import type {
  EditorFormat,
  MountAdapterOptions,
  MountedAdapter,
} from "./types.js";

export const XLSX_TAG_NAME = "wasmoffice-xlsx-editor";

/**
 * XLSX-only `<wasmoffice-xlsx-editor>` Custom Element.
 * Bundles and loads only XLSX runtime modules (zero DOCX/PPTX/PDF code).
 */
export class WasmOfficeXlsxEditorElement extends WasmOfficeEditorElementBase {
  protected override defaultFormat(): EditorFormat {
    return "xlsx";
  }

  protected override lockedFormat(): EditorFormat {
    return "xlsx";
  }

  protected override loadAdapter(
    options: MountAdapterOptions,
  ): Promise<MountedAdapter> {
    return mountXlsxAdapter(options);
  }
}

export function registerXlsxEditor(
  tagName: string = XLSX_TAG_NAME,
): typeof WasmOfficeXlsxEditorElement {
  if (typeof customElements !== "undefined" && !customElements.get(tagName)) {
    customElements.define(tagName, WasmOfficeXlsxEditorElement);
  }
  return WasmOfficeXlsxEditorElement;
}

export { WasmOfficeEditorElementBase } from "./element-base.js";
export type {
  CommandState,
  EditorCommandApi,
  EditorFormat,
  EditorMode,
  EditorOutput,
  EditorResourceInput,
  EditorSnapshot,
  ElementDocumentInput,
  ElementLocale,
  ElementPluginsInput,
  ElementSnapshot,
  ElementTheme,
  EngineMode,
  Locale,
  MountedSnapshot,
  ObservedAttribute,
  OfficeDocument,
  OpenDocumentOptions,
  ReactEditorPlugin,
  RecoveryScope,
  SavedDocument,
  SlotName,
  Theme,
  WasmOfficeBeforeLeaveDetail,
  WasmOfficeChangeDetail,
  WasmOfficeCommandDetail,
  WasmOfficeErrorDetail,
  WasmOfficeReadyDetail,
  WebHostPlugin,
} from "./types.js";
export {
  FORWARDED_CSS_VARS,
  OBSERVED_ATTRIBUTES,
  SLOT_NAMES,
} from "./types.js";

declare global {
  interface HTMLElementTagNameMap {
    "wasmoffice-xlsx-editor": WasmOfficeXlsxEditorElement;
  }
}
