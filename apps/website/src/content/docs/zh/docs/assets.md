---
title: 静态资产与 wasmoffice-assets
description: 校验 ABI 19 与 SHA-256 摘要，托管单格式 WasmGC 引擎、Worker 与字体资源。
---

`@wasmoffice/wasm` 提供 `wasmoffice-assets` CLI，将与当前构建完全匹配的引擎、Worker、随包字体、许可声明与 `asset-manifest.json` 复制到你的静态目录。

## 使用 CLI 复制资产

```sh
npx wasmoffice-assets copy --out public/wasmoffice
```

CLI 会校验版本、**ABI 19** 以及每个文件的 SHA-256 摘要。路径包含符号链接或越界时拒绝写入。

## 产物结构（26 份校验文件）

- `docx.wasm`、`xlsx.wasm`、`pptx.wasm`、`pdf.wasm`（单格式引擎，硬上限 16 MiB）
- `inspect.wasm`（格式探测模块，上限 4 MiB）
- `collaboration.wasm`（按需加载的 CRDT 协作核心，上限 4 MiB；单用户编辑器不会拉取）
- `odf-import.wasm`、`xml-packages-import.wasm`、`publication-import.wasm`、`legacy-import.wasm`、`iwork-import.wasm`（按需外部格式导入器，单项上限 4 MiB）
- `docx-worker.js`、`xlsx-worker.js`、`pptx-worker.js`、`pdf-worker.js`
- `fonts/` 随包字体与对应许可文件，以及 `adobe-cmaps.LICENSE`
- `asset-manifest.json` 清单文件

## 浏览器加载与校验

默认情况下，React 编辑器与 `mountEditor` 会通过 `resolveBrowserResources` 读取同源 `/wasmoffice/asset-manifest.json`，逐项核对版本、ABI 与字节摘要。

如需自定义加载路径，可以显式传入 `resources`：

```ts
import { loadDocumentAssets } from "@wasmoffice/wasm/assets";

const assets = await loadDocumentAssets(
  "docx",
  new URL("/wasmoffice/", location.href),
);
```

同一构建的 `.js`、Worker、`.wasm` 与字体必须同时发布；不同版本禁止混用缓存。继续查阅 [部署与 CSP 配置](/zh/docs/deployment/)。
