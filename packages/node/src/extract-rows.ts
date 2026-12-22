import { DocumentError, type DocumentViewPolicy } from "@wasmoffice/wasm";
import type {
  ProtocolExtractXlsxRowsResult,
  ProtocolXlsxExtractedRowSegment,
} from "@wasmoffice/xlsx/core";
import type {
  ExtractXlsxRowsOptions,
  XlsxExtractedRowSegment,
  XlsxRowBatch,
} from "./extract-types.js";
import {
  definedFields,
  invalidExtractOp,
  makeLocationBase,
  maxExtractBatchSize,
  maxExtractBytes,
  openStreamAbortGuard,
  validateSafeIntRange,
} from "./extract-shared.js";
import type { NodeSessionHandle } from "./pool.js";

function attachRowLocation(
  base: ReturnType<typeof makeLocationBase>,
  sheetId: string,
  seg: ProtocolXlsxExtractedRowSegment,
): XlsxExtractedRowSegment {
  return {
    ...seg,
    location: {
      ...base,
      format: "xlsx",
      anchor: {
        sheetId,
        row: seg.row,
        startCol: seg.startCol,
        endCol: seg.endCol,
      },
    },
  };
}

function measureXlsxRowOverhead(
  base: ReturnType<typeof makeLocationBase>,
  sheetId: string,
  revision: number,
): { readonly batchEnvelopeBytes: number; readonly rowLocationBytes: number } {
  const sampleLocation = {
    ...base,
    format: "xlsx" as const,
    anchor: {
      sheetId,
      row: 1_048_576,
      startCol: 16_384,
      endCol: 16_384,
    },
  };
  const rowLocationBytes = Buffer.byteLength(
    JSON.stringify({ location: sampleLocation }),
    "utf8",
  );
  const batchEnvelopeBytes = Buffer.byteLength(
    JSON.stringify({
      sheetId,
      rows: [],
      nextRow: 1_048_576,
      nextCol: 16_384,
      nextSegmentIndex: 16_384,
      done: false,
      truncated: true,
      endReason: "byte-budget",
      mergesComplete: false,
      revision,
    }),
    "utf8",
  );
  return { batchEnvelopeBytes, rowLocationBytes };
}

/**
 * Pull-driven `AsyncIterable<XlsxRowBatch>` for bounded sparse or dense row streaming.
 * Accounts for serialized `location` wrapper and batch envelope bytes against `maxBytes`.
 */
export function streamXlsxRows(
  handle: NodeSessionHandle,
  options: ExtractXlsxRowsOptions,
): AsyncIterable<XlsxRowBatch> {
  const pinnedRevision = handle.revision;
  const viewPolicy: DocumentViewPolicy =
    options.allowHidden !== undefined
      ? { includeHidden: options.allowHidden }
      : {};

  async function* generate(): AsyncGenerator<XlsxRowBatch, void, undefined> {
    const guard = openStreamAbortGuard(handle, pinnedRevision, options.signal);
    try {
      guard.assertValid();
      if (handle.format !== "xlsx") {
        throw invalidExtractOp(
          `streamXlsxRows is only supported for xlsx sessions (got "${handle.format}")`,
        );
      }
      if (typeof options.sheetId !== "string" || options.sheetId.length === 0) {
        throw invalidExtractOp("streamXlsxRows requires a non-empty sheetId");
      }
      const sparse = options.sparse ?? true;
      if (!sparse && (!options.range || options.range.trim().length === 0)) {
        throw invalidExtractOp(
          "Dense extraction (sparse=false) requires an explicit bounded range",
        );
      }
      const batchSize = validateSafeIntRange(
        options.batchSize ?? maxExtractBatchSize,
        1,
        maxExtractBatchSize,
        "batchSize",
      );
      const maxBytes = validateSafeIntRange(
        options.maxBytes ?? maxExtractBytes,
        1,
        maxExtractBytes,
        "maxBytes",
      );
      let nextRow = validateSafeIntRange(
        options.startRow ?? 1,
        1,
        1_048_576,
        "startRow",
      );
      let nextCol = validateSafeIntRange(
        options.startCol ?? 1,
        1,
        16_384,
        "startCol",
      );
      let nextSegmentIndex =
        options.startSegmentIndex !== undefined
          ? validateSafeIntRange(
              options.startSegmentIndex,
              0,
              Number.MAX_SAFE_INTEGER,
              "startSegmentIndex",
            )
          : undefined;

      const estimateBase = makeLocationBase(handle, pinnedRevision, viewPolicy);
      const overhead = measureXlsxRowOverhead(
        estimateBase,
        options.sheetId,
        pinnedRevision,
      );
      // MoonBit already reserves its own response batch envelope internally;
      // subtract only the incremental Node-side `location` wrapper bytes.
      const moonbitMaxBytes = maxBytes - overhead.rowLocationBytes;
      if (moonbitMaxBytes < 1) {
        throw new DocumentError(
          "limit-exceeded",
          `maxBytes (${maxBytes}) is smaller than XLSX row location overhead`,
          options.sheetId,
          -1,
          "input",
        );
      }

      const fetchBatch = async (
        reqBatchSize: number,
        reqMaxBytes: number,
      ): Promise<ProtocolExtractXlsxRowsResult> => {
        const res = await handle.executeRaw<ProtocolExtractXlsxRowsResult>(
          definedFields({
            operation: "extractXlsxRows",
            sheetId: options.sheetId,
            range: options.range,
            sparse,
            batchSize: reqBatchSize,
            startRow: nextRow,
            startCol: nextCol,
            startSegmentIndex: nextSegmentIndex,
            maxBytes: reqMaxBytes,
            allowHidden: options.allowHidden,
          }),
          { signal: guard.signal },
        );
        guard.assertValid();
        return res;
      };

      const fetchSingleFittingRow = async (
        initialBudget: number,
      ): Promise<{
        readonly res: ProtocolExtractXlsxRowsResult;
        readonly row: XlsxExtractedRowSegment;
      }> => {
        let budget = initialBudget;
        for (let attempt = 0; attempt < 4 && budget >= 1; attempt++) {
          const res = await fetchBatch(1, budget);
          const first = res.rows[0];
          if (!first) {
            throw new DocumentError(
              "limit-exceeded",
              "Single XLSX row exceeds maxBytes budget including location metadata",
              options.sheetId,
              -1,
              "input",
            );
          }
          const base = makeLocationBase(handle, res.revision, viewPolicy);
          const row = attachRowLocation(base, res.sheetId, first);
          const candidate: XlsxRowBatch = {
            sheetId: res.sheetId,
            rows: [row],
            nextRow: res.nextRow,
            nextCol: res.nextCol,
            nextSegmentIndex: res.nextSegmentIndex ?? null,
            done: res.done,
            truncated: res.truncated,
            endReason: res.endReason,
            mergesComplete: res.mergesComplete,
            revision: res.revision,
          };
          const bytes = Buffer.byteLength(JSON.stringify(candidate), "utf8");
          if (bytes <= maxBytes) {
            return { res, row };
          }
          if (first.cells.length <= 1) break;
          budget -= Math.max(1, bytes - maxBytes);
        }
        throw new DocumentError(
          "limit-exceeded",
          "Single XLSX row exceeds maxBytes budget including location metadata",
          options.sheetId,
          -1,
          "input",
        );
      };

      while (true) {
        guard.assertValid();
        const prevRow = nextRow;
        const prevCol = nextCol;
        const prevSeg = nextSegmentIndex;
        let res = await fetchBatch(batchSize, moonbitMaxBytes);
        const base = makeLocationBase(handle, res.revision, viewPolicy);
        const actualOverhead = measureXlsxRowOverhead(
          base,
          res.sheetId,
          res.revision,
        );

        let keptRows: XlsxExtractedRowSegment[] = [];
        let usedBytes = actualOverhead.batchEnvelopeBytes;
        let trimmedAt: ProtocolXlsxExtractedRowSegment | undefined;

        for (const seg of res.rows) {
          const rowWithLoc = attachRowLocation(base, res.sheetId, seg);
          const rowBytes =
            Buffer.byteLength(JSON.stringify(rowWithLoc), "utf8") +
            (keptRows.length > 0 ? 1 : 0);
          if (usedBytes + rowBytes > maxBytes) {
            if (keptRows.length > 0) {
              trimmedAt = seg;
              break;
            }
            const fitted = await fetchSingleFittingRow(
              Math.max(1, moonbitMaxBytes - (usedBytes + rowBytes - maxBytes)),
            );
            res = fitted.res;
            keptRows = [fitted.row];
            usedBytes = Buffer.byteLength(
              JSON.stringify({
                sheetId: res.sheetId,
                rows: keptRows,
                nextRow: res.nextRow,
                nextCol: res.nextCol,
                nextSegmentIndex: res.nextSegmentIndex ?? null,
                done: res.done,
                truncated: res.truncated,
                endReason: res.endReason,
                mergesComplete: res.mergesComplete,
                revision: res.revision,
              }),
              "utf8",
            );
            break;
          }
          keptRows.push(rowWithLoc);
          usedBytes += rowBytes;
        }

        const buildBatch = (
          rows: readonly XlsxExtractedRowSegment[],
          trimSeg: ProtocolXlsxExtractedRowSegment | undefined,
        ): XlsxRowBatch =>
          trimSeg
            ? {
                sheetId: res.sheetId,
                rows,
                nextRow: trimSeg.row,
                nextCol: trimSeg.startCol,
                nextSegmentIndex: trimSeg.segmentIndex,
                done: false,
                truncated: true,
                endReason: "byte-budget",
                mergesComplete: res.mergesComplete,
                revision: res.revision,
              }
            : {
                sheetId: res.sheetId,
                rows,
                nextRow: res.nextRow,
                nextCol: res.nextCol,
                nextSegmentIndex: res.nextSegmentIndex ?? null,
                done: res.done,
                truncated: res.truncated,
                endReason: res.endReason,
                mergesComplete: res.mergesComplete,
                revision: res.revision,
              };

        let batch = buildBatch(keptRows, trimmedAt);
        while (
          Buffer.byteLength(JSON.stringify(batch), "utf8") > maxBytes &&
          keptRows.length > 1
        ) {
          const popped = keptRows.pop()!;
          trimmedAt = popped;
          batch = buildBatch(keptRows, trimmedAt);
        }
        if (Buffer.byteLength(JSON.stringify(batch), "utf8") > maxBytes) {
          throw new DocumentError(
            "limit-exceeded",
            "Single XLSX row exceeds maxBytes budget including location metadata",
            res.sheetId,
            -1,
            "input",
          );
        }

        if (batch.done || batch.nextRow === null || batch.nextCol === null) {
          guard.assertValid();
          yield batch;
          break;
        }
        const advRow = batch.nextRow;
        const advCol = batch.nextCol;
        const advSeg = batch.nextSegmentIndex ?? undefined;
        if (advRow === prevRow && advCol === prevCol && advSeg === prevSeg) {
          throw invalidExtractOp(
            "XLSX row extraction cursor failed to advance",
          );
        }
        nextRow = advRow;
        nextCol = advCol;
        nextSegmentIndex = advSeg;

        guard.assertValid();
        yield batch;
      }
    } finally {
      guard.dispose();
    }
  }

  return generate();
}
