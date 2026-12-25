---
title: wasmoffice 文档总览
description: 零依赖、高性能的可嵌入 Office SDK 文档入口，覆盖 DOCX、XLSX、PPTX 与 PDF。
---

wasmoffice 是一个由单一 **MoonBit + WasmGC** 核心驱动的开源嵌入式 Office SDK。它将文档解析、编辑语义、公式重算、字体塑形、分页布局、绘制指令与 PDF 导出全部收敛在同一核心内，在浏览器与 Node.js 中**零外部渲染服务依赖**本地运行。

> **状态声明**：`0.0.3`（14 个 npm 包）为待发布候选，项目仍为 WIP。浏览器端优先支持 **Chrome / Chromium**，服务端提供 **Node.js 26 ESM** SDK。原生 C ABI、CLI（P37）与 Rust `tiny-skia` 栅格器（P38）已在仓库实现；Go、Python、Swift 绑定仍处于路线图规划中。

## 核心特点

- **无需无头浏览器或后端渲染集群**：不依赖 Puppeteer、Chromium 或 LibreOffice 守护进程。
- **四类格式原生编辑**：DOCX、XLSX、PPTX、PDF 均按原生格式模型解析与写回，不以 HTML 近似转换代替原文件。
- **组件级可组合嵌入**：默认 Web UI 使用 React 19、open Shadow DOM、Tailwind CSS 与 Base UI，非 `iframe` 方案。
- **按格式独立拆包**：分别分发 `docx.wasm`、`xlsx.wasm`、`pptx.wasm`、`pdf.wasm`，单格式产物严格控制在 16 MiB 上限内。

## 推荐阅读路径

- 首次接入：[安装与跑通首个文档](/zh/docs/get-started/)
- 托管静态资产与字体：[静态资产与 wasmoffice-assets](/zh/docs/assets/)
- 生产安全与策略：[部署与 CSP 配置](/zh/docs/deployment/)
- 查看格式支持范围：[格式能力总览](/zh/docs/formats/)
- 接入编辑器组件：[React SDK](/zh/docs/sdks/react/) · [Web 与 Headless Worker](/zh/docs/sdks/web/) · [Node.js SDK](/zh/docs/sdks/node/)
- 直接上手体验：[在线示例与源码库](/zh/examples/)
