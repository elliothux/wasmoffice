import type { Component } from "svelte";
import type { OfficeViewerProps } from "./index.js";

declare const OfficeViewer: Component<
  OfficeViewerProps,
  Record<string, never>,
  "viewer"
>;
export default OfficeViewer;
