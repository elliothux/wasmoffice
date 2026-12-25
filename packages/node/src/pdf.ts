import type { PdfCommand, PdfQuery, PdfResult } from "@wasmoffice/pdf/core";
import { DocumentError, type InspectReport } from "@wasmoffice/wasm";
import {
  streamBlocks,
  streamSearchText,
  type ExtractBlocksOptions,
  type PdfExtractedBlockItem,
  type SearchTextOptions,
  type SearchTextStream,
} from "./extract.js";
import {
  inspectOpenSession,
  type NodeSessionInspectOptions,
} from "./inspect.js";
import type {
  NodeCallOptions,
  NodeOpenInput,
  NodeSaveBytesOptions,
  NodeSaveOptions,
  NodeSaveTarget,
  NodeStreamSaveOptions,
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

export interface PdfPageInfo {
  readonly id: string;
  readonly index: number;
  readonly width: number;
  readonly height: number;
  readonly rotation: number;
}

export interface PdfExtractTextOptions extends NodeCallOptions {
  /** Zero-based page index; omit to extract all pages joined by form-feed/newline. */
  readonly page?: number;
}

export interface PdfSearchOptions extends NodeCallOptions {
  readonly page?: number;
  /** ASCII case-insensitive when false (default: true). Non-ASCII characters match exact code units. */
  readonly matchCase?: boolean;
}

export interface PdfSearchHit {
  readonly page: number;
  readonly pageId: string;
  readonly start: number;
  readonly end: number;
  readonly quads: readonly (readonly number[])[];
}

export type PdfCreateOptions = NodeCreateWithPluginsOptions;
export type PdfOpenOptions = NodeOpenWithPluginsOptions;

/** High-level Node.js SDK session for PDF documents. */
export class Pdf {
  readonly format = "pdf" as const;
  private readonly handle: NodeSessionHandle;

  private constructor(handle: NodeSessionHandle) {
    this.handle = handle;
    registerSessionOwner(this, handle);
  }

  static async create(options?: PdfCreateOptions): Promise<Pdf> {
    const { handle } = await NodeSessionHandle.create("pdf", options);
    return new Pdf(handle);
  }

  static async open(
    input: NodeOpenInput,
    options?: PdfOpenOptions,
  ): Promise<Pdf> {
    const { handle } = await NodeSessionHandle.open("pdf", input, options);
    return new Pdf(handle);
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

  blocks(options?: ExtractBlocksOptions): AsyncIterable<PdfExtractedBlockItem> {
    return streamBlocks(
      this.handle,
      options,
    ) as AsyncIterable<PdfExtractedBlockItem>;
  }

  searchText(query: string, options?: SearchTextOptions): SearchTextStream {
    return streamSearchText(this.handle, query, options);
  }

  execute<C extends PdfCommand>(
    command: C,
    options?: NodeCallOptions,
  ): Promise<PdfResult<C>> {
    return this.handle.executeCommand<PdfResult<C>>(command, {
      ...options,
      ensureBundledFonts: command.operation === "renderPdfPage",
    });
  }

  async pages(options?: NodeCallOptions): Promise<readonly PdfPageInfo[]> {
    const query = await this.handle.executeRaw<PdfQuery>(
      { operation: "queryPdf" },
      options,
    );
    return query.pages.map((page, index) => ({
      id: page.id,
      index,
      width: page.width,
      height: page.height,
      rotation: page.rotate,
    }));
  }

  extractText(options?: PdfExtractTextOptions): Promise<string> {
    return this.handle.runExclusive(async (tx) => {
      const res = await tx.executeRaw<{ text: string }>(
        {
          operation: "extractPdfDocumentText",
          revision: tx.revision,
          ...(options?.page !== undefined ? { page: options.page } : {}),
        },
        { ...options, ensureBundledFonts: true },
      );
      return res.text;
    }, options);
  }

  search(
    term: string,
    options?: PdfSearchOptions,
  ): Promise<readonly PdfSearchHit[]> {
    return this.handle.runExclusive(async (tx) => {
      const res = await tx.executeRaw<{ hits: readonly PdfSearchHit[] }>(
        {
          operation: "searchPdfDocument",
          revision: tx.revision,
          query: term,
          ...(options?.page !== undefined ? { page: options.page } : {}),
          ...(options?.matchCase !== undefined
            ? { matchCase: options.matchCase }
            : {}),
        },
        { ...options, ensureBundledFonts: true },
      );
      return res.hits;
    }, options);
  }

  rotatePages(
    pages: readonly (string | number)[],
    degrees: number,
    options?: NodeCallOptions,
  ): Promise<number> {
    if (!Number.isFinite(degrees)) {
      return Promise.reject(
        new DocumentError(
          "invalid-operation",
          `Rotation degrees must be 90, 180, 270, or -90; got ${degrees}`,
          "",
          -1,
          "input",
        ),
      );
    }
    return this.handle.runExclusive(async (tx) => {
      const next = await tx.executeRaw<PdfQuery>(
        {
          operation: "rotatePdfDocumentPages",
          revision: tx.revision,
          pages,
          degrees,
        },
        { ...options, runPlugins: true },
      );
      tx.setRevision(next.revision);
      return next.revision;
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
      const query = await tx.executeRaw<PdfQuery>(
        { operation: "undoPdf", revision: tx.revision },
        { ...options, runPlugins: true },
      );
      tx.setRevision(query.revision);
      return query.revision;
    }, options);
  }

  redo(options?: NodeCallOptions): Promise<number> {
    return this.handle.runExclusive(async (tx) => {
      const query = await tx.executeRaw<PdfQuery>(
        { operation: "redoPdf", revision: tx.revision },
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
