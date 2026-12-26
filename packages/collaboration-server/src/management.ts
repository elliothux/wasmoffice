import { randomUUID } from "node:crypto";
import type { IncomingMessage, ServerResponse } from "node:http";
import { CollaborationError } from "./protocol.js";
import type { StorageAdapter, VersionRecord } from "./storage-types.js";

export interface SanitizedLogEvent {
  readonly level: "info" | "warn" | "error";
  readonly event: string;
  readonly code?: string | undefined;
  readonly tenantId?: string | undefined;
  readonly documentId?: string | undefined;
  readonly generation?: string | undefined;
  readonly txId?: string | undefined;
  readonly retryable?: boolean | undefined;
  readonly detail?: string | undefined;
}

export interface SanitizedLogger {
  log(entry: SanitizedLogEvent): void;
}

export function createJsonLogger(
  stream: NodeJS.WritableStream = process.stdout,
): SanitizedLogger {
  return {
    log(entry: SanitizedLogEvent): void {
      const safe: Record<string, string | boolean> = {
        ts: new Date().toISOString(),
        level: entry.level,
        event: entry.event,
      };
      if (entry.code !== undefined) safe.code = entry.code;
      if (entry.tenantId !== undefined) safe.tenantId = entry.tenantId;
      if (entry.documentId !== undefined) safe.documentId = entry.documentId;
      if (entry.generation !== undefined) safe.generation = entry.generation;
      if (entry.txId !== undefined) safe.txId = entry.txId;
      if (entry.retryable !== undefined) safe.retryable = entry.retryable;
      if (entry.detail !== undefined) safe.detail = entry.detail;
      stream.write(`${JSON.stringify(safe)}\n`);
    },
  };
}

export interface ServerMetricsSnapshot {
  readonly uptimeSeconds: number;
  readonly draining: boolean;
  readonly activeRooms: number;
  readonly activeConnections: number;
  readonly totalTransactionsAccepted: number;
  readonly totalTransactionsRejected: number;
  readonly totalTransactionsDeduped: number;
  readonly totalSavesCompleted: number;
  readonly totalSavesFailed: number;
  readonly totalCompactions: number;
  readonly totalRestores: number;
  readonly totalAuthFailures: number;
  readonly totalSlowConsumerDisconnects: number;
}

export function formatMetricsPrometheus(
  metrics: ServerMetricsSnapshot,
): string {
  const lines = [
    "# HELP wasmoffice_collab_uptime_seconds Server uptime in seconds.",
    "# TYPE wasmoffice_collab_uptime_seconds gauge",
    `wasmoffice_collab_uptime_seconds ${metrics.uptimeSeconds.toFixed(3)}`,
    "# HELP wasmoffice_collab_draining Whether server is draining (1=draining).",
    "# TYPE wasmoffice_collab_draining gauge",
    `wasmoffice_collab_draining ${metrics.draining ? 1 : 0}`,
    "# HELP wasmoffice_collab_active_rooms Active room count.",
    "# TYPE wasmoffice_collab_active_rooms gauge",
    `wasmoffice_collab_active_rooms ${metrics.activeRooms}`,
    "# HELP wasmoffice_collab_active_connections Active WebSocket connection count.",
    "# TYPE wasmoffice_collab_active_connections gauge",
    `wasmoffice_collab_active_connections ${metrics.activeConnections}`,
    "# HELP wasmoffice_collab_tx_accepted_total Accepted transactions.",
    "# TYPE wasmoffice_collab_tx_accepted_total counter",
    `wasmoffice_collab_tx_accepted_total ${metrics.totalTransactionsAccepted}`,
    "# HELP wasmoffice_collab_tx_rejected_total Rejected transactions.",
    "# TYPE wasmoffice_collab_tx_rejected_total counter",
    `wasmoffice_collab_tx_rejected_total ${metrics.totalTransactionsRejected}`,
    "# HELP wasmoffice_collab_tx_deduped_total Deduplicated transaction retries.",
    "# TYPE wasmoffice_collab_tx_deduped_total counter",
    `wasmoffice_collab_tx_deduped_total ${metrics.totalTransactionsDeduped}`,
    "# HELP wasmoffice_collab_saves_completed_total Completed document saves.",
    "# TYPE wasmoffice_collab_saves_completed_total counter",
    `wasmoffice_collab_saves_completed_total ${metrics.totalSavesCompleted}`,
    "# HELP wasmoffice_collab_saves_failed_total Failed document saves.",
    "# TYPE wasmoffice_collab_saves_failed_total counter",
    `wasmoffice_collab_saves_failed_total ${metrics.totalSavesFailed}`,
    "# HELP wasmoffice_collab_compactions_total Completed compactions.",
    "# TYPE wasmoffice_collab_compactions_total counter",
    `wasmoffice_collab_compactions_total ${metrics.totalCompactions}`,
    "# HELP wasmoffice_collab_restores_total Completed version restores.",
    "# TYPE wasmoffice_collab_restores_total counter",
    `wasmoffice_collab_restores_total ${metrics.totalRestores}`,
    "# HELP wasmoffice_collab_auth_failures_total Authentication/authorization failures.",
    "# TYPE wasmoffice_collab_auth_failures_total counter",
    `wasmoffice_collab_auth_failures_total ${metrics.totalAuthFailures}`,
    "# HELP wasmoffice_collab_slow_consumer_disconnects_total Slow consumer disconnects.",
    "# TYPE wasmoffice_collab_slow_consumer_disconnects_total counter",
    `wasmoffice_collab_slow_consumer_disconnects_total ${metrics.totalSlowConsumerDisconnects}`,
  ];
  return `${lines.join("\n")}\n`;
}

export interface ListVersionsRequest {
  readonly tenantId: string;
  readonly documentId: string;
  readonly cursor?: string | undefined;
  readonly limit?: number | undefined;
  readonly signal?: AbortSignal | undefined;
}

export interface PreviewRestoreRequest {
  readonly tenantId: string;
  readonly documentId: string;
  readonly versionId: string;
  readonly signal?: AbortSignal | undefined;
}

export interface RestorePlan {
  readonly id: string;
  readonly tenantId: string;
  readonly documentId: string;
  readonly versionId: string;
  readonly targetDigest: string;
  readonly targetSavedSeq: bigint;
  readonly currentGeneration: bigint;
  readonly currentVersion: string;
  readonly head: bigint;
  readonly expiresAtMs: number;
  readonly diffSummary: {
    readonly currentVersion: string;
    readonly targetVersion: string;
    readonly headSeq: string;
    readonly targetSavedSeq: string;
    readonly generationBump: string;
  };
}

export interface RestoreVersionRequest {
  readonly planId: string;
  readonly expectedHead: bigint;
  readonly requestId: string;
  readonly signal?: AbortSignal | undefined;
}

export interface RestoreVersionResult {
  readonly requestId: string;
  readonly tenantId: string;
  readonly documentId: string;
  readonly previousGeneration: bigint;
  readonly newGeneration: bigint;
  readonly restoredVersionId: string;
  readonly head: bigint;
  readonly alreadyApplied: boolean;
}

export interface CheckpointRequest {
  readonly tenantId: string;
  readonly documentId: string;
  readonly generation: bigint;
  readonly signal?: AbortSignal | undefined;
}

export interface HttpEndpointsOptions {
  readonly isDraining: () => boolean;
  readonly isReady: () => boolean | Promise<boolean>;
  readonly triggerDrain: () => void | Promise<void>;
  readonly getMetrics: () => ServerMetricsSnapshot;
  readonly authorizeManagement?:
    ((request: IncomingMessage) => boolean | Promise<boolean>) | undefined;
}

export function createHttpEndpointHandler(
  options: HttpEndpointsOptions,
): (request: IncomingMessage, response: ServerResponse) => Promise<void> {
  const sendJson = (
    res: ServerResponse,
    status: number,
    body: Record<string, unknown>,
  ): void => {
    const payload = JSON.stringify(body);
    res.writeHead(status, {
      "Content-Type": "application/json; charset=utf-8",
      "Cache-Control": "no-store",
      "Content-Length": Buffer.byteLength(payload),
    });
    res.end(payload);
  };

  return async (req: IncomingMessage, res: ServerResponse): Promise<void> => {
    const hostHeader = req.headers.host ?? "localhost";
    const parsedUrl = new URL(req.url ?? "/", `http://${hostHeader}`);
    const pathname = parsedUrl.pathname;
    const method = req.method ?? "GET";

    if (pathname === "/healthz" && method === "GET") {
      sendJson(res, 200, { status: "ok" });
      return;
    }

    if (pathname === "/readyz" && method === "GET") {
      const draining = options.isDraining();
      if (draining) {
        sendJson(res, 503, { status: "draining" });
        return;
      }
      let ready = false;
      try {
        ready = await options.isReady();
      } catch {
        ready = false;
      }
      sendJson(res, ready ? 200 : 503, {
        status: ready ? "ready" : "unavailable",
      });
      return;
    }

    if (pathname === "/drain" && method === "POST") {
      if (options.authorizeManagement) {
        let allowed = false;
        try {
          allowed = await options.authorizeManagement(req);
        } catch {
          allowed = false;
        }
        if (!allowed) {
          sendJson(res, 403, { error: "forbidden" });
          return;
        }
      }
      await options.triggerDrain();
      sendJson(res, 200, { status: "draining" });
      return;
    }

    if (pathname === "/metrics" && method === "GET") {
      if (options.authorizeManagement) {
        let allowed = false;
        try {
          allowed = await options.authorizeManagement(req);
        } catch {
          allowed = false;
        }
        if (!allowed) {
          sendJson(res, 403, { error: "forbidden" });
          return;
        }
      }
      const metrics = options.getMetrics();
      const format = parsedUrl.searchParams.get("format");
      const accept =
        typeof req.headers.accept === "string" ? req.headers.accept : "";
      if (format === "prometheus" || accept.includes("text/plain")) {
        const text = formatMetricsPrometheus(metrics);
        res.writeHead(200, {
          "Content-Type": "text/plain; version=0.0.4; charset=utf-8",
          "Cache-Control": "no-store",
          "Content-Length": Buffer.byteLength(text),
        });
        res.end(text);
        return;
      }
      sendJson(res, 200, { ...metrics });
      return;
    }

    sendJson(res, 404, { error: "not-found" });
  };
}

export interface RestoreManagerOptions {
  readonly storage: StorageAdapter;
  readonly planTtlMs?: number | undefined;
  readonly acquireFence: (
    tenantId: string,
    documentId: string,
    signal?: AbortSignal,
  ) => Promise<bigint>;
  readonly onGenerationChanged: (
    tenantId: string,
    documentId: string,
    previousGeneration: bigint,
    newGeneration: bigint,
  ) => Promise<void>;
  readonly onRestoreCompleted?: (() => void) | undefined;
  readonly now?: (() => number) | undefined;
}

export class RestoreManager {
  private readonly storage: StorageAdapter;
  private readonly planTtlMs: number;
  private readonly acquireFence: RestoreManagerOptions["acquireFence"];
  private readonly onGenerationChanged: RestoreManagerOptions["onGenerationChanged"];
  private readonly onRestoreCompleted: (() => void) | undefined;
  private readonly now: () => number;

  private readonly plans = new Map<string, RestorePlan>();
  private readonly completedRequests = new Map<string, RestoreVersionResult>();

  constructor(options: RestoreManagerOptions) {
    this.storage = options.storage;
    this.planTtlMs = options.planTtlMs ?? 5 * 60 * 1000;
    this.acquireFence = options.acquireFence;
    this.onGenerationChanged = options.onGenerationChanged;
    this.onRestoreCompleted = options.onRestoreCompleted;
    this.now = options.now ?? (() => Date.now());
  }

  async listVersions(input: ListVersionsRequest): Promise<{
    versions: readonly VersionRecord[];
    nextCursor: string | null;
  }> {
    return this.storage.listVersions({
      tenantId: input.tenantId,
      documentId: input.documentId,
      cursor: input.cursor,
      limit: input.limit,
      signal: input.signal,
    });
  }

  async previewRestore(input: PreviewRestoreRequest): Promise<RestorePlan> {
    const meta = await this.storage.getRoomMeta({
      tenantId: input.tenantId,
      documentId: input.documentId,
      signal: input.signal,
    });
    if (!meta) {
      throw new CollaborationError(
        "conflict",
        `Room not found: ${input.documentId}`,
      );
    }
    const doc = await this.storage.loadDocument({
      tenantId: input.tenantId,
      documentId: input.documentId,
      generation: meta.generation,
      version: input.versionId,
      signal: input.signal,
    });

    const plan: RestorePlan = {
      id: `plan-${randomUUID()}`,
      tenantId: input.tenantId,
      documentId: input.documentId,
      versionId: doc.version,
      targetDigest: doc.source.digest,
      targetSavedSeq: doc.savedSeq,
      currentGeneration: meta.generation,
      currentVersion: meta.currentVersion,
      head: meta.headSeq,
      expiresAtMs: this.now() + this.planTtlMs,
      diffSummary: {
        currentVersion: meta.currentVersion,
        targetVersion: doc.version,
        headSeq: meta.headSeq.toString(10),
        targetSavedSeq: doc.savedSeq.toString(10),
        generationBump: `${meta.generation.toString(10)}->${(meta.generation + 1n).toString(10)}`,
      },
    };
    this.plans.set(plan.id, plan);
    return plan;
  }

  async restoreVersion(
    input: RestoreVersionRequest,
  ): Promise<RestoreVersionResult> {
    const cached = this.completedRequests.get(input.requestId);
    if (cached) {
      return { ...cached, alreadyApplied: true };
    }

    const plan = this.plans.get(input.planId);
    if (!plan) {
      throw new CollaborationError(
        "conflict",
        `Restore plan not found: ${input.planId}`,
      );
    }
    if (plan.expiresAtMs <= this.now()) {
      this.plans.delete(input.planId);
      throw new CollaborationError(
        "conflict",
        `Restore plan expired: ${input.planId}`,
      );
    }
    if (plan.head !== input.expectedHead) {
      throw new CollaborationError(
        "conflict",
        `Expected head ${input.expectedHead.toString(10)} does not match plan head ${plan.head.toString(10)}`,
      );
    }

    const meta = await this.storage.getRoomMeta({
      tenantId: plan.tenantId,
      documentId: plan.documentId,
      signal: input.signal,
    });
    if (!meta) {
      throw new CollaborationError(
        "conflict",
        `Room not found: ${plan.documentId}`,
      );
    }
    if (
      meta.generation !== plan.currentGeneration ||
      meta.headSeq !== input.expectedHead
    ) {
      throw new CollaborationError(
        "conflict",
        `Room state changed since preview: expected head=${input.expectedHead.toString(10)} gen=${plan.currentGeneration.toString(10)}, actual head=${meta.headSeq.toString(10)} gen=${meta.generation.toString(10)}`,
      );
    }

    const fence = await this.acquireFence(
      plan.tenantId,
      plan.documentId,
      input.signal,
    );

    // Record backup marker of the old generation head before switching generations.
    if (meta.currentVersion) {
      await this.storage.recordVersion({
        tenantId: plan.tenantId,
        documentId: plan.documentId,
        fence,
        signal: input.signal,
        version: {
          versionId: `pre-restore-${meta.generation.toString(10)}-${meta.headSeq.toString(10)}-${input.requestId}`,
          generation: meta.generation,
          savedSeq: meta.headSeq,
          digest: meta.sourceDigest ?? plan.targetDigest,
          createdAtMs: this.now(),
          summary: `backup before restore to ${plan.versionId}`,
          parentVersionId: meta.currentVersion,
        },
      });
    }

    const newGeneration = meta.generation + 1n;
    const switched = await this.storage.setGeneration({
      tenantId: plan.tenantId,
      documentId: plan.documentId,
      expectedGeneration: meta.generation,
      newGeneration,
      versionId: plan.versionId,
      sourceDigest: plan.targetDigest,
      fence,
      requestId: input.requestId,
      signal: input.signal,
    });

    const result: RestoreVersionResult = {
      requestId: input.requestId,
      tenantId: plan.tenantId,
      documentId: plan.documentId,
      previousGeneration: meta.generation,
      newGeneration: switched.generation,
      restoredVersionId: switched.versionId,
      head: switched.headSeq,
      alreadyApplied: switched.alreadyApplied,
    };

    this.completedRequests.set(input.requestId, result);
    if (!switched.alreadyApplied) {
      await this.onGenerationChanged(
        plan.tenantId,
        plan.documentId,
        meta.generation,
        switched.generation,
      );
      this.onRestoreCompleted?.();
    }
    return result;
  }
}
