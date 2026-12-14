import type { FoundationClient } from "./foundation.js";
import type { EditState } from "../core/foundation.js";
import { assertDocxSelection } from "./document-selection.js";
import type { DocumentEditor } from "./editor.js";
import type { DocxTableEdit } from "../core/foundation.js";
import { viewOnlyError } from "@wasmoffice/web-core/view-mode";

export function createDocxClipboardInput(
  client: () => FoundationClient,
  host: {
    state(): EditState;
    assertOpen(): void;
    endGroup(): void;
    run(action: () => Promise<void>): Promise<void>;
    changed(state: EditState): Promise<void>;
    report(error: Error): void;
    stop(error: Error): void;
  },
) {
  return {
    copy(cut = false, mode?: "cells"): Promise<void> {
      if (cut && client().readOnly) return Promise.reject(viewOnlyError());
      return host.run(async () => {
        const state = await copyDocxSelection(
          client(),
          host.state(),
          cut,
          host.assertOpen,
          mode,
        ).catch((error: unknown) => {
          if (
            cut &&
            error instanceof DOMException &&
            error.name === "NotAllowedError"
          )
            host.stop(error);
          throw error;
        });
        if (state) await host.changed(state);
      });
    },
    paste(text: string): Promise<void> {
      if (client().readOnly) return Promise.reject(viewOnlyError());
      host.endGroup();
      if (text.length > host.state().commandLimit) {
        const error = new Error("Paste exceeds command budget");
        host.report(error);
        return Promise.reject(error);
      }
      const normalized = text.replace(/\r\n?/g, "\n");
      return host.run(async () => {
        if (!normalized.length) return;
        const { revision, selection } = host.state();
        if (!selection) throw new Error("Click a document position first");
        await host.changed(
          await client().execute({
            operation: "replaceRange",
            revision,
            selection,
            text: normalized,
          }),
        );
      });
    },
  };
}

const docxCellsMime = "web application/x-wasmoffice-docx-cells";
const docxBodyMime = "web application/x-wasmoffice-docx-body";
export async function copyDocxSelection(
  client: FoundationClient,
  state: EditState,
  cut: boolean,
  assertOpen: () => void,
  mode?: "cells",
): Promise<EditState | null> {
  const revision = state.revision,
    selection = state.selection;
  if (!selection) throw new Error("Click a document position first");
  const copied =
    mode === "cells"
      ? {
          ...(await client.execute({
            operation: "tableClipboard",
            revision: revision,
            selection: selection,
            cut: cut,
          })),
          kind: "cells" as const,
        }
      : await client.execute({
          operation: "clipboard",
          revision: revision,
          selection: selection,
          cut: cut,
        });
  const text = copied.text;
  assertOpen();
  if (
    text.length === 0 &&
    (copied.fragment === null ||
      (selection.anchor.paragraph === selection.focus.paragraph &&
        selection.anchor.offset === selection.focus.offset))
  )
    return null;
  if (!navigator.clipboard) throw new Error("Clipboard API is unavailable");
  if (copied.fragment !== null) {
    const mime = copied.kind === "cells" ? docxCellsMime : docxBodyMime;
    await navigator.clipboard.write([
      new ClipboardItem({
        "text/plain": new Blob([text], { type: "text/plain" }),
        [mime]: new Blob([copied.fragment], {
          type: mime.slice(4),
        }),
      }),
    ]);
  } else await navigator.clipboard.writeText(text);
  assertOpen();
  if (!cut) return null;
  const current = await client.execute({ operation: "editState" });
  assertOpen();
  assertDocxSelection(current, revision, selection);
  return client.execute({
    operation: "replaceRange",
    revision: revision,
    selection: copied.selection,
    text: "",
  });
}

/** Pastes a core-owned cell fragment, or a plain-text matrix from other apps. */
export async function pasteDocxCells(editor: DocumentEditor): Promise<void> {
  return pasteDocxClipboard(editor, true);
}

/** Reads the bounded core fragment; ordinary external text retains plain paste behavior. */
export async function pasteDocxSelection(
  editor: DocumentEditor,
): Promise<void> {
  return pasteDocxClipboard(editor, false);
}

async function pasteDocxClipboard(
  editor: DocumentEditor,
  cells: boolean,
): Promise<void> {
  await editor.whenIdle();
  const before = editor.getSnapshot();
  const items = await navigator.clipboard.read();
  const body = !cells
    ? items.find((item) => item.types.includes(docxBodyMime))
    : undefined;
  const item = body ?? items.find((item) => item.types.includes(docxCellsMime));
  const htmlItem =
    !cells && !item
      ? items.find((item) => item.types.includes("text/html"))
      : undefined;
  let html: string | undefined;
  let change: DocxTableEdit;
  if (item) {
    const blob = await item.getType(body ? docxBodyMime : docxCellsMime);
    if (blob.size > 4194304)
      throw new Error("Rich table clipboard exceeds byte budget");
    change = { action: "pasteFragment", fragment: await blob.text() };
  } else if (htmlItem) {
    const blob = await htmlItem.getType("text/html");
    if (blob.size > editor.inputLimits.markupSourceUnits * 4)
      throw new Error("HTML clipboard exceeds byte budget");
    html = await blob.text();
    change = { action: "pasteCells", text: "" };
  } else {
    const plain = items.find((item) => item.types.includes("text/plain"));
    const blob = plain ? await plain.getType("text/plain") : null;
    if (blob && blob.size > editor.inputLimits.textCommandUnits * 4)
      throw new Error("Table clipboard exceeds byte budget");
    change = { action: "pasteCells", text: blob ? await blob.text() : "" };
  }
  await editor.whenIdle();
  const current = editor.getSnapshot();
  if (
    current.closed ||
    current.paused ||
    current.recoveryNeeded ||
    current.busy !== 0 ||
    current.dragging ||
    current.documentId !== before.documentId ||
    current.revision !== before.revision ||
    JSON.stringify(current.data.selection) !==
      JSON.stringify(before.data.selection)
  )
    throw new Error("Selection changed during clipboard read");
  if (html !== undefined) return editor.clipboard.pasteHtml(html);
  if (body && change.action === "pasteFragment")
    return editor.clipboard.pasteFragment(change.fragment);
  if (!cells && !item && change.action === "pasteCells")
    return editor.paste(change.text);
  return editor.tables.editTable(change);
}

/** Uses native paste data and one queued asynchronous copy/cut path. */
