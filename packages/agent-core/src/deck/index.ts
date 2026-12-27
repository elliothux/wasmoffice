/**
 * P39.3 Deck workflow barrel exports: style presets, outline validation,
 * declarative page specs + SVG compiler, layout audit, redaction guards,
 * PPTX command compilation, and multi-page session manager.
 */

export {
  BUNDLED_FONTS,
  DECK_STYLE_PRESETS,
  DEFAULT_DECK_SIZE_PX,
  MAX_TEXT_PT,
  PX_TO_PT,
  containsCjk,
  contrastRatio,
  parseHexColor,
  resolveDeckStyle,
  resolveFontFamily,
  type DeckBoxStroke,
  type DeckBoxStyle,
  type DeckGradient,
  type DeckGradientStop,
  type DeckMargins,
  type DeckStyle,
  type DeckTextAlign,
  type DeckTextStyle,
  type ParsedHexColor,
} from "./style.js";

export {
  LAYOUT_ARCHETYPE_BY_ID,
  LAYOUT_ARCHETYPES,
  PLACEHOLDER_COPY_RE,
  findPlaceholderMatches,
  validateDeckOutline,
  type DeckOutline,
  type DeckOutlineIssue,
  type DeckOutlinePage,
  type DeckOutlineValidationResult,
  type DeckPageType,
  type LayoutArchetype,
} from "./outline.js";

export {
  compileSvgToPageSpec,
  resolvePageSpec,
  type DeckChartElement,
  type DeckChartKind,
  type DeckChartSeries,
  type DeckContainerElement,
  type DeckCustomPathCommand,
  type DeckCustomShapeElement,
  type DeckElement,
  type DeckImageElement,
  type DeckInsets,
  type DeckInsetsInput,
  type DeckPageSpec,
  type DeckParagraph,
  type DeckRole,
  type DeckShapeElement,
  type DeckTableCell,
  type DeckTableCellObject,
  type DeckTableElement,
  type DeckTextElement,
  type DeckTextRun,
  type DeckTransitionSpec,
  type ResolvePageSpecResult,
  type ResolvedBackground,
  type ResolvedChartElement,
  type ResolvedColor,
  type ResolvedCustomShapeElement,
  type ResolvedDeckElement,
  type ResolvedDeckPage,
  type ResolvedGradient,
  type ResolvedGradientStop,
  type ResolvedImageElement,
  type ResolvedParagraph,
  type ResolvedShapeElement,
  type ResolvedStroke,
  type ResolvedTableCell,
  type ResolvedTableElement,
  type ResolvedTextElement,
  type ResolvedTextRun,
} from "./spec.js";

export {
  auditDeckPage,
  type DeckAuditIssue,
  type DeckAuditResult,
  type DeckMeasuredElement,
  type DeckPageVisualMetrics,
} from "./audit.js";

export {
  DEFAULT_WITHHELD_PATTERNS,
  filterCropRect,
  screenshotAllowed,
  type CropRect,
  type ScreenshotGuardResult,
} from "./redaction.js";

export {
  compilePageToPptxCommands,
  type CompilePageOptions,
  type CompilePageResult,
  type PptxCommandDescriptor,
} from "./compiler.js";

export {
  DeckSessionManager,
  decodeBase64,
  encodeBase64,
  type DeckBuildResult,
  type DeckPageInput,
  type DeckPutPageResult,
  type DeckReplaceResult,
  type DeckSessionSnapshot,
  type DeckSessionStatus,
  type DeckStartResult,
  type DeckVisualSummary,
  type StoredDeckPage,
} from "./session.js";
