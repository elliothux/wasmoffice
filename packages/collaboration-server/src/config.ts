import { accessSync, constants, readFileSync, statSync } from "node:fs";
import { dirname, isAbsolute, resolve } from "node:path";
import {
  DEFAULT_COMPACTION_TAIL_BATCHES,
  DEFAULT_COMPACTION_TAIL_BYTES,
  DEFAULT_OFFLINE_DAYS,
} from "./compaction.js";
import {
  CollaborationError,
  DEFAULT_MAX_FRAME_BYTES,
  DEFAULT_MAX_PENDING_BYTES,
} from "./protocol.js";
import type { SqliteSynchronousMode } from "./storage-sqlite.js";

export interface AuthConfig {
  readonly endpoint: string;
  readonly timeoutMs: number;
  readonly allowInsecureHttp: boolean;
}

export type StorageConfig =
  | {
      readonly kind: "sqlite";
      readonly path: string;
      readonly objects: string;
      readonly synchronous: SqliteSynchronousMode;
    }
  | {
      readonly kind: "memory";
    }
  | {
      readonly kind: "postgres-s3";
      readonly keyPrefix?: string | undefined;
      readonly channelPrefix?: string | undefined;
    };

export interface LimitsConfig {
  readonly maxFrameBytes: number;
  readonly maxPeers: number;
  readonly offlineDays: number;
  readonly maxSendQueueBytes: number;
  readonly compactionTailBatches: number;
  readonly compactionTailBytes: number;
}

export interface ServerConfig {
  readonly listen: string;
  readonly host: string;
  readonly port: number;
  readonly mode: "authoritative" | "relay";
  readonly wsPath: string;
  readonly allowedOrigins: readonly string[];
  readonly auth: AuthConfig;
  readonly storage: StorageConfig;
  readonly limits: LimitsConfig;
  readonly managementTokenEnv?: string | undefined;
}

const TOP_KEYS = new Set([
  "listen",
  "mode",
  "wsPath",
  "allowedOrigins",
  "auth",
  "storage",
  "limits",
  "managementTokenEnv",
]);
const AUTH_KEYS = new Set(["endpoint", "timeoutMs", "allowInsecureHttp"]);
const SQLITE_KEYS = new Set(["kind", "path", "objects", "synchronous"]);
const MEMORY_KEYS = new Set(["kind"]);
const PG_KEYS = new Set(["kind", "keyPrefix", "channelPrefix"]);
const LIMIT_KEYS = new Set([
  "maxFrameBytes",
  "maxPeers",
  "offlineDays",
  "maxSendQueueBytes",
  "compactionTailBatches",
  "compactionTailBytes",
]);

function assertRecord(value: unknown, label: string): Record<string, unknown> {
  if (value === null || typeof value !== "object" || Array.isArray(value)) {
    throw new CollaborationError(
      "unsupported",
      `Config ${label} must be an object`,
    );
  }
  return value as Record<string, unknown>;
}

function assertNoUnknownKeys(
  obj: Record<string, unknown>,
  allowed: ReadonlySet<string>,
  label: string,
): void {
  for (const key of Object.keys(obj)) {
    if (!allowed.has(key)) {
      throw new CollaborationError(
        "unsupported",
        `Unknown config key "${label}.${key}"`,
      );
    }
  }
}

function parseListen(listen: unknown): {
  listen: string;
  host: string;
  port: number;
} {
  if (typeof listen !== "string" || listen.trim().length === 0) {
    throw new CollaborationError(
      "unsupported",
      "Config listen must be a non-empty host:port string",
    );
  }
  const trimmed = listen.trim();
  let host: string;
  let portStr: string;
  if (trimmed.startsWith("[")) {
    const closeIdx = trimmed.indexOf("]:");
    if (closeIdx <= 1) {
      throw new CollaborationError(
        "unsupported",
        `Invalid IPv6 listen address: ${trimmed}`,
      );
    }
    host = trimmed.slice(1, closeIdx);
    portStr = trimmed.slice(closeIdx + 2);
  } else {
    const lastColon = trimmed.lastIndexOf(":");
    if (lastColon <= 0 || lastColon === trimmed.length - 1) {
      throw new CollaborationError(
        "unsupported",
        `Invalid listen address (expected host:port): ${trimmed}`,
      );
    }
    host = trimmed.slice(0, lastColon);
    portStr = trimmed.slice(lastColon + 1);
  }
  if (!/^[0-9]+$/.test(portStr)) {
    throw new CollaborationError(
      "unsupported",
      `Invalid listen port: ${portStr}`,
    );
  }
  const port = Number.parseInt(portStr, 10);
  if (!Number.isInteger(port) || port < 0 || port > 65535) {
    throw new CollaborationError(
      "unsupported",
      `Listen port out of range (0..65535): ${port}`,
    );
  }
  return { listen: trimmed, host, port };
}

function isLocalhostHost(hostname: string): boolean {
  return (
    hostname === "localhost" || hostname === "127.0.0.1" || hostname === "::1"
  );
}

function validateSafePath(raw: unknown, label: string): string {
  if (typeof raw !== "string" || raw.trim().length === 0) {
    throw new CollaborationError(
      "unsupported",
      `Config ${label} must be a non-empty path string`,
    );
  }
  if (raw.includes("\0")) {
    throw new CollaborationError(
      "unsupported",
      `Config ${label} must not contain null bytes`,
    );
  }
  const normalized = raw.trim();
  if (!isAbsolute(normalized) && normalized.split("/").includes("..")) {
    throw new CollaborationError(
      "unsupported",
      `Config ${label} must not contain path traversal`,
    );
  }
  return resolve(normalized);
}

function validateAuth(raw: unknown): AuthConfig {
  const obj = assertRecord(raw, "auth");
  assertNoUnknownKeys(obj, AUTH_KEYS, "auth");

  if (typeof obj.endpoint !== "string" || obj.endpoint.trim().length === 0) {
    throw new CollaborationError(
      "unsupported",
      "Config auth.endpoint must be a valid URL string",
    );
  }
  let parsed: URL;
  try {
    parsed = new URL(obj.endpoint.trim());
  } catch {
    throw new CollaborationError(
      "unsupported",
      `Invalid auth.endpoint URL: ${obj.endpoint}`,
    );
  }

  const allowInsecureHttp =
    obj.allowInsecureHttp === undefined
      ? false
      : Boolean(obj.allowInsecureHttp);
  if (
    obj.allowInsecureHttp !== undefined &&
    typeof obj.allowInsecureHttp !== "boolean"
  ) {
    throw new CollaborationError(
      "unsupported",
      "Config auth.allowInsecureHttp must be a boolean",
    );
  }
  if (parsed.protocol === "https:") {
    // OK
  } else if (
    parsed.protocol === "http:" &&
    (allowInsecureHttp || isLocalhostHost(parsed.hostname))
  ) {
    // Allowed only for localhost or explicit opt-in.
  } else {
    throw new CollaborationError(
      "unsupported",
      `Config auth.endpoint must use https:// (got ${parsed.protocol})`,
    );
  }

  const timeoutMs = obj.timeoutMs === undefined ? 5_000 : obj.timeoutMs;
  if (
    typeof timeoutMs !== "number" ||
    !Number.isInteger(timeoutMs) ||
    timeoutMs < 100 ||
    timeoutMs > 60_000
  ) {
    throw new CollaborationError(
      "unsupported",
      "Config auth.timeoutMs must be an integer in [100, 60000]",
    );
  }

  return {
    endpoint: parsed.toString(),
    timeoutMs,
    allowInsecureHttp,
  };
}

function validateStorage(raw: unknown): StorageConfig {
  const obj = assertRecord(raw, "storage");
  const kind = obj.kind;
  if (kind === "sqlite") {
    assertNoUnknownKeys(obj, SQLITE_KEYS, "storage");
    const dbPath = validateSafePath(obj.path, "storage.path");
    const objects = validateSafePath(obj.objects, "storage.objects");
    const rawSync = obj.synchronous ?? "FULL";
    if (
      rawSync !== "FULL" &&
      rawSync !== "NORMAL" &&
      rawSync !== "EXTRA" &&
      rawSync !== "OFF"
    ) {
      throw new CollaborationError(
        "unsupported",
        `Invalid storage.synchronous: ${String(rawSync)}`,
      );
    }
    return { kind: "sqlite", path: dbPath, objects, synchronous: rawSync };
  }
  if (kind === "memory") {
    assertNoUnknownKeys(obj, MEMORY_KEYS, "storage");
    return { kind: "memory" };
  }
  if (kind === "postgres-s3") {
    assertNoUnknownKeys(obj, PG_KEYS, "storage");
    if (obj.keyPrefix !== undefined && typeof obj.keyPrefix !== "string") {
      throw new CollaborationError(
        "unsupported",
        "Config storage.keyPrefix must be a string",
      );
    }
    if (
      obj.channelPrefix !== undefined &&
      typeof obj.channelPrefix !== "string"
    ) {
      throw new CollaborationError(
        "unsupported",
        "Config storage.channelPrefix must be a string",
      );
    }
    return {
      kind: "postgres-s3",
      ...(obj.keyPrefix !== undefined ? { keyPrefix: obj.keyPrefix } : {}),
      ...(obj.channelPrefix !== undefined
        ? { channelPrefix: obj.channelPrefix }
        : {}),
    };
  }
  throw new CollaborationError(
    "unsupported",
    `Unsupported storage.kind: ${String(kind)}`,
  );
}

function validateLimits(raw: unknown): LimitsConfig {
  const obj = raw === undefined ? {} : assertRecord(raw, "limits");
  assertNoUnknownKeys(obj, LIMIT_KEYS, "limits");

  const readInt = (
    key: string,
    fallback: number,
    min: number,
    max: number,
  ): number => {
    const val = obj[key];
    if (val === undefined) return fallback;
    if (
      typeof val !== "number" ||
      !Number.isInteger(val) ||
      val < min ||
      val > max
    ) {
      throw new CollaborationError(
        "unsupported",
        `Config limits.${key} must be an integer in [${min}, ${max}]`,
      );
    }
    return val;
  };

  return {
    maxFrameBytes: readInt(
      "maxFrameBytes",
      DEFAULT_MAX_FRAME_BYTES,
      4_096,
      16 * 1024 * 1024,
    ),
    maxPeers: readInt("maxPeers", 100, 1, 10_000),
    offlineDays: readInt("offlineDays", DEFAULT_OFFLINE_DAYS, 1, 365),
    maxSendQueueBytes: readInt(
      "maxSendQueueBytes",
      DEFAULT_MAX_PENDING_BYTES,
      64 * 1024,
      128 * 1024 * 1024,
    ),
    compactionTailBatches: readInt(
      "compactionTailBatches",
      DEFAULT_COMPACTION_TAIL_BATCHES,
      1,
      1_000_000,
    ),
    compactionTailBytes: readInt(
      "compactionTailBytes",
      DEFAULT_COMPACTION_TAIL_BYTES,
      1_024,
      1024 * 1024 * 1024,
    ),
  };
}

export function validateConfig(raw: unknown): ServerConfig {
  const obj = assertRecord(raw, "root");
  assertNoUnknownKeys(obj, TOP_KEYS, "root");

  const { listen, host, port } = parseListen(obj.listen);

  const mode = obj.mode ?? "authoritative";
  if (mode !== "authoritative" && mode !== "relay") {
    throw new CollaborationError(
      "unsupported",
      `Config mode must be "authoritative" or "relay"`,
    );
  }

  const wsPath = obj.wsPath ?? "/collaboration";
  if (typeof wsPath !== "string" || !wsPath.startsWith("/")) {
    throw new CollaborationError(
      "unsupported",
      "Config wsPath must be a string starting with '/'",
    );
  }

  let allowedOrigins: string[] = [];
  if (obj.allowedOrigins !== undefined) {
    if (
      !Array.isArray(obj.allowedOrigins) ||
      !obj.allowedOrigins.every(
        (item) => typeof item === "string" && item.length > 0,
      )
    ) {
      throw new CollaborationError(
        "unsupported",
        "Config allowedOrigins must be an array of non-empty strings",
      );
    }
    allowedOrigins = [...obj.allowedOrigins];
  }

  if (
    obj.managementTokenEnv !== undefined &&
    typeof obj.managementTokenEnv !== "string"
  ) {
    throw new CollaborationError(
      "unsupported",
      "Config managementTokenEnv must be a string",
    );
  }

  return {
    listen,
    host,
    port,
    mode,
    wsPath,
    allowedOrigins,
    auth: validateAuth(obj.auth),
    storage: validateStorage(obj.storage),
    limits: validateLimits(obj.limits),
    ...(obj.managementTokenEnv !== undefined
      ? { managementTokenEnv: obj.managementTokenEnv }
      : {}),
  };
}

export function checkConfigPermissions(config: ServerConfig): void {
  if (config.storage.kind === "sqlite") {
    const dbParent = dirname(config.storage.path);
    try {
      accessSync(dbParent, constants.W_OK | constants.R_OK);
    } catch (cause) {
      throw new CollaborationError(
        "storage-unavailable",
        `SQLite parent directory is not readable/writable: ${dbParent}`,
        { retryable: false, cause },
      );
    }
    try {
      const objStat = statSync(config.storage.objects);
      if (!objStat.isDirectory()) {
        throw new CollaborationError(
          "unsupported",
          `storage.objects is not a directory: ${config.storage.objects}`,
        );
      }
      accessSync(config.storage.objects, constants.W_OK | constants.R_OK);
    } catch (cause) {
      if (cause instanceof CollaborationError) {
        throw cause;
      }
      const objParent = dirname(config.storage.objects);
      try {
        accessSync(objParent, constants.W_OK | constants.R_OK);
      } catch (inner) {
        throw new CollaborationError(
          "storage-unavailable",
          `Object storage directory is not readable/writable: ${config.storage.objects}`,
          { retryable: false, cause: inner },
        );
      }
    }
  }
}

export function loadConfigFile(configPath: string): ServerConfig {
  const resolvedPath = resolve(configPath);
  const rawText = readFileSync(resolvedPath, "utf8");
  let parsed: unknown;
  try {
    parsed = JSON.parse(rawText);
  } catch (cause) {
    throw new CollaborationError(
      "unsupported",
      `Invalid JSON in config file: ${resolvedPath}`,
      {
        cause,
      },
    );
  }
  return validateConfig(parsed);
}
