import type { Component } from "svelte";
import type { XlsxEditorProps } from "./index.js";

declare const XlsxEditor: Component<
  XlsxEditorProps,
  Record<string, never>,
  "editor"
>;
export default XlsxEditor;
