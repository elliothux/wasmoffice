---
title: 兼容性矩阵与限制
description: 浏览器内核要求、运行时支持范围、单格式体积预算与当前明确边界。
---

## 运行环境支持

| 宿主环境 | 当前状态 | 说明 |
| --- | --- | --- |
| Chrome / Chromium（WasmGC + OffscreenCanvas） | **已支持** | 已通过 `Google Chrome 158.0.8127.36`（`.tgz` 隔离包）与 `test-lab/` Playwright Chromium `153.0.8010.12` 验证 |
| Node.js 26（ESM） | **已支持** | 已在 Node.js `26.15.1` 通过 24/24 项 P25–P29 检查、`.tgz` 隔离安装与四格式往返 |
| Bun（无头服务端） | **无头服务端已验证** | 已在 Bun `1.5.0` 通过 24/24 项 P25–P29 检查；暂未声明浏览器、打包器或生产应用集成支持 |
| WebView2、Safari、WKWebView | **未验证** | 尚无对应宿主验证或支持结论 |
| Firefox | 暂不在范围内 | 未维护测试矩阵 |
| 独立 CLI（native） | 规划中（P37） | 尚未发布 |
| Go / Rust / Python / Swift 绑定 | 规划中（P44） | 基于同一 MoonBit 核心 + native C ABI |

## 构建与协议约束

- **单格式 Wasm 上限**：每个 `<format>.wasm` 经 `moon-wasm-opt -Oz` 优化后硬上限为 `16 MiB`（16,777,216 B）；`inspect.wasm` 上限为 `4 MiB`（4,194,304 B）。
- **协议覆盖**：418 项操作（355 公开 + 63 内部），全部 `typedRequest: true`。
- **ABI 版本**：当前为 **ABI 19**（使用 `js-string` 与 64 KiB 线性内存暂存区分块传字节）。
- **本地化**：默认编辑器 UI 当前内置 `zh-CN` 与 `en-US`；网站与示例支持五种语言（`en` / `zh` / `ja` / `ko` / `es`），文档支持中英文（其余语言自动回退至英文）。

## 当前 Wasm 引擎体积

下表精确字节数取自已发布的 Linux `0.0.2` `asset-manifest.json`（与 `@wasmoffice/wasm@0.0.2` 及 `https://wasmoffice.dev/wasmoffice/asset-manifest.json` 逐字节一致）。这些数值代表 Wasm 产物体积，不同于各 npm 包的 `unpackedSize`。

| 产物 | 精确字节 | 约合体积 | 硬上限预算 |
| --- | --- | --- | --- |
| `docx.wasm` | 5,140,963 | 4.90 MiB | 16 MiB（16,777,216 B） |
| `xlsx.wasm` | 4,582,525 | 4.37 MiB | 16 MiB（16,777,216 B） |
| `pptx.wasm` | 5,065,654 | 4.83 MiB | 16 MiB（16,777,216 B） |
| `pdf.wasm` | 8,778,356 | 8.37 MiB | 16 MiB（16,777,216 B） |
| `inspect.wasm` | 210,032 | 205.1 KiB | 4 MiB（4,194,304 B） |

## 工作区 P25–P30 验证状态

- **本地工作树已验证**：
  - **Node.js `26.15.1`（ESM）**：24/24 项 P25–P29 检查与隔离 `.tgz` 安装均通过（0 个符号链接、四格式往返、`examples/node-sdk` 类型检查通过）。`inspect(filePath, { maxBytes })` 遵循 `NodeOpenOptions.maxBytes`（非区间读取硬上限；超出阈值改为受 `budget.maxReadBytes` 限制的区间读取）。
  - **Bun `1.5.0`**：24/24 项 P25–P29 检查通过（`probeRuntime` 返回 `runtime.kind: "bun"`，结果与 Node.js `26.15.1` 一致）；无头服务端套件之外的浏览器、打包器与生产应用集成暂不作支持声明。
  - **浏览器（`Google Chrome 158.0.8127.36`）+ React `19.3.1` + Vite `8.3.5`**：基于本地隔离 `.tgz` 安装验证通过（0 个符号链接、`wasmoffice-assets` 复制 20 项资产、清单与字体负向校验被拒绝、`OfficeViewer` 只读模式拦截保存与编辑且仅拉取 `inspect.wasm` + `docx.wasm`、`OfficeEditor` 依次切换 `DOCX -> XLSX -> PDF` 无控制台或页面错误、`reveal()` 高亮正常渲染且按 `Escape` 清除）。
  - **核心能力**：`inspect` 探测与 `openDocument` 自动识别；纯 CPU 无头 `render`、`renderThumbnail` 与 `renderPages`；流式 `blocks`、`rows`、`searchText` 接口与 `DocumentLocation` 定位；`probeRuntime`、统一 React 组件 `OfficeEditor` / `OfficeViewer` 与四格式 `reveal()`；`host-bridge` 宿主桥接与 ZIP64 流式写入器。
- **`test-lab/` 已检出并验证（`elliothux/wasmoffice-test` @ `628e10c59f807f60be8432828a0fb165758307d2`）**：
  - **执行环境**：Playwright Chromium `153.0.8010.12`、`xmllint 20914`、`qpdf 11.9.0`、`pdftotext 24.02.0`、`ffmpeg`。
  - **单测与集成套件通过**：`p21-protocol-generator`（3/3，438 项操作）、`engine-loader` / `worker-output` / `command-queue` / `editor-store`（全通过）、`node-sdk`（7/7）、`node-sdk-regressions`（7/7）、`ui-package`（3/3，3109 次断言）、`p24-local-delivery`（5/5）、`p25-p29-sdk`（5/5，334 次断言）、`p30-distribution`（3/3，71 次断言）。
  - **Playwright Chromium 套件通过**：`p26-p30-unified-sdk`（4/4）、`p24-cross-end-delivery`（6/6）、`p23-sdk-lifecycle`（7/7）、`p23-regressions`（3/3）、`react-sdk`（2/2）、`sdk-deployment`（2/2）、`p15-2-stream`（4/4）、`p15-http-range`（6/6）、`wasmoffice-p15-4-checkpoint`（5/5）、`wasmoffice-p15-4-crash-replay`（12/12）。
  - **静态检查通过**：`typecheck`（0 错误）、`lint`（1128 个文件，0 警告/错误）、`format:check`、`check:lines`。
  - **发现并修复的回归**：`packages/ui/src/singleton.ts` 恢复 Node/SSR 场景 `globalThis` 单例保护；`packages/node/src/pool.ts` 恢复 P22 `close()` 队列排空。
- **未执行、延后或暂不在范围内**：
  - 全量私有闭环（`bun run test`）与外部上游语料原件。
  - `WebView2`、`Safari`、`WKWebView` 与 Bun 浏览器/打包器应用集成。
  - `mooncakes` 发布 `wasmoffice/bridge`（依赖 5 个私有内部模块）。
  - `0.0.2` 之后的 Cloudflare 部署与非 npm 分发渠道。
  - `modules/core/src/archive/package.mbt` 读取侧 ZIP64 data-descriptor 防护。

## 明确暂不包含的能力

- VBA 宏执行、完整历史二进制格式（`.doc` / `.xls` / `.ppt`）。
- OCR（P40）、PDF 数字证书验签与签名（P41）、审阅式 AI 编辑（P36）、多人协同合并（P46 / P47）。
