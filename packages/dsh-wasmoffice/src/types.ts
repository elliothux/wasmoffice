import type {
  ToolAccess,
  ToolCatalog,
  ToolFormat,
  ToolObjectSchema,
  ToolPolicy,
} from "@wasmoffice/agent-core";
import type { WasmofficeLiveHub } from "./host/live-hub.js";

/** Default precedence rank for bundled host skills. Lower values win on same-name ties. */
export const BUNDLED_SKILL_RANK = 100;

/** Precedence rank attached to WasmOffice routing skills so they shadow lower-priority defaults. */
export const OFFICE_ROUTE_RANK = BUNDLED_SKILL_RANK - 1;

export interface DshAgentHandle {
  readonly id: string;
  readonly sessionId?: string | undefined;
  readonly declaredTools?: readonly string[] | undefined;
}

export interface DshToolCallContext {
  readonly agent?: DshAgentHandle | undefined;
  readonly signal?: AbortSignal | undefined;
  readonly callId?: string | undefined;
  readonly documentId?: string | undefined;
  readonly revision?: number | undefined;
  readonly contentRevision?: string | undefined;
}

export interface DshToolResult {
  readonly isError?: boolean | undefined;
  readonly content: unknown;
  readonly structured?: unknown;
}

export interface DshAgentTool {
  readonly name: string;
  readonly description: string;
  readonly access: ToolAccess;
  readonly parameters: ToolObjectSchema;
  readonly requiresWrite?: boolean | undefined;
  execute(args: unknown, context: DshToolCallContext): Promise<DshToolResult>;
}

export interface DshToolRegistry {
  register(tool: DshAgentTool): () => void;
  setAgentTools?(agent: DshAgentHandle, names: readonly string[]): void;
  list?(agent?: DshAgentHandle): readonly DshAgentTool[];
}

export interface DshSkillResource {
  readonly relativePath: string;
  readonly content: string;
  readonly contentType: string;
}

export interface DshSkillRecord {
  readonly id: string;
  readonly name: string;
  readonly description: string;
  readonly body: string;
  readonly version?: string | undefined;
  readonly routeRank: number;
  readonly directory: string;
  readonly skillPath: string;
  readonly references: readonly string[];
  readonly assets: readonly string[];
  readonly source: "bundled";
  readonly invocation: {
    readonly modelInvocable: true;
    readonly userInvocable: true;
  };
}

export interface DshSkillProvider {
  readonly name: string;
  list(): Promise<readonly DshSkillRecord[]>;
  get(nameOrId: string): Promise<DshSkillRecord | undefined>;
  readResource(
    nameOrId: string,
    relativePath: string,
  ): Promise<DshSkillResource>;
}

export interface DshSkillRegistry {
  registerProvider(provider: DshSkillProvider): () => void;
}

export type DshActivationReason = "skill" | "intent" | "header" | "manual";

export interface DshActivationGate {
  isActive(agent: DshAgentHandle): boolean;
  activate(agent: DshAgentHandle, reason: DshActivationReason): void;
  handleSkillLoaded(agent: DshAgentHandle, skillName: string): boolean;
  handleUserIntent(agent: DshAgentHandle, text: string): boolean;
  restoreFromHeader(agent: DshAgentHandle): boolean;
  listActiveToolNames(agent: DshAgentHandle): readonly string[];
  deactivate(agent: DshAgentHandle): void;
}

export interface DshApprovalRequest {
  readonly toolName: string;
  readonly sourceToolName: string;
  readonly access: ToolAccess;
  readonly destructive: boolean;
  readonly args: Readonly<Record<string, unknown>>;
  readonly reason: string;
  readonly agent?: DshAgentHandle | undefined;
  readonly signal?: AbortSignal | undefined;
}

export type DshApprovalDecision =
  | { readonly approved: true }
  | { readonly approved: false; readonly reason?: string | undefined };

export type DshApprovalHandler = (
  request: DshApprovalRequest,
) => DshApprovalDecision | Promise<DshApprovalDecision>;

export interface DshClientPanelDescriptor {
  readonly id: string;
  readonly title: string;
  readonly entry: string;
  readonly capabilities: readonly string[];
  readonly supportedFormats: readonly ToolFormat[];
}

export interface DshPluginContext {
  readonly tools: DshToolRegistry;
  readonly skills: DshSkillRegistry;
  readonly policy: ToolPolicy;
  readonly approvalHandler?: DshApprovalHandler | undefined;
}

export interface DshWasmofficePluginOptions {
  readonly context: DshPluginContext;
  readonly catalog: ToolCatalog;
  readonly skillsDir?: string | undefined;
  readonly toolPrefix?: string | undefined;
  readonly delayedDisclosure?: boolean | undefined;
  readonly activationSkills?: readonly string[] | undefined;
  readonly activationPattern?: RegExp | undefined;
  readonly approvalHandler?: DshApprovalHandler | undefined;
  readonly destructiveTools?: readonly string[] | undefined;
  readonly liveHub?: WasmofficeLiveHub | undefined;
}

export interface DshWasmofficePluginHandle {
  readonly serviceIds: readonly [string, string];
  readonly toolNames: readonly string[];
  readonly skillProvider: DshSkillProvider;
  readonly activationGate: DshActivationGate;
  loadSkills(): Promise<readonly DshSkillRecord[]>;
  getClientPanelDescriptor(): DshClientPanelDescriptor;
  dispose(): void;
}
