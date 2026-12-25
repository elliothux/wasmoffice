import type { DocumentLocation } from "@wasmoffice/wasm";
import { AgentError, toAgentError } from "./errors.js";
export {
  CORE_TOOL_DEFINITIONS,
  getProtocolProjectionSummary,
} from "./catalog-definitions.js";

export type ToolAccess = "read" | "preview" | "write" | "render" | "skill";
export type ToolCapability =
  "docx" | "xlsx" | "pptx" | "pdf" | "render" | "deck" | "skill" | "audit";
export type ToolFormat = "docx" | "xlsx" | "pptx" | "pdf";
export type ToolMode = "compact" | "full";

export interface ToolStringSchema {
  readonly type: "string";
  readonly description?: string | undefined;
  readonly enum?: readonly string[] | undefined;
  readonly minLength?: number | undefined;
  readonly maxLength?: number | undefined;
  readonly default?: string | undefined;
  readonly examples?: readonly string[] | undefined;
}

export interface ToolNumberSchema {
  readonly type: "number" | "integer";
  readonly description?: string | undefined;
  readonly enum?: readonly number[] | undefined;
  readonly min?: number | undefined;
  readonly max?: number | undefined;
  readonly default?: number | undefined;
  readonly examples?: readonly number[] | undefined;
}

export interface ToolBooleanSchema {
  readonly type: "boolean";
  readonly description?: string | undefined;
  readonly enum?: readonly boolean[] | undefined;
  readonly default?: boolean | undefined;
}

export interface ToolArraySchema {
  readonly type: "array";
  readonly description?: string | undefined;
  readonly items: ToolParameterSchema;
  readonly minItems?: number | undefined;
  readonly maxItems?: number | undefined;
  readonly default?: readonly unknown[] | undefined;
}

export interface ToolObjectSchema {
  readonly type: "object";
  readonly description?: string | undefined;
  readonly properties: Readonly<Record<string, ToolParameterSchema>>;
  readonly required?: readonly string[] | undefined;
  readonly additionalProperties?: boolean | undefined;
}

export type ToolParameterSchema =
  | ToolStringSchema
  | ToolNumberSchema
  | ToolBooleanSchema
  | ToolArraySchema
  | ToolObjectSchema;

export interface ToolPolicy {
  readonly allowedCapabilities: readonly ToolCapability[];
  readonly allowedFormats: readonly ToolFormat[];
  readonly allowedDocumentIds: readonly string[];
  readonly workspaceRoot?: string | undefined;
  readonly allowWrites: boolean;
  readonly allowNetwork: boolean;
  readonly allowScreenshots: boolean;
  readonly maxOutputBytes: number;
  readonly maxToolTimeoutMs: number;
}

export interface ToolReceipt {
  readonly receiptId: string;
  readonly committed: boolean;
  readonly revision: number;
  readonly contentRevision?: number | undefined;
  readonly summary: string;
  readonly appliedSteps?: number | undefined;
  readonly undoable?: boolean | undefined;
  readonly timestamp: string;
}

export interface ToolProtocolMeta {
  readonly format?: ToolFormat | undefined;
  readonly publicCount?: number | undefined;
  readonly batchableCount?: number | undefined;
  readonly operation?: string | undefined;
  readonly access?: "ReadOnly" | "Mutating" | "Lifecycle" | undefined;
}

export interface ToolDefinition {
  readonly name: string;
  readonly description: string;
  readonly summary: string;
  readonly access: ToolAccess;
  readonly capabilities: readonly ToolCapability[];
  readonly formats?: readonly ToolFormat[] | undefined;
  readonly requiresWrite?: boolean | undefined;
  readonly requiresNetwork?: boolean | undefined;
  readonly requiresScreenshot?: boolean | undefined;
  readonly parameters: ToolObjectSchema;
  readonly examples?: readonly Readonly<Record<string, unknown>>[] | undefined;
  readonly protocol?: ToolProtocolMeta | undefined;
}

export interface ToolExecutionContext {
  readonly policy: ToolPolicy;
  readonly signal?: AbortSignal | undefined;
  readonly callId?: string | undefined;
  readonly documentId?: string | undefined;
  readonly workspaceRoot?: string | undefined;
  readonly revision?: number | undefined;
  readonly contentRevision?: string | undefined;
}

export interface ToolExecutionResult {
  readonly data: unknown;
  readonly receipt?: ToolReceipt | undefined;
  readonly outputBytes?: number | undefined;
  readonly untrustedContent?: boolean | undefined;
}

export type ToolHandler = (
  args: Readonly<Record<string, unknown>>,
  context: ToolExecutionContext,
) => ToolExecutionResult | Promise<ToolExecutionResult>;

export interface ProjectedToolDescriptor {
  readonly name: string;
  readonly description: string;
  readonly access: ToolAccess;
  readonly capabilities?: readonly ToolCapability[] | undefined;
  readonly formats?: readonly ToolFormat[] | undefined;
  readonly parameters: ToolObjectSchema;
  readonly examples?: readonly Readonly<Record<string, unknown>>[] | undefined;
  readonly protocol?: ToolProtocolMeta | undefined;
}

const textEncoder = new TextEncoder();
const pathArgKeys: ReadonlySet<string> = new Set([
  "path",
  "filePath",
  "outputPath",
  "targetPath",
  "sourcePath",
  "workspacePath",
]);
const schemePattern = /^[a-zA-Z][a-zA-Z0-9+.-]*:/;
const windowsDrivePattern = /^[a-zA-Z]:\//;

function isPlainObject(value: unknown): value is Record<string, unknown> {
  if (typeof value !== "object" || value === null || Array.isArray(value)) {
    return false;
  }
  const proto: unknown = Object.getPrototypeOf(value);
  return proto === Object.prototype || proto === null;
}

function invalidInput(message: string, path: string): AgentError {
  return new AgentError("INVALID_INPUT", `${message} (at ${path})`, {
    details: { path },
    retryable: false,
  });
}

/** Validate a runtime value against the strict `ToolParameterSchema` subset. */
export function validateSchemaValue(
  schema: ToolParameterSchema,
  value: unknown,
  path = "$",
): void {
  switch (schema.type) {
    case "string": {
      if (typeof value !== "string") {
        throw invalidInput("Expected string", path);
      }
      if (schema.minLength !== undefined && value.length < schema.minLength) {
        throw invalidInput(
          `String length must be >= ${schema.minLength}`,
          path,
        );
      }
      if (schema.maxLength !== undefined && value.length > schema.maxLength) {
        throw invalidInput(
          `String length must be <= ${schema.maxLength}`,
          path,
        );
      }
      if (schema.enum && !schema.enum.includes(value)) {
        throw invalidInput(
          `Value must be one of [${schema.enum.join(", ")}]`,
          path,
        );
      }
      return;
    }
    case "number":
    case "integer": {
      if (typeof value !== "number" || !Number.isFinite(value)) {
        throw invalidInput(`Expected finite ${schema.type}`, path);
      }
      if (schema.type === "integer" && !Number.isInteger(value)) {
        throw invalidInput("Expected integer", path);
      }
      if (schema.min !== undefined && value < schema.min) {
        throw invalidInput(`Number must be >= ${schema.min}`, path);
      }
      if (schema.max !== undefined && value > schema.max) {
        throw invalidInput(`Number must be <= ${schema.max}`, path);
      }
      if (schema.enum && !schema.enum.includes(value)) {
        throw invalidInput(
          `Value must be one of [${schema.enum.join(", ")}]`,
          path,
        );
      }
      return;
    }
    case "boolean": {
      if (typeof value !== "boolean") {
        throw invalidInput("Expected boolean", path);
      }
      if (schema.enum && !schema.enum.includes(value)) {
        throw invalidInput(
          `Value must be one of [${schema.enum.join(", ")}]`,
          path,
        );
      }
      return;
    }
    case "array": {
      if (!Array.isArray(value)) {
        throw invalidInput("Expected array", path);
      }
      if (schema.minItems !== undefined && value.length < schema.minItems) {
        throw invalidInput(`Array length must be >= ${schema.minItems}`, path);
      }
      if (schema.maxItems !== undefined && value.length > schema.maxItems) {
        throw invalidInput(`Array length must be <= ${schema.maxItems}`, path);
      }
      for (let i = 0; i < value.length; i += 1) {
        const desc = Object.getOwnPropertyDescriptor(value, i);
        if (
          !desc ||
          desc.get !== undefined ||
          desc.set !== undefined ||
          !("value" in desc)
        ) {
          throw invalidInput(
            "Sparse or accessor array entries are forbidden",
            `${path}[${i}]`,
          );
        }
        validateSchemaValue(schema.items, desc.value, `${path}[${i}]`);
      }
      return;
    }
    case "object": {
      if (!isPlainObject(value)) {
        throw invalidInput("Expected plain object", path);
      }
      if (Object.getOwnPropertySymbols(value).length > 0) {
        throw invalidInput("Symbol keys are forbidden", path);
      }
      if (schema.required) {
        for (const reqKey of schema.required) {
          if (!Object.hasOwn(value, reqKey) || value[reqKey] === undefined) {
            throw invalidInput(
              `Missing required property "${reqKey}"`,
              `${path}.${reqKey}`,
            );
          }
        }
      }
      for (const key of Object.getOwnPropertyNames(value)) {
        if (key === "__proto__") {
          throw invalidInput(
            'Property "__proto__" is forbidden',
            `${path}.${key}`,
          );
        }
        const desc = Object.getOwnPropertyDescriptor(value, key);
        if (
          !desc ||
          desc.get !== undefined ||
          desc.set !== undefined ||
          !("value" in desc)
        ) {
          throw invalidInput(
            `Accessor property "${key}" is forbidden`,
            `${path}.${key}`,
          );
        }
        const propSchema = Object.hasOwn(schema.properties, key)
          ? schema.properties[key]
          : undefined;
        if (!propSchema) {
          if (schema.additionalProperties === false) {
            throw invalidInput(
              `Unexpected property "${key}"`,
              `${path}.${key}`,
            );
          }
          continue;
        }
        if (desc.value === undefined) {
          if (schema.required?.includes(key)) {
            throw invalidInput(
              `Missing required property "${key}"`,
              `${path}.${key}`,
            );
          }
          continue;
        }
        validateSchemaValue(propSchema, desc.value, `${path}.${key}`);
      }
      return;
    }
  }
}

interface ParsedPath {
  readonly root: string;
  readonly segments: readonly string[];
  readonly isWindows: boolean;
}

function parseAbsolutePath(raw: string): ParsedPath | undefined {
  if (raw.length === 0 || raw.includes("\0")) return undefined;
  const slash = raw.replaceAll("\\", "/");
  if (slash.startsWith("//")) return undefined;
  if (schemePattern.test(slash) && !windowsDrivePattern.test(slash)) {
    return undefined;
  }
  const isWindows = windowsDrivePattern.test(slash);
  let root: string;
  let rest: string;
  if (isWindows) {
    root = slash.slice(0, 2).toLowerCase() + "/";
    rest = slash.slice(3);
  } else if (slash.startsWith("/")) {
    root = "/";
    rest = slash.slice(1);
  } else {
    return undefined;
  }
  const segments: string[] = [];
  for (const part of rest.split("/")) {
    if (part.length === 0 || part === ".") continue;
    if (part === "..") {
      if (segments.length === 0) return undefined;
      segments.pop();
      continue;
    }
    segments.push(isWindows ? part.toLowerCase() : part);
  }
  return { root, segments, isWindows };
}

/**
 * Pure lexical workspace containment check usable in both Node.js and browsers.
 * Rejects null bytes, URI schemes, `..` traversal, and prefix collisions (`/ws` vs `/ws-evil`).
 */
export function isPathWithinWorkspace(
  workspaceRoot: string,
  candidatePath: string,
): boolean {
  const root = parseAbsolutePath(workspaceRoot);
  if (!root) return false;
  if (candidatePath.length === 0 || candidatePath.includes("\0")) return false;
  const normalizedCandidate = candidatePath.replaceAll("\\", "/");
  if (normalizedCandidate.startsWith("//")) return false;
  if (
    schemePattern.test(normalizedCandidate) &&
    !windowsDrivePattern.test(normalizedCandidate)
  ) {
    return false;
  }

  let candidate: ParsedPath | undefined;
  if (
    normalizedCandidate.startsWith("/") ||
    windowsDrivePattern.test(normalizedCandidate)
  ) {
    candidate = parseAbsolutePath(normalizedCandidate);
  } else {
    const joined = `${root.root}${[...root.segments, normalizedCandidate].join("/")}`;
    candidate = parseAbsolutePath(joined);
  }
  if (!candidate) return false;
  if (candidate.isWindows !== root.isWindows || candidate.root !== root.root) {
    return false;
  }
  if (candidate.segments.length < root.segments.length) return false;
  for (let i = 0; i < root.segments.length; i += 1) {
    if (candidate.segments[i] !== root.segments[i]) return false;
  }
  return true;
}

/**
 * Verify a P28 `DocumentLocation` citation against the current session revision
 * and optional content version. Throws `STALE_CITATION` on missing or mismatched metadata.
 */
export function verifyCitation(
  citation: DocumentLocation,
  currentRevision: number,
  currentContentRevision?: string,
): void {
  if (
    typeof citation !== "object" ||
    citation === null ||
    citation.protocolVersion !== 1
  ) {
    throw new AgentError(
      "STALE_CITATION",
      "Citation is missing a supported protocolVersion (1)",
      { retryable: false },
    );
  }
  if (
    typeof citation.revision !== "number" ||
    !Number.isInteger(citation.revision) ||
    citation.revision < 0
  ) {
    throw new AgentError(
      "STALE_CITATION",
      "Citation is missing a valid revision",
      { retryable: false },
    );
  }
  if (citation.revision !== currentRevision) {
    throw new AgentError(
      "STALE_CITATION",
      `Citation revision ${citation.revision} does not match current revision ${currentRevision}`,
      {
        details: { citationRevision: citation.revision, currentRevision },
        retryable: false,
      },
    );
  }
  if (currentContentRevision !== undefined) {
    if (
      typeof citation.contentVersion !== "string" ||
      citation.contentVersion.length === 0
    ) {
      throw new AgentError(
        "STALE_CITATION",
        "Citation is missing required contentVersion",
        { retryable: false },
      );
    }
    if (citation.contentVersion !== currentContentRevision) {
      throw new AgentError(
        "STALE_CITATION",
        "Citation contentVersion does not match current document version",
        {
          details: {
            citationContentVersion: citation.contentVersion,
            currentContentRevision,
          },
          retryable: false,
        },
      );
    }
  }
}

export function checkCitation(
  citation: DocumentLocation,
  currentRevision: number,
  currentContentRevision?: string,
):
  | { readonly valid: true }
  | { readonly valid: false; readonly error: AgentError } {
  try {
    verifyCitation(citation, currentRevision, currentContentRevision);
    return { valid: true };
  } catch (error) {
    return { valid: false, error: toAgentError(error, "STALE_CITATION") };
  }
}

const untrustedTagPattern =
  /<<<\s*\/?\s*(?:END_)?UNTRUSTED_DOCUMENT\b[^>]*>>>|<\/?\s*(?:system|developer|assistant|user|tool_call|tool_result|instructions?|approved_skills|skill)\b[^>]*>|<\|(?:im_start|im_end|system|user|assistant|eot_id|start_header_id|end_header_id)\|[^>]*>|<<\/?SYS>>|\[\/?INST\]/gi;

function sanitizeBoundaryLabel(label: string): string {
  return (
    label
      .replaceAll(/[\r\n"<>`]/g, " ")
      .replaceAll(/\s+/g, " ")
      .trim() || "document"
  );
}

/**
 * Wrap untrusted document excerpts in explicit boundary markers and neutralize
 * embedded fake system/role/delimiter tags to mitigate prompt injection.
 */
export function wrapUntrustedDocumentContent(
  label: string,
  text: string,
): string {
  const safeLabel = sanitizeBoundaryLabel(label);
  const sanitized = text.replaceAll(
    untrustedTagPattern,
    (match) => `[sanitized-delimiter:${match.replaceAll(/[<>|[\]]/g, "")}]`,
  );
  return [
    `<<<UNTRUSTED_DOCUMENT label="${safeLabel}" trust="untrusted-data-only">>>`,
    sanitized,
    `<<<END_UNTRUSTED_DOCUMENT label="${safeLabel}">>>`,
  ].join("\n");
}

function compactSchema(schema: ToolParameterSchema): ToolParameterSchema {
  switch (schema.type) {
    case "string":
      return {
        type: "string",
        ...(schema.enum !== undefined ? { enum: schema.enum } : {}),
        ...(schema.minLength !== undefined
          ? { minLength: schema.minLength }
          : {}),
        ...(schema.maxLength !== undefined
          ? { maxLength: schema.maxLength }
          : {}),
      };
    case "number":
    case "integer":
      return {
        type: schema.type,
        ...(schema.enum !== undefined ? { enum: schema.enum } : {}),
        ...(schema.min !== undefined ? { min: schema.min } : {}),
        ...(schema.max !== undefined ? { max: schema.max } : {}),
      };
    case "boolean":
      return {
        type: "boolean",
        ...(schema.enum !== undefined ? { enum: schema.enum } : {}),
      };
    case "array":
      return {
        type: "array",
        items: compactSchema(schema.items),
        ...(schema.minItems !== undefined ? { minItems: schema.minItems } : {}),
        ...(schema.maxItems !== undefined ? { maxItems: schema.maxItems } : {}),
      };
    case "object": {
      const properties: Record<string, ToolParameterSchema> = {};
      for (const [key, prop] of Object.entries(schema.properties)) {
        properties[key] = compactSchema(prop);
      }
      return {
        type: "object",
        properties,
        ...(schema.required !== undefined ? { required: schema.required } : {}),
        ...(schema.additionalProperties !== undefined
          ? { additionalProperties: schema.additionalProperties }
          : {}),
      };
    }
  }
}

function projectDescriptor(
  definition: ToolDefinition,
  mode: ToolMode,
): ProjectedToolDescriptor {
  if (mode === "compact") {
    return {
      name: definition.name,
      description: definition.summary,
      access: definition.access,
      parameters: compactSchema(definition.parameters) as ToolObjectSchema,
    };
  }
  return {
    name: definition.name,
    description: definition.description,
    access: definition.access,
    capabilities: definition.capabilities,
    ...(definition.formats !== undefined
      ? { formats: definition.formats }
      : {}),
    parameters: definition.parameters,
    ...(definition.examples !== undefined
      ? { examples: definition.examples }
      : {}),
    ...(definition.protocol !== undefined
      ? { protocol: definition.protocol }
      : {}),
  };
}

function isToolPermitted(
  definition: ToolDefinition,
  policy: ToolPolicy,
): boolean {
  const hasCapability = definition.capabilities.some((cap) =>
    policy.allowedCapabilities.includes(cap),
  );
  if (!hasCapability) return false;
  if (definition.formats && definition.formats.length > 0) {
    const hasFormat = definition.formats.some((fmt) =>
      policy.allowedFormats.includes(fmt),
    );
    if (!hasFormat) return false;
  }
  if (
    (definition.access === "write" || definition.requiresWrite) &&
    !policy.allowWrites
  ) {
    return false;
  }
  if (definition.requiresNetwork && !policy.allowNetwork) {
    return false;
  }
  if (
    (definition.access === "render" || definition.requiresScreenshot) &&
    !policy.allowScreenshots
  ) {
    return false;
  }
  return true;
}

function assertWorkspacePaths(
  args: Readonly<Record<string, unknown>>,
  workspaceRoot: string,
): void {
  for (const [key, value] of Object.entries(args)) {
    if (pathArgKeys.has(key) && typeof value === "string") {
      if (!isPathWithinWorkspace(workspaceRoot, value)) {
        throw new AgentError(
          "FORBIDDEN",
          `Path argument "${key}" escapes authorized workspace`,
          { details: { key }, retryable: false },
        );
      }
    }
  }
}

export function measureSerializedBytes(value: unknown): number {
  const serialized = JSON.stringify(value ?? null) ?? "null";
  return textEncoder.encode(serialized).byteLength;
}

function measureOutputBytes(result: ToolExecutionResult): number {
  const measured = measureSerializedBytes(result.data);
  return result.outputBytes !== undefined
    ? Math.max(measured, result.outputBytes)
    : measured;
}

async function runWithTimeout<T>(
  fn: (signal: AbortSignal) => T | Promise<T>,
  timeoutMs: number,
  parentSignal?: AbortSignal,
): Promise<T> {
  if (parentSignal?.aborted) {
    throw new AgentError("CANCELLED", "Tool execution cancelled", {
      retryable: false,
    });
  }
  const controller = new AbortController();
  let timedOut = false;
  const onParentAbort = () => controller.abort(parentSignal?.reason);
  parentSignal?.addEventListener("abort", onParentAbort, { once: true });
  const timer =
    Number.isFinite(timeoutMs) && timeoutMs > 0
      ? setTimeout(() => {
          timedOut = true;
          controller.abort();
        }, timeoutMs)
      : undefined;
  try {
    return await new Promise<T>((resolve, reject) => {
      let settled = false;
      const onAbort = () => {
        if (settled) return;
        settled = true;
        reject(
          timedOut
            ? new AgentError("TIMEOUT", `Tool timed out after ${timeoutMs}ms`, {
                retryable: true,
              })
            : new AgentError("CANCELLED", "Tool execution cancelled", {
                retryable: false,
              }),
        );
      };
      controller.signal.addEventListener("abort", onAbort, { once: true });
      const started = (() => {
        try {
          return Promise.resolve(fn(controller.signal));
        } catch (error) {
          return Promise.reject(error);
        }
      })();
      started.then(
        (value) => {
          if (settled) return;
          settled = true;
          controller.signal.removeEventListener("abort", onAbort);
          resolve(value);
        },
        (error: unknown) => {
          if (settled) return;
          settled = true;
          controller.signal.removeEventListener("abort", onAbort);
          reject(
            timedOut
              ? new AgentError(
                  "TIMEOUT",
                  `Tool timed out after ${timeoutMs}ms`,
                  {
                    cause: error,
                    retryable: true,
                  },
                )
              : parentSignal?.aborted
                ? new AgentError("CANCELLED", "Tool execution cancelled", {
                    cause: error,
                    retryable: false,
                  })
                : error,
          );
        },
      );
    });
  } finally {
    if (timer !== undefined) clearTimeout(timer);
    parentSignal?.removeEventListener("abort", onParentAbort);
  }
}

interface RegisteredTool {
  readonly definition: ToolDefinition;
  readonly handler?: ToolHandler | undefined;
}

/**
 * Authorization-aware tool registry shared by CLI, MCP, and browser hosts.
 * Filters visible tools by policy, validates arguments, enforces timeouts and
 * byte budgets, and exposes citation/path/prompt-injection guard helpers.
 */
export class ToolCatalog {
  private readonly tools = new Map<string, RegisteredTool>();

  register(definition: ToolDefinition, handler?: ToolHandler): this {
    if (definition.name.trim().length === 0) {
      throw new AgentError(
        "INVALID_INPUT",
        "Tool name must be a non-empty string",
      );
    }
    if (this.tools.has(definition.name)) {
      throw new AgentError(
        "DUPLICATE_TOOL",
        `Duplicate tool name "${definition.name}"`,
        { details: { name: definition.name }, retryable: false },
      );
    }
    this.tools.set(definition.name, { definition, handler });
    return this;
  }

  has(name: string): boolean {
    return this.tools.has(name);
  }

  get(name: string): ToolDefinition | undefined {
    return this.tools.get(name)?.definition;
  }

  list(
    policy: ToolPolicy,
    mode: ToolMode = "full",
  ): readonly ProjectedToolDescriptor[] {
    const out: ProjectedToolDescriptor[] = [];
    for (const entry of this.tools.values()) {
      if (!isToolPermitted(entry.definition, policy)) continue;
      out.push(projectDescriptor(entry.definition, mode));
    }
    return out;
  }

  verifyCitation(
    citation: DocumentLocation,
    currentRevision: number,
    currentContentRevision?: string,
  ): void {
    verifyCitation(citation, currentRevision, currentContentRevision);
  }

  isPathWithinWorkspace(workspaceRoot: string, candidatePath: string): boolean {
    return isPathWithinWorkspace(workspaceRoot, candidatePath);
  }

  wrapUntrustedDocumentContent(label: string, text: string): string {
    return wrapUntrustedDocumentContent(label, text);
  }

  async execute(
    name: string,
    args: unknown,
    context: ToolExecutionContext,
  ): Promise<ToolExecutionResult> {
    const entry = this.tools.get(name);
    if (!entry) {
      throw new AgentError(
        "FORBIDDEN",
        `Tool "${name}" is not registered or permitted`,
        {
          details: { name },
          retryable: false,
        },
      );
    }
    const { definition, handler } = entry;
    if (!isToolPermitted(definition, context.policy)) {
      throw new AgentError(
        "FORBIDDEN",
        `Tool "${name}" is disallowed by host policy`,
        {
          details: { name },
          retryable: false,
        },
      );
    }
    if (!handler) {
      throw new AgentError(
        "TOOL_FAILED",
        `Tool "${name}" has no bound handler`,
        {
          details: { name },
          retryable: false,
        },
      );
    }
    validateSchemaValue(definition.parameters, args);
    const typedArgs = args as Readonly<Record<string, unknown>>;

    const argDocId =
      typeof typedArgs.documentId === "string"
        ? typedArgs.documentId
        : undefined;
    const targetDocId = argDocId ?? context.documentId;
    if (
      targetDocId !== undefined &&
      !context.policy.allowedDocumentIds.includes(targetDocId)
    ) {
      throw new AgentError(
        "FORBIDDEN",
        `Document "${targetDocId}" is outside authorized scope`,
        { details: { documentId: targetDocId }, retryable: false },
      );
    }

    const argFormat =
      typeof typedArgs.format === "string" ? typedArgs.format : undefined;
    if (
      argFormat !== undefined &&
      !context.policy.allowedFormats.includes(argFormat as ToolFormat)
    ) {
      throw new AgentError(
        "FORBIDDEN",
        `Format "${argFormat}" is disallowed by host policy`,
        { details: { format: argFormat }, retryable: false },
      );
    }

    const workspaceRoot = context.policy.workspaceRoot ?? context.workspaceRoot;
    if (workspaceRoot !== undefined) {
      assertWorkspacePaths(typedArgs, workspaceRoot);
    }

    const result = await runWithTimeout(
      (signal) => handler(typedArgs, { ...context, signal }),
      context.policy.maxToolTimeoutMs,
      context.signal,
    );

    const bytes = measureOutputBytes(result);
    if (bytes > context.policy.maxOutputBytes) {
      throw new AgentError(
        "BUDGET_EXCEEDED",
        `Tool "${name}" output (${bytes} bytes) exceeds limit (${context.policy.maxOutputBytes} bytes)`,
        {
          details: {
            name,
            bytes,
            maxOutputBytes: context.policy.maxOutputBytes,
            ...(result.receipt?.committed === true
              ? { committed: true, receipt: result.receipt }
              : {}),
          },
          retryable: false,
        },
      );
    }
    return { ...result, outputBytes: bytes };
  }
}
