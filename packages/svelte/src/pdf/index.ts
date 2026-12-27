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
  type PdfEditorProps as ReactPdfEditorProps,
  type PdfHostProviders,
  type SavedDocument,
  type Theme,
} from "@wasmoffice/react/pdf";
import type { PdfEditor as PdfHostEditor } from "@wasmoffice/pdf/web";
import type { FrameworkEditorSlots } from "@wasmoffice/react/bridge";
import RawPdfEditor from "./PdfEditor.svelte";

export type EditorSlots = FrameworkEditorSlots<PdfHostEditor, "pdf">;
export type PdfEditorProps = Omit<ReactPdfEditorProps, "ref" | "slots"> & {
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

export const PdfEditor: Component<
  PdfEditorProps,
  Record<string, never>,
  "editor"
> = RawPdfEditor;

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
