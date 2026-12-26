---
title: 兼容性矩阵与限制
description: 浏览器内核要求、运行时支持范围、单格式体积预算与当前明确边界。
---

## 运行环境支持

| 宿主环境 | 当前状态 | 说明 |
| --- | --- | --- |
| Chrome / Chromium（WasmGC + OffscreenCanvas） | **已支持** | 已通过 `Google Chrome 158.0.8127.36`（`.tgz` 隔离包）与 `test-lab/` Playwright Chromium `153.0.8010.12` 验证 |
| Node.js >=24（ESM） | **已支持** | 已在 Node.js `26.15.1` 通过 24/24 项 P25–P29 检查、`.tgz` 隔离安装与四格式往返，并在 `24.24.0` 通过运行时探测、四格式冒烟、`node:sqlite` WAL 与符号链接 CLI 检查 |
| Bun（无头服务端） | **无头服务端已验证** | 已在 Bun `1.5.0` 通过 24/24 项 P25–P29 检查；暂未声明浏览器、打包器或生产应用集成支持 |
| WebView2、Safari、WKWebView | **未验证** | 尚无对应宿主验证或支持结论 |
| Firefox | 暂不在范围内 | 未维护测试矩阵 |
| 独立 CLI（native） | 仓库已实现（P37） | 尚未发布独立二进制 |
| Rust / Python / Go / Java / .NET / Dart 绑定 | 仓库已实现（P44） | 已在 Linux x86_64 对 `libwasmoffice_native.so` 验证；尚未发布各语言注册表包 |
| Swift 绑定 | 未验证（P44） | 已提供源码与 SPM 清单；Linux 环境无 Swift 工具链 |
| `<wasmoffice-editor>` 自定义元素 | Chromium 已验证（P45） | GPUI 与 Flutter 原型结论为 `defer`（仅无头 Linux 验证） |

## 构建与协议约束

- **单格式 Wasm 上限**：每个 `<format>.wasm` 经 `moon-wasm-opt -Oz` 优化后硬上限为 `16 MiB`（16,777,216 B）；`inspect.wasm`、`collaboration.wasm` 与 5 个 `*-import.wasm` 模块上限均为 `4 MiB`（4,194,304 B）。
- **协议覆盖**：512 项逻辑操作（449 公开 + 63 内部），全部 `typedRequest: true`。
- **ABI 版本**：当前为 **ABI 19**（使用 `js-string` 与 64 KiB 线性内存暂存区分块传字节）。
- **本地化**：默认编辑器 UI 当前内置 `zh-CN` 与 `en-US`；网站与示例支持五种语言（`en` / `zh` / `ja` / `ko` / `es`），文档支持中英文（其余语言自动回退至英文）。

## 已发布 Wasm 引擎体积

下表为 **已发布的 `0.0.4` Linux 体积**，已与 `@wasmoffice/wasm@0.0.4` 及 `https://wasmoffice.dev/wasmoffice/asset-manifest.json` 逐字节校验一致。上一已发布基线 `0.0.3` 保留于 `docs/releases/0.0.3.md`。

| 产物 | 精确字节 | 硬上限预算 |
| --- | ---: | ---: |
| `docx.wasm` | 5,454,544 | 16 MiB（16,777,216 B） |
| `xlsx.wasm` | 4,810,045 | 16 MiB（16,777,216 B） |
| `pptx.wasm` | 5,254,680 | 16 MiB（16,777,216 B） |
| `pdf.wasm` | 8,988,653 | 16 MiB（16,777,216 B） |
| `inspect.wasm` | 264,135 | 4 MiB（4,194,304 B） |
| `collaboration.wasm` | 440,106 | 4 MiB（4,194,304 B） |
| `odf-import.wasm` | 255,612 | 4 MiB（4,194,304 B） |
| `xml-packages-import.wasm` | 224,069 | 4 MiB（4,194,304 B） |
| `publication-import.wasm` | 217,175 | 4 MiB（4,194,304 B） |
| `legacy-import.wasm` | 331,678 | 4 MiB（4,194,304 B） |
| `iwork-import.wasm` | 194,047 | 4 MiB（4,194,304 B） |

## 验证与边界汇总

- **`0.0.4` 已发布并验证范围**：
  - P40–P43：宿主 OCR/校对/引文服务、PDF 验签与增量签署、23 种外部格式导入器（5 个按需 Wasm 模块）、XLSX 批量 UDF 与四格式自定义对象。
  - P44：原生 C ABI 绑定（Rust、Python、Go、Java 21 FFM、.NET 10、Dart FFI），基于 Linux x86_64 `libwasmoffice_native.so`。
  - P45：`<wasmoffice-editor>` 自定义元素在 Chromium 验证（Vanilla、Vue、Svelte 示例）。
  - P46–P52：实时协作（`bobzhang/yrs@0.1.7`、WOCB v1、零依赖 `@wasmoffice/collaboration` 与 `@wasmoffice/collaboration-server`、分格式合并、React 协作 UI，以及真实 PostgreSQL 17 + RustFS v1.1.0 S3 + Redis 7 Docker 与 CI 联调）。
- **未执行、延后或暂不在范围内**：
  - `WebView2`、`Safari`、`WKWebView` 与 Bun 浏览器/打包器应用集成。
  - Swift 绑定在 macOS/iOS 或 Linux Swift 工具链上的验证。
  - GPUI 与 Flutter 宿主原型（`defer`，待真机与 GPU 窗口验证）。
  - 非 npm 分发渠道（原生 CLI 二进制、`crates.io`、PyPI、Maven、NuGet、`pub.dev`）及 `mooncakes` `0.0.2` 之后的更新。
  - 多地域高可用 PostgreSQL/S3/Redis 集群与硬件掉电持久性测试。

## 明确暂不包含的能力

- VBA 宏执行（旧版 `.doc` / `.xls` / `.ppt` 现支持按需 `legacy-import.wasm` 尽力导入）。
- 内置远程 OCR、校对、Zotero、KMS/HSM 或 OCSP/CRL 服务（由宿主自行注入提供方、签名器与验签器）。
- 协作会话中的 PDF 正文编辑、换页/旋转、证书签署与永久脱敏（共享会话中默认禁止）。
