import type { Component } from "svelte";
import type { OfficeEditorProps } from "./index.js";

declare const OfficeEditor: Component<
  OfficeEditorProps,
  Record<string, never>,
  "editor"
>;
export default OfficeEditor;
