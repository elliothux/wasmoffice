import type { Component } from "svelte";
import type { DocxEditorProps } from "./index.js";

declare const DocxEditor: Component<
  DocxEditorProps,
  Record<string, never>,
  "editor"
>;
export default DocxEditor;
