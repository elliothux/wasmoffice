---
title: 实时协作 SDK
description: 使用 @wasmoffice/collaboration 与 @wasmoffice/collaboration-server 接入可选 CRDT 实时协作、在线状态、离线补发与自托管服务。
---

实时协作以两个零第三方运行时依赖的可选包提供，底层由独立的 `collaboration.wasm`（`bobzhang/yrs@0.1.7`，MIT）驱动。普通单用户编辑器不会加载 `collaboration.wasm` 或建立网络连接。

## 相关包

- **`@wasmoffice/collaboration`**（`.` / `./protocol` / `./presence` / `./types` / `./provider`）：无 DOM 客户端房间、WOCB v1 二进制帧编解码、断线重连与离线队列、`PresenceManager` 以及恢复日志 `txId` 关联。
- **`@wasmoffice/collaboration-server`**（`.` / `./protocol` / `./storage` / `./ws-server` / `./config` / `./cli`）：可嵌入 Node.js >=24 的 WebSocket 服务端、`Memory` / `SQLite WAL` / `PostgreSQL + S3 + Redis` 存储适配器、日志压缩、版本恢复、`wasmoffice-collaboration` CLI 与 `Dockerfile`。
- **`@wasmoffice/react/collaboration`**：可组合 React 19 Hook 与控件（`useCollaboration`、`CollaborationStatusBar`、`CollaborationPresenceBar`、`CollaborationConflictPanel`、`CollaborationOverlayHost`）。
- **`@wasmoffice/node`**：按需协作接口（`createCollaborationSeed`、`openCollaborationReplica`、`openCollaborativeDocument`）。

## 安装

```sh
npm install --save-exact @wasmoffice/collaboration@0.0.4 @wasmoffice/collaboration-server@0.0.4
```

## 客户端与 React 用法

`OfficeEditor` 的 `document` 与 `collaboration` 属性互斥。宿主负责创建、连接和释放房间句柄，React 组件仅借用句柄。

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

## 服务端与 CLI 用法

在 Node.js >=24 中嵌入 `createCollaborationServer`，或运行独立 CLI（`wasmoffice-collaboration`）：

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

多节点部署可使用 `createPostgresS3Storage`，结合 PostgreSQL 17 租约与栅栏、S3 兼容对象条件写（`If-None-Match: *`）与可选 Redis Pub/Sub 高水位通知。
