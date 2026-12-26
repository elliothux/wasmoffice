import type { SpreadsheetEditor } from "@wasmoffice/xlsx/web";
import type {
  CollaborationMountRoom,
  CommonOptions,
  EditorSlotContext as BaseSlotContext,
  EditorSlots as BaseEditorSlots,
  MountedProduct,
  OfficeDocument,
} from "@wasmoffice/ui/types";
import type { Budget } from "@wasmoffice/wasm/abi/validation";
export type {
  CollaborationMountRoom,
  EditorResources,
  EditorDocument,
  OfficeDocument,
  MountedSnapshot,
  SavedDocument,
  Locale,
  Theme,
  EditorMode,
} from "@wasmoffice/ui/types";
export type EditorSlotContext = BaseSlotContext<SpreadsheetEditor, "xlsx">;
export type EditorSlots = BaseEditorSlots<SpreadsheetEditor, "xlsx">;
export interface DocumentEditorOptions extends CommonOptions<
  SpreadsheetEditor,
  "xlsx"
> {
  readonly document: OfficeDocument | File;
  readonly collaboration?: never;
  readonly budget?: Budget;
}
export type EditorOptions =
  | DocumentEditorOptions
  | (Omit<
      CommonOptions<SpreadsheetEditor, "xlsx">,
      "allowDropOpen" | "onSave"
    > & {
      readonly collaboration: CollaborationMountRoom;
      readonly document?: never;
      readonly allowDropOpen?: never;
      readonly onSave?: never;
      readonly budget?: Budget;
    });
export type MountedEditor = MountedProduct<SpreadsheetEditor, "xlsx">;
