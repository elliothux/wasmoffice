import { existsSync, readFileSync } from "node:fs";
import { readFile } from "node:fs/promises";
import type { IncomingMessage, ServerResponse } from "node:http";
import { createRequire } from "node:module";
import path from "node:path";
import { AgentError } from "@wasmoffice/agent-core";
import { assetsManifest } from "@wasmoffice/wasm/assets.manifest";
import { parseWorkerPackagesManifest } from "@wasmoffice/wasm/parse-assets-manifest";
import {
  WASMOFFICE_API_PREFIX,
  WASMOFFICE_SUPPORTED_EXTENSIONS,
  type LiveSseEvent,
} from "../live-protocol.js";
import type { DshConnectionTrust, DshWebPeer } from "./dsh-host-types.js";
import {
  DEFAULT_DSH_FONT_ROUTE_LIMITS,
  createDshFontRouteState,
  handleDshFontRoute,
  type DshFontCatalogProvider,
  type DshFontRouteLimits,
} from "./font-routes.js";
import type { WasmOfficeLiveHub } from "./live-hub.js";

const LOOPBACK_IPS: ReadonlySet<string> = new Set([
  "127.0.0.1",
  "::1",
  "::ffff:127.0.0.1",
]);
const SSE_HEARTBEAT_MS = 15_000;
const MAX_SAVE_BODY_BYTES = 64 * 1024 * 1024;

async function readRequestBody(
  request: IncomingMessage,
  maxBytes: number,
): Promise<Uint8Array> {
  const chunks: Buffer[] = [];
  let total = 0;
  for await (const chunk of request) {
    const buf = Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk);
    total += buf.byteLength;
    if (total > maxBytes) {
      throw new AgentError(
        "BUDGET_EXCEEDED",
        `Document payload exceeds ${maxBytes}-byte limit`,
      );
    }
    chunks.push(buf);
  }
  return new Uint8Array(Buffer.concat(chunks, total));
}

interface AllowedAssetEntry {
  readonly filePath: string;
  readonly contentType: string;
}

export interface WasmOfficeWebRouterOptions {
  readonly liveHub: WasmOfficeLiveHub;
  readonly resolveWorkspaceRoot: (
    sessionId: string,
  ) => Promise<string | undefined> | string | undefined;
  readonly connection?: DshConnectionTrust | undefined;
  readonly fontProvider?: DshFontCatalogProvider | undefined;
  readonly fontLimits?: Partial<DshFontRouteLimits> | undefined;
  readonly isFontSessionActive?:
    ((sessionId: string) => Promise<boolean> | boolean) | undefined;
}

function contentTypeForAsset(relativePath: string): string {
  const ext = path.extname(relativePath).toLowerCase();
  switch (ext) {
    case ".wasm":
      return "application/wasm";
    case ".js":
    case ".mjs":
      return "text/javascript; charset=utf-8";
    case ".json":
      return "application/json; charset=utf-8";
    case ".ttf":
      return "font/ttf";
    case ".otf":
      return "font/otf";
    case ".woff2":
      return "font/woff2";
    default:
      return "application/octet-stream";
  }
}

function isSafeRelativeAsset(rel: string): boolean {
  return (
    rel.length > 0 &&
    !rel.includes("..") &&
    !rel.includes("\\") &&
    !rel.startsWith("/") &&
    !rel.includes("\0") &&
    !rel.includes("?") &&
    !rel.includes("#")
  );
}

function buildAssetAllowlist(): Map<string, AllowedAssetEntry> {
  const req = createRequire(import.meta.url);
  const map = new Map<string, AllowedAssetEntry>();
  let wasmDistDir: string | undefined;
  try {
    wasmDistDir = path.dirname(
      req.resolve("@wasmoffice/wasm/assets.manifest.json"),
    );
  } catch {
    return map;
  }

  const registerFromWasmDist = (rel: string | undefined): void => {
    if (!rel || !isSafeRelativeAsset(rel)) return;
    const candidate = path.join(wasmDistDir, rel);
    if (!existsSync(candidate)) return;
    map.set(rel, {
      filePath: candidate,
      contentType: contentTypeForAsset(rel),
    });
  };

  registerFromWasmDist("assets.manifest.json");
  for (const entry of Object.values(assetsManifest.engines)) {
    registerFromWasmDist(entry.file);
  }
  registerFromWasmDist(assetsManifest.inspect.file);
  registerFromWasmDist(assetsManifest.collaboration.file);
  for (const entry of Object.values(assetsManifest.importers)) {
    registerFromWasmDist(entry.file);
  }

  const fontsManifestPath = path.join(wasmDistDir, "fonts/fonts.manifest.json");
  if (existsSync(fontsManifestPath)) {
    registerFromWasmDist("fonts/fonts.manifest.json");
    registerFromWasmDist("fonts/NOTICE");
    registerFromWasmDist("fonts/LICENSE-OFL.txt");
    try {
      const parsed: unknown = JSON.parse(
        readFileSync(fontsManifestPath, "utf8"),
      );
      if (
        typeof parsed === "object" &&
        parsed !== null &&
        "files" in parsed &&
        Array.isArray((parsed as { files?: unknown }).files)
      ) {
        for (const item of (parsed as { files: readonly unknown[] }).files) {
          if (
            typeof item === "object" &&
            item !== null &&
            "file" in item &&
            typeof (item as { file?: unknown }).file === "string"
          ) {
            registerFromWasmDist(`fonts/${(item as { file: string }).file}`);
          }
        }
      }
    } catch {
      /* Ignore unreadable optional bundled font pack manifest. */
    }
  }

  let workerPackages;
  try {
    const wpPath = req.resolve(
      "@wasmoffice/wasm/worker-packages.generated.json",
    );
    workerPackages = parseWorkerPackagesManifest(
      JSON.parse(readFileSync(wpPath, "utf8")) as unknown,
    );
  } catch {
    workerPackages = undefined;
  }

  for (const [format, worker] of Object.entries(assetsManifest.workers)) {
    if (!isSafeRelativeAsset(worker.file)) continue;
    const wasmDistCandidate = path.join(wasmDistDir, worker.file);
    if (existsSync(wasmDistCandidate)) {
      map.set(worker.file, {
        filePath: wasmDistCandidate,
        contentType: "text/javascript; charset=utf-8",
      });
      continue;
    }
    const pkgEntry = workerPackages?.[format as keyof typeof workerPackages];
    if (pkgEntry) {
      try {
        const resolvedWorker = req.resolve(pkgEntry.exportPath);
        if (existsSync(resolvedWorker)) {
          map.set(worker.file, {
            filePath: resolvedWorker,
            contentType: "text/javascript; charset=utf-8",
          });
        }
      } catch {
        /* Skip unavailable optional worker package. */
      }
    }
  }
  return map;
}

function sendJson(
  response: ServerResponse,
  status: number,
  body: unknown,
): void {
  const payload = JSON.stringify(body);
  response.writeHead(status, {
    "content-type": "application/json; charset=utf-8",
    "cache-control": "no-store",
  });
  response.end(payload);
}

function admitRequest(
  request: IncomingMessage,
  response: ServerResponse,
  peer: DshWebPeer | undefined,
  connection: DshConnectionTrust | undefined,
): boolean {
  if (peer !== undefined) {
    if (peer.principal?.kind === "owner") return true;
    sendJson(response, 403, {
      ok: false,
      code: "FORBIDDEN",
      message: "Owner principal is required",
    });
    return false;
  }
  if (typeof connection?.requestRejection === "function") {
    const status = connection.requestRejection(request);
    if (status !== undefined) {
      sendJson(response, status, {
        ok: false,
        code: status === 401 ? "UNAUTHORIZED" : "FORBIDDEN",
        message: "DSH authentication required",
      });
      return false;
    }
    return true;
  }
  const remote = request.socket?.remoteAddress ?? "";
  if (LOOPBACK_IPS.has(remote)) return true;
  sendJson(response, 403, {
    ok: false,
    code: "FORBIDDEN",
    message: "Loopback access required",
  });
  return false;
}

function extractApiSubpath(pathname: string): string {
  const idx = pathname.indexOf(WASMOFFICE_API_PREFIX);
  if (idx >= 0) {
    return pathname.slice(idx + WASMOFFICE_API_PREFIX.length) || "/";
  }
  return pathname;
}

function writeSseEvent(response: ServerResponse, event: LiveSseEvent): void {
  if (response.destroyed || response.writableEnded) return;
  response.write(`event: ${event.type}\ndata: ${JSON.stringify(event)}\n\n`);
}

/**
 * Create the `/wasmoffice-api` HTTP/SSE/asset handler behind DSH's admission fence.
 */
export function createWasmOfficeWebHandler(
  options: WasmOfficeWebRouterOptions,
) {
  const assetAllowlist = buildAssetAllowlist();
  const fontRouteState = createDshFontRouteState();
  const fontRouteCtx = {
    provider: options.fontProvider,
    limits: {
      ...DEFAULT_DSH_FONT_ROUTE_LIMITS,
      ...options.fontLimits,
    },
    resolveWorkspaceRoot: options.resolveWorkspaceRoot,
    isSessionActive: options.isFontSessionActive,
    sendJson,
  };

  return async (
    request: IncomingMessage,
    response: ServerResponse,
    peer?: DshWebPeer,
  ): Promise<void> => {
    const method = (request.method ?? "GET").toUpperCase();
    const url = new URL(request.url ?? "/", "http://localhost");
    const subPath = extractApiSubpath(url.pathname);

    if (
      await handleDshFontRoute(
        method,
        subPath,
        url,
        response,
        peer,
        fontRouteCtx,
        fontRouteState,
      )
    ) {
      return;
    }

    if (!admitRequest(request, response, peer, options.connection)) {
      return;
    }

    if (method === "GET" && subPath === "/health") {
      sendJson(response, 200, {
        ok: true,
        formats: WASMOFFICE_SUPPORTED_EXTENSIONS,
      });
      return;
    }

    if (method === "GET" && subPath === "/state") {
      const sessionId = url.searchParams.get("sessionId")?.trim();
      if (!sessionId) {
        sendJson(response, 400, {
          ok: false,
          code: "INVALID_INPUT",
          message: "sessionId query parameter is required",
        });
        return;
      }
      sendJson(response, 200, options.liveHub.getSnapshot(sessionId));
      return;
    }

    if (method === "GET" && subPath === "/events") {
      const sessionId = url.searchParams.get("sessionId")?.trim();
      if (!sessionId) {
        sendJson(response, 400, {
          ok: false,
          code: "INVALID_INPUT",
          message: "sessionId query parameter is required",
        });
        return;
      }
      response.writeHead(200, {
        "content-type": "text/event-stream; charset=utf-8",
        "cache-control": "no-cache, no-transform",
        connection: "keep-alive",
        "x-accel-buffering": "no",
      });
      writeSseEvent(response, {
        type: "snapshot",
        snapshot: options.liveHub.getSnapshot(sessionId),
      });
      const unsubscribe = options.liveHub.subscribe(sessionId, (event) => {
        writeSseEvent(response, event);
      });
      const heartbeat = setInterval(() => {
        if (!response.destroyed && !response.writableEnded) {
          response.write(`: ping ${Date.now()}\n\n`);
        }
      }, SSE_HEARTBEAT_MS);
      heartbeat.unref?.();
      let cleaned = false;
      const cleanup = (): void => {
        if (cleaned) return;
        cleaned = true;
        clearInterval(heartbeat);
        unsubscribe();
      };
      request.on("close", cleanup);
      response.on("close", cleanup);
      return;
    }

    if (method === "GET" && subPath === "/document") {
      const sessionId = url.searchParams.get("sessionId")?.trim();
      const key = url.searchParams.get("key")?.trim() || undefined;
      const relPath = url.searchParams.get("path")?.trim() || undefined;
      if (!sessionId) {
        sendJson(response, 400, {
          ok: false,
          code: "INVALID_INPUT",
          message: "sessionId query parameter is required",
        });
        return;
      }
      try {
        const workspaceRoot = await options.resolveWorkspaceRoot(sessionId);
        const doc = await options.liveHub.readDocumentBytes(
          sessionId,
          workspaceRoot,
          { key, path: relPath },
        );
        response.writeHead(200, {
          "content-type": "application/octet-stream",
          "cache-control": "no-store",
          "content-length": String(doc.bytes.byteLength),
          "x-wasmoffice-format": doc.format,
          "x-wasmoffice-name": encodeURIComponent(doc.name),
          "x-wasmoffice-revision": String(doc.revision),
        });
        response.end(doc.bytes);
      } catch (error) {
        const code =
          error instanceof AgentError ? error.code : "INTERNAL_ERROR";
        const status =
          code === "FORBIDDEN" ? 403 : code === "INVALID_INPUT" ? 400 : 500;
        sendJson(response, status, {
          ok: false,
          code,
          message: error instanceof Error ? error.message : String(error),
        });
      }
      return;
    }

    if (method === "PUT" && subPath === "/document") {
      const sessionId = url.searchParams.get("sessionId")?.trim();
      const key = url.searchParams.get("key")?.trim() || undefined;
      const relPath = url.searchParams.get("path")?.trim() || undefined;
      if (!sessionId) {
        sendJson(response, 400, {
          ok: false,
          code: "INVALID_INPUT",
          message: "sessionId query parameter is required",
        });
        return;
      }
      try {
        const bytes = await readRequestBody(request, MAX_SAVE_BODY_BYTES);
        const workspaceRoot = await options.resolveWorkspaceRoot(sessionId);
        const saved = await options.liveHub.writeDocumentBytes(
          sessionId,
          workspaceRoot,
          { key, path: relPath },
          bytes,
        );
        sendJson(response, 200, { ok: true, ...saved });
      } catch (error) {
        const code =
          error instanceof AgentError ? error.code : "INTERNAL_ERROR";
        const status =
          code === "FORBIDDEN"
            ? 403
            : code === "INVALID_INPUT"
              ? 400
              : code === "BUDGET_EXCEEDED"
                ? 413
                : 500;
        sendJson(response, status, {
          ok: false,
          code,
          message: error instanceof Error ? error.message : String(error),
        });
      }
      return;
    }

    if (method === "GET" && subPath.startsWith("/assets/")) {
      const rawRel = subPath.slice("/assets/".length);
      let decoded: string;
      try {
        decoded = decodeURIComponent(rawRel);
      } catch {
        sendJson(response, 400, {
          ok: false,
          code: "INVALID_INPUT",
          message: "Malformed asset path encoding",
        });
        return;
      }
      const entry = assetAllowlist.get(decoded);
      if (!entry) {
        sendJson(response, 404, {
          ok: false,
          code: "NOT_FOUND",
          message: "Asset not found",
        });
        return;
      }
      const bytes = await readFile(entry.filePath);
      response.writeHead(200, {
        "content-type": entry.contentType,
        "cache-control": "public, max-age=3600",
        "content-length": String(bytes.byteLength),
      });
      response.end(bytes);
      return;
    }

    sendJson(response, 404, {
      ok: false,
      code: "NOT_FOUND",
      message: "Unknown wasmoffice API endpoint",
    });
  };
}
