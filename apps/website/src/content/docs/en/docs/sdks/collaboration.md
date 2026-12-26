---
title: Real-Time Collaboration SDK
description: Add optional CRDT real-time collaboration, presence, offline replay, and a self-hosted server with @wasmoffice/collaboration and @wasmoffice/collaboration-server.
---

Real-time collaboration ships as two optional, zero-dependency runtime packages backed by a standalone `collaboration.wasm` module (`bobzhang/yrs@0.1.7`, MIT). Ordinary single-user editors never load `collaboration.wasm` or open network connections.

## Packages

- **`@wasmoffice/collaboration`** (`.` / `./protocol` / `./presence` / `./types` / `./provider`): Zero-DOM client room, WOCB v1 binary frame codec, reconnect/offline queue, `PresenceManager`, and recovery-journal `txId` linkage.
- **`@wasmoffice/collaboration-server`** (`.` / `./protocol` / `./storage` / `./ws-server` / `./config` / `./cli`): Embeddable Node.js >=24 WebSocket server, `Memory` / `SQLite WAL` / `PostgreSQL + S3 + Redis` storage adapters, compaction, version restore, `wasmoffice-collaboration` CLI, and `Dockerfile`.
- **`@wasmoffice/react/collaboration`**: Composable React 19 UI hooks and controls (`useCollaboration`, `CollaborationStatusBar`, `CollaborationPresenceBar`, `CollaborationConflictPanel`, `CollaborationOverlayHost`).
- **`@wasmoffice/node`**: Lazy collaboration APIs (`createCollaborationSeed`, `openCollaborationReplica`, `openCollaborativeDocument`).

## Install

```sh
npm install --save-exact @wasmoffice/collaboration@0.0.4 @wasmoffice/collaboration-server@0.0.4
```

## Client & React Usage

`document` and `collaboration` are mutually exclusive inputs on `OfficeEditor`. The host creates, connects, and disposes the room handle; React only borrows it.

```tsx
import { createCollaboration } from "@wasmoffice/collaboration";
import { OfficeEditor } from "@wasmoffice/react";
import {
  CollaborationConflictPanel,
  CollaborationPresenceBar,
  CollaborationStatusBar,
  useCollaboration,
} from "@wasmoffice/react/collaboration";

export async function openSharedWorkbook(signal: AbortSignal, getToken: () => Promise<string>) {
  const room = createCollaboration({
    documentId: "budget-2027",
    url: "wss://office.example.com/collaboration",
    getToken,
  });
  await room.connect({ signal });
  return room;
}

export function SharedWorkspace({ room }: { room: Awaited<ReturnType<typeof openSharedWorkbook>> }) {
  const snapshot = useCollaboration(room);
  return (
    <div style={{ height: 680 }}>
      <CollaborationStatusBar snapshot={snapshot} />
      <CollaborationPresenceBar peers={snapshot.peers} onFollow={(id) => room.follow(id)} />
      <CollaborationConflictPanel conflicts={snapshot.conflicts} onResolve={(req) => room.resolveConflict(req)} />
      <OfficeEditor collaboration={room} />
    </div>
  );
}
```

## Server & CLI Usage

Embed `createCollaborationServer` in Node.js >=24, or run the standalone CLI (`wasmoffice-collaboration`):

```ts
import { createCollaborationServer, createSqliteStorage } from "@wasmoffice/collaboration-server";

const storage = createSqliteStorage({
  path: "/data/rooms.db",
  objectsDir: "/data/objects",
});

const server = createCollaborationServer({
  mode: "authoritative",
  authenticate: ({ token }) => verifyHostToken(token),
  authorize: ({ principal, documentId, action }) => checkHostAcl(principal, documentId, action),
  storage,
});

await server.listen(8080);
```

```sh
wasmoffice-collaboration check --config ./office.json
wasmoffice-collaboration serve --config ./office.json
```

For multi-node deployments, configure `createPostgresS3Storage` with PostgreSQL 17 leases/fencing, conditional S3 object writes (`If-None-Match: *`), and optional Redis Pub/Sub high-water notifications.
