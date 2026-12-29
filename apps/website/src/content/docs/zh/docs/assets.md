---
title: 静态资产与 wasmoffice-assets
description: 校验 ABI 20 与 SHA-256 摘要，托管单格式 WasmGC 引擎、Worker 与解耦字体清单。
---

`@wasmoffice/wasm` 提供 `wasmoffice-assets` CLI，将与当前构建完全匹配的引擎、Worker、单个离线兜底字体（`LiberationSans-Regular.ttf`，约 401 KiB）、许可声明、`assets.manifest.json` 与 `fonts/fonts.manifest.json` 复制到你的静态目录。

## 使用 CLI 复制资产

```sh
npx wasmoffice-assets copy --out public/wasmoffice
```

如需将所有字体托管在独立 CDN（例如 `https://fonts.wasmoffice.dev`），可传入 `--no-fonts`（仍校验源包 `bundledFontsManifestSha256` 摘要，但跳过复制 `fonts/` 并从部署清单移除该字段；输出 17 份校验文件）。

CLI 会校验版本、**ABI 20**、每个文件的 SHA-256 摘要以及锚定 `fonts/fonts.manifest.json` 的 `bundledFontsManifestSha256`。路径包含符号链接或越界时拒绝写入。

## 产物结构（21 份校验文件）

- `docx.wasm`、`xlsx.wasm`、`pptx.wasm`、`pdf.wasm`（单格式引擎，硬上限 16 MiB）
- `inspect.wasm`（格式探测模块，上限 4 MiB）
- `collaboration.wasm`（按需加载的 CRDT 协作核心，上限 4 MiB；单用户编辑器不会拉取）
- `odf-import.wasm`、`xml-packages-import.wasm`、`publication-import.wasm`、`legacy-import.wasm`、`iwork-import.wasm`（按需外部格式导入器，单项上限 4 MiB）
- `docx-worker.js`、`xlsx-worker.js`、`pptx-worker.js`、`pdf-worker.js`
- `fonts/LiberationSans-Regular.ttf`、`fonts/fonts.manifest.json`（v1）、`fonts/LICENSE-OFL.txt`、`fonts/NOTICE`，以及 `adobe-cmaps.LICENSE`
- `assets.manifest.json` 运行时清单（不含 `fonts`、`defaultProfile`、`profile` 字段）

## 浏览器加载与校验

默认情况下，React 编辑器与 `mountEditor` 会通过 `resolveBrowserResources` 读取同源 `/wasmoffice/assets.manifest.json`，逐项核对版本、ABI、字节摘要与 `bundledFontsManifestSha256` 信任锚点；字体目录与字体字节通过 `@wasmoffice/fonts` 按需加载。

如需自定义加载路径，可以显式传入 `resources`：

```ts
import { loadDocumentAssets } from "@wasmoffice/wasm/assets";

const assets = await loadDocumentAssets(
  "docx",
  new URL("/wasmoffice/", location.href),
);
```

## 可选官方远程字体包（`fonts.wasmoffice.dev`）

WasmOffice 默认保持严格离线，仅使用随包单个兜底字体 `LiberationSans-Regular.ttf`。`wasmoffice.dev` 主站自身不托管任何字体文件，而是通过 `staticAssets({ directory, fontSources: [officialFontPacks(...)] })` 全部从 `https://fonts.wasmoffice.dev` 按需加载。如需按需加载可选的 SIL OFL-1.1 扩展字体包（全部 `OS/2.fsType == 0`，托管于 Cloudflare R2，已启用 1 年 `immutable` 强缓存与 CORS），请显式传入 `OFFICIAL_FONT_ORIGIN` 与 `OFFICIAL_FONT_PACK_VERSION`。`@wasmoffice/fonts` 会自动使用内置的 `OFFICIAL_FONT_PACK_DIGESTS` 校验每个 `fonts.manifest.json` 的 SHA-256 摘要：

```ts
import {
  OFFICIAL_FONT_ORIGIN,
  OFFICIAL_FONT_PACK_VERSION,
  officialFontPacks,
} from "@wasmoffice/fonts";

const fontSource = officialFontPacks({
  origin: OFFICIAL_FONT_ORIGIN,
  version: OFFICIAL_FONT_PACK_VERSION,
  packs: ["office-latin-metrics", "cjk-sc", "emoji-color"],
});
```

已发布的 v1.0.0 字体包（路径 `https://fonts.wasmoffice.dev/1.0.0/<packId>/fonts.manifest.json`）：

| 包名 (`packId`)        |      大小 | 主要内容                                                                                                                                                       |
| ---------------------- | --------: | -------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `office-latin-metrics` |  7.37 MiB | Carlito（Calibri）、Caladea（Cambria）、Liberation Serif（Times New Roman）、Liberation Mono（Courier New）、Gelasio（Georgia）、Noto Sans Symbols / Symbols 2 |
| `cjk-sc`               | 90.24 MiB | Noto Sans SC VF、Noto Serif SC VF、霞鹜文楷 Regular / Medium                                                                                                   |
| `emoji-color`          | 10.23 MiB | Noto Color Emoji（`CBDT/CBLC`）                                                                                                                                |
| `cjk-tc`               | 27.46 MiB | Noto Sans TC VF、Noto Serif TC VF                                                                                                                              |
| `cjk-jp`               | 22.09 MiB | Noto Sans JP VF、Noto Serif JP VF                                                                                                                              |
| `cjk-kr`               | 32.63 MiB | Noto Sans KR VF、Noto Serif KR VF                                                                                                                              |
| `scripts-global`       |  1.73 MiB | Noto Sans Arabic / Hebrew / Thai / Devanagari VF                                                                                                               |
| `math-extended`        |  2.28 MiB | STIX Two Math Regular、STIX Two Text VF / Italic VF                                                                                                            |

同一构建的 `.js`、Worker、`.wasm` 与字体必须同时发布；不同版本禁止混用缓存。继续查阅 [部署与 CSP 配置](/zh/docs/deployment/)。
