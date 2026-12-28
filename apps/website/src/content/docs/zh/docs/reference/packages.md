---
title: 包与子路径索引
description: wasmoffice 全部公开工作区包、子路径导出与职责边界汇总。
---

以下 17 个包均已于 `0.0.5`（ABI `19`）发布至 npm。请安装同一版本，项目仍为 WIP。

| 包名 | 子路径 / 主要导出 | 职责 |
| --- | --- | --- |
| `@wasmoffice/react` | `./bridge`、`./docx`、`./xlsx`、`./pptx`、`./pdf`、`./collaboration` | React 19 编辑器组件、挂载桥接器、命令式 `mountEditor` 与协作 UI |
| `@wasmoffice/vue` | `.`、`./docx`、`./xlsx`、`./pptx`、`./pdf`、`./collaboration` | Vue 3 薄封装组件与组合式 API，对齐 `@wasmoffice/react`（工作区已就绪，随下版 npm 发布） |
| `@wasmoffice/svelte` | `.`、`./docx`、`./xlsx`、`./pptx`、`./pdf`、`./collaboration` | Svelte 5 薄封装组件与可读 store，对齐 `@wasmoffice/react`（工作区已就绪，随下版 npm 发布） |
| `@wasmoffice/solid` | `.`、`./docx`、`./xlsx`、`./pptx`、`./pdf`、`./collaboration` | Solid 薄封装组件与 accessor，对齐 `@wasmoffice/react`（工作区已就绪，随下版 npm 发布） |
| `@wasmoffice/web-element` | `.`、`./docx`、`./xlsx`、`./pptx`、`./pdf` | `<wasmoffice-editor>` 与按格式隔离的 `<wasmoffice-{docx,xlsx,pptx,pdf}-editor>` 自定义元素 |
| `@wasmoffice/node` | `Docx`、`Xlsx`、`Pptx`、`Pdf`、协作接口 | Node.js >=24 ESM 批处理、Worker 池、导入器、宿主服务、签名与协作副本 |
| `@wasmoffice/docx` | `./core`、`./headless`、`./web`、`./worker` | DOCX 类型、协议、同步/Worker 会话、差异、校对/引文与编辑宿主 |
| `@wasmoffice/xlsx` | `./core`、`./headless`、`./web`、`./worker`、`./udf-host` | XLSX 类型、协议、公式/UDF 重算宿主与 Worker |
| `@wasmoffice/pptx` | `./core`、`./headless`、`./web`、`./worker` | PPTX 类型、协议、演示编辑宿主、自定义对象与 Worker |
| `@wasmoffice/pdf` | `./core`、`./headless`、`./web`、`./worker` | PDF 阅读/编辑/OCR/签名/脱敏/转换宿主与 Worker |
| `@wasmoffice/fonts` | `.`、`./node`、`./dsh` | 按需 `fonts.manifest.json`（v1）校验、`FontHub` 单飞去重及离线随包/本地/系统/DSH/HTTP 字体适配器（工作区已就绪，随下版 npm 发布） |
| `@wasmoffice/wasm` | `.`、`./assets`、`./importers`、`./collaboration`、`./loader`、`wasmoffice-assets` | 单格式 WasmGC 引擎、`inspect.wasm`、`collaboration.wasm`、5 个导入器、加载器与静态资产 CLI |
| `@wasmoffice/web-core` | 内部/共享层 | 命令队列、原生输入、Canvas、通用 Renderer、宿主服务与覆盖层 |
| `@wasmoffice/ui` | 内部/共享层 | Shadow DOM 默认外壳、控件、本地化、插件宿主与主题 |
| `@wasmoffice/ai-review` | `.`、`./plugin` | 本地审计、隐私脱敏与可审阅 AI 修改插件 |
| `@wasmoffice/agent-core` | `.`、`./deck`、`./mcp-http` | 无 DOM Agent 工具目录、技能注册表、传输层与 HTTP MCP |
| `@wasmoffice/agent-mcp` | `.`、`./mcp`、`./cli`、`wasmoffice-agent` | 本地 stdio MCP 服务端、CLI、工作区守卫与 Node 适配器 |
| `@wasmoffice/copilot` | `.`、`./plugin` | 解耦的 Web/React AI Copilot 插件 |
| `@wasmoffice/dsh-wasmoffice` | `.` | 桥接工具目录、技能路由与审阅批准的 DSH 插件适配器 |
| `@wasmoffice/collaboration` | `.`、`./protocol`、`./presence`、`./types`、`./provider` | 零依赖 CRDT 客户端房间、WOCB v1 协议、在线状态与离线队列 |
| `@wasmoffice/collaboration-server` | `.`、`./protocol`、`./storage`、`./ws-server`、`./config`、`./cli`、`wasmoffice-collaboration` | 零依赖 Node.js >=24 协作服务端、存储适配器、CLI 与 `Dockerfile` |

`@wasmoffice/devtools` 为独立的开发期快照调试面板，不包含在发布归档内。

## 全平台分发矩阵（16 个渠道）

以下渠道均对应 `0.0.5`（ABI `19`）。Arch Linux（AUR）暂未发布。

| 渠道 | 产物 / 坐标 | 平台 |
| --- | --- | --- |
| **npm** | 17 个 `@wasmoffice/*@0.0.5` 包（含 `@wasmoffice/web-element`） | 浏览器（Chrome/Chromium）、Node.js >=24 |
| **Cloudflare（`wasmoffice.dev`）** | `/wasmoffice/asset-manifest.json`（`0.0.5` 已发布基线；当前工作区使用 `--no-fonts` `assets.manifest.json`，全部字体托管于 `https://fonts.wasmoffice.dev`）、`/wasmoffice.git`、`/sdk?go-get=1`、`/mcp` 与文档 | Web / CDN / 域名重定向 |
| **mooncakes.io** | 8 个模块：`core`、`protocol`、`importers`、`collaboration`、`layout`、`formats`、`sdk`、`bridge`（`0.0.5`） | MoonBit（WasmGC 与 Native） |
| **crates.io** | 5 个 crate：`wasmoffice`、`wasmoffice-host`、`wasmoffice-raster`、`wasmoffice-sys`、`wasmoffice-cli` | 4 个平台 |
| **PyPI** | `wasmoffice==0.0.5`（`sdist` + 4 个 wheel：`manylinux_2_28_x86_64`、`manylinux_2_28_aarch64`、`macosx_13_0_arm64`、`win_amd64`） | 4 个平台 |
| **NuGet** | `WasmOffice` + 4 个 `WasmOffice.Native.<rid>` 包（`linux-x64`、`linux-arm64`、`osx-arm64`、`win-x64`） | 4 个平台（`.NET 8+`） |
| **Maven Central** | `dev.wasmoffice:wasmoffice:0.0.5` + classifier：`linux-x86_64`、`linux-aarch64`、`osx-aarch64`、`windows-x86_64` | 4 个平台（JDK 22+ FFM） |
| **Go Modules** | `github.com/elliothux/wasmoffice/bindings/go@v0.0.5`（`v0.0.6+` 起迁至 `wasmoffice.dev/sdk`） | Linux x64/arm64、macOS arm64 |
| **pub.dev** | `wasmoffice` `0.0.5`（Native Assets 钩子） | 4 个平台（Dart `>=3.10.0`） |
| **SwiftPM** | `https://wasmoffice.dev/wasmoffice.git`（镜像：`elliothux/wasmoffice-swift`，tag `0.0.5`） | macOS arm64 |
| **RubyGems** | `wasmoffice` `0.0.5`（通用 `ruby` + `x86_64-linux`、`aarch64-linux`、`arm64-darwin`、`x64-mingw-ucrt`） | 4 个平台（Ruby 3.3+） |
| **Hex.pm** | `wasmoffice` `0.0.5`（dirty-CPU C NIF） | Linux x64/arm64、macOS arm64 |
| **GitHub Releases** | [`v0.0.5`](https://github.com/elliothux/wasmoffice/releases/tag/v0.0.5)（下方 14 个文件 + 构建溯源证明） | 4 个平台 |
| **Homebrew Tap** | `elliothux/homebrew-tap`（`Formula/wasmoffice.rb`） | macOS arm64、Linux x64/arm64 |
| **Scoop Bucket** | `elliothux/scoop-bucket`（`bucket/wasmoffice.json`） | Win x64 |
| **Winget** | `elliothux.WasmOffice` `0.0.5`（PR [`microsoft/winget-pkgs#518515`](https://github.com/microsoft/winget-pkgs/pull/518515) 审核中） | Win x64 |

### GitHub Release `v0.0.5` 资产清单（共 14 个文件）

- **CLI 归档（4）**：`wasmoffice-cli-linux-x64.tar.gz`、`wasmoffice-cli-linux-arm64.tar.gz`、`wasmoffice-cli-darwin-arm64.tar.gz`、`wasmoffice-cli-windows-x64.zip`
- **Linux 系统包（4）**：`wasmoffice_0.0.5_amd64.deb`、`wasmoffice_0.0.5_arm64.deb`、`wasmoffice-0.0.5-1.x86_64.rpm`、`wasmoffice-0.0.5-1.aarch64.rpm`
- **原生 C ABI 归档（4）**：`wasmoffice-native-linux-x64.tar.gz`、`wasmoffice-native-linux-arm64.tar.gz`、`wasmoffice-native-darwin-arm64.tar.gz`、`wasmoffice-native-windows-x64.zip`
- **Apple XCFramework（1）**：`WasmOffice.xcframework.zip`
- **校验清单（1）**：`SHA256SUMS.txt`

安装方式与使用示例详见 [独立原生 CLI](/zh/docs/sdks/cli/) 与 [多语言绑定与 MoonBit](/zh/docs/sdks/bindings/)。
