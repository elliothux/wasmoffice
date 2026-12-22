import {
  DocumentError,
  type DocxAnchor,
  type PdfAnchor,
  type XlsxAnchor,
} from "@wasmoffice/wasm";
import type { ProtocolExtractXlsxBlocksResult } from "@wasmoffice/xlsx/core";
import type { ProtocolExtractPptxBlocksResult } from "@wasmoffice/pptx/core";
import type {
  PdfExtractedLine,
  PdfQuery,
  ProtocolExtractPdfBlocksResult,
} from "@wasmoffice/pdf/core";
import type { NodeSessionHandle } from "./pool.js";
import type {
  DocxExtractedListMeta,
  DocxExtractedRun,
  DocxExtractedTableMeta,
  ExtractBlocksOptions,
  ExtractedBlock,
  PdfExtractedBlockItem,
} from "./extract-types.js";
import {
  buildViewPolicy,
  definedFields,
  invalidExtractOp,
  makeLocationBase,
  maxExtractBatchSize,
  maxExtractBytes,
  normalizePptxAnchor,
  openStreamAbortGuard,
  validateSafeIntRange,
} from "./extract-shared.js";

export { streamXlsxRows } from "./extract-rows.js";
export { streamSearchText } from "./extract-search.js";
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
  SearchTextStream,
  SearchTextSummary,
  StructuredSearchHit,
  XlsxExtractedBlock,
  XlsxExtractedRowSegment,
  XlsxRowBatch,
} from "./extract-types.js";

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

function byteLenJson(value: unknown): number {
  return Buffer.byteLength(JSON.stringify(value), "utf8");
}

function assertPublicBlockFits<T extends ExtractedBlock>(
  block: T,
  maxBytes: number,
  part = "",
): T {
  const size = byteLenJson(block);
  if (size > maxBytes) {
    throw new DocumentError(
      "limit-exceeded",
      `Extracted block (${size} bytes) exceeds maxBytes budget (${maxBytes})`,
      part,
      -1,
      "input",
    );
  }
  return block;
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
  const viewPolicy = buildViewPolicy(handle.format, options);

  async function* generate(): AsyncGenerator<ExtractedBlock, void, undefined> {
    const guard = openStreamAbortGuard(handle, pinnedRevision, options?.signal);
    try {
      guard.assertValid();
      const batchSize = validateSafeIntRange(
        options?.batchSize ?? 64,
        1,
        maxExtractBatchSize,
        "batchSize",
      );
      const maxBytes = validateSafeIntRange(
        options?.maxBytes ?? maxExtractBytes,
        1,
        maxExtractBytes,
        "maxBytes",
      );

      if (handle.format === "docx") {
        let docxIndex = validateSafeIntRange(
          options?.startIndex ?? 0,
          0,
          Number.MAX_SAFE_INTEGER,
          "startIndex",
        );
        while (true) {
          guard.assertValid();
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
            guard.assertValid();
            yield assertPublicBlockFits(
              {
                format: "docx",
                kind: b.kind,
                story: b.story,
                part: b.part,
                path: b.path,
                ...(b.headingLevel !== undefined
                  ? { headingLevel: b.headingLevel }
                  : {}),
                ...(b.listMeta !== undefined ? { listMeta: b.listMeta } : {}),
                ...(b.tableMeta !== undefined
                  ? { tableMeta: b.tableMeta }
                  : {}),
                text: b.text,
                runs: b.runs,
                ...(b.altText !== undefined ? { altText: b.altText } : {}),
                location: { ...base, format: "docx", anchor: b.anchor },
              },
              maxBytes,
              b.part,
            );
          }
          if (res.done) break;
          if (res.nextIndex <= docxIndex) {
            throw invalidExtractOp(
              "DOCX block extraction cursor failed to advance",
            );
          }
          docxIndex = res.nextIndex;
        }
        return;
      }

      if (handle.format === "xlsx") {
        let xlsxSheetIdx = validateSafeIntRange(
          options?.startSheetIndex ?? 0,
          0,
          Number.MAX_SAFE_INTEGER,
          "startSheetIndex",
        );
        let xlsxRow = validateSafeIntRange(
          options?.startRow ?? 1,
          1,
          1_048_576,
          "startRow",
        );
        let xlsxCol = validateSafeIntRange(
          options?.startCol ?? 1,
          1,
          16_384,
          "startCol",
        );
        let xlsxSegmentIndex: number | undefined;
        const allowHidden = options?.allowHidden ?? options?.includeHidden;

        const toXlsxPublicBlock = (
          base: ReturnType<typeof makeLocationBase>,
          b: ProtocolExtractXlsxBlocksResult["blocks"][number],
          mergesComplete: boolean,
        ) => {
          const anchor: XlsxAnchor = {
            sheetId: b.location.sheetId,
            row: b.location.row,
            startCol: b.location.startCol,
            endCol: b.location.endCol,
            range: b.location.range,
          };
          return {
            format: "xlsx" as const,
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
            mergesComplete,
            location: { ...base, format: "xlsx" as const, anchor },
          };
        };

        const refitXlsxBlock = async (
          b: ProtocolExtractXlsxBlocksResult["blocks"][number],
          overshoot: number,
        ): Promise<{
          readonly block: ReturnType<typeof toXlsxPublicBlock>;
          readonly res: ProtocolExtractXlsxBlocksResult;
        }> => {
          let budget = Math.max(1, maxBytes - overshoot);
          for (let attempt = 0; attempt < 4 && budget >= 1; attempt++) {
            guard.assertValid();
            const fitted =
              await handle.executeRaw<ProtocolExtractXlsxBlocksResult>(
                definedFields({
                  operation: "extractXlsxBlocks",
                  startSheetIndex: b.sheetIndex,
                  startRow: b.row,
                  startCol: b.startCol,
                  startSegmentIndex: b.segmentIndex,
                  limit: 1,
                  maxBytes: budget,
                  allowHidden,
                }),
                { signal: guard.signal },
              );
            guard.assertValid();
            const first = fitted.blocks[0];
            if (!first) break;
            const fittedBase = makeLocationBase(
              handle,
              fitted.revision,
              viewPolicy,
            );
            const candidate = toXlsxPublicBlock(
              fittedBase,
              first,
              fitted.mergesComplete,
            );
            const size = byteLenJson(candidate);
            if (size <= maxBytes) {
              return { block: candidate, res: fitted };
            }
            if (first.cells.length <= 1) break;
            budget -= Math.max(1, size - maxBytes);
          }
          throw new DocumentError(
            "limit-exceeded",
            `Extracted XLSX block exceeds maxBytes budget (${maxBytes})`,
            b.sheetId,
            -1,
            "input",
          );
        };

        while (true) {
          guard.assertValid();
          let res = await handle.executeRaw<ProtocolExtractXlsxBlocksResult>(
            definedFields({
              operation: "extractXlsxBlocks",
              startSheetIndex: xlsxSheetIdx,
              startRow: xlsxRow,
              startCol: xlsxCol,
              startSegmentIndex: xlsxSegmentIndex,
              limit: batchSize,
              maxBytes,
              allowHidden,
            }),
            { signal: guard.signal },
          );
          guard.assertValid();
          const base = makeLocationBase(handle, res.revision, viewPolicy);
          for (const b of res.blocks) {
            guard.assertValid();
            const candidate = toXlsxPublicBlock(base, b, res.mergesComplete);
            const size = byteLenJson(candidate);
            if (size <= maxBytes) {
              yield candidate;
              continue;
            }
            if (b.cells.length <= 1) {
              throw new DocumentError(
                "limit-exceeded",
                `Extracted block (${size} bytes) exceeds maxBytes budget (${maxBytes})`,
                b.sheetId,
                -1,
                "input",
              );
            }
            const refitted = await refitXlsxBlock(b, size - maxBytes);
            res = refitted.res;
            yield refitted.block;
            break;
          }
          if (
            res.done ||
            res.nextSheetIndex === null ||
            res.nextRow === null ||
            res.nextCol === null
          ) {
            break;
          }
          const nextSeg = res.nextSegmentIndex ?? undefined;
          if (
            res.nextSheetIndex === xlsxSheetIdx &&
            res.nextRow === xlsxRow &&
            res.nextCol === xlsxCol &&
            nextSeg === xlsxSegmentIndex
          ) {
            throw invalidExtractOp(
              "XLSX block extraction cursor failed to advance",
            );
          }
          xlsxSheetIdx = res.nextSheetIndex;
          xlsxRow = res.nextRow;
          xlsxCol = res.nextCol;
          xlsxSegmentIndex = nextSeg;
        }
        return;
      }

      if (handle.format === "pptx") {
        let pptxSlide = validateSafeIntRange(
          options?.startSlide ?? 1,
          1,
          Number.MAX_SAFE_INTEGER,
          "startSlide",
        );
        while (true) {
          guard.assertValid();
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
            guard.assertValid();
            yield assertPublicBlockFits(
              {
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
              },
              maxBytes,
              b.slidePart,
            );
          }
          if (res.done || res.nextSlide === null) break;
          if (res.nextSlide <= pptxSlide) {
            throw invalidExtractOp(
              "PPTX block extraction cursor failed to advance",
            );
          }
          pptxSlide = res.nextSlide;
        }
        return;
      }

      let pdfPage = validateSafeIntRange(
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
      const pdfTotalPages = q.pages.length;
      if (pdfTotalPages === 0) return;
      if (pdfPage > pdfTotalPages) {
        throw new DocumentError(
          "invalid-page",
          `PDF startPage ${pdfPage} is out of range 1..${pdfTotalPages}`,
          "",
          -1,
          "input",
        );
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

      let pdfBlockIndex = 0;
      while (pdfPage <= pdfTotalPages) {
        guard.assertValid();
        const res = await handle.executeRaw<ProtocolExtractPdfBlocksResult>(
          definedFields({
            operation: "extractPdfBlocks",
            page: pdfPage,
            includeHidden: options?.includeHidden,
            startIndex: pdfBlockIndex,
            limit: batchSize,
            maxBytes,
          }),
          { signal: guard.signal },
        );
        guard.assertValid();
        const base = makeLocationBase(handle, res.revision, viewPolicy);
        for (let i = 0; i < res.blocks.length; i++) {
          guard.assertValid();
          const b = res.blocks[i]!;
          yield assertPublicBlockFits(
            makePdfBlock(res, base, b.id, b.kind, b.text, b.quad, b.lines, {
              part: `page:${res.page}`,
              page: res.page,
              pageId: res.pageId,
              blockId: b.id,
              blockIndex: pdfBlockIndex + i,
              startUtf16: 0,
              endUtf16: b.text.length,
            }),
            maxBytes,
            res.pageId,
          );
        }
        if (
          pdfBlockIndex === 0 &&
          res.blocks.length === 0 &&
          res.reason === "scanned-page"
        ) {
          guard.assertValid();
          yield assertPublicBlockFits(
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
            maxBytes,
            res.pageId,
          );
        }
        if (res.hasMore && res.nextIndex !== null) {
          if (res.nextIndex <= pdfBlockIndex) {
            throw invalidExtractOp(
              "PDF block extraction cursor failed to advance",
            );
          }
          pdfBlockIndex = res.nextIndex;
        } else {
          pdfPage += 1;
          pdfBlockIndex = 0;
        }
      }
    } finally {
      guard.dispose();
    }
  }

  return generate();
}
