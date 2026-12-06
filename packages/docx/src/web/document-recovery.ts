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
  undo: boolean,
  assertOpen: () => void,
) {
  const state = await cancelDocxDrawingGesture(client);
  assertOpen();
  if (undo && state.revision !== revision)
    throw new Error("Document changed outside the editor; resume before undo");
  if (undo && !state.canUndo) throw new Error("There is no edit to undo");
  const result = undo
    ? await client.execute({ operation: "undoDocx", revision: state.revision })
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
