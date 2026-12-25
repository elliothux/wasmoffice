/**
 * Pure Web Standards helpers for Streamable HTTP MCP: origin checks,
 * constant-time Bearer token comparison, CORS headers, streaming body limit,
 * JSON-RPC 2.0 parsing, and JSON Schema projection.
 */

import type { ToolParameterSchema } from "./catalog.js";

export const CORS_ALLOW_METHODS = "GET, POST, DELETE, OPTIONS";
export const CORS_ALLOW_HEADERS =
  "Content-Type, Accept, Authorization, Mcp-Session-Id, Mcp-Protocol-Version";
export const CORS_EXPOSE_HEADERS = "Mcp-Session-Id";
export const WWW_AUTHENTICATE_VALUE = 'Bearer realm="wasmoffice-mcp"';

export const textEncoder = new TextEncoder();
const textDecoder = new TextDecoder("utf-8", { fatal: true });

export interface JsonRpcRequest {
  readonly jsonrpc: "2.0";
  readonly id?: string | number | null;
  readonly method: string;
  readonly params?: Readonly<Record<string, unknown>>;
}

export type JsonRpcId = string | number | null;

export function isPlainObject(
  value: unknown,
): value is Record<string, unknown> {
  if (typeof value !== "object" || value === null || Array.isArray(value)) {
    return false;
  }
  const proto: unknown = Object.getPrototypeOf(value);
  return proto === Object.prototype || proto === null;
}

export function constantTimeEqual(a: string, b: string): boolean {
  const bytesA = textEncoder.encode(a);
  const bytesB = textEncoder.encode(b);
  const maxLen = Math.max(bytesA.length, bytesB.length);
  let diff = bytesA.length ^ bytesB.length;
  for (let i = 0; i < maxLen; i += 1) {
    diff |= (bytesA[i] ?? 0) ^ (bytesB[i] ?? 0);
  }
  return diff === 0;
}

function normalizeOrigin(raw: string): string | undefined {
  const trimmed = raw.trim();
  if (trimmed.length === 0) return undefined;
  try {
    const parsed = new URL(trimmed);
    if (parsed.protocol !== "http:" && parsed.protocol !== "https:") {
      return undefined;
    }
    return parsed.origin.toLowerCase();
  } catch {
    return undefined;
  }
}

export function isOriginAllowed(
  origin: string,
  allowedOrigins: readonly string[],
): boolean {
  const normalized = normalizeOrigin(origin);
  if (!normalized) return false;
  let parsed: URL;
  try {
    parsed = new URL(normalized);
  } catch {
    return false;
  }
  for (const patternRaw of allowedOrigins) {
    const pattern = patternRaw.trim().replace(/\/+$/, "").toLowerCase();
    if (pattern.length === 0) continue;
    if (pattern.endsWith(":*")) {
      const prefix = pattern.slice(0, -1); // includes trailing ":"
      if (
        (prefix === "http://localhost:" ||
          prefix === "http://127.0.0.1:" ||
          prefix === "http://[::1]:" ||
          prefix === "https://localhost:" ||
          prefix === "https://127.0.0.1:" ||
          prefix === "https://[::1]:") &&
        `${parsed.protocol}//${parsed.hostname}:` === prefix
      ) {
        return true;
      }
      continue;
    }
    const normalizedPattern = normalizeOrigin(pattern);
    if (normalizedPattern !== undefined && normalizedPattern === normalized) {
      return true;
    }
  }
  return false;
}

export function corsHeaders(
  allowedOrigin: string | undefined,
): Record<string, string> {
  if (!allowedOrigin) {
    return { vary: "Origin" };
  }
  return {
    "access-control-allow-origin": allowedOrigin,
    "access-control-allow-methods": CORS_ALLOW_METHODS,
    "access-control-allow-headers": CORS_ALLOW_HEADERS,
    "access-control-expose-headers": CORS_EXPOSE_HEADERS,
    vary: "Origin",
  };
}

export function jsonResponse(
  body: unknown,
  status: number,
  extraHeaders?: Readonly<Record<string, string>>,
): Response {
  const headers: Record<string, string> = {
    "content-type": "application/json; charset=utf-8",
    "cache-control": "no-store",
    ...extraHeaders,
  };
  return new Response(JSON.stringify(body), { status, headers });
}

export function sseResponse(
  payload: unknown,
  status: number,
  extraHeaders?: Readonly<Record<string, string>>,
): Response {
  const headers: Record<string, string> = {
    "content-type": "text/event-stream; charset=utf-8",
    "cache-control": "no-cache, no-transform",
    ...extraHeaders,
  };
  const body = `event: message\ndata: ${JSON.stringify(payload)}\n\n`;
  return new Response(body, { status, headers });
}

export function jsonRpcError(
  id: JsonRpcId,
  code: number,
  message: string,
  data?: unknown,
): Record<string, unknown> {
  const error: Record<string, unknown> = { code, message };
  if (data !== undefined) {
    error.data = data;
  }
  return { jsonrpc: "2.0", id, error };
}

export function jsonRpcResult(
  id: JsonRpcId,
  result: unknown,
): Record<string, unknown> {
  return { jsonrpc: "2.0", id, result };
}

export function toJsonSchema(
  schema: ToolParameterSchema,
): Record<string, unknown> {
  switch (schema.type) {
    case "string":
      return {
        type: "string",
        ...(schema.description !== undefined
          ? { description: schema.description }
          : {}),
        ...(schema.enum !== undefined ? { enum: schema.enum } : {}),
        ...(schema.minLength !== undefined
          ? { minLength: schema.minLength }
          : {}),
        ...(schema.maxLength !== undefined
          ? { maxLength: schema.maxLength }
          : {}),
        ...(schema.default !== undefined ? { default: schema.default } : {}),
      };
    case "number":
    case "integer":
      return {
        type: schema.type,
        ...(schema.description !== undefined
          ? { description: schema.description }
          : {}),
        ...(schema.enum !== undefined ? { enum: schema.enum } : {}),
        ...(schema.min !== undefined ? { minimum: schema.min } : {}),
        ...(schema.max !== undefined ? { maximum: schema.max } : {}),
        ...(schema.default !== undefined ? { default: schema.default } : {}),
      };
    case "boolean":
      return {
        type: "boolean",
        ...(schema.description !== undefined
          ? { description: schema.description }
          : {}),
        ...(schema.enum !== undefined ? { enum: schema.enum } : {}),
        ...(schema.default !== undefined ? { default: schema.default } : {}),
      };
    case "array":
      return {
        type: "array",
        ...(schema.description !== undefined
          ? { description: schema.description }
          : {}),
        items: toJsonSchema(schema.items),
        ...(schema.minItems !== undefined ? { minItems: schema.minItems } : {}),
        ...(schema.maxItems !== undefined ? { maxItems: schema.maxItems } : {}),
      };
    case "object": {
      const properties: Record<string, Record<string, unknown>> = {};
      for (const [k, v] of Object.entries(schema.properties)) {
        properties[k] = toJsonSchema(v);
      }
      return {
        type: "object",
        ...(schema.description !== undefined
          ? { description: schema.description }
          : {}),
        properties,
        ...(schema.required !== undefined ? { required: schema.required } : {}),
        ...(schema.additionalProperties !== undefined
          ? { additionalProperties: schema.additionalProperties }
          : {}),
      };
    }
  }
}

export function parseBearerToken(
  headerValue: string | null,
): string | undefined {
  if (!headerValue) return undefined;
  const match = headerValue.match(/^Bearer\s+(\S+)$/i);
  return match?.[1];
}

export function acceptsEventStream(request: Request): boolean {
  const accept = request.headers.get("accept");
  if (!accept) return false;
  return accept.toLowerCase().includes("text/event-stream");
}

export async function readBodyWithLimit(
  request: Request,
  maxBytes: number,
): Promise<
  { ok: true; text: string } | { ok: false; status: 400 | 413; message: string }
> {
  const contentLengthRaw = request.headers.get("content-length");
  if (contentLengthRaw !== null) {
    const parsedLength = Number(contentLengthRaw);
    if (Number.isFinite(parsedLength) && parsedLength > maxBytes) {
      return {
        ok: false,
        status: 413,
        message: `Request body exceeds ${maxBytes}-byte limit`,
      };
    }
  }

  if (!request.body) {
    return { ok: true, text: "" };
  }

  const reader = request.body.getReader();
  const chunks: Uint8Array[] = [];
  let total = 0;
  try {
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      if (value.byteLength > maxBytes - total) {
        await reader.cancel().catch(() => undefined);
        return {
          ok: false,
          status: 413,
          message: `Request body exceeds ${maxBytes}-byte limit`,
        };
      }
      chunks.push(value);
      total += value.byteLength;
    }
  } finally {
    reader.releaseLock();
  }

  const merged = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    merged.set(chunk, offset);
    offset += chunk.byteLength;
  }

  try {
    return { ok: true, text: textDecoder.decode(merged) };
  } catch {
    return {
      ok: false,
      status: 400,
      message: "Request body is not valid UTF-8",
    };
  }
}

export function parseJsonRpcRequest(
  raw: unknown,
):
  | { ok: true; req: JsonRpcRequest }
  | { ok: false; id: JsonRpcId; message: string } {
  if (!isPlainObject(raw)) {
    return {
      ok: false,
      id: null,
      message: "Expected a JSON-RPC 2.0 request object",
    };
  }
  const hasId = Object.hasOwn(raw, "id");
  const rawId = raw.id;
  let id: JsonRpcId = null;
  if (hasId) {
    if (
      typeof rawId === "string" ||
      (typeof rawId === "number" && Number.isFinite(rawId)) ||
      rawId === null
    ) {
      id = rawId;
    } else {
      return { ok: false, id: null, message: "Invalid JSON-RPC id" };
    }
  }
  if (raw.jsonrpc !== "2.0") {
    return { ok: false, id, message: 'jsonrpc must be "2.0"' };
  }
  if (typeof raw.method !== "string" || raw.method.length === 0) {
    return { ok: false, id, message: "method must be a non-empty string" };
  }
  let params: Readonly<Record<string, unknown>> | undefined;
  if (Object.hasOwn(raw, "params") && raw.params !== undefined) {
    if (!isPlainObject(raw.params)) {
      return { ok: false, id, message: "params must be a JSON object" };
    }
    params = raw.params;
  }
  return {
    ok: true,
    req: {
      jsonrpc: "2.0",
      ...(hasId ? { id } : {}),
      method: raw.method,
      ...(params !== undefined ? { params } : {}),
    },
  };
}
