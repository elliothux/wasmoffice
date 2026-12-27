import {
  PdfEditor as ReactPdfEditor,
  localizeError,
  mountEditor,
  type CollaborationMountRoom,
  type DocumentEditorOptions,
  type EditorDocument,
  type EditorMode,
  type EditorOptions,
  type EditorResources,
  type EditorSlotContext,
  type EditorSlots as ReactEditorSlots,
  type Locale,
  type MountedEditor,
  type MountedSnapshot,
  type OfficeDocument,
  type PdfEditorProps as ReactPdfEditorProps,
  type PdfHostProviders,
  type SavedDocument,
  type Theme,
} from "@wasmoffice/react/pdf";
import type { PdfEditor as PdfHostEditor } from "@wasmoffice/pdf/web";
import type { FrameworkEditorSlots } from "@wasmoffice/react/bridge";
import { createVueEditorComponent } from "../editor-bridge.js";

export type EditorSlots = FrameworkEditorSlots<PdfHostEditor, "pdf">;
export type PdfEditorProps = Omit<ReactPdfEditorProps, "ref" | "slots"> & {
  readonly slots?: EditorSlots | undefined;
};

export const PdfEditor = createVueEditorComponent<
  PdfEditorProps,
  ReactPdfEditorProps,
  MountedEditor,
  PdfHostEditor,
  "pdf"
>("WasmOfficePdfEditor", ReactPdfEditor);

export { localizeError, mountEditor };
export type {
  CollaborationMountRoom,
  DocumentEditorOptions,
  EditorDocument,
  EditorMode,
  EditorOptions,
  EditorResources,
  EditorSlotContext,
  Locale,
  MountedEditor,
  MountedSnapshot,
  OfficeDocument,
  PdfHostProviders,
  ReactEditorSlots,
  SavedDocument,
  Theme,
};
