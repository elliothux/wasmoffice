# P47 协作客户端与服务端 SDK

两个用户从浏览器进入同一工作簿，断线重连后能从服务端保存并重开。

状态为 `implemented`（随 `0.0.4` 发布）。功能优先级 P2。依赖 [P23](p23-web-commands-and-react.md)、[P26](p26-unified-document-api.md)、[P29](p29-runtime-embedding.md)、[P46](p46-transaction-sync.md)。对应 [#6](https://github.com/elliothux/wasmoffice/issues/6)。[实施与完成口径](../references/roadmap.md#实施与完成口径) · [定向检查](../references/testing.md)

## 第一条完整路径

两个 Chromium 标签页从同一份 XLSX 进入房间。两人分别修改 A2、B2，C2 的公式在两端和服务端都得到正确结果。A 离线后继续修改，重连补发。B 请求保存，由服务端生成文件并条件写入。第三方用 Node 和独立 OOXML 读者重开。第一批只开放普通单元格输入、已有公式重算、基础光标与安全撤销。结构编辑见 [P48](p48-xlsx-collaboration.md)。首版同时交付两个可选 npm 包和一个可运行的 Node 示例（`examples/collaboration-node/`）。

## P47.1 包边界和调用方式

以下为已交付 API。类型从所属入口导出。公共调用只使用 wasmoffice 类型，业务方无需持有 Y.Doc。

| 入口 | 职责 | 参考与本地落点 |
| --- | --- | --- |
| `@wasmoffice/collaboration` | 无 DOM 的会话、事件、重试、Provider 与离线队列。默认 WebSocket，可替换传输。零第三方运行时依赖（仅依赖 `@wasmoffice/wasm`） | [BetterOffice Replica 与 Transport](https://github.com/openooxml/betteroffice/blob/62605af397a309cb81c86aed8b8453a54a4edf22/packages/xlsx/src/collaboration/types.ts#L1-L27)、[Provider](https://github.com/openooxml/betteroffice/blob/62605af397a309cb81c86aed8b8453a54a4edf22/packages/xlsx/src/collaboration/provider.ts#L242-L320)。复用 [Worker 队列](../../packages/web-core/src/worker-queue.ts) |
| `@wasmoffice/react`、各格式子路径和普通 Web | 挂载已有协作会话，复用 ref、命令和卸载。Viewer 只读。`collaboration` UI 位于 `@wasmoffice/react/collaboration` | [SuperDoc Provider 选择](https://docs.superdoc.dev/editor/collaboration/use-your-own-provider/)、[现有通用组件](../../packages/react/src/index.tsx)。保留普通文件调用 |
| `@wasmoffice/node` | 在现有线程池创建初态、托管副本、应用受检批次、按序号导出。可作为无界面客户端（`createCollaborationSeed`、`openCollaborationReplica`、`openCollaborativeDocument`） | [BetterOffice 开房与保存](https://docs.betteroffice.dev/docs/collaboration-hosting)、[Node 线程池](../../packages/node/src/pool.ts)。不依赖 React、网络服务和数据库驱动 |
| `@wasmoffice/collaboration-server` | 可嵌入 Node 的房间、鉴权适配、持久化、确认与保存协调。零第三方运行时依赖（仅依赖 `@wasmoffice/wasm`、`@wasmoffice/collaboration`、`@wasmoffice/node`） | [Univer 服务端 SDK](https://docs.univer.ai/server/collaboration/overview)、[Hocuspocus 生命周期钩子](https://tiptap.dev/docs/hocuspocus/server/hooks)。宿主拥有账号、租户、ACL 和存储 |
| Agent 及后续语言 | 经同一会话申请受限读写，沿用生成的协议和字节槽 | [P39](p39-agent-tools.md)、[P37](p37-native-cli.md)。第一批只验证 Node Agent，其他绑定沿用 [P44](p44-language-bindings.md) 的逐语言验收 |

对照 [Univer 的 onMutationExecutedForCollab](https://github.com/dream-num/univer/blob/d61608dace76b0db299c552eb3d1dccf0f8986dc/packages/core/src/services/command/command.service.ts#L264-L270) 区分导航和有效文档变更。Univer 的 [OT 并发转换](https://docs.univer.ai/zh-CN/overview/features/shared/collaboration)用于比较用户可见结果。本项目的合并规则由 [P46](p46-transaction-sync.md) 与格式核心执行。完整服务端行为的参考来自公开文档，不推断商业模块内部实现。

### Client SDK

```tsx
import { createCollaboration } from "@wasmoffice/collaboration";
import { OfficeEditor } from "@wasmoffice/react";

export async function openBudget(signal: AbortSignal) {
  const room = createCollaboration({
    documentId: "budget-2027",
    url: "wss://office.example.com/collaboration",
    getToken: () => session.getAccessToken(),
  });
  const unsubscribe = room.on("conflict", showConflict);
  try {
    await room.connect({ signal });
    return { room, unsubscribe, editor: <OfficeEditor collaboration={room} /> };
  } catch (error) {
    unsubscribe();
    await room.dispose();
    throw error;
  }
}
```

示例由宿主在客户端为每个文档实例创建一次会话，等待连接后再挂载。禁止 SSR 或模块导入时自动建连。`document` 与 `collaboration` 为互斥输入。普通模式仍要求 `document`。协作模式从房间得到经检查的格式、源与版本，禁用拖入替换。类型入口拒绝错格式。`mountOfficeEditor(container, { collaboration: room })` 与 React 共享语义。一个房间句柄同一时间只挂一个可写实例。每个标签页有独立副本 ID。

```ts
const { room, editor, unsubscribe } = await openBudget(signal);
root.render(editor);
const stop = room.on("status", updateStatus);

async function saveBudget(signal: AbortSignal) {
  const receipt = await room.flush({ signal });
  return room.save({ through: receipt.serverSeq, signal });
}

async function closeBudget() {
  if (!(await confirmLeave(room.getSnapshot()))) return;
  root.unmount();
  stop();
  unsubscribe();
  await room.disconnect();
  await room.dispose();
}
```

| 方法或事件 | 可观察合同 |
| --- | --- |
| `connect({ signal })` | 重入共享在途请求。取得初态、补齐已确认前缀和能力后就绪。重连重新获取令牌。鉴权失败停止重试 |
| `getSnapshot()`、`on("status" / "presence" / "conflict" / "error", fn)` | 订阅返回释放函数。快照分开表示连接、未确认数量、已持久化位置、文件版本和分支。事件附文档与代次，禁止迟到事件更新新文档 |
| `flush` | 固定调用时本地待发事务边界，等待全部持久化 ACK。拒绝或超时返回未确认 ID。后来的编辑不延长本次等待 |
| `save` | 权威模式请求保存至少到指定位置，返回实际 `savedSeq`、文件版本和摘要。重用编辑器保存动作。禁止同时把 `onSave` 当作第二个权威写入者。另存副本不清除共享脏状态 |
| `exportLocalCopy`、`resolveConflict` | 导出有权限读取的本地副本，或根据 `branchId` 选择保留、放弃、审阅后重提。放弃前明确确认。权限丢失遵守宿主数据策略 |
| `disconnect`、`dispose` | 前者保留可离线工作的副本和待发项。后者终止连接、定时器与订阅，幂等释放。先执行编辑器离开确认再卸载。组件只解绑借用的句柄，调用者释放。不能静默丢弃未持久化修改 |

自定义连接传 `provider`，与 `url` 互斥。Provider 只收发有界字节，提供 `connect`、`send(frame): boolean`、`onEvent` 和 `close`。`false` 表示本帧未接收，等待 `drain` 后再投递。按连接代次忽略旧回调。退避带抖动与上限，离线队列满时停止新增写入并允许另存。Yjs v1 仅是内部载荷的一部分，接入第三方 Provider 要单测握手、认证、附件、拒绝、确认和恢复。

`flush`、`save` 和确认屏障是 wasmoffice 自有约束。传输层参考 [BetterOffice 的 send 和 drain](https://github.com/openooxml/betteroffice/blob/62605af397a309cb81c86aed8b8453a54a4edf22/packages/xlsx/src/collaboration/provider.ts#L1059)。仅 `send` 返回成功时转移该帧所有权，网络重试从待发日志重新编码。React 的借用边界由现有 [OfficeEditorOptions](../../packages/react/src/index.tsx#L72-L95) 扩展，`onSave` 只在普通编辑器可用。协作编辑器的保存结果通过房间事件观察。

### Server SDK 与 Node

```ts
import { createCollaborationServer } from "@wasmoffice/collaboration-server";

const server = createCollaborationServer({
  mode: "authoritative",
  authenticate: ({ token }) => identity.verify(token),
  authorize: ({ principal, documentId, action }) =>
    acl.resolve(principal, documentId, action),
  storage: {
    loadDocument, saveDocument, loadSnapshot, saveSnapshot,
    appendUpdates, loadUpdates, lookupReceipt, loadAsset, putAsset,
  },
});
await server.listen(8080);
```

也可用 `server.attach(httpServer, { path })` 挂入已有服务。每个路径只能有一个升级处理器。`server.close({ signal })` 停接新连接、等待落盘、释放房间。未完成保存必须报告。部署、适配器及跨进程接管见 [P52](p52-collaboration-service.md)。

```ts
import { createCollaborationSeed, openCollaborationReplica } from "@wasmoffice/node";

const seed = await createCollaborationSeed(source, { generation, signal });
const replica = await openCollaborationReplica(source, { seed, replicaId, signal });
try {
  const candidate = await replica.prepare(update, { grant, signal });
  const ack = await commitDurably(candidate);
  await replica.confirm(candidate.id, ack);
  return await replica.exportFile({ through: ack.serverSeq, signal });
} finally {
  await replica.close();
}
```

这里展示服务端内部次序。`commitDurably` 是服务端对存储适配器的调用。可取消候选用 `discard(id)` 释放。持久化成功后确认失败须从日志恢复，不能报告事件从未提交。正式业务调用走 Server SDK。Agent 用独立身份加入房间，`openDocument(input)` 仍只处理普通文件。新增 `openCollaborativeDocument(room)` 返回现有判别联合上的受限会话。只允许能力清单内的命令，经 P36 审阅后统一提交，禁止用普通路径保存覆盖共享源。

### 存储适配器合同

下表为异步接口。所有调用携带由服务端绑定的 `tenantId`、`documentId`、`generation` 和 `signal`。序号在 TS 接口中为 `bigint`，JSON 边界使用规范十进制字符串。`source` 为可随机读取、带长度与摘要的不可变字节源。首版同进程按房间串行化写入，`fence` 标识当前写者，跨进程接管按 [P52](p52-collaboration-service.md) 扩展。

| 调用 | 成功结果与约束 |
| --- | --- |
| `loadDocument({ version? })` | `{ version, source }`。未指定版本读当前文件。版本不存在时返回明确错误 |
| `saveDocument({ source, expectedVersion, savedSeq, requestId, fence })` | `{ version, savedSeq, digest }`。仅在当前文件版本匹配、代次有效且进度不回退时切换 |
| `loadSnapshot()`、`saveSnapshot({ source, baseVersion, throughSeq, expectedSnapshotId, fence })` | 读取返回 `{ snapshotId, source, throughSeq, baseVersion }` 或空。创建时预期 ID 为空。写入返回新 ID，检查点绑定实际读取的基底版本，旧 ID 不匹配时重读 |
| `appendUpdates({ expectedHead, transactions, fence })` | 返回按输入排列的 `{ txId, digest, serverSeq }[]`。同一重试批须先查重再检查末尾。拒绝新旧混杂的请求，调用方查询已确认部分后重提余项 |
| `loadUpdates({ after, through, limit })` | 返回 `{ entries, head, compactedThrough }`。区间左开右闭，按序分页。请求已截断区间时明确要求快照。按 `txId` 核对收据需提供同存储的 `lookupReceipt` |
| `putAsset({ source, digest })`、`loadAsset({ digest })` | 写入返回 `{ digest, length }`。同摘要幂等，内容不符拒绝。读取仅返回本代已授权引用的 `source` |
| `lookupReceipt({ txId })` | 返回原提交收据或空。核对主体和载荷摘要后确认，不以缺少收据推断已取消 |

初始化和保存的分层对照 [SuperDoc 的房间恢复](https://docs.superdoc.dev/editor/collaboration/save-and-restore-a-room/) 和 [BetterOffice 的检查点清单与追加](https://github.com/openooxml/betteroffice/blob/62605af397a309cb81c86aed8b8453a54a4edf22/apps/relay/src/persistence.ts#L25-L75)。预期版本、事务去重和授权绑定由本项目定义。

## P47.2 开房与权限

- 使用经过认证的租户、文档 ID 和代次分区。权限至少区分读、批注、编辑、管理、保存和导出。服务端生成主体与副本绑定，禁止信任消息内作者。连接、重连、每次提交、资源访问与保存均复核。不可读取的内容不能随完整初态下发。第一版拒绝需要行级或段落级保密的整文档副本。
- 权威模式默认启用。服务端只从宿主受信源初始化一次。`loadDocument` 返回不可变版本与随机访问源。按源版本条件创建首份快照。并发创建仅一份胜出，其他构建者丢弃结果并加载胜者。禁止各自从同一个 DOCX 重新推导独立的初态。参考 [BetterOffice 的 claim / generation](https://docs.betteroffice.dev/docs/collaboration-hosting) 与 [SuperDoc 初始化](https://docs.superdoc.dev/editor/collaboration/initialize-a-document/)。
- 服务端在隔离候选中验证增量实际产生的结构和权限影响。不能只验证客户端声称的命令。检查隐藏修改、受保护范围、未知字段、伪造副本时钟、待决依赖及附件。无法完整审计的更新拒绝。限制服务端与浏览器使用相同模型版本。断开被撤权会话并隔离其未确认写入。
- `mode: "relay"` 仅面向可信协作者。仍做身份、房间和资源检查。只中继和按配置持久化，不承诺内容级授权或权威导出。纯转发模式禁用持久化 ACK 与 `save`。若宿主要保存，指定唯一写入者、核对参与者确认边界和文件版本。能力不足时禁止自动切换到 Relay。

## P47.3 持久化与重连

1. `loadSnapshot` 返回初态或检查点及 `throughSeq`。`loadUpdates(after, limit)` 按序分页。建立订阅和读取高水位之间不得丢失更新。先恢复检查点再追到高水位，缓冲期间的新消息。检查摘要与代次，再交换删除差量。
2. `appendUpdates` 原子检查代次、写入权、预期末尾和去重键，追加整批并返回新序号。重复请求返回原收据。已确认内容才能广播。`putAsset` 先暂存并核验，提交事务绑定可见引用，`loadAsset` 复核权限。`saveSnapshot` 条件发布完整检查点。`saveDocument` 以预期文件版本条件写入，外部替换返回冲突。禁止把上传成功直接视为快照发布。
3. 重连只补缺失前缀和仍合法的本地事务。服务端 `SYNC` 补齐先发送遗漏的 `TX` 条目，再发送 `SYNC` 摘要帧；客户端 `room-dispatch.ts` 仅在无待接收 `TX`（`count === 0` 或携带快照/`throughSeq`）时推进 `state.serverSeq`，避免提前跳过重放帧。收到拒绝后必须换新副本 ID 或证明后续结构时钟无缺口，禁止在已隔离的副本上继续累加。
4. 增量、资产与存储适配器需记录 `wrong-generation`、`missing-dependency`、`forbidden`、`limit-exceeded`、`conflict`、`storage-unavailable`、`unsupported` 等稳定代码、可重试性和事务身份。日志剔除令牌与正文。

## 已交付实现与验证结果

- **交付包与示例**：
  - `@wasmoffice/collaboration`（v0.0.4，零第三方运行时依赖）：子路径 `.`、`./protocol`、`./presence`、`./types`、`./provider`。
  - `@wasmoffice/collaboration-server`（v0.0.4，零第三方运行时依赖）：子路径 `.`、`./protocol`、`./storage`、`./ws-server`、`./config`、`./cli`。
  - `@wasmoffice/node` 新增 `collaboration.ts`、`collaboration-ops.ts`、`collaboration-runtime.ts`、`collaboration-types.ts`（`createCollaborationSeed`、`openCollaborationReplica`、`openCollaborativeDocument`）。
  - `examples/collaboration-node/`（`server.ts`、`client.ts`、`README.md`）：本地 WS 冒烟通过（`A2: 10, B2: 32, C2: 42`, `savedSeq: "3"`）。
  - `bun run pack:sdk` 打包 16 个同版归档（v0.0.4，ABI 19）。普通 `packages/node/dist/index.js` 导入隔离检查通过（232 个模块，0 个协作/React/WS/SQLite 禁用导入）。
- **重连 `SYNC` 缺陷修复**：Wave 4 E2E 发现并修复了 `SYNC` 摘要先于 `TX` 到达导致 `state.serverSeq` 提前推进并丢弃重放帧的问题（`packages/collaboration/src/room-dispatch.ts`、`packages/collaboration-server/src/server.ts`）。
- **单元与集成测试**：
  - `packages/collaboration/tests` 与 `packages/collaboration-server/tests`：36/36 通过（621 个 `expect()` 断言）。
  - `test-lab/tests/integration/p47-collaboration-sdk.test.ts`：7/7 通过（含严格 TS 负例、WS `save-receipt`、独立 OOXML 重开 `42`、Node 副本往返及归档清单核验；纳入 P46–P52 集成总计 31/31、530 个 `expect()` 断言）。
- **Chromium E2E（Playwright，`test-lab/`）**：
  - `tests/browser/p47-collaboration-sdk.spec.ts`：3/3 通过（9.0s）——双上下文 WS 收敛（`A2=10`、`B2=32`、`C2=SUM(A2:B2)=42`）、光标在线状态、`save()` / `save-receipt`（`savedSeq="3"`）与独立 OOXML 重开、离线编辑 + 重连补发（`D2=7`、`duplicateTxCount: 0`）；React 19 `<StrictMode>` 双挂载（3 个房间恰 3 条 WS 连接）、双实例隔离、卸载不销毁宿主房间、关闭期间重连与 `dispose()` 后零事件；普通 `/sdk-demo/` 加载只获取 `docx.wasm`，不获取 `collaboration.wasm`。
  - 既有回归扩展通过：`wasmoffice-p15-4-checkpoint.spec.ts` 7/7、`p26-p30-unified-sdk.spec.ts` 4/4、`p34-plugins.spec.ts` 2/2。
- **未验证范围**：非 Node 多语言协作绑定、外部真实数据库/对象存储集群及真实多用户广域网延迟未测。
