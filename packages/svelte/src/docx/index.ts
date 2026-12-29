import type { Component, Snippet } from "svelte";
import {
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
import type { FrameworkEditorSlots } from "@wasmoffice/react/bridge";
import RawDocxEditor from "./DocxEditor.svelte";

export type EditorSlots = FrameworkEditorSlots<DocumentEditor, "docx">;
export type DocxEditorProps = Omit<ReactDocxEditorProps, "ref" | "slots"> & {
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

export const DocxEditor: Component<
  DocxEditorProps,
  Record<string, never>,
  "editor"
> = RawDocxEditor;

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
