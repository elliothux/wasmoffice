import type { DocumentEditor, DocxHostProviders } from "@wasmoffice/docx/web";
import type {
  CommonOptions,
  EditorSlotContext as BaseSlotContext,
  EditorSlots as BaseEditorSlots,
  MountedProduct,
  OfficeDocument,
} from "@wasmoffice/ui/types";
import type { Budget } from "@wasmoffice/wasm/abi/validation";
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
export type { DocxHostProviders };
export type EditorSlotContext = BaseSlotContext<DocumentEditor, "docx">;
export type EditorSlots = BaseEditorSlots<DocumentEditor, "docx">;
export interface EditorOptions extends CommonOptions<DocumentEditor, "docx"> {
  readonly document: OfficeDocument | File;
  readonly budget?: Budget;
  readonly providers?: DocxHostProviders;
}
export type MountedEditor = MountedProduct<DocumentEditor, "docx">;
