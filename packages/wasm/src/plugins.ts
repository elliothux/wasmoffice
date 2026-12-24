export type PluginFormat = "docx" | "xlsx" | "pptx" | "pdf";
export type PluginTier = "core" | "web" | "react";

export const CORE_PLUGIN_CAPABILITIES = Object.freeze([
  "commands",
  "save",
  "commit",
  "transactions",
] as const);

export type CorePluginCapability = (typeof CORE_PLUGIN_CAPABILITIES)[number];

export interface PluginCommitEvent {
  readonly format: PluginFormat;
  readonly operation: string;
  readonly revision: number;
  readonly contentRevision?: number | undefined;
  readonly changed: boolean;
  readonly label?: string | undefined;
  readonly summary?: unknown;
  readonly commandCount?: number | undefined;
  readonly appliedSteps?: number | undefined;
  readonly source: "command" | "transaction";
}

export type PluginCommandDecision<Cmd = Record<string, unknown>> =
  | { readonly action: "allow" }
  | {
      readonly action: "reject";
      readonly reason: string;
      readonly code?: string | undefined;
    }
  | { readonly action: "rewrite"; readonly command: Cmd };

export type PluginHookName =
  | "install"
  | "dispose"
  | "beforeCommand"
  | "beforeSave"
  | "onCommit"
  | "beforePaste"
  | "mountDomOverlay"
  | "onSelectionChange"
  | "renderPanel"
  | "renderWidget"
  | "renderOverlay";

export interface PluginErrorEvent {
  readonly pluginId: string;
  readonly hook: PluginHookName;
  readonly error: unknown;
}

export type PluginErrorHandler = (event: PluginErrorEvent) => void;
export type PluginTeardown = () => void | Promise<void>;

export interface CorePluginContext {
  readonly pluginId: string;
  readonly format: PluginFormat;
  readonly tier: PluginTier;
  readonly capabilities: ReadonlySet<string>;
  readonly isReplaying: () => boolean;
  readonly getRevision: () => number;
  readonly sessionId?: number | undefined;
}

/** DOM-free plugin contract shared across Node, headless sessions, web hosts, and React hosts. */
export interface CorePlugin<Cmd = Record<string, unknown>> {
  readonly id: string;
  readonly apiVersion: 1;
  readonly formats: readonly PluginFormat[];
  readonly capabilities: readonly string[];
  install?(
    ctx: CorePluginContext,
  ): void | PluginTeardown | Promise<void | PluginTeardown>;
  beforeCommand?(
    ctx: CorePluginContext,
    cmd: Cmd,
  ): PluginCommandDecision<Cmd> | Promise<PluginCommandDecision<Cmd>>;
  beforeSave?(
    ctx: CorePluginContext,
    bytes: Uint8Array,
  ): Uint8Array | void | Promise<Uint8Array | void>;
  onCommit?(
    ctx: CorePluginContext,
    event: PluginCommitEvent,
  ): void | Promise<void>;
}
