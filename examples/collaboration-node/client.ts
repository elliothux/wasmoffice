import { createCollaboration } from "@wasmoffice/collaboration";
import { readAllSource } from "@wasmoffice/collaboration-server";
import {
  encodeCollaborationBatch,
  openCollaborativeDocument,
  Xlsx,
} from "@wasmoffice/node";
import {
  DEMO_DOCUMENT_ID,
  DEMO_TENANT_ID,
  startCollaborationDemoServer,
} from "./server.js";

export async function runCollaborationDemo(): Promise<{
  readonly savedVersion: string;
  readonly savedSeq: bigint;
  readonly a2: number | string | boolean | null;
  readonly b2: number | string | boolean | null;
  readonly c2: number | string | boolean | null;
}> {
  const started = await startCollaborationDemoServer({
    port: 0,
    dbPath: process.env.COLLAB_DB_PATH,
  });

  const alice = createCollaboration({
    documentId: DEMO_DOCUMENT_ID,
    url: started.wsUrl,
    getToken: () => "alice-token",
    replicaId: "replica-alice",
    actorId: "alice",
    displayName: "Alice",
    format: "xlsx",
    autoReconnect: false,
  });

  const agentRoom = createCollaboration({
    documentId: DEMO_DOCUMENT_ID,
    url: started.wsUrl,
    getToken: () => "agent-token",
    replicaId: "replica-agent",
    actorId: "budget-agent",
    displayName: "Budget Agent",
    isAgent: true,
    format: "xlsx",
    autoReconnect: false,
  });

  try {
    await Promise.all([alice.connect(), agentRoom.connect()]);
    const generation = alice.getSnapshot().generation;
    if (!generation) {
      throw new Error("Server did not return an active generation");
    }

    const aliceTxPayload = encodeCollaborationBatch({
      format: "xlsx",
      generation,
      txId: "tx-alice-a2",
      ops: [
        {
          op: "xlsxSetCell",
          sheetId: started.sheetId,
          cell: "A2",
          value: 10,
        },
      ],
    });
    await alice.submitLocalTransaction({
      txId: "tx-alice-a2",
      payload: aliceTxPayload,
      stepCount: 1,
      targets: [`${started.sheetId}!A2`],
      kind: "edit",
    });

    const agentDoc = openCollaborativeDocument(agentRoom);
    try {
      // Direct file-overwrite save() must always be rejected in collaborative mode.
      let saveBlocked = false;
      try {
        await agentDoc.save("/tmp/should-never-write.xlsx");
      } catch {
        saveBlocked = true;
      }
      if (!saveBlocked) {
        throw new Error(
          "Collaborative document unexpectedly allowed direct save()",
        );
      }

      await agentDoc.setCell(started.sheetId, "B2", 32, {
        txId: "tx-agent-b2",
      });
      await agentDoc.setFormula(started.sheetId, "C2", "=SUM(A2:B2)", {
        txId: "tx-agent-c2",
      });

      const [aliceReceipt, agentReceipt] = await Promise.all([
        alice.flush(),
        agentDoc.flush(),
      ]);
      const throughSeq =
        aliceReceipt.serverSeq >= agentReceipt.serverSeq
          ? aliceReceipt.serverSeq
          : agentReceipt.serverSeq;

      const saved = await started.server.saveRoom({
        tenantId: DEMO_TENANT_ID,
        documentId: DEMO_DOCUMENT_ID,
        actorId: "alice",
        throughSeq,
      });

      const stored = await started.storage.loadDocument({
        tenantId: DEMO_TENANT_ID,
        documentId: DEMO_DOCUMENT_ID,
        generation: BigInt(generation),
        version: saved.version,
      });
      const savedBytes = await readAllSource(stored.source);

      const reopened = await Xlsx.open(savedBytes);
      try {
        const sheets = await reopened.sheets();
        const sheet = sheets[0]?.id ?? started.sheetId;
        const a2 = await reopened.getCell(sheet, "A2");
        const b2 = await reopened.getCell(sheet, "B2");
        const c2 = await reopened.getCell(sheet, "C2");
        if (c2.value !== 42) {
          throw new Error(
            `Expected C2=SUM(A2:B2) to evaluate to 42, got ${String(c2.value)} (display: ${c2.display})`,
          );
        }
        return {
          savedVersion: saved.version,
          savedSeq: saved.savedSeq,
          a2: a2.value,
          b2: b2.value,
          c2: c2.value,
        };
      } finally {
        await reopened.close();
      }
    } finally {
      await agentDoc.close();
    }
  } finally {
    await alice.disconnect().catch(() => undefined);
    await agentRoom.disconnect().catch(() => undefined);
    await alice.dispose().catch(() => undefined);
    await agentRoom.dispose().catch(() => undefined);
    await started.close();
  }
}

if (import.meta.main) {
  const result = await runCollaborationDemo();
  console.log("Collaboration demo passed:", {
    savedVersion: result.savedVersion,
    savedSeq: result.savedSeq.toString(10),
    A2: result.a2,
    B2: result.b2,
    C2: result.c2,
  });
}
