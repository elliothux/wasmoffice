import {
  PptxEditor as ReactPptxEditor,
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
  type PptxEditorProps as ReactPptxEditorProps,
  type SavedDocument,
  type Theme,
} from "@wasmoffice/react/pptx";
import type { PresentationEditor } from "@wasmoffice/pptx/web";
import type { FrameworkEditorSlots } from "@wasmoffice/react/bridge";
import { createVueEditorComponent } from "../editor-bridge.js";

export type EditorSlots = FrameworkEditorSlots<PresentationEditor, "pptx">;
export type PptxEditorProps = Omit<ReactPptxEditorProps, "ref" | "slots"> & {
  readonly slots?: EditorSlots | undefined;
};

export const PptxEditor = createVueEditorComponent<
  PptxEditorProps,
  ReactPptxEditorProps,
  MountedEditor,
  PresentationEditor,
  "pptx"
>("WasmOfficePptxEditor", ReactPptxEditor);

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
  ReactEditorSlots,
  SavedDocument,
  Theme,
};
