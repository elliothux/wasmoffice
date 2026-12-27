import {
  XlsxEditor as ReactXlsxEditor,
  XlsxUdfStatus as ReactXlsxUdfStatus,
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
import {
  createVueEditorComponent,
  createVueWidgetComponent,
} from "../editor-bridge.js";

export type EditorSlots = FrameworkEditorSlots<SpreadsheetEditor, "xlsx">;
export type XlsxEditorProps = Omit<ReactXlsxEditorProps, "ref" | "slots"> & {
  readonly slots?: EditorSlots | undefined;
};

export interface XlsxUdfStatusProps {
  readonly snapshot: UdfRuntimeSnapshot;
  readonly onCancel?: (() => void) | undefined;
  readonly label?: string | undefined;
  readonly className?: string | undefined;
}

export const XlsxEditor = createVueEditorComponent<
  XlsxEditorProps,
  ReactXlsxEditorProps,
  MountedEditor,
  SpreadsheetEditor,
  "xlsx"
>("WasmOfficeXlsxEditor", ReactXlsxEditor);

export const XlsxUdfStatus = createVueWidgetComponent<XlsxUdfStatusProps>(
  "WasmOfficeXlsxUdfStatus",
  ReactXlsxUdfStatus,
  ["snapshot", "onCancel", "label", "className"],
);

export {
  useUdfRuntimeSnapshot,
  type UdfSnapshotSource,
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
