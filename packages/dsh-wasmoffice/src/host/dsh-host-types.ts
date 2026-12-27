import type { IncomingMessage, ServerResponse } from "node:http";

/** Structural view of DSH `webServer` admission peer (0.2.2+ / 0.3.0-rc.5). */
export interface DshWebPeer {
  readonly principal?: {
    readonly kind?: string | undefined;
  } | null;
}

/** Structural view of legacy DSH `connection` trust fence (0.1.5-rc.x). */
export interface DshConnectionTrust {
  requestRejection?(request: IncomingMessage): number | undefined;
}

export interface DshWebRouteRegistration {
  readonly kind: "exact" | "prefix";
  readonly path: string;
  readonly auth?: "required" | "none" | undefined;
  handler(
    request: IncomingMessage,
    response: ServerResponse,
    peer?: DshWebPeer,
  ): void | Promise<void>;
}

export interface DshWebServerService {
  register(route: DshWebRouteRegistration): () => void;
}

export interface DshSessionRecord {
  readonly id?: string | undefined;
  readonly cwd?: string | undefined;
  readonly workspace?: string | undefined;
  readonly workspaceRoot?: string | undefined;
  readonly root?: string | undefined;
  readonly directory?: string | undefined;
}

export interface DshSessionsService {
  get?(sessionId: string): DshSessionRecord | undefined;
  find?(sessionId: string): DshSessionRecord | undefined;
  getWorkspace?(sessionId: string): string | undefined;
  cwdOf?(sessionId: string): string | undefined;
}

export interface DshSandboxPolicyService {
  readonly workspaceRoot?: string | undefined;
  resolve?(input: {
    readonly session: unknown;
  }): { readonly workspaceRoot?: string | undefined } | undefined;
}

export interface DshStoredSessionStat {
  readonly header?:
    | ({ readonly cwd?: string | undefined } & Readonly<
        Record<string, unknown>
      >)
    | undefined;
}

export interface DshSessionPersistenceService {
  stat?(
    sessionId: string,
    options?: { readonly signal?: AbortSignal | undefined },
  ):
    | Promise<DshStoredSessionStat | undefined>
    | DshStoredSessionStat
    | undefined;
}

export interface DshSessionProjectionsService {
  getProjectionsFromCache?(
    header: unknown,
    keys: readonly string[],
  ):
    | { readonly values?: { readonly workingDirectory?: string | undefined } }
    | undefined;
}

export interface DshSkillCandidate {
  readonly name: string;
  readonly description: string;
  readonly invocation: {
    readonly modelInvocable: true;
    readonly userInvocable: true;
  };
  readonly provider: string;
  readonly source: "bundled";
  readonly resourceBase: {
    readonly kind: "directory";
    readonly path: string;
  };
  readonly rank: number;
  readonly locator: URL;
}

export interface DshSkillDefinition {
  readonly name: string;
  readonly description: string;
  readonly invocation: {
    readonly modelInvocable: true;
    readonly userInvocable: true;
  };
  readonly provider: string;
  readonly source: "bundled";
  readonly resourceBase?: {
    readonly kind: "directory";
    readonly path: string;
  };
  readonly content: string;
}

export interface DshHostSkillProvider {
  readonly name: string;
  list(): Promise<readonly DshSkillCandidate[]>;
  get(candidate: DshSkillCandidate): Promise<DshSkillDefinition>;
}

export interface DshHostSkillsService {
  registerProvider(
    providerOrFactory: DshHostSkillProvider | (() => DshHostSkillProvider),
  ): (() => void) | void;
}

export interface DshToolExecContext {
  readonly callId?: string | undefined;
  readonly signal?: AbortSignal | undefined;
  readonly agent?: {
    readonly id?: string | undefined;
    readonly session?: DshSessionRecord | undefined;
  };
}

export interface DshHostToolDefinition {
  readonly name: string;
  readonly description: string;
  readonly parameters: Readonly<Record<string, unknown>>;
  readonly output?: {
    readonly schema?: Readonly<Record<string, unknown>>;
    readonly render?: (
      args: unknown,
      value: unknown,
    ) => readonly { readonly type: "text"; readonly text: string }[];
  };
  execute(args: unknown, exec: DshToolExecContext): Promise<unknown>;
  presentCall?: (args: unknown) => Readonly<Record<string, unknown>>;
}

export interface DshHostToolsService {
  register?(tool: DshHostToolDefinition): (() => void) | void;
  include?(source: {
    get(name: string, scope?: unknown): DshHostToolDefinition | undefined;
    getAll(scope?: unknown): readonly DshHostToolDefinition[];
  }): (() => void) | void;
}

/** Minimal structural Cordis context used by DSH host plugin entrypoints. */
export interface DshCordisContext {
  readonly webServer?: DshWebServerService | undefined;
  readonly sessions?: DshSessionsService | undefined;
  readonly sandboxPolicy?: DshSandboxPolicyService | undefined;
  readonly sessionPersistence?: DshSessionPersistenceService | undefined;
  readonly sessionProjections?: DshSessionProjectionsService | undefined;
  readonly connection?: DshConnectionTrust | undefined;
  readonly skills?: DshHostSkillsService | undefined;
  readonly tools?: DshHostToolsService | undefined;
  effect?(
    callback: () => (() => void) | void,
    label?: string,
  ): (() => void) | void;
  plugin?(plugin: unknown, config?: unknown): unknown;
  on?(
    event: string,
    listener: (...args: unknown[]) => unknown,
    options?: Readonly<Record<string, unknown>>,
  ): (() => void) | void;
  get?(name: string): unknown;
}
