# P52 协作服务部署、快照与版本恢复

宿主可独立部署服务，在故障、扩容和历史恢复后找回已确认修改。

状态为 `implemented`（随 `0.0.4` 发布）。功能优先级 P2。依赖 [P47](p47-collaboration-sdk.md)、[P48](p48-xlsx-collaboration.md)、[P49](p49-docx-collaboration.md)、[P50](p50-pptx-pdf-collaboration.md)、[P51](p51-collaboration-ui.md)。对应 [#6](https://github.com/elliothux/wasmoffice/issues/6)。[实施与完成口径](../references/roadmap.md#实施与完成口径) · [定向检查](../references/testing.md)

## P52.1 交付方式

[P47](p47-collaboration-sdk.md) 交付了可嵌入的 Node 服务与最小可运行示例。本阶段为同一 `createCollaborationServer` 增加独立进程入口、配置校验、存储适配器、容器定义、管理接口及恢复逻辑。业务方可托管服务或在现有 Node 应用中使用 SDK。账号、文档目录、存储凭据和备份策略属于宿主。以下 CLI 命令、配置结构与 Dockerfile 已在工作树交付（容器镜像构建与运行未在本环境验证）。

```sh
wasmoffice-collaboration check --config ./office.json
wasmoffice-collaboration serve --config ./office.json
# Build your own image from the reference packages/collaboration-server/Dockerfile
docker build -f packages/collaboration-server/Dockerfile -t my-wasmoffice-collaboration:local .
docker run --rm -p 127.0.0.1:8080:8080 -v "$PWD/office.json:/etc/office.json:ro" \
  -v office-data:/data my-wasmoffice-collaboration:local serve --config /etc/office.json
```

```json
{
  "listen": "0.0.0.0:8080",
  "mode": "authoritative",
  "auth": { "endpoint": "https://host.example.com/office/grants" },
  "storage": { "kind": "sqlite", "path": "/data/rooms.db", "objects": "/data/objects" },
  "limits": { "maxFrameBytes": 1048576, "maxPeers": 100, "offlineDays": 30 }
}
```

在包含 `office.json` 的部署目录运行。将 `VERSION` 替换为已验收的候选版本，认证地址替换为宿主实际端点。配置检查未知项、路径权限、认证端点和资源范围。密钥由宿主注入，公开监听需受信反向代理、TLS 和来源校验。鉴权端点故障默认拒绝。工作进程与管理接口分开授权。提供 `/healthz`、`/readyz`、`POST /drain`、`/metrics`（JSON 与 Prometheus 格式）和优雅 `SIGTERM` 退出。存储或租约失效时停止写入和成功确认。

## P52.2 数据与适配器

| 持久化对象 | 关键字段和约束 |
| --- | --- |
| 文件版本 | 租户、文档、代次、源摘要、不可变对象版本、`savedSeq` 和当前指针。保存、回滚和外部替换都做条件检查 |
| 协作检查点 | 包含初态映射、模型版本、因果前沿、删除信息、未解决候选、必要历史和 `throughSeq`，绑定所用 Office 基底。仅有 Office 文件无法恢复旧 ID |
| 事务与收据 | 分区内 `serverSeq` 唯一，`txId` 唯一且绑定载荷摘要、授权主体、附件和收据。压缩日志后保留重试窗口所需去重信息 |
| 资源 | 租户内按摘要寻址，记录长度、引用和暂存期限。分块校验，禁止从引用任意读取外部路径。快照、版本和保留分支都计入可达性 |
| 房间与管理记录 | 当前代次、写租约、递增栅栏号、已确认末尾、检查点指针、恢复请求 ID 和审计。在线状态只驻内存 |

- 单机使用 SQLite WAL（`node:sqlite`）和本地不可变文件。先写临时对象、同步并原子发布，再事务性切换数据库指针。数据库与资源按同一清单备份。不得在网络共享盘上多节点共享 WAL。
- 多机提供 `createPostgresS3Storage` 与 `POSTGRES_SCHEMA_SQL`，支持 PostgreSQL 元数据与事务、S3 兼容对象存储条件创建（`If-None-Match` / put-if-absent）及可选 Redis 通知。Redis 仅提示高水位，丢通知时轮询持久化日志补齐。大对象写入失败不占用有效序号。
- 通过数据库事务获取房间写租约，租期按数据库时间，接管时递增 `fence`。每次追加、切换指针和保存均核对代次、有效租约、栅栏和预期版本。旧写者只能留下不可达对象。一个写者负责授权与落盘顺序，终端离线编辑仍按 [P46](p46-transaction-sync.md) 合并。

## P52.3 确认、压缩与恢复

1. **提交**。在隔离副本校验，暂存资源。事务内先按 ID 和摘要查重，再核对预期末尾、代次和写权，绑定资源并追加连续日志和收据。提交持久化后才发布 ACK 和广播。落盘后内存发布失败则暂停房间并重放。重复请求复用原收据。无内容权限不得通过查重泄露跨租户信息。
2. **保存**。合并相邻请求，冻结已确认前缀 S，加载匹配的基底、检查点和尾日志，在独立 Worker 导出并重开。写不可变文件，条件切换当前指针，返回实际版本和 S。S 之后的事务仍未保存。旧任务不得覆盖更高序号或外部修改。取消发生在提交后时按请求 ID 查询结果。
3. **压缩**。默认以 `DEFAULT_COMPACTION_TAIL_BATCHES = 1,000` 批或 `DEFAULT_COMPACTION_TAIL_BYTES = 16 MiB` 尾日志触发。锁定前缀，写新快照并校验内容、身份、删除和下一步编辑，再原子切换。并发新增保留为尾部。保留上个可用快照及恢复它所需的日志。日志裁剪与 CRDT 墓碑回收分开（`evaluateTombstoneGc`）。只有所有可重连副本、撤销、未决依赖和锚点都不再需要旧身份时才回收。
4. **恢复**。打开时验证当前检查点和连续尾日志，损坏则从上一可验证基线追至持久化末尾。缺口无法补齐则拒绝静默跳过并返回 `storage-unavailable`，`/readyz` 返回 `503`。默认离线窗口 `DEFAULT_OFFLINE_DAYS = 30` 天。历史恢复先预览差异、冻结旧代、备份头部，再建新代次并条件切换。旧连接必须重新授权并拒绝旧代次写入（`wrong-generation`）。

管理 API（由 `RestoreManager` 与 `createCollaborationServer` 暴露）仅向获授权宿主开放。恢复命令要求预演结果和预期头部，重复 `requestId` 返回同一结果。

```ts
const versions = await server.listVersions({ tenantId, documentId, cursor, signal });
const plan = await server.previewRestore({ tenantId, documentId, versionId, signal });
await server.restoreVersion({ planId: plan.id, expectedHead: plan.head, requestId, signal });
await server.checkpoint({ tenantId, documentId, generation, signal });
```

## P52.4 依据与已交付实现

| 参考位置 | 对照或取舍 |
| --- | --- |
| [BetterOffice RetainedUpdateLog](https://github.com/openooxml/betteroffice/blob/62605af397a309cb81c86aed8b8453a54a4edf22/apps/relay/src/retention.ts#L219)、[readRoom / persistMutation](https://github.com/openooxml/betteroffice/blob/62605af397a309cb81c86aed8b8453a54a4edf22/apps/relay/src/persistence.ts#L25-L75)、[托管说明](https://docs.betteroffice.dev/docs/collaboration-hosting) | 核对保留日志、房间恢复和代次边界。本项目另需权威验证与条件保存 |
| [SuperDoc 房间保存和恢复](https://docs.superdoc.dev/editor/collaboration/save-and-restore-a-room/)、[ONLYOFFICE 文件保存](https://api.onlyoffice.com/docs/docs-api/get-started/how-it-works/saving-file)、[Univer Server](https://docs.univer.ai/server/collaboration/overview) | 分别对照协作状态持久化、宿主文件回写和自托管服务集成。文件版本与会话快照分别管理 |
| [SQLite WAL](https://sqlite.org/wal.html)、[PostgreSQL 行锁](https://www.postgresql.org/docs/current/explicit-locking.html)、[S3 条件写](https://docs.aws.amazon.com/AmazonS3/latest/userguide/conditional-writes.html)、[Redis Pub/Sub](https://redis.io/docs/latest/develop/pubsub/) | 核对单机边界、事务竞争、不可变对象发布与通知丢失语义 |

- **已交付模块**（`packages/collaboration-server`，零第三方 npm 运行时依赖，仅依赖 `@wasmoffice/wasm`、`@wasmoffice/collaboration`、`@wasmoffice/node`）：
  - 服务与协议：`server.ts`（`createCollaborationServer`）、`ws-server.ts`（`createWebSocketServer`）、`room-manager.ts`、`room-lifecycle.ts`、`room-types.ts`、`protocol.ts`（WOCB v1）。
  - 存储适配器：`storage-types.ts`、`storage-memory.ts`（`createMemoryStorage`）、`storage-sqlite.ts` / `storage-sqlite-admin.ts` / `storage-sqlite-schema.ts`（`createSqliteStorage`）、`storage-postgres-s3.ts` / `storage-postgres-admin.ts` / `storage-postgres-schema.ts`（`createPostgresS3Storage`、`POSTGRES_SCHEMA_SQL`）。
  - 压缩、管理与 CLI：`compaction.ts`（`compactRoom`、`evaluateTombstoneGc`）、`management.ts`（`RestoreManager`、`createJsonLogger`、`formatMetricsPrometheus`、`createHttpEndpointHandler`）、`config.ts`（`validateConfig`、`checkConfigPermissions`、`loadConfigFile`）、`cli.ts`（`wasmoffice-collaboration` bin -> `./dist/cli.js`）、`Dockerfile`（多阶段 `node:26-slim`，非 root `wasmoffice` uid/gid 1001，`HEALTHCHECK` 检查 `/healthz`）。

## 验证结果与未覆盖范围

- **单元测试**：`packages/collaboration-server/tests/`（`protocol.test.ts`、`server.test.ts`、`storage.test.ts`、`ws-server.test.ts`）与 `packages/collaboration/tests/` 合计 36/36 通过（621 个 `expect()` 断言；含重连 `SYNC` 先发 `TX` 帧再发摘要的回归测试）。
- **集成测试**：`test-lab/tests/integration/p52-collaboration-service.test.ts` 6/6 通过（纳入 P46–P52 集成总计 31/31、530 个 `expect()` 断言），覆盖：
  - 内存存储 8 处故障注入（`beforeAppend`、`afterAppend`、`beforeAck`、`afterAck`、`afterAssetUpload`、`beforeSnapshotSwap`、`afterSnapshotSwap`、`leaseExpired`）。
  - 真实 Node 26 `node:sqlite` WAL 子进程 `exit(137)` 崩溃重启恢复、双 OS 进程租约竞争（1 胜出者）、备份清单 SHA-256 校验、缺口/损坏显式返回 `storage-unavailable` 与 `/readyz` 503。
  - PostgreSQL/S3/Redis 适配器契约（租约/栅栏 `1n -> 2n`、S3 条件写失败不耗序号、丢 Redis 通知后轮询恢复）。
  - 两客户端 + Agent 生命周期、保存前缀 `S=2` 与未保存 `S+1=3`、外部替换 `conflict`、版本恢复换代（`generation 1 -> 2`）、真实 `collaboration.wasm` 的 P48/P49/P50 跨重启重放。
  - 慢消费者超限断连（64 KiB 队列 / 96 KiB 帧）与重连追赶、关闭时释放房间与报告中止保存、日志与 `/metrics` 剔除令牌/正文/`WOCB`。
  - `dist/cli.js` CLI 冒烟（坏配置拒绝、`check`、`serve`、鉴权 `/metrics` 与 `/drain`、`SIGTERM` 退出 0 及重启重放）。
  - 真实容器联调：`test-lab/tests/integration/p52-postgres-s3-redis.test.ts` 3/3 通过（45 个 `expect()` 断言，2.35s），通过 `docker/collab-services.compose.yml` 与 CI `collab-services-test` 任务对 `postgres:17-alpine`、`rustfs/rustfs` v1.1.0（真实 HTTP `If-None-Match: *` 与 `Range` 读取）、`redis:7-alpine` 实测 schema 幂等、双连接/双 OS 进程租约竞争、数据库时钟过期接管（`fence: 1n -> 2n`）、S3 失败不耗序号、Redis Pub/Sub 实收与轮询兜底、WS 全生命周期重启重放及 `collaboration.wasm` XLSX `C2 = 42` 持久化与 `restoreVersion` 幂等换代。实测捕获并修复 `pgToJsonValue`（兼容 `Bun.SQL` 返回字符串形态的 `JSONB` 列）。
- **规模实测指标**（Wave 3 统一重建后最终运行）：`txCount = 10000`、`connections = 100`、`p50 = 111.56ms`、`p95 = 127.02ms`、`p99 = 138.77ms`、`peakRss = 119.72 MiB`、`replayDuration = 12.65ms`、`compactions = 2`、`writerTakeovers = 1`。
- **未验证范围**：多节点生产级 PostgreSQL/S3/Redis 集群（高可用切换、跨机房网络分区、真实 AWS S3/MinIO）；Docker 容器镜像构建部署与硬件掉电持久性；非 Node 多语言协作绑定；真实多用户广域网延迟。
