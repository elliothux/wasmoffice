# P52 协作服务部署、快照与版本恢复

宿主可独立部署服务，在故障、扩容和历史恢复后找回已确认修改。

状态为 `planned`。功能优先级 P2。依赖 [P47](p47-collaboration-sdk.md)、[P48](p48-xlsx-collaboration.md)、[P49](p49-docx-collaboration.md)、[P50](p50-pptx-pdf-collaboration.md)、[P51](p51-collaboration-ui.md)。对应 [#6](https://github.com/elliothux/wasmoffice/issues/6)。[实施与完成口径](references/roadmap.md#实施与完成口径) · [定向检查](references/testing.md)

## P52.1 交付方式

[P47](p47-collaboration-sdk.md) 负责交付可嵌入的 Node 服务和最小可运行示例。本阶段给同一 `createCollaborationServer` 增加独立进程入口、配置校验、存储适配器、容器、管理接口及恢复手册。业务方可托管服务或在现有 Node 应用中使用 SDK。账号、文档目录、存储凭据和备份策略属于宿主。以下命令、镜像和接口均待实现。

```sh
wasmoffice-collaboration check --config ./office.json
wasmoffice-collaboration serve --config ./office.json
docker run --rm -p 127.0.0.1:8080:8080 -v "$PWD/office.json:/etc/office.json:ro" \
  -v office-data:/data wasmoffice/collaboration-server:VERSION serve --config /etc/office.json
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

在包含 `office.json` 的部署目录运行。将 `VERSION` 替换为已验收的候选版本，认证地址替换为宿主实际端点。配置检查未知项、路径权限、认证端点和资源范围。密钥由宿主注入，公开监听需受信反向代理、TLS 和来源校验。鉴权端点故障默认拒绝。工作进程与管理接口分开授权。提供存活、就绪、排空和优雅退出。存储或租约失效时停止写入和成功确认。

## P52.2 数据与适配器

| 持久化对象 | 关键字段和约束 |
| --- | --- |
| 文件版本 | 租户、文档、代次、源摘要、不可变对象版本、`savedSeq` 和当前指针。保存、回滚和外部替换都做条件检查 |
| 协作检查点 | 包含初态映射、模型版本、因果前沿、删除信息、未解决候选、必要历史和 `throughSeq`，绑定所用 Office 基底。仅有 Office 文件无法恢复旧 ID |
| 事务与收据 | 分区内 `serverSeq` 唯一，`txId` 唯一且绑定载荷摘要、授权主体、附件和收据。压缩日志后保留重试窗口所需去重信息 |
| 资源 | 租户内按摘要寻址，记录长度、引用和暂存期限。分块校验，禁止从引用任意读取外部路径。快照、版本和保留分支都计入可达性 |
| 房间与管理记录 | 当前代次、写租约、递增栅栏号、已确认末尾、检查点指针、恢复请求 ID 和审计。在线状态只驻内存 |

- 单机使用 SQLite WAL 和本地不可变文件。先写临时对象、同步并原子发布，再事务性切换数据库指针。配置持久化级别并验证断电语义。数据库与资源按同一清单备份。不得在网络共享盘上多节点共享 WAL。
- 多机使用 PostgreSQL 元数据与事务、S3 兼容对象存储、可选 Redis 通知。对象按不可变键条件创建，验证完整性和可读性后再提交引用。Redis 仅提示高水位。丢通知时轮询持久化日志补齐。大对象写入失败不占用有效序号。
- 通过数据库事务获取房间写租约，租期按数据库时间，接管时递增 `fence`。每次追加、切换指针和保存均核对代次、有效租约、栅栏和预期版本。旧写者只能留下不可达对象。一个写者负责授权与落盘顺序，终端离线编辑仍按 [P46](p46-transaction-sync.md) 合并。

## P52.3 确认、压缩与恢复

1. **提交**。在隔离副本校验，暂存资源。事务内先按 ID 和摘要查重，再核对预期末尾、代次和写权，绑定资源并追加连续日志和收据。提交持久化后才发布 ACK 和广播。落盘后内存发布失败则暂停房间并重放。重复请求复用原收据。无内容权限不得通过查重泄露跨租户信息。
2. **保存**。合并相邻请求，冻结已确认前缀 S，加载匹配的基底、检查点和尾日志，在独立 Worker 导出并重开。写不可变文件，条件切换当前指针，返回实际版本和 S。S 之后的事务仍未保存。旧任务不得覆盖更高序号或外部修改。取消发生在提交后时按请求 ID 查询结果。
3. **压缩**。首轮以 1,000 批或 16 MiB 尾日志触发。锁定前缀，写新快照并在空进程校验内容、身份、删除和下一步编辑，再原子切换。并发新增保留为尾部。保留上个可用快照及恢复它所需的日志。日志裁剪与 CRDT 墓碑回收分开。只有所有可重连副本、撤销、未决依赖和锚点都不再需要旧身份时才回收。无法证明时保留，超限触发受控换代。
4. **恢复**。打开时验证当前检查点和连续尾日志，损坏则从上一可验证基线追至持久化末尾。缺口无法补齐则只读并告警。初始离线窗口 30 天，落后于安全前沿者获取完整状态，原草稿隔离待审。历史恢复先预览差异、冻结旧代、备份头部，再建新代次并条件切换。旧连接必须重新授权。禁止重用旧确认号作为新代次的进度。

拟议管理 API 仅向获授权宿主开放。恢复命令要求预演结果和预期头部，重复 `requestId` 返回同一结果。

```ts
const versions = await server.listVersions({ tenantId, documentId, cursor, signal });
const plan = await server.previewRestore({ tenantId, documentId, versionId, signal });
await server.restoreVersion({ planId: plan.id, expectedHead: plan.head, requestId, signal });
await server.checkpoint({ tenantId, documentId, generation, signal });
```

## P52.4 依据与验收

| 参考位置 | 对照或取舍 |
| --- | --- |
| [BetterOffice RetainedUpdateLog](https://github.com/openooxml/betteroffice/blob/62605af397a309cb81c86aed8b8453a54a4edf22/apps/relay/src/retention.ts#L219)、[readRoom / persistMutation](https://github.com/openooxml/betteroffice/blob/62605af397a309cb81c86aed8b8453a54a4edf22/apps/relay/src/persistence.ts#L25-L75)、[托管说明](https://docs.betteroffice.dev/docs/collaboration-hosting) | 核对保留日志、房间恢复和代次边界。本项目另需权威验证与条件保存 |
| [SuperDoc 房间保存和恢复](https://docs.superdoc.dev/editor/collaboration/save-and-restore-a-room/)、[ONLYOFFICE 文件保存](https://api.onlyoffice.com/docs/docs-api/get-started/how-it-works/saving-file)、[Univer Server](https://docs.univer.ai/server/collaboration/overview) | 分别对照协作状态持久化、宿主文件回写和自托管服务集成。文件版本与会话快照分别管理 |
| [SQLite WAL](https://sqlite.org/wal.html)、[PostgreSQL 行锁](https://www.postgresql.org/docs/current/explicit-locking.html)、[S3 条件写](https://docs.aws.amazon.com/AmazonS3/latest/userguide/conditional-writes.html)、[Redis Pub/Sub](https://redis.io/docs/latest/develop/pubsub/) | 核对单机边界、事务竞争、不可变对象发布与通知丢失语义 |

- 对同一套存储合同分别运行内存故障模拟、真实 SQLite 重启、双进程 PostgreSQL 与对象存储。断点覆盖追加前后、ACK 前后、资源上传后、快照切换前后和租约过期。每处强制退出再恢复。所有已确认事务恰好生效一次，旧写者无法提交，缺口与损坏不静默跨越。
- 在两客户端与 Agent 连续编辑中保存 S、提交 S+1、恢复旧版本并重连旧副本。逐项核对回执、草稿、权限、附件和未改部件。分别重开 P48–P50 真实文件，比较规范化内容及后续修改。验证超窗、重复恢复、外部文件变化和错误代次。
- 首轮每房间 100 个连接、每连接待发上限 8 MiB，运行 1 万次事务、两轮压缩和一次写者接管。记录版本、数据量、峰值、ACK 延迟分位数、重放时长与后台积压。慢消费者超限断开后可恢复。关闭后检查无残留工作线程、租约或未报告的保存请求。日志和指标不得包含正文、令牌及原始帧。
- 从干净环境用打包产物运行本页命令、挂载持久卷重启、备份还原和只读故障演练。附带可复跑的配置、实际命令、故障记录和操作手册，分别标明已验证的部署方式。
