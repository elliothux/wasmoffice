import {
  AgentError,
  toAgentError,
  type ProjectedToolDescriptor,
} from "@wasmoffice/agent-core";
import { createDshSkillProvider } from "./skills-loader.js";
import type {
  DshActivationGate,
  DshActivationReason,
  DshAgentHandle,
  DshAgentTool,
  DshApprovalHandler,
  DshClientPanelDescriptor,
  DshToolCallContext,
  DshToolResult,
  DshWasmOfficePluginHandle,
  DshWasmOfficePluginOptions,
} from "./types.js";

import {
  WASMOFFICE_LIVE_SERVICE,
  WASMOFFICE_SKILLS_SERVICE,
  WASMOFFICE_TOOLS_SERVICE,
  wasmofficeLiveService,
  wasmofficeSkillsService,
  wasmofficeToolsService,
} from "./host/cordis-host.js";
import { WASMOFFICE_TAB_ID } from "./live-protocol.js";

export {
  WASMOFFICE_LIVE_SERVICE,
  WASMOFFICE_SKILLS_SERVICE,
  WASMOFFICE_TOOLS_SERVICE,
  wasmofficeLiveService,
  wasmofficeSkillsService,
  wasmofficeToolsService,
};
export const WASMOFFICE_CLIENT_PANEL_ID = WASMOFFICE_TAB_ID;

const DEFAULT_TOOL_PREFIX = "wasmoffice_";
const DEFAULT_ACTIVATION_SKILLS: readonly string[] = Object.freeze([
  "office",
  "office-docx",
  "office-xlsx",
  "office-pptx",
  "wasmoffice-slides",
]);
const DEFAULT_ACTIVATION_PATTERN =
  /\b(?:docx|xlsx|pptx|pdf|word|excel|powerpoint|spreadsheet|workbook|presentation|slides?|deck|office)\b/i;
const DRAFT_STAGING_TOOLS: ReadonlySet<string> = new Set([
  "deck_start",
  "deck_page",
]);
const DEFAULT_DESTRUCTIVE_TOOLS: ReadonlySet<string> = new Set([
  "replace_text",
  "apply_batch",
  "deck_build",
  "deck_replace",
]);

function isPlainRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function formatErrorResult(error: unknown): DshToolResult {
  const agentError = toAgentError(error);
  return {
    isError: true,
    content: `Error [${agentError.code}]: ${agentError.message}`,
    structured: agentError.toJSON(),
  };
}

function createActivationGate(
  toolNames: readonly string[],
  delayedDisclosure: boolean,
  activationSkills: readonly string[],
  activationPattern: RegExp,
  setAgentTools:
    ((agent: DshAgentHandle, names: readonly string[]) => void) | undefined,
): DshActivationGate {
  const skillSet = new Set(activationSkills);
  const toolSet = new Set(toolNames);
  const activeAgents = new WeakMap<DshAgentHandle, DshActivationReason>();

  const isActive = (agent: DshAgentHandle): boolean =>
    !delayedDisclosure || activeAgents.has(agent);

  const activate = (
    agent: DshAgentHandle,
    reason: DshActivationReason,
  ): void => {
    activeAgents.set(agent, reason);
    setAgentTools?.(agent, toolNames);
  };

  return {
    isActive,
    activate,
    handleSkillLoaded(agent: DshAgentHandle, skillName: string): boolean {
      if (!skillSet.has(skillName)) return false;
      activate(agent, "skill");
      return true;
    },
    handleUserIntent(agent: DshAgentHandle, text: string): boolean {
      if (!activationPattern.test(text)) return false;
      activate(agent, "intent");
      return true;
    },
    restoreFromHeader(agent: DshAgentHandle): boolean {
      if (!agent.declaredTools?.some((name) => toolSet.has(name))) {
        return false;
      }
      activate(agent, "header");
      return true;
    },
    listActiveToolNames(agent: DshAgentHandle): readonly string[] {
      return isActive(agent) ? toolNames : [];
    },
    deactivate(agent: DshAgentHandle): void {
      activeAgents.delete(agent);
      setAgentTools?.(agent, []);
    },
  };
}

function combineSignals(
  lifecycleSignal: AbortSignal,
  callerSignal: AbortSignal | undefined,
): { readonly signal: AbortSignal; readonly cleanup: () => void } {
  if (!callerSignal) {
    return { signal: lifecycleSignal, cleanup: () => {} };
  }
  const controller = new AbortController();
  const abortFrom = (source: AbortSignal) => {
    if (!controller.signal.aborted) {
      controller.abort(source.reason);
    }
  };
  if (lifecycleSignal.aborted) {
    abortFrom(lifecycleSignal);
    return { signal: controller.signal, cleanup: () => {} };
  }
  if (callerSignal.aborted) {
    abortFrom(callerSignal);
    return { signal: controller.signal, cleanup: () => {} };
  }
  const onLifecycle = () => abortFrom(lifecycleSignal);
  const onCaller = () => abortFrom(callerSignal);
  lifecycleSignal.addEventListener("abort", onLifecycle, { once: true });
  callerSignal.addEventListener("abort", onCaller, { once: true });
  return {
    signal: controller.signal,
    cleanup: () => {
      lifecycleSignal.removeEventListener("abort", onLifecycle);
      callerSignal.removeEventListener("abort", onCaller);
    },
  };
}

function buildDshTool(
  descriptor: ProjectedToolDescriptor,
  prefixedName: string,
  options: DshWasmOfficePluginOptions,
  activationGate: DshActivationGate,
  destructiveSet: ReadonlySet<string>,
  approvalHandler: DshApprovalHandler | undefined,
  isDisposed: () => boolean,
  lifecycleSignal: AbortSignal,
): DshAgentTool {
  const isWrite = descriptor.access === "write";
  const isDestructive =
    destructiveSet.has(descriptor.name) || destructiveSet.has(prefixedName);
  const isDraftStaging =
    options.destructiveTools === undefined &&
    DRAFT_STAGING_TOOLS.has(descriptor.name);
  const requiresApproval = isDestructive || (isWrite && !isDraftStaging);

  return {
    name: prefixedName,
    description: descriptor.description,
    access: descriptor.access,
    parameters: descriptor.parameters,
    ...(isWrite ? { requiresWrite: true } : {}),
    async execute(
      args: unknown,
      callContext: DshToolCallContext,
    ): Promise<DshToolResult> {
      if (isDisposed()) {
        return formatErrorResult(
          new AgentError("CANCELLED", "WasmOffice DSH plugin is disposed", {
            retryable: false,
          }),
        );
      }
      if (callContext.agent && !activationGate.isActive(callContext.agent)) {
        return formatErrorResult(
          new AgentError(
            "FORBIDDEN",
            `Tool "${prefixedName}" is not yet activated for agent "${callContext.agent.id}". Load an Office skill first.`,
            { details: { tool: prefixedName }, retryable: false },
          ),
        );
      }
      const combined = combineSignals(lifecycleSignal, callContext.signal);
      try {
        if (requiresApproval && approvalHandler) {
          const decision = await approvalHandler({
            toolName: prefixedName,
            sourceToolName: descriptor.name,
            access: descriptor.access,
            destructive: isDestructive,
            args: isPlainRecord(args) ? args : {},
            reason: isDestructive
              ? `Approval required before destructive tool "${prefixedName}".`
              : `Approval required before mutating tool "${prefixedName}".`,
            ...(callContext.agent !== undefined
              ? { agent: callContext.agent }
              : {}),
            signal: combined.signal,
          });
          if (isDisposed() || lifecycleSignal.aborted) {
            throw new AgentError(
              "CANCELLED",
              "WasmOffice DSH plugin is disposed",
              { retryable: false },
            );
          }
          if (callContext.signal?.aborted) {
            throw new AgentError(
              "CANCELLED",
              "Tool execution cancelled during approval",
              { retryable: false },
            );
          }
          if (!decision.approved) {
            throw new AgentError(
              "FORBIDDEN",
              decision.reason ??
                `Tool "${prefixedName}" denied by approval policy`,
              { details: { tool: prefixedName }, retryable: false },
            );
          }
        }
        const executeCatalog = () =>
          options.catalog.execute(descriptor.name, args, {
            policy: options.context.policy,
            signal: combined.signal,
            ...(callContext.callId !== undefined
              ? { callId: callContext.callId }
              : {}),
            ...(callContext.documentId !== undefined
              ? { documentId: callContext.documentId }
              : {}),
            ...(options.context.policy.workspaceRoot !== undefined
              ? { workspaceRoot: options.context.policy.workspaceRoot }
              : {}),
            ...(callContext.revision !== undefined
              ? { revision: callContext.revision }
              : {}),
            ...(callContext.contentRevision !== undefined
              ? { contentRevision: callContext.contentRevision }
              : {}),
          });
        const result = options.liveHub
          ? await options.liveHub.trackToolCall({
              sessionId:
                callContext.agent?.sessionId ??
                callContext.agent?.id ??
                "default",
              workspaceRoot:
                options.context.policy.workspaceRoot ?? process.cwd(),
              toolName: prefixedName,
              sourceTool: descriptor.name,
              args: isPlainRecord(args) ? args : {},
              callId:
                callContext.callId ??
                `${prefixedName}-${Date.now().toString(36)}`,
              run: executeCatalog,
            })
          : await executeCatalog();
        return {
          isError: false,
          content: result.data,
          structured: {
            tool: prefixedName,
            sourceTool: descriptor.name,
            ...(result.receipt !== undefined
              ? { receipt: result.receipt }
              : {}),
            ...(result.outputBytes !== undefined
              ? { outputBytes: result.outputBytes }
              : {}),
            ...(result.untrustedContent !== undefined
              ? { untrustedContent: result.untrustedContent }
              : {}),
          },
        };
      } catch (error) {
        return formatErrorResult(error);
      } finally {
        combined.cleanup();
      }
    },
  };
}

/**
 * Create and register the decoupled DSH WasmOffice plugin (`wasmoffice-skills`
 * and `wasmoffice-tools`) over a `ToolCatalog` and DSH host context.
 */
export function createDshWasmOfficePlugin(
  options: DshWasmOfficePluginOptions,
): DshWasmOfficePluginHandle {
  const { context, catalog } = options;
  const prefix = options.toolPrefix ?? DEFAULT_TOOL_PREFIX;
  const delayedDisclosure = options.delayedDisclosure ?? true;
  const activationSkills =
    options.activationSkills ?? DEFAULT_ACTIVATION_SKILLS;
  const activationPattern =
    options.activationPattern ?? DEFAULT_ACTIVATION_PATTERN;
  const destructiveSet = new Set(
    options.destructiveTools ?? DEFAULT_DESTRUCTIVE_TOOLS,
  );
  const approvalHandler = options.approvalHandler ?? context.approvalHandler;

  const descriptors = catalog.list(context.policy, "full");
  const prefixedEntries = descriptors.map((descriptor) => ({
    descriptor,
    prefixedName: descriptor.name.startsWith(prefix)
      ? descriptor.name
      : `${prefix}${descriptor.name}`,
  }));

  const seenNames = new Set<string>();
  for (const { prefixedName } of prefixedEntries) {
    if (seenNames.has(prefixedName)) {
      throw new AgentError(
        "DUPLICATE_TOOL",
        `Duplicate projected tool name "${prefixedName}"`,
        { details: { tool: prefixedName }, retryable: false },
      );
    }
    seenNames.add(prefixedName);
  }

  const toolNames = Object.freeze(
    prefixedEntries.map((entry) => entry.prefixedName),
  );
  const activationGate = createActivationGate(
    toolNames,
    delayedDisclosure,
    activationSkills,
    activationPattern,
    context.tools.setAgentTools?.bind(context.tools),
  );

  const skillProvider = createDshSkillProvider({
    skillsDir: options.skillsDir,
  });
  const disposers: Array<() => void> = [];
  const lifecycleAbort = new AbortController();
  let disposed = false;

  const disposeReason = () =>
    new AgentError("CANCELLED", "WasmOffice DSH plugin is disposed", {
      retryable: false,
    });

  const rollback = (): void => {
    for (let i = disposers.length - 1; i >= 0; i--) {
      try {
        disposers[i]?.();
      } catch {
        /* Complete remaining teardowns even if one host disposer throws. */
      }
    }
    disposers.length = 0;
  };

  try {
    disposers.push(context.skills.registerProvider(skillProvider));
    for (const { descriptor, prefixedName } of prefixedEntries) {
      const tool = buildDshTool(
        descriptor,
        prefixedName,
        options,
        activationGate,
        destructiveSet,
        approvalHandler,
        () => disposed,
        lifecycleAbort.signal,
      );
      disposers.push(context.tools.register(tool));
    }
  } catch (error) {
    disposed = true;
    lifecycleAbort.abort(disposeReason());
    rollback();
    throw error;
  }

  const getClientPanelDescriptor = (): DshClientPanelDescriptor =>
    Object.freeze({
      id: WASMOFFICE_CLIENT_PANEL_ID,
      title: "WasmOffice Preview & Review",
      entry: "./dist/client.js",
      capabilities: Object.freeze([
        "preview",
        "live",
        "timeline",
        "thumbnails",
        "audit",
      ]),
      supportedFormats: Object.freeze([...context.policy.allowedFormats]),
    });

  return {
    serviceIds: Object.freeze([
      WASMOFFICE_SKILLS_SERVICE,
      WASMOFFICE_TOOLS_SERVICE,
    ]),
    toolNames,
    skillProvider,
    activationGate,
    loadSkills: () => skillProvider.list(),
    getClientPanelDescriptor,
    dispose(): void {
      if (disposed) return;
      disposed = true;
      lifecycleAbort.abort(disposeReason());
      rollback();
    },
  };
}
