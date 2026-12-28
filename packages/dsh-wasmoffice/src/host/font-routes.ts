import type { ServerResponse } from "node:http";
import type { DshWebPeer } from "./dsh-host-types.js";

const FILE_KEY_PATTERN = /^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$/;

export interface DshFontCatalogEntry {
  readonly fileKey: string;
  readonly version: string;
  readonly size: number;
  readonly fileSha256: string;
  /** Whether host transport of raw font bytes is permitted by license/policy. */
  readonly allowHostTransport: boolean;
  /** Preview-only fonts must never expose raw bytes via `/file/` or `/range`. */
  readonly previewOnly?: boolean | undefined;
}

export interface DshFontCatalogProvider {
  loadCatalog(sessionId: string): Promise<string>;
  getFileEntry(
    sessionId: string,
    fileKey: string,
  ): Promise<DshFontCatalogEntry | undefined>;
  readFile(
    sessionId: string,
    fileKey: string,
    entry: DshFontCatalogEntry,
  ): Promise<Uint8Array>;
  readRange(
    sessionId: string,
    fileKey: string,
    entry: DshFontCatalogEntry,
    offset: number,
    length: number,
  ): Promise<Uint8Array>;
}

export interface DshFontRouteLimits {
  readonly maxConcurrentTransfers: number;
  readonly maxRequestsPerMinute: number;
  readonly maxRangeBytes: number;
  readonly maxFileBytes: number;
  readonly maxSessionBytes: number;
}

export const DEFAULT_DSH_FONT_ROUTE_LIMITS: DshFontRouteLimits = Object.freeze({
  maxConcurrentTransfers: 4,
  maxRequestsPerMinute: 120,
  maxRangeBytes: 4 * 1024 * 1024,
  maxFileBytes: 64 * 1024 * 1024,
  maxSessionBytes: 256 * 1024 * 1024,
});

export interface DshFontRouteContext {
  readonly provider: DshFontCatalogProvider | undefined;
  readonly limits: DshFontRouteLimits;
  readonly resolveWorkspaceRoot: (
    sessionId: string,
  ) => Promise<string | undefined> | string | undefined;
  readonly isSessionActive?:
    ((sessionId: string) => Promise<boolean> | boolean) | undefined;
  readonly sendJson: (
    response: ServerResponse,
    status: number,
    body: unknown,
  ) => void;
}

interface SessionRateState {
  windowStartMs: number;
  requestCount: number;
  transferredBytes: number;
}

export interface DshFontRouteState {
  activeTransfers: number;
  readonly sessions: Map<string, SessionRateState>;
}

export function createDshFontRouteState(): DshFontRouteState {
  return {
    activeTransfers: 0,
    sessions: new Map(),
  };
}

function requireOwnerPeer(
  peer: DshWebPeer | undefined,
  response: ServerResponse,
  sendJson: DshFontRouteContext["sendJson"],
): boolean {
  if (peer === undefined || !peer.principal) {
    sendJson(response, 401, {
      ok: false,
      code: "UNAUTHORIZED",
      message: "Owner authentication required for font endpoints",
    });
    return false;
  }
  if (peer.principal.kind !== "owner") {
    sendJson(response, 403, {
      ok: false,
      code: "FORBIDDEN",
      message: "Owner principal required for font endpoints",
    });
    return false;
  }
  return true;
}

function getSessionRateState(
  state: DshFontRouteState,
  sessionId: string,
  nowMs: number,
): SessionRateState {
  let entry = state.sessions.get(sessionId);
  if (!entry) {
    entry = {
      windowStartMs: nowMs,
      requestCount: 0,
      transferredBytes: 0,
    };
    state.sessions.set(sessionId, entry);
  } else if (nowMs - entry.windowStartMs >= 60_000) {
    entry.windowStartMs = nowMs;
    entry.requestCount = 0;
  }
  return entry;
}

function consumeRateLimit(
  state: DshFontRouteState,
  sessionId: string,
  limits: DshFontRouteLimits,
): boolean {
  const rate = getSessionRateState(state, sessionId, Date.now());
  if (rate.requestCount >= limits.maxRequestsPerMinute) {
    return false;
  }
  rate.requestCount += 1;
  return true;
}

function reserveSessionBytes(
  state: DshFontRouteState,
  sessionId: string,
  bytes: number,
  limits: DshFontRouteLimits,
): boolean {
  const rate = getSessionRateState(state, sessionId, Date.now());
  if (rate.transferredBytes + bytes > limits.maxSessionBytes) {
    return false;
  }
  rate.transferredBytes += bytes;
  return true;
}

function parseNonNegativeInt(raw: string | null): number | undefined {
  if (raw === null || !/^\d+$/.test(raw)) return undefined;
  const num = Number(raw);
  return Number.isSafeInteger(num) ? num : undefined;
}

type FontAccessResult =
  | { readonly ok: true; readonly entry: DshFontCatalogEntry }
  | {
      readonly ok: false;
      readonly status: number;
      readonly code: string;
      readonly message: string;
    };

async function checkSessionActive(
  ctx: DshFontRouteContext,
  sessionId: string,
): Promise<boolean> {
  if (ctx.isSessionActive) {
    return await ctx.isSessionActive(sessionId);
  }
  const root = await ctx.resolveWorkspaceRoot(sessionId);
  return typeof root === "string" && root.length > 0;
}

/**
 * Single shared authorization gate for BOTH `/fonts/file/:fileKey` and `/fonts/range`.
 * Verifies active session, safe file key, catalog membership, redistribution policy
 * (blocking `previewOnly` and non-transportable fonts), and optional snapshot version.
 */
async function authorizeFontAccess(
  ctx: DshFontRouteContext,
  sessionId: string,
  fileKey: string,
  requestedVersion?: string,
): Promise<FontAccessResult> {
  const provider = ctx.provider;
  if (!provider) {
    return {
      ok: false,
      status: 404,
      code: "NOT_FOUND",
      message: "Font endpoints are not configured",
    };
  }
  if (!(await checkSessionActive(ctx, sessionId))) {
    return {
      ok: false,
      status: 403,
      code: "FORBIDDEN",
      message: "Session is inactive or unauthorized",
    };
  }
  if (!FILE_KEY_PATTERN.test(fileKey) || fileKey.includes("..")) {
    return {
      ok: false,
      status: 400,
      code: "INVALID_INPUT",
      message: "Invalid font fileKey",
    };
  }
  const entry = await provider.getFileEntry(sessionId, fileKey);
  if (!entry) {
    return {
      ok: false,
      status: 404,
      code: "NOT_FOUND",
      message: "Font file not found in session catalog",
    };
  }
  if (!entry.allowHostTransport || entry.previewOnly === true) {
    return {
      ok: false,
      status: 403,
      code: "FORBIDDEN",
      message: "Font is restricted from host byte transport",
    };
  }
  if (requestedVersion !== undefined && requestedVersion !== entry.version) {
    return {
      ok: false,
      status: 409,
      code: "VERSION_MISMATCH",
      message: "Font content version does not match current snapshot",
    };
  }
  return { ok: true, entry };
}

/**
 * Handle owner-only `/wasmoffice-api/fonts/*` routes.
 * Returns `true` if the subpath matched a font endpoint and the response was handled.
 */
export async function handleDshFontRoute(
  method: string,
  subPath: string,
  url: URL,
  response: ServerResponse,
  peer: DshWebPeer | undefined,
  ctx: DshFontRouteContext,
  state: DshFontRouteState,
): Promise<boolean> {
  const isCatalog = subPath === "/fonts/catalog";
  const isFile = subPath.startsWith("/fonts/file/");
  const isRange = subPath === "/fonts/range";
  if (!isCatalog && !isFile && !isRange) {
    return false;
  }

  // Strictly enforce owner principal with NO loopback fallback.
  if (!requireOwnerPeer(peer, response, ctx.sendJson)) {
    return true;
  }
  if (method !== "GET") {
    ctx.sendJson(response, 405, {
      ok: false,
      code: "METHOD_NOT_ALLOWED",
      message: "Only GET is supported for font endpoints",
    });
    return true;
  }
  if (!ctx.provider) {
    ctx.sendJson(response, 404, {
      ok: false,
      code: "NOT_FOUND",
      message: "Font endpoints are not configured",
    });
    return true;
  }

  const sessionId = url.searchParams.get("sessionId")?.trim();
  if (!sessionId) {
    ctx.sendJson(response, 400, {
      ok: false,
      code: "INVALID_INPUT",
      message: "sessionId query parameter is required",
    });
    return true;
  }

  if (!consumeRateLimit(state, sessionId, ctx.limits)) {
    ctx.sendJson(response, 429, {
      ok: false,
      code: "RATE_LIMITED",
      message: "Font request rate limit exceeded",
    });
    return true;
  }

  if (isCatalog) {
    if (!(await checkSessionActive(ctx, sessionId))) {
      ctx.sendJson(response, 403, {
        ok: false,
        code: "FORBIDDEN",
        message: "Session is inactive or unauthorized",
      });
      return true;
    }
    const catalogJson = await ctx.provider.loadCatalog(sessionId);
    response.writeHead(200, {
      "content-type": "application/json; charset=utf-8",
      "cache-control": "no-store",
      "content-length": String(Buffer.byteLength(catalogJson, "utf8")),
    });
    response.end(catalogJson);
    return true;
  }

  if (state.activeTransfers >= ctx.limits.maxConcurrentTransfers) {
    ctx.sendJson(response, 429, {
      ok: false,
      code: "CONCURRENCY_LIMIT",
      message: "Too many concurrent font transfers",
    });
    return true;
  }

  state.activeTransfers += 1;
  try {
    if (isFile) {
      let fileKey: string;
      try {
        fileKey = decodeURIComponent(subPath.slice("/fonts/file/".length));
      } catch {
        ctx.sendJson(response, 400, {
          ok: false,
          code: "INVALID_INPUT",
          message: "Malformed font fileKey encoding",
        });
        return true;
      }
      const auth = await authorizeFontAccess(ctx, sessionId, fileKey);
      if (!auth.ok) {
        ctx.sendJson(response, auth.status, {
          ok: false,
          code: auth.code,
          message: auth.message,
        });
        return true;
      }
      if (auth.entry.size > ctx.limits.maxFileBytes) {
        ctx.sendJson(response, 413, {
          ok: false,
          code: "BUDGET_EXCEEDED",
          message:
            "Font file exceeds single-file transfer limit; use range endpoint",
        });
        return true;
      }
      if (!reserveSessionBytes(state, sessionId, auth.entry.size, ctx.limits)) {
        ctx.sendJson(response, 429, {
          ok: false,
          code: "BUDGET_EXCEEDED",
          message: "Cumulative session font transfer budget exceeded",
        });
        return true;
      }
      const bytes = await ctx.provider.readFile(sessionId, fileKey, auth.entry);
      if (bytes.byteLength > ctx.limits.maxFileBytes) {
        ctx.sendJson(response, 413, {
          ok: false,
          code: "BUDGET_EXCEEDED",
          message: "Font file exceeded single-file transfer limit",
        });
        return true;
      }
      response.writeHead(200, {
        "content-type": "application/octet-stream",
        "cache-control": "no-store",
        "content-length": String(bytes.byteLength),
        etag: `"${auth.entry.version}"`,
        "x-wasmoffice-font-sha256": auth.entry.fileSha256,
      });
      response.end(bytes);
      return true;
    }

    // GET /fonts/range?sessionId=...&fileKey=...&offset=...&length=...&ver=...
    const fileKey = url.searchParams.get("fileKey")?.trim() ?? "";
    const offset = parseNonNegativeInt(url.searchParams.get("offset"));
    const length = parseNonNegativeInt(url.searchParams.get("length"));
    const requestedVersion = url.searchParams.get("ver")?.trim();
    if (
      offset === undefined ||
      length === undefined ||
      length <= 0 ||
      !requestedVersion
    ) {
      ctx.sendJson(response, 400, {
        ok: false,
        code: "INVALID_INPUT",
        message: "fileKey, offset, positive length, and ver are required",
      });
      return true;
    }
    if (length > ctx.limits.maxRangeBytes) {
      ctx.sendJson(response, 413, {
        ok: false,
        code: "BUDGET_EXCEEDED",
        message: `Range length exceeds ${ctx.limits.maxRangeBytes}-byte limit`,
      });
      return true;
    }
    const auth = await authorizeFontAccess(
      ctx,
      sessionId,
      fileKey,
      requestedVersion,
    );
    if (!auth.ok) {
      ctx.sendJson(response, auth.status, {
        ok: false,
        code: auth.code,
        message: auth.message,
      });
      return true;
    }
    if (offset + length > auth.entry.size) {
      ctx.sendJson(response, 400, {
        ok: false,
        code: "INVALID_INPUT",
        message: "Requested font range exceeds file bounds",
      });
      return true;
    }
    if (!reserveSessionBytes(state, sessionId, length, ctx.limits)) {
      ctx.sendJson(response, 429, {
        ok: false,
        code: "BUDGET_EXCEEDED",
        message: "Cumulative session font transfer budget exceeded",
      });
      return true;
    }
    const slice = await ctx.provider.readRange(
      sessionId,
      fileKey,
      auth.entry,
      offset,
      length,
    );
    if (slice.byteLength !== length) {
      ctx.sendJson(response, 500, {
        ok: false,
        code: "INTERNAL_ERROR",
        message: "Font range provider returned unexpected byte length",
      });
      return true;
    }
    response.writeHead(200, {
      "content-type": "application/octet-stream",
      "cache-control": "no-store",
      "content-length": String(slice.byteLength),
      etag: `"${auth.entry.version}"`,
    });
    response.end(slice);
    return true;
  } finally {
    state.activeTransfers = Math.max(0, state.activeTransfers - 1);
  }
}
