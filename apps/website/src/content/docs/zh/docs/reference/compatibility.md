---
title: 兼容性矩阵与限制
description: 浏览器内核要求、运行时支持范围、单格式体积预算与当前明确边界。
---

## 运行环境支持

| 宿主环境 | 当前状态 | 说明 |
| --- | --- | --- |
| Chrome / Chromium（WasmGC + OffscreenCanvas） | **已支持** | 桌面 Chromium 纳入 R4 分层 CI（`layer4-chromium-shards` 与 `layer4-chromium-only`） |
| Firefox | **已支持** | 桌面 Linux Firefox 纳入 R4 `layer4-cross-engine-linux-firefox` |
| macOS Safari（WebKit + `safaridriver`） | **已支持** | 由 Playwright WebKit（`layer4-cross-engine-macos-webkit`）与串行真实 `/usr/bin/safaridriver` 冒烟（`layer4-macos-safari-smoke`）覆盖 |
| Node.js >=24（ESM） | **已支持** | 已在 Node.js `26.15.1` 通过 24/24 项 P25–P29 检查、隔离安装与四格式往返，并在 `24.24.0` 通过运行时探测、四格式冒烟、`node:sqlite` WAL 与符号链接 CLI 检查 |
| Bun（无头服务端） | **无头服务端已验证** | 已在 Bun `1.5.0` 通过 24/24 项 P25–P29 检查；暂未声明浏览器、打包器或生产应用集成支持 |
| WebView2、WKWebView | **未验证** | 尚无对应宿主验证或支持结论 |
| Windows / Word 与 VoiceOver | 暂不在范围内 | 当前验收矩阵之外 |
| 独立 CLI（native） | **已发布（`0.0.6`）** | 4 平台二进制（GitHub Releases `.tar.gz`/`.zip`/`.deb`/`.rpm`）、Homebrew Tap（`elliothux/tap/wasmoffice`）、Scoop（`elliothux/scoop-bucket`）与 Winget（`elliothux.WasmOffice`，已提交 `microsoft/winget-pkgs#520957`） |
| Rust / Python / Go / Java / .NET / Dart / Ruby / Elixir 绑定 | **已发布（`0.0.6`；`pub.dev` 待补发）** | 在 4 平台 CI（`linux-x64`、`linux-arm64`、`darwin-arm64`、`windows-x64`；JDK 22+ 正式 FFM、`.NET 8+`）构建。crates.io、PyPI、Go Modules（`wasmoffice.dev/sdk@v0.0.6`；早期 `v0.0.5` 位于 `github.com/elliothux/wasmoffice/bindings/go@v0.0.5`）、Maven Central（已上传 Portal bundle）、NuGet、RubyGems 与 Hex.pm 已发布/推送；`pub.dev` `0.0.6` 待补发（Trusted Publishing 拒绝 `workflow_dispatch`） |
| Swift 绑定 | **已发布（`0.0.6`，macOS arm64）** | 在 `macos-15`（`darwin-arm64`）构建 `WasmOffice.xcframework.zip`，面向 SwiftPM（`https://wasmoffice.dev/wasmoffice.git` / `elliothux/wasmoffice-swift`，tag `0.0.6`） |
| `<wasmoffice-editor>` 自定义元素 | **已发布（`@wasmoffice/web-element@0.0.6`）** | 提供按格式隔离的 `<wasmoffice-{docx,xlsx,pptx,pdf}-editor>` 子路径；GPUI 与 Flutter 原型结论为 `defer` |
| 前端框架薄封装 | **已发布（`@wasmoffice/{react,vue,svelte,solid}@0.0.6`）** | React、Vue 3、Svelte 5 与 Solid 薄封装，统一暴露 `.`、`./docx`、`./xlsx`、`./pptx`、`./pdf` 与 `./collaboration` 子路径 |

## 构建与协议约束

- **单格式 Wasm 上限**：每个 `<format>.wasm` 经 `moon-wasm-opt -Oz` 优化后硬上限为 `16 MiB`（16,777,216 B）；`inspect.wasm`、`collaboration.wasm` 与 5 个 `*-import.wasm` 模块上限均为 `4 MiB`（4,194,304 B）。
- **协议覆盖**：536 项逻辑操作（449 公开 + 87 内部），全部 `typedRequest: true`。
- **ABI 版本**：当前为 **ABI 20**（使用 `js-string` 与 64 KiB 线性内存暂存区分块传字节）。
- **运行时清单**：拆分为 `assets.manifest.json`（`--no-fonts` 运行时 Wasm/Worker 产物）与 `fonts.manifest.json`（按需 SIL OFL-1.1 字体包，托管于 `https://fonts.wasmoffice.dev`），仅内置单个 `LiberationSans-Regular.ttf`（约 401 KiB）离线回退字体。
- **本地化**：默认编辑器 UI 当前内置 `zh-CN` 与 `en-US`；网站与示例支持五种语言（`en` / `zh` / `ja` / `ko` / `es`），文档支持中英文（其余语言自动回退至英文）。

## Wasm 引擎体积（`0.0.6`）

下表为来自线上 `@wasmoffice/wasm@0.0.6`（`dist/assets.manifest.json`）的 **Linux `0.0.6` 已发布体积**。全部 15 份运行时产物（11 份 Wasm 与 4 份 Worker，`version: "0.0.6"`、`abi: 20`）的体积和 SHA-256 与 `https://wasmoffice.dev/wasmoffice/assets.manifest.json` 及 `/wasmoffice/0.0.6/assets.manifest.json` 逐字节一致；Cloudflare 站侧因 `--no-fonts` 仅部署运行时资源，清单省略了 `bundledFontsManifestSha256`。此前已发布基线保留于 `internal/docs/releases/0.0.5.md`、`internal/docs/releases/0.0.4.md` 与 `internal/docs/releases/0.0.3.md`。

| 产物 | 精确字节 | 硬上限预算 |
| --- | ---: | ---: |
| `docx.wasm` | 5,592,223 | 16 MiB（16,777,216 B） |
| `xlsx.wasm` | 4,795,682 | 16 MiB（16,777,216 B） |
| `pptx.wasm` | 5,390,170 | 16 MiB（16,777,216 B） |
| `pdf.wasm` | 9,027,315 | 16 MiB（16,777,216 B） |
| `inspect.wasm` | 257,048 | 4 MiB（4,194,304 B） |
| `collaboration.wasm` | 407,912 | 4 MiB（4,194,304 B） |
| `odf-import.wasm` | 246,566 | 4 MiB（4,194,304 B） |
| `xml-packages-import.wasm` | 215,859 | 4 MiB（4,194,304 B） |
| `publication-import.wasm` | 208,832 | 4 MiB（4,194,304 B） |
| `legacy-import.wasm` | 320,541 | 4 MiB（4,194,304 B） |
| `iwork-import.wasm` | 187,344 | 4 MiB（4,194,304 B） |

## 验证与边界汇总

- **`0.0.6`（ABI `20`）包含范围**：
  - P55 按需字体系统：`@wasmoffice/fonts`、`wasmoffice/fonts`、拆分 `assets.manifest.json` / `fonts.manifest.json`、`https://fonts.wasmoffice.dev` 上的 8 个官方 SIL OFL-1.1 字体包（`v1.0.0`，38 字面，194.03 MiB）、TTC/OTC、OTF CFF/CFF2、Variable Fonts、`COLR v0/v1`、`sbix`、`CBDT/CBLC`，并按 Day-1 原则移除内部字体 `profile` 映射。
  - 前端框架薄封装与格式隔离：新增 `@wasmoffice/vue`（Vue 3）、`@wasmoffice/svelte`（Svelte 5）、`@wasmoffice/solid`（Solid），以及按格式隔离的 `<wasmoffice-{docx,xlsx,pptx,pdf}-editor>` 自定义元素子路径。
  - R4 跨浏览器五层分层 CI：`mode=full` 覆盖桌面 Chromium、Firefox、macOS Playwright WebKit 与串行真实 macOS Safari（`/usr/bin/safaridriver`）；`push` 执行方案 A 纯 Linux `fast` CI；Smart Nightly（`17 5 * * *`，`05:17 UTC`）跳过无改动的已验证 `main`。
  - 全平台分发：21 个 npm 包、9 个 `mooncakes.io` 模块 `0.0.6`、4 平台原生 CLI 与 9 种非 JS 语言绑定（含 Go 域名导入 `wasmoffice.dev/sdk@v0.0.6` 与 Swift `https://wasmoffice.dev/wasmoffice.git`）。
  - 延续自 `0.0.5` 的 P40–P52 能力：宿主服务提供方、PDF 签名、23 种外部格式导入器、XLSX 批量 UDF、自定义对象与实时 CRDT 协作（`bobzhang/yrs@0.1.7`、WOCB v1、PostgreSQL 17 + RustFS S3 + Redis 7）。
- **未执行、延后或暂不在范围内**：
  - `WebView2`、`WKWebView` 与 Bun 浏览器/打包器应用集成。
  - Windows / Word 与 VoiceOver 验收。
  - GPUI 与 Flutter 宿主原型（`defer`，待真机与 GPU 窗口验证）。
  - 多地域高可用 PostgreSQL/S3/Redis 集群与硬件掉电持久性测试。

## 明确暂不包含的能力

- VBA 宏执行（旧版 `.doc` / `.xls` / `.ppt` 现支持按需 `legacy-import.wasm` 尽力导入）。
- 内置远程 OCR、校对、Zotero、KMS/HSM 或 OCSP/CRL 服务（由宿主自行注入提供方、签名器与验签器）。
- 协作会话中的 PDF 正文编辑、换页/旋转、证书签署与永久脱敏（共享会话中默认禁止）。
