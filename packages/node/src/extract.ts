import {
  DocumentError,
  type DocumentViewPolicy,
  type DocxAnchor,
  type PdfAnchor,
  type PptxAnchor,
  type XlsxAnchor,
} from "@wasmoffice/wasm";
import type { OfficeFormat } from "@wasmoffice/wasm/assets";
import type {
  ProtocolExtractXlsxRowsResult,
  ProtocolSearchXlsxStructuredResult,
  ProtocolXlsxExtractedBlock,
} from "@wasmoffice/xlsx/core";
import type {
  ProtocolExtractPptxBlocksResult,
  ProtocolPptxAnchor,
  ProtocolSearchPptxStructuredResult,
} from "@wasmoffice/pptx/core";
import type {
  PdfExtractedLine,
  PdfQuery,
  ProtocolExtractPdfBlocksResult,
  ProtocolSearchPdfStructuredResult,
} from "@wasmoffice/pdf/core";
import { abortedError } from "./io.js";
import type { NodeSessionHandle } from "./pool.js";
import { closedSessionError } from "./pool-worker.js";
import type {
  DocxExtractedListMeta,
  DocxExtractedRun,
  DocxExtractedTableMeta,
  ExtractBlocksOptions,
  ExtractXlsxRowsOptions,
  ExtractedBlock,
  PdfExtractedBlockItem,
  SearchTextOptions,
  StructuredSearchHit,
  XlsxExtractedRowSegment,
  XlsxRowBatch,
} from "./extract-types.js";

export type {
  DocxExtractedBlock,
  DocxExtractedListMeta,
  DocxExtractedRun,
  DocxExtractedTableMeta,
  ExtractBlocksOptions,
  ExtractXlsxRowsOptions,
  ExtractedBlock,
  PdfExtractedBlockItem,
  PptxExtractedBlock,
  SearchTextOptions,
  StructuredSearchHit,
  XlsxExtractedBlock,
  XlsxExtractedRowSegment,
  XlsxRowBatch,
} from "./extract-types.js";

const maxExtractBatchSize = 256;
const maxExtractBytes = 1_048_576;
const maxSearchLimit = 1000;

interface RawDocxBlock {
  readonly kind: string;
  readonly story: string;
  readonly part: string;
  readonly path: readonly number[];
  readonly headingLevel?: number;
  readonly listMeta?: DocxExtractedListMeta;
  readonly tableMeta?: DocxExtractedTableMeta;
  readonly text: string;
  readonly runs: readonly DocxExtractedRun[];
  readonly altText?: string;
  readonly anchor: DocxAnchor;
}

interface RawDocxBlocksResult {
  readonly blocks: readonly RawDocxBlock[];
  readonly nextIndex: number;
  readonly done: boolean;
  readonly truncated: boolean;
  readonly endReason: string;
  readonly revision: number;
}

interface RawDocxSearchHit {
  readonly excerpt: string;
  readonly matchText: string;
  readonly anchor: DocxAnchor;
}

interface RawDocxSearchResult {
  readonly hits: readonly RawDocxSearchHit[];
  readonly truncated: boolean;
  readonly endReason: string;
  readonly revision: number;
}

interface RawXlsxBlocksResult {
  readonly blocks: readonly ProtocolXlsxExtractedBlock[];
  readonly nextSheetIndex: number | null;
  readonly nextRow: number | null;
  readonly nextCol: number | null;
  readonly done: boolean;
  readonly truncated: boolean;
  readonly endReason: string;
  readonly revision: number;
}

function invalidExtractOp(message: string): DocumentError {
  return new DocumentError("invalid-operation", message, "", -1, "input");
}

function validateSafeIntRange(
  value: number,
  min: number,
  max: number,
  label: string,
): number {
  if (!Number.isSafeInteger(value) || value < min || value > max) {
    throw invalidExtractOp(
      `${label} must be an integer between ${min} and ${max} (got ${value})`,
    );
  }
  return value;
}

function definedFields(obj: Record<string, unknown>): Record<string, unknown> {
  const out: Record<string, unknown> = {};
  for (const [k, v] of Object.entries(obj)) {
    if (v !== undefined) out[k] = v;
  }
  return out;
}

function buildViewPolicy(
  format: OfficeFormat,
  options?: ExtractBlocksOptions | SearchTextOptions,
): DocumentViewPolicy {
  if (!options) return {};
  const o = options as ExtractBlocksOptions;
  if (format === "docx") {
    return definedFields({
      includeHeadersFooters: o.includeHeadersFooters,
      includeFootnotes: o.includeFootnotes,
      includeComments: o.includeComments,
      includeDeleted: o.includeDeleted,
    }) as DocumentViewPolicy;
  }
  if (format === "xlsx") {
    return definedFields({
      includeHidden: o.allowHidden ?? o.includeHidden,
    }) as DocumentViewPolicy;
  }
  if (format === "pptx") {
    return definedFields({
      includeHidden: o.includeHidden,
      includeNotes: o.includeNotes,
      includeMaster: o.includeMaster,
    }) as DocumentViewPolicy;
  }
  return definedFields({
    includeHidden: o.includeHidden,
  }) as DocumentViewPolicy;
}

function makeLocationBase(
  handle: NodeSessionHandle,
  revision: number,
  viewPolicy: DocumentViewPolicy,
) {
  const scope =
    handle.contentVersion !== undefined && revision === handle.initialRevision
      ? ("document" as const)
      : ("session" as const);
  return {
    protocolVersion: 1 as const,
    scope,
    ...(scope === "document" && handle.contentVersion !== undefined
      ? { contentVersion: handle.contentVersion }
      : {}),
    sessionId: String(handle.sessionId),
    revision,
    viewPolicy,
  };
}

function normalizePptxAnchor(raw: ProtocolPptxAnchor): PptxAnchor {
  return {
    kind: raw.kind,
    slidePart: raw.slidePart,
    slideIndex: raw.slideIndex,
    objectPath: raw.objectPath,
    ...(raw.startUtf16 !== undefined ? { startUtf16: raw.startUtf16 } : {}),
    ...(raw.endUtf16 !== undefined ? { endUtf16: raw.endUtf16 } : {}),
  };
}

function createStreamController(
  handle: NodeSessionHandle,
  pinnedRevision: number,
  callerSignal?: AbortSignal,
) {
  const controller = new AbortController();
  let finished = false;
  const onAbort = () => controller.abort(callerSignal?.reason);
  if (callerSignal) {
    if (callerSignal.aborted) controller.abort(callerSignal.reason);
    else callerSignal.addEventListener("abort", onAbort, { once: true });
  }
  const cleanup = () => {
    finished = true;
    callerSignal?.removeEventListener("abort", onAbort);
  };
  const assertValid = () => {
    if (handle.isClosed) {
      cleanup();
      throw closedSessionError();
    }
    if (callerSignal?.aborted || controller.signal.aborted) {
      cleanup();
      throw abortedError();
    }
    if (handle.revision !== pinnedRevision) {
      cleanup();
      throw new DocumentError(
        "stale-session",
        "Document revision changed during streaming extraction",
        "",
        -1,
        "input",
      );
    }
  };
  const abortAndClose = () => {
    controller.abort(abortedError());
    cleanup();
  };
  return {
    signal: controller.signal,
    get finished() {
      return finished;
    },
    cleanup,
    assertValid,
    abortAndClose,
  };
}

/**
 * Pull-driven `AsyncIterable<ExtractedBlock>` across DOCX, XLSX, PPTX, or PDF.
 * Zero prefetch beyond the single active batch (`batchSize` in `1..=256`, `maxBytes` in `1..=1_048_576`).
 */
export function streamBlocks(
  handle: NodeSessionHandle,
  options?: ExtractBlocksOptions,
): AsyncIterable<ExtractedBlock> {
  const pinnedRevision = handle.revision;
  const guard = createStreamController(handle, pinnedRevision, options?.signal);
  const viewPolicy = buildViewPolicy(handle.format, options);

  let initialized = false;
  let batchSize = 64;
  let maxBytes = maxExtractBytes;
  let buffer: ExtractedBlock[] = [];
  let bufferPos = 0;
  let sourceDone = false;

  let docxIndex = 0;
  let xlsxSheetIdx = 0;
  let xlsxRow = 1;
  let xlsxCol = 1;
  let pptxSlide = 1;
  let pdfPage = 1;
  let pdfTotalPages = 0;

  const init = async () => {
    batchSize = validateSafeIntRange(
      options?.batchSize ?? 64,
      1,
      maxExtractBatchSize,
      "batchSize",
    );
    maxBytes = validateSafeIntRange(
      options?.maxBytes ?? maxExtractBytes,
      1,
      maxExtractBytes,
      "maxBytes",
    );
    if (handle.format === "docx") {
      docxIndex = validateSafeIntRange(
        options?.startIndex ?? 0,
        0,
        Number.MAX_SAFE_INTEGER,
        "startIndex",
      );
    } else if (handle.format === "xlsx") {
      xlsxSheetIdx = validateSafeIntRange(
        options?.startSheetIndex ?? 0,
        0,
        Number.MAX_SAFE_INTEGER,
        "startSheetIndex",
      );
      xlsxRow = validateSafeIntRange(
        options?.startRow ?? 1,
        1,
        1_048_576,
        "startRow",
      );
      xlsxCol = validateSafeIntRange(
        options?.startCol ?? 1,
        1,
        16_384,
        "startCol",
      );
    } else if (handle.format === "pptx") {
      pptxSlide = validateSafeIntRange(
        options?.startSlide ?? 1,
        1,
        Number.MAX_SAFE_INTEGER,
        "startSlide",
      );
    } else {
      pdfPage = validateSafeIntRange(
        options?.startPage ?? 1,
        1,
        Number.MAX_SAFE_INTEGER,
        "startPage",
      );
      const q = await handle.executeRaw<PdfQuery>(
        { operation: "queryPdf" },
        { signal: guard.signal },
      );
      guard.assertValid();
      pdfTotalPages = q.pages.length;
      if (pdfTotalPages === 0) {
        sourceDone = true;
      } else if (pdfPage > pdfTotalPages) {
        throw new DocumentError(
          "invalid-page",
          `PDF startPage ${pdfPage} is out of range 1..${pdfTotalPages}`,
          "",
          -1,
          "input",
        );
      }
    }
    initialized = true;
  };

  const pullNextBatch = async () => {
    buffer = [];
    bufferPos = 0;

    if (handle.format === "docx") {
      const res = await handle.executeRaw<RawDocxBlocksResult>(
        definedFields({
          operation: "extractDocxBlocks",
          startIndex: docxIndex,
          limit: batchSize,
          maxBytes,
          includeHeadersFooters: options?.includeHeadersFooters,
          includeFootnotes: options?.includeFootnotes,
          includeComments: options?.includeComments,
          includeDeleted: options?.includeDeleted,
        }),
        { signal: guard.signal },
      );
      guard.assertValid();
      const base = makeLocationBase(handle, res.revision, viewPolicy);
      for (const b of res.blocks) {
        buffer.push({
          format: "docx",
          kind: b.kind,
          story: b.story,
          part: b.part,
          path: b.path,
          ...(b.headingLevel !== undefined
            ? { headingLevel: b.headingLevel }
            : {}),
          ...(b.listMeta !== undefined ? { listMeta: b.listMeta } : {}),
          ...(b.tableMeta !== undefined ? { tableMeta: b.tableMeta } : {}),
          text: b.text,
          runs: b.runs,
          ...(b.altText !== undefined ? { altText: b.altText } : {}),
          location: { ...base, format: "docx", anchor: b.anchor },
        });
      }
      docxIndex = res.nextIndex;
      if (res.done) sourceDone = true;
      return;
    }

    if (handle.format === "xlsx") {
      const allowHidden = options?.allowHidden ?? options?.includeHidden;
      const res = await handle.executeRaw<RawXlsxBlocksResult>(
        definedFields({
          operation: "extractXlsxBlocks",
          startSheetIndex: xlsxSheetIdx,
          startRow: xlsxRow,
          startCol: xlsxCol,
          limit: batchSize,
          maxBytes,
          allowHidden,
        }),
        { signal: guard.signal },
      );
      guard.assertValid();
      const base = makeLocationBase(handle, res.revision, viewPolicy);
      for (const b of res.blocks) {
        const anchor: XlsxAnchor = {
          sheetId: b.location.sheetId,
          row: b.location.row,
          startCol: b.location.startCol,
          endCol: b.location.endCol,
          range: b.location.range,
        };
        buffer.push({
          format: "xlsx",
          kind: b.kind,
          sheetId: b.sheetId,
          sheetName: b.sheetName,
          sheetIndex: b.sheetIndex,
          row: b.row,
          segmentIndex: b.segmentIndex,
          hasMore: b.hasMore,
          startCol: b.startCol,
          endCol: b.endCol,
          text: b.text,
          cells: b.cells,
          location: { ...base, format: "xlsx", anchor },
        });
      }
      if (
        res.done ||
        res.nextSheetIndex === null ||
        res.nextRow === null ||
        res.nextCol === null
      ) {
        sourceDone = true;
      } else {
        xlsxSheetIdx = res.nextSheetIndex;
        xlsxRow = res.nextRow;
        xlsxCol = res.nextCol;
      }
      return;
    }

    if (handle.format === "pptx") {
      const res = await handle.executeRaw<ProtocolExtractPptxBlocksResult>(
        definedFields({
          operation: "extractPptxBlocks",
          startSlide: pptxSlide,
          limit: batchSize,
          maxBytes,
          includeHidden: options?.includeHidden,
          includeNotes: options?.includeNotes,
          includeMaster: options?.includeMaster,
        }),
        { signal: guard.signal },
      );
      guard.assertValid();
      const base = makeLocationBase(handle, res.revision, viewPolicy);
      for (const b of res.blocks) {
        buffer.push({
          format: "pptx",
          kind: b.kind,
          slideIndex: b.slideIndex,
          slidePart: b.slidePart,
          hidden: b.hidden,
          text: b.text,
          objects: b.objects,
          notes: b.notes,
          deduplicatedSources: b.deduplicatedSources,
          unknownObjects: b.unknownObjects,
          location: {
            ...base,
            format: "pptx",
            anchor: normalizePptxAnchor(b.location),
          },
        });
      }
      if (res.done || res.nextSlide === null) sourceDone = true;
      else pptxSlide = res.nextSlide;
      return;
    }

    const makePdfBlock = (
      res: ProtocolExtractPdfBlocksResult,
      base: ReturnType<typeof makeLocationBase>,
      id: string,
      kind: string,
      text: string,
      quad: readonly number[],
      lines: readonly PdfExtractedLine[],
      anchor: PdfAnchor,
    ): PdfExtractedBlockItem => ({
      format: "pdf",
      id,
      kind,
      page: res.page,
      pageId: res.pageId,
      width: res.width,
      height: res.height,
      cropBox: res.cropBox,
      rotation: res.rotation,
      displayMatrix: res.displayMatrix,
      text,
      quad,
      lines,
      reason: res.reason,
      uncertainColumns: res.uncertainColumns,
      diagnostics: res.diagnostics,
      textComplete: res.textComplete,
      displayComplete: res.displayComplete,
      location: { ...base, format: "pdf", anchor },
    });

    while (pdfPage <= pdfTotalPages && buffer.length === 0) {
      const res = await handle.executeRaw<ProtocolExtractPdfBlocksResult>(
        {
          operation: "extractPdfBlocks",
          page: pdfPage,
          ...(options?.includeHidden !== undefined
            ? { includeHidden: options.includeHidden }
            : {}),
        },
        { signal: guard.signal },
      );
      guard.assertValid();
      pdfPage += 1;
      const base = makeLocationBase(handle, res.revision, viewPolicy);
      res.blocks.forEach((b, blockIndex) => {
        buffer.push(
          makePdfBlock(res, base, b.id, b.kind, b.text, b.quad, b.lines, {
            part: `page:${res.page}`,
            page: res.page,
            pageId: res.pageId,
            blockId: b.id,
            blockIndex,
            startUtf16: 0,
            endUtf16: b.text.length,
          }),
        );
      });
      if (res.blocks.length === 0 && res.reason === "scanned-page") {
        buffer.push(
          makePdfBlock(
            res,
            base,
            `p${res.page}-scanned`,
            "scanned-page",
            "",
            [],
            [],
            { part: `page:${res.page}`, page: res.page, pageId: res.pageId },
          ),
        );
      }
    }
    if (pdfPage > pdfTotalPages) sourceDone = true;
  };

  return {
    [Symbol.asyncIterator](): AsyncIterator<ExtractedBlock> {
      return {
        async next(): Promise<IteratorResult<ExtractedBlock>> {
          if (guard.finished) return { value: undefined, done: true };
          guard.assertValid();
          if (!initialized) {
            await init();
            guard.assertValid();
          }
          while (bufferPos >= buffer.length && !sourceDone) {
            await pullNextBatch();
          }
          if (bufferPos < buffer.length) {
            const value = buffer[bufferPos++]!;
            if (bufferPos >= buffer.length && sourceDone) guard.cleanup();
            return { value, done: false };
          }
          guard.cleanup();
          return { value: undefined, done: true };
        },
        async return(): Promise<IteratorResult<ExtractedBlock>> {
          buffer = [];
          guard.abortAndClose();
          return { value: undefined, done: true };
        },
      };
    },
  };
}

/**
 * Pull-driven `AsyncIterable<XlsxRowBatch>` for bounded sparse or dense row streaming.
 */
export function streamXlsxRows(
  handle: NodeSessionHandle,
  options: ExtractXlsxRowsOptions,
): AsyncIterable<XlsxRowBatch> {
  const pinnedRevision = handle.revision;
  const guard = createStreamController(handle, pinnedRevision, options.signal);
  const viewPolicy: DocumentViewPolicy =
    options.allowHidden !== undefined
      ? { includeHidden: options.allowHidden }
      : {};

  let initialized = false;
  let sparse = true;
  let batchSize = maxExtractBatchSize;
  let maxBytes = maxExtractBytes;
  let nextRow = 1;
  let nextCol = 1;
  let done = false;

  const init = () => {
    if (handle.format !== "xlsx") {
      throw invalidExtractOp(
        `streamXlsxRows is only supported for xlsx sessions (got "${handle.format}")`,
      );
    }
    if (typeof options.sheetId !== "string" || options.sheetId.length === 0) {
      throw invalidExtractOp("streamXlsxRows requires a non-empty sheetId");
    }
    sparse = options.sparse ?? true;
    if (!sparse && (!options.range || options.range.trim().length === 0)) {
      throw invalidExtractOp(
        "Dense extraction (sparse=false) requires an explicit bounded range",
      );
    }
    batchSize = validateSafeIntRange(
      options.batchSize ?? maxExtractBatchSize,
      1,
      maxExtractBatchSize,
      "batchSize",
    );
    maxBytes = validateSafeIntRange(
      options.maxBytes ?? maxExtractBytes,
      1,
      maxExtractBytes,
      "maxBytes",
    );
    nextRow = validateSafeIntRange(
      options.startRow ?? 1,
      1,
      1_048_576,
      "startRow",
    );
    nextCol = validateSafeIntRange(
      options.startCol ?? 1,
      1,
      16_384,
      "startCol",
    );
    initialized = true;
  };

  return {
    [Symbol.asyncIterator](): AsyncIterator<XlsxRowBatch> {
      return {
        async next(): Promise<IteratorResult<XlsxRowBatch>> {
          if (guard.finished || done) {
            guard.cleanup();
            return { value: undefined, done: true };
          }
          guard.assertValid();
          if (!initialized) init();

          const res = await handle.executeRaw<ProtocolExtractXlsxRowsResult>(
            definedFields({
              operation: "extractXlsxRows",
              sheetId: options.sheetId,
              range: options.range,
              sparse,
              batchSize,
              startRow: nextRow,
              startCol: nextCol,
              maxBytes,
              allowHidden: options.allowHidden,
            }),
            { signal: guard.signal },
          );
          guard.assertValid();

          const base = makeLocationBase(handle, res.revision, viewPolicy);
          const rows: XlsxExtractedRowSegment[] = res.rows.map((seg) => ({
            ...seg,
            location: {
              ...base,
              format: "xlsx",
              anchor: {
                sheetId: res.sheetId,
                row: seg.row,
                startCol: seg.startCol,
                endCol: seg.endCol,
              },
            },
          }));

          if (res.done || res.nextRow === null || res.nextCol === null) {
            done = true;
            guard.cleanup();
          } else {
            nextRow = res.nextRow;
            nextCol = res.nextCol;
          }

          return {
            value: {
              sheetId: res.sheetId,
              rows,
              nextRow: res.nextRow,
              nextCol: res.nextCol,
              done: res.done,
              truncated: res.truncated,
              endReason: res.endReason,
              revision: res.revision,
            },
            done: false,
          };
        },
        async return(): Promise<IteratorResult<XlsxRowBatch>> {
          done = true;
          guard.abortAndClose();
          return { value: undefined, done: true };
        },
      };
    },
  };
}

/**
 * Pull-driven `AsyncIterable<StructuredSearchHit>` performing literal search across
 * document blocks (`limit` capped at `1000`) with canonical `DocumentLocation`.
 */
export function streamSearchText(
  handle: NodeSessionHandle,
  query: string,
  options?: SearchTextOptions,
): AsyncIterable<StructuredSearchHit> {
  const pinnedRevision = handle.revision;
  const guard = createStreamController(handle, pinnedRevision, options?.signal);
  const viewPolicy = buildViewPolicy(handle.format, options);

  let initialized = false;
  let hits: StructuredSearchHit[] = [];
  let pos = 0;

  const fetchHits = async () => {
    if (typeof query !== "string" || query.length === 0) {
      throw invalidExtractOp("Search query must not be empty");
    }
    const limit = validateSafeIntRange(
      options?.limit ?? 50,
      1,
      maxSearchLimit,
      "limit",
    );
    const matchCase = options?.matchCase ?? false;

    if (handle.format === "docx") {
      const res = await handle.executeRaw<RawDocxSearchResult>(
        definedFields({
          operation: "searchDocxStructured",
          query,
          matchCase,
          limit,
          includeHeadersFooters: options?.includeHeadersFooters,
          includeFootnotes: options?.includeFootnotes,
        }),
        { signal: guard.signal },
      );
      guard.assertValid();
      const base = makeLocationBase(handle, res.revision, viewPolicy);
      hits = res.hits.map((h) => ({
        format: "docx",
        match: h.matchText,
        excerpt: h.excerpt,
        location: { ...base, format: "docx", anchor: h.anchor },
      }));
    } else if (handle.format === "xlsx") {
      const res = await handle.executeRaw<ProtocolSearchXlsxStructuredResult>(
        definedFields({
          operation: "searchXlsxStructured",
          query,
          matchCase,
          limit,
          allowHidden: options?.allowHidden ?? options?.includeHidden,
        }),
        { signal: guard.signal },
      );
      guard.assertValid();
      const base = makeLocationBase(handle, res.revision, viewPolicy);
      hits = res.hits.map((h) => ({
        format: "xlsx",
        excerpt: h.excerpt,
        location: {
          ...base,
          format: "xlsx",
          anchor: {
            sheetId: h.sheetId,
            row: h.row,
            col: h.col,
            a1: h.a1,
            matchField: h.matchField,
            matchStart: h.matchStart,
            matchEnd: h.matchEnd,
          },
        },
      }));
    } else if (handle.format === "pptx") {
      const res = await handle.executeRaw<ProtocolSearchPptxStructuredResult>(
        definedFields({
          operation: "searchPptxStructured",
          query,
          matchCase,
          limit,
          includeHidden: options?.includeHidden,
          includeNotes: options?.includeNotes,
        }),
        { signal: guard.signal },
      );
      guard.assertValid();
      const base = makeLocationBase(handle, res.revision, viewPolicy);
      hits = res.hits.map((h) => ({
        format: "pptx",
        match: h.match,
        excerpt: h.excerpt,
        location: {
          ...base,
          format: "pptx",
          anchor: normalizePptxAnchor(h.location),
        },
      }));
    } else {
      const startPage = validateSafeIntRange(
        options?.startPage ?? 1,
        1,
        Number.MAX_SAFE_INTEGER,
        "startPage",
      );
      const res = await handle.executeRaw<ProtocolSearchPdfStructuredResult>(
        {
          operation: "searchPdfStructured",
          query,
          matchCase,
          limit,
          startPage,
        },
        { signal: guard.signal },
      );
      guard.assertValid();
      const base = makeLocationBase(handle, res.revision, viewPolicy);
      hits = res.hits.map((h) => ({
        format: "pdf",
        excerpt: h.excerpt,
        quads: h.quads,
        location: { ...base, format: "pdf", anchor: h.anchor },
      }));
    }
    initialized = true;
  };

  return {
    [Symbol.asyncIterator](): AsyncIterator<StructuredSearchHit> {
      return {
        async next(): Promise<IteratorResult<StructuredSearchHit>> {
          if (guard.finished) return { value: undefined, done: true };
          guard.assertValid();
          if (!initialized) {
            await fetchHits();
            guard.assertValid();
          }
          if (pos < hits.length) {
            const value = hits[pos++]!;
            if (pos >= hits.length) guard.cleanup();
            return { value, done: false };
          }
          guard.cleanup();
          return { value: undefined, done: true };
        },
        async return(): Promise<IteratorResult<StructuredSearchHit>> {
          hits = [];
          guard.abortAndClose();
          return { value: undefined, done: true };
        },
      };
    },
  };
}
