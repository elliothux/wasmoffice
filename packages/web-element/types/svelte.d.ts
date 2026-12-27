import type {
  WasmOfficeEditorAttributes,
  WasmOfficeEditorEventMap,
} from "./framework-types.js";

export {
  DEFAULT_TAG_NAME,
  WasmOfficeEditorElement,
  registerWasmOfficeEditor,
} from "./index.js";
export type {
  WasmOfficeEditorAttributes,
  WasmOfficeEditorEventMap,
} from "./framework-types.js";

declare global {
  namespace svelteHTML {
    interface IntrinsicElements {
      "wasmoffice-editor": WasmOfficeEditorAttributes & {
        "on:wasmoffice-ready"?: (
          event: WasmOfficeEditorEventMap["wasmoffice-ready"],
        ) => void;
        "on:wasmoffice-change"?: (
          event: WasmOfficeEditorEventMap["wasmoffice-change"],
        ) => void;
        "on:wasmoffice-command"?: (
          event: WasmOfficeEditorEventMap["wasmoffice-command"],
        ) => void;
        "on:wasmoffice-error"?: (
          event: WasmOfficeEditorEventMap["wasmoffice-error"],
        ) => void;
        "on:wasmoffice-before-leave"?: (
          event: WasmOfficeEditorEventMap["wasmoffice-before-leave"],
        ) => void;
        onwasmofficeReady?: (
          event: WasmOfficeEditorEventMap["wasmoffice-ready"],
        ) => void;
      };
    }
  }
}
