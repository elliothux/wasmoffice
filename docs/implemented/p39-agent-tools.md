# P39 Agent 工具、MCP 与 Copilot

跨入口使用同一套授权工具，按步骤生成与复核。

状态为 `implemented`（已随 `0.0.3` 发布至 npm 并部署 Cloudflare Workers Builds，Full CI `51774741710` 通过；AI 公式待 P43）。功能优先级 P2。依赖 [P36](p36-reviewable-ai-edits.md)、[P37](p37-native-cli.md)。对应 [#4](https://github.com/elliothux/wasmoffice/issues/4)。[实施顺序与交付规则](../references/roadmap.md#实施与完成口径) · [定向检查](../references/testing.md)

## 实现与产物

- **`@wasmoffice/agent-core`**：纯 TypeScript、零 DOM 生态包（无 `node:*` 或 `react` 依赖），提供统一工具目录与策略门禁（能力/格式/文档/工作区校验、超时与字节预算、`compact`/`full` 投影）、P28 版本化引用校验、不可信文档边界隔离与防注入清洗、`SkillRegistry`（YAML frontmatter 剥离、去重、`routeRank` 升序、仅按需加载已批准技能）、OpenAI 兼容流式/取消传输（含 `deepseek` 预设与密钥脱敏）、录制/零付费重放传输、`AgentOrchestrator`（回执核对、调用与回执去重、可查看可撤回的设置与记忆）、`deck_*` 演示稿规划与审计引擎（风格/大纲/声明式与 SVG 编译、几何与对比度审计、脱敏禁图与裁剪）、以及纯 Web 标准的 P39.5 Streamable HTTP MCP 处理器。
- **`@wasmoffice/agent-mcp`**：Node CLI（`wasmoffice-agent`）、stdio JSON-RPC 2.0 MCP 服务、`WorkspaceGuard` 规范路径隔离、技能文件系统加载器，以及复用 `@wasmoffice/node` 与 P27/P38 渲染器的文档与真实 PPTX 构建适配。
- **`@wasmoffice/copilot`**：解耦的 `ReactEditorPlugin` 交互包，支持可配置 Provider / Base URL / Model / API Key（密码输入脱敏）、任务流式面板、演示稿进度与编号缩略图、选区快捷操作、斜杠命令、IME 安全内联建议（Tab 接受、Esc 放弃）、版本化引用跳转、DOCX 修订与 XLSX/PPTX 候选差异审批及一步撤销。
- **`@wasmoffice/dsh-wasmoffice`**：解耦 DSH 插件，提供 `cordis.patch.yml`、`wasmoffice-skills` / `wasmoffice-tools` 导出、`OFFICE_ROUTE_RANK`、`activationGate` 延迟披露、写操作审批与结构化 `Error [CODE]` 映射。
- **`skills/`**：5 份捆绑技能（`office`、`office-docx`、`office-xlsx`、`office-pptx`、`wasmoffice-slides`），含 `design-system.md`、`layout-patterns.md`、`visual-checklist.md`、5 套与代码同源的 `themes.json` 以及 16 枚 24×24 SVG 图标。
- **`apps/website`**：`wasmoffice.dev` Cloudflare Worker 接入 `/mcp` 与 `/api/mcp` 路由，复用 `@wasmoffice/agent-core` Streamable HTTP MCP 处理器，提供 Bearer 认证、Origin 白名单、`Mcp-Session-Id` 会话隔离与 `DELETE`/`notifications/cancelled` 取消，并内联捆绑 5 份技能。

## 已验证结果

- `test-lab/` 集成测试：`bun test tests/integration/p39-agent-tools.test.ts tests/integration/p39-dsh-and-http.test.ts`（6/6 通过），覆盖 CLI、stdio MCP、Streamable HTTP MCP、构建后的 Cloudflare Worker、Copilot 控制器、DSH 插件以及 3 页演示稿缺页拒绝、单页修复、脱敏禁图与零付费重放。
- Chromium Playwright 浏览器测试：`bunx playwright test tests/browser/p39-copilot.spec.ts --reporter=list`（2/2 通过）。
- `deepseek-flash` 真实端到端冒烟验证（5 类交付物全通）与 3 轮同 Prompt 5 页 PPT 对比优化：第 3 轮 5/5 页 `0` 审计错误 / `0` 警告 / `0` 偏色，真实 `.pptx` 原生光栅化出图对比 `dsh-univer-office` 视觉与信息层级达标。
- 根工作区 `moon run tools/build-packages.mbtx`、`bun run check`、`bun run pack:sdk`（14 份同版 `0.0.2` / ABI 19 归档）及 `bun run --filter @wasmoffice/website build` 均通过。

## 已知边界

- `AI.EXTRACT`、`AI.CLASSIFY`、`AI.TRANSLATE` 表格函数按计划待 [P43](../p43-functions-and-objects.md) 交付后接入。
- 4 个新增生态包（`@wasmoffice/agent-core`、`@wasmoffice/agent-mcp`、`@wasmoffice/copilot`、`@wasmoffice/dsh-wasmoffice`）已随 `0.0.3` 发布至 npm（`latest: 0.0.3`，带 Sigstore provenance）。
- `apps/website` 的 `/mcp` 与 `/api/mcp` 端点已在本地构建与 Worker 实测通过；`wasmoffice.dev` 已随 Cloudflare Workers Builds（部署 `145b3765-c3ee-4e8b-bcd6-78a4b202db5d`）自动上线。
