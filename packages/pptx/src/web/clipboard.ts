import { DocumentError } from "@open-document/wasm/abi/session";
import type { PptxClient } from "./pptx.js";
import type { PptxQuery } from "../core/pptx.js";
import { PresentationInputError } from "./presentation-input-error.js";

const pptxTextMime = "web application/x-open-document-pptx-text";
const pptxObjectsMime = "web application/x-open-document-pptx-objects";

export async function copyPptxSelection(
  client: PptxClient,
  state: PptxQuery,
  cut: boolean,
  profile: Record<string, string>,
  assertOpen: () => void,
): Promise<PptxQuery | undefined> {
  const revision = state.revision,
    selection = { ...state.selection };
  const { text, fragment } = await client
    .execute({
      operation: "copyPptx",
      revision,
    })
    .catch((cause: unknown) => {
      if (cause instanceof DocumentError && cause.code === "protected-content")
        throw new PresentationInputError(cause.message, { cause });
      throw cause;
    });
  assertOpen();
  await clipboardAccess(async () => {
    if (fragment !== null) {
      const mime = selection.mode === "object" ? pptxObjectsMime : pptxTextMime;
      await navigator.clipboard.write([
        new ClipboardItem({
          "text/plain": new Blob([text], { type: "text/plain" }),
          [mime]: new Blob([fragment], { type: mime.slice(4) }),
        }),
      ]);
    } else await navigator.clipboard.writeText(text);
  });
  assertOpen();
  if (!cut) return;
  const current = await client.execute({ operation: "queryPptx" });
  assertOpen();
  if (
    current.revision !== revision ||
    JSON.stringify(current.selection) !== JSON.stringify(selection)
  )
    throw new PresentationInputError(
      "Selection changed during clipboard write",
    );
  return client.execute(
    selection.mode === "object"
      ? {
          operation: "editPptxObjects",
          revision,
          change: { action: "delete" },
          profile,
        }
      : { operation: "replacePptx", revision, text: "", profile },
  );
}

/** Reads an independent native text snapshot, with plain text for other applications. */
export async function pastePptxSelection(
  client: PptxClient,
  state: PptxQuery,
  profile: Record<string, string>,
  assertOpen: () => void,
): Promise<PptxQuery> {
  const revision = state.revision,
    selection = JSON.stringify(state.selection);
  const { objects, rich, text } = await clipboardAccess(async () => {
    const items = await navigator.clipboard.read();
    const objects = items.find((item) => item.types.includes(pptxObjectsMime));
    const rich =
      objects ?? items.find((item) => item.types.includes(pptxTextMime));
    const item =
      rich ?? items.find((item) => item.types.includes("text/plain"));
    if (!item)
      throw new Error("Clipboard requires presentation text or plain text");
    const blob = await item.getType(
      objects ? pptxObjectsMime : rich ? pptxTextMime : "text/plain",
    );
    const byteLimit = objects
      ? 104857600
      : rich
        ? client.inputLimits().textFragmentUnits * 4
        : 131068;
    if (blob.size > byteLimit)
      throw new Error("Presentation clipboard exceeds byte budget");
    const text = await blob.text();
    return { objects, rich, text };
  });
  assertOpen();
  const current = await client.execute({ operation: "queryPptx" });
  assertOpen();
  if (
    current.revision !== revision ||
    JSON.stringify(current.selection) !== selection
  )
    throw new PresentationInputError("Selection changed during clipboard read");
  if (!rich) return pastePptxText(client, current, profile, text);
  if (!objects) checkTextTarget(current);
  return client.execute({
    operation: objects ? "pastePptxObjects" : "pastePptxFragment",
    revision,
    fragment: text,
    profile,
  });
}

function checkTextTarget(state: PptxQuery): void {
  if (state.selection.mode !== "text")
    throw new PresentationInputError(
      "Select a text frame or table cell to paste text",
    );
}

export function pastePptxText(
  client: PptxClient,
  state: PptxQuery,
  profile: Record<string, string>,
  text: string,
): Promise<PptxQuery> {
  checkTextTarget(state);
  return client.execute({
    operation: "replacePptx",
    revision: state.revision,
    text: text.replace(/\r\n?/g, "\n"),
    profile,
  });
}

async function clipboardAccess<T>(operation: () => Promise<T>): Promise<T> {
  try {
    return await operation();
  } catch (cause) {
    throw new PresentationInputError(
      cause instanceof Error ? cause.message : String(cause),
      { cause },
    );
  }
}

export { bindClipboard } from "@open-document/web-core/clipboard";
