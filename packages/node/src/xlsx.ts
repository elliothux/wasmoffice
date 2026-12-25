import type { XlsxCommand, XlsxQuery, XlsxResult } from "@wasmoffice/xlsx/core";
import { DocumentError, type InspectReport } from "@wasmoffice/wasm";
import {
  streamBlocks,
  streamSearchText,
  streamXlsxRows,
  type ExtractBlocksOptions,
  type ExtractXlsxRowsOptions,
  type SearchTextOptions,
  type SearchTextStream,
  type XlsxExtractedBlock,
  type XlsxRowBatch,
} from "./extract.js";
import {
  inspectOpenSession,
  type NodeSessionInspectOptions,
} from "./inspect.js";
import {
  assertValidByteBudget,
  type NodeCallOptions,
  type NodeOpenInput,
  type NodeSaveBytesOptions,
  type NodeSaveOptions,
  type NodeSaveTarget,
  type NodeStreamSaveOptions,
} from "./io.js";
import {
  NodeSessionHandle,
  registerSessionOwner,
  type NodeCreateWithPluginsOptions,
  type NodeOpenWithPluginsOptions,
  type TransactionBuilder,
  type TransactionOptions,
  type TransactionPreview,
  type TransactionResult,
} from "./pool.js";
import type { PluginCommandRecord } from "./plugins.js";
import {
  renderPages,
  renderTarget,
  renderThumbnail,
  type RenderedImage,
  type RenderOptions,
  type RenderPagesOptions,
  type RenderThumbnailOptions,
} from "./render.js";

export interface XlsxSheetInfo {
  readonly id: string;
  readonly name: string;
  readonly visible: string;
}

export type XlsxCellInput = string | number | boolean | null;

export interface XlsxCellSnapshot {
  readonly address: string;
  readonly kind: string;
  readonly value: string | number | boolean | null;
  readonly formula: string | null;
  readonly display: string;
}

export interface XlsxRecalculateOptions extends NodeCallOptions {
  readonly date?: string;
}

export interface XlsxExportPdfOptions extends NodeCallOptions {
  readonly sheet?: string;
  readonly profile?: Readonly<Record<string, string>>;
  readonly maxBytes?: number;
}

export type XlsxCreateOptions = NodeCreateWithPluginsOptions;
export type XlsxOpenOptions = NodeOpenWithPluginsOptions;

/** High-level Node.js SDK session for Excel (XLSX) workbooks. */
export class Xlsx {
  readonly format = "xlsx" as const;
  private readonly handle: NodeSessionHandle;

  private constructor(handle: NodeSessionHandle) {
    this.handle = handle;
    registerSessionOwner(this, handle);
  }

  static async create(options?: XlsxCreateOptions): Promise<Xlsx> {
    const { handle } = await NodeSessionHandle.create("xlsx", options);
    return new Xlsx(handle);
  }

  static async open(
    input: NodeOpenInput,
    options?: XlsxOpenOptions,
  ): Promise<Xlsx> {
    const { handle } = await NodeSessionHandle.open("xlsx", input, options);
    return new Xlsx(handle);
  }

  get revision(): number {
    return this.handle.revision;
  }

  get isClosed(): boolean {
    return this.handle.isClosed;
  }

  inspect(options?: NodeSessionInspectOptions): Promise<InspectReport> {
    return inspectOpenSession(this.handle, options);
  }

  renderThumbnail(options?: RenderThumbnailOptions): Promise<RenderedImage> {
    return renderThumbnail(this.handle, options);
  }

  render(options: RenderOptions): Promise<RenderedImage> {
    return renderTarget(this.handle, options);
  }

  renderPages(options?: RenderPagesOptions): AsyncIterable<RenderedImage> {
    return renderPages(this.handle, options);
  }

  blocks(options?: ExtractBlocksOptions): AsyncIterable<XlsxExtractedBlock> {
    return streamBlocks(
      this.handle,
      options,
    ) as AsyncIterable<XlsxExtractedBlock>;
  }

  rows(options: ExtractXlsxRowsOptions): AsyncIterable<XlsxRowBatch> {
    return streamXlsxRows(this.handle, options);
  }

  searchText(query: string, options?: SearchTextOptions): SearchTextStream {
    return streamSearchText(this.handle, query, options);
  }

  execute<C extends XlsxCommand>(
    command: C,
    options?: NodeCallOptions,
  ): Promise<XlsxResult<C>> {
    return this.handle.executeCommand<XlsxResult<C>>(command, {
      ...options,
      ensureBundledFonts:
        "profile" in command || command.operation === "exportXlsxPdf",
    });
  }

  async sheets(options?: NodeCallOptions): Promise<readonly XlsxSheetInfo[]> {
    const query = await this.handle.executeRaw<XlsxQuery>(
      { operation: "queryXlsx" },
      options,
    );
    return query.sheets.map((sheet) => ({
      id: sheet.id,
      name: sheet.name,
      visible: sheet.state,
    }));
  }

  async getCell(
    sheet: string,
    address: string,
    options?: NodeCallOptions,
  ): Promise<XlsxCellSnapshot> {
    return await this.handle.executeRaw<XlsxCellSnapshot>(
      { operation: "getXlsxCell", sheet, address },
      options,
    );
  }

  /** Write a cell value. String inputs are stored literally (`literal: true`); use `setFormula()` for formulas. */
  async setCell(
    sheet: string,
    address: string,
    value: XlsxCellInput,
    options?: NodeCallOptions,
  ): Promise<XlsxCellSnapshot> {
    if (typeof value === "number" && !Number.isFinite(value)) {
      throw new DocumentError(
        "invalid-operation",
        "Numeric cell value must be finite",
        "",
        -1,
        "input",
      );
    }
    let text: string;
    let literal: boolean;
    if (value === null) {
      text = "";
      literal = false;
    } else if (typeof value === "string") {
      // Strings are always stored literally so leading "=" is never evaluated as a formula.
      text = value;
      literal = true;
    } else if (typeof value === "boolean") {
      text = value ? "TRUE" : "FALSE";
      literal = false;
    } else {
      text = String(value);
      literal = false;
    }
    return await this.handle.runExclusive(async (tx) => {
      const res = await tx.executeRaw<{
        revision: number;
        cell: XlsxCellSnapshot;
      }>(
        {
          operation: "setXlsxCell",
          revision: tx.revision,
          sheet,
          address,
          value: text,
          literal,
        },
        { ...options, runPlugins: true },
      );
      tx.setRevision(res.revision);
      return res.cell;
    }, options);
  }

  async setFormula(
    sheet: string,
    address: string,
    formula: string,
    options?: NodeCallOptions,
  ): Promise<XlsxCellSnapshot> {
    return await this.handle.runExclusive(async (tx) => {
      const res = await tx.executeRaw<{
        revision: number;
        cell: XlsxCellSnapshot;
      }>(
        {
          operation: "setXlsxFormula",
          revision: tx.revision,
          sheet,
          address,
          formula,
        },
        { ...options, runPlugins: true },
      );
      tx.setRevision(res.revision);
      return res.cell;
    }, options);
  }

  recalculate(options?: XlsxRecalculateOptions): Promise<number> {
    return this.handle.runExclusive(async (tx) => {
      const query = await tx.executeRaw<XlsxQuery>(
        {
          operation: "recalculateXlsx",
          revision: tx.revision,
          ...(options?.date !== undefined ? { date: options.date } : {}),
        },
        { ...options, runPlugins: true },
      );
      tx.setRevision(query.revision);
      return query.revision;
    }, options);
  }

  exportPdf(options?: XlsxExportPdfOptions): Promise<Uint8Array> {
    if (options?.maxBytes !== undefined) {
      try {
        assertValidByteBudget(options.maxBytes, "maxBytes");
      } catch (error) {
        return Promise.reject(error);
      }
    }
    // Exporting PDF does not advance the XLSX save revision.
    return this.handle.runExclusive(async (tx) => {
      return await tx.executeRaw<Uint8Array>(
        {
          operation: "exportXlsxDocumentPdf",
          revision: tx.revision,
          ...(options?.sheet !== undefined ? { sheet: options.sheet } : {}),
          ...(options?.profile !== undefined
            ? { profile: options.profile }
            : {}),
          ...(options?.maxBytes !== undefined
            ? { outputBytes: options.maxBytes }
            : {}),
        },
        { ...options, ensureBundledFonts: true },
      );
    }, options);
  }

  transaction<TCommand extends PluginCommandRecord = PluginCommandRecord>(
    label: string,
    fn: (tx: TransactionBuilder<TCommand>) => void | Promise<void>,
    options?: TransactionOptions,
  ): Promise<TransactionResult> {
    return this.handle.transaction<TCommand>(label, fn, options);
  }

  previewTransaction<
    TCommand extends PluginCommandRecord = PluginCommandRecord,
  >(
    label: string,
    fn: (tx: TransactionBuilder<TCommand>) => void | Promise<void>,
    options?: TransactionOptions,
  ): Promise<TransactionPreview> {
    return this.handle.previewTransaction<TCommand>(label, fn, options);
  }

  commitPreview(
    preview: TransactionPreview,
    options?: NodeCallOptions,
  ): Promise<TransactionResult> {
    return this.handle.commitPreview(preview, options);
  }

  undo(options?: NodeCallOptions): Promise<number> {
    return this.handle.runExclusive(async (tx) => {
      const query = await tx.executeRaw<XlsxQuery>(
        { operation: "undoXlsx", revision: tx.revision },
        { ...options, runPlugins: true },
      );
      tx.setRevision(query.revision);
      return query.revision;
    }, options);
  }

  redo(options?: NodeCallOptions): Promise<number> {
    return this.handle.runExclusive(async (tx) => {
      const query = await tx.executeRaw<XlsxQuery>(
        { operation: "redoXlsx", revision: tx.revision },
        { ...options, runPlugins: true },
      );
      tx.setRevision(query.revision);
      return query.revision;
    }, options);
  }

  save(path: string | URL, options?: NodeSaveOptions): Promise<string> {
    return this.handle.save(path, options);
  }

  saveBytes(options?: NodeSaveBytesOptions): Promise<Uint8Array> {
    return this.handle.saveBytes(options);
  }

  saveTo(
    target: NodeSaveTarget,
    options?: NodeStreamSaveOptions,
  ): Promise<void> {
    return this.handle.saveTo(target, options);
  }

  close(): Promise<void> {
    return this.handle.close();
  }
}
