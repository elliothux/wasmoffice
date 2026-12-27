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
  type SavedDocument,
  type Theme,
  type XlsxEditorProps as ReactXlsxEditorProps,
} from "@wasmoffice/react/xlsx";
import type { SpreadsheetEditor } from "@wasmoffice/xlsx/web";
import type { FrameworkEditorSlots } from "@wasmoffice/react/bridge";
import type { UdfRuntimeSnapshot } from "@wasmoffice/web-core/udf-runtime";
import RawXlsxEditor from "./XlsxEditor.svelte";
import RawXlsxUdfStatus from "./XlsxUdfStatus.svelte";

export type EditorSlots = FrameworkEditorSlots<SpreadsheetEditor, "xlsx">;
export type XlsxEditorProps = Omit<ReactXlsxEditorProps, "ref" | "slots"> & {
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

export interface XlsxUdfStatusProps {
  readonly snapshot: UdfRuntimeSnapshot;
  readonly onCancel?: (() => void) | undefined;
  readonly label?: string | undefined;
  readonly className?: string | undefined;
}

export const XlsxEditor: Component<
  XlsxEditorProps,
  Record<string, never>,
  "editor"
> = RawXlsxEditor;

export const XlsxUdfStatus: Component<XlsxUdfStatusProps> = RawXlsxUdfStatus;

export {
  useUdfRuntimeSnapshot,
  type UdfSnapshotSource,
  type UdfSnapshotStore,
} from "./use-udf-runtime-snapshot.js";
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
