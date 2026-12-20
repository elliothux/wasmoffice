import type { PdfClient } from "./pdf.js";
import type { PdfCanvas } from "./pdf-canvas.js";
import type {
  PdfQuery,
  PdfLayout,
  PdfFieldDesign,
  PdfPlacement,
  PdfOfficeBudget,
  PdfOfficeConversion,
  PdfRedactionRegion,
  PdfRedactionPreview,
  PdfAnnotationStyle,
  PdfEncryptionOptions,
} from "../core/pdf.js";
import type {
  EditorOutput,
  EditorState,
} from "@wasmoffice/web-core/editor-state";
import { pdfFieldValueCommand, type EditCommand } from "./pdf-draft.js";
import { pdfPageImages } from "./pdf-output.js";
import { preparePdfOutputImages } from "./pdf-output-images.js";
import { drawRedactionPreview } from "./pdf-redaction.js";

/** SDK operations share the editor's transaction and draft barriers. */
interface PdfOperationHost {
  state(): PdfQuery;
  view(): {
    layout: PdfLayout | undefined;
    surface: PdfCanvas;
    scale: number;
    closed: boolean;
    closing: boolean;
  };
  checkDraft(): void;
  cancelSearch(): void;
  commit(
    command: (revision: number) => EditCommand | Promise<EditCommand>,
  ): Promise<PdfQuery>;
  enqueue<T>(action: () => Promise<T>, output?: boolean): Promise<T>;
  output(
    revision: number,
    format: EditorOutput["format"],
    bytes: Uint8Array,
    canConfirmSave?: boolean,
  ): EditorOutput;
  warnings(warnings: readonly string[]): void;
}

export async function savePdfOutput(
  client: PdfClient,
  { revision, contentRevision }: PdfQuery,
  observable: Pick<EditorState<unknown>, "output">,
): Promise<EditorOutput> {
  if (client.rangeBacked) {
    const fileHandle = client.takeHostSave();
    return observable.output(
      revision,
      "pdf",
      new Uint8Array(),
      true,
      contentRevision,
      undefined,
      {
        stream: client.streamSave(revision),
        ...(fileHandle ? { fileHandle } : {}),
      },
    );
  }
  const output = await client.execute({ operation: "savePdf", revision });
  return observable.output(
    output.revision,
    "pdf",
    output.bytes,
    true,
    contentRevision,
  );
}

export function createPdfOperations(
  client: PdfClient,
  profile: Record<string, string>,
  host: PdfOperationHost,
) {
  return {
    saveEncryptedPdf(options: PdfEncryptionOptions): Promise<EditorOutput> {
      host.checkDraft();
      return host.enqueue(async () => {
        const result = await client.execute({
          ...options,
          operation: "saveEncryptedPdf",
          revision: host.state().revision,
        });
        return host.output(result.revision, "pdf", result.bytes);
      }, true);
    },

    clearRedactionPreview(): void {
      const view = host.view();
      if (!view.closed && !view.closing) view.surface.clearOverlay(view.scale);
    },
    insertStamp(
      bytes: Uint8Array,
      signature = false,
      style?: PdfAnnotationStyle,
    ): Promise<PdfQuery> {
      host.checkDraft();
      host.cancelSearch();
      return host.commit((revision) => {
        const state = host.state();
        const page = state.pages.find(({ id }) => id === state.page)!;
        return {
          operation: "insertPdfRasterStamp",
          revision,
          page: page.id,
          pageSize: { width: page.width, height: page.height },
          bytes,
          signature,
          style,
        };
      });
    },

    async convertOffice(
      format: "docx" | "xlsx" | "pptx",
      acceptLoss = false,
      pages = host.state().pages.map((page) => page.id),
      budget?: PdfOfficeBudget,
    ): Promise<PdfOfficeConversion & { output: EditorOutput | null }> {
      host.checkDraft();
      return host.enqueue(async () => {
        const revision = host.state().revision;
        await preparePdfOutputImages(client, revision, pages, profile);
        const limits =
          budget ??
          (await client.execute({ operation: "defaultPdfOfficeBudget" }));
        const result = await client.execute({
          operation: "convertPdfOffice",
          revision,
          format,
          pages,
          acceptLoss,
          budget: limits,
          profile: profile,
        });
        return {
          ...result,
          output: result.bytes
            ? host.output(result.revision, format, result.bytes)
            : null,
        };
      }, true);
    },

    async previewRedaction(
      regions: PdfRedactionRegion[],
    ): Promise<PdfRedactionPreview> {
      host.checkDraft();
      return host.enqueue(async () => {
        const revision = host.state().revision;
        await preparePdfOutputImages(
          client,
          revision,
          host.state().pages.map((page) => page.id),
          profile,
        );
        const preview = await client.execute({
          operation: "previewPdfRedaction",
          revision,
          regions,
          profile: profile,
        });
        const view = host.view();
        if (view.layout)
          drawRedactionPreview(
            view.surface,
            preview,
            host.state().page,
            view.scale,
          );
        return preview;
      }, true);
    },

    async exportRedaction(
      regions: PdfRedactionRegion[],
    ): Promise<{ output: EditorOutput; warnings: readonly string[] }> {
      host.checkDraft();
      return host.enqueue(async () => {
        const revision = host.state().revision;
        await preparePdfOutputImages(
          client,
          revision,
          host.state().pages.map((page) => page.id),
          profile,
        );
        const result = await client.execute({
          operation: "exportPdfRedaction",
          revision,
          regions,
          profile: profile,
        });
        return {
          output: host.output(result.revision, "pdf", result.bytes, false),
          warnings: result.warnings,
        };
      }, true);
    },

    splitPage(regions: PdfPlacement[]): Promise<PdfQuery> {
      host.checkDraft();
      host.cancelSearch();
      return host.commit((revision) => ({
        operation: "splitPdfPage",
        revision,
        page: host.state().page,
        regions,
      }));
    },

    splitPageGrid(columns: number, rows: number): Promise<PdfQuery> {
      host.checkDraft();
      host.cancelSearch();
      return host.commit((revision) => ({
        operation: "splitPdfPageGrid",
        revision,
        page: host.state().page,
        columns,
        rows,
      }));
    },

    nupPages(
      pages: string[],
      columns: number,
      rows: number,
      width: number,
      height: number,
    ): Promise<PdfQuery> {
      host.checkDraft();
      host.cancelSearch();
      return host.commit((revision) => ({
        operation: "nupPdfPages",
        revision,
        pages,
        columns,
        rows,
        width,
        height,
      }));
    },

    copyField(
      field: string,
      name: string,
      dx = 20,
      dy = 20,
    ): Promise<PdfQuery> {
      host.checkDraft();
      host.cancelSearch();
      return host.commit((revision) => ({
        operation: "duplicatePdfField",
        revision,
        field,
        name,
        dx,
        dy,
      }));
    },

    renameField(field: string, name: string): Promise<PdfQuery> {
      host.checkDraft();
      host.cancelSearch();
      return host.commit((revision) => ({
        operation: "renamePdfField",
        revision,
        field,
        name,
      }));
    },

    removeField(field: string): Promise<PdfQuery> {
      host.checkDraft();
      host.cancelSearch();
      return host.commit((revision) => ({
        operation: "deletePdfField",
        revision,
        field,
      }));
    },

    async splitFiles(
      groups = host.state().pages.map((page) => [page.id]),
    ): Promise<readonly { name: string; output: EditorOutput }[]> {
      host.checkDraft();
      return host.enqueue(async () => {
        const result = await client.execute({
          operation: "splitPdfFiles",
          revision: host.state().revision,
          groups,
        });
        return result.files.map((file) => ({
          name: file.name,
          output: host.output(result.revision, "pdf", file.bytes, false),
        }));
      }, true);
    },

    async exportPageImages(
      format: "png" | "jpeg" = "png",
      pages = host.state().pages.map((page) => page.id),
      scale = 1,
      outputBytes = client.inputLimits().exportBytes,
    ): Promise<readonly EditorOutput[]> {
      host.checkDraft();
      return host.enqueue(async () => {
        const revision = host.state().revision;
        const buffers = await pdfPageImages(
          client,
          revision,
          pages,
          profile,
          format,
          scale,
          outputBytes,
          () => {
            if (host.view().closed) throw new Error("Editor is disposed");
          },
        );
        return buffers.map((bytes) => host.output(revision, format, bytes));
      }, true);
    },

    async exportText(
      format: "html" | "markdown",
      pages = host.state().pages.map((page) => page.id),
    ): Promise<{ output: EditorOutput; warnings: readonly string[] }> {
      host.checkDraft();
      return host.enqueue(async () => {
        await preparePdfOutputImages(
          client,
          host.state().revision,
          pages,
          profile,
          false,
        );
        const result = await client.execute({
          operation: "exportPdfText",
          revision: host.state().revision,
          pages,
          format,
          profile: profile,
        });
        host.warnings(result.warnings);
        return {
          output: host.output(result.revision, format, result.bytes),
          warnings: result.warnings,
        };
      }, true);
    },

    async movePage(
      delta: number,
      selected?: readonly string[],
    ): Promise<PdfQuery> {
      host.checkDraft();
      host.cancelSearch();
      return host.commit((revision) => {
        const pages = host.state().pages.map((page) => page.id);
        if (selected) {
          const targets = new Set(selected);
          const indices = pages.flatMap((page, index) =>
            targets.has(page) ? [index] : [],
          );
          const boundary = delta < 0 ? indices[0] : indices.at(-1);
          if (
            indices.length !== selected.length ||
            boundary === undefined ||
            Math.abs(delta) !== 1 ||
            boundary + delta < 0 ||
            boundary + delta >= pages.length
          )
            throw new Error("PDF pages cannot move further");
          if (delta > 0) indices.reverse();
          for (const index of indices) {
            const next = index + delta;
            [pages[index], pages[next]] = [pages[next]!, pages[index]!];
          }
          return { operation: "reorderPdfPages", revision, pages };
        }
        const index = pages.indexOf(host.state().page),
          next = index + delta;
        if (!Number.isInteger(delta) || next < 0 || next >= pages.length)
          throw new Error("PDF page cannot move further");
        [pages[index], pages[next]] = [pages[next]!, pages[index]!];
        return { operation: "reorderPdfPages", revision, pages };
      });
    },

    async rotate(degrees: number, selected?: string[]): Promise<PdfQuery> {
      host.checkDraft();
      host.cancelSearch();
      return host.commit((revision) => ({
        operation: "rotatePdfPages",
        revision,
        pages: selected ?? [host.state().page],
        degrees,
      }));
    },

    async insertPages(
      bytes: Uint8Array,
      index = host.state().pages.length,
      pages: string[] = [],
    ): Promise<PdfQuery> {
      host.checkDraft();
      host.cancelSearch();
      return host.commit((revision) => ({
        operation: "insertPdfPages",
        revision,
        bytes,
        index,
        pages,
      }));
    },

    async insertBlankPage(width = 595, height = 842): Promise<PdfQuery> {
      host.checkDraft();
      host.cancelSearch();
      const index =
        host.state().pages.findIndex((page) => page.id === host.state().page) +
        1;
      return host.commit((revision) => ({
        operation: "insertBlankPdfPage",
        revision,
        index,
        width,
        height,
      }));
    },

    async cropPage(
      x: number,
      y: number,
      width: number,
      height: number,
    ): Promise<PdfQuery> {
      host.checkDraft();
      host.cancelSearch();
      return host.commit((revision) => ({
        operation: "cropPdfPage",
        revision,
        page: host.state().page,
        x,
        y,
        width,
        height,
      }));
    },

    async resizePage(
      width: number,
      height: number,
      scaleContent: boolean,
      anchor: "top-left" | "center" = "top-left",
    ): Promise<PdfQuery> {
      host.checkDraft();
      host.cancelSearch();
      return host.commit((revision) => ({
        operation: "resizePdfPage",
        revision,
        page: host.state().page,
        width,
        height,
        scaleContent,
        anchor,
      }));
    },

    async replacePage(bytes: Uint8Array): Promise<PdfQuery> {
      host.checkDraft();
      host.cancelSearch();
      return host.commit((revision) => ({
        operation: "replacePdfPages",
        revision,
        bytes,
        pages: [],
        index: host
          .state()
          .pages.findIndex((page) => page.id === host.state().page),
        replace: [host.state().page],
      }));
    },

    async extractPages(pages = [host.state().page]): Promise<EditorOutput> {
      host.checkDraft();
      return host.enqueue(async () => {
        const output = await client.execute({
          operation: "extractPdfPages",
          revision: host.state().revision,
          pages,
        });
        return host.output(output.revision, "pdf", output.bytes, false);
      }, true);
    },

    async deletePage(selected?: string[]): Promise<PdfQuery> {
      host.checkDraft();
      host.cancelSearch();
      return host.commit((revision) => ({
        operation: "deletePdfPages",
        revision,
        pages: selected ?? [host.state().page],
      }));
    },

    addNote(
      page: string,
      x: number,
      y: number,
      text: string,
    ): Promise<PdfQuery> {
      host.checkDraft();
      return host.commit((revision) => ({
        operation: "addPdfNote",
        revision,
        page,
        x,
        y,
        text,
      }));
    },

    createField(spec: PdfFieldDesign): Promise<PdfQuery> {
      host.checkDraft();
      return host.commit((revision) => ({
        operation: "createPdfField",
        revision,
        page: host.state().page,
        spec,
        profile: profile,
      }));
    },

    setFieldValue(
      field: string,
      value: string | boolean | string[],
    ): Promise<PdfQuery> {
      host.checkDraft();
      return host.commit((revision) =>
        pdfFieldValueCommand(revision, field, value, profile),
      );
    },

    updateAnnotation(
      page: string,
      annotation: string,
      text: string,
    ): Promise<PdfQuery> {
      host.checkDraft();
      return host.commit((revision) => ({
        operation: "updatePdfAnnotation",
        revision,
        page,
        annotation,
        text,
      }));
    },

    async highlight(
      kind: "Highlight" | "Underline" | "StrikeOut" = "Highlight",
    ): Promise<PdfQuery> {
      host.checkDraft();
      host.cancelSearch();
      return host.commit((revision) => {
        const layout = host.view().layout;
        if (!layout) throw new Error("PDF page is not displayed");
        return {
          operation: "markPdfText",
          kind,
          revision,
          layoutId: layout.id,
        };
      });
    },
  };
}
