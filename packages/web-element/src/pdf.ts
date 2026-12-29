import { WasmOfficeEditorElementBase } from "./element-base.js";
import { mountPdfAdapter } from "./loader-pdf.js";
import type {
  EditorFormat,
  MountAdapterOptions,
  MountedAdapter,
} from "./types.js";

export const PDF_TAG_NAME = "wasmoffice-pdf-editor";

/**
 * PDF-only `<wasmoffice-pdf-editor>` Custom Element.
 * Bundles and loads only PDF runtime modules (zero DOCX/XLSX/PPTX code).
 */
export class WasmOfficePdfEditorElement extends WasmOfficeEditorElementBase {
  protected override defaultFormat(): EditorFormat {
    return "pdf";
  }

  protected override lockedFormat(): EditorFormat {
    return "pdf";
  }

  protected override loadAdapter(
    options: MountAdapterOptions,
  ): Promise<MountedAdapter> {
    return mountPdfAdapter(options);
  }
}

export function registerPdfEditor(
  tagName: string = PDF_TAG_NAME,
): typeof WasmOfficePdfEditorElement {
  if (typeof customElements !== "undefined" && !customElements.get(tagName)) {
    customElements.define(tagName, WasmOfficePdfEditorElement);
  }
  return WasmOfficePdfEditorElement;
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
    "wasmoffice-pdf-editor": WasmOfficePdfEditorElement;
  }
}
