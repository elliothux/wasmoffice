import type { ProjectedToolDescriptor } from "./catalog.js";
import { AgentError, type AgentErrorCode } from "./errors.js";

export type ProviderId = "deepseek" | "openai" | "custom";

export interface ProviderPreset {
  readonly id: ProviderId;
  readonly label: string;
  readonly baseUrl: string;
  readonly defaultModel: string;
  readonly models: readonly string[];
  readonly supportsVision: boolean;
}

export const PROVIDER_PRESETS: Readonly<Record<ProviderId, ProviderPreset>> = {
  deepseek: {
    id: "deepseek",
    label: "DeepSeek",
    baseUrl: "https://api.deepseek.com/v1",
    defaultModel: "deepseek-flash",
    models: ["deepseek-flash", "deepseek-v4-pro"],
    supportsVision: true,
  },
  openai: {
    id: "openai",
    label: "OpenAI",
    baseUrl: "https://api.openai.com/v1",
    defaultModel: "gpt-4.1-mini",
    models: ["gpt-4.1-mini", "gpt-4.1"],
    supportsVision: true,
  },
  custom: {
    id: "custom",
    label: "Custom (OpenAI-compatible)",
    baseUrl: "",
    defaultModel: "",
    models: [],
    supportsVision: false,
  },
};

export interface AgentTextPart {
  readonly type: "text";
  readonly text: string;
}

export interface AgentImagePart {
  readonly type: "image_url";
  readonly dataUrl: string;
  readonly detail?: "low" | "high" | "auto" | undefined;
}

export type AgentContentPart = AgentTextPart | AgentImagePart;

export interface AgentToolCall {
  readonly id: string;
  readonly name: string;
  readonly argumentsJson: string;
}

export type AgentMessage =
  | { readonly role: "system"; readonly content: string }
  | {
      readonly role: "user";
      readonly content: string | readonly AgentContentPart[];
    }
  | {
      readonly role: "assistant";
      readonly content: string;
      readonly toolCalls?: readonly AgentToolCall[] | undefined;
    }
  | {
      readonly role: "tool";
      readonly toolCallId: string;
      readonly name: string;
      readonly content: string;
    };

export interface AgentUsage {
  readonly promptTokens: number;
  readonly completionTokens: number;
  readonly totalTokens: number;
}

/**
 * Streaming events emitted by model transports.
 * Note: `tool_call` reports a model-proposed invocation only; it does not
 * indicate that the host has executed or committed the tool.
 */
export type AgentStreamEvent =
  | { readonly type: "text_delta"; readonly delta: string }
  | { readonly type: "tool_call"; readonly toolCall: AgentToolCall }
  | { readonly type: "usage"; readonly usage: AgentUsage }
  | { readonly type: "done"; readonly finishReason: string }
  | { readonly type: "error"; readonly error: AgentError };

export interface AgentRequest {
  readonly model: string;
  readonly messages: readonly AgentMessage[];
  readonly tools?: readonly ProjectedToolDescriptor[] | undefined;
  readonly stream?: boolean | undefined;
  readonly temperature?: number | undefined;
  readonly maxTokens?: number | undefined;
  readonly supportsVision?: boolean | undefined;
  readonly metadata?: Readonly<Record<string, string>> | undefined;
}

export interface AgentResponse {
  readonly text: string;
  readonly toolCalls: readonly AgentToolCall[];
  readonly finishReason: string;
  readonly usage?: AgentUsage | undefined;
  readonly model: string;
}

export interface AgentSendOptions {
  readonly signal?: AbortSignal | undefined;
  readonly onEvent?: ((event: AgentStreamEvent) => void) | undefined;
}

export interface AgentTransport {
  send(
    request: AgentRequest,
    options?: AgentSendOptions,
  ): Promise<AgentResponse>;
}

export interface OpenAiCompatibleTransportConfig {
  readonly baseUrl: string;
  readonly apiKey?: string | undefined;
  readonly model?: string | undefined;
  readonly supportsVision?: boolean | undefined;
  readonly timeoutMs?: number | undefined;
  readonly headers?: Readonly<Record<string, string>> | undefined;
  readonly fetchImpl?: typeof fetch | undefined;
}

/** Redact Bearer tokens and exact API key substrings from error text. */
export function redactSecrets(text: string, apiKey?: string): string {
  let out = text.replaceAll(
    /Bearer\s+[A-Za-z0-9._~+/=-]+/gi,
    "Bearer [redacted]",
  );
  if (apiKey !== undefined && apiKey.length >= 4) {
    out = out.replaceAll(apiKey, "[redacted]");
  }
  return out;
}

function normalizeEndpoint(baseUrl: string): string {
  const trimmed = baseUrl.trim().replaceAll(/\/+$/g, "");
  if (trimmed.length === 0) {
    throw new AgentError(
      "INVALID_INPUT",
      "Provider baseUrl must be non-empty",
      {
        retryable: false,
      },
    );
  }
  let parsed: URL;
  try {
    parsed = new URL(trimmed);
  } catch {
    throw new AgentError(
      "INVALID_INPUT",
      "Provider baseUrl is not a valid URL",
      {
        retryable: false,
      },
    );
  }
  if (parsed.protocol !== "https:" && parsed.protocol !== "http:") {
    throw new AgentError(
      "INVALID_INPUT",
      "Provider baseUrl must use http: or https:",
      {
        retryable: false,
      },
    );
  }
  return trimmed.endsWith("/chat/completions")
    ? trimmed
    : `${trimmed}/chat/completions`;
}

function encodeMessages(
  messages: readonly AgentMessage[],
  allowVision: boolean,
): unknown[] {
  return messages.map((msg) => {
    if (msg.role === "user" && Array.isArray(msg.content)) {
      const parts = msg.content.map((part) => {
        if (part.type === "text") {
          return { type: "text", text: part.text };
        }
        if (!allowVision) {
          throw new AgentError(
            "INVALID_INPUT",
            "Image content part provided to a non-vision model transport",
            { retryable: false },
          );
        }
        if (!part.dataUrl.startsWith("data:image/")) {
          throw new AgentError(
            "FORBIDDEN",
            "Only inline data:image/ URLs are permitted for multimodal inputs",
            { retryable: false },
          );
        }
        return {
          type: "image_url",
          image_url: {
            url: part.dataUrl,
            ...(part.detail !== undefined ? { detail: part.detail } : {}),
          },
        };
      });
      return { role: "user", content: parts };
    }
    if (msg.role === "assistant") {
      return {
        role: "assistant",
        content: msg.content,
        ...(msg.toolCalls && msg.toolCalls.length > 0
          ? {
              tool_calls: msg.toolCalls.map((call) => ({
                id: call.id,
                type: "function",
                function: { name: call.name, arguments: call.argumentsJson },
              })),
            }
          : {}),
      };
    }
    if (msg.role === "tool") {
      return {
        role: "tool",
        tool_call_id: msg.toolCallId,
        name: msg.name,
        content: msg.content,
      };
    }
    return { role: msg.role, content: msg.content };
  });
}

function parseUsage(raw: unknown): AgentUsage | undefined {
  if (typeof raw !== "object" || raw === null) return undefined;
  const obj = raw as Record<string, unknown>;
  const promptTokens =
    typeof obj.prompt_tokens === "number" ? obj.prompt_tokens : 0;
  const completionTokens =
    typeof obj.completion_tokens === "number" ? obj.completion_tokens : 0;
  const totalTokens =
    typeof obj.total_tokens === "number"
      ? obj.total_tokens
      : promptTokens + completionTokens;
  return { promptTokens, completionTokens, totalTokens };
}

interface ToolCallAccumulator {
  id: string;
  name: string;
  argumentsJson: string;
}

function applyToolCallDeltas(
  map: Map<number, ToolCallAccumulator>,
  rawToolCalls: unknown,
): void {
  if (!Array.isArray(rawToolCalls)) return;
  for (const item of rawToolCalls) {
    if (typeof item !== "object" || item === null) continue;
    const obj = item as Record<string, unknown>;
    const index = typeof obj.index === "number" ? obj.index : 0;
    const entry = map.get(index) ?? { id: "", name: "", argumentsJson: "" };
    if (typeof obj.id === "string" && obj.id.length > 0) {
      entry.id = obj.id;
    }
    const fn =
      typeof obj.function === "object" && obj.function !== null
        ? (obj.function as Record<string, unknown>)
        : undefined;
    if (fn) {
      if (typeof fn.name === "string") entry.name += fn.name;
      if (typeof fn.arguments === "string") entry.argumentsJson += fn.arguments;
    }
    map.set(index, entry);
  }
}

function finalizeToolCalls(
  map: Map<number, ToolCallAccumulator>,
): AgentToolCall[] {
  return [...map.entries()]
    .sort(([a], [b]) => a - b)
    .map(([idx, entry]) => ({
      id: entry.id.length > 0 ? entry.id : `call_${idx}`,
      name: entry.name,
      argumentsJson:
        entry.argumentsJson.length > 0 ? entry.argumentsJson : "{}",
    }));
}

function buildLinkedSignal(
  parent?: AbortSignal,
  timeoutMs?: number,
): {
  readonly signal: AbortSignal;
  readonly didTimeout: () => boolean;
  readonly cleanup: () => void;
} {
  const controller = new AbortController();
  let timedOut = false;
  const onAbort = () => controller.abort(parent?.reason);
  if (parent?.aborted) {
    controller.abort(parent.reason);
  } else {
    parent?.addEventListener("abort", onAbort, { once: true });
  }
  const timer =
    timeoutMs !== undefined && Number.isFinite(timeoutMs) && timeoutMs > 0
      ? setTimeout(() => {
          timedOut = true;
          controller.abort();
        }, timeoutMs)
      : undefined;
  return {
    signal: controller.signal,
    didTimeout: () => timedOut,
    cleanup: () => {
      if (timer !== undefined) clearTimeout(timer);
      parent?.removeEventListener("abort", onAbort);
    },
  };
}

/**
 * Create a browser- and Node-compatible HTTP OpenAI Chat Completions transport
 * supporting SSE streaming, JSON fallback, tool-call delta assembly, cancellation,
 * timeouts, and strict secret redaction on all errors.
 */
export function createOpenAiCompatibleTransport(
  config: OpenAiCompatibleTransportConfig,
): AgentTransport {
  const endpoint = normalizeEndpoint(config.baseUrl);
  const fetchFn = config.fetchImpl ?? globalThis.fetch;
  const apiKey = config.apiKey;
  const defaultVision = config.supportsVision ?? false;

  return {
    async send(
      request: AgentRequest,
      options?: AgentSendOptions,
    ): Promise<AgentResponse> {
      const model = request.model || config.model || "";
      if (model.trim().length === 0) {
        throw new AgentError("INVALID_INPUT", "Model identifier is required", {
          retryable: false,
        });
      }
      if (options?.signal?.aborted) {
        throw new AgentError("CANCELLED", "Request cancelled", {
          retryable: false,
        });
      }
      const stream = request.stream ?? true;
      const allowVision = request.supportsVision ?? defaultVision;
      const payload: Record<string, unknown> = {
        model,
        messages: encodeMessages(request.messages, allowVision),
        stream,
        ...(request.tools && request.tools.length > 0
          ? {
              tools: request.tools.map((tool) => ({
                type: "function",
                function: {
                  name: tool.name,
                  description: tool.description,
                  parameters: tool.parameters,
                },
              })),
            }
          : {}),
        ...(request.temperature !== undefined
          ? { temperature: request.temperature }
          : {}),
        ...(request.maxTokens !== undefined
          ? { max_tokens: request.maxTokens }
          : {}),
      };

      const headers: Record<string, string> = {
        "Content-Type": "application/json",
        ...config.headers,
        ...(apiKey !== undefined && apiKey.length > 0
          ? { Authorization: `Bearer ${apiKey}` }
          : {}),
      };

      const linked = buildLinkedSignal(options?.signal, config.timeoutMs);
      let reader: ReadableStreamDefaultReader<Uint8Array> | undefined;
      try {
        let response: Response;
        try {
          response = await fetchFn(endpoint, {
            method: "POST",
            headers,
            body: JSON.stringify(payload),
            signal: linked.signal,
          });
        } catch (error) {
          if (linked.didTimeout()) {
            const err = new AgentError(
              "TIMEOUT",
              "Provider request timed out",
              {
                retryable: true,
              },
            );
            options?.onEvent?.({ type: "error", error: err });
            throw err;
          }
          if (options?.signal?.aborted) {
            const err = new AgentError(
              "CANCELLED",
              "Provider request cancelled",
              {
                retryable: false,
              },
            );
            options?.onEvent?.({ type: "error", error: err });
            throw err;
          }
          const rawMsg = error instanceof Error ? error.message : String(error);
          const err = new AgentError(
            "OFFLINE",
            `Network request failed: ${redactSecrets(rawMsg, apiKey)}`,
            { retryable: true },
          );
          options?.onEvent?.({ type: "error", error: err });
          throw err;
        }

        if (!response.ok) {
          const bodyText = await response.text().catch(() => "");
          const safeBody = redactSecrets(bodyText.slice(0, 512), apiKey);
          const retryable = response.status === 429 || response.status >= 500;
          const err = new AgentError(
            "PROVIDER_ERROR",
            `Provider returned HTTP ${response.status}${safeBody ? `: ${safeBody}` : ""}`,
            { details: { status: response.status }, retryable },
          );
          options?.onEvent?.({ type: "error", error: err });
          throw err;
        }

        if (!stream || !response.body) {
          const json = (await response.json()) as Record<string, unknown>;
          const choices = Array.isArray(json.choices) ? json.choices : [];
          const first =
            typeof choices[0] === "object" && choices[0] !== null
              ? (choices[0] as Record<string, unknown>)
              : {};
          const msg =
            typeof first.message === "object" && first.message !== null
              ? (first.message as Record<string, unknown>)
              : {};
          const text = typeof msg.content === "string" ? msg.content : "";
          const finishReason =
            typeof first.finish_reason === "string"
              ? first.finish_reason
              : "stop";
          const rawCalls = Array.isArray(msg.tool_calls) ? msg.tool_calls : [];
          const toolCalls: AgentToolCall[] = rawCalls.map((raw, idx) => {
            const obj =
              typeof raw === "object" && raw !== null
                ? (raw as Record<string, unknown>)
                : {};
            const fn =
              typeof obj.function === "object" && obj.function !== null
                ? (obj.function as Record<string, unknown>)
                : {};
            return {
              id:
                typeof obj.id === "string" && obj.id.length > 0
                  ? obj.id
                  : `call_${idx}`,
              name: typeof fn.name === "string" ? fn.name : "",
              argumentsJson:
                typeof fn.arguments === "string" && fn.arguments.length > 0
                  ? fn.arguments
                  : "{}",
            };
          });
          const usage = parseUsage(json.usage);
          if (text.length > 0)
            options?.onEvent?.({ type: "text_delta", delta: text });
          for (const call of toolCalls) {
            options?.onEvent?.({ type: "tool_call", toolCall: call });
          }
          if (usage) options?.onEvent?.({ type: "usage", usage });
          options?.onEvent?.({ type: "done", finishReason });
          return {
            text,
            toolCalls,
            finishReason,
            ...(usage !== undefined ? { usage } : {}),
            model: typeof json.model === "string" ? json.model : model,
          };
        }

        reader = response.body.getReader();
        const decoder = new TextDecoder();
        let buffer = "";
        let text = "";
        let finishReason = "stop";
        let resolvedModel = model;
        let usage: AgentUsage | undefined;
        const toolCallMap = new Map<number, ToolCallAccumulator>();

        const handleSseLine = (line: string): boolean => {
          const trimmed = line.trim();
          if (!trimmed.startsWith("data:")) return false;
          const payloadStr = trimmed.slice(5).trim();
          if (payloadStr === "[DONE]") return true;
          if (payloadStr.length === 0) return false;
          let parsed: Record<string, unknown>;
          try {
            parsed = JSON.parse(payloadStr) as Record<string, unknown>;
          } catch {
            return false;
          }
          if (typeof parsed.model === "string" && parsed.model.length > 0) {
            resolvedModel = parsed.model;
          }
          const chunkUsage = parseUsage(parsed.usage);
          if (chunkUsage) {
            usage = chunkUsage;
            options?.onEvent?.({ type: "usage", usage: chunkUsage });
          }
          const choices = Array.isArray(parsed.choices) ? parsed.choices : [];
          const first =
            typeof choices[0] === "object" && choices[0] !== null
              ? (choices[0] as Record<string, unknown>)
              : undefined;
          if (!first) return false;
          if (
            typeof first.finish_reason === "string" &&
            first.finish_reason.length > 0
          ) {
            finishReason = first.finish_reason;
          }
          const delta =
            typeof first.delta === "object" && first.delta !== null
              ? (first.delta as Record<string, unknown>)
              : undefined;
          if (!delta) return false;
          if (typeof delta.content === "string" && delta.content.length > 0) {
            text += delta.content;
            options?.onEvent?.({ type: "text_delta", delta: delta.content });
          }
          if (delta.tool_calls !== undefined) {
            applyToolCallDeltas(toolCallMap, delta.tool_calls);
          }
          return false;
        };

        let sawDone = false;
        while (!sawDone) {
          if (linked.signal.aborted) {
            throw linked.didTimeout()
              ? new AgentError("TIMEOUT", "Provider stream timed out", {
                  retryable: true,
                })
              : new AgentError("CANCELLED", "Provider stream cancelled", {
                  retryable: false,
                });
          }
          const { done, value } = await reader.read();
          if (done) {
            buffer += decoder.decode();
            break;
          }
          buffer += decoder.decode(value, { stream: true });
          const lines = buffer.split(/\r?\n/);
          buffer = lines.pop() ?? "";
          for (const line of lines) {
            if (handleSseLine(line)) {
              sawDone = true;
              break;
            }
          }
        }
        if (!sawDone && buffer.trim().length > 0) {
          handleSseLine(buffer);
        }
        const toolCalls = finalizeToolCalls(toolCallMap);
        for (const call of toolCalls) {
          options?.onEvent?.({ type: "tool_call", toolCall: call });
        }
        options?.onEvent?.({ type: "done", finishReason });
        return {
          text,
          toolCalls,
          finishReason,
          ...(usage !== undefined ? { usage } : {}),
          model: resolvedModel,
        };
      } catch (error) {
        if (error instanceof AgentError) throw error;
        if (linked.didTimeout()) {
          throw new AgentError("TIMEOUT", "Provider request timed out", {
            retryable: true,
          });
        }
        if (options?.signal?.aborted) {
          throw new AgentError("CANCELLED", "Provider request cancelled", {
            retryable: false,
          });
        }
        const rawMsg = error instanceof Error ? error.message : String(error);
        throw new AgentError(
          "OFFLINE",
          `Stream failed: ${redactSecrets(rawMsg, apiKey)}`,
          { retryable: true },
        );
      } finally {
        linked.cleanup();
        if (reader) {
          try {
            reader.releaseLock();
          } catch {
            // Ignore lock release failure after stream termination.
          }
        }
      }
    },
  };
}

export interface RecordedTransportEntry {
  readonly request: AgentRequest;
  readonly response?: AgentResponse | undefined;
  readonly error?: AgentError | undefined;
  readonly startedAt: string;
  readonly finishedAt: string;
}

export interface RecordingTransport extends AgentTransport {
  getRecording(): readonly RecordedTransportEntry[];
  clear(): void;
}

/** Wrap an optional transport to record all requests, responses, and errors. */
export function createRecordingTransport(
  inner?: AgentTransport,
): RecordingTransport {
  const entries: RecordedTransportEntry[] = [];
  return {
    async send(
      request: AgentRequest,
      options?: AgentSendOptions,
    ): Promise<AgentResponse> {
      const startedAt = new Date().toISOString();
      if (!inner) {
        const error = new AgentError(
          "OFFLINE",
          "No underlying model transport configured",
          { retryable: false },
        );
        entries.push({
          request,
          error,
          startedAt,
          finishedAt: new Date().toISOString(),
        });
        options?.onEvent?.({ type: "error", error });
        throw error;
      }
      try {
        const response = await inner.send(request, options);
        entries.push({
          request,
          response,
          startedAt,
          finishedAt: new Date().toISOString(),
        });
        return response;
      } catch (error) {
        const wrapped =
          error instanceof AgentError
            ? error
            : new AgentError("PROVIDER_ERROR", String(error));
        entries.push({
          request,
          error: wrapped,
          startedAt,
          finishedAt: new Date().toISOString(),
        });
        throw error;
      }
    },
    getRecording: () => entries.slice(),
    clear: () => {
      entries.length = 0;
    },
  };
}

export type ReplayStep =
  | {
      readonly kind: "response";
      readonly textDeltas?: readonly string[] | undefined;
      readonly toolCalls?: readonly AgentToolCall[] | undefined;
      readonly finishReason?: string | undefined;
      readonly usage?: AgentUsage | undefined;
      readonly model?: string | undefined;
    }
  | {
      readonly kind: "error";
      readonly code: AgentErrorCode;
      readonly message: string;
      readonly retryable?: boolean | undefined;
      readonly emitPartialText?: string | undefined;
    };

export interface ReplayTransport extends AgentTransport {
  readonly callCount: number;
  readonly requests: readonly AgentRequest[];
  readonly networkCalls: 0;
  assertNoNetworkCalls(): void;
  reset(): void;
}

/** Deterministic offline replay transport that never performs network calls. */
export function createReplayTransport(
  script: readonly ReplayStep[],
): ReplayTransport {
  let cursor = 0;
  const requests: AgentRequest[] = [];
  return {
    get callCount() {
      return requests.length;
    },
    get requests() {
      return requests.slice();
    },
    networkCalls: 0 as const,
    assertNoNetworkCalls() {
      // Replay transport never touches fetch or any external/paid inner transport.
    },
    reset() {
      cursor = 0;
      requests.length = 0;
    },
    async send(
      request: AgentRequest,
      options?: AgentSendOptions,
    ): Promise<AgentResponse> {
      if (options?.signal?.aborted) {
        throw new AgentError("CANCELLED", "Replay cancelled", {
          retryable: false,
        });
      }
      const step = script[cursor];
      requests.push(request);
      cursor += 1;
      if (!step) {
        throw new AgentError(
          "INVALID_INPUT",
          `Replay script exhausted at call index ${cursor - 1}`,
          { retryable: false },
        );
      }
      if (step.kind === "error") {
        if (step.emitPartialText) {
          options?.onEvent?.({
            type: "text_delta",
            delta: step.emitPartialText,
          });
        }
        const error = new AgentError(step.code, step.message, {
          retryable: step.retryable,
        });
        options?.onEvent?.({ type: "error", error });
        throw error;
      }
      let text = "";
      for (const delta of step.textDeltas ?? []) {
        if (options?.signal?.aborted) {
          throw new AgentError("CANCELLED", "Replay cancelled", {
            retryable: false,
          });
        }
        text += delta;
        options?.onEvent?.({ type: "text_delta", delta });
      }
      const toolCalls = step.toolCalls ?? [];
      for (const call of toolCalls) {
        options?.onEvent?.({ type: "tool_call", toolCall: call });
      }
      if (step.usage) {
        options?.onEvent?.({ type: "usage", usage: step.usage });
      }
      const finishReason =
        step.finishReason ?? (toolCalls.length > 0 ? "tool_calls" : "stop");
      options?.onEvent?.({ type: "done", finishReason });
      return {
        text,
        toolCalls: [...toolCalls],
        finishReason,
        ...(step.usage !== undefined ? { usage: step.usage } : {}),
        model: step.model ?? request.model,
      };
    },
  };
}
