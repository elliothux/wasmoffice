import type { PresentationEditor } from "@wasmoffice/pptx/web";
import type {
  EditorController as Controller,
  UiSnapshot as Snapshot,
} from "@wasmoffice/ui/controller";
import type {
  OwnedFile as File,
  PanelProps as Props,
} from "@wasmoffice/ui/types";
export type EditorController = Controller<PresentationEditor>;
export type UiSnapshot = Snapshot<PresentationEditor>;
export type OwnedFile = File<PresentationEditor>;
export type PanelProps = Props<PresentationEditor>;

export function panelEditingUnavailable(
  state: UiSnapshot,
  { keepFocusDuringSave = false } = {},
): boolean {
  const doc = state.document;
  return (
    !doc ||
    state.mode === "view" ||
    state.loading ||
    (state.saving && !keepFocusDuringSave) ||
    doc.paused ||
    doc.recoveryNeeded ||
    doc.composition ||
    doc.dragging ||
    doc.closed ||
    !!doc.readOnlyReason
  );
}
