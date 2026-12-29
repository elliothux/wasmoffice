import type { ReactNode, Ref } from "react";
import type { EngineHandle } from "@wasmoffice/wasm";
import type {
  BrowserEditorResources,
  EditorResourceInput,
  FontPolicyControlRequest,
} from "@wasmoffice/wasm/assets";
import type { HttpRangeFile } from "@wasmoffice/wasm/range-source";
import type {
  EditorOutput,
  EditorSnapshot,
  EditorFormat,
} from "@wasmoffice/web-core/editor-state";
import type { EditorController, UiSnapshot } from "./controller.js";
import type { MessageKey } from "./messages.js";
import type { RibbonAction } from "./ribbon.js";
import type { CommandDefinition, EditorCommandApi } from "./commands.js";
import type { CreateEditableCopyHandler } from "./import-notice.js";
import type { ExternalImportNotice } from "./import-notice-model.js";
import type {
  RecoveryScope,
  RecoveryStatus,
} from "@wasmoffice/web-core/recoverable-connection";
import type { DocumentLocation, RevealResult } from "@wasmoffice/wasm/inspect";
import type {
  RevealHostPolicy,
  RevealOptions,
} from "@wasmoffice/web-core/reveal";
import type {
  PluginErrorHandler,
  PluginHost,
  ReactEditorPlugin,
} from "./plugin-react.js";
import type {
  TransactionBuilder,
  TransactionPreview,
  TransactionResult,
} from "@wasmoffice/web-core/transaction";
export type {
  PluginErrorHandler,
  ReactEditorPlugin,
  ReactPluginCapability,
  ReactPluginOverlayContext,
  ReactPluginPanelContext,
  ReactPluginPanelDef,
  ReactPluginWidgetContext,
} from "./plugin-react.js";
export type { RevealHostPolicy };

/** Minimal DOM-free abort signal matching `@wasmoffice/collaboration` structurally. */
export interface CollaborationAbortSignal {
  readonly aborted: boolean;
  readonly reason?: unknown;
  addEventListener(
    type: "abort",
    listener: () => void,
    options?: { once?: boolean },
  ): void;
  removeEventListener(type: "abort", listener: () => void): void;
}

/** Structural commit summary delivered to a bound editor handle. */
export interface CollaborationCommitSummary {
  readonly documentId: string;
  readonly generation: string;
  readonly txId: string;
  readonly actorId: string;
  readonly replicaId: string;
  readonly serverSeq: bigint;
  readonly digest: string;
  readonly payload: Uint8Array;
  readonly targets: readonly string[];
  readonly attachments: readonly {
    readonly digest: string;
    readonly length: number;
    readonly mimeType?: string | undefined;
  }[];
  readonly kind: "edit" | "comment" | "undo" | "redo" | "reapply";
}

/** Minimal structural binding handle registered with a collaboration room. */
export interface CollaborationEditorBinding {
  readonly id?: string | undefined;
  readonly readOnly?: boolean | undefined;
  applyRemoteCommit(commit: CollaborationCommitSummary): void | Promise<void>;
  setReadOnly?(readOnly: boolean): void;
  exportLocalCopy?(options?: {
    signal?: CollaborationAbortSignal | undefined;
  }): Promise<Uint8Array>;
  onDetach?(): void;
}

/** Minimal structural room snapshot read when mounting collaborative editors or viewers. */
export interface CollaborationRoomSnapshot<
  F extends EditorFormat = EditorFormat,
> {
  readonly connectionState: string;
  readonly documentId: string;
  readonly tenantId?: string | null | undefined;
  readonly generation?: string | bigint | number | null | undefined;
  readonly format?: F | null | undefined;
  readonly version?: string | null | undefined;
  readonly fileVersion?: string | null | undefined;
  readonly source?: OfficeDocument | File | undefined;
  readonly capabilities?: readonly string[] | undefined;
  readonly readOnly: boolean;
  readonly pendingCount: number;
  readonly pendingBytes: number;
  readonly localRevision: bigint | number;
  readonly journalSeq: bigint | number;
  readonly serverSeq: bigint | number;
  readonly savedSeq: bigint | number;
  readonly peers: readonly {
    readonly replicaId: string;
    readonly displayName: string;
    readonly color: string;
    readonly isAgent?: boolean | undefined;
    readonly toolCategory?: string | undefined;
    readonly activity?: string | undefined;
    readonly online?: boolean | undefined;
    readonly readOnly?: boolean | undefined;
    readonly pageKey?: string | undefined;
    readonly tabLabel?: string | undefined;
  }[];
  readonly overflowPeerCount: number;
  readonly conflicts: readonly unknown[];
  readonly branches: readonly unknown[];
  readonly followingReplicaId: string | null;
  readonly error: {
    readonly code: string;
    readonly message: string;
    readonly retryable?: boolean | undefined;
    readonly txId?: string | undefined;
  } | null;
  readonly sharePresence: boolean;
}

/** Narrow structural collaboration room handle accepted by editor and viewer components. */
export interface CollaborationMountRoom<F extends EditorFormat = EditorFormat> {
  getSnapshot(): CollaborationRoomSnapshot<F>;
  on(
    event:
      "status" | "presence" | "conflict" | "error" | "save" | "remoteCommit",
    listener: () => void,
  ): () => void;
  bindEditor(handle: CollaborationEditorBinding): void;
  unbindEditor(handle: CollaborationEditorBinding): void;
  flush(options?: {
    readonly signal?: CollaborationAbortSignal | undefined;
  }): Promise<{ readonly serverSeq: bigint }>;
  save(options?: {
    readonly through?: bigint | undefined;
    readonly signal?: CollaborationAbortSignal | undefined;
  }): Promise<{
    readonly savedSeq: bigint;
    readonly fileVersion: string;
    readonly digest: string;
  }>;
  exportLocalCopy?(options?: {
    readonly signal?: CollaborationAbortSignal | undefined;
  }): Promise<{
    readonly format?: F | null | undefined;
    readonly bytes: Uint8Array;
  }>;
  follow?(replicaId: string): void;
  stopFollowing?(): void;
}

export type Locale = "en-US" | "zh-CN";
export type Theme = "light" | "dark";
export type EditorMode = "edit" | "view";
export interface EditorSlotContext<
  E extends EditorHost = EditorHost,
  F extends EditorFormat = EditorFormat,
> {
  readonly available: boolean;
  readonly instance?: MountedProduct<E, F> | MountedViewer<F>;
  readonly editor?: E;
  readonly commands: EditorCommandApi;
  readonly snapshot: MountedSnapshot;
  readonly mode: EditorMode;
  /** Instance-local container for popup content. */
  readonly portal: HTMLElement;
  showTask(task?: string): void;
  focus(): void;
}
type EditorSlot<
  E extends EditorHost = EditorHost,
  F extends EditorFormat = EditorFormat,
> = null | { render(context: EditorSlotContext<E, F>): ReactNode }["render"];
export interface EditorSlots<
  E extends EditorHost = EditorHost,
  F extends EditorFormat = EditorFormat,
> {
  readonly toolbar?: EditorSlot<E, F>;
  readonly navigation?: EditorSlot<E, F>;
  readonly properties?: EditorSlot<E, F>;
  readonly status?: EditorSlot<E, F>;
  readonly actions?: EditorSlot<E, F>;
}
export interface DelimitedOptions {
  numbers?: boolean;
  dates?: boolean;
  formulas?: boolean;
}
export interface MarkupImportOptions {
  readonly kind?: "markdown" | "html" | undefined;
  readonly maxBytes?: number | undefined;
  readonly maxChars?: number | undefined;
  readonly maxDepth?: number | undefined;
  readonly maxNodes?: number | undefined;
  readonly maxParagraphs?: number | undefined;
  readonly maxImages?: number | undefined;
  readonly maxImageBytes?: number | undefined;
}
export interface EditorDocument {
  readonly name: string;
  readonly bytes: Uint8Array;
  readonly url?: never;
  readonly blank?: never;
  readonly delimited?: DelimitedOptions;
  readonly markup?: MarkupImportOptions;
}
export type OfficeDocument =
  | EditorDocument
  | {
      readonly name: string;
      readonly url: string;
      readonly bytes?: never;
      readonly blank?: never;
      readonly delimited?: never;
      readonly markup?: never;
    }
  | {
      readonly name: string;
      readonly blank: true;
      readonly bytes?: never;
      readonly url?: never;
      readonly delimited?: never;
      readonly markup?: never;
    };
export interface EditorResources {
  readonly engine: EngineHandle;
  readonly workerUrl: URL;
  readonly fontsManifestUrl?: URL | undefined;
  readonly bundledFontsManifestSha256?: string | undefined;
  readonly fontSources?: BrowserEditorResources["fontSources"];
  readonly fontPolicy?: FontPolicyControlRequest | undefined;
  readonly fonts?: readonly {
    readonly identity: string;
    readonly bytes: Uint8Array;
  }[];
}
export interface SavedDocument extends EditorOutput {
  readonly name: string;
}
export interface CommonOptions<
  E extends EditorHost = EditorHost,
  F extends EditorFormat = EditorFormat,
> {
  readonly resources?: EditorResourceInput | undefined;
  /** A stable document key, optional tighter limits, or false for memory-only recovery. */
  readonly recovery?: RecoveryScope;
  readonly theme?: Theme;
  readonly locale?: Locale;
  readonly mode?: EditorMode;
  readonly allowDropOpen?: boolean;
  readonly slots?: EditorSlots<E, F>;
  readonly commands?: readonly CommandDefinition[];
  readonly plugins?: readonly ReactEditorPlugin[] | undefined;
  readonly onPluginError?: PluginErrorHandler | undefined;
  readonly revealPolicy?: Partial<RevealHostPolicy> | undefined;
  readonly onSave?: (document: SavedDocument) => Promise<void> | void;
  readonly onOpen?: () => Promise<void> | void;
  readonly signal?: AbortSignal;
  readonly styleNonce?: string;
  readonly commentAuthor?: { name: string; initials: string };
  readonly importNotice?: ExternalImportNotice | undefined;
  readonly onCreateEditableCopy?: CreateEditableCopyHandler | undefined;
  readonly showImportNotice?: boolean | undefined;
}

export interface EditorEvents<Instance> {
  readonly ref?: Ref<Instance> | undefined;
  readonly onReady?: ((instance: Instance) => void) | undefined;
  readonly onChange?: ((snapshot: MountedSnapshot) => void) | undefined;
  readonly onError?: ((error: unknown) => void) | undefined;
}
export interface ResolvedDocumentInput {
  readonly source: File | Blob | HttpRangeFile | Uint8Array | undefined;
  readonly ranged?: File | HttpRangeFile | undefined;
  readonly bytes?: Uint8Array | undefined;
  readonly originalBytes?: Uint8Array | undefined;
  readonly contentVersion?: string | undefined;
  readonly detectedFormat?: EditorFormat | "markdown" | "html" | undefined;
  readonly imported?: boolean | undefined;
}
export interface OpenDocumentOptions {
  readonly signal?: AbortSignal | undefined;
  readonly options?: CommonOptions | undefined;
  /** @internal */
  readonly resolved?: ResolvedDocumentInput | undefined;
}
/** Internal shell options; each domain owns its public options and budget. */
export interface EditorOptions<
  E extends EditorHost = EditorHost,
  F extends EditorFormat = EditorFormat,
> extends CommonOptions<E, F> {
  readonly document: OfficeDocument | File;
  /** @internal Non-escalatable read-only viewer lock. */
  readonly readOnlyLocked?: boolean | undefined;
  /** @internal Pre-probed immutable document snapshot. */
  readonly resolved?: ResolvedDocumentInput | undefined;
}
export type MountedSnapshot = EditorSnapshot & {
  readonly unconfirmedEdit: boolean;
  readonly recoveryBlocked: boolean;
  readonly name: string;
  readonly saving: boolean;
  readonly loading: boolean;
  readonly message: string;
  readonly newDocument: boolean;
  readonly mode: EditorMode;
};
export interface MountedMethods {
  getSnapshot(): MountedSnapshot;
  subscribe(listener: () => void): () => void;
  open(
    document: OfficeDocument | File,
    options?: OpenDocumentOptions,
  ): Promise<boolean>;
  save(): Promise<SavedDocument>;
  saveAs(name: string): Promise<SavedDocument>;
  print(): Promise<void>;
  confirmLeave?(signal?: AbortSignal): Promise<boolean>;
  close(signal?: AbortSignal): Promise<boolean>;
  dispose(): Promise<void>;
  setTheme(theme: Theme): void;
  setLocale(locale: Locale): void;
  setMode(mode: EditorMode): void;
  setRevealPolicy(policy?: Partial<RevealHostPolicy>): void;
  reveal(
    location: DocumentLocation,
    options?: RevealOptions,
  ): Promise<RevealResult>;
}
export interface MountedViewer<F extends EditorFormat = EditorFormat> {
  readonly format: F;
  getSnapshot(): MountedSnapshot;
  subscribe(listener: () => void): () => void;
  print(): Promise<void>;
  close(signal?: AbortSignal): Promise<boolean>;
  dispose(): Promise<void>;
  setTheme(theme: Theme): void;
  setLocale(locale: Locale): void;
  setRevealPolicy(policy?: Partial<RevealHostPolicy>): void;
  reveal(
    location: DocumentLocation,
    options?: RevealOptions,
  ): Promise<RevealResult>;
}
export type MountedProduct<
  E extends EditorHost,
  F extends EditorFormat,
> = MountedMethods & {
  readonly format: F;
  readonly editor: E;
  readonly commands: EditorCommandApi;
  create(document: { readonly name: string }): Promise<boolean>;
};
export interface EditorHost {
  getSnapshot(): EditorSnapshot;
  subscribe(listener: () => void): () => void;
  setPaused(paused: boolean): Promise<void>;
  lockReadOnly?(): void;
  setReadOnly(readOnly: boolean): void;
  setRevealPolicy?(policy?: Partial<RevealHostPolicy>): void;
  setLocale?(locale: Locale): void;
  setZoom(zoom: number): Promise<void>;
  fitToView?(): Promise<void>;
  undo(verify?: () => void): Promise<unknown>;
  redo(verify?: () => void): Promise<unknown>;
  copy(): Promise<void>;
  prepareContextMenu?(
    event: MouseEvent,
    signal: AbortSignal,
  ): Promise<void> | undefined;
  focus(): void;
  markSaved(output: EditorOutput): void;
  restoreSavedRevision?(revision: number, contentRevision: number): void;
  markDownloaded(output: EditorOutput): void;
  reveal?(
    location: DocumentLocation,
    options?: RevealOptions,
  ): Promise<RevealResult>;
  dispose(): Promise<void>;
}
export interface ClipboardActions {
  readonly canCopy: boolean;
  readonly textMode: boolean;
  readonly readOnly: boolean;
  readonly richText?: boolean;
  cut?(): Promise<void>;
  paste?(
    text: string,
    format: string,
    mode: "source" | "merge" | "text",
  ): Promise<void>;
  pasteClipboard?(): Promise<unknown>;
}
export interface OwnedFile<E extends EditorHost = EditorHost> {
  readonly format: EditorFormat;
  readonly editor: E;
  readonly surface: HTMLElement;
  readonly inputLimit: number;
  readonly fileInputLimit?: number;
  readonly delimitedInputLimit?: number;
  readonly originalName: string;
  readonly originalBytes?: Uint8Array;
  readonly fontFamilies?: readonly string[];
  readonly imported: boolean;
  readonly draftCanSave: boolean;
  cancelDraft?(): void;
  navigate(index: number): Promise<void> | undefined;
  recover(): Promise<void>;
  recoveryStatus?(): RecoveryStatus;
  subscribeRecovery?(listener: () => void): () => void;
  attachPluginBridge?(host: PluginHost): () => void;
  queryReadOnly?<R = unknown>(
    command: Readonly<Record<string, unknown>>,
    options?: { readonly signal?: AbortSignal | undefined },
  ): Promise<R>;
  previewTransaction?(
    label: string,
    fn: (tx: TransactionBuilder) => void,
    options?: {
      readonly trackingAuthor?: string | undefined;
      readonly trackingDate?: string | undefined;
    },
  ): Promise<TransactionPreview>;
  commitPreview?(preview: TransactionPreview): Promise<TransactionResult>;
  isReplaying?(): boolean;
  confirmSave?(
    revision: number,
    contentRevision: number,
    copy?: { source: Blob; name: string },
  ): Promise<void>;
  output(kind: string): Promise<EditorOutput>;
  /** Start a large-save file dialog in the click turn. Omit when the save stays in memory. */
  armHostSave?(name: string): Promise<FileSystemFileHandle> | undefined;
  pageImages?(format: "png" | "jpeg"): Promise<readonly EditorOutput[]>;
  clipboard(): ClipboardActions;
  dispose(): Promise<void>;
}
export interface PanelProps<E extends EditorHost = EditorHost> {
  controller: EditorController<E>;
  state: UiSnapshot<E>;
  file: OwnedFile<E>;
  disabled: boolean;
  workspace?: {
    readonly task: string | undefined;
    readonly portal: HTMLElement;
    readonly taskSelection?: Promise<unknown> | undefined;
    showTask(task?: string, selection?: Promise<unknown>): void;
  };
}
export type PanelSlot =
  | "edit"
  | "view"
  | "insert"
  | "layout"
  | "data"
  | "design"
  | "transitions"
  | "animations"
  | "object"
  | "actions"
  | "below-surface"
  | "references"
  | "review"
  | "table"
  | "picture"
  | "header-footer"
  | "pages"
  | "annotations"
  | "forms"
  | "navigation"
  | "pages-list"
  | "properties"
  | "before-surface"
  | "after-surface"
  | "status";
export interface RibbonTab {
  readonly id: PanelSlot;
  readonly label: MessageKey;
  readonly readOnly?: boolean;
  /** Shown only for the current selection, such as a picture or table. */
  readonly contextual?: boolean;
}
export interface Product<E extends EditorHost> {
  readonly format: EditorFormat;
  readonly canCreate: boolean;
  readonly delimited: boolean;
  readonly accept: string;
  readonly readLabel: boolean;
  readonly extraTabs: boolean;
  readonly addressStatus: boolean;
  readonly editReadOnly: boolean;
  readonly outputs: readonly {
    kind: string;
    label: MessageKey;
    title?: MessageKey;
  }[];
  prepare(
    document: OfficeDocument,
    parent: HTMLElement,
    signal: AbortSignal,
    locale: Locale,
    overrides?: OpenDocumentOptions,
  ): Promise<OwnedFile<E>>;
  prepareFile?(
    file: File,
    parent: HTMLElement,
    signal: AbortSignal,
    locale: Locale,
    overrides?: OpenDocumentOptions,
  ): Promise<OwnedFile<E>>;
  render(slot: PanelSlot, props: PanelProps<E>): ReactNode;
  /** Stable identity of the page, slide or sheet navigation structure. */
  catalog?(editor: E): readonly unknown[];
  /** Current task inferred from an active document interaction. */
  activeTask?(editor: E): string | undefined;
  /** Values read by a built-in UI region, used to skip unrelated updates. */
  observe?(
    region: PanelSlot | "ribbon",
    editor: E,
    task?: string,
  ): readonly unknown[] | undefined;
  localizeError?(locale: Locale, message: string): string;
  selectionKey?(editor: E): string;
  tabs?(props?: PanelProps<E>): readonly RibbonTab[];
  /** Primary action for a document object reached by pointer or keyboard. */
  objectAction?(
    props: PanelProps<E>,
    target: EventTarget | null,
    event?: MouseEvent,
  ): RibbonAction | undefined;
  /** Additional context menu actions for a document object after objectAction. */
  objectContextActions?(
    props: PanelProps<E>,
    target: EventTarget | null,
  ): readonly RibbonAction[] | undefined;
  /** Optional action for a plain pointer click that did not move. */
  objectClickAction?(
    props: PanelProps<E>,
    target: EventTarget | null,
    event: MouseEvent,
  ): RibbonAction | undefined;
  /** Close a task for the focused object before the editor handles Escape. */
  objectEscape?(props: PanelProps<E>, target: EventTarget | null): boolean;
  contextActions?(props: PanelProps<E>): readonly RibbonAction[];
  fileActions?(props: PanelProps<E>): readonly RibbonAction[];
  readonly reservedCommandIds?: readonly string[];
  readonly reservedCommandShortcuts?: readonly string[];
  commands?(props: PanelProps<E>): readonly CommandDefinition[];
}
export const mime: Record<EditorOutput["format"], string> = {
  png: "image/png",
  jpeg: "image/jpeg",
  csv: "text/csv;charset=utf-8",
  html: "text/html;charset=utf-8",
  markdown: "text/markdown;charset=utf-8",
  docx: "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
  xlsx: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
  pptx: "application/vnd.openxmlformats-officedocument.presentationml.presentation",
  pdf: "application/pdf",
};
export const DEFAULT_OFFICE_FONT_FAMILIES: readonly string[] = Object.freeze([
  "Arial",
  "Calibri",
  "Cambria",
  "Cambria Math",
  "Courier New",
  "Georgia",
  "Liberation Sans",
  "Noto Sans",
  "Tahoma",
  "Times New Roman",
  "Trebuchet MS",
  "Verdana",
  "宋体",
  "黑体",
  "微软雅黑",
]);
export function collectEditorFontFamilies(options?: {
  readonly catalogFamilies?: readonly string[] | undefined;
  readonly policyAliases?:
    Readonly<Record<string, readonly string[]>> | undefined;
}): readonly string[] {
  const seen = new Set<string>(DEFAULT_OFFICE_FONT_FAMILIES);
  for (const name of options?.catalogFamilies ?? []) {
    if (name && name !== "*" && !name.includes("|")) seen.add(name);
  }
  for (const name of Object.keys(options?.policyAliases ?? {})) {
    if (name && name !== "*" && !name.includes("|")) seen.add(name);
  }
  return Object.freeze([...seen]);
}
const emptyFontFamilies: readonly string[] = Object.freeze([]);
export function editorFontFamilies(controller: {
  readonly getUiSnapshot: () => {
    readonly file?: { readonly fontFamilies?: readonly string[] } | undefined;
  };
}): readonly string[] {
  return controller.getUiSnapshot().file?.fontFamilies ?? emptyFontFamilies;
}
