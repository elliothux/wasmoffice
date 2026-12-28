import { openCredentials } from "./recovery-credentials.js";
import { unpackCheckpoint } from "./recovery-checkpoint.js";
import {
  fingerprint,
  journalBytes,
  journalEntries,
  recoveryError,
  retainedJournalBytes,
  samePoint,
  validPoint,
  type JournalEntry,
  type JournalHead,
  type RecoveryOperation,
} from "./recovery-storage.js";
import { validateReplayUdfInputs, type UdfReplayInput } from "./udf-runtime.js";
import { isFontControlOp, type RecoveryPoint } from "./protocol.js";

/** Confirmed journal entry carrying optional bounded UDF inputs and collaboration linkage metadata. */
export interface ReplayableJournalEntry extends JournalEntry {
  readonly replayUdfInputs?: readonly UdfReplayInput[] | undefined;
  readonly txId?: string | undefined;
  readonly collaborationGeneration?: string | undefined;
}

/** Optional collaboration transaction linkage attached atomically to a journal entry. */
export interface JournalCollaborationLinkage {
  readonly txId?: string | undefined;
  readonly collaborationGeneration?: string | undefined;
}

const MAX_COLLAB_TOKEN_LENGTH = 128;
const COLLAB_TOKEN_PATTERN = /^[A-Za-z0-9._:-]+$/;

function isValidCollaborationToken(value: unknown): value is string {
  return (
    typeof value === "string" &&
    value.length >= 1 &&
    value.length <= MAX_COLLAB_TOKEN_LENGTH &&
    COLLAB_TOKEN_PATTERN.test(value)
  );
}

const sourceOperations = new Set([
  "openDocx",
  "openDocxFile",
  "createDocx",
  "importDocxMarkup",
  "openXlsx",
  "openXlsxFile",
  "createXlsx",
  "importXlsxDelimited",
  "openPptx",
  "openPptxFile",
  "createPptx",
  "openPdf",
  "openPdfFile",
  "createPdf",
]);

export function isSource(command: RecoveryOperation): boolean {
  return sourceOperations.has(command.operation);
}

const reads =
  /^(?:query|default|fileBudget|rangeStats|pdfFileBudget|pdfRangeStats|save|export|convert|copy|search|find|hit|selectionGeometry|preview|prepare|rasterHeader|decode|image|mediaBytes|objectFragment|tableFragment|bodyFragment|viewport|thumbnail|textPdf|metadataPdf|navigationPdf|annotationDetails|annotationThread|fieldDesign|budget|editState$)/;
const readOnlyOperations = new Set([
  "attachSceneRaster",
  "auditDocx",
  "auditPdf",
  "auditPptx",
  "auditXlsx",
  "bodyPageField",
  "captureDrawingXlsx",
  "captureFormat",
  "captureXlsxCells",
  "captureXlsxFormat",
  "caret",
  "chartSeriesAtXlsx",
  "charts",
  "clipboard",
  "closeDocxDiff",
  "closePptxDiff",
  "closeXlsxDiff",
  "comments",
  "compareDocx",
  "comparePptx",
  "compareXlsx",
  "compileDocxTemplate",
  "compilePdfTemplate",
  "compilePptxTemplate",
  "compileXlsxTemplate",
  "consolidationXlsx",
  "contentControls",
  "documentProtection",
  "docxCharts",
  "docxComments",
  "docxContentControls",
  "docxDiffGeometry",
  "docxIndexes",
  "docxMathExpressions",
  "docxMathFractions",
  "docxMathScripts",
  "docxNotes",
  "docxOverview",
  "docxPageGeometryIndex",
  "docxPictures",
  "docxReviewView",
  "docxRevisionGeometry",
  "docxRevisions",
  "docxRuler",
  "docxSelectionView",
  "docxShapes",
  "docxSources",
  "docxTableFormula",
  "docxTableOfContents",
  "docxThemeColors",
  "docxThemeFonts",
  "docxTracking",
  "drawingFragmentImageXlsx",
  "drawingImage",
  "duplicatesXlsx",
  "extractDocxBlocks",
  "extractDocxText",
  "extractPdfBlocks",
  "extractPdfDocumentText",
  "extractPdfPages",
  "extractPdfSignatureMaterial",
  "extractPdfText",
  "extractPptxBlocks",
  "extractXlsxBlocks",
  "extractXlsxRows",
  "fillPreviewXlsx",
  "flow",
  "followPptxHyperlink",
  "formulaAssistXlsx",
  "generateDocxTemplate",
  "generatePdfTemplate",
  "generatePptxTemplate",
  "generateXlsxTemplate",
  "getDocxDiffPage",
  "getPptxDiffPage",
  "getXlsxCell",
  "getXlsxChart",
  "getXlsxDiffPage",
  "indexes",
  "inspectDocxFull",
  "inspectPdfFull",
  "inspectPdfSignatures",
  "inspectPptxFull",
  "inspectPptxSlides",
  "inspectXlsxFull",
  "layout",
  "layoutPptx",
  "layoutShowPptx",
  "listCatalog",
  "listDocxCustomObjects",
  "listPdfCustomObjects",
  "listPptxCustomObjects",
  "listXlsxCustomObjects",
  "listXlsxFunctions",
  "lists",
  "markupImages",
  "mathExpressions",
  "mathFractions",
  "mathScripts",
  "mediaSpanPptx",
  "navigateComment",
  "navigateDocx",
  "navigatePptx",
  "noteNumbering",
  "notes",
  "numberFormatSamplesXlsx",
  "outlineDocx",
  "outlinePdf",
  "outlinePptx",
  "outlineXlsx",
  "overview",
  "pageSetup",
  "paintSceneRaster",
  "pdfAnnotation",
  "pdfAnnotationThread",
  "pdfFieldDesign",
  "pdfMetadata",
  "pdfNavigation",
  "pdfObjects",
  "pdfPageGeometryIndex",
  "pictureResourceXlsx",
  "pictures",
  "picturesXlsx",
  "pivotPreviewXlsx",
  "pivotsXlsx",
  "pptxPageGeometryIndex",
  "pptxPinnedImages",
  "presentDocx",
  "presentPptx",
  "printLayoutPptx",
  "printXlsx",
  "readDocxScope",
  "readPdfScope",
  "readPptxScope",
  "readXlsxScope",
  "readerMetricsXlsx",
  "releasePdfView",
  "releaseSceneRaster",
  "renderDocxTarget",
  "renderPdfPage",
  "renderPdfTarget",
  "renderPptxTarget",
  "renderXlsxTarget",
  "reviewView",
  "revisionGeometry",
  "revisions",
  "ruler",
  "runningArea",
  "selectedPdfRange",
  "selectedPdfText",
  "selectedText",
  "selectionPptx",
  "selectionXlsx",
  "shape",
  "shapes",
  "shapesXlsx",
  "slicersXlsx",
  "sources",
  "splitPdfFiles",
  "styleCatalog",
  "styles",
  "subtotalsXlsx",
  "tableClipboard",
  "tableFormula",
  "tableOfContents",
  "textColumnsXlsx",
  "themeColors",
  "themeFonts",
  "threadsXlsx",
  "timelinesXlsx",
  "tracking",
  "validateDocxProofingSuggestions",
  "viewportXlsx",
  "watermark",
  "xlsxPageGeometryIndex",
]);
const contextOperations = new Set([
  "beginComposition",
  "beginGoalSeekXlsx",
  "beginGuidePptx",
  "beginPptx",
  "beginTableDividerPptx",
  "cancelComposition",
  "cancelPptx",
  "navigateXlsx",
  "selectAllDocx",
  "selectDocx",
  "selectDrawingXlsx",
  "selectPdf",
  "selectPdfRange",
  "selectPptx",
  "selectXlsx",
  "setReviewView",
  "setTracking",
]);
const transient = new Set(["updateComposition", "previewTableDividerPptx"]);
const batchOperations = new Set([
  "executeBatchDocx",
  "executeBatchXlsx",
  "executeBatchPptx",
  "executeBatchPdf",
]);
const udfReplayOperations = new Set(["replaceXlsx", "recalculateXlsx"]);
const udfTransientOperations = new Set([
  "resumeXlsxUdfCalculation",
  "cancelXlsxUdfCalculation",
]);

function unwrapCommand(command: RecoveryOperation): RecoveryOperation {
  if (
    command.operation === "dispatchFrame" &&
    "command" in command &&
    isCommand(command.command)
  ) {
    return command.command;
  }
  return command;
}

/** Returns true when a command accepts deterministic `replayUdfInputs` on crash replay. */
export function supportsUdfReplay(command: RecoveryOperation): boolean {
  return udfReplayOperations.has(unwrapCommand(command).operation);
}

/** Attaches validated `replayUdfInputs` onto `replaceXlsx` or `recalculateXlsx` (unwrapping `dispatchFrame`). */
export function attachReplayUdfInputs<T extends RecoveryOperation>(
  command: T,
  replayUdfInputs: readonly UdfReplayInput[] | undefined,
): T {
  if (!replayUdfInputs || replayUdfInputs.length === 0) return command;
  if (!supportsUdfReplay(command)) {
    throw recoveryError(
      `UDF replay inputs are not supported for ${command.operation}`,
    );
  }
  const validated = validateReplayUdfInputs(replayUdfInputs);
  if (
    command.operation === "dispatchFrame" &&
    "command" in command &&
    isCommand(command.command)
  ) {
    return Object.assign({}, command, {
      command: Object.assign({}, command.command, {
        replayUdfInputs: validated,
      }),
    });
  }
  return Object.assign({}, command, { replayUdfInputs: validated });
}

/** Builds a replay command from a confirmed journal entry without invoking external UDF evaluators. */
export function resolveReplayCommand<T extends RecoveryOperation>(
  entry: ReplayableJournalEntry,
): T {
  if (entry.replayUdfInputs && entry.replayUdfInputs.length > 0) {
    return attachReplayUdfInputs(entry.command as T, entry.replayUdfInputs);
  }
  const inner = unwrapCommand(entry.command) as Record<string, unknown>;
  if ("replayUdfInputs" in inner && inner["replayUdfInputs"] !== undefined) {
    validateReplayUdfInputs(inner["replayUdfInputs"]);
  }
  return entry.command as T;
}

/** Constructs the fingerprinted payload for a confirmed journal entry with optional UDF replay and collaboration linkage metadata. */
export function createReplayableJournalPayload<T extends RecoveryOperation>(
  before: RecoveryPoint,
  after: RecoveryPoint,
  clock: string,
  command: T,
  replayUdfInputs?: readonly UdfReplayInput[] | undefined,
  collaboration?: JournalCollaborationLinkage | undefined,
): Omit<ReplayableJournalEntry, "digest" | "bytes"> {
  const txId = collaboration?.txId;
  const collaborationGeneration = collaboration?.collaborationGeneration;
  if (txId !== undefined && !isValidCollaborationToken(txId)) {
    throw recoveryError("Recovery journal collaboration txId is invalid");
  }
  if (
    collaborationGeneration !== undefined &&
    !isValidCollaborationToken(collaborationGeneration)
  ) {
    throw recoveryError("Recovery journal collaboration generation is invalid");
  }
  const collabFields = {
    ...(txId !== undefined ? { txId } : {}),
    ...(collaborationGeneration !== undefined
      ? { collaborationGeneration }
      : {}),
  };
  if (!replayUdfInputs || replayUdfInputs.length === 0) {
    return { before, after, clock, command, ...collabFields };
  }
  if (!supportsUdfReplay(command)) {
    throw recoveryError(
      `UDF replay inputs cannot be recorded for ${command.operation}`,
    );
  }
  const validated = validateReplayUdfInputs(replayUdfInputs);
  return {
    before,
    after,
    clock,
    command: attachReplayUdfInputs(command, validated),
    replayUdfInputs: validated,
    ...collabFields,
  };
}

/** Removes ephemeral in-memory `candidateId` from cloned `executeBatch*` commands before journaling so fresh-Worker replay succeeds. */
export function stripEphemeralJournalFields<T extends object>(command: T): T {
  const rec = command as Record<string, unknown>;
  const op = rec["operation"];
  if (typeof op === "string" && batchOperations.has(op)) {
    if (!("candidateId" in rec)) return command;
    const copy: Record<string, unknown> = { ...rec };
    delete copy["candidateId"];
    return copy as T;
  }
  if (op === "dispatchFrame" && isCommand(rec["command"])) {
    const inner = rec["command"] as Record<string, unknown>;
    const stripped = stripEphemeralJournalFields(inner);
    if (stripped === inner) return command;
    return { ...rec, command: stripped } as T;
  }
  return command;
}

export function recoveryMode(
  command: RecoveryOperation,
): "skip" | "context" | "edit" {
  const { operation } = command;
  if (
    operation === "dispatchFrame" &&
    "command" in command &&
    isCommand(command.command)
  )
    return recoveryMode(command.command);
  if (
    operation === "font" ||
    isFontControlOp(operation) ||
    transient.has(operation) ||
    udfTransientOperations.has(operation)
  )
    return "skip";
  if (batchOperations.has(operation)) {
    return "dryRun" in command && command.dryRun === true ? "skip" : "edit";
  }
  if (
    operation === "docxInk" &&
    "action" in command &&
    command.action === "preview"
  )
    return "skip";
  if (
    operation === "replacePptx" &&
    "candidateId" in command &&
    command.candidateId !== undefined
  )
    return "skip";
  if (
    operation === "drawingGesture" &&
    "change" in command &&
    command.change &&
    typeof command.change === "object" &&
    "action" in command.change
  ) {
    if (command.change.action === "update") return "skip";
    if (command.change.action === "begin" || command.change.action === "cancel")
      return "context";
  }
  if (
    (operation === "drawingGestureXlsx" ||
      operation === "slicerGestureXlsx" ||
      operation === "timelineGestureXlsx") &&
    "gesture" in command &&
    command.gesture &&
    typeof command.gesture === "object" &&
    "commit" in command.gesture &&
    command.gesture.commit === false
  )
    return "skip";
  if (contextOperations.has(operation)) return "context";
  if (readOnlyOperations.has(operation) || reads.test(operation)) return "skip";
  return "edit";
}

export function isCommand(value: unknown): value is RecoveryOperation {
  return (
    !!value &&
    typeof value === "object" &&
    "operation" in value &&
    typeof value.operation === "string" &&
    value.operation.length <= 80
  );
}

export function validClock(value: unknown): value is string {
  return (
    typeof value === "string" &&
    /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z$/.test(value)
  );
}

export async function readJournal(
  raw: { head: unknown; entries: unknown[]; checkpoint: unknown },
  binding: string,
) {
  const { head } = raw;
  if (head === undefined && raw.entries.length === 0) return undefined;
  if (
    !validHead(head) ||
    head.binding !== binding ||
    head.tail.sequence > journalEntries ||
    retainedJournalBytes(head) > journalBytes ||
    raw.entries.length !==
      head.tail.sequence - (head.checkpoint?.sequence ?? head.origin.sequence)
  )
    throw recoveryError(
      "Recovery journal does not match this document or engine",
    );
  let point = head.origin;
  let saved =
    head.savedSequence === point.sequence &&
    head.savedRevision === point.revision;
  let bytes = 0;
  const entries: JournalEntry[] = [];
  const prefix = head.checkpoint
    ? await unpackCheckpoint(
        raw.checkpoint,
        head.checkpoint.digest,
        head.checkpoint.sequence,
      )
    : undefined;
  if (prefix && prefix.bytes !== head.checkpoint?.encodedBytes)
    throw recoveryError("Recovery checkpoint resource size does not match");
  for (const record of [...(prefix?.entries ?? []), ...raw.entries]) {
    const entry = await openCredentials(record);
    if (
      !validEntry(entry) ||
      !samePoint(entry.before, point) ||
      entry.after.sequence !== point.sequence + 1 ||
      entry.after.revision < point.revision ||
      isSource(entry.command) ||
      recoveryMode(entry.command) === "skip"
    )
      throw recoveryError("Recovery journal command sequence is invalid");
    const { digest, bytes: size, ...data } = entry;
    bytes += size;
    if (
      entry.after.sequence === head.checkpoint?.sequence &&
      bytes !== head.checkpoint.commandBytes
    )
      throw recoveryError("Recovery checkpoint command size does not match");
    const identity = await fingerprint(data);
    if (identity.digest !== digest || identity.bytes !== size)
      throw recoveryError(
        "Recovery journal command failed integrity validation",
      );
    point = entry.after;
    if (
      point.sequence === head.savedSequence &&
      point.revision === head.savedRevision
    )
      saved = true;
    entries.push(entry);
  }
  if (!samePoint(point, head.tail) || bytes !== head.bytes || !saved)
    throw recoveryError("Recovery checkpoint does not match the journal");
  return { head, entries };
}

function boundedNumber(value: unknown, max: number): value is number {
  return (
    typeof value === "number" &&
    Number.isSafeInteger(value) &&
    value >= 0 &&
    value <= max
  );
}

function validHead(value: unknown): value is JournalHead {
  return (
    !!value &&
    typeof value === "object" &&
    "binding" in value &&
    typeof value.binding === "string" &&
    "origin" in value &&
    validPoint(value.origin) &&
    value.origin.sequence === 0 &&
    "tail" in value &&
    validPoint(value.tail) &&
    "pending" in value &&
    typeof value.pending === "boolean" &&
    "savedRevision" in value &&
    boundedNumber(value.savedRevision, value.tail.revision) &&
    "savedContentRevision" in value &&
    boundedNumber(value.savedContentRevision, value.tail.revision) &&
    "savedSequence" in value &&
    boundedNumber(value.savedSequence, value.tail.sequence) &&
    "version" in value &&
    boundedNumber(value.version, Number.MAX_SAFE_INTEGER - 1) &&
    "bytes" in value &&
    boundedNumber(value.bytes, journalBytes * journalEntries) &&
    (!("checkpoint" in value) ||
      validCheckpoint(value.checkpoint, value.savedSequence, value.bytes))
  );
}

function validCheckpoint(
  value: unknown,
  saved: number,
  bytes: number,
): value is NonNullable<JournalHead["checkpoint"]> {
  return (
    !!value &&
    typeof value === "object" &&
    "sequence" in value &&
    boundedNumber(value.sequence, saved) &&
    value.sequence > 0 &&
    "digest" in value &&
    typeof value.digest === "string" &&
    "encodedBytes" in value &&
    boundedNumber(value.encodedBytes, journalBytes) &&
    "commandBytes" in value &&
    boundedNumber(value.commandBytes, bytes)
  );
}

function validReplayUdfAttachment(
  entry: Record<string, unknown>,
  command: RecoveryOperation,
): boolean {
  const hasEntryInputs =
    "replayUdfInputs" in entry && entry["replayUdfInputs"] !== undefined;
  const inner = unwrapCommand(command) as Record<string, unknown>;
  const hasCommandInputs =
    "replayUdfInputs" in inner && inner["replayUdfInputs"] !== undefined;
  if (!hasEntryInputs && !hasCommandInputs) return true;
  if (!supportsUdfReplay(command)) return false;
  try {
    if (hasEntryInputs) validateReplayUdfInputs(entry["replayUdfInputs"]);
    if (hasCommandInputs) validateReplayUdfInputs(inner["replayUdfInputs"]);
  } catch {
    return false;
  }
  return true;
}

function validCollaborationAttachment(entry: Record<string, unknown>): boolean {
  if ("txId" in entry && entry["txId"] !== undefined) {
    if (!isValidCollaborationToken(entry["txId"])) return false;
  }
  if (
    "collaborationGeneration" in entry &&
    entry["collaborationGeneration"] !== undefined
  ) {
    if (!isValidCollaborationToken(entry["collaborationGeneration"]))
      return false;
  }
  return true;
}

function validFontSnapshotAttachment(entry: Record<string, unknown>): boolean {
  if ("fontSnapshotId" in entry && entry["fontSnapshotId"] !== undefined) {
    return (
      typeof entry["fontSnapshotId"] === "string" &&
      entry["fontSnapshotId"].length >= 1 &&
      entry["fontSnapshotId"].length <= 128
    );
  }
  return true;
}

function validEntry(value: unknown): value is ReplayableJournalEntry {
  return (
    !!value &&
    typeof value === "object" &&
    "before" in value &&
    validPoint(value.before) &&
    "after" in value &&
    validPoint(value.after) &&
    "clock" in value &&
    validClock(value.clock) &&
    "command" in value &&
    isCommand(value.command) &&
    "digest" in value &&
    typeof value.digest === "string" &&
    "bytes" in value &&
    boundedNumber(value.bytes, journalBytes) &&
    validReplayUdfAttachment(value as Record<string, unknown>, value.command) &&
    validCollaborationAttachment(value as Record<string, unknown>) &&
    validFontSnapshotAttachment(value as Record<string, unknown>)
  );
}
