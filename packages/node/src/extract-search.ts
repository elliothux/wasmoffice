import { DocumentError, type DocxAnchor } from "@wasmoffice/wasm";
import type { ProtocolSearchXlsxStructuredResult } from "@wasmoffice/xlsx/core";
import type { ProtocolSearchPptxStructuredResult } from "@wasmoffice/pptx/core";
import type {
  PdfQuery,
  ProtocolSearchPdfStructuredResult,
} from "@wasmoffice/pdf/core";
import type {
  SearchTextOptions,
  SearchTextStream,
  SearchTextSummary,
  StructuredSearchHit,
} from "./extract-types.js";
import {
  buildViewPolicy,
  definedFields,
  invalidExtractOp,
  makeLocationBase,
  maxSearchLimit,
  normalizePptxAnchor,
  openStreamAbortGuard,
  validateSafeIntRange,
} from "./extract-shared.js";
import type { NodeSessionHandle } from "./pool.js";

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

/**
 * Pull-driven `SearchTextStream` performing literal search across document blocks
 * (`limit` capped at `1000`) with canonical `DocumentLocation` and preserved
 * `{ truncated, endReason, returnedCount }` summary metadata.
 */
export function streamSearchText(
  handle: NodeSessionHandle,
  query: string,
  options?: SearchTextOptions,
): SearchTextStream {
  const pinnedRevision = handle.revision;
  const viewPolicy = buildViewPolicy(handle.format, options);

  let settled = false;
  let summaryResult: SearchTextSummary | undefined;
  let summaryError: { readonly error: unknown } | undefined;
  let summaryPromise: Promise<SearchTextSummary> | undefined;
  let resolveSummary: ((value: SearchTextSummary) => void) | undefined;
  let rejectSummary: ((reason: unknown) => void) | undefined;

  const finishSummary = (value: SearchTextSummary) => {
    if (settled) return;
    settled = true;
    summaryResult = value;
    resolveSummary?.(value);
  };

  const failSummary = (error: unknown) => {
    if (settled) return;
    settled = true;
    summaryError = { error };
    rejectSummary?.(error);
  };

  async function* generate(): AsyncGenerator<
    StructuredSearchHit,
    SearchTextSummary,
    undefined
  > {
    const guard = openStreamAbortGuard(handle, pinnedRevision, options?.signal);
    let returnedCount = 0;
    try {
      guard.assertValid();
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

      let hits: StructuredSearchHit[];
      let truncated: boolean;
      let endReason: string;

      if (handle.format === "docx") {
        // Leverages core early-stopping cursor search (stops once `limit` hits are found).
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
        truncated = res.truncated;
        endReason = res.endReason;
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
        truncated = res.truncated;
        endReason = res.endReason;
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
        truncated = res.truncated;
        endReason = res.endReason;
      } else {
        const startPage = validateSafeIntRange(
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
        if (pdfTotalPages === 0) {
          const summary: SearchTextSummary = {
            truncated: false,
            endReason: "completed",
            returnedCount: 0,
          };
          finishSummary(summary);
          return summary;
        }
        if (startPage > pdfTotalPages) {
          throw new DocumentError(
            "invalid-page",
            `PDF start page ${startPage} is out of range 1..${pdfTotalPages}`,
            "",
            -1,
            "input",
          );
        }
        let page = startPage;
        let remaining = limit;
        truncated = false;
        endReason = "completed";
        while (page <= pdfTotalPages && remaining > 0) {
          guard.assertValid();
          const res =
            await handle.executeRaw<ProtocolSearchPdfStructuredResult>(
              {
                operation: "searchPdfStructured",
                query,
                matchCase,
                limit: remaining,
                startPage: page,
                endPage: page,
              },
              { signal: guard.signal },
            );
          guard.assertValid();
          const base = makeLocationBase(handle, res.revision, viewPolicy);
          for (const h of res.hits) {
            if (remaining <= 0) {
              truncated = true;
              endReason = "limit-reached";
              break;
            }
            guard.assertValid();
            returnedCount += 1;
            remaining -= 1;
            yield {
              format: "pdf",
              excerpt: h.excerpt,
              quads: h.quads,
              location: { ...base, format: "pdf", anchor: h.anchor },
            };
          }
          if (truncated) break;
          if (res.truncated) {
            truncated = true;
            endReason = res.endReason;
            break;
          }
          page += 1;
        }
        while (!truncated && remaining === 0 && page <= pdfTotalPages) {
          guard.assertValid();
          const probe =
            await handle.executeRaw<ProtocolSearchPdfStructuredResult>(
              {
                operation: "searchPdfStructured",
                query,
                matchCase,
                limit: 1,
                startPage: page,
                endPage: page,
              },
              { signal: guard.signal },
            );
          guard.assertValid();
          if (probe.hits.length > 0) {
            truncated = true;
            endReason = "limit-reached";
            break;
          }
          page += 1;
        }
        const summary: SearchTextSummary = {
          truncated,
          endReason,
          returnedCount,
        };
        finishSummary(summary);
        return summary;
      }

      for (const hit of hits) {
        guard.assertValid();
        returnedCount += 1;
        yield hit;
      }
      const summary: SearchTextSummary = {
        truncated,
        endReason,
        returnedCount,
      };
      finishSummary(summary);
      return summary;
    } catch (error) {
      failSummary(error);
      throw error;
    } finally {
      if (!settled) {
        finishSummary({
          truncated: true,
          endReason: "aborted",
          returnedCount,
        });
      }
      guard.dispose();
    }
  }

  let iterator:
    | AsyncGenerator<StructuredSearchHit, SearchTextSummary, undefined>
    | undefined;
  let started = false;
  let closedBeforeStart = false;
  const cancelledSummary = (): SearchTextSummary => ({
    truncated: false,
    endReason: "cancelled",
    returnedCount: 0,
  });
  const wrapIterator = (): AsyncGenerator<
    StructuredSearchHit,
    SearchTextSummary,
    undefined
  > => {
    const inner = generate();
    return {
      next(...args) {
        if (closedBeforeStart) {
          return Promise.resolve({
            value: summaryResult ?? cancelledSummary(),
            done: true,
          });
        }
        started = true;
        return inner.next(...args);
      },
      async return(value) {
        if (!started) {
          closedBeforeStart = true;
          const summary = cancelledSummary();
          finishSummary(summary);
          void inner.return(value).catch(() => undefined);
          const resolved = value === undefined ? summary : await value;
          return {
            value: resolved,
            done: true,
          };
        }
        return await inner.return(value);
      },
      throw(err) {
        if (!started) {
          closedBeforeStart = true;
          failSummary(err);
          void inner.return(cancelledSummary()).catch(() => undefined);
          return Promise.reject(err);
        }
        return inner.throw(err);
      },
      [Symbol.asyncIterator]() {
        return this;
      },
      async [Symbol.asyncDispose]() {
        await this.return(cancelledSummary());
      },
    };
  };
  return {
    get summary(): Promise<SearchTextSummary> {
      if (!summaryPromise) {
        if (summaryResult) {
          summaryPromise = Promise.resolve(summaryResult);
        } else if (summaryError) {
          summaryPromise = Promise.reject(summaryError.error);
        } else {
          summaryPromise = new Promise<SearchTextSummary>((resolve, reject) => {
            resolveSummary = resolve;
            rejectSummary = reject;
          });
        }
      }
      return summaryPromise;
    },
    [Symbol.asyncIterator](): AsyncGenerator<
      StructuredSearchHit,
      SearchTextSummary,
      undefined
    > {
      iterator ??= wrapIterator();
      return iterator;
    },
  };
}
