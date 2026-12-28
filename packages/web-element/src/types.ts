import type { EditorResourceInput } from "@wasmoffice/wasm/assets";
import type {
  CommandState,
  EditorCommandApi,
} from "@wasmoffice/web-core/editor-commands";
import type {
  EditorFormat,
  EditorOutput,
  EditorSnapshot,
} from "@wasmoffice/web-core/editor-state";
import type { WebHostPlugin } from "@wasmoffice/web-core/plugins";
import type { RecoveryScope } from "@wasmoffice/web-core/recoverable-connection";
import type {
  EditorMode,
  Locale,
  MountedSnapshot,
  OfficeDocument,
  OpenDocumentOptions,
  ReactEditorPlugin,
  SavedDocument,
  Theme,
} from "@wasmoffice/ui/types";

import type {
  CreateEditableCopyHandler,
  ExternalImportNoticeDialogProps,
} from "@wasmoffice/ui/import-notice";
import type {
  DeriveExternalImportNoticeOptions,
  DerivedExternalImportNotice,
  ExternalImportDifferenceItem,
  ExternalImportNotice,
} from "@wasmoffice/ui/import-notice-model";

export type {
  CommandState,
  CreateEditableCopyHandler,
  DeriveExternalImportNoticeOptions,
  DerivedExternalImportNotice,
  EditorCommandApi,
  EditorFormat,
  EditorMode,
  EditorOutput,
  EditorResourceInput,
  EditorSnapshot,
  ExternalImportDifferenceItem,
  ExternalImportNotice,
  ExternalImportNoticeDialogProps,
  Locale,
  MountedSnapshot,
  OfficeDocument,
  OpenDocumentOptions,
  ReactEditorPlugin,
  RecoveryScope,
  SavedDocument,
  Theme,
  WebHostPlugin,
};

export type EngineMode = "react" | "headless-canvas";
export type ElementTheme = Theme | "system";
export type ElementLocale = "en" | "en-US" | "zh-CN";

export const SLOT_NAMES = [
  "toolbar",
  "navigation",
  "properties",
  "status",
  "actions",
] as const;

export type SlotName = (typeof SLOT_NAMES)[number];

export const OBSERVED_ATTRIBUTES = [
  "format",
  "theme",
  "locale",
  "mode",
  "engine-mode",
  "style-nonce",
  "style",
] as const;

export type ObservedAttribute = (typeof OBSERVED_ATTRIBUTES)[number];

export const FORWARDED_CSS_VARS = [
  "--wasmoffice-editor-surface",
  "--wasmoffice-editor-subtle",
  "--wasmoffice-editor-workspace",
  "--wasmoffice-editor-ink",
  "--wasmoffice-editor-muted",
  "--wasmoffice-editor-line",
  "--wasmoffice-editor-hover",
  "--wasmoffice-editor-accent",
  "--wasmoffice-editor-danger",
  "--wasmoffice-editor-radius",
  "--wasmoffice-editor-font-size",
  "--wasmoffice-editor-density",
] as const;

export type ElementDocumentInput =
  OfficeDocument | File | Uint8Array | { readonly blank: true };

export type ElementSnapshot = EditorSnapshot | MountedSnapshot;

export type ElementPluginsInput =
  readonly ReactEditorPlugin[] | readonly WebHostPlugin[];

export interface WasmOfficeReadyDetail {
  readonly format: EditorFormat;
  readonly engineMode: EngineMode;
  readonly snapshot: ElementSnapshot;
}

export interface WasmOfficeChangeDetail {
  readonly format: EditorFormat;
  readonly engineMode: EngineMode;
  readonly snapshot: ElementSnapshot;
}

export interface WasmOfficeErrorDetail {
  readonly format: EditorFormat;
  readonly engineMode: EngineMode;
  readonly error: unknown;
  readonly message: string;
}

export interface WasmOfficeCommandDetail {
  readonly format: EditorFormat;
  readonly engineMode: EngineMode;
  readonly commandId: string;
  readonly state: CommandState | undefined;
}

export interface WasmOfficeBeforeLeaveDetail {
  readonly format: EditorFormat;
  readonly engineMode: EngineMode;
  readonly snapshot: ElementSnapshot;
}

export interface WasmOfficeImportDetail {
  readonly format: EditorFormat;
  readonly engineMode: EngineMode;
  readonly notice: ExternalImportNotice;
}

export interface MountedAdapter {
  readonly format: EditorFormat;
  readonly engineMode: EngineMode;
  readonly commands: EditorCommandApi;
  getSnapshot(): ElementSnapshot;
  getImportNotice?: (() => ExternalImportNotice | undefined) | undefined;
  subscribe(listener: () => void): () => void;
  open(
    document: ElementDocumentInput,
    options?: OpenDocumentOptions,
  ): Promise<boolean>;
  save(): Promise<SavedDocument>;
  confirmLeave(signal?: AbortSignal): Promise<boolean>;
  close(signal?: AbortSignal): Promise<boolean>;
  setTheme(theme: Theme): void;
  setLocale(locale: Locale): void;
  setMode(mode: EditorMode): void;
  dispose(): Promise<void>;
}

export interface MountAdapterOptions {
  readonly format: EditorFormat;
  readonly engineMode: EngineMode;
  readonly container: HTMLElement;
  readonly document: ElementDocumentInput;
  readonly resources?: EditorResourceInput | undefined;
  readonly recovery?: RecoveryScope | undefined;
  readonly plugins?: ElementPluginsInput | undefined;
  readonly theme: Theme;
  readonly locale: Locale;
  readonly mode: EditorMode;
  readonly styleNonce?: string | undefined;
  readonly assignedSlots: ReadonlySet<SlotName>;
  readonly signal: AbortSignal;
  readonly onSave?:
    ((document: SavedDocument) => Promise<void> | void) | undefined;
  readonly onBeforeLeave?:
    ((snapshot: ElementSnapshot, signal?: AbortSignal) => boolean) | undefined;
  readonly onImport?: ((notice: ExternalImportNotice) => void) | undefined;
  readonly onCreateEditableCopy?: CreateEditableCopyHandler | undefined;
  readonly showImportNotice?: boolean | undefined;
}

export function isEditorFormat(value: string): value is EditorFormat {
  return (
    value === "docx" || value === "xlsx" || value === "pptx" || value === "pdf"
  );
}

export function isEngineMode(value: string): value is EngineMode {
  return value === "react" || value === "headless-canvas";
}

export function isElementTheme(value: string): value is ElementTheme {
  return value === "light" || value === "dark" || value === "system";
}

export function isEditorMode(value: string): value is EditorMode {
  return value === "edit" || value === "view";
}

export function normalizeLocale(value: string | null | undefined): Locale {
  if (value === "zh-CN") return "zh-CN";
  return "en-US";
}

export function isElementLocale(value: string): value is ElementLocale {
  return value === "en" || value === "en-US" || value === "zh-CN";
}
