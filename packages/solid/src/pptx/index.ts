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
import {
  createSolidEditorComponent,
  type SolidEditorSlots,
  type SolidHostStyleProps,
} from "../editor-bridge.js";

export type EditorSlots = SolidEditorSlots<PresentationEditor, "pptx">;
export type PptxEditorProps = Omit<ReactPptxEditorProps, "ref" | "slots"> &
  SolidHostStyleProps & {
    readonly ref?: ((instance: MountedEditor | null) => void) | undefined;
    readonly slots?: EditorSlots | undefined;
  };

export const PptxEditor = createSolidEditorComponent<
  PptxEditorProps,
  ReactPptxEditorProps,
  MountedEditor,
  PresentationEditor,
  "pptx"
>(ReactPptxEditor);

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
