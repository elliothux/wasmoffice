---
title: 兼容性矩阵与限制
description: 浏览器内核要求、运行时支持范围、单格式体积预算与当前明确边界。
---

## 运行环境支持

| 宿主环境 | 当前状态 | 说明 |
| --- | --- | --- |
| Chrome / Chromium（WasmGC + OffscreenCanvas） | **已支持** | 已通过 `Google Chrome 158.0.8127.36`（`.tgz` 隔离包）与 `internal/test-lab/` Playwright Chromium `153.0.8010.12` 验证 |
| Node.js >=24（ESM） | **已支持** | 已在 Node.js `26.15.1` 通过 24/24 项 P25–P29 检查、`.tgz` 隔离安装与四格式往返，并在 `24.24.0` 通过运行时探测、四格式冒烟、`node:sqlite` WAL 与符号链接 CLI 检查 |
| Bun（无头服务端） | **无头服务端已验证** | 已在 Bun `1.5.0` 通过 24/24 项 P25–P29 检查；暂未声明浏览器、打包器或生产应用集成支持 |
| WebView2、Safari、WKWebView | **未验证** | 尚无对应宿主验证或支持结论 |
| Firefox | 暂不在范围内 | 未维护测试矩阵 |
| 独立 CLI（native） | **已发布（`0.0.5`）** | 4 平台二进制（GitHub Releases `.tar.gz`/`.zip`/`.deb`/`.rpm`）、Homebrew Tap（`elliothux/tap/wasmoffice`）、Scoop（`elliothux/scoop-bucket`）与 Winget PR `#518515` |
| Rust / Python / Go / Java / .NET / Dart / Ruby / Elixir 绑定 | **已发布（`0.0.5`）** | 已通过 4 平台 CI（`linux-x64`、`linux-arm64`、`darwin-arm64`、`windows-x64`；JDK 22+ 正式 FFM、`.NET 8+`）并发布至 crates.io、PyPI、Go Modules（`github.com/elliothux/wasmoffice/bindings/go@v0.0.5`；`v0.0.6+` 迁至 `wasmoffice.dev/sdk`）、Maven Central、NuGet、pub.dev、RubyGems 与 Hex.pm |
| Swift 绑定 | **已发布（`0.0.5`，macOS arm64）** | 已在 `macos-15`（`darwin-arm64`）验证 `WasmOffice.xcframework.zip` 并发布至 SwiftPM（`https://wasmoffice.dev/wasmoffice.git` / `elliothux/wasmoffice-swift` tag `0.0.5`） |
| `<wasmoffice-editor>` 自定义元素 | **已发布（`@wasmoffice/web-element@0.0.5`）** | Chromium 已覆盖 Vanilla JS、Vue 3、Svelte 5 与 Solid；GPUI 与 Flutter 原型结论为 `defer` |

## 构建与协议约束

- **单格式 Wasm 上限**：每个 `<format>.wasm` 经 `moon-wasm-opt -Oz` 优化后硬上限为 `16 MiB`（16,777,216 B）；`inspect.wasm`、`collaboration.wasm` 与 5 个 `*-import.wasm` 模块上限均为 `4 MiB`（4,194,304 B）。
- **协议覆盖**：512 项逻辑操作（449 公开 + 63 内部），全部 `typedRequest: true`。
- **ABI 版本**：当前为 **ABI 19**（使用 `js-string` 与 64 KiB 线性内存暂存区分块传字节）。
- **本地化**：默认编辑器 UI 当前内置 `zh-CN` 与 `en-US`；网站与示例支持五种语言（`en` / `zh` / `ja` / `ko` / `es`），文档支持中英文（其余语言自动回退至英文）。

## 已发布 Wasm 引擎体积

下表为 **已发布的 `0.0.5` Linux 体积**，已与 `@wasmoffice/wasm@0.0.5` 及 `https://wasmoffice.dev/wasmoffice/asset-manifest.json` 逐字节校验一致。此前已发布基线保留于 `internal/docs/releases/0.0.4.md` 与 `internal/docs/releases/0.0.3.md`。

| 产物 | 精确字节 | 硬上限预算 |
| --- | ---: | ---: |
| `docx.wasm` | 5,488,602 | 16 MiB（16,777,216 B） |
| `xlsx.wasm` | 4,843,159 | 16 MiB（16,777,216 B） |
| `pptx.wasm` | 5,293,049 | 16 MiB（16,777,216 B） |
| `pdf.wasm` | 9,002,052 | 16 MiB（16,777,216 B） |
| `inspect.wasm` | 264,135 | 4 MiB（4,194,304 B） |
| `collaboration.wasm` | 440,106 | 4 MiB（4,194,304 B） |
| `odf-import.wasm` | 255,612 | 4 MiB（4,194,304 B） |
| `xml-packages-import.wasm` | 224,069 | 4 MiB（4,194,304 B） |
| `publication-import.wasm` | 217,175 | 4 MiB（4,194,304 B） |
| `legacy-import.wasm` | 331,678 | 4 MiB（4,194,304 B） |
| `iwork-import.wasm` | 194,047 | 4 MiB（4,194,304 B） |

## 验证与边界汇总

- **`0.0.5` 已发布并验证范围**：
  - P40–P43：宿主 OCR/校对/引文服务、PDF 验签与增量签署、23 种外部格式导入器（5 个按需 Wasm 模块）、XLSX 批量 UDF 与四格式自定义对象。
  - P44 与 P54 全平台分发：17 个 npm 包（含 `@wasmoffice/web-element`）、8 个 `mooncakes.io` 模块 `0.0.5`、4 平台原生 CLI 与 9 种非 JS 语言绑定（Rust、Python、Go、Java 22+ 正式 FFM、.NET 8+、Dart FFI、macOS arm64 Swift、Ruby 与 Elixir）。
  - P45：`<wasmoffice-editor>` 自定义元素在 Chromium 验证（Vanilla、Vue 3、Svelte 5 与 Solid 消费工程）。
  - P46–P52：实时协作（`bobzhang/yrs@0.1.7`、WOCB v1、零依赖 `@wasmoffice/collaboration` 与 `@wasmoffice/collaboration-server`、分格式合并、React 协作 UI，以及真实 PostgreSQL 17 + RustFS v1.1.0 S3 + Redis 7 Docker 与 CI 联调）。
- **未执行、延后或暂不在范围内**：
  - `WebView2`、`Safari`、`WKWebView` 与 Bun 浏览器/打包器应用集成。
  - GPUI 与 Flutter 宿主原型（`defer`，待真机与 GPU 窗口验证）。
  - 多地域高可用 PostgreSQL/S3/Redis 集群与硬件掉电持久性测试。

## 明确暂不包含的能力

- VBA 宏执行（旧版 `.doc` / `.xls` / `.ppt` 现支持按需 `legacy-import.wasm` 尽力导入）。
- 内置远程 OCR、校对、Zotero、KMS/HSM 或 OCSP/CRL 服务（由宿主自行注入提供方、签名器与验签器）。
- 协作会话中的 PDF 正文编辑、换页/旋转、证书签署与永久脱敏（共享会话中默认禁止）。
