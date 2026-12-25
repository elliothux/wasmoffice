---
title: 包与子路径索引
description: wasmoffice 全部公开工作区包、子路径导出与职责边界汇总。
---

以下 14 个包已在 npm 发布 `0.0.3`。请安装同一版本，项目仍为 WIP。

| 包名 | 子路径 / 主要导出 | 职责 |
| --- | --- | --- |
| `@wasmoffice/react` | `./docx`、`./xlsx`、`./pptx`、`./pdf` | React 19 编辑器组件与命令式 `mountEditor` |
| `@wasmoffice/node` | `Docx`、`Xlsx`、`Pptx`、`Pdf` | Node.js 26 ESM 批处理与 Worker 池 |
| `@wasmoffice/docx` | `./core`、`./headless`、`./web`、`./worker` | DOCX 类型、协议、同步/Worker 会话与编辑宿主 |
| `@wasmoffice/xlsx` | `./core`、`./headless`、`./web`、`./worker` | XLSX 类型、协议、公式重算宿主与 Worker |
| `@wasmoffice/pptx` | `./core`、`./headless`、`./web`、`./worker` | PPTX 类型、协议、演示编辑宿主与 Worker |
| `@wasmoffice/pdf` | `./core`、`./headless`、`./web`、`./worker` | PDF 阅读/编辑/脱敏/转换宿主与 Worker |
| `@wasmoffice/wasm` | `.`、`./assets`、`./loader`、`wasmoffice-assets` | 单格式 WasmGC 引擎、加载器与静态资产 CLI |
| `@wasmoffice/web-core` | 内部/共享层 | 命令队列、原生输入、Canvas 与通用 Renderer |
| `@wasmoffice/ui` | 内部/共享层 | Shadow DOM 默认外壳、控件、本地化与主题 |
| `@wasmoffice/ai-review` | `.`、`./plugin` | 本地审计、隐私脱敏与可审阅 AI 修改插件 |
| `@wasmoffice/agent-core` | `.`、`./deck`、`./mcp-http` | 无 DOM Agent 工具目录、技能注册表、传输层与 HTTP MCP |
| `@wasmoffice/agent-mcp` | `.`、`./mcp`、`./cli`、`wasmoffice-agent` | 本地 stdio MCP 服务端、CLI、工作区守卫与 Node 适配器 |
| `@wasmoffice/copilot` | `.`、`./plugin` | 解耦的 Web/React AI Copilot 插件 |
| `@wasmoffice/dsh-wasmoffice` | `.` | 桥接工具目录、技能路由与审阅批准的 DSH 插件适配器 |

`@wasmoffice/devtools` 为独立的开发期快照调试面板，不包含在发布归档内。
