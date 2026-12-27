import {
  DocxEditor as ReactDocxEditor,
  localizeError,
  mountEditor,
  type DocxEditorProps as ReactDocxEditorProps,
  type DocumentEditorOptions,
  type DocxHostProviders,
  type EditorMode,
  type EditorOptions,
  type EditorResources,
  type EditorSlotContext,
  type EditorSlots as ReactEditorSlots,
  type Locale,
  type MountedEditor,
  type MountedSnapshot,
  type OfficeDocument,
  type SavedDocument,
  type Theme,
  type CollaborationMountRoom,
  type EditorDocument,
} from "@wasmoffice/react/docx";
import type { DocumentEditor } from "@wasmoffice/docx/web";
import type { FrameworkEditorSlots } from "@wasmoffice/react/bridge";
import { createVueEditorComponent } from "../editor-bridge.js";

export type EditorSlots = FrameworkEditorSlots<DocumentEditor, "docx">;
export type DocxEditorProps = Omit<ReactDocxEditorProps, "ref" | "slots"> & {
  readonly slots?: EditorSlots | undefined;
};

export const DocxEditor = createVueEditorComponent<
  DocxEditorProps,
  ReactDocxEditorProps,
  MountedEditor,
  DocumentEditor,
  "docx"
>("WasmOfficeDocxEditor", ReactDocxEditor);

export { localizeError, mountEditor };
export type {
  CollaborationMountRoom,
  DocumentEditorOptions,
  DocxHostProviders,
  EditorDocument,
  EditorMode,
  EditorOptions,
  EditorResources,
  EditorSlotContext,
  Locale,
  MountedEditor,
  MountedSnapshot,
  OfficeDocument,
  ReactEditorSlots,
  SavedDocument,
  Theme,
};
