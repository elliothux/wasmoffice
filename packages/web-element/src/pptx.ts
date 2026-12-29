import { WasmOfficeEditorElementBase } from "./element-base.js";
import { mountPptxAdapter } from "./loader-pptx.js";
import type {
  EditorFormat,
  MountAdapterOptions,
  MountedAdapter,
} from "./types.js";

export const PPTX_TAG_NAME = "wasmoffice-pptx-editor";

/**
 * PPTX-only `<wasmoffice-pptx-editor>` Custom Element.
 * Bundles and loads only PPTX runtime modules (zero DOCX/XLSX/PDF code).
 */
export class WasmOfficePptxEditorElement extends WasmOfficeEditorElementBase {
  protected override defaultFormat(): EditorFormat {
    return "pptx";
  }

  protected override lockedFormat(): EditorFormat {
    return "pptx";
  }

  protected override loadAdapter(
    options: MountAdapterOptions,
  ): Promise<MountedAdapter> {
    return mountPptxAdapter(options);
  }
}

export function registerPptxEditor(
  tagName: string = PPTX_TAG_NAME,
): typeof WasmOfficePptxEditorElement {
  if (typeof customElements !== "undefined" && !customElements.get(tagName)) {
    customElements.define(tagName, WasmOfficePptxEditorElement);
  }
  return WasmOfficePptxEditorElement;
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
    "wasmoffice-pptx-editor": WasmOfficePptxEditorElement;
  }
}
