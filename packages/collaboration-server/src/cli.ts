#!/usr/bin/env node
import { timingSafeEqual } from "node:crypto";
import { realpathSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { checkConfigPermissions, loadConfigFile } from "./config.js";
import type { AuthConfig, ServerConfig } from "./config.js";
import { createJsonLogger } from "./management.js";
import { CollaborationError } from "./protocol.js";
import { createCollaborationServer } from "./server.js";
import type {
  AuthPrincipal,
  AuthorizeAction,
  AuthorizeDecision,
} from "./room-manager.js";
import { createMemoryStorage } from "./storage-memory.js";
import { createSqliteStorage } from "./storage-sqlite.js";
import type { StorageAdapter } from "./storage-types.js";

function parseArgs(argv: readonly string[]): {
  command: string;
  configPath: string;
} {
  const command = argv[0];
  if (command !== "check" && command !== "serve") {
    throw new CollaborationError(
      "unsupported",
      "Usage: wasmoffice-collaboration <check|serve> --config <path>",
    );
  }
  let configPath: string | undefined;
  for (let i = 1; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === "--config" && i + 1 < argv.length) {
      configPath = argv[i + 1];
      i += 1;
    } else if (arg?.startsWith("--config=")) {
      configPath = arg.slice("--config=".length);
    } else {
      throw new CollaborationError(
        "unsupported",
        `Unknown CLI argument: ${String(arg)}`,
      );
    }
  }
  if (!configPath) {
    throw new CollaborationError(
      "unsupported",
      "Missing required --config <path> option",
    );
  }
  return { command, configPath };
}

function createRemoteAuthClient(auth: AuthConfig) {
  const postJson = async (
    path: string,
    body: Record<string, unknown>,
  ): Promise<unknown> => {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), auth.timeoutMs);
    timer.unref();
    try {
      const targetUrl = new URL(path, auth.endpoint);
      const response = await fetch(targetUrl, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(body),
        signal: controller.signal,
      });
      if (!response.ok) {
        throw new CollaborationError(
          "forbidden",
          `Auth endpoint returned HTTP ${response.status}`,
        );
      }
      return (await response.json()) as unknown;
    } catch (cause) {
      if (cause instanceof CollaborationError) throw cause;
      // Fail closed on any auth endpoint outage or timeout.
      throw new CollaborationError("forbidden", "Auth endpoint unreachable", {
        retryable: true,
        cause,
      });
    } finally {
      clearTimeout(timer);
    }
  };

  return {
    async authenticate(input: {
      token: string;
      tenantId?: string;
      documentId?: string;
    }): Promise<AuthPrincipal | null> {
      if (!input.token) return null;
      const result = (await postJson("authenticate", {
        token: input.token,
        ...(input.tenantId !== undefined ? { tenantId: input.tenantId } : {}),
        ...(input.documentId !== undefined
          ? { documentId: input.documentId }
          : {}),
      })) as {
        valid?: boolean;
        actorId?: string;
        tenantId?: string;
        displayName?: string;
        isAgent?: boolean;
      };
      if (
        result.valid !== true ||
        typeof result.actorId !== "string" ||
        typeof result.tenantId !== "string"
      ) {
        return null;
      }
      return {
        actorId: result.actorId,
        tenantId: result.tenantId,
        ...(typeof result.displayName === "string"
          ? { displayName: result.displayName }
          : {}),
        ...(typeof result.isAgent === "boolean"
          ? { isAgent: result.isAgent }
          : {}),
      };
    },

    async authorize(input: {
      principal: AuthPrincipal;
      tenantId: string;
      documentId: string;
      action: AuthorizeAction;
      format?: string | undefined;
    }): Promise<AuthorizeDecision> {
      const result = (await postJson("authorize", {
        actorId: input.principal.actorId,
        tenantId: input.tenantId,
        documentId: input.documentId,
        action: input.action,
        ...(input.format !== undefined ? { format: input.format } : {}),
      })) as {
        allowed?: boolean;
        readOnly?: boolean;
        reason?: string;
      };
      return {
        allowed: result.allowed === true,
        ...(typeof result.readOnly === "boolean"
          ? { readOnly: result.readOnly }
          : {}),
        ...(typeof result.reason === "string" ? { reason: result.reason } : {}),
      };
    },
  };
}

function createStorageFromConfig(config: ServerConfig): StorageAdapter {
  if (config.storage.kind === "sqlite") {
    return createSqliteStorage({
      path: config.storage.path,
      objectsDir: config.storage.objects,
      synchronous: config.storage.synchronous,
    });
  }
  if (config.storage.kind === "memory") {
    return createMemoryStorage();
  }
  throw new CollaborationError(
    "unsupported",
    "storage.kind=postgres-s3 requires embedding via createCollaborationServer() with typed sql/objects clients",
  );
}

function buildManagementAuth(config: ServerConfig) {
  const tokenEnv = config.managementTokenEnv;
  if (!tokenEnv) {
    return undefined;
  }
  const expected = process.env[tokenEnv];
  if (!expected) {
    throw new CollaborationError(
      "unsupported",
      `Configured managementTokenEnv "${tokenEnv}" is not set`,
    );
  }
  const expectedBuf = Buffer.from(expected, "utf8");
  return (req: {
    headers: Record<string, string | string[] | undefined>;
  }): boolean => {
    const authHeader = req.headers.authorization;
    if (typeof authHeader !== "string" || !authHeader.startsWith("Bearer ")) {
      return false;
    }
    const providedBuf = Buffer.from(authHeader.slice("Bearer ".length), "utf8");
    if (providedBuf.byteLength !== expectedBuf.byteLength) {
      return false;
    }
    return timingSafeEqual(providedBuf, expectedBuf);
  };
}

export async function runCli(argv: readonly string[]): Promise<number> {
  const logger = createJsonLogger(process.stdout);
  try {
    const { command, configPath } = parseArgs(argv);
    const config = loadConfigFile(configPath);
    checkConfigPermissions(config);

    if (command === "check") {
      process.stdout.write(
        `${JSON.stringify({
          status: "ok",
          listen: config.listen,
          mode: config.mode,
          storageKind: config.storage.kind,
          maxFrameBytes: config.limits.maxFrameBytes,
          maxPeers: config.limits.maxPeers,
          offlineDays: config.limits.offlineDays,
        })}\n`,
      );
      return 0;
    }

    const storage = createStorageFromConfig(config);
    const authClient = createRemoteAuthClient(config.auth);
    const managementAuth = buildManagementAuth(config);
    const server = createCollaborationServer({
      mode: config.mode,
      wsPath: config.wsPath,
      storage,
      authenticate: (input) =>
        authClient.authenticate({
          token: input.token,
          ...(input.tenantId !== undefined ? { tenantId: input.tenantId } : {}),
          ...(input.documentId !== undefined
            ? { documentId: input.documentId }
            : {}),
        }),
      authorize: authClient.authorize,
      maxFrameBytes: config.limits.maxFrameBytes,
      maxSendQueueBytes: config.limits.maxSendQueueBytes,
      maxPeersPerRoom: config.limits.maxPeers,
      compaction: {
        maxTailBatches: config.limits.compactionTailBatches,
        maxTailBytes: config.limits.compactionTailBytes,
      },
      logger,
      ...(config.allowedOrigins.length > 0
        ? {
            validateOrigin: (origin: string | undefined) =>
              origin !== undefined && config.allowedOrigins.includes(origin),
          }
        : {}),
      ...(managementAuth ? { authorizeManagement: managementAuth } : {}),
    });

    const bound = await server.listen(config.port, config.host);
    logger.log({
      level: "info",
      event: "server-started",
      detail: `${bound.host}:${bound.port}`,
    });

    await new Promise<void>((resolve) => {
      const shutdown = (signalName: string): void => {
        logger.log({
          level: "info",
          event: "shutdown-signal",
          detail: signalName,
        });
        const controller = new AbortController();
        const timer = setTimeout(() => controller.abort(), 15_000);
        timer.unref();
        void server
          .close({ signal: controller.signal })
          .then(async (report) => {
            clearTimeout(timer);
            if (report.incompleteSaves.length > 0) {
              logger.log({
                level: "warn",
                event: "shutdown-incomplete-saves",
                detail: String(report.incompleteSaves.length),
              });
            }
            if (storage.close) {
              await storage.close();
            }
            resolve();
          });
      };
      process.once("SIGINT", () => shutdown("SIGINT"));
      process.once("SIGTERM", () => shutdown("SIGTERM"));
    });
    return 0;
  } catch (err) {
    const code = err instanceof CollaborationError ? err.code : "unsupported";
    const message = err instanceof Error ? err.message : String(err);
    process.stderr.write(
      `${JSON.stringify({ status: "error", code, message })}\n`,
    );
    return 1;
  }
}

export function isCliEntrypoint(
  argv1: string | undefined = typeof process !== "undefined"
    ? process.argv[1]
    : undefined,
  moduleUrl: string = import.meta.url,
): boolean {
  if (typeof argv1 !== "string" || argv1.length === 0) return false;
  try {
    return realpathSync(argv1) === realpathSync(fileURLToPath(moduleUrl));
  } catch {
    return false;
  }
}

if (isCliEntrypoint()) {
  void runCli(process.argv.slice(2)).then((exitCode) => {
    process.exitCode = exitCode;
  });
}
