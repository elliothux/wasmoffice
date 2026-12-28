export type DshErrorCategory =
  | "not_found"
  | "forbidden"
  | "unsupported"
  | "deck_pending"
  | "payload_too_large"
  | "network"
  | "corrupt"
  | "generic";

export interface DshParsedError {
  readonly category: DshErrorCategory;
  readonly code?: string | undefined;
  readonly status?: number | undefined;
  readonly titleKey: string;
  readonly hintKey: string;
  readonly fileName?: string | undefined;
  readonly detail: string;
  readonly technicalDetails: string;
}

interface ParsedJsonEnvelope {
  readonly code?: string | undefined;
  readonly message?: string | undefined;
}

interface PathMatch {
  readonly rawPath: string;
  readonly fileName: string;
}

const CATEGORY_COPY_KEYS: Readonly<
  Record<
    DshErrorCategory,
    { readonly titleKey: string; readonly hintKey: string }
  >
> = Object.freeze({
  not_found: {
    titleKey: "errorNotFoundTitle",
    hintKey: "errorNotFoundHint",
  },
  forbidden: {
    titleKey: "errorForbiddenTitle",
    hintKey: "errorForbiddenHint",
  },
  unsupported: {
    titleKey: "errorUnsupportedTitle",
    hintKey: "errorUnsupportedHint",
  },
  deck_pending: {
    titleKey: "errorDeckPendingTitle",
    hintKey: "errorDeckPendingHint",
  },
  payload_too_large: {
    titleKey: "errorTooLargeTitle",
    hintKey: "errorTooLargeHint",
  },
  network: {
    titleKey: "errorNetworkTitle",
    hintKey: "errorNetworkHint",
  },
  corrupt: {
    titleKey: "errorCorruptTitle",
    hintKey: "errorCorruptHint",
  },
  generic: {
    titleKey: "errorGenericTitle",
    hintKey: "errorGenericHint",
  },
});

const PATH_PATTERNS: readonly RegExp[] = [
  /document not found:\s*([^\r\n]+)/i,
  /unsupported document format(?:\s+for\s+(?:preview|save))?:\s*([^\r\n]+)/i,
  /enoent[^'"\r\n]*['"]([^'"]+)['"]/i,
  /enoent(?:\s*:\s*|\s+)(\/[^\s'"]+|[a-z]:\\[^\s'"]+)/i,
  /(?:access denied(?:\s+(?:for|to))?|permission denied(?:\s+(?:for|to))?|cannot (?:read|open|access)|failed to (?:read|open|access))[:\s]+['"]?(\/[^\r\n'"]+|[a-z]:\\[^\r\n'"]+)['"]?/i,
  /(?:^|[\s'"])(\/[^\s'"]+\/[^\s'"]+|[a-z]:\\[^\s'"]+)/i,
];

const NETWORK_MESSAGE_RE =
  /failed to fetch|networkerror|load failed|network request failed|fetch failed|econnrefused|econnreset|etimedout/i;
const CORRUPT_TOKEN_RE =
  /corrupt|encrypt|password|malformed|invalid[-_\s]?(?:document|file|package|zip|pdf|ooxml)|not a valid|failed to parse|bad zip|invalid/i;

function readStringProp(target: object, key: string): string | undefined {
  const value: unknown = Reflect.get(target, key);
  return typeof value === "string" && value.trim().length > 0
    ? value.trim()
    : undefined;
}

function readNumberProp(target: object, key: string): number | undefined {
  const value: unknown = Reflect.get(target, key);
  return typeof value === "number" && Number.isFinite(value)
    ? value
    : undefined;
}

function tryParseJsonErrorBody(text: string): ParsedJsonEnvelope | undefined {
  const trimmed = text.trim();
  if (!trimmed.startsWith("{") || !trimmed.endsWith("}")) {
    return undefined;
  }
  try {
    const parsed: unknown = JSON.parse(trimmed);
    if (
      typeof parsed !== "object" ||
      parsed === null ||
      Array.isArray(parsed)
    ) {
      return undefined;
    }
    const code = readStringProp(parsed, "code");
    const message =
      readStringProp(parsed, "message") ?? readStringProp(parsed, "error");
    return { code, message };
  } catch {
    return undefined;
  }
}

function basenameOf(raw: string | undefined): string | undefined {
  if (!raw) return undefined;
  const cleaned = raw.trim().replace(/^['"]+|['"]+$/g, "");
  if (!cleaned) return undefined;
  const segments = cleaned.split(/[\\/]+/).filter((part) => part.length > 0);
  const last = segments.at(-1);
  return last && last.length > 0 ? last : undefined;
}

function extractPathMatch(message: string): PathMatch | undefined {
  for (const pattern of PATH_PATTERNS) {
    const match = pattern.exec(message);
    const captured = match?.[1]?.trim();
    if (!captured) continue;
    const unquoted = captured.replace(/^['"]+|['"]+$/g, "").trim();
    const fileName = basenameOf(unquoted);
    if (fileName) {
      return { rawPath: unquoted, fileName };
    }
  }
  return undefined;
}

function classifyError(params: {
  readonly status?: number | undefined;
  readonly code?: string | undefined;
  readonly errorName?: string | undefined;
  readonly message: string;
}): DshErrorCategory {
  const lowerMessage = params.message.toLowerCase();
  const lowerCode = params.code?.toLowerCase() ?? "";
  const isTypeError = params.errorName === "TypeError";
  const isDocumentError = params.errorName === "DocumentError";

  // Check specific message heuristics before generic HTTP statuses because the
  // host reports missing files as 400 INVALID_INPUT and unsupported preview
  // extensions as 403 FORBIDDEN.
  if (
    lowerMessage.includes("document not found") ||
    lowerMessage.includes("enoent") ||
    lowerMessage.includes("no such file")
  ) {
    return "not_found";
  }
  if (lowerMessage.includes("no compiled preview available for deck")) {
    return "deck_pending";
  }
  if (lowerMessage.includes("unsupported document format")) {
    return "unsupported";
  }

  if (params.status === 401 || params.status === 403) {
    return "forbidden";
  }
  if (params.status === 404) {
    return "not_found";
  }
  if (params.status === 413) {
    return "payload_too_large";
  }
  if (params.status === 502 || params.status === 503 || params.status === 504) {
    return "network";
  }

  if (
    lowerCode === "unauthorized" ||
    lowerCode === "forbidden" ||
    lowerCode === "forbidden-operation"
  ) {
    return "forbidden";
  }
  if (lowerCode === "not_found") {
    return "not_found";
  }
  if (
    lowerCode === "budget_exceeded" ||
    lowerCode === "payload_too_large" ||
    lowerCode === "limit-exceeded"
  ) {
    return "payload_too_large";
  }

  if (isTypeError && NETWORK_MESSAGE_RE.test(params.message)) {
    return "network";
  }
  if (NETWORK_MESSAGE_RE.test(params.message)) {
    return "network";
  }

  if (isDocumentError) {
    if (lowerCode.includes("unsupported")) {
      return "unsupported";
    }
    if (
      CORRUPT_TOKEN_RE.test(lowerCode) ||
      CORRUPT_TOKEN_RE.test(params.message)
    ) {
      return "corrupt";
    }
  }

  return "generic";
}

function formatTechnicalDetails(params: {
  readonly status?: number | undefined;
  readonly code?: string | undefined;
  readonly errorName?: string | undefined;
  readonly rawMessage: string;
}): string {
  const headerParts: string[] = [];
  if (params.status !== undefined) {
    headerParts.push(`HTTP ${params.status}`);
  }
  if (params.code) {
    headerParts.push(params.code);
  }
  if (
    params.errorName &&
    params.errorName !== "Error" &&
    params.errorName !== "DshHttpError"
  ) {
    headerParts.push(params.errorName);
  }
  const body = params.rawMessage.trim();
  if (headerParts.length === 0) {
    return body || "Unknown error";
  }
  if (!body) {
    return headerParts.join(" · ");
  }
  return `${headerParts.join(" · ")}\n${body}`;
}

export class DshHttpError extends Error {
  readonly status: number;
  readonly code: string | undefined;
  readonly detail: string | undefined;
  readonly rawBody: string | undefined;

  constructor(
    status: number,
    options: {
      readonly code?: string | undefined;
      readonly detail?: string | undefined;
      readonly rawBody?: string | undefined;
      readonly fallbackMessage?: string | undefined;
    } = {},
  ) {
    super(options.detail || options.fallbackMessage || `HTTP ${status}`);
    this.name = "DshHttpError";
    this.status = status;
    this.code = options.code;
    this.detail = options.detail;
    this.rawBody = options.rawBody;
  }
}

export function parseDshErrorResponse(
  status: number,
  bodyText: string,
  fallbackMessage?: string,
): DshHttpError {
  const trimmed = bodyText.trim();
  const envelope = tryParseJsonErrorBody(trimmed);
  if (envelope) {
    return new DshHttpError(status, {
      code: envelope.code,
      detail: envelope.message,
      rawBody: trimmed,
      fallbackMessage,
    });
  }
  const looksLikeJson = trimmed.startsWith("{");
  return new DshHttpError(status, {
    detail: trimmed.length > 0 && !looksLikeJson ? trimmed : undefined,
    rawBody: trimmed.length > 0 ? trimmed : undefined,
    fallbackMessage,
  });
}

export function parseDshPluginError(
  error: unknown,
  fallbackFileName?: string,
): DshParsedError {
  let status: number | undefined;
  let code: string | undefined;
  let errorName: string | undefined;
  let rawMessage = "";
  let cleanSource = "";

  if (error instanceof DshHttpError) {
    status = error.status;
    code = error.code;
    errorName = error.name;
    rawMessage = error.detail ?? error.rawBody ?? error.message;
    cleanSource = error.detail ?? error.message;
  } else if (error instanceof Error) {
    errorName = error.name || "Error";
    code = readStringProp(error, "code");
    const envelope = tryParseJsonErrorBody(error.message);
    if (envelope) {
      code = envelope.code ?? code;
      rawMessage = envelope.message ?? error.message;
      cleanSource =
        envelope.message ??
        (code ? `Request failed (${code})` : "Request failed");
    } else if (error.message.trim().startsWith("{")) {
      rawMessage = error.message;
      cleanSource = "Request failed";
    } else {
      rawMessage = error.message;
      cleanSource = error.message.trim() || "Request failed";
    }
  } else if (typeof error === "string") {
    const envelope = tryParseJsonErrorBody(error);
    if (envelope) {
      code = envelope.code;
      rawMessage = envelope.message ?? error;
      cleanSource =
        envelope.message ??
        (code ? `Request failed (${code})` : "Request failed");
    } else if (error.trim().startsWith("{")) {
      rawMessage = error;
      cleanSource = "Request failed";
    } else {
      rawMessage = error;
      cleanSource = error.trim() || "Unexpected error";
    }
  } else if (typeof error === "object" && error !== null) {
    status = readNumberProp(error, "status");
    code = readStringProp(error, "code");
    errorName = readStringProp(error, "name");
    const objMessage =
      readStringProp(error, "message") ?? readStringProp(error, "error");
    rawMessage = objMessage ?? "Unexpected error";
    cleanSource = rawMessage;
  } else {
    rawMessage = error === undefined || error === null ? "" : String(error);
    cleanSource = rawMessage || "Unexpected error";
  }

  const category = classifyError({
    status,
    code,
    errorName,
    message: cleanSource,
  });
  const pathMatch = extractPathMatch(cleanSource);
  const fileName = pathMatch?.fileName ?? basenameOf(fallbackFileName);
  const detail =
    pathMatch && pathMatch.rawPath !== pathMatch.fileName
      ? cleanSource.replace(pathMatch.rawPath, pathMatch.fileName)
      : cleanSource;
  const copyKeys = CATEGORY_COPY_KEYS[category];

  return {
    category,
    ...(code !== undefined ? { code } : {}),
    ...(status !== undefined ? { status } : {}),
    titleKey: copyKeys.titleKey,
    hintKey: copyKeys.hintKey,
    ...(fileName !== undefined ? { fileName } : {}),
    detail,
    technicalDetails: formatTechnicalDetails({
      status,
      code,
      errorName,
      rawMessage,
    }),
  };
}
