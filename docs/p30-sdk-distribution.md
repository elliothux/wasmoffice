# P30 npm 分发、快速开始与外部工程验收

开发者从 npm 安装同版 SDK，在独立工程打开、修改和保存文件。

状态为 `implemented`（npm `0.0.5` 17 包、Cloudflare `wasmoffice.dev` 与全平台多语言渠道已上线；`0.0.3`/`0.0.2`/`0.0.1` 保留作历史基线；全平台多语言发布与命名统一归 [P54](implemented/p54-full-platform-distribution.md)）。功能优先级 P0。依赖 [P24](implemented/p24-sdk-local-delivery.md)、[P29](implemented/p29-runtime-embedding.md)。对应 [#1](https://github.com/elliothux/wasmoffice/issues/1)。[实施顺序与交付规则](references/roadmap.md#实施与完成口径) · [定向检查](references/testing.md)

## npm 0.0.5 发布记录

17 包已于 2026-12-27 UTC 经 PR [#17](https://github.com/elliothux/wasmoffice/pull/17) / [#18](https://github.com/elliothux/wasmoffice/pull/18) 与 Release SDK run [`52055888462`](https://github.com/elliothux/wasmoffice/actions/runs/52055888462)（`v0.0.5`，merge commit `1e4542f4c79a158af78bdd25111b48325b3e32bb`）发布至 npm 并完成 Cloudflare `wasmoffice.dev` 与全平台 16 渠道发布；明细见 [docs/releases/0.0.5.md](releases/0.0.5.md) 与 [P54](implemented/p54-full-platform-distribution.md)。`devtools` 保持私有（公开方案见 [P53](p53-devtools-sdk.md)）。

## npm 0.0.3 发布记录

14 包均于 2026-12-25 UTC 经 PR #11（merge commit `cb0c7030b7630fbd6b91b962d3e129be65f78df7`，Full CI run [`51774741710`](https://github.com/elliothux/wasmoffice/actions/runs/51774741710) 全绿，12/12 shards 覆盖 `1,518/1,518` 浏览器用例，annotated tag `v0.0.3`）由 [Release SDK run `51779543260`](https://github.com/elliothux/wasmoffice/actions/runs/51779543260) 携 Sigstore provenance 签名发布（`dist-tags.latest` 均为 `0.0.3`，`provenance: true`，ABI `19`）。`devtools` 保持私有。

| npm 元数据 | 解包字节 | 文件数 |
| --- | ---: | ---: |
| [`@wasmoffice/wasm`](https://registry.npmjs.org/@wasmoffice%2fwasm) | 37,709,708 | 103 |
| [`@wasmoffice/web-core`](https://registry.npmjs.org/@wasmoffice%2fweb-core) | 1,101,382 | 186 |
| [`@wasmoffice/ui`](https://registry.npmjs.org/@wasmoffice%2fui) | 1,607,824 | 231 |
| [`@wasmoffice/docx`](https://registry.npmjs.org/@wasmoffice%2fdocx) | 1,574,805 | 286 |
| [`@wasmoffice/xlsx`](https://registry.npmjs.org/@wasmoffice%2fxlsx) | 1,920,901 | 283 |
| [`@wasmoffice/pptx`](https://registry.npmjs.org/@wasmoffice%2fpptx) | 1,905,502 | 271 |
| [`@wasmoffice/pdf`](https://registry.npmjs.org/@wasmoffice%2fpdf) | 1,101,541 | 145 |
| [`@wasmoffice/node`](https://registry.npmjs.org/@wasmoffice%2fnode) | 1,053,962 | 110 |
| [`@wasmoffice/react`](https://registry.npmjs.org/@wasmoffice%2freact) | 3,200,920 | 608 |
| [`@wasmoffice/ai-review`](https://registry.npmjs.org/@wasmoffice%2fai-review) | 226,750 | 30 |
| [`@wasmoffice/agent-core`](https://registry.npmjs.org/@wasmoffice%2fagent-core) | 568,305 | 63 |
| [`@wasmoffice/agent-mcp`](https://registry.npmjs.org/@wasmoffice%2fagent-mcp) | 397,519 | 62 |
| [`@wasmoffice/copilot`](https://registry.npmjs.org/@wasmoffice%2fcopilot) | 306,835 | 42 |
| [`@wasmoffice/dsh-wasmoffice`](https://registry.npmjs.org/@wasmoffice%2fdsh-wasmoffice) | 122,402 | 41 |

发布后于 2026-12-25 UTC 在隔离目录直接从 `https://registry.npmjs.org` 安装验证：
- Node.js `26.15.1` 安装 `@wasmoffice/node@0.0.3`：`Docx.create()`、`Xlsx` 公式 `=A1+B1` 计算得 `42`，写盘后 `inspect(saved, { mode: "quick" })` 与 `openDocument(saved)` 均返回 `xlsx` / `ok`。
- React `19.3.1` 安装 `@wasmoffice/react@0.0.3`、`@wasmoffice/ui@0.0.3`、`@wasmoffice/wasm@0.0.3`：`wasmoffice-assets copy --out public/wasmoffice` 校验并复制 20 份资产（`version: "0.0.3"`, `abi: 19`, 4 engines）。
- 5 个 P36/P39 新包（`@wasmoffice/ai-review`、`@wasmoffice/agent-core`、`@wasmoffice/agent-mcp`、`@wasmoffice/copilot`、`@wasmoffice/dsh-wasmoffice` 均为 `0.0.3`）：干净 ESM 导入通过，`DEFAULT_MCP_SERVER_VERSION === "0.0.3"`。
- Cloudflare Workers Builds（`wasmoffice-website` 绑定 `release` 分支）于 `2026-12-25T11:45:15.961791Z` 自动完成部署 `145b3765-c3ee-4e8b-bcd6-78a4b202db5d`：`https://wasmoffice.dev/wasmoffice/asset-manifest.json` 与 `https://wasmoffice.dev/wasmoffice/0.0.3/asset-manifest.json` 均返回 `HTTP/2 200`、`version: "0.0.3"`、`abi: 19`，全部 5 份引擎与 4 份 Worker 的体积和 SHA-256 与 npm `@wasmoffice/wasm@0.0.3` 逐字节一致。

## npm 0.0.2 发布记录

九包均于 2026-12-22 UTC 经 PR #9（merge commit `9818b2ad78831642cfce7c0dca48cb490823cb7b`，Full CI run `51152301749` 全绿，annotated tag `v0.0.2`）由 [Release SDK run `51158362102`](https://github.com/elliothux/wasmoffice/actions/runs/51158362102) 携 provenance 签名发布（`dist-tags.latest` 均为 `0.0.2`，ABI `19`）。注：tag 推送触发的 `51158186358` 因 `actions/checkout@v4` 将 tag 拉成 dereferenced commit 触发本地 `git cat-file -t` 误报，实际改由 `release` 分支 `workflow_dispatch`（`dry_run=false`）完成发布，并已修复工作流改为校验远端 Git ref 对象类型。

| npm 元数据 | 解包字节 | 文件数 |
| --- | ---: | ---: |
| [`@wasmoffice/wasm`](https://registry.npmjs.org/@wasmoffice%2fwasm) | 37,118,364 | 97 |
| [`@wasmoffice/web-core`](https://registry.npmjs.org/@wasmoffice%2fweb-core) | 847,075 | 168 |
| [`@wasmoffice/ui`](https://registry.npmjs.org/@wasmoffice%2fui) | 1,524,056 | 222 |
| [`@wasmoffice/docx`](https://registry.npmjs.org/@wasmoffice%2fdocx) | 1,441,782 | 274 |
| [`@wasmoffice/xlsx`](https://registry.npmjs.org/@wasmoffice%2fxlsx) | 1,861,312 | 277 |
| [`@wasmoffice/pptx`](https://registry.npmjs.org/@wasmoffice%2fpptx) | 1,814,364 | 265 |
| [`@wasmoffice/pdf`](https://registry.npmjs.org/@wasmoffice%2fpdf) | 1,039,309 | 139 |
| [`@wasmoffice/node`](https://registry.npmjs.org/@wasmoffice%2fnode) | 850,534 | 98 |
| [`@wasmoffice/react`](https://registry.npmjs.org/@wasmoffice%2freact) | 3,090,473 | 602 |

发布后于 2026-12-22 UTC 在隔离目录直接从 `https://registry.npmjs.org` 安装验证：
- Node.js `26.15.1` 安装 `@wasmoffice/node@0.0.2`（0 漏洞）：`Docx.create()`、`Xlsx` 公式 `=A1+B1` 计算得 `42`，写盘后 `inspect(saved, { mode: "quick" })` 与 `openDocument(saved)` 均返回 `xlsx` / `ok`。
- React `19.3.1` 安装 `@wasmoffice/react@0.0.2`、`@wasmoffice/ui@0.0.2`、`@wasmoffice/wasm@0.0.2`（0 漏洞）：`wasmoffice-assets copy --out public/wasmoffice` 校验并复制 20 份资产（`version: "0.0.2"`, `abi: 19`）。
- Cloudflare Workers Builds（`wasmoffice-website` 绑定 `release` 分支）于 `2026-12-22T20:15:22Z` 自动完成部署 `cd737b8b-b345-4741-a485-d8cd2ab3be05`：`https://wasmoffice.dev/wasmoffice/asset-manifest.json` 实测 `version: "0.0.2"`、`abi: 19`，`docx.wasm`/`xlsx.wasm`/`pptx.wasm`/`pdf.wasm`/`inspect.wasm` 体积与 SHA-256 与 npm `@wasmoffice/wasm@0.0.2` 逐字节一致。

## npm 0.0.1 发布记录（历史基线）

九包均于 2026-12-21 UTC 发布。2026-12-22 核对 npm 元数据时，每包 `dist-tags.latest` 均为 `0.0.1`。下表是各包 `dist.unpackedSize`，不等于传输量、应用首屏或运行内存。`devtools` 不在发布清单内。工作树新增能力按版本另验。

| npm 元数据 | 解包字节 |
| --- | ---: |
| [`@wasmoffice/wasm`](https://registry.npmjs.org/@wasmoffice%2fwasm) | 35,906,773 |
| [`@wasmoffice/web-core`](https://registry.npmjs.org/@wasmoffice%2fweb-core) | 781,434 |
| [`@wasmoffice/ui`](https://registry.npmjs.org/@wasmoffice%2fui) | 1,409,543 |
| [`@wasmoffice/docx`](https://registry.npmjs.org/@wasmoffice%2fdocx) | 1,344,948 |
| [`@wasmoffice/xlsx`](https://registry.npmjs.org/@wasmoffice%2fxlsx) | 1,725,709 |
| [`@wasmoffice/pptx`](https://registry.npmjs.org/@wasmoffice%2fpptx) | 1,716,399 |
| [`@wasmoffice/pdf`](https://registry.npmjs.org/@wasmoffice%2fpdf) | 919,607 |
| [`@wasmoffice/node`](https://registry.npmjs.org/@wasmoffice%2fnode) | 227,222 |
| [`@wasmoffice/react`](https://registry.npmjs.org/@wasmoffice%2freact) | 3,027,680 |

2026-12-22 在独立目录安装 npm 包，Node.js 26.15.1 执行[快速开始](../apps/website/src/content/docs/zh/docs/get-started.mdx)的 Node 示例生成 DOCX，XLSX 公式结果为 `42`。React 工程可导入 `DocxEditor`，复制工具校验并复制 19 份资源。此记录未覆盖浏览器编辑。P24 的九包归档测试继续作为本地证据。

## 实施批次

### P30.1 Quick Start 与外部工程

在两个空工程分别执行对应安装命令。Node 工程使用 ESM，React 工程使用 React 19 和生产构建。均锁定版本。复制工具在 React 工程执行。

```sh
npm install --save-exact @wasmoffice/node@0.0.5
```

```sh
npm install --save-exact @wasmoffice/react@0.0.5 @wasmoffice/ui@0.0.5 @wasmoffice/wasm@0.0.5 react@19.3.1 react-dom@19.3.1
npx wasmoffice-assets copy --out public/wasmoffice
```

使用中英文快速开始的同一套示例，覆盖 Node 读取、计算与写盘，React `@wasmoffice/react/docx` 打开与宿主持久化，另验单格式普通 JS。记录从安装到第一次成功重开的步骤。已发布示例只引用对应版本的导出。P26–P29 的通用打开、缩略图、引用跳转和离线嵌入先用本地候选验证，实际发布后再切换示例版本。

### P30.2 版本、体积和兼容矩阵

- [版本源](../sdk-release.json)统一控制 17 包版本与 ABI。精确锁定内部依赖、peer 和资产。拟定 0.x 期间修复递增 patch，新增能力与经审阅的破坏性变更递增 minor。公开声明、默认行为、错误或保存语义变更均需变更说明。破坏性变更还须列出受影响调用和迁移示例，禁止重发同版本或保留旧实现。ABI 独立核验。
- 按 [P24](implemented/p24-sdk-local-delivery.md) 比较公开导出、严格类型、消费源码和运行结果。登记 SDK、引擎、Worker、字体、Node、React、打包器及浏览器确切版本。按 P29 分列实测、受限、失败和未测。单列源代码、候选归档和 registry 结果。
- [构建脚本](../tools/build-packages.mbtx)与 `bun run pack:sdk` 使用固定工具链，检查许可证、NOTICE、Unicode 和第三方归属。按包记录压缩字节、解包字节、单格式应用 JS 分块、Wasm、字体和实际冷启动请求。逐项与上个可复现版本比较，标出新增依赖与原因。单格式引擎沿用 16 MiB 构建上限，单格式首开不得下载另三份引擎。
- 清单与类型不依赖私有目录。发布暂存仅改许可发布所需的包元数据。对照包内容与摘要时单独记录重打包带来的差异。部分包发布失败时先核实已发包完整性与依赖，未齐套前不推广该版本。给出上个完整版本的固定安装命令。

### P30.3 发布演练与正式流程

1. [现有发布工作流](../.github/workflows/release.yml)手动触发默认为 dry-run，推送 `v*` tag 可触发正式发布。正式提交须在 `release` 分支头部，满足合并 PR 和 CI 校验。正式发布、推送 tag 与部署均须另获用户授权。正式流程校验版本 tag 与候选构建一致。
2. 核对候选版本、内容摘要和依赖，按 P24 重新验证同一组归档。发布准备和上传分开。仅在候选归档中移除发布限制。确认各许可与声明文件齐全。
3. 按获准渠道执行。npm 按 `wasm`、`web-core`、`ui`、四个领域包、`node`、`react`、`ai-review`、`agent-core`、`agent-mcp`、`copilot`、`dsh-wasmoffice`、`collaboration` 和 `collaboration-server` 的依赖顺序发布。不包含 `devtools`。其他渠道单独申请和验证。
4. 发布后从各 registry 拉取刚发布的版本运行 P24 的原始消费工程。记录可恢复的版本及渠道撤回能力。缺少外部验证时只报告本地结果。

## 验收标准

1. 根目录执行 `bun run build`、`bun run typecheck`、`bun run pack:sdk`。两个外部工程各自清空安装目录后按锁文件 `npm ci`。验证 registry 路径不使用工作区 alias、祖先依赖、本地归档覆盖或源码引用。复用同一业务源码再验候选。
2. 从 P16–P19 各选一份已登记原件，补齐四格式默认资源加载、Node 编辑 → Chromium React 保存 → Node 重开。独立复核文字、公式、图形关系、PDF 批注及未改部件。真实会话只读取一块保存流后取消，宿主写入失败后再试，检查脏状态与原件。扩展 `test-lab/` 中的 `p24-local-delivery.test.ts` 和 `p24-cross-end-delivery.spec.ts`。
3. 负例覆盖缺少 peer、双 UI 实例、错误声明路径、跨版 Worker、超限引擎及缺字体。核对报错、缓存清理与重试。示例、体积表、兼容矩阵和安装证据指向同一版本。构建文档站并校验两种语言入口。
4. 本地演练无外部写入或凭据变更。P30.1–P30.3 可凭已发布基线、候选验收和流程演练交付。没有新版本的真实安装证据时仅报告候选结果。发布、部署、原生宿主和下列渠道均不阻塞 SDK 交付。

## 延后渠道与历史决策

2026-12-10 确定 React 包路径和 mooncakes 的公开边界。保留下列历史渠道设计供溯源；全平台、全语言一次性发布方案（含 Ruby/Elixir、`@wasmoffice/web-element`、4 平台原生/CLI、`WasmOffice` 命名统一与维护者 TODO）现统一由 [P54](implemented/p54-full-platform-distribution.md) 维护。

### 已登记名称（其他渠道发布前复核）

| 平台 | 类型 | 名称 |
| --- | --- | --- |
| npm | 组织 | `wasmoffice`（`@wasmoffice/*`） |
| NuGet | 组织 | `wasmoffice` |
| Maven Central | 命名空间，已验证 | `dev.wasmoffice` |
| crates.io、PyPI、pub.dev、RubyGems、Hex | 占位包 0.0.0 | `wasmoffice` |
| Cloudflare | 域名 | `wasmoffice.dev` |

占位版本 `0.0.0` 已占用，这些占位包的首次真实版本必须高于它。

### 发布单元

| Registry | 包名 | 产物来源 |
| --- | --- | --- |
| npm | `@wasmoffice/wasm` | `packages/wasm/dist` 的四个 `<format>.wasm` 与 `engine-source` |
| npm | `@wasmoffice/web-core`、`@wasmoffice/ui` | 各自 `dist` 与 `dist/types` |
| npm | `@wasmoffice/docx`、`@wasmoffice/xlsx`、`@wasmoffice/pptx`、`@wasmoffice/pdf` | `dist` 的 `core`、`web`、`headless`、`worker` |
| npm | `@wasmoffice/react` | 四个格式 `src/react` 迁出后的编辑器组件、`mountEditor`、面板与类型，按 `dist/<format>` 分目录 |
| npm | `@wasmoffice/node` | `packages/node/dist` 的 ESM 入口与公开类型 |
| npm | `@wasmoffice/devtools` | 独立面板，可不发布 |
| mooncakes | `wasmoffice/bridge` | `modules/bridge` |
| Cloudflare | 文档站与版本化资产 | `packages/wasm/dist`、`examples/web-sdk/dist` |
| Swift 与其他语言 | 各自绑定包 | 后续按同一版本号发布 |

React 包名落在已占用的 `@wasmoffice/*` 组织内，不需要额外占名。

#### 各发布单元的编译后端

| 发布单元 | 后端 | 说明 |
| --- | --- | --- |
| npm `@wasmoffice/wasm` 与四个领域包（浏览器 Worker） | wasm-gc | 现状固定。核对原始导入与内建字符串选项，用 `builtins: ["js-string"]` 与 `importedStringConstants: "_"` 编译后没有自定义宿主函数导入 |
| npm `@wasmoffice/ui` 与 `@wasmoffice/react` | 无 MoonBit 后端 | 纯 TypeScript 与 JSX；运行时加载同一份 wasm-gc 引擎 |
| Node 与候选 Bun 无 DOM 路径 | 同一份 wasm-gc | 不另编。Bun 的支持范围按 P29 实测 |
| Cloudflare 资产 | 同一份 wasm-gc | `engineBuildIds` 必须与 npm 一致 |
| mooncakes `wasmoffice/bridge` | 不固定 | 发布源码，后端由消费方决定。`preferred_target = "wasm-gc"`；按 P37 实际验证的目标声明 |
| P37 CLI | native（C 后端，暂定） | 按 P37 的实测目标登记 |
| Swift | native（C） | 静态库 `pkgtype(kind: "foreign_library")` 与 `#export_name`，宿主调用 `moonbit_init()` |
| crates.io、PyPI、RubyGems、Hex、NuGet、Maven | native（C）加 `extern "C"` | `extern "C"` 已实测可用 |
| pub.dev | Web 用 wasm-gc；桌面与移动用 native（C）加 `dart:ffi` | 首批建议只发 Web |
| 传统 wasm | 暂不规划 | 当前产物不可用，见 [P37](implemented/p37-native-cli.md) |
| LLVM | 待实测 | 固定工具链上被禁用 |

### P30.4 静态和远程资源

同一构建生成按格式、版本、ABI 和摘要绑定的资产清单。`staticAssets` 从宿主明确提供的目录加载。`cdnAssets` 必须显式选择版本及来源。核对引擎、Worker 与字体清单。缺失、跨版本或内容不符时在初始化前拒绝，清掉失败缓存。默认配置不向远程服务发请求。

### P30.5 mooncakes 公开边界

仅公开 `wasmoffice/bridge`。其 [moon.mod](../modules/bridge/moon.mod) 引用 core、formats 和 layout。单独改包名无法解决外部解析。先用隔离消费者核实 registry 是否能限制内部模块可见性并解析传递依赖。未证明前保留内部模块私有，单列该渠道缺口。禁止将工作区路径、复制的核心源码或本地缓存当成公开依赖方案。

历史记录中 `moon publish --dry-run` 因 `Registry login is required` 未验证。无需为本地演练变更账户或凭据。缺少真实渠道证据时只报告已验证的归档与本地消费范围。

### 渠道验收

- 单独获准后部署文档与版本化资产。替换引擎、Worker 或资产摘要时检查失败。跨版本缓存不会混用。显式远程地址缺失时本地模式继续可用。
- mooncakes 单独验证 `wasmoffice/bridge`。按渠道记录候选摘要、真实安装、失败阶段和恢复方法。任何未通过的渠道保留待验证状态。

## 工作树实现与本地验收（2026-12-22）

- **工作树实现**：
  - 更新 [main.mbt](../tools/pack-sdk/main.mbt)：在 `installMappings.react.dependencies` 添加 `@wasmoffice/wasm`，新增 `engineSizes` 与各 tarball `unpackedSize`；保持 `status: "local-tarball-only"` 与 `publishedRegistryAvailable: false`。
  - 从 [package.json](../packages/web-core/package.json) 移除缺失的 `"NOTICE"` 与 `"UNICODE-LICENSE"`。
  - 更新 [check-docs.ts](../apps/website/scripts/check-docs.ts)（校验 `sdkRelease.version`）及中英文 `compatibility.md`。
  - 同步 `test-lab/cases/suites.json` 的 `packages` 清单（`+85/-0` 行），并更新 `ui-package.test.ts` 预期 `.wasm` 列表以包含 `dist/inspect.wasm`。
- **本地候选 `pack:sdk`（v`0.0.1`，ABI `19`，9 个 tarball，隔离安装 0 符号链接）**：
  - 引擎体积（`asset-manifest.json`）：`docx.wasm` 5,124,774 B、`xlsx.wasm` 4,551,421 B、`pptx.wasm` 5,050,527 B、`pdf.wasm` 8,757,136 B、`inspect.wasm` 201,739 B。
  - Tarball（`size` / `unpackedSize` / `files`）：`wasm` 16,150,657 / 36,996,701 / 91；`web-core` 203,089 / 817,455 / 168；`ui` 320,882 / 1,475,967 / 219；`docx` 273,071 / 1,422,179 / 271；`xlsx` 384,353 / 1,821,458 / 274；`pptx` 413,400 / 1,776,178 / 265；`pdf` 210,204 / 983,560 / 136；`node` 139,747 / 663,121 / 74；`react` 552,032 / 3,065,111 / 602。
- **本地隔离与 `test-lab/` 验收**：
  - React 19 + Vite 8 隔离构建（`dist/assets/`）：`index` 279.19 kB（gzip 88.07 kB）、`docx` 339.71 kB（gzip 81.94 kB）、`xlsx` 482.13 kB（gzip 125.14 kB）、`pptx` 533.41 kB（gzip 147.31 kB）、`pdf` 171.22 kB（gzip 53.38 kB）、`web-host` 723.68 kB（gzip 214.31 kB）；`wasmoffice-assets copy` 复制 20 个文件。
  - 隔离 Node 26 通过 9/10 脚本断言（`inspect(filePath, { maxBytes: 10 })` 反映区间读取的 `budget.maxReadBytes` 合同）；`examples/{node-sdk,react-sdk}` 的 `tsc --noEmit` 退出码 0；Chromium `158.0.8127.36` CDP 检查 0 错误通过。
  - 私有 `test-lab/`（`elliothux/wasmoffice-test` @ `628e10c59f807f60be8432828a0fb165758307d2`，Playwright Chromium `153.0.8010.12`、`xmllint 20914`、`qpdf 11.9.0`、`pdftotext 24.02.0`、`ffmpeg`）全部通过：`p24-local-delivery`（5/5）、`p24-cross-end-delivery`（6/6）、`p30-distribution`（3/3，71 次 `expect` 调用）、`p26-p30-unified-sdk`（4/4）；`test-lab/` 静态检查通过 `typecheck`（0 错误）、`lint`（1128 个文件，0 警告/0 错误）、`format:check` 与 `check:lines`。
- **未执行与延后项**：
  - 尚未发布至 npm、未部署 Cloudflare、未发布 mooncakes `wasmoffice/bridge`（5 个内部私有模块）。
  - 全量循环（`bun run test`）与外部语料原件尚未执行/延后；隔离安装使用本地 `file:` tarball 执行 `npm install`，未执行基于锁文件的 `npm ci` 重装。

## 0.0.2 候选打包与隔离 `npm ci` 验收（2026-12-23）

- **版本与 ABI**：`sdk-release.json`、九个发布包、`devtools`、`apps/website`、`bun.lock` 及中英文安装示例已同步至 `0.0.2`（ABI `19`），保留前述 `0.0.1` 发布记录作为基线对照。
- **本版相对 `0.0.1` 的核心变更**：纳入 P25–P30 功能（`inspect.wasm`、`inspect`/`openDocument`、无 DOM CPU 绘制、流式提取与 `reveal()`、`probeRuntime`、统一 React `OfficeEditor`/`OfficeViewer`、`host-bridge`、ZIP64 流式写入器）以及多轮评审修复（25,000 行稀疏表零跳行、PDF 延迟解码与软遮罩峰值预算、XLSX 多选区精确回滚、Viewer 不可升级只读锁等）。
- **本地候选 `pack:sdk`（v`0.0.2`，ABI `19`，9 个 tarball）**：
  - 引擎体积（`asset-manifest.json`）：`docx.wasm` 5,241,598 B、`xlsx.wasm` 4,686,877 B、`pptx.wasm` 5,168,270 B、`pdf.wasm` 8,876,715 B、`inspect.wasm` 210,236 B。
  - Tarball（`size` / `unpackedSize` / `files`）：`wasm` 16,280,605 / 37,524,500 / 97；`web-core` 208,450 / 845,790 / 168；`ui` 331,113 / 1,528,695 / 222；`docx` 276,831 / 1,441,752 / 274；`xlsx` 391,385 / 1,861,282 / 277；`pptx` 419,564 / 1,814,334 / 265；`pdf` 220,086 / 1,039,279 / 139；`node` 177,072 / 850,504 / 98；`react` 556,882 / 3,090,443 / 602。
- **隔离 `npm ci` 与 `test-lab/` 验收**：
  - 隔离 Node 26 工程完成 `npm install -> rm -rf node_modules -> npm ci`，验证 `Docx.create()` / `openDocument()` 与 `Xlsx` 公式 `=A1+B1`（`42`）。
  - 隔离 React 19 工程完成 `npm install -> rm -rf node_modules -> npm ci`，`wasmoffice-assets copy --out public/wasmoffice` 复制 20 份资产（`0.0.2`, ABI `19`）。
  - `test-lab/` 静态检查（1,140 文件，0 警告/0 错误）与集成测试 `p24-local-delivery`、`ui-package`、`node-sdk-regressions`、`p30-distribution` 18/18 通过（3,472 次断言）。

## P30.5 mooncakes 边界与补充验收（2026-12-23）

- **P30.5 mooncakes（公开模块发布完成）**：
  - 使用临时 `MOON_HOME` 写入 `credentials.json` 后，`moon whoami` 返回 `Logged in as wasmoffice`（未修改本机 `~/.moon`）。
  - 已将全部 8 个 `modules/*/moon.mod` 对齐至 `0.0.2`（`core`/`layout`/`protocol`/`formats`/`sdk`/`bridge` 补充 `repository` 与 `description`，保持 public）。
  - **已公开发布 3 个 patched 依赖 fork（保留原 `LICENSE`/`NOTICE`）**：`wasmoffice/harfbuzz@0.1.0`（Apache-2.0）、`wasmoffice/pdflite@0.3.8`（Apache-2.0）、`wasmoffice/image@0.2.1`（MIT）。
  - **消除 legacy `moon.mod.json` 传递依赖**：`modules/layout/moon.mod` 升级至 `Milky2018/moon_cosmic@0.3.10`（移除对旧版 `moonbit-community/harfbuzz@0.1.0` 的依赖）、`Milky2018/moon_skrifa@0.2.0`、`Milky2018/moon_zeno@0.1.6`、`moonbitlang/x@0.5.9`，并适配 [screen-outline.mbt](../modules/layout/src/screen-outline.mbt) 的 raising API；`modules/formats/moon.mod` 通过 MVS 提升 `moonbitlang/quickcheck@0.15.2`（替代 `moonbit-community/html@0.2.1` 传递引入的 `0.14.0`）。已从 [prepare-dependencies.mbtx](../tools/prepare-dependencies.mbtx) 移除上述 4 项已吸收/升级的本地补丁步骤。
  - **已公开发布全部 6 个 SDK 基础模块**：`wasmoffice/core@0.0.2`、`wasmoffice/protocol@0.0.2`、`wasmoffice/layout@0.0.2`、`wasmoffice/formats@0.0.2`、`wasmoffice/sdk@0.0.2`、`wasmoffice/bridge@0.0.2`。
  - **校验结果**：9 个模块 `https://mooncakes.io/api/v0/manifest/wasmoffice/<mod>@<ver>` 全部返回 HTTP `200`；`moon test --target wasm-gc -p wasmoffice/layout -p wasmoffice/formats/pdf -p wasmoffice/bridge/inspect` 通过（42/42）；隔离工程 `moon new consumer && moon add wasmoffice/bridge@0.0.2 && moon check` 仅用 registry 模块通过。
- **线上 `wasmoffice.dev` 与 `npm @wasmoffice/wasm@0.0.2` 负例检查**：
  - 从 `https://registry.npmjs.org` 隔离安装 `@wasmoffice/wasm@0.0.2` 与 `@wasmoffice/node@0.0.2`（Node.js `26.15.1`）。
  - 线上 `https://wasmoffice.dev/wasmoffice/asset-manifest.json`（`200`）的版本（`0.0.2`）、ABI（`19`）与五份引擎 SHA-256 与 npm 包逐字节一致，`inspect.wasm`（210,032 B）下载校验通过。
  - `cdnAssets` 负例全部通过：错版（`0.0.1`）在发请求前拒绝（`engine-load`）、篡改摘要拒绝（`engine-load`）、跨版本清单拒绝（`engine-load`）、离线网络失败正常拒绝，`evictCachedEngine` 正常导出。
  - **版本化路径修复（待部署 `release` 分支生效）**：线上实测 `https://wasmoffice.dev/wasmoffice/0.0.2/asset-manifest.json` 返回 `404`。已在 [cloudflare.config.ts](../apps/website/cloudflare.config.ts) 增加 `"/wasmoffice/*/*"` `runWorkerFirst`，并在 [worker.ts](../apps/website/src/worker.ts) 将匹配当前 `sdkVersion` 的 `/wasmoffice/<sdkVersion>/*` 请求重写至 `/wasmoffice/*`（非法路径与不匹配版本返回 `404`）。`bun run --filter @wasmoffice/website typecheck` 与 `bun run website:build` 通过（232 页面，Worker bundle 构建成功）。
- **上游原件往返与保存流首块取消重试（npm `@wasmoffice/node@0.0.2`）**：
  - `test-lab/cases/p16-p19` 全量原件清单指向外部仓库，本机改用 `test-lab/fixtures/upstream/` 既有四份原件：`tdf134569_nestedTable.docx`（P14）、`Shared_formulas.xlsx`（P14）、`tdf148921.pptx`（P19）、`rotated_text_90.pdf`（P14）。
  - 四格式全部通过 `inspect(quick)` → `openDocument` → `renderThumbnail` → `blocks()` → `saveTo` 首块取消 → `saveBytes` 重试 → `unzip -tq` / `qpdf --check` → 重开缩略图。

## npm 0.0.5 发布记录（2026-12-26）

- **发布链路**：
  - PR [#15](https://github.com/elliothux/wasmoffice/pull/15)（`main` → `release`），merge commit `fb195147d07cf15852895231ae59ad12eb5abec2`（等于 `origin/release` HEAD），附注标签 `v0.0.5`。
  - Full CI：[51923054311](https://github.com/elliothux/wasmoffice/actions/runs/51923054311)（`cb83cb45b8e7ae75071cb91d0880114fc90998ff`）全绿（含 `collab-services-test`、12/12 `browser-shards`、`merge-and-qualify` 合并 `1575/1575` 通过，3 项 flaky 重试通过）。
  - Release SDK：[51926262476](https://github.com/elliothux/wasmoffice/actions/runs/51926262476)（`validate-release` + `publish-npm` 成功，16/16 包带 GitHub Actions provenance）。
  - GitHub Release：`https://github.com/elliothux/wasmoffice/releases/tag/v0.0.5`（仅 Release Notes，无附加二进制资产）。
- **已发布 npm 包（16/16，`dist-tags.latest === "0.0.5"`，`provenance: true`）**：

| 包名 | `unpackedSize` (B) | 文件数 |
| --- | ---: | ---: |
| `@wasmoffice/wasm` | 39,900,062 | 118 |
| `@wasmoffice/web-core` | 1,539,662 | 225 |
| `@wasmoffice/ui` | 1,617,229 | 231 |
| `@wasmoffice/docx` | 1,648,076 | 292 |
| `@wasmoffice/xlsx` | 1,983,444 | 289 |
| `@wasmoffice/pptx` | 1,930,092 | 277 |
| `@wasmoffice/pdf` | 1,187,121 | 151 |
| `@wasmoffice/node` | 1,291,930 | 134 |
| `@wasmoffice/react` | 3,475,616 | 653 |
| `@wasmoffice/ai-review` | 226,750 | 30 |
| `@wasmoffice/agent-core` | 568,305 | 63 |
| `@wasmoffice/agent-mcp` | 397,519 | 62 |
| `@wasmoffice/copilot` | 306,835 | 42 |
| `@wasmoffice/dsh-wasmoffice` | 122,402 | 41 |
| `@wasmoffice/collaboration` | 329,621 | 39 |
| `@wasmoffice/collaboration-server` | 599,895 | 61 |

- **线上 Cloudflare `https://wasmoffice.dev` 与 npm 逐字节核对**：
  - `/wasmoffice/asset-manifest.json`（HTTP 200，`no-cache`，ETag `"e4dc9970fa39810db5048a60a05eeef7"`）与 `@wasmoffice/wasm@0.0.5` 完全一致（`0.0.5`，ABI `19`）；`/wasmoffice/0.0.5/asset-manifest.json` 返回 HTTP 200（`public, max-age=3600`）。
  - 15/15 产物（4 个格式引擎、`inspect.wasm`、`collaboration.wasm`、5 个 `*-import.wasm`、4 个 `*-worker.js`）大小与 SHA-256 逐字节一致。
  - 文档页 `/en/docs/`、`/zh/docs/`、`/en/docs/get-started/`、`/zh/docs/get-started/`、`/en/docs/reference/packages/`、`/zh/docs/reference/packages/`、`/en/docs/sdks/collaboration/`、`/zh/docs/sdks/collaboration/` 及 `/llms.txt` 全部 HTTP 200 且包含 `0.0.5`。
- **隔离实时 npm 安装冒烟（Node `v26.15.1`）**：
  - `@wasmoffice/node@0.0.5`：`Docx.create()` → `saveBytes()` → `inspect(..., { mode: "full" })` → `openDocument()`、`Xlsx.create()`（`=A1+B1` → `42` → `saveBytes()`）通过；`@wasmoffice/collaboration@0.0.5` 与 `@wasmoffice/collaboration-server@0.0.5` ESM 导入通过。
  - React `19.3.1` + `@wasmoffice/react@0.0.5` + `@wasmoffice/ui@0.0.5` + `@wasmoffice/wasm@0.0.5`：`npx wasmoffice-assets copy --out public/wasmoffice` 复制 26 个已校验文件（`0.0.5`，ABI `19`）。
  - 已知限制：`packages/collaboration-server/src/cli.ts` 的 `isMain` 仅匹配 `/cli.js` 或 `/cli.ts`，`npx wasmoffice-collaboration` 经 `.bin/` 符号链接调用时静默退出 `0`；`0.0.5` 临时方案为直接运行 `node node_modules/@wasmoffice/collaboration-server/dist/cli.js <check|serve> --config <path>`。
  - 详细发布说明与 Linux Wasm 字节表见 [docs/releases/0.0.5.md](releases/0.0.5.md)。
