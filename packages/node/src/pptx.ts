import type { PptxCommand, PptxQuery, PptxResult } from "@wasmoffice/pptx/core";
import { DocumentError, type InspectReport } from "@wasmoffice/wasm";
import {
  streamBlocks,
  streamSearchText,
  type ExtractBlocksOptions,
  type PptxExtractedBlock,
  type SearchTextOptions,
  type SearchTextStream,
} from "./extract.js";
import {
  inspectOpenSession,
  type NodeSessionInspectOptions,
} from "./inspect.js";
import {
  assertValidByteBudget,
  maxNodePptxReplaceImageBytes,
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

export interface PptxSlideSummary {
  readonly id: string;
  readonly index: number;
  readonly hidden: boolean;
  readonly title: string;
  readonly objects: readonly {
    readonly id: string;
    readonly kind: string;
    readonly name: string;
    readonly text: string;
  }[];
}

export interface PptxReplaceOptions extends NodeCallOptions {
  readonly slide?: string;
  readonly matchCase?: boolean;
  readonly wholeWord?: boolean;
  readonly profile?: Readonly<Record<string, string>>;
}

export interface PptxReplaceImageInput {
  readonly slide: string;
  readonly object: string;
  readonly bytes: Uint8Array;
}

export interface PptxExportPdfOptions extends NodeCallOptions {
  readonly all?: boolean;
  readonly hidden?: boolean;
  readonly profile?: Readonly<Record<string, string>>;
  readonly maxBytes?: number;
}

export type PptxCreateOptions = NodeCreateWithPluginsOptions;
export type PptxOpenOptions = NodeOpenWithPluginsOptions;

/** High-level Node.js SDK session for PowerPoint (PPTX) presentations. */
export class Pptx {
  readonly format = "pptx" as const;
  private readonly handle: NodeSessionHandle;

  private constructor(handle: NodeSessionHandle) {
    this.handle = handle;
    registerSessionOwner(this, handle);
  }

  static async create(options?: PptxCreateOptions): Promise<Pptx> {
    const { handle } = await NodeSessionHandle.create("pptx", options);
    return new Pptx(handle);
  }

  static async open(
    input: NodeOpenInput,
    options?: PptxOpenOptions,
  ): Promise<Pptx> {
    const { handle } = await NodeSessionHandle.open("pptx", input, options);
    return new Pptx(handle);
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

  blocks(options?: ExtractBlocksOptions): AsyncIterable<PptxExtractedBlock> {
    return streamBlocks(
      this.handle,
      options,
    ) as AsyncIterable<PptxExtractedBlock>;
  }

  searchText(query: string, options?: SearchTextOptions): SearchTextStream {
    return streamSearchText(this.handle, query, options);
  }

  execute<C extends PptxCommand>(
    command: C,
    options?: NodeCallOptions,
  ): Promise<PptxResult<C>> {
    return this.handle.executeCommand<PptxResult<C>>(command, {
      ...options,
      ensureBundledFonts: "profile" in command,
    });
  }

  async slides(
    options?: NodeCallOptions,
  ): Promise<readonly PptxSlideSummary[]> {
    const query = await this.handle.executeRaw<PptxQuery>(
      { operation: "queryPptx" },
      options,
    );
    const activeObjects = query.objects.map((obj) => ({
      id: obj.id,
      kind: obj.kind,
      name: obj.name,
      text: obj.text,
    }));
    return query.slides.map((slide, index) => ({
      id: slide.id,
      index,
      hidden: slide.hidden,
      title: slide.title,
      objects: slide.id === query.slide ? activeObjects : [],
    }));
  }

  replaceAllText(
    search: string,
    replacement: string,
    options?: PptxReplaceOptions,
  ): Promise<{ readonly revision: number; readonly replacements: number }> {
    return this.handle.runExclusive(async (tx) => {
      const res = await tx.executeRaw<{
        replacements: number;
        state: PptxQuery;
      }>(
        {
          operation: "replaceAllPptx",
          revision: tx.revision,
          text: search,
          replacement,
          ...(options?.slide !== undefined ? { slide: options.slide } : {}),
          ...(options?.matchCase !== undefined
            ? { matchCase: options.matchCase }
            : {}),
          ...(options?.wholeWord !== undefined
            ? { wholeWord: options.wholeWord }
            : {}),
          ...(options?.profile !== undefined
            ? { profile: options.profile }
            : {}),
        },
        { ...options, ensureBundledFonts: true, runPlugins: true },
      );
      tx.setRevision(res.state.revision);
      return {
        revision: res.state.revision,
        replacements: res.replacements,
      };
    }, options);
  }

  replaceImage(
    target: PptxReplaceImageInput,
    options?: NodeCallOptions,
  ): Promise<number> {
    let bytes: Uint8Array;
    try {
      if (!(target.bytes instanceof Uint8Array)) {
        throw new DocumentError(
          "invalid-operation",
          "Image bytes must be a Uint8Array",
          "",
          -1,
          "input",
        );
      }
      if (target.bytes.byteLength > maxNodePptxReplaceImageBytes) {
        throw new DocumentError(
          "limit-exceeded",
          `Image bytes exceed maximum budget (${maxNodePptxReplaceImageBytes} bytes)`,
          "",
          -1,
          "input",
        );
      }
      bytes = Uint8Array.from(target.bytes);
    } catch (error) {
      return Promise.reject(error);
    }
    return this.handle.runExclusive(async (tx) => {
      const next = await tx.executeRaw<PptxQuery>(
        {
          operation: "replacePptxObjectImage",
          revision: tx.revision,
          slide: target.slide,
          object: target.object,
          bytes,
        },
        { ...options, runPlugins: true },
      );
      tx.setRevision(next.revision);
      return next.revision;
    }, options);
  }

  exportPdf(options?: PptxExportPdfOptions): Promise<Uint8Array> {
    if (options?.maxBytes !== undefined) {
      try {
        assertValidByteBudget(options.maxBytes, "maxBytes");
      } catch (error) {
        return Promise.reject(error);
      }
    }
    // Exporting PDF does not advance the PPTX save revision.
    return this.handle.runExclusive(async (tx) => {
      return await tx.executeRaw<Uint8Array>(
        {
          operation: "exportPptxPdf",
          revision: tx.revision,
          all: options?.all ?? true,
          hidden: options?.hidden ?? false,
          profile: options?.profile ?? {},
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
      const query = await tx.executeRaw<PptxQuery>(
        { operation: "undoPptx", revision: tx.revision },
        { ...options, runPlugins: true },
      );
      tx.setRevision(query.revision);
      return query.revision;
    }, options);
  }

  redo(options?: NodeCallOptions): Promise<number> {
    return this.handle.runExclusive(async (tx) => {
      const query = await tx.executeRaw<PptxQuery>(
        { operation: "redoPptx", revision: tx.revision },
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
