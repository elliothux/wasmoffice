# P46 CRDT 核心、事务与同步协议

同一文档的多个副本可离线编辑、交换增量，保留可恢复的冲突分支。

状态为 `implemented`（随 `0.0.4` 发布）。功能优先级 P2。依赖 [P21](p21-typed-command-protocol.md)、[P25](p25-xlsx-sparse-streaming.md)、[P34](p34-atomic-batches-and-plugins.md)。对应 [#6](https://github.com/elliothux/wasmoffice/issues/6)。[实施与完成口径](../references/roadmap.md#实施与完成口径) · [定向检查](../references/testing.md)

## 先交付什么

采用无冲突复制数据类型（CRDT）合并可并发的修改。从无网络的双副本开始。A、B 从同一初始状态编辑不同单元格，同时在一段 Unicode 文本的同一位置插入内容。将增量逆序、重复投给第三个副本。三端最终得到相同内容、逻辑身份与后续编辑结果。这个阶段交付 MoonBit 核心、版本化字节协议和跨端验证，实际房间、网络和保存归 [P47](p47-collaboration-sdk.md)。

从第一批就允许并发。把原方案的连续版本号用于服务端持久化收据，保留去重、补发、恢复和拒绝路径。可合并操作按因果依赖集成。不能表达或不能验证的改动保留分支。普通编辑继续走现有路径，不分配协作身份、不加载协作引擎。

## P46.1 选型与验证

| 参考对象 | 具体读法 | 本项目取舍 |
| --- | --- | --- |
| [MoonBit Yrs](https://github.com/bobzhang/yrs/blob/63e3eeba11bf7d9a955fbb33285c5cb48e53e4d7/README.mbt.md)、[兼容范围](https://github.com/bobzhang/yrs/blob/63e3eeba11bf7d9a955fbb33285c5cb48e53e4d7/COMPATIBILITY.md) | 核对 `Doc`、UTF-16 偏移、墓碑、导入预算和 GC 默认值。按发布包验证 [state_vector](https://github.com/bobzhang/yrs/blob/63e3eeba11bf7d9a955fbb33285c5cb48e53e4d7/state_vector.mbt)、[update_v1](https://github.com/bobzhang/yrs/blob/63e3eeba11bf7d9a955fbb33285c5cb48e53e4d7/update_v1.mbt)、[sync](https://github.com/bobzhang/yrs/blob/63e3eeba11bf7d9a955fbb33285c5cb48e53e4d7/sync.mbt)、[undo](https://github.com/bobzhang/yrs/blob/63e3eeba11bf7d9a955fbb33285c5cb48e53e4d7/undo.mbt) | 已固定并验证 `bobzhang/yrs@0.1.7`（MIT，registry checksum `644a110c0d5c8ed6ac7215427f9c5152153a43a7f09967e2c3096d2acb6`）。源码阅读版本与包版本分别留证 |
| [Yjs 文档更新](https://docs.yjs.dev/api/document-updates)、[Rust Yrs 增量应用](https://github.com/y-crdt/y-crdt/blob/ac339600c712642e556895426113c3f9c117de39/yrs/src/transaction.rs#L873)、[待决删除测试](https://github.com/y-crdt/y-crdt/blob/ac339600c712642e556895426113c3f9c117de39/yrs/src/update.rs#L1459) | 以 JS 的 `encodeStateAsUpdate`、`applyUpdate` 和 Rust 的 `apply_update` 比对增量，复现 `apply_update_pending_delete_set_not_lost` | 第一批只验证 v1 更新载荷。状态向量、删除集、消息封装、Awareness 和 Office 数据结构分别声明互通范围 |
| [BetterOffice 帧编码](https://github.com/openooxml/betteroffice/blob/62605af397a309cb81c86aed8b8453a54a4edf22/packages/docx/src/collaboration/protocol.ts)、[分块开房用例](https://github.com/openooxml/betteroffice/blob/62605af397a309cb81c86aed8b8453a54a4edf22/packages/docx/src/collaboration/provider.simultaneousOpen.test.ts) | 看初始同步应答交错、分块上限和重连 | 复用场景和帧边界检查。业务协议有独立版本，不能宣称直接兼容其 Relay |
| [Loro Tree](https://loro.dev/docs/tutorial/tree)、[MoonBit Lomo](https://github.com/Lampese/lomo/blob/22a2a2e3b29a42a5d366ab1a7af0f935858a2967/README.md) | 对照移动节点、父子关系、撤销与快照导入 | 作为树算法和备选引擎的比较对象。生产路径只保留一套复制状态，避免两个库各维护一份文档 |

### 引擎与格式之间如何传递操作

- 只为已通过互通测试的文本和属性启用 [rich_text](https://github.com/bobzhang/yrs/blob/63e3eeba11bf7d9a955fbb33285c5cb48e53e4d7/rich_text.mbt) 与 [sticky_index](https://github.com/bobzhang/yrs/blob/63e3eeba11bf7d9a955fbb33285c5cb48e53e4d7/sticky_index.mbt)。[awareness](https://github.com/bobzhang/yrs/blob/63e3eeba11bf7d9a955fbb33285c5cb48e53e4d7/awareness.mbt) 单独验证。传输接口对照 BetterOffice 的 [CollaborationReplica](https://github.com/openooxml/betteroffice/blob/62605af397a309cb81c86aed8b8453a54a4edf22/packages/xlsx/src/collaboration/types.ts#L1-L11)，将 `onUpdate` 的来源区分扩展为受检事务。
- 每种编辑只保留一种可复制表示。文本以序列项和属性为准。轴区间、树移动、多值候选等以按 `opId` 索引的不可变操作为准，使用引擎集合传递。秩树、公式依赖、布局和投影可重建。禁止同时对一项输入重放 UI 命令和引擎更新。未知根集合、覆盖已有操作或在文本载荷中夹带其他写入均拒绝。
- 结构操作的参考算法按因果拓扑排序。每次从前驱齐全的操作中取 `(Lamport, replicaId, counter, step)` 最小项，依次按无损整数、固定长度字节串和整数比较。逻辑时钟按直接前驱最大值加一校验。晚到操作从首个顺序变化点重放。检查点须保留重排所需的历史，超窗后按 [P52](p52-collaboration-service.md) 隔离旧分支。P48 与 P50 针对各自结构定义投影。文字交错只使用候选引擎的序列语义。
- 单个 `TX` 对应一笔可审计事务。服务端在作者前沿验证目标和实际变更集，再在当前前沿检查合并结果。无法重建作者前沿时请求重同步。向量差量可能混合多笔写入，只能用于可信检查点传输或已验证前缀的校验。客户端补发须逐笔附原信封，禁止通过裸更新绕过权限、去重或拒绝记录。

**已有探索证据**。2026-12-26 本地隔离试验，MoonBit CLI `0.1.20261224`、`bobzhang/yrs@0.1.7`、Node `26.12.1` 和 `yjs@13.6.33`。JS 为 `甲🍎乙` 生成 v1 初始更新。两个 MoonBit 副本在 UTF-16 偏移 3 并发插入 A、B，第三个副本先收增量再收初态。WasmGC 与 native 各通过一个用例，JS 重复应用返回增量后同得 `甲🍎AB乙`。另在 JS 删除 `123` 的中间字符，两个相同向量的副本文本分别为 `13` 和 `123`，交换含删除信息的差量才一致。上述向量已固化进 `modules/collaboration/src/crdt/crdt_test.mbt` 并接入独立 `collaboration.wasm`。

## P46.2 状态归属与提交点

1. 在 `modules/protocol/src/common/p46-collaboration.mbt` 定义信封、增量、回执、冲突和预算，沿用 [P21 类型生成](p21-typed-command-protocol.md)。新增可选 MoonBit 协作模块 `modules/collaboration` 隔离复制算法。`modules/formats` 各格式负责稳定 ID 映射和语义验证。`modules/bridge/src/common` 只做受检分发。Wasm 通过独立 `modules/ffi-wasm/src/collaboration/exports.mbt` 导出字节与附件槽，禁止导出引擎内部指针。
2. 构建边界已核验：协作内核独立编译为 `collaboration.wasm`，不进入普通四格式引擎。普通格式引擎保留现有体积门槛与零协作导入。协作内核仅保存合并所需身份、因果和变更。格式会话拥有 OOXML/PDF、布局、计算与序列化，只有一个提交点。
3. 从 [P34](p34-atomic-batches-and-plugins.md) 的[隔离批次](../../modules/formats/src/xlsx/batch.mbt)提取实际生效的语义编辑。单次编辑、粘贴、插件和 Agent 也走同一提交点。先校验并固定随机数、日期、目标及附件，再产生增量。空效果、预演、光标、保存、导出和失败不产生协作事务。禁止复制 UI 命令、易失重算结果或整份文件差分。
4. 本地提交以事务 ID 将 [P15 日志](../../packages/web-core/src/recovery-journal.ts)和待发记录原子关联。日志无法写入时撤销候选或冻结并从确认点重建。`onCommit` 是[提交后通知](../../packages/web-core/src/plugins.ts)，不能作为唯一捕获途径。远端应用只更新投影、重算、脏区和订阅，不触发本地插件副作用、再次广播或本人撤销栈。

## P46.3 逻辑身份与字节协议

| 标识 | 约束 |
| --- | --- |
| `tenantId / documentId / generation` | 宿主认证范围内的逻辑文件和初始化代次。绑定源摘要、格式、引擎及模型版本。普通保存不换代，外部替换或历史恢复必须换代 |
| `actorId / replicaId` | 前者由服务端绑定用户或 Agent，后者标识单个写入实例。不同标签页独立分配，不能用用户 ID 充当副本 ID。恢复计数器无法证明唯一时换新 ID 并保留旧待发项 |
| `txId / opId` | 事务取副本 ID 与持久化递增序号。子操作再加批内序号。因果前沿单独记录。逻辑时钟只负责确定性排序，不代替依赖检查。Yjs 客户端 ID 和结构时钟与业务 ID 分开，跨 JS 不用有损整数 |
| `revision / journalSeq / serverSeq / savedSeq` | 分别为本地编辑修订、恢复日志位置、服务端已持久化连续序号、已写入 Office 文件的序号。任何两项都不可互当确认 |

内部接口如下。更新由持有会话的 Worker 或线程产生，公开 SDK 见 [P47](p47-collaboration-sdk.md)。

```ts
interface Replica {
  encodeStateVector(): Uint8Array;
  encodeUpdatesSince(remoteVector: Uint8Array): Uint8Array;
  applyRemoteUpdates(envelope: Uint8Array): CommitSummary;
  encodePresence(selection: RelativeSelection): Uint8Array;
  applyRemotePresence(frame: Uint8Array): PresenceChange;
}
```

- WOCB v1 二进制帧（`FrameHeaderSize = 16`，`FrameMajorVersion = 1`）。帧头依次为魔数 `WOCB`、主版本、消息类型（`Hello = 1` .. `Chunk = 9`）、标志（`FlagRequiredMask = 0x00FF`、`FlagOptionalMask = 0xFF00`、`FlagHasExtensions = 0x0100`）、头长、体长。长度用无符号小端 32 位，变长字段先验总长再切片。元数据由规范 JSON（`encode_canonical_json`）编码，ID、序号和时钟使用无损十进制字符串（`is_canonical_u64_decimal` / `parse_u64_decimal` / `format_u64_decimal`）。未知必选位拒绝、可跳过扩展按长度跳过。每种帧及扩展帧的黄金字节已在 `codec_test.mbt` 和 TS 端双边固化。
- `HELLO / WELCOME` 协商格式、版本、代次、能力和预算。`SYNC` 双向交换状态向量、删除信息与持久化位置。`TX` 带身份、基线、因果依赖、原子批次、语义目标、载荷摘要和附件清单。`ACK` 带事务 ID、摘要和 `serverSeq`。`GAP` 请求缺失区间，`REJECT` 返回代码、目标和恢复方式。`PRESENCE` 独立限流，不写入日志。快照和大附件按声明长度、序号、摘要分块，齐备前不得可见。
- 同 ID 同载荷重发返回原收据，同 ID 异内容拒绝。缺依赖时有界挂起并请求缺口。对独立增量允许乱序集成，服务端确认位置只能推进到连续前缀。即使向量相等也要交换删除差量并核对收据。禁止仅凭向量相等或 WebSocket 写入成功显示已同步。
- `CommitSummary` 包含实际受影响对象、修订、脏区、冲突与附件变化。`RelativeSelection` 绑定文档、代次、结构身份、邻接位置和左右亲和性。文件句柄、口令、原始路径、宿主函数和密钥不进入任何帧。

## P46.4 合并、拒绝与个人撤销

同一作者的已提交批次是撤销单元。记录来源、旧值、写入身份及必要逆操作。撤销产生新的受检事务。仅撤销仍由本人贡献的内容。若逆操作会移除他人新增结构或覆盖他人写入，返回带位置的冲突。远端操作不能清空本地历史。重做再次校验目标。参考 [Yjs UndoManager 的 trackedOrigins 与 stopCapturing](https://docs.yjs.dev/api/undo-manager)，Office 删除保护仍由各格式判定。

协议错误直接拒绝。格式不变量失败、旧代次、缺失附件、权限撤销或预算超限均不得部分提交。依赖被拒绝更新的后续事务一起隔离。从最后确认快照加已接受尾日志恢复，保留原草稿、选区、逆操作及待审差异。重新应用要分配新事务 ID 并复核权限。不得将已拒绝增量重新混入下一次状态同步。

## 已交付实现

- **依赖锁定**：`modules/collaboration/moon.mod` 固定 `bobzhang/yrs@0.1.7`（MIT，registry checksum `644a110c0d5c8ed6ac7215427f9c5152153a43a7f09967e2c3096d2acb6`）。`@wasmoffice/collaboration` 与 `@wasmoffice/collaboration-server` 均无第三方 npm 运行时依赖。
- **MoonBit 模块与包**（`moon.work` 已登记 `"modules/collaboration"`）：
  - `modules/protocol/src/common/p46-collaboration.mbt`：`CollaborationBudget`、`CollaborationOpId`、`CollaborationIdentity`、`CollaborationAttachmentRef`、`CollaborationTxEnvelope`、`CollaborationAckReceipt`、`CollaborationGapRequest`、`CollaborationReject`、`CollaborationConflict`、`CollaborationCommitSummary`（64 位序号与时钟均采用 `DecimalOffset64`）。
  - `modules/collaboration/src/protocol/`（`codec.mbt`、`codec_test.mbt`）：`FrameHeaderSize`（16）、`FrameMajorVersion`（1）、`DefaultMaxFrameBytes`（1 MiB）、`DefaultMaxPresenceFrameBytes`（4 KiB）、`DefaultMaxBatchSteps`（256）、`DefaultMaxPendingBatches`（128）、`DefaultMaxPendingBytes`（8 MiB）、`DefaultGapWaitMs`（10,000 ms）、`DefaultMaxDecodedNodes`（65,536）、`DefaultMaxNestingDepth`（64）、`DefaultMaxAttachmentBytes`（16 MiB），以及 `CollabErrorCode`、`FrameMsgType`、`FrameExtension`、`Frame`、`BudgetConfig`、`encode_frame`、`decode_frame`。
  - `modules/collaboration/src/crdt/`（`doc.mbt`、`dag.mbt`、`undo.mbt`、`crdt_test.mbt`）：`CollabDoc`（`OffsetKind::Utf16` 与 `skip_gc=true`）、`StagedBatch`、`CausalDag`、`TxDedupLog`、`AuthorUndoManager`。
  - `modules/collaboration/src/replica/`（`session.mbt`、`handlers_formats.mbt`、`replica_test.mbt`）：统一 `ReplicaSession`（`MaxReplicaAttachments = 16`、`MaxReplicaInputBytes = 16 MiB`、`MaxReplicaOutputs = 16`）。
  - `modules/ffi-wasm/src/collaboration/exports.mbt`：独立导出 `collab_new`、`collab_call`、`collab_output`、`collab_close` 与 ABI 19 字节槽辅助函数。
- **Wasm 产物体积与隔离**：
  - `collaboration.wasm`：`440,106 B`（`0.42 MiB <= 4 MiB`），`customImports=0`，SHA-256 `a1b65059c32b86a4787747dc59ba6f8e4696332ace1c5325711325a37bf05080`。
  - 普通四格式引擎零变动、零 `yrs`/协作链接、零自定义宿主导入：`docx.wasm` `5,454,544 B`、`xlsx.wasm` `4,810,045 B`、`pptx.wasm` `5,254,680 B`、`pdf.wasm` `8,988,653 B`。
- **黄金 WOCB v1 向量**：`codec_test.mbt` 与 TS 端 `packages/collaboration/tests/protocol.test.ts` 均验证 `Hello`、`Welcome`、`Sync`、`Tx`、`Ack`、`Gap`、`Reject`、`Presence`、`Chunk` 及带可选 TLV 扩展的 `Tx` 共 10 组往返字节向量。

## 验证结果与未覆盖范围

- **MoonBit 单元测试**：
  - Wave 1 在 `modules/collaboration` 根目录：`moon test --target wasm-gc` 387/387 通过，`moon test --target native` 390/390 通过（含 `甲🍎乙` UTF-16 偏移 3 与 `StickyIndex`、`123` vs `13` 删集同步、因果 DAG 排序与级联拒绝、128 批 / 8 MiB / 10,000 ms 边界、256 步批次与取消原子性、3 人 + 1 Agent 固定种子收敛）。
  - Wave 2 汇总验证（加入 `xlsx`/`docx`/`pptx_pdf`/`replica` 后）：`modules/collaboration` 55/55（`wasm-gc` 与 `native`），此前完整工作区运行 428/428（`wasm-gc`）与 431/431（`native`），零警告。
- **跨端集成测试**：`test-lab/tests/integration/p46-transaction-sync.test.ts` 6/6 通过（纳入 P46–P52 集成总计 31/31、530 个 `expect()` 断言）。
- **TS 与构建门禁**：`bun run check`、`bun run build`、`bun run pack:sdk`（16 个归档，v0.0.4，ABI 19）通过。
- **未验证范围**：非 Node 多语言绑定（Python/Go/Java/.NET/Dart/Swift）未接入协作协议；Rust Yrs 运行时未纳入自动化 CI 比对；真实多用户广域网延迟未测。
