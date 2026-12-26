# Node.js Collaboration Example

Minimal runnable example connecting two clients (a standard client and a headless Agent wrapped with `openCollaborativeDocument`) to an authoritative `@wasmoffice/collaboration-server` backed by `@wasmoffice/node` replicas.

## What It Demonstrates

1. `server.ts` creates a blank `.xlsx` workbook with `Xlsx.create()`, seeds storage (`createMemoryStorage` by default, or `createSqliteStorage` when `COLLAB_DB_PATH` is set), and wires:
   - `createSeed` using `createCollaborationSeed`
   - `validateUpdate` using an isolated `openCollaborationReplica` (`prepare` + `discard`)
   - `exportSave` replaying committed updates through `openCollaborationReplica.exportFile()`
2. `client.ts` connects `alice` and `agent` over local WebSocket:
   - `alice` writes `A2 = 10`
   - `agent` (via `openCollaborativeDocument(room)`) writes `B2 = 32` and `C2 = =SUM(A2:B2)`
   - Verifies direct `agentDoc.save()` is forbidden
   - Flushes both rooms, runs authoritative `saveRoom()`, and reopens the saved `.xlsx` with `Xlsx.open()` to confirm `C2` evaluates to `42`.

## Running

Build the workspace packages first (`bun run build`), then run:

```bash
bun run examples/collaboration-node/client.ts
```

To run with persistent SQLite storage:

```bash
COLLAB_DB_PATH=.temp/collab-demo.sqlite bun run examples/collaboration-node/client.ts
```

To start only the standalone WebSocket server:

```bash
PORT=8080 bun run examples/collaboration-node/server.ts
```
