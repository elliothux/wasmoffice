import type { DocumentLocation, RevealResult } from "@wasmoffice/wasm/inspect";
import {
  CORE_PLUGIN_CAPABILITIES,
  type CorePlugin,
  type CorePluginCapability,
  type CorePluginContext,
  type PluginCommandDecision,
  type PluginCommitEvent,
  type PluginErrorEvent,
  type PluginErrorHandler,
  type PluginFormat,
  type PluginHookName,
  type PluginTeardown,
  type PluginTier,
} from "@wasmoffice/wasm/plugins";
import type { CommandDefinition, CommandTarget } from "./editor-commands.js";
import type { RevealOptions } from "./reveal.js";
import type {
  TransactionBuilder,
  TransactionPreview,
  TransactionResult,
} from "./transaction.js";

export {
  CORE_PLUGIN_CAPABILITIES,
  type CorePlugin,
  type CorePluginCapability,
  type CorePluginContext,
  type PluginCommandDecision,
  type PluginCommitEvent,
  type PluginErrorEvent,
  type PluginErrorHandler,
  type PluginFormat,
  type PluginHookName,
  type PluginTeardown,
  type PluginTier,
};

export const WEB_HOST_PLUGIN_CAPABILITIES = Object.freeze([
  ...CORE_PLUGIN_CAPABILITIES,
  "menus",
  "shortcuts",
  "paste",
  "overlay",
  "selection",
  "query",
  "reveal",
] as const);

export interface PluginPasteData {
  readonly text: string;
  readonly html?: string;
  readonly types?: readonly string[];
}

export type PluginPasteDecision =
  | { readonly action: "allow" }
  | { readonly action: "reject"; readonly reason: string }
  | {
      readonly action: "rewrite";
      readonly text?: string;
      readonly html?: string;
    };

export interface PluginMenuItem {
  readonly id: string;
  readonly label: string;
  readonly commandId: string;
  readonly group?: string;
  readonly icon?: string;
  readonly shortcut?: string;
  readonly order?: number;
}

export interface PluginMenus {
  readonly ribbon?: readonly PluginMenuItem[];
  readonly contextMenu?: readonly PluginMenuItem[];
}

export interface PluginShortcut {
  readonly id: string;
  readonly shortcut: string;
  readonly commandId: string;
}

export interface PluginTarget extends CommandTarget {
  readonly generation?: number;
}

export interface PluginSelectionEvent {
  readonly documentId: string;
  readonly revision: number;
  readonly selection: string;
  readonly generation: number;
}

export interface PluginTransactionOptions {
  readonly trackingAuthor?: string | undefined;
  readonly trackingDate?: string | undefined;
}

export interface PluginQueryOptions {
  readonly signal?: AbortSignal | undefined;
}

export interface WebPluginContext extends CorePluginContext {
  readonly getDocumentId: () => string;
  readonly getSelection: () => string;
  readonly getSelectionGeneration: () => number;
  readonly getTarget: () => PluginTarget | undefined;
  readonly verifyTarget: (target: PluginTarget | undefined) => boolean;
  readonly queryReadOnly?:
    | (<R = unknown>(
        command: Readonly<Record<string, unknown>>,
        options?: PluginQueryOptions,
      ) => Promise<R>)
    | undefined;
  readonly previewTransaction?:
    | ((
        label: string,
        fn: (tx: TransactionBuilder) => void,
        options?: PluginTransactionOptions,
      ) => Promise<TransactionPreview>)
    | undefined;
  readonly commitPreview?:
    ((preview: TransactionPreview) => Promise<TransactionResult>) | undefined;
  readonly reveal?:
    | ((
        location: DocumentLocation,
        options?: RevealOptions,
      ) => Promise<RevealResult>)
    | undefined;
  readonly undo?: ((verify?: () => void) => Promise<unknown>) | undefined;
  readonly getSavedRevision?: (() => number) | undefined;
  readonly isModified?: (() => boolean) | undefined;
  readonly subscribeState?: ((listener: () => void) => () => void) | undefined;
}

export interface WebPluginOverlayContext extends WebPluginContext {
  readonly container: HTMLElement;
}

/** Browser host plugin contract extending `CorePlugin` with commands, menus, paste, overlays, and selection. */
export interface WebHostPlugin<
  Cmd = Record<string, unknown>,
> extends CorePlugin<Cmd> {
  readonly commands?: readonly CommandDefinition[];
  readonly shortcuts?: readonly PluginShortcut[];
  beforePaste?(
    ctx: WebPluginContext,
    data: PluginPasteData,
  ): PluginPasteDecision | Promise<PluginPasteDecision>;
  readonly menus?: PluginMenus;
  mountDomOverlay?(ctx: WebPluginOverlayContext): PluginTeardown;
  onSelectionChange?(
    ctx: WebPluginContext,
    selection: PluginSelectionEvent,
  ): void;
}

export interface SessionPluginOptions {
  readonly plugins?: readonly CorePlugin[];
  readonly onPluginError?: PluginErrorHandler;
}

export interface PluginHostReserved {
  readonly commandIds?: readonly string[];
  readonly shortcuts?: readonly string[];
}

export interface PluginHostOptions {
  readonly format: PluginFormat;
  readonly tier?: PluginTier;
  readonly supportedCapabilities?: readonly string[];
  readonly reservedCommandIds?: readonly string[];
  readonly reservedShortcuts?: readonly string[];
  readonly isReplaying?: () => boolean;
  readonly getDocumentId?: () => string;
  readonly getRevision?: () => number;
  readonly getSelection?: () => string;
  readonly getTarget?: () => CommandTarget | undefined;
  readonly queryReadOnly?:
    | (<R = unknown>(
        command: Readonly<Record<string, unknown>>,
        options?: PluginQueryOptions,
      ) => Promise<R>)
    | undefined;
  readonly previewTransaction?:
    | ((
        label: string,
        fn: (tx: TransactionBuilder) => void,
        options?: PluginTransactionOptions,
      ) => Promise<TransactionPreview>)
    | undefined;
  readonly commitPreview?:
    ((preview: TransactionPreview) => Promise<TransactionResult>) | undefined;
  readonly reveal?:
    | ((
        location: DocumentLocation,
        options?: RevealOptions,
      ) => Promise<RevealResult>)
    | undefined;
  readonly undo?: ((verify?: () => void) => Promise<unknown>) | undefined;
  readonly getSavedRevision?: (() => number) | undefined;
  readonly isModified?: (() => boolean) | undefined;
  readonly subscribeState?: ((listener: () => void) => () => void) | undefined;
  readonly onError?: PluginErrorHandler;
}

export type PluginCommandOutcome<Cmd> =
  | { readonly action: "allow"; readonly command: Cmd }
  | {
      readonly action: "reject";
      readonly reason: string;
      readonly pluginId: string;
    };

export type PluginPasteOutcome =
  | { readonly action: "allow"; readonly data: PluginPasteData }
  | {
      readonly action: "reject";
      readonly reason: string;
      readonly pluginId: string;
    };
