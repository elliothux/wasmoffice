import type { SpreadsheetEditor } from "@wasmoffice/xlsx/web";
import type { MouseEvent } from "react";
import type {
  EditorController as Controller,
  UiSnapshot as Snapshot,
} from "@wasmoffice/ui/controller";
import type {
  OwnedFile as File,
  PanelProps as Props,
} from "@wasmoffice/ui/types";
export type EditorController = Controller<SpreadsheetEditor>;
export type UiSnapshot = Snapshot<SpreadsheetEditor>;
export type OwnedFile = File<SpreadsheetEditor>;
export type PanelProps = Props<SpreadsheetEditor>;

export function preserveGridDraft(event: MouseEvent) {
  // The queued action commits the draft before changing the selection.
  if (
    event.button === 0 &&
    event.target instanceof Element &&
    event.target.closest("button") &&
    !(
      event.currentTarget instanceof Element &&
      event.currentTarget.querySelector(
        "input:focus, textarea:focus, select:focus",
      )
    )
  )
    event.preventDefault();
}
