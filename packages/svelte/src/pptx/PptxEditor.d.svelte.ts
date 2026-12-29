import type { Component } from "svelte";
import type { PptxEditorProps } from "./index.js";

declare const PptxEditor: Component<
  PptxEditorProps,
  Record<string, never>,
  "editor"
>;
export default PptxEditor;
