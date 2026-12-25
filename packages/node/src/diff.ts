import { DocumentError, inspectBytes } from "@wasmoffice/wasm";
import type {
  ProtocolDiffItem,
  ProtocolDiffPageResult,
} from "@wasmoffice/wasm/protocol-manifest";
import { loadNodeInspectHandle } from "./assets.js";
import type { Docx } from "./docx.js";
import {
  assertReaderVersionSnapshot,
  assertValidByteBudget,
  checkAborted,
  isRandomAccessReader,
  maxNodeByteBudget,
  prepareOpenInput,
  snapshotReaderVersion,
  wrapVersionedReader,
  type NodeCallOptions,
  type NodeFontSource,
  type NodeOpenInput,
} from "./io.js";
import {
  getSessionHandle,
  NodeSessionHandle,
  type TransactionPreview,
} from "./pool.js";
import type { Pptx } from "./pptx.js";
import type { Xlsx } from "./xlsx.js";

export type DiffFormat = "docx" | "xlsx" | "pptx";
export type DiffSession = Docx | Xlsx | Pptx;
export type DiffInput = NodeOpenInput | DiffSession;

export interface DiffBudgetOptions {
  readonly reviewView?: string | undefined;
  readonly maxBlocks?: number | undefined;
  readonly maxGapLcs?: number | undefined;
  readonly maxCells?: number | undefined;
  readonly sameOrigin?: boolean | undefined;
  readonly maxObjects?: number | undefined;
  readonly maxDiffs?: number | undefined;
}

export interface CompareDocumentsOptions
  extends DiffBudgetOptions, NodeCallOptions {
  readonly paginated?: boolean | undefined;
  readonly pageSize?: number | undefined;
  readonly maxBytes?: number | undefined;
  readonly fonts?: readonly NodeFontSource[] | undefined;
  readonly profile?: Readonly<Record<string, string>> | undefined;
  readonly password?: string | undefined;
  readonly date?: string | undefined;
}

export interface DiffCandidateOptions
  extends DiffBudgetOptions, NodeCallOptions {
  readonly paginated?: boolean | undefined;
  readonly pageSize?: number | undefined;
}

export interface DiffResult {
  readonly format: DiffFormat;
  readonly diffId: string;
  readonly total: number;
  readonly truncated: boolean;
  readonly unrefinedRanges: readonly unknown[];
  readonly leftRevision: number;
  readonly rightRevision: number;
  readonly items: readonly ProtocolDiffItem[];
}

export interface DiffHandle {
  readonly format: DiffFormat;
  readonly diffId: string;
  readonly total: number;
  readonly truncated: boolean;
  readonly unrefinedRanges: readonly unknown[];
  readonly leftRevision: number;
  readonly rightRevision: number;
  loadPage(
    offset: number,
    limit: number,
    options?: NodeCallOptions,
  ): Promise<ProtocolDiffPageResult>;
  close(): Promise<void>;
}

interface CompareSummaryWire {
  readonly diffId: string;
  readonly total: number;
  readonly truncated: boolean;
  readonly unrefinedRanges: readonly unknown[];
  readonly leftRevision: number;
  readonly rightRevision: number;
}

const defaultPageSize = 200;
const maxPageSize = 1000;

const diffOpsByFormat: Readonly<
  Record<
    DiffFormat,
    {
      readonly compare: string;
      readonly getPage: string;
      readonly close: string;
    }
  >
> = {
  docx: {
    compare: "compareDocx",
    getPage: "getDocxDiffPage",
    close: "closeDocxDiff",
  },
  xlsx: {
    compare: "compareXlsx",
    getPage: "getXlsxDiffPage",
    close: "closeXlsxDiff",
  },
  pptx: {
    compare: "comparePptx",
    getPage: "getPptxDiffPage",
    close: "closePptxDiff",
  },
};

function isDiffFormat(format: string): format is DiffFormat {
  return format === "docx" || format === "xlsx" || format === "pptx";
}

function isOpenSessionInput(value: unknown): value is DiffSession {
  return (
    typeof value === "object" &&
    value !== null &&
    getSessionHandle(value) !== undefined
  );
}

function checkPageSize(value: number | undefined): number {
  if (value === undefined) return defaultPageSize;
  if (!Number.isInteger(value) || value < 1 || value > maxPageSize) {
    throw new DocumentError(
      "invalid-operation",
      `pageSize must be an integer between 1 and ${maxPageSize}`,
      "",
      -1,
      "input",
    );
  }
  return value;
}

async function readDiffBytes(
  input: NodeOpenInput,
  maxBytes: number,
  signal?: AbortSignal,
): Promise<Uint8Array> {
  const readerSnapshot = isRandomAccessReader(input)
    ? snapshotReaderVersion(input)
    : undefined;
  const effectiveInput =
    readerSnapshot && isRandomAccessReader(input)
      ? wrapVersionedReader(input, readerSnapshot)
      : input;
  const prepared = await prepareOpenInput(effectiveInput, {
    forceBytes: true,
    maxBytes,
    ...(signal !== undefined ? { signal } : {}),
  });
  try {
    let bytes: Uint8Array;
    if (prepared.kind === "bytes") {
      bytes = Uint8Array.from(prepared.bytes!);
    } else {
      const reader = prepared.reader!;
      if (reader.size > maxBytes) {
        throw new DocumentError(
          "limit-exceeded",
          `Diff input exceeds maxBytes limit (${maxBytes} bytes)`,
          "",
          -1,
          "open",
        );
      }
      bytes = Uint8Array.from(await reader.read(0, reader.size, signal));
    }
    if (readerSnapshot && isRandomAccessReader(input)) {
      assertReaderVersionSnapshot(input, readerSnapshot);
    }
    return bytes;
  } finally {
    await prepared.cleanup?.();
  }
}

async function detectDiffFormat(
  bytes: Uint8Array,
  password: string | undefined,
  signal?: AbortSignal,
): Promise<DiffFormat> {
  const inspectHandle = await loadNodeInspectHandle();
  const report = await inspectBytes(
    inspectHandle,
    bytes,
    signal !== undefined ? { signal } : {},
  );
  if (
    report.status === "corrupt" ||
    report.status === "conflict" ||
    (report.status === "encrypted" && password === undefined)
  ) {
    const firstDiag = report.diagnostics[0];
    throw new DocumentError(
      report.status,
      firstDiag?.message ||
        `Cannot compare document (format: ${report.format}, status: ${report.status})`,
      firstDiag?.part ?? "",
      -1,
      "open",
    );
  }
  if (!isDiffFormat(report.format)) {
    throw new DocumentError(
      "unsupported-operation",
      `Document diff is not supported for format "${report.format}"`,
      "",
      -1,
      "input",
    );
  }
  return report.format;
}

function buildCompareCommand(
  format: DiffFormat,
  revision: number,
  source:
    | { readonly kind: "bytes"; readonly rightBytes: Uint8Array }
    | { readonly kind: "candidate"; readonly candidateId: string },
  options?: DiffBudgetOptions,
): Record<string, unknown> {
  const target =
    source.kind === "bytes"
      ? { rightBytes: source.rightBytes }
      : { candidateId: source.candidateId };
  if (format === "docx") {
    return {
      operation: diffOpsByFormat.docx.compare,
      revision,
      ...target,
      ...(options?.reviewView !== undefined
        ? { reviewView: options.reviewView }
        : {}),
      ...(options?.maxBlocks !== undefined
        ? { maxBlocks: options.maxBlocks }
        : {}),
      ...(options?.maxGapLcs !== undefined
        ? { maxGapLcs: options.maxGapLcs }
        : {}),
      ...(options?.maxDiffs !== undefined
        ? { maxDiffs: options.maxDiffs }
        : {}),
    };
  }
  if (format === "xlsx") {
    return {
      operation: diffOpsByFormat.xlsx.compare,
      revision,
      ...target,
      ...(options?.maxCells !== undefined
        ? { maxCells: options.maxCells }
        : {}),
      ...(options?.maxDiffs !== undefined
        ? { maxDiffs: options.maxDiffs }
        : {}),
    };
  }
  return {
    operation: diffOpsByFormat.pptx.compare,
    revision,
    ...target,
    ...(options?.sameOrigin !== undefined
      ? { sameOrigin: options.sameOrigin }
      : {}),
    ...(options?.maxObjects !== undefined
      ? { maxObjects: options.maxObjects }
      : {}),
    ...(options?.maxDiffs !== undefined ? { maxDiffs: options.maxDiffs } : {}),
  };
}

async function closeDiffSessionSafe(
  handle: NodeSessionHandle,
  format: DiffFormat,
  diffId: string,
): Promise<void> {
  if (!diffId || handle.isClosed) return;
  await handle
    .executeRaw({
      operation: diffOpsByFormat[format].close,
      diffId,
    })
    .catch(() => undefined);
}

function createDiffHandle(
  handle: NodeSessionHandle,
  format: DiffFormat,
  summary: CompareSummaryWire,
  ownsLeftHandle: boolean,
): DiffHandle {
  let closePromise: Promise<void> | undefined;
  return {
    format,
    diffId: summary.diffId,
    total: summary.total,
    truncated: summary.truncated,
    unrefinedRanges: summary.unrefinedRanges,
    leftRevision: summary.leftRevision,
    rightRevision: summary.rightRevision,
    async loadPage(
      offset: number,
      limit: number,
      options?: NodeCallOptions,
    ): Promise<ProtocolDiffPageResult> {
      if (closePromise !== undefined) {
        throw new DocumentError(
          "closed-session",
          "Diff handle is closed",
          "",
          -1,
          "input",
        );
      }
      if (!Number.isInteger(offset) || offset < 0) {
        throw new DocumentError(
          "invalid-operation",
          "Diff page offset must be a non-negative integer",
          "",
          -1,
          "input",
        );
      }
      if (!Number.isInteger(limit) || limit < 1 || limit > maxPageSize) {
        throw new DocumentError(
          "invalid-operation",
          `Diff page limit must be an integer between 1 and ${maxPageSize}`,
          "",
          -1,
          "input",
        );
      }
      if (summary.diffId === "") {
        return {
          diffId: "",
          total: 0,
          offset,
          limit,
          truncated: false,
          unrefinedRanges: [],
          leftRevision: summary.leftRevision,
          rightRevision: summary.rightRevision,
          items: [],
        };
      }
      return await handle.executeRaw<ProtocolDiffPageResult>(
        {
          operation: diffOpsByFormat[format].getPage,
          diffId: summary.diffId,
          offset,
          limit,
        },
        options,
      );
    },
    close(): Promise<void> {
      if (closePromise) return closePromise;
      closePromise = (async () => {
        try {
          await closeDiffSessionSafe(handle, format, summary.diffId);
        } finally {
          if (ownsLeftHandle) {
            await handle.close().catch(() => undefined);
          }
        }
      })();
      return closePromise;
    },
  };
}

async function finalizeDiff(
  handle: NodeSessionHandle,
  format: DiffFormat,
  summary: CompareSummaryWire,
  ownsLeftHandle: boolean,
  paginated: boolean,
  pageSize: number,
  signal?: AbortSignal,
): Promise<DiffResult | DiffHandle> {
  if (paginated) {
    return createDiffHandle(handle, format, summary, ownsLeftHandle);
  }
  try {
    const items: ProtocolDiffItem[] = [];
    let truncated = summary.truncated;
    let unrefinedRanges = summary.unrefinedRanges;
    let offset = 0;
    while (offset < summary.total) {
      checkAborted(signal);
      const limit = Math.min(pageSize, summary.total - offset);
      const page = await handle.executeRaw<ProtocolDiffPageResult>(
        {
          operation: diffOpsByFormat[format].getPage,
          diffId: summary.diffId,
          offset,
          limit,
        },
        ...(signal !== undefined ? [{ signal }] : []),
      );
      if (page.truncated) truncated = true;
      if (page.unrefinedRanges.length > 0 && unrefinedRanges.length === 0) {
        unrefinedRanges = page.unrefinedRanges;
      }
      if (page.items.length === 0) {
        throw new DocumentError(
          "invalid-operation",
          `Diff page at offset ${offset} returned no items before total ${summary.total}`,
          "",
          -1,
          "engine",
        );
      }
      for (const item of page.items) {
        items.push(item);
      }
      offset += page.items.length;
    }
    return {
      format,
      diffId: summary.diffId,
      total: summary.total,
      truncated,
      unrefinedRanges,
      leftRevision: summary.leftRevision,
      rightRevision: summary.rightRevision,
      items,
    };
  } finally {
    await closeDiffSessionSafe(handle, format, summary.diffId);
    if (ownsLeftHandle) {
      await handle.close().catch(() => undefined);
    }
  }
}

export function compareDocuments(
  left: DiffInput,
  right: NodeOpenInput,
  options: CompareDocumentsOptions & { readonly paginated: true },
): Promise<DiffHandle>;
export function compareDocuments(
  left: DiffInput,
  right: NodeOpenInput,
  options?: CompareDocumentsOptions & {
    readonly paginated?: false | undefined;
  },
): Promise<DiffResult>;
export async function compareDocuments(
  left: DiffInput,
  right: NodeOpenInput,
  options?: CompareDocumentsOptions,
): Promise<DiffResult | DiffHandle> {
  checkAborted(options?.signal);
  const pageSize = checkPageSize(options?.pageSize);
  const maxBytes =
    options?.maxBytes !== undefined
      ? assertValidByteBudget(options.maxBytes, "maxBytes")
      : maxNodeByteBudget;
  const rightBytes = await readDiffBytes(right, maxBytes, options?.signal);
  const rightFormat = await detectDiffFormat(
    rightBytes,
    options?.password,
    options?.signal,
  );

  let handle: NodeSessionHandle;
  let ownsLeftHandle = false;
  let format: DiffFormat;

  if (isOpenSessionInput(left)) {
    const existing = getSessionHandle(left);
    if (!existing) {
      throw new DocumentError(
        "invalid-operation",
        "Left document session is invalid",
        "",
        -1,
        "input",
      );
    }
    if (!isDiffFormat(existing.format)) {
      throw new DocumentError(
        "unsupported-operation",
        `Document diff is not supported for format "${existing.format}"`,
        "",
        -1,
        "input",
      );
    }
    if (existing.format !== rightFormat) {
      throw new DocumentError(
        "conflict",
        `Cannot compare ${existing.format} document against ${rightFormat} document`,
        "",
        -1,
        "input",
      );
    }
    handle = existing;
    format = existing.format;
  } else {
    const leftBytes = await readDiffBytes(left, maxBytes, options?.signal);
    const leftFormat = await detectDiffFormat(
      leftBytes,
      options?.password,
      options?.signal,
    );
    if (leftFormat !== rightFormat) {
      throw new DocumentError(
        "conflict",
        `Cannot compare ${leftFormat} document against ${rightFormat} document`,
        "",
        -1,
        "input",
      );
    }
    format = leftFormat;
    const opened = await NodeSessionHandle.open(format, leftBytes, {
      ...(options?.fonts !== undefined ? { fonts: options.fonts } : {}),
      ...(options?.profile !== undefined ? { profile: options.profile } : {}),
      ...(options?.password !== undefined
        ? { password: options.password }
        : {}),
      ...(options?.date !== undefined ? { date: options.date } : {}),
      ...(options?.signal !== undefined ? { signal: options.signal } : {}),
    });
    handle = opened.handle;
    ownsLeftHandle = true;
  }

  try {
    const summary = await handle.executeRaw<CompareSummaryWire>(
      buildCompareCommand(
        format,
        handle.revision,
        { kind: "bytes", rightBytes },
        options,
      ),
      ...(options?.signal !== undefined ? [{ signal: options.signal }] : []),
    );
    return await finalizeDiff(
      handle,
      format,
      summary,
      ownsLeftHandle,
      options?.paginated === true,
      pageSize,
      options?.signal,
    );
  } catch (error) {
    if (ownsLeftHandle) {
      await handle.close().catch(() => undefined);
    }
    throw error;
  }
}

export function diffCandidate(
  session: DiffSession,
  preview: TransactionPreview,
  options: DiffCandidateOptions & { readonly paginated: true },
): Promise<DiffHandle>;
export function diffCandidate(
  session: DiffSession,
  preview: TransactionPreview,
  options?: DiffCandidateOptions & { readonly paginated?: false | undefined },
): Promise<DiffResult>;
export async function diffCandidate(
  session: DiffSession,
  preview: TransactionPreview,
  options?: DiffCandidateOptions,
): Promise<DiffResult | DiffHandle> {
  checkAborted(options?.signal);
  const pageSize = checkPageSize(options?.pageSize);
  const handle = getSessionHandle(session);
  if (!handle) {
    throw new DocumentError(
      "invalid-operation",
      "Invalid document session",
      "",
      -1,
      "input",
    );
  }
  handle.assertOpen();
  if (!isDiffFormat(handle.format)) {
    throw new DocumentError(
      "unsupported-operation",
      `Document diff is not supported for format "${handle.format}"`,
      "",
      -1,
      "input",
    );
  }
  if (preview.format !== handle.format) {
    throw new DocumentError(
      "conflict",
      `Preview format "${preview.format}" does not match session format "${handle.format}"`,
      "",
      -1,
      "input",
    );
  }
  if (!preview.dryRun) {
    throw new DocumentError(
      "invalid-operation",
      "diffCandidate requires a dry-run TransactionPreview",
      "",
      -1,
      "input",
    );
  }
  if (preview.error) {
    throw new DocumentError(
      preview.error.code || "invalid-operation",
      `Cannot diff failed preview at step ${preview.error.stepIndex} (${preview.error.operation}): ${preview.error.message}`,
      preview.error.part,
      preview.error.offset,
      "engine",
    );
  }
  if (handle.revision !== preview.baseRevision) {
    throw new DocumentError(
      "stale-revision",
      "Document changed since preview; preview again",
      "",
      -1,
      "input",
    );
  }
  const format = handle.format;
  if (preview.candidateId === undefined) {
    if (preview.changed) {
      throw new DocumentError(
        "stale-candidate",
        "Preview candidate is missing; preview again",
        "",
        -1,
        "input",
      );
    }
    const emptySummary: CompareSummaryWire = {
      diffId: "",
      total: 0,
      truncated: false,
      unrefinedRanges: [],
      leftRevision: handle.revision,
      rightRevision: handle.revision,
    };
    if (options?.paginated === true) {
      return createDiffHandle(handle, format, emptySummary, false);
    }
    return {
      format,
      ...emptySummary,
      items: [],
    };
  }
  const summary = await handle.executeRaw<CompareSummaryWire>(
    buildCompareCommand(
      format,
      handle.revision,
      { kind: "candidate", candidateId: preview.candidateId },
      options,
    ),
    ...(options?.signal !== undefined ? [{ signal: options.signal }] : []),
  );
  return await finalizeDiff(
    handle,
    format,
    summary,
    false,
    options?.paginated === true,
    pageSize,
    options?.signal,
  );
}
