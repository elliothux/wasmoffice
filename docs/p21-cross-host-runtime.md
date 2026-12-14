# P21 跨宿主与非浏览器运行时

状态：P21.1 探针通过，P21.2–P21.4 `planned`。本阶段对应[路线图](references/roadmap.md)的跨宿主目标与 [SDK 合同](references/sdk.md#次要平台其他语言--wasm-runtime以及-cli)。通过复用同一份 MoonBit 核心，在无浏览器、无 DOM/Canvas 的环境下完成 DOCX、XLSX、PPTX、PDF 的读取、编辑、计算、排版、保存与转换。P21.4 的发布决策已于 2026-12-10 确定，尚未发布任何包。

## P21.1 无浏览器核心独立性闭环

P21.1 在 [R2.3 核心下沉](implemented/r2-architecture-and-performance.md)期间完成，为 [P20 外围能力](p20-peripheral-capabilities.md)提供已验证的无浏览器核心入口。P21.2–P21.3 在 P20 之后推进，沿用 [R3](implemented/r3-retained-scene-and-quality-gates.md) 的核心命令与场景边界，由目标宿主接入文件、资源和绘制。P21.4 不依赖 P20，可与 P21.2–P21.3 并行。

P21.1 在 Node 和 `moonrun` 中通过。Node 检查 `docx.wasm`、`xlsx.wasm`、`pptx.wasm` 和 `pdf.wasm` 的导入表，使用 `js-string` 内建选项，四份均无需宿主导入。两种运行时都用同一批输入验证四格式编辑、保存重开和原样保存。三种 Office 文档同时含 PNG 和原生图表，导出的 PDF 能读回图表标题和嵌入图片。XLSX 验证重算后的图表数据，PDF 验证旋转及提取后的渐进 JPEG 像素。

构建包后，在 `test-lab/` 运行 `bun run test:p16-core`。Node 通过发布的单格式入口执行，`moonrun` 通过 MoonBit 核心测试执行。探针显式注入常规和粗体字体。输入和日志归私有测试记录。

## 用户结果与范围

1. **纯 Wasm/Native 无 DOM 闭环**：在无 `window`、`document`、`CanvasRenderingContext2D`、`createImageBitmap` 的运行时（`moonrun`、Node/Bun 无 DOM 模式或 Wasmtime）中，直接打开四格式文档、执行查询与编辑命令、完成公式重算与文本排版、保存原格式并导出 PDF。
2. **命令行工具（CLI）**：提供轻量 CLI 入口，支持文件检查（inspect/diagnostics）、批量文本/结构提取、程序化编辑脚本执行以及 Office → PDF / HTML / Markdown / CSV 转换。
3. **非浏览器宿主绑定**：验证一个明确的非浏览器宿主环境（如服务端 Node/Bun Worker 或 Rust/Go Wasmtime 宿主），复用与 Web 相同的命令协议与 DrawingBatch 输出。
4. **可发布与可分发的 SDK**：宿主按固定版本从 npm 取得四个领域包与共享包，从 `wasmoffice.dev` 取得同构建的 Wasm 与 Worker 资产；MoonBit 宿主从 mooncakes 取得 `wasmoffice/bridge`；Swift 与其他语言绑定沿用同一版本号。

## 代码归属与参考

`modules/formats` 与 `modules/layout` 复用原有编辑、排版、像素解码和转换。`modules/bridge` 与 `packages/wasm` 维护同步入口和产物。CLI 或宿主适配层负责文件、字体、调度与绘制，沿用共享场景及诊断。

本地 `references/onlyoffice/DocumentServer/core` 的 x2t 路径与 `references/libreoffice-core` 的命令可以对照批量文件处理和退出结果。Node 与 `moonrun` 的现有探针负责检验本项目的无 DOM 合同。[ONLYOFFICE x2t](https://github.com/ONLYOFFICE/core/tree/3250a848ee4ef20c2fb8c38dc86350ec579124b8/X2tConverter)

## 分批实施计划

| 批次 | 用户与工程结果 | 核心与宿主工作 | 足够检查 |
| --- | --- | --- | --- |
| P21.1 无浏览器核心独立性闭环（前置） | 不依赖浏览器 Image/Canvas API 完成四格式打开、含图排版、编辑、保存与 PDF 导出 | 在 MoonBit 核心完成 PNG/JPEG/GIF 头部解析与必要像素解码；核验 Wasm imports 表零浏览器依赖 | 在纯 Node 与 `moonrun` 中跑通含图片/图表的 DOCX、XLSX、PPTX、PDF 读写与 PDF 导出 |
| P21.2 CLI 工具与批处理工作流 | 通过命令行完成四格式诊断、内容提取、脚本化修改与格式转换 | 新增 CLI 入口模块，封装文件 I/O、字体目录加载、预算配置与退出码规范 | CLI 打开正常/损坏/受保护文件、执行转换（DOCX/XLSX/PPTX → PDF，PDF → Office/Markdown）及保存重开检查通过 |
| P21.3 非浏览器宿主接入与栅格后端验证 | 在一个明确的非浏览器宿主中嵌入 SDK，验证会话生命周期、内存上限与非 DOM 绘制后端 | 对接目标运行时 WasmGC/线性内存 ABI；将 `DrawingBatch` 接入宿主 2D 绘制后端（如 Skia / TinySkia / CoreGraphics） | 宿主内并发会话隔离、资源释放、预算拒绝及页面栅格输出与 Chromium 基线对照通过 |
| P21.4 发布与分发流水线 | 宿主用固定版本安装 SDK 与同构建资产，MoonBit 宿主可解析 `wasmoffice/bridge` | 单一版本源、拓扑发布顺序、打包一致性门禁、消费侧冒烟与各 registry 凭据 | dry-run 流水线在干净环境跑通；一致性不变量能拦住故意改动的产物；正式发布后从 registry 拉取并运行最小消费脚本 |

## P21.4 发布与分发流水线

本节登记发布单元、顺序与不变量。各 registry 的具体要求在首次发布前逐项核对，本文不代替它们的当前文档。

### 已确定决策

- mooncakes 只发布 `wasmoffice/bridge`。`wasmoffice/core`、`wasmoffice/layout`、`wasmoffice/formats` 保持内部，不公开引擎源码与内部命令面。
- 正式发布、推送 tag 与部署 `wasmoffice.dev` 需要用户授权。流水线默认 dry-run。
- React 组件合成一个包发布：`@wasmoffice/react`，按格式提供 `./docx`、`./xlsx`、`./pptx`、`./pdf` 子路径。`@wasmoffice/ui` 仍是独立的共享 React 包。领域包不再导出 `./react`。包名与子路径形状已于 2026-12-10 确定。
- native 暂定使用 C 后端；LLVM 记为待实测。各发布单元的后端见[各发布单元的编译后端](#各发布单元的编译后端)。
- 版本策略与首批真实发布范围尚未决定，发布前补齐。

### 已占用名字

| 平台 | 类型 | 名称 |
| --- | --- | --- |
| npm | 组织 | `wasmoffice`（`@wasmoffice/*`） |
| NuGet | 组织 | `wasmoffice` |
| Maven Central | 命名空间，已验证 | `dev.wasmoffice` |
| crates.io、PyPI、pub.dev、RubyGems、Hex | 占位包 0.0.0 | `wasmoffice` |
| Cloudflare | 域名 | `wasmoffice.dev` |

占位版本 `0.0.0` 已占用，各 registry 的首次真实版本必须高于它。

### 发布单元

| Registry | 包名 | 产物来源 |
| --- | --- | --- |
| npm | `@wasmoffice/wasm` | `packages/wasm/dist` 的四个 `<format>.wasm` 与 `engine-source` |
| npm | `@wasmoffice/web-core`、`@wasmoffice/ui` | 各自 `dist` 与 `dist/types` |
| npm | `@wasmoffice/docx`、`@wasmoffice/xlsx`、`@wasmoffice/pptx`、`@wasmoffice/pdf` | `dist` 的 `core`、`web`、`headless`、`worker` |
| npm | `@wasmoffice/react` | 四个格式 `src/react` 迁出后的编辑器组件、`mountEditor`、面板与类型，按 `dist/<format>` 分目录 |
| npm | `@wasmoffice/devtools` | 独立面板，可不发布 |
| mooncakes | `wasmoffice/bridge` | `modules/bridge` |
| Cloudflare | 文档站与版本化资产 | `packages/wasm/dist`、`examples/web-sdk/dist` |
| Swift 与其他语言 | 各自绑定包 | 后续按同一版本号发布 |

React 包名落在已占用的 `@wasmoffice/*` 组织内，不需要额外占名。

### React 组件包

- **一个包，按格式分子路径**：`@wasmoffice/react/docx`、`/xlsx`、`/pptx`、`/pdf` 各自提供 `<Format>Editor` 组件、命令式 `mountEditor`、格式面板与公开类型。`@wasmoffice/ui` 仍是独立包，提供共享外壳、控件、图标与本地化，宿主可以直接导入。
- **为什么一个包够用**：`@wasmoffice/wasm` 本来就一次分发四份引擎（`src` 加 `dist` 约 18.5M），每个领域包都依赖它，只装一个格式在安装体积上不成立。单包多带的是另外三个领域包的 `core`、`web`、`worker` 和随包 `src`，按格式不同约 3M–4M。构建用 `bun build --no-bundle`，宿主只导入 `@wasmoffice/react/pptx` 时运行时也只加载该子路径，不进 bundle。
- **同名文件不冲突**：四个 `src/react` 里的 `index.tsx`、`context.ts`、`actions.ts`、`file.ts`、`panels.tsx`、`types.ts`、`editor-observers.ts` 内容各不相同，按 `src/<format>/` 分目录即可。这些文件也没有可去重的重复实现，单包不会减少代码量。
- **依赖方向**：`@wasmoffice/react` 依赖四个领域包、`@wasmoffice/wasm` 与 `@wasmoffice/web-core`；`react`、`react-dom` 与 `@wasmoffice/ui` 是必填 peer，`react` 与 `react-dom` 固定 19.3.1。领域包当前的 optional peer 随之移除。现有 `src/react` 的导入已经对应这组依赖：`@wasmoffice/<format>/core/*` 与 `/web/*`、`@wasmoffice/wasm/engine-source` 与 `/abi/*`、`@wasmoffice/web-core/*`、`@wasmoffice/ui/*`。`react-dom` 目前只有 `packages/pptx/src/react/pptx-canvas-crop.tsx` 的 `createPortal` 用到，整包统一声明。
- **暂不采用的选项**：把四个领域包改成 optional peer，可以让只用一个格式的宿主少装约 3M–4M，但会多出"忘了装对应领域包"的运行时报错。安装体积已由 18.5M 的 Wasm 主导，先按普通依赖处理。
- **`@wasmoffice/ui` 必须是 peer**：`packages/ui/src/commands.tsx` 与 `packages/ui/src/panel-heading.tsx` 在模块级 `createContext`，`packages/ui/src/editor-style.ts` 有模块级 WeakMap。宿主装出两份 `@wasmoffice/ui` 时 context 失配、样式只注入一份，编辑器会静默失效。门禁要检查最终依赖树里只有一个 `@wasmoffice/ui` 实例。
- **迁移要求**：把四个 `packages/<format>/src/react` 迁到 `packages/react/src/<format>/`，并删除领域包的 `./react` 与 `./react/*` 导出。按不留旧 API 兼容路径的规则，不保留再导出垫片。
- **导出形状**：`exports` 声明 `./docx`、`./docx/*`、`./xlsx`、`./xlsx/*`、`./pptx`、`./pptx/*`、`./pdf`、`./pdf/*`，分别指向 `dist/<format>/index.js` 与 `dist/<format>/*.js`，类型指向 `dist/types/<format>/`。现有深路径导入随之改写：`@wasmoffice/docx/react/docx-message` → `@wasmoffice/react/docx/docx-message`，`@wasmoffice/xlsx/react/xlsx-message` → `@wasmoffice/react/xlsx/xlsx-message`，`@wasmoffice/pdf/react/pdf-messages` → `@wasmoffice/react/pdf/pdf-messages`。
- **仓库内消费方要同步改**：`examples/dev/formats.ts`（11 处，含 `MountedEditor` 类型与三处深路径动态导入）、`examples/web-sdk/app.js`（4 处动态导入）、`examples/web-sdk/react.tsx`（1 处）、`docs/references/development.md`（入口表与示例片段）、`docs/references/sdk.md`（`react` 入口的描述），以及私有 `test-lab/` 的 `tests/support/ui-host-source.ts` 与 `tests/integration/ui-package.test.ts`。`examples/dev` 在根 `bun run typecheck` 范围内，改漏会直接报错。
- **跨包引用**：`src/react` 现在用 `../core/*.js` 与 `../web/*.js` 相对路径。迁出后改成领域包的公开子路径 `@wasmoffice/<format>/core/*` 与 `@wasmoffice/<format>/web/*`。领域包 `exports` 已声明 `./core/*` 与 `./web/*`，`dist` 也保留同名目录，迁出不需要新增领域包导出。
- **构建改动**：`tools/build-packages.mbtx` 里写死的两个包名列表（`dist` 清理列表与构建列表）要加入 `react`。`packages/react/tsconfig.json` 的 `include` 参照领域包并带上 `../ui/src/env.d.ts`，`typecheck` 脚本让根 `bun run typecheck` 的 `--filter '@wasmoffice/*'` 覆盖到。`bun build --no-bundle --root packages/react/src` 保持 `<format>` 目录结构，`react` 不会被打进产物。
- **迁出可行性已核对**：领域包 `src` 中除 `src/react` 外，没有任何文件导入 `@wasmoffice/ui` 或 `react`，也没有文件反向导入 `src/react`。删除领域包的 React peer 与 `./react` 导出不会影响 `core`、`web`、`headless`、`worker`。
- **样式**：Tailwind 产物继续作为 ESM 字符串进入实例 ShadowRoot（`packages/ui/dist/styles.js`），宿主不需要安装 Tailwind。
- **消费冒烟**：`examples/web-sdk/react.tsx` 覆盖 Strict Mode、宿主外部控件、自定义工具栏、属性面板和关闭前保存提示；四个子路径各自挂载一次。`app.js` 与 `react.tsx` 现在都从 `@wasmoffice/<format>/react` 导入，迁出后改为 `@wasmoffice/react/<format>`。
- **发布前要定的 API 缺口**：
  - 组件没有 `ref`，宿主只能靠 `onReady` 取实例，且 `onReady` 只在首次初始化触发。
  - 插槽上下文 `EditorSlotContext` 没有 `editor`，宿主工具栏只能用共享命令。
  - 命令集不能由宿主注册。

### 各发布单元的编译后端

| 发布单元 | 后端 | 说明 |
| --- | --- | --- |
| npm `@wasmoffice/wasm` 与四个领域包（浏览器 Worker） | wasm-gc | 现状固定。原始产物导入 6 个 `wasm:js-string` builtin 函数和 15,431 个导入字符串常量；用 `builtins: ["js-string"]` 与 `importedStringConstants: ""` 编译后没有自定义宿主函数导入 |
| npm `@wasmoffice/ui` 与 `@wasmoffice/react` | 无 MoonBit 后端 | 纯 TypeScript 与 JSX；运行时加载同一份 wasm-gc 引擎 |
| Node 与 Bun 无 DOM 路径 | 同一份 wasm-gc | 不另编 |
| Cloudflare 资产 | 同一份 wasm-gc | `engineBuildIds` 必须与 npm 一致 |
| mooncakes `wasmoffice/bridge` | 不固定 | 发布源码，后端由消费方决定。`preferred_target = "wasm-gc"`；inline wasm 使 native 与 js 当前不可用 |
| P21.2 CLI | native（C 后端，暂定） | 前提是拆掉 inline wasm；未拆前用 wasm-gc 加 `moonrun` |
| Swift | native（C） | 静态库 `pkgtype(kind: "foreign_library")` 与 `#export_name`，宿主调用 `moonbit_init()` |
| crates.io、PyPI、RubyGems、Hex、NuGet、Maven | native（C）加 `extern "C"` | `extern "C"` 已实测可用 |
| pub.dev | Web 用 wasm-gc；桌面与移动用 native（C）加 `dart:ffi` | 首批建议只发 Web |
| 传统 wasm | 暂不规划 | 当前产物不可用，见下 |
| LLVM | 待实测 | 固定工具链上被禁用 |

传统 wasm 的 release 产物有三个问题：内存声明是 `(memory $0 18 1)`，Node 拒绝编译；缺少 `abi_memory` 导出，而 `packages/wasm/src/abi/byte-transport.ts` 依赖它；需要宿主提供 `wasi_snapshot_preview1.random_get`。

native 暂定用 C 后端。官方文档说明 native 的 debug 与 release 可能使用不同后端，`MOONBIT_NEW_NATIVE` 可以强制 C 后端或启用新 native 后端；新 native 后端与 LLVM 的关系未验证。

### 后端待办

- 实测 LLVM 后端：启用方式、产物、优化级别，以及与 native（C）的对比。固定工具链当前报 `Error: LLVM backend is disabled`。
- 排查传统 wasm 的内存声明与 `abi_memory` 导出，确认它能否作为非浏览器兜底。
- 确认 native release 实际使用的 C 编译器与优化级别。驱动支持 gcc、clang 与 tcc，可用 `MOON_CC` 覆盖。
- 拆掉 `modules/bridge/src/common/byte-transport.mbt` 的 inline wasm 后，用同一批语料实测 native 与 wasm-gc 的耗时和内存。

### 流水线阶段

1. 触发：tag `v*` 进入正式流程，`workflow_dispatch` 进入 dry-run。
2. 固定工具链：`moon-toolchain` 的 Moon CLI `0.1.20261126` 与 `moonc v1.0.0-rc1+3c0520448`、`.bun-version` 的 Bun 1.4.2、Node 26。先运行 `tools/prepare-dependencies.mbtx` 核对补丁。
3. 构建：`bun run build` 与 `bun run api`。
4. 门禁：`bun run check`。功能回归在私有 `test-lab/` 运行，公开构建不依赖它。
5. 一致性不变量：
   - `engineBuildIds[format]` 等于打进 `@wasmoffice/wasm` 的 Wasm 字节 SHA-256。
   - 领域包依赖的 `@wasmoffice/wasm` 与 `@wasmoffice/web-core` 版本等于本次版本。当前写死 `0.0.1`，发布前改为单一版本源。
   - 领域包不再声明 `react`、`react-dom` 与 `@wasmoffice/ui`，`exports` 里没有 `./react` 与 `./react/*`。
   - `@wasmoffice/react` 依赖四个领域包、`@wasmoffice/wasm` 与 `@wasmoffice/web-core`，版本等于本次版本；`react` 与 `react-dom` peer 固定 19.3.1，`@wasmoffice/ui` peer 等于本次版本。
   - `@wasmoffice/react` 的 `exports` 覆盖四个 `./<format>` 与 `./<format>/*`。
   - 最终安装树里 `@wasmoffice/ui` 只有一个实例。
   - 引擎 ABI 仍为 19，Worker 与 Wasm 来自同一构建。
   - `LICENSE`、`NOTICE` 与 `UNICODE-LICENSE` 随包分发，各包的 `private: true` 已移除。
6. 消费侧冒烟：干净目录执行 `bun pm pack` 取得八个必发包的 tarball（`wasm`、`web-core`、`ui`、四个领域包、`react`），安装后运行 `examples/web-sdk` 的 `app.js`、`react.tsx`、`headless.js` 与 `headless-node.mjs`。
7. 拓扑发布：mooncakes 的 `wasmoffice/bridge`；npm 按 `wasm` → `web-core` → `ui` → 四个领域包 → `react` → `devtools`；随后部署 `wasmoffice.dev` 的文档与版本化资产。
8. 发布后校验：从各 registry 拉取刚发布的版本运行最小消费脚本。npm 用 dist-tag 回指实现回滚，其余 registry 的撤回能力在发布前核对。

### 实现归属

版本源与打包门禁归 `tools/build-packages.mbtx` 和新增的发布脚本。各 registry 凭据归 CI secrets。文档与资产部署归 Cloudflare 配置。公开构建不引用 `test-lab/`。

### 只发布 bridge 的依赖后果

`modules/bridge/moon.mod` 导入 `wasmoffice/core@0.0.1`、`wasmoffice/formats@0.0.1` 与 `wasmoffice/layout@0.0.1`，`modules/bridge/src` 下的包直接导入这些模块的子包。只发布 `bridge` 时，外部宿主无法解析这些依赖，发布前需要选定一种做法：

- 把三个内部模块以 `moon.mod` 的 `private` 受限可见发布，仅供 `bridge` 解析，对外仍不可见。
- 把内部模块源码随 `bridge` 分发。这会复制实现，与单一实现路径冲突，不建议。
- 把 mooncakes 发布限定为版本登记与内部拉取，不承诺外部可构建。

本机未登录 registry，`moon publish --dry-run` 在 `modules/bridge` 返回 `Registry login is required`，可发布性尚未验证。

### Swift 路径

Swift 绑定依赖 native 后端产出的静态库，即 `pkgtype(kind: "foreign_library")` 与 `#export_name`，宿主调用 `moonbit_init()`。先交付源码包加 C shim 的 SPM 包，再评估 XCFramework 二进制 target；后者需要 Apple 工具链与 macOS runner。

## 关键技术边界

1. **严格控制 Wasm Imports**：
   - 定期检查四份单格式 `<format>.wasm` 的导入表。除标准 WasmGC `js-string` builtins（在支持环境下）或最小字节传输桥接外，禁止引入绑定浏览器全局对象的 import。
   - wasm-gc 原始产物导入 6 个 `wasm:js-string` builtin 函数（`length`、`charCodeAt`、`equals`、`concat`、`fromCodePoint`、`fromCharCodeArray`）和导入字符串常量。发布产物在 loader 的编译选项下没有自定义宿主函数导入。"零宿主导入"指没有自定义宿主函数，不是没有任何导入。
   - 若目标非浏览器运行时（如特定版本的 Wasmtime）尚未完整支持 `js-string` builtins，在 `P21.3` 构建目标中提供标准 WasmGC / 传统线性内存编译配置，核心业务源码保持同一套。
2. **字体与图像资源的宿主中立性**：
   - 字体始终以字节切片 + 显式 `profile` 映射注入核心，不依赖操作系统字体注册表或 CSS Font Loading API。
   - 图像尺寸嗅探与 PDF 导出所需的像素数据在 MoonBit 内独立完成，无需回调宿主 Canvas。
3. **不预建多语言万能框架**：
   - 只为已确定的 CLI 和目标宿主编写薄适配层，直接复用 JSON/二进制命令协议，不维护庞大的跨语言对象映射生成器和旧版兼容垫片。
4. **native 后端与 inline wasm**：
   - 固定工具链的 `--target native` 产出可独立运行的原生可执行文件，静态链接工具链自带的 `libruntime.a`；`extern "C"` 可用；`--target llvm` 在该工具链上被禁用。2026-12-09 在 macOS arm64 实测。
   - 工作区 native 构建的唯一阻塞是 `modules/bridge/src/common/byte-transport.mbt` 的四个 inline wasm，编译器报 4156。`core`、`layout`、`formats` 以及 harfbuzz、pdflite、shunge/image 已产出 native 目标文件。
   - 这是编译层面的证据。native 下的字体、像素解码与 PDF 输出行为未验证，不能据此宣称与浏览器路径等价。P21.2 的 CLI 宿主暂定用 native（C 后端），前提是解决 inline wasm；未解决前用 wasm-gc 加 `moonrun`。
