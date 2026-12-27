import {
  DocxEditor as ReactDocxEditor,
  localizeError,
  mountEditor,
  type CollaborationMountRoom,
  type DocumentEditorOptions,
  type DocxEditorProps as ReactDocxEditorProps,
  type DocxHostProviders,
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
  type SavedDocument,
  type Theme,
} from "@wasmoffice/react/docx";
import type { DocumentEditor } from "@wasmoffice/docx/web";
import {
  createSolidEditorComponent,
  type SolidEditorSlots,
  type SolidHostStyleProps,
} from "../editor-bridge.js";

export type EditorSlots = SolidEditorSlots<DocumentEditor, "docx">;
export type DocxEditorProps = Omit<ReactDocxEditorProps, "ref" | "slots"> &
  SolidHostStyleProps & {
    readonly ref?: ((instance: MountedEditor | null) => void) | undefined;
    readonly slots?: EditorSlots | undefined;
  };

export const DocxEditor = createSolidEditorComponent<
  DocxEditorProps,
  ReactDocxEditorProps,
  MountedEditor,
  DocumentEditor,
  "docx"
>(ReactDocxEditor);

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
