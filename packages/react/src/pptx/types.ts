import type { PresentationEditor } from "@wasmoffice/pptx/web";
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
export type EditorSlotContext = BaseSlotContext<PresentationEditor, "pptx">;
export type EditorSlots = BaseEditorSlots<PresentationEditor, "pptx">;
export interface DocumentEditorOptions extends CommonOptions<
  PresentationEditor,
  "pptx"
> {
  readonly document: OfficeDocument | File;
  readonly collaboration?: never;
  readonly budget?: Budget;
}
export type EditorOptions =
  | DocumentEditorOptions
  | (Omit<
      CommonOptions<PresentationEditor, "pptx">,
      "allowDropOpen" | "onSave"
    > & {
      readonly collaboration: CollaborationMountRoom;
      readonly document?: never;
      readonly allowDropOpen?: never;
      readonly onSave?: never;
      readonly budget?: Budget;
    });
export type MountedEditor = MountedProduct<PresentationEditor, "pptx">;
