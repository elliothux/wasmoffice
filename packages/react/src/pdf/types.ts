import type { PdfEditor, PdfHostProviders } from "@wasmoffice/pdf/web";
import type {
  CollaborationMountRoom,
  CommonOptions,
  EditorSlotContext as BaseSlotContext,
  EditorSlots as BaseEditorSlots,
  MountedProduct,
  OfficeDocument,
} from "@wasmoffice/ui/types";
import type { PdfBudget } from "@wasmoffice/pdf/core";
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
export type { PdfHostProviders };
export type EditorSlotContext = BaseSlotContext<PdfEditor, "pdf">;
export type EditorSlots = BaseEditorSlots<PdfEditor, "pdf">;
export interface DocumentEditorOptions extends CommonOptions<PdfEditor, "pdf"> {
  readonly document: OfficeDocument | File;
  readonly collaboration?: never;
  readonly budget?: PdfBudget;
  readonly fileBudget?: PdfBudget;
  readonly providers?: PdfHostProviders;
}
export type EditorOptions =
  | DocumentEditorOptions
  | (Omit<CommonOptions<PdfEditor, "pdf">, "allowDropOpen" | "onSave"> & {
      readonly collaboration: CollaborationMountRoom;
      readonly document?: never;
      readonly allowDropOpen?: never;
      readonly onSave?: never;
      readonly budget?: PdfBudget;
      readonly fileBudget?: PdfBudget;
      readonly providers?: PdfHostProviders;
    });
export type MountedEditor = MountedProduct<PdfEditor, "pdf">;
