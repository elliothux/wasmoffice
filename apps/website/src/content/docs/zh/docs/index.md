---
title: wasmoffice 文档
description: 零依赖、高性能、可嵌入的开源 Office SDK 文档首页，覆盖 DOCX、XLSX、PPTX 与 PDF。
---

wasmoffice 是由单一 **MoonBit + WasmGC** 核心驱动的开源可嵌入 Office SDK。解析、编辑语义、公式重算、字形塑形、分页排版、绘制指令与 PDF 导出全部在浏览器或 Node.js 本地核心内完成，**零外部渲染服务依赖**。

> **状态声明**：版本 `0.0.6`（21 个 npm 包，9 个公开 MoonBit 模块，ABI `20`）覆盖 16 个分发渠道（含独立 CLI 与 9 种非 JS 语言绑定），项目仍为 WIP。浏览器端覆盖桌面端 **Chrome / Chromium**、**Firefox** 与 **macOS Safari**，服务端提供 **Node.js >=24 ESM** SDK。本版包含 P55 按需字体系统（`@wasmoffice/fonts`、`fonts.manifest.json`、`https://fonts.wasmoffice.dev`）、Vue 3 / Svelte 5 / Solid 薄包装、可选实时协作（P46–P52）、`@wasmoffice/web-element`（P54）、5 个按需外部格式导入器（P42）、宿主 OCR/校对/引文服务（P40）、PDF 验签与增量签署（P41）及自定义函数/嵌入对象（P43）。原生 C ABI 绑定覆盖 Rust、Python、Go（`wasmoffice.dev/sdk`）、Java、.NET、Dart、Swift、Ruby 与 Elixir（P44/P54）。

## 核心特性

- **无无头浏览器与渲染集群**：零依赖 Puppeteer、Chromium 或 LibreOffice 后台进程。
- **四格式原生编辑 + 23 种外部导入器**：DOCX、XLSX、PPTX 与 PDF 原生解析与写回；5 个可选 `*-import.wasm` 模块按需加载，覆盖 ODF、XML 包、出版/邮件、旧版二进制与 iWork。
- **可组合组件嵌入**：默认 Web UI 使用 React 19、open Shadow DOM、Tailwind CSS 与 Base UI，不使用 `iframe`。`@wasmoffice/vue`、`@wasmoffice/svelte` 与 `@wasmoffice/solid` 提供与 `@wasmoffice/react` 一致的薄封装（工作区已就绪，随下版 npm 发布）；`@wasmoffice/web-element` 为原生 JS 与 HTML 提供格式隔离的自定义元素。
- **按格式拆分与可选协作**：`docx.wasm`、`xlsx.wasm`、`pptx.wasm` 与 `pdf.wasm` 独立打包（单包上限 16 MiB），另提供按需加载的独立 `collaboration.wasm`（上限 4 MiB）。

## 推荐阅读

- 首次接入：[安装与跑通首个文档](/zh/docs/get-started/)
- 托管静态资产与字体：[静态资产与 wasmoffice-assets](/zh/docs/assets/)
- 生产安全与策略：[部署与 CSP 配置](/zh/docs/deployment/)
- 格式能力说明：[格式能力总览](/zh/docs/formats/)
- 嵌入与运行时：[React SDK](/zh/docs/sdks/react/) · [Web 与 Headless Worker](/zh/docs/sdks/web/) · [Node.js SDK](/zh/docs/sdks/node/) · [实时协作 SDK](/zh/docs/sdks/collaboration/) · [独立原生 CLI](/zh/docs/sdks/cli/) · [多语言绑定与 MoonBit](/zh/docs/sdks/bindings/)
- 在线演示：[可交互示例与源码](/zh/examples/)
