import type { PdfEditor } from "@wasmoffice/pdf/web";
import type {
  EditorController as Controller,
  UiSnapshot as Snapshot,
} from "@wasmoffice/ui/controller";
import type {
  OwnedFile as File,
  PanelProps as Props,
} from "@wasmoffice/ui/types";
export type EditorController = Controller<PdfEditor>;
export type UiSnapshot = Snapshot<PdfEditor>;
export type OwnedFile = File<PdfEditor>;
export type PanelProps = Props<PdfEditor>;
