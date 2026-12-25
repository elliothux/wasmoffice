/**
 * Pure Web Standards Streamable HTTP MCP server handler (P39.5).
 *
 * Runs identically on Cloudflare Workers, Bun, and Node 22+ with zero `node:*`
 * imports. Enforces Origin validation, constant-time Bearer authentication,
 * per-session isolation, body size limits, cooperative cancellation, and
 * read-only defaults for unauthenticated public traffic.
 */

import { sdkVersion } from "@wasmoffice/wasm/engine-source";
import { ToolCatalog, type ToolMode, type ToolPolicy } from "./catalog.js";
import { DECK_STYLE_PRESETS, DeckSessionManager } from "./deck/index.js";
import { toAgentError } from "./errors.js";
import {
  buildDefaultPolicy,
  buildDefaultSessionCatalog,
} from "./mcp-http-catalog.js";
import {
  CORS_ALLOW_METHODS,
  WWW_AUTHENTICATE_VALUE,
  acceptsEventStream,
  constantTimeEqual,
  corsHeaders,
  isOriginAllowed,
  isPlainObject,
  jsonResponse,
  jsonRpcError,
  jsonRpcResult,
  parseBearerToken,
  parseJsonRpcRequest,
  readBodyWithLimit,
  sseResponse,
  textEncoder,
  toJsonSchema,
  type JsonRpcId,
} from "./mcp-http-protocol.js";
import { SkillRegistry, type SkillEntry } from "./skills.js";

export const DEFAULT_MCP_SERVER_NAME = "wasmoffice-mcp";
export const DEFAULT_MCP_SERVER_VERSION = sdkVersion;
export const DEFAULT_MCP_PROTOCOL_VERSION = "2025-03-26";
export const DEFAULT_MCP_MAX_SESSIONS = 128;
export const DEFAULT_MCP_SESSION_TTL_MS = 30 * 60 * 1000;
export const DEFAULT_MCP_MAX_BODY_BYTES = 1_048_576;

export interface McpHttpSessionState {
  readonly id: string;
  readonly createdAt: number;
  lastSeenAt: number;
  readonly protocolVersion: string;
  readonly authenticated: boolean;
  readonly policy: ToolPolicy;
  readonly deckManager: DeckSessionManager;
  readonly inFlight: Map<string | number, AbortController>;
  readonly sseControllers: Set<ReadableStreamDefaultController<Uint8Array>>;
  catalog: ToolCatalog;
}

export interface McpHttpOptions {
  readonly serverName?: string | undefined;
  readonly serverVersion?: string | undefined;
  readonly protocolVersion?: string | undefined;
  /**
   * Permitted browser `Origin` entries. Supports exact origin strings
   * (e.g. `"https://wasmoffice.dev"`) or wildcard-port localhost entries
   * (e.g. `"http://localhost:*"`, `"http://127.0.0.1:*"`).
   */
  readonly allowedOrigins: readonly string[];
  /** When `true`, requests missing an `Origin` header are also rejected with `403`. */
  readonly requireOrigin?: boolean | undefined;
  /** Optional static Bearer token compared in constant time. */
  readonly authToken?: string | undefined;
  /** Optional custom authentication verifier. */
  readonly verifyAuth?:
    ((request: Request) => boolean | Promise<boolean>) | undefined;
  /** Fail closed with `401` even if neither `authToken` nor `verifyAuth` is set. */
  readonly requireAuth?: boolean | undefined;
  /** Approved skill registry or array of skill entries exposed via prompts/resources/`get_skill`. */
  readonly skills?: SkillRegistry | readonly SkillEntry[] | undefined;
  /** Optional per-session catalog factory. Defaults to an isolated deck + skill catalog. */
  readonly createSessionCatalog?:
    ((session: McpHttpSessionState) => ToolCatalog) | undefined;
  /** Maximum concurrent active sessions inside this handler instance. */
  readonly maxSessions?: number | undefined;
  /** Idle session expiration window in milliseconds. */
  readonly sessionTtlMs?: number | undefined;
  /** Maximum accepted JSON-RPC POST request body size in bytes. */
  readonly maxBodyBytes?: number | undefined;
}

export interface McpHttpHandler {
  fetch(request: Request): Promise<Response>;
  getSessionCount(): number;
  dispose(): void;
}

function normalizeSkills(
  input: SkillRegistry | readonly SkillEntry[] | undefined,
): SkillRegistry {
  if (input instanceof SkillRegistry) return input;
  const registry = new SkillRegistry();
  if (input) {
    for (const entry of input) {
      registry.register(entry);
    }
  }
  return registry;
}

function closeSessionResources(session: McpHttpSessionState): void {
  for (const controller of session.inFlight.values()) {
    controller.abort("Session closed");
  }
  session.inFlight.clear();
  for (const stream of session.sseControllers) {
    try {
      stream.close();
    } catch {
      // Stream may already be cancelled/closed by the client.
    }
  }
  session.sseControllers.clear();
}

/**
 * Create a Web Standards Streamable HTTP MCP handler with origin validation,
 * constant-time Bearer auth, isolated per-session catalogs, and cancellation.
 */
export function createMcpHttpHandler(options: McpHttpOptions): McpHttpHandler {
  const serverName = options.serverName ?? DEFAULT_MCP_SERVER_NAME;
  const serverVersion = options.serverVersion ?? DEFAULT_MCP_SERVER_VERSION;
  const protocolVersion =
    options.protocolVersion ?? DEFAULT_MCP_PROTOCOL_VERSION;
  const maxSessions = options.maxSessions ?? DEFAULT_MCP_MAX_SESSIONS;
  const sessionTtlMs = options.sessionTtlMs ?? DEFAULT_MCP_SESSION_TTL_MS;
  const maxBodyBytes = options.maxBodyBytes ?? DEFAULT_MCP_MAX_BODY_BYTES;
  const skills = normalizeSkills(options.skills);

  const hasAuthToken =
    typeof options.authToken === "string" && options.authToken.length > 0;
  const authRequired =
    hasAuthToken ||
    options.verifyAuth !== undefined ||
    options.requireAuth === true;

  const sessions = new Map<string, McpHttpSessionState>();

  const pruneExpiredSessions = (now: number): void => {
    for (const [id, session] of sessions) {
      if (now - session.lastSeenAt > sessionTtlMs) {
        closeSessionResources(session);
        sessions.delete(id);
      }
    }
  };

  const checkOrigin = (
    request: Request,
  ):
    | { ok: true; allowOrigin: string | undefined }
    | { ok: false; response: Response } => {
    const origin = request.headers.get("origin");
    if (origin === null) {
      if (options.requireOrigin) {
        return {
          ok: false,
          response: jsonResponse(
            jsonRpcError(null, -32000, "Origin header is required"),
            403,
            corsHeaders(undefined),
          ),
        };
      }
      return { ok: true, allowOrigin: undefined };
    }
    if (!isOriginAllowed(origin, options.allowedOrigins)) {
      return {
        ok: false,
        response: jsonResponse(
          jsonRpcError(null, -32000, "Origin is not allowed"),
          403,
          corsHeaders(undefined),
        ),
      };
    }
    return { ok: true, allowOrigin: origin };
  };

  const checkAuth = async (
    request: Request,
    cors: Readonly<Record<string, string>>,
  ): Promise<
    { ok: true; authenticated: boolean } | { ok: false; response: Response }
  > => {
    if (!authRequired) {
      return { ok: true, authenticated: false };
    }
    const unauthorized = (): { ok: false; response: Response } => ({
      ok: false,
      response: jsonResponse(jsonRpcError(null, -32000, "Unauthorized"), 401, {
        ...cors,
        "www-authenticate": WWW_AUTHENTICATE_VALUE,
      }),
    });

    if (options.verifyAuth !== undefined) {
      const ok = await options.verifyAuth(request);
      return ok ? { ok: true, authenticated: true } : unauthorized();
    }
    if (hasAuthToken && options.authToken !== undefined) {
      const token = parseBearerToken(request.headers.get("authorization"));
      if (token === undefined || !constantTimeEqual(token, options.authToken)) {
        return unauthorized();
      }
      return { ok: true, authenticated: true };
    }
    // requireAuth === true without token or verifier: fail closed.
    return unauthorized();
  };

  const createSession = (authenticated: boolean): McpHttpSessionState => {
    const now = Date.now();
    const id = crypto.randomUUID();
    const policy = buildDefaultPolicy(authenticated, maxBodyBytes);
    const session: McpHttpSessionState = {
      id,
      createdAt: now,
      lastSeenAt: now,
      protocolVersion,
      authenticated,
      policy,
      deckManager: new DeckSessionManager(),
      inFlight: new Map(),
      sseControllers: new Set(),
      catalog: new ToolCatalog(),
    };
    session.catalog = options.createSessionCatalog
      ? options.createSessionCatalog(session)
      : buildDefaultSessionCatalog(session.deckManager, skills);
    sessions.set(id, session);
    return session;
  };

  const handleGet = (
    request: Request,
    url: URL,
    cors: Readonly<Record<string, string>>,
  ): Response => {
    if (acceptsEventStream(request)) {
      const sessionId = request.headers.get("mcp-session-id");
      if (!sessionId) {
        return jsonResponse(
          jsonRpcError(null, -32600, "Missing Mcp-Session-Id header"),
          400,
          cors,
        );
      }
      const session = sessions.get(sessionId);
      if (!session) {
        return jsonResponse(
          jsonRpcError(null, -32001, "Session not found"),
          404,
          cors,
        );
      }
      session.lastSeenAt = Date.now();

      let streamController:
        ReadableStreamDefaultController<Uint8Array> | undefined;
      let onAbort: (() => void) | undefined;
      const cleanup = (): void => {
        if (onAbort) {
          request.signal.removeEventListener("abort", onAbort);
          onAbort = undefined;
        }
        if (streamController) {
          session.sseControllers.delete(streamController);
          try {
            streamController.close();
          } catch {
            // Already closed.
          }
          streamController = undefined;
        }
      };

      const stream = new ReadableStream<Uint8Array>({
        start(controller) {
          streamController = controller;
          session.sseControllers.add(controller);
          controller.enqueue(textEncoder.encode(": connected\n\n"));
          if (request.signal.aborted) {
            cleanup();
            return;
          }
          onAbort = cleanup;
          request.signal.addEventListener("abort", onAbort, { once: true });
        },
        cancel() {
          cleanup();
        },
      });

      return new Response(stream, {
        status: 200,
        headers: {
          ...cors,
          "content-type": "text/event-stream; charset=utf-8",
          "cache-control": "no-cache, no-transform",
          connection: "keep-alive",
          "mcp-session-id": session.id,
        },
      });
    }

    return jsonResponse(
      {
        name: serverName,
        version: serverVersion,
        protocolVersion,
        transport: "streamable-http",
        endpoint: url.pathname,
        capabilities: {
          tools: {},
          prompts: {},
          resources: {},
        },
        authRequired,
        skillsCount: skills.list({ approvedOnly: true }).length,
      },
      200,
      cors,
    );
  };

  const handleDelete = (
    request: Request,
    cors: Readonly<Record<string, string>>,
  ): Response => {
    const sessionId = request.headers.get("mcp-session-id");
    if (!sessionId) {
      return jsonResponse(
        jsonRpcError(null, -32600, "Missing Mcp-Session-Id header"),
        400,
        cors,
      );
    }
    const session = sessions.get(sessionId);
    if (!session) {
      return jsonResponse(
        jsonRpcError(null, -32001, "Session not found"),
        404,
        cors,
      );
    }
    closeSessionResources(session);
    sessions.delete(sessionId);
    return new Response(null, { status: 204, headers: cors });
  };

  const handlePost = async (
    request: Request,
    authenticated: boolean,
    cors: Readonly<Record<string, string>>,
  ): Promise<Response> => {
    const bodyResult = await readBodyWithLimit(request, maxBodyBytes);
    if (!bodyResult.ok) {
      return jsonResponse(
        jsonRpcError(
          null,
          bodyResult.status === 413 ? -32000 : -32700,
          bodyResult.message,
        ),
        bodyResult.status,
        cors,
      );
    }

    let parsedJson: unknown;
    try {
      parsedJson = JSON.parse(bodyResult.text);
    } catch {
      return jsonResponse(jsonRpcError(null, -32700, "Parse error"), 400, cors);
    }

    const parsed = parseJsonRpcRequest(parsedJson);
    if (!parsed.ok) {
      return jsonResponse(
        jsonRpcError(parsed.id, -32600, parsed.message),
        400,
        cors,
      );
    }

    const rpc = parsed.req;
    const rpcId: JsonRpcId = rpc.id ?? null;
    const wantsSse = acceptsEventStream(request);
    const send = (
      payload: unknown,
      status = 200,
      extra?: Readonly<Record<string, string>>,
    ): Response =>
      wantsSse
        ? sseResponse(payload, status, { ...cors, ...extra })
        : jsonResponse(payload, status, { ...cors, ...extra });

    if (rpc.method === "initialize") {
      if (sessions.size >= maxSessions) {
        return jsonResponse(
          jsonRpcError(rpcId, -32000, "Maximum active MCP sessions reached"),
          503,
          cors,
        );
      }
      const session = createSession(authenticated);
      return jsonResponse(
        jsonRpcResult(rpcId, {
          protocolVersion,
          capabilities: {
            tools: {},
            prompts: {},
            resources: {},
          },
          serverInfo: {
            name: serverName,
            version: serverVersion,
          },
        }),
        200,
        {
          ...cors,
          "mcp-session-id": session.id,
        },
      );
    }

    const sessionId = request.headers.get("mcp-session-id");
    if (rpc.method === "ping") {
      if (sessionId !== null) {
        const existing = sessions.get(sessionId);
        if (!existing) {
          return jsonResponse(
            jsonRpcError(rpcId, -32001, "Session not found"),
            404,
            cors,
          );
        }
        existing.lastSeenAt = Date.now();
      }
      return send(jsonRpcResult(rpcId, {}));
    }

    if (!sessionId) {
      return jsonResponse(
        jsonRpcError(rpcId, -32600, "Missing Mcp-Session-Id header"),
        400,
        cors,
      );
    }
    const session = sessions.get(sessionId);
    if (!session) {
      return jsonResponse(
        jsonRpcError(rpcId, -32001, "Session not found"),
        404,
        cors,
      );
    }
    session.lastSeenAt = Date.now();
    const sessionHeaders = { "mcp-session-id": session.id };

    switch (rpc.method) {
      case "notifications/initialized":
        return new Response(null, {
          status: 202,
          headers: { ...cors, ...sessionHeaders },
        });

      case "notifications/cancelled": {
        const targetId = rpc.params?.requestId;
        if (typeof targetId === "string" || typeof targetId === "number") {
          const controller = session.inFlight.get(targetId);
          if (controller) {
            controller.abort("Client cancelled");
            session.inFlight.delete(targetId);
          }
        }
        return new Response(null, {
          status: 202,
          headers: { ...cors, ...sessionHeaders },
        });
      }

      case "tools/list": {
        const modeRaw = rpc.params?.mode;
        const mode: ToolMode = modeRaw === "compact" ? "compact" : "full";
        const tools = session.catalog
          .list(session.policy, mode)
          .map((tool) => ({
            name: tool.name,
            description: tool.description,
            inputSchema: toJsonSchema(tool.parameters),
          }));
        return send(jsonRpcResult(rpcId, { tools }), 200, sessionHeaders);
      }

      case "tools/call": {
        const name = rpc.params?.name;
        if (typeof name !== "string" || name.length === 0) {
          return send(
            jsonRpcError(
              rpcId,
              -32602,
              "tools/call requires a non-empty string params.name",
            ),
            200,
            sessionHeaders,
          );
        }
        const rawArgs = rpc.params?.arguments;
        const toolArgs = rawArgs === undefined ? {} : rawArgs;
        if (!isPlainObject(toolArgs)) {
          return send(
            jsonRpcError(
              rpcId,
              -32602,
              "tools/call params.arguments must be an object",
            ),
            200,
            sessionHeaders,
          );
        }

        const controller = new AbortController();
        const onRequestAbort = () =>
          controller.abort(request.signal.reason ?? "Request aborted");
        if (request.signal.aborted) {
          controller.abort(request.signal.reason ?? "Request aborted");
        } else {
          request.signal.addEventListener("abort", onRequestAbort, {
            once: true,
          });
        }
        const trackId =
          typeof rpc.id === "string" || typeof rpc.id === "number"
            ? rpc.id
            : undefined;
        if (trackId !== undefined) {
          session.inFlight.set(trackId, controller);
        }

        try {
          const result = await session.catalog.execute(name, toolArgs, {
            policy: session.policy,
            signal: controller.signal,
            callId:
              trackId !== undefined ? String(trackId) : crypto.randomUUID(),
          });
          const structured =
            result.data !== null &&
            typeof result.data === "object" &&
            !Array.isArray(result.data)
              ? { structuredContent: result.data }
              : {};
          return send(
            jsonRpcResult(rpcId, {
              content: [
                { type: "text", text: JSON.stringify(result.data ?? null) },
              ],
              ...structured,
              isError: false,
            }),
            200,
            sessionHeaders,
          );
        } catch (error: unknown) {
          const agentErr = toAgentError(error, "TOOL_FAILED");
          return send(
            jsonRpcResult(rpcId, {
              isError: true,
              content: [
                { type: "text", text: JSON.stringify(agentErr.toJSON()) },
              ],
            }),
            200,
            sessionHeaders,
          );
        } finally {
          request.signal.removeEventListener("abort", onRequestAbort);
          if (trackId !== undefined) {
            session.inFlight.delete(trackId);
          }
        }
      }

      case "prompts/list": {
        const prompts = skills.list({ approvedOnly: true }).map((skill) => ({
          name: skill.name,
          description: skill.description,
          arguments: [],
        }));
        return send(jsonRpcResult(rpcId, { prompts }), 200, sessionHeaders);
      }

      case "prompts/get": {
        const name = rpc.params?.name;
        if (typeof name !== "string" || name.length === 0) {
          return send(
            jsonRpcError(
              rpcId,
              -32602,
              "prompts/get requires a non-empty string params.name",
            ),
            200,
            sessionHeaders,
          );
        }
        try {
          const skill = skills.load(name);
          return send(
            jsonRpcResult(rpcId, {
              description: skill.description,
              messages: [
                { role: "user", content: { type: "text", text: skill.body } },
              ],
            }),
            200,
            sessionHeaders,
          );
        } catch (error: unknown) {
          const err = toAgentError(error, "INVALID_INPUT");
          return send(
            jsonRpcError(rpcId, -32602, err.message),
            200,
            sessionHeaders,
          );
        }
      }

      case "resources/list": {
        const skillResources = skills
          .list({ approvedOnly: true })
          .map((skill) => ({
            uri: `wasmoffice://skills/${skill.name}`,
            name: skill.name,
            description: skill.description,
            mimeType: "text/markdown",
          }));
        const resources = [
          ...skillResources,
          {
            uri: "wasmoffice://themes/presets",
            name: "deck-theme-presets",
            description: "Built-in WasmOffice deck style presets.",
            mimeType: "application/json",
          },
        ];
        return send(jsonRpcResult(rpcId, { resources }), 200, sessionHeaders);
      }

      case "resources/read": {
        const uri = rpc.params?.uri;
        if (typeof uri !== "string" || uri.length === 0) {
          return send(
            jsonRpcError(
              rpcId,
              -32602,
              "resources/read requires a non-empty string params.uri",
            ),
            200,
            sessionHeaders,
          );
        }
        if (uri === "wasmoffice://themes/presets") {
          return send(
            jsonRpcResult(rpcId, {
              contents: [
                {
                  uri,
                  mimeType: "application/json",
                  text: JSON.stringify(DECK_STYLE_PRESETS),
                },
              ],
            }),
            200,
            sessionHeaders,
          );
        }
        if (uri.startsWith("wasmoffice://skills/")) {
          const name = uri.slice("wasmoffice://skills/".length);
          if (name.length === 0 || name.includes("/") || name.includes("..")) {
            return send(
              jsonRpcError(rpcId, -32602, `Invalid skill URI: ${uri}`),
              200,
              sessionHeaders,
            );
          }
          try {
            const skill = skills.load(name);
            return send(
              jsonRpcResult(rpcId, {
                contents: [
                  { uri, mimeType: "text/markdown", text: skill.body },
                ],
              }),
              200,
              sessionHeaders,
            );
          } catch (error: unknown) {
            const err = toAgentError(error, "INVALID_INPUT");
            return send(
              jsonRpcError(rpcId, -32602, err.message),
              200,
              sessionHeaders,
            );
          }
        }
        return send(
          jsonRpcError(rpcId, -32602, `Unknown resource URI: ${uri}`),
          200,
          sessionHeaders,
        );
      }

      default:
        return send(
          jsonRpcError(rpcId, -32601, `Method not found: ${rpc.method}`),
          200,
          sessionHeaders,
        );
    }
  };

  return {
    async fetch(request: Request): Promise<Response> {
      pruneExpiredSessions(Date.now());
      const originCheck = checkOrigin(request);
      if (!originCheck.ok) {
        return originCheck.response;
      }
      const cors = corsHeaders(originCheck.allowOrigin);

      if (request.method === "OPTIONS") {
        return new Response(null, { status: 204, headers: cors });
      }

      const authCheck = await checkAuth(request, cors);
      if (!authCheck.ok) {
        return authCheck.response;
      }

      const url = new URL(request.url);
      switch (request.method) {
        case "GET":
          return handleGet(request, url, cors);
        case "POST":
          return handlePost(request, authCheck.authenticated, cors);
        case "DELETE":
          return handleDelete(request, cors);
        default:
          return jsonResponse(
            jsonRpcError(null, -32000, "Method not allowed"),
            405,
            {
              ...cors,
              allow: CORS_ALLOW_METHODS,
            },
          );
      }
    },

    getSessionCount(): number {
      pruneExpiredSessions(Date.now());
      return sessions.size;
    },

    dispose(): void {
      for (const session of sessions.values()) {
        closeSessionResources(session);
      }
      sessions.clear();
    },
  };
}
