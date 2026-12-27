import type { WasmOfficeEditorProps } from "./framework-types.js";

export {
  DEFAULT_TAG_NAME,
  WasmOfficeEditorElement,
  registerWasmOfficeEditor,
} from "./index.js";
export type { WasmOfficeEditorProps } from "./framework-types.js";

declare module "solid-js" {
  namespace JSX {
    interface IntrinsicElements {
      "wasmoffice-editor": WasmOfficeEditorProps & {
        class?: string | undefined;
        style?: string | Record<string, string | number> | undefined;
        "prop:document"?: WasmOfficeEditorProps["document"];
        "prop:resources"?: WasmOfficeEditorProps["resources"];
        "prop:plugins"?: WasmOfficeEditorProps["plugins"];
        "prop:recovery"?: WasmOfficeEditorProps["recovery"];
        "prop:onSave"?: WasmOfficeEditorProps["onSave"];
        "prop:onError"?: WasmOfficeEditorProps["onError"];
        "prop:onReady"?: WasmOfficeEditorProps["onReady"];
        "prop:onChange"?: WasmOfficeEditorProps["onChange"];
      };
    }
  }
}
