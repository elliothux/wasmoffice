export * from "./foundation.js";
export * from "./editor.js";
export { DocumentPreview } from "./preview.js";
export { PageCanvas } from "./page-canvas.js";
export { mountWebEditor } from "./web-mount.js";
export type { DocumentPageSettings } from "./document-page.js";
export type { DocumentContentControls } from "./document-review.js";
export {
  createDocxDiffController,
  type DocxCompareOptions,
  type DocxCompareTarget,
  type DocxDiffClient,
  type DocxDiffController,
  type DocxDiffGeometry,
  type DocxDiffHost,
  type DocxDiffItem,
  type DocxDiffState,
  type DocxDiffStatus,
} from "./document-diff.js";
