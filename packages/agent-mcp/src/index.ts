export {
  DEFAULT_MAX_FILE_BYTES,
  WorkspaceGuard,
  inferFormatFromPath,
  type WorkspaceDocumentInfo,
  type WorkspaceGuardOptions,
} from "./workspace.js";
export {
  defaultSkillsDir,
  loadSkillsFromDirectory,
  readSkillReference,
  type LoadedSkillFile,
  type LoadSkillsOptions,
  type LoadSkillsResult,
} from "./skills-fs.js";
export {
  createDocumentRuntime,
  type DocumentRuntime,
  type DocumentRuntimeOptions,
  type ManagedDeckState,
} from "./document-runtime.js";
export {
  buildDeckPptx,
  renderDeckSlides,
  renderPptxFileThumbnails,
  replaceDeckSlideInPptx,
  type DeckBuildArtifact,
  type RenderDeckOptions,
  type RenderedDeckSlide,
} from "./deck-pptx.js";
export { cropPngRgba } from "./png-crop.js";
export {
  ResourceLibrary,
  tintSvg,
  type ResourceFindOptions,
  type ResourceLibraryOptions,
  type ResourceMetadata,
  type ResourceReadResult,
  type ResourceRegistryId,
  type ResourceRegistrySummary,
} from "./resource-library.js";
export {
  detectSvgRasterizer,
  rasterizeSvgToPng,
  sanitizeSvgMarkup,
  type RasterizeSvgOptions,
} from "./svg-raster.js";
export {
  McpServer,
  type McpFraming,
  type McpServerOptions,
} from "./mcp-server.js";
export { runCli, type CliIo } from "./cli.js";
