import { DocumentError } from "../core/foundation.js";
import type { FoundationClient } from "./foundation.js";

export async function cancelDocxDrawingGesture(client: FoundationClient) {
  const state = await client.execute({ operation: "editState" });
  return state.drawingGestureId === null
    ? state
    : client.execute({
        operation: "drawingGesture",
        revision: state.revision,
        change: {
          action: "cancel",
          id: state.drawingGestureId,
        },
      });
}

export async function recoverDocxState(
  client: FoundationClient,
  revision: number,
  history: "undo" | "redo" | undefined,
  assertOpen: () => void,
  verify?: () => void,
) {
  const state = await cancelDocxDrawingGesture(client);
  assertOpen();
  if (history && state.revision !== revision)
    throw new DocumentError(
      "revision-conflict",
      `Document changed outside the editor, resume before ${history}`,
      "",
      -1,
    );
  if (history) verify?.();
  const result = history
    ? await client.execute({
        operation: history === "undo" ? "undoDocx" : "redoDocx",
        revision: state.revision,
      })
    : state;
  assertOpen();
  return result;
}

export function isRecoverableDocxCommandError(
  error: unknown,
): error is DocumentError {
  return (
    error instanceof DocumentError &&
    [
      "busy",
      "read-only-view",
      "target-changed",
      "invalid-page-setup",
      "stale-search",
      "stale-overview",
      "stale-toc",
      "stale-index",
      "stale-sources",
    ].includes(error.code)
  );
}
