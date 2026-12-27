import type { WasmOfficeEditorProps } from "./framework-types.js";

export {
  DEFAULT_TAG_NAME,
  WasmOfficeEditorElement,
  registerWasmOfficeEditor,
} from "./index.js";
export type { WasmOfficeEditorProps } from "./framework-types.js";

declare module "vue" {
  export interface GlobalComponents {
    "wasmoffice-editor": new () => {
      $props: WasmOfficeEditorProps;
    };
  }
}
