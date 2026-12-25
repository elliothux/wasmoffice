# P36 本地审计与 AI 修改审阅

定位问题、预览改动，确认后一次写入。

状态为 `implemented`（已随 `0.0.3` 发布至 npm，Full CI `51774741710` 通过；ABI `19`）。功能优先级 P2。依赖 [P35](p35-document-diff.md)、[P34](p34-atomic-batches-and-plugins.md)。对应 [#4](https://github.com/elliothux/wasmoffice/issues/4)。[实施顺序与交付规则](../references/roadmap.md#实施与完成口径) · [定向检查](../references/testing.md)

## 架构与实现归属

按周边生态彻底解耦为三层：

1. **核心原语（零 AI 耦合）**：在 `modules/protocol`、`modules/formats` 与 `modules/bridge` 中新增 12 个只读操作（协议总数 `466 → 478`）：`outline{Docx,Xlsx,Pptx,Pdf}`、`read{Docx,Xlsx,Pptx,Pdf}Scope`、`audit{Docx,Xlsx,Pptx,Pdf}`，并在 `ExecuteBatchDocxRequest` / `Session::execute_batch` 增加可选 `trackingAuthor` / `trackingDate` 覆盖（仅作用于 `candidate.tracking_context`，不修改实时会话状态）。
2. **通用插件能力增强（零 AI 耦合）**：在 `@wasmoffice/web-core`、`@wasmoffice/ui`、`@wasmoffice/{docx,xlsx,pptx,pdf}/web`、`@wasmoffice/react` 与 `@wasmoffice/node` 中补齐公开插件接口：`queryReadOnly`（强制 `isReadOnlyCommandOperation`）、`previewTransaction`、`commitPreview`、`reveal`、`undo`、`getSavedRevision`、`isModified`、`subscribeState`，并在 `recovery-journal.ts` / `recoverable-connection.ts` 中对写入恢复日志的 `executeBatch*` 命令剥离临时 `candidateId`，确保新鲜 Worker 崩溃重放成功。
3. **独立生态包 `@wasmoffice/ai-review`（`packages/ai-review`）**：仅依赖 `@wasmoffice/wasm`、`@wasmoffice/web-core`、`@wasmoffice/ui` 公开导出（及 `react`/`react-dom` peerDependencies），对 `@wasmoffice/{docx,xlsx,pptx,pdf,node,react}` 零引用，不包含 LLM SDK、API key、endpoint 或默认网络调用。

## 已完成范围

1. **P36.1 局部读取**：四格式支持最小目录 `outline*` 与受分页（`maxObjects`、`maxBytes`、`cursor`）约束的 `read*Scope`，返回带协议版本、文档修订、对象身份与单位（`cell` / `pt` / `utf16` / `pdf-pt`）的定位符，并注明有效样式来源；不存在的定位符显式拒绝。
2. **P36.2 确定性审计**：无需模型或栅格后端。
   - **XLSX**：错误公式、断开引用、无法计算、显示截断（附 `setXlsxColumnWidth` 候选建议）、占位符，以及跨工作表/隐藏行列/依赖公式的传递污染闭包（`hiddenTainted` / `taintedSources`）。
   - **PPTX**：区分 `out-of-bounds`（附 `selectPptx` + `editPptxObjects` 两步候选建议）与 `intentional-overlap`（无 `suggestedBatch`，不自动改版），以及文字溢出与遮挡。
   - **DOCX**：标题跳级、失效书签引用、未更新域与待处理修订。
   - **PDF**：只读定位与提取受限检查，绝不发出写入 `suggestedBatch`。
3. **P36.3 权限与隐私（`packages/ai-review/src/{policy,redaction}.ts`）**：
   - `AiPolicy` 将 `readScope`、`writeScope`、`allowedTools`（与 `BATCH_OPERATION_ALLOWLISTS[format]` 取交集）和 `egress` 分离，默认离线（`egress.enabled: false`）。
   - `wrapUntrustedDocumentData` 显式标记不可信数据边界，禁止文档文字或提示注入字段（`grantPermission`、`overridePolicy` 等）提权。
   - `RedactionVault` 与 `sanitizeForEgress` 统一过滤正文、公式源、派生/污染值、审计证据、批注、图片/媒体（隐藏或不安全时标记 `disabled: true`、`reason: "redacted-media-disabled"`）与诊断日志，并生成不可伪造会话级占位符（`<<WO_REDACT:<hex>:<seq>>>`）；对伪造占位符、回显占位符、隐藏表/单元格（含区间重叠）或越权建议整批原子拒绝。
4. **P36.4 审阅与回执（`packages/ai-review/src/{transport,controller,controller-types,plugin}.tsx`）**：
   - 宿主注入可取消 `AiTransport`；无 `transport` 时离线审计与基于 `suggestedBatch` 的本地预演正常可用。
   - 预演阶段通过 `previewTransaction` + P35 候选差异（`compare*` / `get*DiffPage`）展示改动，DOCX 支持显式 `trackingAuthor`/`trackingDate`。
   - 确认时以一次性锁核对四元组 `(documentId, revision, selectionGeneration, candidateId)`，防重复确认、流中断、目标切换与重放期调用模型（`isReplaying()` 拦截）。
   - 真实回执严格区分 `suggested`（未改原稿）、`modified`（已提交未保存）、`saved`（宿主确认持久化后）、`discarded`、`aborted`、`failed`。

## 已验证结果

- **MoonBit 核心**：`bun run api && bun run gen:sdk && bun run check:moon` 通过；`modules/formats/` 下四格式 `p36_wbtest.mbt` 4/4 通过。
- **构建、静态门禁与本地打包**：`moon run tools/build-packages.mbtx && bun run check && bun run pack:sdk` 通过（全部 12 个 `@wasmoffice/*` 包 typecheck 0 错误、`oxlint` 741 文件 0 错误 0 警告、`format:check` 与 `check:lines` 通过；产出 10 个校验归档包，含 `@wasmoffice/ai-review`，`0.0.2` / ABI `19`）。
- **定向 Bun 集成测试**：35/35 通过（`p21-protocol-generator` 3、`p24-local-delivery` 5、`p30-distribution` 3、`p34-batches-plugins` 8、`p35-document-diff` 10、`p36-reviewable-ai-edits` 6，其中 P36 含 84 个断言）；修复 `recovery-journal.ts` 后重跑 `p24`/`p30`/`p34`/`p36` 22/22 通过（496 个断言）。
- **Playwright Chromium**：21/21 用例通过：
  - `tests/browser/p36-ai-review.spec.ts`：2/2（XLSX 离线零外部请求 + `MockAiTransport` 全流程 `suggested`/`modified`/`saved`/双击幂等/单步撤销/流中断/目标切换；PPTX 双页单页修复保留第 2 页字节与 `intentional-overlap`）。
  - `tests/browser/docx-tracking.spec.ts`：3/3（含 AI 显式作者 `AI Assistant` 修订保存重开后在内置修订面板通过 `Accept shown changes` 接受）。
  - `tests/browser/p34-plugins.spec.ts` 与 `tests/browser/wasmoffice-p15-4-crash-replay.spec.ts`（含 P34 原子批次崩溃重放与 P36 已批准 AI 编辑崩溃重放，`transportCalls === 1`）。

## 范围与未执行项

- **零默认模型/网络**：`@wasmoffice/ai-review` 不内置任何 LLM SDK、API key 或默认网络请求，需由宿主注入 `AiTransport`。
- **PDF 只读**：PDF 首批仅支持只读定位与审计，拒绝写入提案。
- **验收范围**：浏览器验收仅限 Chrome/Chromium；未执行外部 Office、其他浏览器引擎、全量套件、npm 发布或 `git commit`/`push`。
- **后续编排**：多入口 CLI/MCP 与 Agent 工具编排归 [P39](p39-agent-tools.md)。
