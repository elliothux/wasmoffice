import type { PdfEditor, PdfHostProviders } from "@wasmoffice/pdf/web";
import type {
  CommonOptions,
  EditorSlotContext as BaseSlotContext,
  EditorSlots as BaseEditorSlots,
  MountedProduct,
  OfficeDocument,
} from "@wasmoffice/ui/types";
import type { PdfBudget } from "@wasmoffice/pdf/core";
export type {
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
export interface EditorOptions extends CommonOptions<PdfEditor, "pdf"> {
  readonly document: OfficeDocument | File;
  readonly budget?: PdfBudget;
  readonly fileBudget?: PdfBudget;
  readonly providers?: PdfHostProviders;
}
export type MountedEditor = MountedProduct<PdfEditor, "pdf">;
