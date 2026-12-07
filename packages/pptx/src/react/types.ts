import type { PresentationEditor } from "../web/index.js";
import type {
  CommonOptions,
  MountedProduct,
  OfficeDocument,
} from "@wasmoffice/ui/types";
import type { Budget } from "@wasmoffice/wasm/abi/validation";
export type {
  CommonOptions,
  EditorResources,
  EditorDocument,
  OfficeDocument,
  MountedSnapshot,
  SavedDocument,
  Locale,
  Theme,
  EditorMode,
  EditorSlots,
} from "@wasmoffice/ui/types";
export interface EditorOptions extends CommonOptions {
  readonly document: OfficeDocument | File;
  readonly budget?: Budget;
}
export type MountedEditor = MountedProduct<PresentationEditor, "pptx">;
