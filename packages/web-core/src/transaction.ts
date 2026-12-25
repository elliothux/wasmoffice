import { DocumentError } from "@wasmoffice/wasm";
import {
  maxPackedAttachments,
  packIndexedAttachments,
} from "@wasmoffice/wasm/abi/attachment-pack";
import { unpackIndexedAttachments } from "./candidate-cache.js";
import type { RequestOptions } from "./protocol.js";

export {
  CandidateCommandCache,
  DEFAULT_MAX_CACHED_ATTACHMENT_BYTES,
  DEFAULT_MAX_PREPARED_CANDIDATES,
  bytesEqual,
  canonicalJson,
  unpackIndexedAttachments,
  type PreparedCandidateEntry,
} from "./candidate-cache.js";

export type TransactionFormat = "docx" | "xlsx" | "pptx" | "pdf";

export type DocxBatchOperation =
  | "selectDocx"
  | "replaceRange"
  | "insertText"
  | "deleteSelection"
  | "formatCharacter"
  | "formatParagraph"
  | "setStyle"
  | "setList"
  | "setHyperlink"
  | "replaceMatches"
  | "insertTable"
  | "editTableCell";

export type XlsxBatchOperation =
  | "setXlsxCell"
  | "clearXlsxCells"
  | "formatXlsxCells"
  | "setXlsxNumberFormat"
  | "setXlsxBorders"
  | "mergeXlsxCells"
  | "unmergeXlsxCells"
  | "setXlsxRowHeight"
  | "setXlsxColumnWidth"
  | "insertXlsxRows"
  | "deleteXlsxRows"
  | "insertXlsxColumns"
  | "deleteXlsxColumns"
  | "setXlsxNote"
  | "setXlsxHyperlink"
  | "setXlsxValidation";

export type PptxBatchOperation =
  | "selectPptx"
  | "editPptxText"
  | "formatPptxText"
  | "formatPptxParagraph"
  | "editPptxObjects"
  | "editPptxSlides";

export type PdfBatchOperation =
  | "addPdfAnnotation"
  | "updatePdfAnnotation"
  | "deletePdfAnnotation"
  | "setPdfFieldValue"
  | "setPdfCheckbox"
  | "rotatePdfPages"
  | "reorderPdfPages"
  | "deletePdfPages";

export type BatchOperationName =
  | DocxBatchOperation
  | XlsxBatchOperation
  | PptxBatchOperation
  | PdfBatchOperation;

export type BatchCommand = Readonly<Record<string, unknown>>;

export type TransactionWireOperation =
  | "executeBatchDocx"
  | "executeBatchXlsx"
  | "executeBatchPptx"
  | "executeBatchPdf";

export interface TransactionBatchError {
  readonly stepIndex: number;
  readonly operation: string;
  readonly code: string;
  readonly message: string;
  readonly part: string;
  readonly offset: number;
}

export interface TransactionResult {
  readonly committed: boolean;
  readonly dryRun: boolean;
  readonly changed: boolean;
  readonly revision: number;
  readonly contentRevision: number;
  readonly appliedSteps: number;
  readonly summary: unknown;
  readonly state: unknown;
  readonly error?: TransactionBatchError;
}

export interface TransactionPreview {
  readonly format: TransactionFormat;
  readonly label: string;
  readonly candidateId: string | undefined;
  readonly summary: unknown;
  readonly changed: boolean;
  readonly appliedSteps: number;
  readonly revision: number;
  readonly contentRevision: number;
  readonly error: TransactionBatchError | undefined;
  readonly commands: readonly BatchCommand[];
  readonly attachments: readonly Uint8Array[];
  readonly profile?: Readonly<Record<string, string>> | undefined;
  readonly trackingAuthor?: string | undefined;
  readonly trackingDate?: string | undefined;
}

export interface TransactionWireCommand {
  readonly operation: TransactionWireOperation;
  readonly revision: number;
  readonly label: string;
  readonly commands: readonly BatchCommand[];
  readonly profile?: Readonly<Record<string, string>>;
  readonly attachments?: Uint8Array;
  readonly dryRun?: boolean;
  readonly candidateId?: string;
  readonly trackingAuthor?: string | undefined;
  readonly trackingDate?: string | undefined;
}

export interface SessionTransactionOptions {
  readonly revision?: number;
  readonly profile?: Readonly<Record<string, string>>;
  readonly requestOptions?: RequestOptions;
  readonly trackingAuthor?: string | undefined;
  readonly trackingDate?: string | undefined;
}

export interface TransactionCommitMeta {
  readonly label: string;
  readonly format: TransactionFormat;
}

export interface TransactionOptions {
  readonly format: TransactionFormat;
  readonly revision: number | (() => number | Promise<number>);
  readonly profile?: Readonly<Record<string, string>>;
  readonly execute: (
    command: TransactionWireCommand,
    requestOptions?: RequestOptions,
  ) => Promise<unknown>;
  readonly requestOptions?: RequestOptions;
  readonly trackingAuthor?: string | undefined;
  readonly trackingDate?: string | undefined;
  readonly isReplaying?: () => boolean;
  readonly onBeforeCommand?: (
    command: TransactionWireCommand,
  ) => TransactionWireCommand | Promise<TransactionWireCommand>;
  readonly onCommit?: (
    result: TransactionResult,
    meta: TransactionCommitMeta,
  ) => void;
}

export interface BatchFormatLimits {
  readonly maxCommands: number;
  readonly maxLabelUnits: number;
  readonly maxAttachments: number;
  readonly operationKey: "op" | "operation";
  readonly wireOperation: TransactionWireOperation;
  readonly supportsProfile: boolean;
}

/** Matches per-format allowlists in `modules/formats/src/{docx,xlsx,pptx,pdf}/batch*.mbt`. */
export const BATCH_OPERATION_ALLOWLISTS: Readonly<
  Record<TransactionFormat, ReadonlySet<string>>
> = Object.freeze({
  docx: new Set<DocxBatchOperation>([
    "selectDocx",
    "replaceRange",
    "insertText",
    "deleteSelection",
    "formatCharacter",
    "formatParagraph",
    "setStyle",
    "setList",
    "setHyperlink",
    "replaceMatches",
    "insertTable",
    "editTableCell",
  ]),
  xlsx: new Set<XlsxBatchOperation>([
    "setXlsxCell",
    "clearXlsxCells",
    "formatXlsxCells",
    "setXlsxNumberFormat",
    "setXlsxBorders",
    "mergeXlsxCells",
    "unmergeXlsxCells",
    "setXlsxRowHeight",
    "setXlsxColumnWidth",
    "insertXlsxRows",
    "deleteXlsxRows",
    "insertXlsxColumns",
    "deleteXlsxColumns",
    "setXlsxNote",
    "setXlsxHyperlink",
    "setXlsxValidation",
  ]),
  pptx: new Set<PptxBatchOperation>([
    "selectPptx",
    "editPptxText",
    "formatPptxText",
    "formatPptxParagraph",
    "editPptxObjects",
    "editPptxSlides",
  ]),
  pdf: new Set<PdfBatchOperation>([
    "addPdfAnnotation",
    "updatePdfAnnotation",
    "deletePdfAnnotation",
    "setPdfFieldValue",
    "setPdfCheckbox",
    "rotatePdfPages",
    "reorderPdfPages",
    "deletePdfPages",
  ]),
});

export const BATCH_LIMITS: Readonly<
  Record<TransactionFormat, BatchFormatLimits>
> = Object.freeze({
  docx: Object.freeze({
    maxCommands: 64,
    maxLabelUnits: 256,
    maxAttachments: maxPackedAttachments,
    operationKey: "op",
    wireOperation: "executeBatchDocx",
    supportsProfile: true,
  }),
  xlsx: Object.freeze({
    maxCommands: 64,
    maxLabelUnits: 256,
    maxAttachments: maxPackedAttachments,
    operationKey: "operation",
    wireOperation: "executeBatchXlsx",
    supportsProfile: false,
  }),
  pptx: Object.freeze({
    maxCommands: 1024,
    maxLabelUnits: 256,
    maxAttachments: maxPackedAttachments,
    operationKey: "operation",
    wireOperation: "executeBatchPptx",
    supportsProfile: true,
  }),
  pdf: Object.freeze({
    maxCommands: 64,
    maxLabelUnits: 256,
    maxAttachments: 16,
    operationKey: "operation",
    wireOperation: "executeBatchPdf",
    supportsProfile: false,
  }),
});

const FORBIDDEN_BATCH_OP_PATTERN =
  /^(?:executeBatch|save|export|undo|redo|open|create)/;
const FORBIDDEN_PPTX_OBJECT_ACTIONS = new Set([
  "insertExternalMedia",
  "fillExternalMedia",
  "insertMedia",
  "fillMedia",
]);

function isRecord(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

function fail(
  code: string,
  message: string,
  part = "",
  offset = -1,
): DocumentError {
  return new DocumentError(code, message, part, offset);
}

function validateLabel(format: TransactionFormat, label: string): void {
  const maxUnits = BATCH_LIMITS[format].maxLabelUnits;
  if (typeof label !== "string")
    throw fail(
      "invalid-operation",
      "Transaction label must be a string",
      "label",
      0,
    );
  if (label.length > maxUnits)
    throw fail(
      "limit-exceeded",
      `Transaction label exceeds ${maxUnits} UTF-16 units`,
      "label",
      0,
    );
}

function validateRevision(revision: number): number {
  if (!Number.isSafeInteger(revision) || revision < 0) {
    throw fail(
      "invalid-operation",
      "Transaction revision must be a non-negative integer",
      "revision",
      0,
    );
  }
  return revision;
}

async function resolveRevision(
  revision: number | (() => number | Promise<number>),
): Promise<number> {
  return validateRevision(
    typeof revision === "function" ? await revision() : revision,
  );
}

function validateCommandsList(
  format: TransactionFormat,
  rawCommands: readonly unknown[],
): readonly BatchCommand[] {
  const limits = BATCH_LIMITS[format];
  if (rawCommands.length === 0)
    throw fail(
      "invalid-operation",
      "Transaction requires at least one command",
      "commands",
      0,
    );
  if (rawCommands.length > limits.maxCommands) {
    throw fail(
      "limit-exceeded",
      `${format.toUpperCase()} transaction exceeds ${limits.maxCommands} commands`,
      "commands",
      0,
    );
  }
  return rawCommands.map((step, index) => {
    try {
      return assertAllowedBatchCommand(format, step);
    } catch (error) {
      if (error instanceof DocumentError)
        throw fail(error.code, error.message, `commands[${index}]`, index);
      throw error;
    }
  });
}

/** Returns true when `operation` is explicitly allowlisted for batch execution in `format`. */
export function isAllowedBatchOperation(
  format: TransactionFormat,
  operation: string,
): boolean {
  return (
    operation.length > 0 &&
    !FORBIDDEN_BATCH_OP_PATTERN.test(operation) &&
    BATCH_OPERATION_ALLOWLISTS[format].has(operation)
  );
}

/** Extracts and verifies the format-specific operation discriminator (`op` for DOCX, `operation` otherwise). */
export function extractCommandOperation(
  format: TransactionFormat,
  command: BatchCommand,
): string {
  const key = BATCH_LIMITS[format].operationKey;
  const raw = command[key];
  if (typeof raw === "string" && raw.length > 0) return raw;
  const alternate = key === "op" ? command["operation"] : command["op"];
  if (typeof alternate === "string" && alternate.length > 0) {
    if (FORBIDDEN_BATCH_OP_PATTERN.test(alternate)) {
      throw fail(
        "forbidden-operation",
        `Operation "${alternate}" is forbidden inside a ${format} transaction`,
        key,
        0,
      );
    }
    throw fail(
      "invalid-operation",
      `${format.toUpperCase()} transaction commands require a non-empty "${key}" field`,
      key,
      0,
    );
  }
  throw fail(
    "invalid-operation",
    `Transaction command requires a non-empty "${key}" string`,
    key,
    0,
  );
}

/** Validates a single batch command against the format allowlist and returns an isolated clone. */
export function assertAllowedBatchCommand(
  format: TransactionFormat,
  command: unknown,
): BatchCommand {
  if (!isRecord(command))
    throw fail(
      "invalid-operation",
      "Transaction command must be a plain object",
    );
  const key = BATCH_LIMITS[format].operationKey;
  const operation = extractCommandOperation(format, command);
  if (FORBIDDEN_BATCH_OP_PATTERN.test(operation)) {
    throw fail(
      "forbidden-operation",
      `Operation "${operation}" is forbidden inside a ${format} transaction`,
      key,
      0,
    );
  }
  if (!BATCH_OPERATION_ALLOWLISTS[format].has(operation)) {
    throw fail(
      "forbidden-operation",
      `Operation "${operation}" is not allowed inside a ${format} transaction`,
      key,
      0,
    );
  }
  if (
    format === "pptx" &&
    operation === "editPptxObjects" &&
    isRecord(command["change"])
  ) {
    const action = command["change"]["action"];
    if (
      typeof action === "string" &&
      FORBIDDEN_PPTX_OBJECT_ACTIONS.has(action)
    ) {
      throw fail(
        "forbidden-operation",
        `Object action "${action}" is forbidden inside a pptx transaction`,
        "change.action",
        0,
      );
    }
  }
  try {
    return Object.freeze(structuredClone(command));
  } catch {
    throw fail(
      "invalid-operation",
      "Transaction command must be structured-cloneable",
    );
  }
}

/** Validates a wire `executeBatch*` payload (including after plugin `beforeCommand` rewrites). */
export function assertValidBatchWireCommand(
  format: TransactionFormat,
  value: unknown,
): TransactionWireCommand {
  if (!isRecord(value))
    throw fail(
      "invalid-operation",
      "Batch wire command must be a plain object",
    );
  const limits = BATCH_LIMITS[format];
  if (value["operation"] !== limits.wireOperation) {
    throw fail(
      "forbidden-operation",
      `Expected wire operation "${limits.wireOperation}"`,
      "operation",
      0,
    );
  }
  const rawRevision = value["revision"];
  if (typeof rawRevision !== "number") {
    throw fail(
      "invalid-operation",
      "Transaction revision must be a non-negative integer",
      "revision",
      0,
    );
  }
  const revision = validateRevision(rawRevision);
  const label = value["label"];
  if (typeof label !== "string")
    throw fail(
      "invalid-operation",
      "Transaction label must be a string",
      "label",
      0,
    );
  validateLabel(format, label);
  const rawCommands = value["commands"];
  if (!Array.isArray(rawCommands))
    throw fail(
      "invalid-operation",
      "Batch commands must be an array",
      "commands",
      0,
    );
  const commands = validateCommandsList(format, rawCommands);
  const dryRun = value["dryRun"];
  if (dryRun !== undefined && typeof dryRun !== "boolean") {
    throw fail(
      "invalid-operation",
      "Batch dryRun flag must be a boolean",
      "dryRun",
      0,
    );
  }
  const candidateId = value["candidateId"];
  if (
    candidateId !== undefined &&
    (typeof candidateId !== "string" || candidateId.length === 0)
  ) {
    throw fail(
      "invalid-operation",
      "Batch candidateId must be a non-empty string",
      "candidateId",
      0,
    );
  }
  if (dryRun === true && candidateId !== undefined) {
    throw fail(
      "invalid-operation",
      "candidateId cannot be combined with dryRun",
      "candidateId",
      0,
    );
  }
  const attachments = value["attachments"];
  if (attachments !== undefined && !(attachments instanceof Uint8Array)) {
    throw fail(
      "invalid-operation",
      "Batch attachments must be a packed Uint8Array",
      "attachments",
      0,
    );
  }
  let profile: Readonly<Record<string, string>> | undefined;
  if (value["profile"] !== undefined) {
    if (!isRecord(value["profile"]))
      throw fail(
        "invalid-operation",
        "Batch profile must be a string record",
        "profile",
        0,
      );
    const copy: Record<string, string> = {};
    for (const [k, v] of Object.entries(value["profile"])) {
      if (typeof v !== "string")
        throw fail(
          "invalid-operation",
          `Batch profile value for "${k}" must be a string`,
          "profile",
          0,
        );
      copy[k] = v;
    }
    profile = Object.freeze(copy);
  }
  const trackingAuthor = value["trackingAuthor"];
  if (
    trackingAuthor !== undefined &&
    (typeof trackingAuthor !== "string" || trackingAuthor.length === 0)
  ) {
    throw fail(
      "invalid-operation",
      "Batch trackingAuthor must be a non-empty string",
      "trackingAuthor",
      0,
    );
  }
  const trackingDate = value["trackingDate"];
  if (
    trackingDate !== undefined &&
    (typeof trackingDate !== "string" || trackingDate.length === 0)
  ) {
    throw fail(
      "invalid-operation",
      "Batch trackingDate must be a non-empty string",
      "trackingDate",
      0,
    );
  }
  return {
    operation: limits.wireOperation,
    revision,
    label,
    commands,
    ...(limits.supportsProfile && profile !== undefined ? { profile } : {}),
    ...(attachments !== undefined ? { attachments } : {}),
    ...(dryRun !== undefined ? { dryRun } : {}),
    ...(candidateId !== undefined ? { candidateId } : {}),
    ...(format === "docx" && trackingAuthor !== undefined
      ? { trackingAuthor }
      : {}),
    ...(format === "docx" && trackingDate !== undefined
      ? { trackingDate }
      : {}),
  };
}

function normalizeStepError(value: unknown): TransactionBatchError | undefined {
  if (!isRecord(value)) return undefined;
  return {
    stepIndex: typeof value["stepIndex"] === "number" ? value["stepIndex"] : -1,
    operation: typeof value["operation"] === "string" ? value["operation"] : "",
    code: typeof value["code"] === "string" ? value["code"] : "unknown",
    message:
      typeof value["message"] === "string" ? value["message"] : "Batch failed",
    part: typeof value["part"] === "string" ? value["part"] : "",
    offset: typeof value["offset"] === "number" ? value["offset"] : -1,
  };
}

function normalizeBatchResult(raw: unknown): {
  result: TransactionResult;
  candidateId: string | undefined;
} {
  if (!isRecord(raw))
    throw fail("invalid-operation", "Worker returned an invalid batch result");
  const revision =
    typeof raw["revision"] === "number" && Number.isSafeInteger(raw["revision"])
      ? raw["revision"]
      : -1;
  if (revision < 0)
    throw fail(
      "invalid-operation",
      "Worker returned a batch result with an invalid revision",
    );
  const contentRevision =
    typeof raw["contentRevision"] === "number" &&
    Number.isSafeInteger(raw["contentRevision"])
      ? raw["contentRevision"]
      : revision;
  const error = normalizeStepError(raw["error"]);
  const candidateId =
    typeof raw["candidateId"] === "string" && raw["candidateId"].length > 0
      ? raw["candidateId"]
      : undefined;
  return {
    candidateId,
    result: {
      committed: raw["committed"] === true,
      dryRun: raw["dryRun"] === true,
      changed: raw["changed"] === true,
      revision,
      contentRevision,
      appliedSteps:
        typeof raw["appliedSteps"] === "number" ? raw["appliedSteps"] : 0,
      summary: raw["summary"],
      state: raw["state"],
      ...(error !== undefined ? { error } : {}),
    },
  };
}

/** Collects allowlisted atomic edit steps and binary attachments before dispatch. */
export class TransactionBuilder {
  private readonly items: BatchCommand[] = [];
  private readonly blobs: Uint8Array[] = [];

  constructor(readonly format: TransactionFormat) {}

  get commands(): readonly BatchCommand[] {
    return Object.freeze([...this.items]);
  }

  get attachments(): readonly Uint8Array[] {
    return Object.freeze([...this.blobs]);
  }

  /** Stages a binary attachment copy and returns its 0-based packed index. */
  addAttachment(bytes: Uint8Array): number {
    if (!(bytes instanceof Uint8Array)) {
      throw fail(
        "invalid-operation",
        "Transaction attachment must be a Uint8Array",
        "attachments",
        this.blobs.length,
      );
    }
    const maxAttachments = BATCH_LIMITS[this.format].maxAttachments;
    if (this.blobs.length >= maxAttachments) {
      throw fail(
        "limit-exceeded",
        `${this.format.toUpperCase()} transaction exceeds ${maxAttachments} attachments`,
        "attachments",
        this.blobs.length,
      );
    }
    const index = this.blobs.length;
    this.blobs.push(Uint8Array.from(bytes));
    return index;
  }

  /** Validates and appends a single allowlisted command (and optional attachment). */
  add(command: BatchCommand, attachment?: Uint8Array): this {
    const limits = BATCH_LIMITS[this.format];
    if (this.items.length >= limits.maxCommands) {
      throw fail(
        "limit-exceeded",
        `${this.format.toUpperCase()} transaction exceeds ${limits.maxCommands} commands`,
        "commands",
        this.items.length,
      );
    }
    const validated = assertAllowedBatchCommand(this.format, command);
    if (attachment !== undefined) this.addAttachment(attachment);
    this.items.push(validated);
    return this;
  }
}

function buildWireCommand(
  options: TransactionOptions,
  revision: number,
  label: string,
  commands: readonly BatchCommand[],
  attachments: readonly Uint8Array[],
  dryRun: boolean,
  candidateId?: string,
  trackingAuthor?: string,
  trackingDate?: string,
  profile: Readonly<Record<string, string>> | undefined = options.profile,
): TransactionWireCommand {
  const limits = BATCH_LIMITS[options.format];
  const packed = packIndexedAttachments(attachments, limits.maxAttachments);
  const author = trackingAuthor ?? options.trackingAuthor;
  const date = trackingDate ?? options.trackingDate;
  return {
    operation: limits.wireOperation,
    revision,
    label,
    commands,
    ...(limits.supportsProfile && profile !== undefined
      ? { profile: { ...profile } }
      : {}),
    ...(packed.byteLength > 0 ? { attachments: packed } : {}),
    dryRun,
    ...(candidateId !== undefined ? { candidateId } : {}),
    ...(options.format === "docx" && author !== undefined
      ? { trackingAuthor: author }
      : {}),
    ...(options.format === "docx" && date !== undefined
      ? { trackingDate: date }
      : {}),
  };
}

async function applyBeforeHook(
  options: TransactionOptions,
  wire: TransactionWireCommand,
): Promise<TransactionWireCommand> {
  if (!options.onBeforeCommand || options.isReplaying?.() === true) return wire;
  const validated = assertValidBatchWireCommand(
    options.format,
    await options.onBeforeCommand(wire),
  );
  if (validated.dryRun !== wire.dryRun)
    throw fail(
      "forbidden-operation",
      "Plugin rewrite cannot change transaction dryRun mode",
      "dryRun",
      0,
    );
  if (validated.candidateId !== wire.candidateId)
    throw fail(
      "forbidden-operation",
      "Plugin rewrite cannot alter transaction candidateId",
      "candidateId",
      0,
    );
  if (validated.revision !== wire.revision)
    throw fail(
      "forbidden-operation",
      "Plugin rewrite cannot alter transaction base revision",
      "revision",
      0,
    );
  return validated;
}

function collectTransaction(
  format: TransactionFormat,
  label: string,
  fn: (tx: TransactionBuilder) => void,
): TransactionBuilder {
  validateLabel(format, label);
  const tx = new TransactionBuilder(format);
  fn(tx);
  if (tx.commands.length === 0)
    throw fail(
      "invalid-operation",
      "Transaction requires at least one command",
      "commands",
      0,
    );
  return tx;
}

function notifyCommit(
  options: TransactionOptions,
  result: TransactionResult,
  label: string,
): void {
  if (
    result.committed &&
    !result.dryRun &&
    result.changed &&
    options.isReplaying?.() !== true
  ) {
    options.onCommit?.(result, { label, format: options.format });
  }
}

/** Collects, validates, packs, and atomically commits a single batch transaction. */
export async function runTransaction(
  options: TransactionOptions,
  label: string,
  fn: (tx: TransactionBuilder) => void,
): Promise<TransactionResult> {
  const tx = collectTransaction(options.format, label, fn);
  const revision = await resolveRevision(options.revision);
  const effective = await applyBeforeHook(
    options,
    buildWireCommand(
      options,
      revision,
      label,
      tx.commands,
      tx.attachments,
      false,
    ),
  );
  const { result } = normalizeBatchResult(
    await options.execute(effective, options.requestOptions),
  );
  notifyCommit(options, result, label);
  return result;
}

/** Collects and dry-runs a batch transaction without advancing revision or history. */
export async function previewTransaction(
  options: TransactionOptions,
  label: string,
  fn: (tx: TransactionBuilder) => void,
): Promise<TransactionPreview> {
  const tx = collectTransaction(options.format, label, fn);
  const revision = await resolveRevision(options.revision);
  const initial = buildWireCommand(
    options,
    revision,
    label,
    tx.commands,
    tx.attachments,
    true,
  );
  const effective = await applyBeforeHook(options, initial);
  const effectiveAttachments =
    effective.attachments === initial.attachments
      ? Object.freeze(tx.attachments.map((bytes) => Uint8Array.from(bytes)))
      : unpackIndexedAttachments(
          effective.attachments,
          BATCH_LIMITS[options.format].maxAttachments,
        );
  const { result, candidateId } = normalizeBatchResult(
    await options.execute(effective, options.requestOptions),
  );
  const limits = BATCH_LIMITS[options.format];
  return {
    format: options.format,
    label: effective.label,
    candidateId,
    summary: result.summary,
    changed: result.changed,
    appliedSteps: result.appliedSteps,
    revision: result.revision,
    contentRevision: result.contentRevision,
    error: result.error,
    commands: effective.commands,
    attachments: effectiveAttachments,
    ...(limits.supportsProfile && effective.profile !== undefined
      ? { profile: Object.freeze({ ...effective.profile }) }
      : {}),
    ...(effective.trackingAuthor !== undefined
      ? { trackingAuthor: effective.trackingAuthor }
      : {}),
    ...(effective.trackingDate !== undefined
      ? { trackingDate: effective.trackingDate }
      : {}),
  };
}

/**
 * Commits a previously previewed candidate using its exact prepared effective
 * commands and attachments without re-invoking plugin `onBeforeCommand` hooks.
 */
export async function commitPreview(
  options: TransactionOptions,
  preview: TransactionPreview,
): Promise<TransactionResult> {
  if (preview.format !== options.format) {
    throw fail(
      "invalid-operation",
      `Preview format "${preview.format}" does not match session format "${options.format}"`,
      "format",
      0,
    );
  }
  validateLabel(options.format, preview.label);
  validateRevision(preview.revision);
  if (preview.error !== undefined) {
    throw fail(
      preview.error.code || "invalid-operation",
      preview.error.message || "Cannot commit a failed transaction preview",
      preview.error.part,
      preview.error.offset,
    );
  }
  const commands = validateCommandsList(options.format, preview.commands);
  if (preview.changed && !preview.candidateId) {
    throw fail(
      "stale-candidate",
      "Transaction preview is missing candidateId; preview again",
      "candidateId",
      0,
    );
  }
  const currentRevision = await resolveRevision(options.revision);
  if (currentRevision !== preview.revision) {
    throw fail(
      "stale-revision",
      `Document revision changed (expected ${preview.revision}, got ${currentRevision}); preview again`,
      "revision",
      0,
    );
  }
  const effective = buildWireCommand(
    options,
    preview.revision,
    preview.label,
    commands,
    preview.attachments,
    false,
    preview.candidateId,
    preview.trackingAuthor,
    preview.trackingDate,
    preview.profile,
  );
  const { result } = normalizeBatchResult(
    await options.execute(effective, options.requestOptions),
  );
  notifyCommit(options, result, preview.label);
  return result;
}
