---
title: 包与子路径索引
description: wasmoffice 全部公开工作区包、子路径导出与职责边界汇总。
---

以下 17 个包对应 `0.0.5`（ABI `19`）npm 发布矩阵。请安装同一版本，项目仍为 WIP。

| 包名 | 子路径 / 主要导出 | 职责 |
| --- | --- | --- |
| `@wasmoffice/react` | `./docx`、`./xlsx`、`./pptx`、`./pdf`、`./collaboration` | React 19 编辑器组件、命令式 `mountEditor` 与协作 UI |
| `@wasmoffice/web-element` | `.`、`./vue`、`./svelte`、`./solid` | `<wasmoffice-editor>` 自定义元素（内置 React 19 UI 与 Vue/Svelte/Solid 类型） |
| `@wasmoffice/node` | `Docx`、`Xlsx`、`Pptx`、`Pdf`、协作接口 | Node.js >=24 ESM 批处理、Worker 池、导入器、宿主服务、签名与协作副本 |
| `@wasmoffice/docx` | `./core`、`./headless`、`./web`、`./worker` | DOCX 类型、协议、同步/Worker 会话、差异、校对/引文与编辑宿主 |
| `@wasmoffice/xlsx` | `./core`、`./headless`、`./web`、`./worker`、`./udf-host` | XLSX 类型、协议、公式/UDF 重算宿主与 Worker |
| `@wasmoffice/pptx` | `./core`、`./headless`、`./web`、`./worker` | PPTX 类型、协议、演示编辑宿主、自定义对象与 Worker |
| `@wasmoffice/pdf` | `./core`、`./headless`、`./web`、`./worker` | PDF 阅读/编辑/OCR/签名/脱敏/转换宿主与 Worker |
| `@wasmoffice/wasm` | `.`、`./assets`、`./importers`、`./collaboration`、`./loader`、`wasmoffice-assets` | 单格式 WasmGC 引擎、`inspect.wasm`、`collaboration.wasm`、5 个导入器、加载器与静态资产 CLI |
| `@wasmoffice/web-core` | 内部/共享层 | 命令队列、原生输入、Canvas、通用 Renderer、宿主服务与覆盖层 |
| `@wasmoffice/ui` | 内部/共享层 | Shadow DOM 默认外壳、控件、本地化、插件宿主与主题 |
| `@wasmoffice/ai-review` | `.`、`./plugin` | 本地审计、隐私脱敏与可审阅 AI 修改插件 |
| `@wasmoffice/agent-core` | `.`、`./deck`、`./mcp-http` | 无 DOM Agent 工具目录、技能注册表、传输层与 HTTP MCP |
| `@wasmoffice/agent-mcp` | `.`、`./mcp`、`./cli`、`wasmoffice-agent` | 本地 stdio MCP 服务端、CLI、工作区守卫与 Node 适配器 |
| `@wasmoffice/copilot` | `.`、`./plugin` | 解耦的 Web/React AI Copilot 插件 |
| `@wasmoffice/dsh-wasmoffice` | `.` | 桥接工具目录、技能路由与审阅批准的 DSH 插件适配器 |
| `@wasmoffice/collaboration` | `.`、`./protocol`、`./presence`、`./types`、`./provider` | 零依赖 CRDT 客户端房间、WOCB v1 协议、在线状态与离线队列 |
| `@wasmoffice/collaboration-server` | `.`、`./protocol`、`./storage`、`./ws-server`、`./config`、`./cli`、`wasmoffice-collaboration` | 零依赖 Node.js >=24 协作服务端、存储适配器、CLI 与 `Dockerfile` |

`@wasmoffice/devtools` 为独立的开发期快照调试面板，不包含在发布归档内。
