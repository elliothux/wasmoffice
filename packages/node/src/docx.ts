import type { DocxCommand, DocxResult, EditState } from "@wasmoffice/docx/core";
import { DocumentError, type InspectReport } from "@wasmoffice/wasm";
import {
  streamBlocks,
  streamSearchText,
  type DocxExtractedBlock,
  type ExtractBlocksOptions,
  type SearchTextOptions,
  type SearchTextStream,
} from "./extract.js";
import {
  inspectOpenSession,
  type NodeSessionInspectOptions,
} from "./inspect.js";
import {
  assertValidByteBudget,
  type NodeCallOptions,
  type NodeCreateOptions,
  type NodeOpenInput,
  type NodeOpenOptions,
  type NodeSaveBytesOptions,
  type NodeSaveOptions,
  type NodeSaveTarget,
  type NodeStreamSaveOptions,
} from "./io.js";
import { NodeSessionHandle, registerSessionOwner } from "./pool.js";
import {
  renderPages,
  renderTarget,
  renderThumbnail,
  type RenderedImage,
  type RenderOptions,
  type RenderPagesOptions,
  type RenderThumbnailOptions,
} from "./render.js";

export interface DocxReplaceOptions extends NodeCallOptions {
  readonly matchCase?: boolean;
  readonly wholeWord?: boolean;
}

export interface DocxReplaceResult {
  readonly revision: number;
  readonly replacements: number;
}

export interface DocxExportPdfOptions extends NodeCallOptions {
  readonly profile?: Readonly<Record<string, string>>;
  readonly maxBytes?: number;
}

/** High-level Node.js SDK session for Word (DOCX) documents. */
export class Docx {
  readonly format = "docx" as const;
  private readonly handle: NodeSessionHandle;

  private constructor(handle: NodeSessionHandle) {
    this.handle = handle;
    registerSessionOwner(this, handle);
  }

  static async create(options?: NodeCreateOptions): Promise<Docx> {
    const { handle } = await NodeSessionHandle.create("docx", options);
    return new Docx(handle);
  }

  static async open(
    input: NodeOpenInput,
    options?: NodeOpenOptions,
  ): Promise<Docx> {
    const { handle } = await NodeSessionHandle.open("docx", input, options);
    return new Docx(handle);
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

  blocks(options?: ExtractBlocksOptions): AsyncIterable<DocxExtractedBlock> {
    return streamBlocks(
      this.handle,
      options,
    ) as AsyncIterable<DocxExtractedBlock>;
  }

  searchText(query: string, options?: SearchTextOptions): SearchTextStream {
    return streamSearchText(this.handle, query, options);
  }

  execute<C extends DocxCommand>(
    command: C,
    options?: NodeCallOptions,
  ): Promise<DocxResult<C>> {
    return this.handle.executeCommand<DocxResult<C>>(command, {
      ...options,
      ensureBundledFonts:
        "profile" in command ||
        command.operation === "shape" ||
        command.operation === "exportPdf",
    });
  }

  async extractText(options?: NodeCallOptions): Promise<string> {
    const result = await this.handle.executeRaw<{ text: string }>(
      { operation: "extractDocxText" },
      options,
    );
    return result.text;
  }

  replaceAllText(
    search: string,
    replacement: string,
    options?: DocxReplaceOptions,
  ): Promise<DocxReplaceResult> {
    if (search.length === 0) {
      return Promise.reject(
        new DocumentError(
          "invalid-operation",
          "Search text must not be empty",
          "",
          -1,
          "input",
        ),
      );
    }
    return this.handle.runExclusive(async (tx) => {
      const res = await tx.executeRaw<{
        replacements: number;
        state: EditState;
      }>(
        {
          operation: "replaceAllDocx",
          revision: tx.revision,
          query: search,
          replacement,
          ...(options?.matchCase !== undefined
            ? { matchCase: options.matchCase }
            : {}),
          ...(options?.wholeWord !== undefined
            ? { wholeWord: options.wholeWord }
            : {}),
        },
        options,
      );
      tx.setRevision(res.state.revision);
      return {
        revision: res.state.revision,
        replacements: res.replacements,
      };
    }, options);
  }

  fillTemplate(
    values: Readonly<Record<string, string>>,
    options?: NodeCallOptions,
  ): Promise<DocxReplaceResult> {
    const entries = Object.entries(values).map(([key, value]) => ({
      key,
      value,
    }));
    return this.handle.runExclusive(async (tx) => {
      const res = await tx.executeRaw<{
        replacements: number;
        state: EditState;
      }>(
        {
          operation: "fillDocxTemplate",
          revision: tx.revision,
          entries,
        },
        options,
      );
      tx.setRevision(res.state.revision);
      return {
        revision: res.state.revision,
        replacements: res.replacements,
      };
    }, options);
  }

  exportPdf(options?: DocxExportPdfOptions): Promise<Uint8Array> {
    if (options?.maxBytes !== undefined) {
      try {
        assertValidByteBudget(options.maxBytes, "maxBytes");
      } catch (error) {
        return Promise.reject(error);
      }
    }
    // Exporting PDF does not advance the DOCX save revision.
    return this.handle.executeRaw<Uint8Array>(
      {
        operation: "exportDocxPdf",
        ...(options?.profile !== undefined ? { profile: options.profile } : {}),
        ...(options?.maxBytes !== undefined
          ? { outputBytes: options.maxBytes }
          : {}),
      },
      { ...options, ensureBundledFonts: true },
    );
  }

  undo(options?: NodeCallOptions): Promise<number> {
    return this.handle.runExclusive(async (tx) => {
      const state = await tx.executeRaw<EditState>(
        { operation: "undoDocx", revision: tx.revision },
        options,
      );
      tx.setRevision(state.revision);
      return state.revision;
    }, options);
  }

  redo(options?: NodeCallOptions): Promise<number> {
    return this.handle.runExclusive(async (tx) => {
      const state = await tx.executeRaw<EditState>(
        { operation: "redoDocx", revision: tx.revision },
        options,
      );
      tx.setRevision(state.revision);
      return state.revision;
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
