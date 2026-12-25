import {
  createMcpHttpHandler,
  type McpHttpHandler,
} from "@wasmoffice/agent-core";
import { createBundledSkillRegistry } from "./mcp-skills";

export const DEFAULT_MCP_ALLOWED_ORIGINS: readonly string[] = [
  "https://wasmoffice.dev",
  "http://127.0.0.1:4173",
  "http://localhost:4173",
];

export interface McpWorkerEnv {
  MCP_AUTH_TOKEN?: string;
  MCP_ALLOWED_ORIGINS?: string;
}

interface CachedHandler {
  readonly cacheKey: string;
  readonly handler: McpHttpHandler;
}

let cached: CachedHandler | undefined;

function parseAllowedOrigins(raw: string | undefined): readonly string[] {
  if (!raw || raw.trim().length === 0) {
    return DEFAULT_MCP_ALLOWED_ORIGINS;
  }
  const parsed = raw
    .split(",")
    .map((item) => item.trim())
    .filter((item) => item.length > 0);
  return parsed.length > 0 ? parsed : DEFAULT_MCP_ALLOWED_ORIGINS;
}

function getHandler(env: McpWorkerEnv): McpHttpHandler {
  const authToken =
    typeof env.MCP_AUTH_TOKEN === "string" && env.MCP_AUTH_TOKEN.length > 0
      ? env.MCP_AUTH_TOKEN
      : undefined;
  const allowedOrigins = parseAllowedOrigins(env.MCP_ALLOWED_ORIGINS);
  const cacheKey = JSON.stringify({
    authToken: authToken ?? null,
    allowedOrigins,
  });

  if (cached && cached.cacheKey === cacheKey) {
    return cached.handler;
  }
  if (cached) {
    cached.handler.dispose();
  }
  const handler = createMcpHttpHandler({
    serverName: "wasmoffice-mcp",
    serverVersion: "0.0.2",
    allowedOrigins,
    authToken,
    skills: createBundledSkillRegistry(),
  });
  cached = { cacheKey, handler };
  return handler;
}

/** Handle Streamable HTTP MCP requests (`/mcp` and `/api/mcp`) inside a Worker isolate. */
export function handleMcpRequest(
  request: Request,
  env: McpWorkerEnv,
): Promise<Response> {
  return getHandler(env).fetch(request);
}
