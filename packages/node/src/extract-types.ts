import type {
  DocumentLocation,
  DocxDocumentLocation,
  PdfDocumentLocation,
  PptxDocumentLocation,
  XlsxDocumentLocation,
} from "@wasmoffice/wasm";
import type { OfficeFormat } from "@wasmoffice/wasm/assets";
import type {
  ProtocolXlsxExtractedBlock,
  ProtocolXlsxExtractedRowSegment,
} from "@wasmoffice/xlsx/core";
import type { PdfExtractedLine, ProtocolPdfMatrix } from "@wasmoffice/pdf/core";
import type { NodeCallOptions } from "./io.js";

export interface ExtractBlocksOptions extends NodeCallOptions {
  readonly batchSize?: number | undefined;
  readonly maxBytes?: number | undefined;
  readonly startIndex?: number | undefined;
  readonly startSheetIndex?: number | undefined;
  readonly startRow?: number | undefined;
  readonly startCol?: number | undefined;
  readonly startSlide?: number | undefined;
  readonly startPage?: number | undefined;
  readonly includeHeadersFooters?: boolean | undefined;
  readonly includeFootnotes?: boolean | undefined;
  readonly includeComments?: boolean | undefined;
  readonly includeDeleted?: boolean | undefined;
  readonly allowHidden?: boolean | undefined;
  readonly includeHidden?: boolean | undefined;
  readonly includeNotes?: boolean | undefined;
  readonly includeMaster?: boolean | undefined;
}

export interface ExtractXlsxRowsOptions extends NodeCallOptions {
  readonly sheetId: string;
  readonly range?: string | undefined;
  readonly sparse?: boolean | undefined;
  readonly batchSize?: number | undefined;
  readonly startRow?: number | undefined;
  readonly startCol?: number | undefined;
  readonly startSegmentIndex?: number | undefined;
  readonly maxBytes?: number | undefined;
  readonly allowHidden?: boolean | undefined;
}

export interface SearchTextOptions extends NodeCallOptions {
  readonly matchCase?: boolean | undefined;
  readonly limit?: number | undefined;
  readonly includeHeadersFooters?: boolean | undefined;
  readonly includeFootnotes?: boolean | undefined;
  readonly allowHidden?: boolean | undefined;
  readonly includeHidden?: boolean | undefined;
  readonly includeNotes?: boolean | undefined;
  readonly startPage?: number | undefined;
}

export interface DocxExtractedRun {
  readonly startUtf16: number;
  readonly endUtf16: number;
  readonly text: string;
  readonly hyperlink?: string | undefined;
  readonly deleted?: boolean | undefined;
}

export interface DocxExtractedListMeta {
  readonly numId: number;
  readonly level: number;
  readonly ordered: boolean;
  readonly label?: string | undefined;
}

export interface DocxExtractedTableMeta {
  readonly tablePath: readonly number[];
  readonly row: number;
  readonly col: number;
  readonly rowSpan: number;
  readonly colSpan: number;
  readonly isHeader: boolean;
}

export interface DocxExtractedBlock {
  readonly format: "docx";
  readonly kind: string;
  readonly story: string;
  readonly part: string;
  readonly path: readonly number[];
  readonly headingLevel?: number | undefined;
  readonly listMeta?: DocxExtractedListMeta | undefined;
  readonly tableMeta?: DocxExtractedTableMeta | undefined;
  readonly text: string;
  readonly runs: readonly DocxExtractedRun[];
  readonly altText?: string | undefined;
  readonly location: DocxDocumentLocation;
}

export interface XlsxExtractedBlock {
  readonly format: "xlsx";
  readonly kind: string;
  readonly sheetId: string;
  readonly sheetName: string;
  readonly sheetIndex: number;
  readonly row: number;
  readonly segmentIndex: number;
  readonly hasMore: boolean;
  readonly startCol: number;
  readonly endCol: number;
  readonly text: string;
  readonly cells: ProtocolXlsxExtractedBlock["cells"];
  readonly mergesComplete: boolean;
  readonly location: XlsxDocumentLocation;
}

export interface PptxExtractedBlock {
  readonly format: "pptx";
  readonly kind: string;
  readonly slideIndex: number;
  readonly slidePart: string;
  readonly hidden: boolean;
  readonly text: string;
  readonly objects: readonly unknown[];
  readonly notes: unknown | null;
  readonly deduplicatedSources: readonly string[];
  readonly unknownObjects: readonly unknown[];
  readonly location: PptxDocumentLocation;
}

export interface PdfExtractedBlockItem {
  readonly format: "pdf";
  readonly id: string;
  readonly kind: string;
  readonly page: number;
  readonly pageId: string;
  readonly width: number;
  readonly height: number;
  readonly cropBox: readonly number[];
  readonly rotation: number;
  readonly displayMatrix: ProtocolPdfMatrix;
  readonly text: string;
  readonly quad: readonly number[];
  readonly lines: readonly PdfExtractedLine[];
  readonly reason: string | null;
  readonly uncertainColumns: boolean;
  readonly diagnostics: readonly string[];
  readonly textComplete: boolean;
  readonly displayComplete: boolean;
  readonly location: PdfDocumentLocation;
}

export type ExtractedBlock =
  | DocxExtractedBlock
  | XlsxExtractedBlock
  | PptxExtractedBlock
  | PdfExtractedBlockItem;

export interface XlsxExtractedRowSegment extends ProtocolXlsxExtractedRowSegment {
  readonly location: XlsxDocumentLocation;
}

export interface XlsxRowBatch {
  readonly sheetId: string;
  readonly rows: readonly XlsxExtractedRowSegment[];
  readonly nextRow: number | null;
  readonly nextCol: number | null;
  readonly nextSegmentIndex: number | null;
  readonly done: boolean;
  readonly truncated: boolean;
  readonly endReason: string;
  readonly mergesComplete: boolean;
  readonly revision: number;
}

export interface StructuredSearchHit {
  readonly format: OfficeFormat;
  readonly excerpt: string;
  readonly match?: string | undefined;
  readonly location: DocumentLocation;
  readonly quads?: readonly (readonly number[])[] | undefined;
}

export interface SearchTextSummary {
  readonly truncated: boolean;
  readonly endReason: string;
  readonly returnedCount: number;
}

export interface SearchTextStream extends AsyncIterable<StructuredSearchHit> {
  readonly summary: Promise<SearchTextSummary>;
  [Symbol.asyncIterator](): AsyncGenerator<
    StructuredSearchHit,
    SearchTextSummary,
    undefined
  >;
}
