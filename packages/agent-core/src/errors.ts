export type AgentErrorCode =
  | "FORBIDDEN"
  | "INVALID_INPUT"
  | "DUPLICATE_TOOL"
  | "DUPLICATE_SKILL"
  | "STALE_REVISION"
  | "STALE_CITATION"
  | "BUDGET_EXCEEDED"
  | "TIMEOUT"
  | "CANCELLED"
  | "OFFLINE"
  | "TOOL_FAILED"
  | "MISSING_PAGE"
  | "REDACTED_SCREENSHOT_BLOCKED"
  | "NO_RECEIPT"
  | "PROVIDER_ERROR";

export interface AgentErrorOptions {
  readonly details?: Readonly<Record<string, unknown>> | undefined;
  readonly cause?: unknown;
  readonly retryable?: boolean | undefined;
}

export interface AgentErrorJson {
  readonly code: AgentErrorCode;
  readonly message: string;
  readonly retryable: boolean;
  readonly details?: Readonly<Record<string, unknown>>;
}

const defaultRetryableCodes: ReadonlySet<AgentErrorCode> = new Set([
  "OFFLINE",
  "TIMEOUT",
]);

/** Structured error with deterministic machine-readable code for agent flows. */
export class AgentError extends Error {
  readonly code: AgentErrorCode;
  readonly retryable: boolean;
  readonly details?: Readonly<Record<string, unknown>> | undefined;

  constructor(
    code: AgentErrorCode,
    message: string,
    options?: AgentErrorOptions,
  ) {
    super(
      message,
      options?.cause !== undefined ? { cause: options.cause } : undefined,
    );
    this.name = "AgentError";
    this.code = code;
    this.retryable = options?.retryable ?? defaultRetryableCodes.has(code);
    this.details = options?.details;
  }

  toJSON(): AgentErrorJson {
    return {
      code: this.code,
      message: this.message,
      retryable: this.retryable,
      ...(this.details !== undefined ? { details: this.details } : {}),
    };
  }
}

export function isAgentError(value: unknown): value is AgentError {
  return value instanceof AgentError;
}

export function toAgentError(
  value: unknown,
  fallbackCode: AgentErrorCode = "TOOL_FAILED",
): AgentError {
  if (value instanceof AgentError) return value;
  if (value instanceof Error) {
    if (value.name === "AbortError") {
      return new AgentError(
        "CANCELLED",
        value.message || "Operation cancelled",
        {
          cause: value,
          retryable: false,
        },
      );
    }
    return new AgentError(fallbackCode, value.message || fallbackCode, {
      cause: value,
    });
  }
  return new AgentError(fallbackCode, String(value));
}
