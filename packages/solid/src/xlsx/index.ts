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
import type { UdfRuntimeSnapshot } from "@wasmoffice/web-core/udf-runtime";
import {
  createSolidEditorComponent,
  createSolidWidgetComponent,
  type SolidEditorSlots,
  type SolidHostStyleProps,
} from "../editor-bridge.js";

export type EditorSlots = SolidEditorSlots<SpreadsheetEditor, "xlsx">;
export type XlsxEditorProps = Omit<ReactXlsxEditorProps, "ref" | "slots"> &
  SolidHostStyleProps & {
    readonly ref?: ((instance: MountedEditor | null) => void) | undefined;
    readonly slots?: EditorSlots | undefined;
  };

export interface XlsxUdfStatusProps {
  readonly snapshot: UdfRuntimeSnapshot;
  readonly onCancel?: (() => void) | undefined;
  readonly label?: string | undefined;
  readonly className?: string | undefined;
}

export const XlsxEditor = createSolidEditorComponent<
  XlsxEditorProps,
  ReactXlsxEditorProps,
  MountedEditor,
  SpreadsheetEditor,
  "xlsx"
>(ReactXlsxEditor);

export const XlsxUdfStatus =
  createSolidWidgetComponent<XlsxUdfStatusProps>(ReactXlsxUdfStatus);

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
