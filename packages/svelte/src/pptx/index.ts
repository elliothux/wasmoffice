import type { Component, Snippet } from "svelte";
import {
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
import RawPptxEditor from "./PptxEditor.svelte";

export type EditorSlots = FrameworkEditorSlots<PresentationEditor, "pptx">;
export type PptxEditorProps = Omit<ReactPptxEditorProps, "ref" | "slots"> & {
  readonly editor?: MountedEditor | null | undefined;
  readonly class?: string | undefined;
  readonly style?: string | undefined;
  readonly slots?: EditorSlots | undefined;
  readonly toolbar?: Snippet<[EditorSlotContext]> | undefined;
  readonly navigation?: Snippet<[EditorSlotContext]> | undefined;
  readonly properties?: Snippet<[EditorSlotContext]> | undefined;
  readonly status?: Snippet<[EditorSlotContext]> | undefined;
  readonly actions?: Snippet<[EditorSlotContext]> | undefined;
};

export const PptxEditor: Component<
  PptxEditorProps,
  Record<string, never>,
  "editor"
> = RawPptxEditor;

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
