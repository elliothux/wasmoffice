import { WasmOfficeEditorElementBase } from "./element-base.js";
import { mountDocxAdapter } from "./loader-docx.js";
import type {
  EditorFormat,
  MountAdapterOptions,
  MountedAdapter,
} from "./types.js";

export const DOCX_TAG_NAME = "wasmoffice-docx-editor";

/**
 * DOCX-only `<wasmoffice-docx-editor>` Custom Element.
 * Bundles and loads only DOCX runtime modules (zero XLSX/PPTX/PDF code).
 */
export class WasmOfficeDocxEditorElement extends WasmOfficeEditorElementBase {
  protected override defaultFormat(): EditorFormat {
    return "docx";
  }

  protected override lockedFormat(): EditorFormat {
    return "docx";
  }

  protected override loadAdapter(
    options: MountAdapterOptions,
  ): Promise<MountedAdapter> {
    return mountDocxAdapter(options);
  }
}

export function registerDocxEditor(
  tagName: string = DOCX_TAG_NAME,
): typeof WasmOfficeDocxEditorElement {
  if (typeof customElements !== "undefined" && !customElements.get(tagName)) {
    customElements.define(tagName, WasmOfficeDocxEditorElement);
  }
  return WasmOfficeDocxEditorElement;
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
    "wasmoffice-docx-editor": WasmOfficeDocxEditorElement;
  }
}
