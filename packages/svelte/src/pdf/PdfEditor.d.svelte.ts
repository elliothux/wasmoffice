import type { Component } from "svelte";
import type { PdfEditorProps } from "./index.js";

declare const PdfEditor: Component<
  PdfEditorProps,
  Record<string, never>,
  "editor"
>;
export default PdfEditor;
