import { dirname, join } from "node:path";
import {
  createCollaborationServer,
  createMemoryStorage,
  createSqliteStorage,
  readAllSource,
  type AuthorizeAction,
  type CollaborationServer,
  type StorageAdapter,
} from "@wasmoffice/collaboration-server";
import {
  createCollaborationSeed,
  openCollaborationReplica,
  Xlsx,
  type CollaborationCapability,
} from "@wasmoffice/node";

export interface DemoPrincipalToken {
  readonly actorId: string;
  readonly tenantId: string;
  readonly displayName: string;
  readonly isAgent: boolean;
  readonly capabilities: readonly CollaborationCapability[];
}

export const DEMO_TENANT_ID = "demo-tenant";
export const DEMO_DOCUMENT_ID = "budget-2027";
export const DEMO_TOKENS: Readonly<Record<string, DemoPrincipalToken>> = {
  "alice-token": {
    actorId: "alice",
    tenantId: DEMO_TENANT_ID,
    displayName: "Alice",
    isAgent: false,
    capabilities: ["read", "comment", "edit", "save", "export"],
  },
  "agent-token": {
    actorId: "budget-agent",
    tenantId: DEMO_TENANT_ID,
    displayName: "Budget Agent",
    isAgent: true,
    capabilities: ["read", "comment", "edit", "export"],
  },
};

export interface StartedDemoServer {
  readonly server: CollaborationServer;
  readonly storage: StorageAdapter;
  readonly wsUrl: string;
  readonly port: number;
  readonly sheetId: string;
  close(): Promise<void>;
}

async function createInitialWorkbook(): Promise<{
  readonly bytes: Uint8Array;
  readonly sheetId: string;
}> {
  const wb = await Xlsx.create();
  try {
    const sheets = await wb.sheets();
    const first = sheets[0];
    if (!first) {
      throw new Error("Created workbook has no initial sheet");
    }
    await wb.setCell(first.id, "A1", "Item A");
    await wb.setCell(first.id, "B1", "Item B");
    await wb.setCell(first.id, "C1", "Total");
    return {
      bytes: await wb.saveBytes(),
      sheetId: first.id,
    };
  } finally {
    await wb.close();
  }
}

export async function startCollaborationDemoServer(options?: {
  readonly port?: number | undefined;
  readonly host?: string | undefined;
  readonly dbPath?: string | undefined;
  readonly objectsDir?: string | undefined;
}): Promise<StartedDemoServer> {
  const host = options?.host ?? "127.0.0.1";
  const port = options?.port ?? 0;
  const { bytes: initialBytes, sheetId } = await createInitialWorkbook();

  let storage: StorageAdapter;
  let closeStorage: (() => void) | undefined;
  if (options?.dbPath) {
    const sqlite = createSqliteStorage({
      path: options.dbPath,
      objectsDir:
        options.objectsDir ?? join(dirname(options.dbPath), "objects"),
    });
    await sqlite.seedDocument({
      tenantId: DEMO_TENANT_ID,
      documentId: DEMO_DOCUMENT_ID,
      version: "v0",
      bytes: initialBytes,
      format: "xlsx",
    });
    storage = sqlite;
    closeStorage = () => sqlite.close();
  } else {
    const memory = createMemoryStorage();
    await memory.seedDocument({
      tenantId: DEMO_TENANT_ID,
      documentId: DEMO_DOCUMENT_ID,
      version: "v0",
      bytes: initialBytes,
      format: "xlsx",
    });
    storage = memory;
  }

  const server = createCollaborationServer({
    mode: "authoritative",
    storage,
    authenticate: ({ token }) => {
      const entry = DEMO_TOKENS[token];
      if (!entry) return null;
      return {
        actorId: entry.actorId,
        tenantId: entry.tenantId,
        displayName: entry.displayName,
        isAgent: entry.isAgent,
      };
    },
    authorize: ({ principal, tenantId, documentId, action }) => {
      if (tenantId !== DEMO_TENANT_ID || documentId !== DEMO_DOCUMENT_ID) {
        return { allowed: false, reason: "Unknown room" };
      }
      const match = Object.values(DEMO_TOKENS).find(
        (entry) => entry.actorId === principal.actorId,
      );
      if (!match) {
        return { allowed: false, reason: "Unknown actor" };
      }
      const allowed = match.capabilities.includes(action as AuthorizeAction);
      return {
        allowed,
        readOnly: !match.capabilities.includes("edit"),
        capabilities: [...match.capabilities],
        ...(allowed ? {} : { reason: `Missing capability "${action}"` }),
      };
    },
    createSeed: async ({ scope, document, signal }) => {
      const baseBytes = await readAllSource(document.source);
      const seed = await createCollaborationSeed(baseBytes, {
        generation: scope.generation.toString(10),
        format: "xlsx",
        ...(signal !== undefined ? { signal } : {}),
      });
      return seed.snapshotBytes;
    },
    validateUpdate: async ({
      scope,
      principal,
      replicaId,
      payload,
      signal,
    }) => {
      const doc = await storage.loadDocument(scope);
      const baseBytes = await readAllSource(doc.source);
      const seed = await createCollaborationSeed(baseBytes, {
        generation: scope.generation.toString(10),
        format: "xlsx",
        ...(signal !== undefined ? { signal } : {}),
      });
      const match = Object.values(DEMO_TOKENS).find(
        (entry) => entry.actorId === principal.actorId,
      );
      const replica = await openCollaborationReplica(baseBytes, {
        seed,
        replicaId,
        actorId: principal.actorId,
        capabilities: match?.capabilities ?? ["read"],
        ...(signal !== undefined ? { signal } : {}),
      });
      try {
        const candidate = await replica.prepare(payload, {
          grant: {
            actorId: principal.actorId,
            replicaId,
            generation: scope.generation.toString(10),
            capabilities: match?.capabilities ?? ["read"],
          },
          ...(signal !== undefined ? { signal } : {}),
        });
        await replica.discard(candidate.id);
        return { accepted: true };
      } catch (error) {
        return {
          accepted: false,
          code: "conflict",
          reason: error instanceof Error ? error.message : String(error),
        };
      } finally {
        await replica.close();
      }
    },
    exportSave: async ({ scope, baseDocument, throughSeq, signal }) => {
      const baseBytes = await readAllSource(baseDocument.source);
      const seed = await createCollaborationSeed(baseBytes, {
        generation: scope.generation.toString(10),
        format: "xlsx",
        ...(signal !== undefined ? { signal } : {}),
      });
      const replica = await openCollaborationReplica(baseBytes, {
        seed,
        replicaId: "server-export",
        actorId: "server",
        ...(signal !== undefined ? { signal } : {}),
      });
      try {
        let cursor = 0n;
        while (cursor < throughSeq) {
          const page = await storage.loadUpdates({
            tenantId: scope.tenantId,
            documentId: scope.documentId,
            generation: scope.generation,
            after: cursor,
            through: throughSeq,
            limit: 128,
            signal,
          });
          if (page.entries.length === 0) break;
          for (const entry of page.entries) {
            await replica.applyRemote(
              entry.payload,
              signal !== undefined ? { signal } : undefined,
            );
            cursor = entry.serverSeq;
          }
        }
        return await replica.exportFile({
          through: throughSeq,
          ...(signal !== undefined ? { signal } : {}),
        });
      } finally {
        await replica.close();
      }
    },
  });

  const bound = await server.listen(port, host);
  return {
    server,
    storage,
    wsUrl: `${bound.address}/collaboration`,
    port: bound.port,
    sheetId,
    async close(): Promise<void> {
      await server.close();
      closeStorage?.();
    },
  };
}

if (import.meta.main) {
  const port = Number(process.env.PORT ?? "8080");
  const dbPath = process.env.COLLAB_DB_PATH;
  const started = await startCollaborationDemoServer({ port, dbPath });
  console.log(`Collaboration server listening at ${started.wsUrl}`);
  const shutdown = async (): Promise<void> => {
    await started.close();
    process.exit(0);
  };
  process.on("SIGINT", () => void shutdown());
  process.on("SIGTERM", () => void shutdown());
}
