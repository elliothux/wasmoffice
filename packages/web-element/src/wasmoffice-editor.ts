import { WasmOfficeEditorElementBase } from "./element-base.js";
import { mountFormatAdapter } from "./format-loader.js";
import type { MountAdapterOptions, MountedAdapter } from "./types.js";

export const DEFAULT_TAG_NAME = "wasmoffice-editor";

/**
 * Multi-format `<wasmoffice-editor>` Custom Element.
 * Loads only the active format module dynamically on mount.
 */
export class WasmOfficeEditorElement extends WasmOfficeEditorElementBase {
  protected override loadAdapter(
    options: MountAdapterOptions,
  ): Promise<MountedAdapter> {
    return mountFormatAdapter(options);
  }
}

export function registerWasmOfficeEditor(
  tagName: string = DEFAULT_TAG_NAME,
): typeof WasmOfficeEditorElement {
  if (typeof customElements !== "undefined" && !customElements.get(tagName)) {
    customElements.define(tagName, WasmOfficeEditorElement);
  }
  return WasmOfficeEditorElement;
}

declare global {
  interface HTMLElementTagNameMap {
    "wasmoffice-editor": WasmOfficeEditorElement;
  }
}
