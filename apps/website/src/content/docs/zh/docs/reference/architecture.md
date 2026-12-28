---
title: 架构与多语言路线图
description: MoonBit 核心与宿主职责分工、渲染管线以及从 WasmGC 到多语言原生绑定的演进路线。
---

## 核心与宿主分工

wasmoffice 遵循“**文档逻辑尽可能归 MoonBit，平台适配保持薄层**”的原则：

| 层次 | MoonBit / WASM 核心 | TypeScript / 宿主 |
| --- | --- | --- |
| 文件与模型 | ZIP/OPC、XML、权威状态、对象标识 | 输入字节获取、输出保存 |
| 编辑与计算 | 命令语义、公式依赖图、撤销重做 | 采集事件并转换为命令 |
| 排版与绘制 | 字体塑形、分页、命中、编码 `FlatSceneBuffer` | Canvas / OffscreenCanvas 执行绘制、位图解码 |
| 平台与 UI | — | DOM、IME 生命周期、剪贴板、无障碍、Shadow DOM 外壳 |

## 渲染与传输路径

四个格式均由 MoonBit 直接编码 `FlatSceneBuffer`（含语义节点标识、脏区边界与指令偏移）。Worker 内使用 `OffscreenCanvas` 栅格化静态底图与脏区，主线程叠层绘制光标与选区，避免整页重绘。

## 多语言与外围路线图

- **已完成核心与生态基线（`0.0.6`）**：P0–P55 与 R4 已完成各自声明范围（21 个 npm 包，9 个公开 MoonBit 模块，ABI `20`）。
- P25–P31 覆盖大表、统一入口、无 DOM 绘制、结构化提取、运行时嵌入、npm 分发与视口交互。
- P32–P39 覆盖标记导入、模板、原子事务与插件、比较、AI 审阅、原生 C ABI/CLI（P37）、Rust `tiny-skia` 栅格器（P38）及 Agent 工具/MCP/Copilot（P39）。
- P40–P45 覆盖宿主 OCR/校对/引文服务、PDF 签名、5 个按需外部导入器（23 种格式）、自定义函数与对象、多语言 C ABI 绑定以及 `<wasmoffice-editor>` 客户端适配研究（GPUI/Flutter 延后）。
- P46–P52 交付实时协作：独立 `collaboration.wasm`（`bobzhang/yrs@0.1.7`）、`@wasmoffice/collaboration`、`@wasmoffice/collaboration-server`、分格式合并（XLSX/DOCX/PPTX/PDF）、`@wasmoffice/react/collaboration` 以及经 Docker 与 CI 验证的 PostgreSQL 17 + RustFS（S3）+ Redis 7 存储适配器。
- P54 交付全平台分发：统一 `WasmOffice` 命名、产品化 `@wasmoffice/web-element`、四平台原生库（`linux-x64`、`linux-arm64`、`darwin-arm64`、`windows-x64`）、9 种非 JS 绑定（含 Ruby 与 Elixir）、CLI 打包及 Infisical OIDC CI/Release 流程。
