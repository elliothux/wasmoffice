import type { DocumentEditor } from "@wasmoffice/docx/web";
import type {
  EditorController as Controller,
  UiSnapshot as Snapshot,
} from "@wasmoffice/ui/controller";
import type {
  OwnedFile as File,
  PanelProps as Props,
} from "@wasmoffice/ui/types";
export type EditorController = Controller<DocumentEditor>;
export type UiSnapshot = Snapshot<DocumentEditor>;
export type OwnedFile = File<DocumentEditor>;
export type PanelProps = Props<DocumentEditor>;
