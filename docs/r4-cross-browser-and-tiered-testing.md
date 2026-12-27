# R4 跨浏览器支持、ODC2 渲染等价契约与分层测试架构重构

状态：`planned`（尚未实施；当前工作树浏览器验收仍限定为 Chrome/Chromium）
功能优先级：`P1`
日期：`2026-12-27`
基线：主仓 `a70a60a` · 私库本地检出 `30778a6` · 主仓 gitlink `75365ea`
依赖：[P27](implemented/p27-headless-rendering.md)、[P29](implemented/p29-runtime-embedding.md)、[P37](implemented/p37-native-cli.md)、[P38](implemented/p38-native-raster.md)、[P44](implemented/p44-language-bindings.md)、[P54](implemented/p54-full-platform-distribution.md)、[R2](implemented/r2-architecture-and-performance.md)、[R3](implemented/r3-retained-scene-and-quality-gates.md)
入口：[实施顺序与交付规则](references/roadmap.md#实施与完成口径) · [测试说明](references/testing.md) · [SDK 合同](references/sdk.md)

## 1. 概述、原则与 ROI 边界

本方案按 Day-One 标准重构 WasmOffice 的全栈测试分层与跨端覆盖矩阵，将浏览器覆盖从单内核 Chrome/Chromium 扩展为桌面端三大引擎（Linux Chromium、Linux Firefox、macOS Playwright WebKit）并补齐正式版 macOS Safari 冒烟，同时统一 4 平台 Native CLI 与 9 门语言绑定（31 个语言×平台组合）的验收契约。

核心架构原则是：**核心全量覆盖 + 封闭接口合同 + 高风险跨层组合 + 真实成品消费**。项目利用两条封闭、版本化的接缝向 `M + N` 方向收敛复杂度，同时如实保留接缝之外的真实风险覆盖（不宣称“零遗漏彻底解耦”）：

- **`ODC2` 场景协议**（25 项操作码，单一来源见 [scene-opcodes.json](../modules/layout/scene-opcodes.json)）：隔离排版核心与 Canvas2D / 无头光栅器；浏览器仍存在绕过 `ODC2` 的直绘与缓存路径，须在 Layer 3/4 显式覆盖。
- **C ABI**（12 个导出函数，见 [wasmoffice.h](../modules/ffi-native/include/wasmoffice.h)）：隔离文档核心与原生宿主；64 位 Range、取消与流式写回位于 12 函数之上的宿主层协议，须按公开能力补充测试。

职责边界：本方案拥有全栈五层测试架构、双层不可变执行记录、Layer 5 Native/CLI/31 组合加固契约以及基于 [P54](implemented/p54-full-platform-distribution.md) 已交付 `v0.0.5` 16 渠道的 `release.yml` 发布前就绪与暂存源校验门禁。

### 1.1 用户结果

- **跨引擎嵌入方**：开发者可在桌面端 Chrome、Firefox 与 Safari（macOS）接入 SDK，获得经真实对应版本验证的能力探测、最低版本基线与明确降级合同。
- **CI 与研发迭代**：消除串行瓶颈、重复检出与漏跑；纯格式/视觉回归下沉至确定性无头层；新增格式特性优先补充 Layer 1/2，只有触及渲染/Web/FFI 边界时才扩展对应上层。
- **单一事实源**：按断言级迁移清单完成一次等价验证后，同批删除被替代的冗余浏览器测试，不长期双轨维护。

### 1.2 范围边界与不做项（ROI 边界）

- 在 R4.5 完成完整矩阵验收前，`AGENTS.md`、[SDK 合同](references/sdk.md) 与[测试说明](references/testing.md) 继续维持 Chrome/Chromium-only 声明。
- 移动端浏览器（iOS Safari、Android Chrome）与 Windows WebView2 不在 R4 首批范围内。
- **明确延后 / 不做的低 ROI 项**：
  - 不在 9 门语言上重复跑完整四格式语料库（格式语义由 MoonBit Layer 1 负责）。
  - 不穷举“操作码 × 混合模式 × 采样 × DPR × 浏览器”全笛卡尔积，优先覆盖风险组合与边界。
  - 不要求跨平台字节级像素完全相同（允许经校准的亚像素抗锯齿容差）。
  - 不纳入 Linux WebKit 主矩阵，也不在每个 PR 上跑真 Safari 全套 UI。
  - 不在所有语言里每次真实分配 `256 MiB` 或在每个平台构造真实 `> 4 GiB` 文件（`256 MiB` 由 C 层验证，语言层验证错误映射；64 位偏移用稀疏文件或模拟范围源验证）。
  - 不自动化所有 OS 系统 IME 弹窗或剪贴板权限气泡（状态机自动化 + 定期实机抽检）。
  - 不自建完整 Selenium/WebDriver 框架，Safari 冒烟使用极薄 W3C HTTP 脚本。
  - 不强行构建包含全量参考工具的 ARM CI 镜像（先测 ARM Native 实际耗时再决定）。
  - 不设“每语言 `< 5s` / 每 CLI `< 10s`”硬性资格门槛（改用暖启动目标预算，冷安装耗时单独记录）。

## 2. 现状基线与已核实缺口（2026-12-27）

以下数据已对照主仓 `a70a60a`、私库本地检出 `30778a6` 与主仓 gitlink `75365ea` 核实；静态扫描数字严格区分“文件数”与“执行计划数”。

### 2.1 浏览器基线（文件数 vs 执行计划数）

- `test-lab/tests/browser/` 共 **771 个 `*.spec.ts` 文件**（Top 5 前缀共 648 个：`xlsx-*` 203、`pptx-*` 203、`docx-*` 159、`c0-*` 55、`canvas-*` 28）。
- 默认 Linux 配置 **忽略 41 个本地参考文件**（`test-lab/playwright.config.ts` 与 `test-lab/tools/local-references.ts`），并非全部 771 文件均在 CI 执行。
- 启发式文本扫描（如 691 含 UI、531 含 Canvas、386 含读像素、14 纯无头候选）缺少可复现断言分类，**仅作规模估算，禁止作为删除依据**。
- 按 `test-lab/tools/run-report.ts` 与 `test-lab/cases/suites.json`，当前默认浏览器执行计划为 **1,575 项**（`browserFoundation` 1,481 + `browserLifecycle` 54 + 文本 17 + LO DOCX 20 + Shared DOCX 3），另有 **125 项**本地参考与受环境变量控制的 P17–P19 外部案例。计划数不等于已验证通过数。

### 2.2 基础设施单引擎耦合与隐式 Chromium 依赖

- `test-lab/playwright.config.ts`：仅配置单个 `chromium` project；`fullyParallel: false`、默认 `workers: 1`、CI 重试 `1`；顶层 `use.launchOptions.args` 含 Chromium 专有 `--no-sandbox`、`--disable-dev-shm-usage`。
- `test-lab/playwright.large.config.ts`：硬编码 `channel: "chrome"` 与固定 `/tmp` 运行目录；`test-lab/package.json` 的 `browsers` 仅安装 `chromium`；[ci.Dockerfile](../docker/ci.Dockerfile) 仅预装 `playwright@1.63.0` 的 `chromium`。
- **直接与间接 Chromium 依赖**：除直接调用 **45 个文件（57 处调用）`newCDPSession`**、**59 个剪贴板权限**、**2 个 `channel: "chromium"`**（`office-print.spec.ts`、`pptx-canvas-crop.spec.ts`）外，还存在间接耦合：`test-lab/tests/support/cdp.ts` 的 `chromeChannel()`（17 个 spec 调用）、`xlsx-search.ts` / `xlsx-formula.ts` / `clipboard.ts` 间接 CDP、`p19-pptx-golden.spec.ts` 独立 Chromium 启动与版本校验，以及 **35 个文件（105 处文本匹配）硬编码 `Control+`**（需核对 macOS 快捷键）。
- **权限差异**：Playwright `1.63.0` 中 Firefox 与 WebKit 支持的剪贴板权限集合不同，不能笼统写成“全部直接拒绝”。
- **报告器与私库版本漂移**：`test-lab/tools/reporter.ts` 已按 `title + project` 查找计划项，`test-lab/tools/merge-shards.ts` 已按 `${runtimeProfile}:${title}` 去重；但两者最终完整性校验（`requireExactSet`）**仍仅比较 `title`**，且 `merge-shards.ts` 在合并时重新生成执行计划。同时 [.github/workflows/ci.yml](../.github/workflows/ci.yml) 全部 **18 次 `test-lab` 检出均未传递 `ref`**，存在不同 job 拉取不同私库 SHA 的风险（评审期间本地检出 `30778a6` 与 gitlink `75365ea` 已出现 `c_consumer.c` 版本预期与框架测试差异）。

### 2.3 ODC2 解耦与 P38 Parity 实测盲区

- **协议静态事实一致**：[scene-opcodes.json](../modules/layout/scene-opcodes.json) 含 25 项操作码（`0–13, 15–25`）、4 路径段、7 混合模式、3 栅格模式、3 图像采样，header 28B、node 56B、状态栈 128、图层深度 8。
- **已核实的无头执行器消费缺口**：
  - `integerScreenGlyphs` 在 [drawing.ts](../packages/web-core/src/drawing.ts) 实际改变字形绘制模式；但在 Node（`packages/node/src/raster/executor.ts` / `surface.ts`）与 Rust（`native/crates/wasmoffice-raster/src/executor.rs` / `surface.rs`）中仅保存和恢复状态，未见字形执行路径消费该开关。
  - `stroke_raster`、`glyph_raster` 与 `chartTile` 缓存存在类似消费/行为差异。
  - [check-scene-opcodes.mbtx](../tools/check-scene-opcodes.mbtx) 仅检查源码常量与分支映射，不验证操作数布局、资源生命周期或预算一致性，且未纳入 `bun run check`。
- **当前 P38 Parity 门槛过宽**：按 [P38 记录](implemented/p38-native-raster.md)，`xlsx-merged-styled` 中 Chromium 与 CPU MAE 为 `5.2060` / `5.7662`（失配率 `16.83%` / `16.61%`），CLI 与 Node MAE 为 `1.0090`（失配率 `2.72%`）。现有测试仅断言 `fg > 20` 与全图 `MAE < 12`（Cr vs CPU）/ `< 8`（CLI vs Node），会稀释局部细线或字形丢失。
- **绕过 `ODC2` 的真实 Web 绘制与缓存路径**：[collaboration-overlay.ts](../packages/web-core/src/collaboration-overlay.ts)（`measureText`/`fillText`）、[page-canvas.ts](../packages/docx/src/web/page-canvas.ts)、[pdf-redaction.ts](../packages/pdf/src/web/pdf-redaction.ts)、[presentation-media.ts](../packages/pptx/src/web/presentation-media.ts)、[spreadsheet-input.ts](../packages/xlsx/src/web/spreadsheet-input.ts)、[image.ts](../packages/web-core/src/image.ts)（WebP/EXIF）、[canvas-surface.ts](../packages/web-core/src/canvas-surface.ts)、[worker-raster.ts](../packages/web-core/src/worker-raster.ts)（保留两场景与 8 MiB 预算）及 [drawing-damage.ts](../packages/web-core/src/drawing-damage.ts)。

### 2.4 保存降级与 `OffscreenCanvas` 回退现实差距

- **保存降级并非无条件回退 Blob**：[download.ts](../packages/web-core/src/download.ts) 与 [pdf.ts](../packages/pdf/src/web/pdf.ts)、[xlsx.ts](../packages/xlsx/src/web/xlsx.ts)、[pptx.ts](../packages/pptx/src/web/pptx.ts)、[controller.ts](../packages/ui/src/controller.ts) 对大型流式与 Range 来源严格要求宿主 `onSave` 或文件句柄，两者皆无时刻意拒绝（禁止无界 Blob 聚合）。
- **`OffscreenCanvas` 回退尚不完整**：`connection.ts` 调用 `transferControlToOffscreen()`，且 [canvas-surface.ts](../packages/web-core/src/canvas-surface.ts)、[canvas-context.ts](../packages/web-core/src/canvas-context.ts)、[thumbnail.ts](../packages/web-core/src/thumbnail.ts) 在主线程路径中仍会创建 `OffscreenCanvas`。

### 2.5 原生 CLI、C ABI 与 9 语言交付缺口

声明支持矩阵为 **31 个语言×平台组合 + 4 平台 CLI**（Linux 两架构各 8 语言、macOS 9 语言、Windows 6 语言）。核实缺口如下：

- **去环境变量成品验收缺失**：`ci.yml` 的 `native-matrix` 同时导出了 `WASMOFFICE_NATIVE_LIB`、`WASMOFFICE_NATIVE_LIB_DIR`、`LD_LIBRARY_PATH`、`DYLD_LIBRARY_PATH` 与 `PKG_CONFIG_PATH`。仅 Python 取消了其中 1 个变量做 venv 冒烟；其余 8 门语言均在开发环境直连测试（`.NET` 用 `ProjectReference`、Ruby 用 `ruby -Ilib`、Swift 未仓外测 XCFramework）。
- **已确认交付/线程缺陷**：
  - **Elixir NIF 缺少单 Session 互斥保护**：[wasmoffice_nif.c](../bindings/elixir/c_src/wasmoffice_nif.c) 仅存裸指针且 `ERL_NIF_DIRTY_CPU_BOUND` 不保证同一资源串行，多 BEAM 进程共享 Session 可能违反 C ABI 线程合同。
  - **Go `.pc` 不可迁移且未随归档分发**：[build-native.mbtx](../tools/build-native.mbtx) 生成的 `wasmoffice_native.pc` 含仓库绝对路径，且 [.github/workflows/release.yml](../.github/workflows/release.yml) 归档未包含 `.pc`。
  - **Python 单测未进 CI 且平台耦合**：[test_wasmoffice.py](../bindings/python/tests/test_wasmoffice.py) 含 `.so`/gcc/固定 mypy 路径且 `native-matrix` 未运行它。
  - **4 平台 CLI 仅测 `version`**：`p37-native-cli.test.ts` 与 `p38-native-raster.test.ts` 未覆盖 `linux-arm64`、`darwin-arm64` 与 `windows-x64`。
  - **分发验收遗漏**：R4 前版漏列 Elixir Hex 成品消费验收，Windows Go/Elixir 排除边界也需在 CI 与文档中统一声明。

### 2.6 全仓 CI 漏跑、MoonBit、Node 与发布门禁缺口

- **集成测试漏跑**：`test-lab/tests/integration/*.test.ts` 未进 `ci.yml` 的有 **25/46**（本地 `30778a6`）或 **25/47（53.2%，gitlink `75365ea`）**。注意 `dsh-wasmoffice-live.test.ts` 仅绑定 `127.0.0.1` 本地 HTTP，应保留而非排除。
- **MoonBit 测试漏跑与口径漂移**：
  - 公开 `modules/` 含 **24 个 `*_test.mbt` + 78 个 `*_wbtest.mbt`，共 32 个目录**；`ci.yml` 仅显式选中 12 包，**漏跑 20 个目录**（含 `core/archive`、`formats/{docx,xlsx,pdf,pdf-convert,internal/image,internal/chart}`、`importers/*`）。
  - 私有 `test-lab/tests/moon/` 共 **866 个文件**；`cases/suites.json` 映射 **829 个文件**，展开为 **2,170 项测试名称**（+ 63 项 `publicMoon` = 2,233 项），另有 **37 个未映射文件**（其中 **36 个含共 81 条测试声明**，部分由 P15 容器事务与 P16 Golden 等独立工具执行，另 **1 个**为仍被 P17 工具引用的辅助文件）。`test-lab/tools/loop.mbtx` 注入的 `moonbit-community/harfbuzz/blob` 与当前 `modules/layout/moon.mod` 的 `wasmoffice/harfbuzz` 存在包名漂移。
- **探针事实修正**：`test-lab/tests/probes/` 实际含 **20 个 `c0-*` 探针**；`test-lab/tests/probes/pdf/` 仅 Git 跟踪 **4 个文件**（1,993 含本地构建与 `.mooncakes`），且 `ci.yml` 与 `test-lab/tools/server.ts`（`/pdf-probe.wasm`）仍主动构建与提供它，**严禁直接删除**。
- **真实 Node 覆盖现状修正**：`p16-core`、`node-engine`、`editing`、`performance`、`node-sdk`、`p24`、`p30` 已有 `node` 执行；真正缺口是 P38 Node 模块部分测试、7 个 `packages/collaboration*/tests/`（含 [storage-sqlite.ts](../packages/collaboration-server/src/storage-sqlite.ts) 的 `node:sqlite`）及 P52 真服务链路在 Node `24.0.0` 下限与固定 `26.15.1` 上的实测。
- **CI 串行与重复开销**：`ci.yml` 触发包含 `pull_request (release)`、`workflow_dispatch` 与 `workflow_call`；`build-and-prepare` 串行阻塞全 DAG，完整运行含 **18 次 Infisical、18 次私库检出、17 组双重安装（共 35 次显式 `bun install`）**，Linux x64 原生库与 Rust Release 重复构建，`wasmoffice-built` 过胖；[run-ci.sh](../docker/run-ci.sh) 仅跑筛选集与 `1/12` 分片且与 CI 漂移；[ci-image.yml](../.github/workflows/ci-image.yml) 使用 `latest` 且未固定 digest。
- **Flaky 源**：`ws-server.test.ts` 含 20/30 ms 固定等待，`p52-postgres-s3-redis.test.ts` 含约 1,100 ms 租约等待，`quality/harness.ts` 使用固定端口。
- **发布门禁漏洞（[release.yml](../.github/workflows/release.yml)）**：
  - 当前仅检查同 SHA 是否存在任意成功的 `ci.yml` 运行，加入 `main` 快速门禁后会错误放行未跑全矩阵的提交。
  - npm / mooncakes 发布与 Native 构建并行，存在半发布风险。
  - `moon publish --dry-run || moon check` 会掩盖发布演练失败。
  - `gh release upload --clobber` 重跑可能覆盖已被下游包固化 SHA-256 的原生归档。

## 3. 五层正交测试架构与高效 CI 拓扑

```mermaid
flowchart TB
    Doc["文档输入 (DOCX / XLSX / PPTX / PDF)"] --> Core["MoonBit 核心 (解析 / 编辑 / 计算 / 排版 / 序列化)"]
    Core --> Bytes["保存字节与语义输出"]
    Core --> Scene["ODC2 封闭场景协议 (25 项操作码)"]
    Core --> CAbi["C ABI 封闭接口 (12 个导出函数)"]
    Bytes --> L1["Layer 1: Core & Format (零浏览器)"]
    Scene --> Headless["Rust tiny-skia (P38) / Node CPU (P27)"]
    Headless --> L2["Layer 2: Headless Visual (零浏览器)"]
    Scene --> Canvas["Browser Canvas2D (packages/web-core)"]
    Headless -. "分区域 Parity 合同" .-> L3["Layer 3: Renderer Parity (Cr + Ff + Wk)"]
    Canvas --> L3
    Canvas --> L4["Layer 4: Web Platform & UI E2E (Cr + Ff + Wk + Safari)"]
    CAbi --> L5["Layer 5: Native CLI & 9-Lang FFI (31 组合 + 4 CLI)"]
```

### 3.1 五层职责划分

| 层级 | 接缝与职责 | 执行环境 | 目标规模与原则 |
| --- | --- | --- | --- |
| **Layer 1：Core & Format** | 四格式解析/编辑/计算/保真/CRDT、公开 32 目录与私有 2,170 项 MoonBit 测试、真 Node 双版本集成与 C ABI 压测 | MoonBit + Node/Bun + `xmllint`/`qpdf`/`pdftotext`（零浏览器） | 承载全部纯逻辑、文件结构与事务边界用例 |
| **Layer 2：Headless Visual** | 排版、分页、图表、边框、遮罩、`c0-*` 与 `visual-diff`（保留 ONLYOFFICE/LibreOffice/Poppler 独立参照） | Rust `tiny-skia`（P38）为主 + P27 Node CPU（零浏览器） | 100% 确定性执行，替代经断言核对的纯视觉截图用例 |
| **Layer 3：Renderer Parity** | 同 `ODC2` 字节回放 + 同真实文件全链路对比，覆盖 25 操作码、非 `ODC2` 直绘路径与保留场景增量等价 | Linux Chromium + Linux Firefox + macOS Playwright WebKit | 约 20–30 个逻辑场景，分区域/语义容差与负控突变 |
| **Layer 4：Web Platform & UI** | WasmGC/Worker、Shadow DOM、焦点、IME、剪贴板、保存/Canvas 降级、协作 UI、框架消费与网站/示例冒烟 | 三引擎共享主套件 + `chromium-only` 隔离集 + 真 Safari 冒烟 | 目标约 60–90 个核心逻辑场景（无硬性文件数上限） |
| **Layer 5：Native CLI & 9-Lang FFI** | C ABI 基础契约、31 组合语言绑定契约、去环境变量成品包隔离消费、4 平台 CLI 全 6 子命令 | `linux-x64`、`linux-arm64`、`darwin-arm64`、`windows-x64` | 暖启动低耗时目标，冷安装耗时单独计量 |

### 3.2 WebKit 与真 macOS Safari 策略

| 对象 | 本质与图形后端 | 与真 Safari 重合度 | 策略 |
| --- | --- | --- | --- |
| Linux WebKit | WPE/WebKitGTK（FreeType/Fontconfig） | 仅内核逻辑相同 | 不纳入主矩阵 |
| macOS Playwright WebKit | CoreGraphics / CoreText / Cocoa（定制协议构建） | 高度接近，不等于正式版最低版本 | 纳入主力矩阵（`macos-15` runner） |
| 真 macOS Safari | `/Applications/Safari.app` 正式版 | 100% 真实环境（含沙箱与正式版基线） | `/usr/bin/safaridriver` 串行跑 5–10 条冒烟 |

### 3.3 跨引擎能力与降级合同

| 能力 | Chromium（Linux） | Firefox（Linux） | WebKit（macOS） | 真 Safari（`safaridriver`） |
| --- | --- | --- | --- | --- |
| WasmGC + `js-string` builtins | 必选支持 | 必选支持（正式版实测锁最低版本） | 必选支持（正式版实测锁最低版本） | 必选冒烟 |
| Module Worker + `ArrayBuffer` 转移 | 必选支持 | 必选支持 | 必选支持 | 必选冒烟 |
| `OffscreenCanvas` 2D / DOM Canvas 回退 | 必选（含模拟失败回退） | 必选（含模拟失败回退） | 必选（含模拟失败回退） | 冒烟抽检 |
| 原生 `copy`/`cut`/`paste` 与异步剪贴板降级 | 必选 | 必选（按 Playwright 实际权限配置） | 必选（手势上下文验证） | 受控冒烟 |
| 小文档 Blob / 大流式 `onSave` / 受控拒绝 | 必选（含 picker 写回） | 必选（无 picker 时按 5 场景合同） | 必选（无 picker 时按 5 场景合同） | 必选降级与拒绝冒烟 |
| IndexedDB + `crypto.subtle` + `File.slice`/Range | 必选支持 | 必选支持 | 必选支持 | 冒烟抽检 |
| CDP / 打印 / 双屏投影 | `chromium-only` 隔离 | 不适用 | 不适用 | 不适用 |

### 3.4 并行 CI DAG 与缓存 Artifact 拆分

消除 `build-and-prepare` 单点串行阻塞与 Linux x64 原生重复编译，所有下游只拉取所需小体积 artifact：

```text
freeze-plan (构建前冻结主仓 SHA、私库 gitlink SHA、版本/ABI，生成不可变 plan.json)
├── static-checks (校验 plan.json；bun run check 含 check:scene-opcodes / naming / versions)
├── moon-public (校验 plan.json；全部 32 目录黑盒+白盒+文档测试，ffi-native 原生与 collab 双后端)
├── moon-private (校验 plan.json；独立构建副本跑 test-lab/tests/moon 既有 2,170 项及归属处置后的全部测试，严禁产物流入发布链)
├── build-sdk-wasm (校验 plan.json；产出 dist/tarballs/辅助包及不可变 sdk-artifacts.json)
│   ├── layer1-node-integration (校验 plan.json + sdk-artifacts.json；Node 26.15.1 + release/Nightly 加 Node 24.0.0)
│   ├── layer1-collab-services (校验 plan.json + sdk-artifacts.json；PG / RustFS S3 / Redis，运行于目标 Node)
│   ├── web-consumers (校验 plan.json + sdk-artifacts.json；apps/website / examples / Vue/Svelte/Solid 真实消费)
│   └── layer4-browser-matrix (校验 plan.json + sdk-artifacts.json；Cr / Ff / macOS WebKit + chromium-only + 真 Safari)
├── native-linux-x64 (4 平台原生矩阵之一，校验 plan.json；单次编 libwasmoffice_native + CLI + .deb/.rpm + C ABI + 8 语言，产出 native-linux-x64-artifacts.json)
│   └── layer2-headless-visual (校验 plan.json + native-linux-x64-artifacts.json；P38 tiny-skia / P27 Node + 独立参考基线，产出 l2-baseline-artifacts.json)
├── native-other-3 (4 平台原生矩阵之其余 3 平台：linux-arm64 / darwin-arm64 / windows-x64，校验 plan.json；各产出 native-<platform>-artifacts.json 及 CLI/成品消费)
└── build-sdk-wasm + layer2-headless-visual ──▶ layer3-parity (校验 plan.json + sdk-artifacts.json + l2-baseline-artifacts.json；Cr / Ff / macOS WebKit，不被 Windows/macOS Native 阻塞)

qualify-and-merge (if: always()，校验 plan.json + 全部生产端 *-artifacts.json 及下游消费回执，汇总不可变 artifacts.json，零重算)
```

缓存与安全隔离策略：
- **按消费者拆分 artifact**：`sdk-dist`、`sdk-tarballs`、`p38-baseline`、`native-<platform>` 与 `website-dist` 独立上传（浏览器分片不下载 website Worker）。
- **私有隔离**：私有 `test-lab` 源码、输入语料与敏感失败证据严禁进入公共缓存或公共 artifact；Infisical 仅在必需的可信 job 中使用，不跨 job 传递凭据。
- **固定环境**：`ci-image.yml` 产物以不可变 digest 引用，本地 `docker/run-ci.sh` 与 CI 共用同一执行计划与容器摘要；Native 专用 ARM runner 不强制预装全套浏览器与参考工具。
- **工具链分层缓存**：Bun（按平台与双 lockfile）、MoonBit（registry 与构建缓存）、Rust（registry / 依赖编译 / 目标产物分离）、Playwright（Linux 镜像预装，macOS 按版本缓存）。

### 3.5 统一入口、路径感知快检、冻结计划与发布门禁

1. **统一入口**：收敛为 `test:layer1`–`test:layer5` 编排入口，本地、Docker 与 CI 共用同一份清单。
2. **路径感知快检（`main`）vs 完整矩阵（`release` / Nightly）**：

| 变更路径（`main` 快检） | 增量必跑层 |
| --- | --- |
| `modules/{core,formats,layout}` | 相关 MoonBit、L2、L3 与格式闭环 |
| `packages/{wasm,web-core}` | 三引擎 L3、Worker、保存与恢复专项 |
| `packages/{ui,react,web-element}` | 三引擎 L4 相关交互与真实框架消费 |
| `packages/node` | 真 Node（26.15.1）、流式与无头渲染 |
| `packages/collaboration*` | 服务端、协议、真实存储与 UI 同步 |
| `modules/ffi-native`、`native/` | 4 平台 C ABI、CLI 与受影响绑定 |
| `bindings/<lang>` | 该语言所有声明支持平台 |
| CI、工具链、公共协议、测试清单或未识别路径 | 保守执行完整受影响矩阵 |

- `main` 代码变更始终保留最低限度的真实浏览器与原生闭环；`release` PR、Nightly 与正式发布资格检查**禁止路径裁剪**。
3. **双层不可变记录（防假绿且不引入串行瓶颈）**：
   - `plan.json`（构建前由 `freeze-plan` 生成）：冻结主仓 SHA、固定私库 gitlink SHA、执行身份 `(caseId, operationId, surface, runtimeProfile, platform, arch, title)` 与预期矩阵。所有构建/生产任务在启动时校验 `plan.json`。
   - **生产端 `*-artifacts.json`**（各生产任务完成即刻生成，不阻塞无关分支）：`build-sdk-wasm` 产出 `sdk-artifacts.json`、`native-linux-x64` 与 `native-other-3` 各产出 `native-<platform>-artifacts.json`、`layer2-headless-visual` 产出 `l2-baseline-artifacts.json`，均绑定 `plan.json` 摘要与自身产物的实际 SHA-256。下游消费任务同时校验 `plan.json` 与所消费的 `*-artifacts.json`（`layer3-parity` 不被 `windows-2025` / `darwin-arm64` 构建阻塞）。
   - `qualify-and-merge`（`if: always()`）校验 `plan.json`、全部生产端 `*-artifacts.json` 及下游消费回执，写入汇总索引 `artifacts.json`；**合并阶段禁止重新生成 `plan.json` 或重算任一生产端摘要**；对缺失、多余、重复执行、意外 skip、引擎/SHA/产物错配、零选中执行与上游失败一律判失败。
4. **发布就绪门禁与统一发布顺序（[release.yml](../.github/workflows/release.yml)）**：
   - 统一发布流水线：`validate-release → build-all-candidates → 冻结候选归档与校验和 → 隔离暂存源 + 全矩阵成品消费 → qualify-release → publish-github-release → publish-registries → 外部安装冒烟`。
   - `validate-release` 必须绑定**完整矩阵**资格运行（禁止接受 `main` 快速门禁），绑定 release PR、目标树与私库 gitlink SHA。
   - 候选成品消费阶段仅允许暂存源重定向下载位置，必须清除 `WASMOFFICE_NATIVE_SHA256` 并使用各候选包自身携带的预期摘要校验；全部候选验证通过后，才复用**同一批已验证产物**对外发布（禁止重建后再发、消除半发布风险）。
   - 移除 `moon publish --dry-run || moon check` 兜底；禁止 `gh release upload --clobber` 覆盖摘要不同的已发布归档（仅允许复用同摘要产物）。
5. **分片、并发与 Flaky 治理**：
   - 按历史耗时执行最长任务优先（LPT）动态分片，分别实测 Linux 普通 UI（1/2/4 workers）、Chromium 隔离项、Firefox、macOS WebKit（1–2 workers）与真 Safari（单会话串行），目标最慢分片 `≤ 1.3 ×` 中位分片。
   - 移除固定 `sleep`（改为事件/就绪轮询），按运行/引擎/分片/worker 隔离端口与输出目录；随机测试落盘 seed 与最小复现。
   - **区分“重复计划执行（必须 = 0）”与“首轮失败率”**；核心完整性、保存、ABI、恢复与渲染合同**禁止通过重试掩盖失败**。

## 4. 五层详细测试合同

### 4.0 Layer 1 与 Layer 2 完整性规则

- **四步流水线（Discover → Classify → Execute → Verify）**：所有测试文件必须归入明确执行桶（`unit-zero-browser`、`integration-node-wasm`、`integration-native-cli`、`integration-collab-services`、`integration-browser-web-element`）。未分类文件直接阻断门禁，缺少依赖明确失败而非静默跳过。保留 `dsh-wasmoffice-live.test.ts`（`127.0.0.1`）。
- **MoonBit 全量发现**：纳入公开 32 目录（黑盒 + 白盒 + 文档测试）与私有 `test-lab/tests/moon/`（独立副本构建），用 `moon test --outline` 核对实际发现清单；对 37 个未映射文件（36 个含 81 条测试声明 + 1 个 P17 辅助文件）**逐文件登记归属**（并入主套件、保留为独立工具执行或核实已有等价替代），未归属直接阻断，并将 `2,170` 视为现有映射基线而非覆盖上限；同时修复 `loop.mbtx` 的 `harfbuzz` 包名漂移。
- **静态接缝检查**：将 `check:scene-opcodes` 并入 [package.json](../package.json) 的 `bun run check`。
- **真 Node.js 双版本覆盖**：`main` 运行固定 Node `26.15.1`，`release` / Nightly 强制同时执行 Node `24.0.0` 下限与 `26.15.1` 固定版；必须明确包含 **P38 Node CPU 模块校验、全部 7 个 `packages/collaboration*/tests/`、P52 真服务链路及其启动的子进程**（与候选 tarball、ESM、Worker、P27/P28/P33/P42、流背压/取消、SQLite、WebSocket 一并运行），记录实际 Node 运行时版本，**禁止以 Bun 执行结果替代 Node 证据**。
- **保留既有独立质量体系**：完整承接 `visual-run`（保留 ONLYOFFICE/LibreOffice/Poppler 独立参照）、`chaos-run`、`perf-run`（补 PDF；稳定计数器进 PR，计时进 Nightly）、`p16-core`、`p37`、`p38` 与 `c_consumer.c`。

### 4.1 Layer 3：ODC2 等价与非 `ODC2` Web 渲染合同（~20–30 逻辑场景）

1. **两类互补测试**：(a) 相同 `ODC2` 字节/资源/字体轮廓喂给全部执行器（含截断流、未知操作码、非法资源索引、栈深 128/图层 8/预算越界负控）；(b) 相同真实文件走各端完整生产链路。
2. **协议与消费语义核对**：覆盖 25/25 操作码（`0–13, 15–25`）、4 路径段、7 混合模式、3 栅格模式、3 图像采样；**必须修复或显式界定 `integerScreenGlyphs`、`stroke_raster`、`glyph_raster` 与 `chartTile` 缓存在 Node/Rust CPU 中的消费差异**，并用非整数坐标连续字形验证切换与 `restore`。
3. **分区域/分语义门槛**：几何、尺寸与裁剪独立断言；纯色内部精确比对；抗锯齿边缘使用独立校准容差；对字形、细线、图表、遮罩与透明通道设局部关键 ROI；用故意删细线/错字形/换混合模式/交换层次的负控突变验证门槛有效。
4. **绕过 `ODC2` 的 Web 渲染与增量序列**：覆盖 `collaboration-overlay`、`page-canvas`、`pdf-redaction`、`presentation-media`、`spreadsheet-input`、透明 PNG/EXIF JPEG/WebP/动画帧、非整数 DPR（`1.25`/`1.5`），以及连续状态序列（**初始 → 修改 → 移动 → 删除 → 重排 → 缓存淘汰 → 取消旧帧 → 重绘**）与冷启动全量结果等价并证明命中增量路径、预算与位图已释放。

### 4.2 Layer 4：Web 平台与 UI 交互合同（目标 ~60–90 逻辑场景）

共享主套件禁止直接或间接 CDP 调用、Chromium 专有权限与强制 `channel`，并统一平台快捷键（适配 35 个文件、105 处文本匹配的 `Control+`）。覆盖：

1. **WasmGC 与 Worker 生命周期**：`js-string` + imported string constants 真实加载、Blob 与 Module Worker、Worker 内独立能力探测、CSP/资源篡改诊断、ArrayBuffer 转移后所有权与多实例隔离。
2. **四格式闭环**：DOCX / XLSX / PPTX / PDF 打开、首屏非空、缩放/滚屏/缩略图、基础编辑、撤销/重做与保存重开校验。
3. **保存降级 5 场景矩阵**：(1) 可安全物化小文档 → Blob/宿主保存；(2) 大流式 + `onSave` → 完整消费与背压确认；(3) 大流式 + picker → 写回与失败清理；(4) 大流式且两者皆无 → **受控拒绝并保留未保存状态**；(5) 用户取消/宿主提前返回/写入失败 → 不标已保存且可重试。256 KiB 分块与 picker 能力解耦。
4. **`OffscreenCanvas` 真实回退矩阵**：分别模拟主线程与 Worker 缺失 `OffscreenCanvas`、2D context 失败与位图转移失败，验证打开、滚动、缩略图与导出真实可用。
5. **Shadow DOM、焦点、框架与消费端**：React 19 StrictMode、open ShadowRoot 隔离、Base UI 键盘与焦点回流、`mountWebEditor`、`<wasmoffice-editor>`（Vue/Svelte/Solid 真实消费工程），以及 `apps/website` 与 `examples/*` 构建产物加载冒烟。
6. **指针命中、剪贴板与 IME**：缩放/滚动/旋转/高 DPR 坐标换算；原生事件与异步剪贴板分别验证、拒权降级、剪切写入失败保原内容、防重复粘贴；IME `CompositionEvent` / `beforeinput` 状态机（真实系统输入法定期实机抽检）。
7. **存储、Range 与协作 UI**：IndexedDB 恢复日志、`crypto.subtle`、`File.slice`/HTTP Range 取消与协作叠层。

**`chromium-only` 隔离集**：仅保留真正依赖 Chromium 的 `showSaveFilePicker` 写回、底层打印与双屏投影/CDP 探针，不得与共享主套件重复选择。

### 4.3 真 macOS Safari `safaridriver` 冒烟（5–10 条，串行）

1. WasmGC、`js-string` builtins 与 Module Worker。
2. 四格式打开、编辑、保存与重开。
3. 精选 `ODC2` 关键绘制场景。
4. Shadow DOM 挂载、输入与焦点恢复。
5. 无 picker 时的宿主保存与受控拒绝。

说明：Playwright Firefox/WebKit 属于定制构建，不能替代正式版最低版本证据；若 GitHub `macos-15` 无法稳定运行 `safaridriver`，须标为**未验收**，不得以 WebKit 结果冒充。

### 4.4 Layer 5：Native CLI 与 9 语言 FFI 契约

将合同拆分为三个责任层，取消机械 `< 5s / < 10s` 硬性资格门槛（仅保留暖启动耗时目标，冷安装成本单列）：

#### 1. C ABI 基础契约（C / Rust 层）
覆盖 12 个导出函数：输入返回前复制（调用方可立即修改/释放）、输出由库分配并经库函数释放、`last_error` 借用期限、`close` 幂等与 `context_free` 单次释放、空输出与缺失 slot 区分、累计 `256 MiB` 附件限制、C status 与 JSON 业务错误分离、线程串行合同与资源计数/泄漏检测（替代“循环 20 次无崩溃”）。

#### 2. 语言绑定契约（31 个声明组合 + 宿主扩展）
- 生命周期、UTF-8/CJK/Emoji/含 `\0` 字节往返、四格式闭环、**保留 `importer`（第 6 种 ABI format）验证**、原生错误映射、多 Session 并发安全。
- **专项修复**：修复 Elixir NIF（[wasmoffice_nif.c](../bindings/elixir/c_src/wasmoffice_nif.c)）单 Session 互斥保护并测同 Session 并发/关闭/错误隔离。
- **宿主层协议**：对已公开 64 位 Range 与流式保存的宿主（Rust、Python 等），补充 `> 4 GiB` 逻辑偏移/稀疏文件、短读、越界、中途取消与原文件保护测试。

#### 3. 成品包分发验收（仓外全新消费目录）
在仓库外全新目录清除全部覆盖变量（`WASMOFFICE_NATIVE_LIB`、`WASMOFFICE_NATIVE_LIB_DIR`、`LD_LIBRARY_PATH`、`DYLD_LIBRARY_PATH`、`PKG_CONFIG_PATH`、`WASMOFFICE_NATIVE_SHA256`）与历史缓存，仅安装待发布成品（wheel、NuGet 主包 + RID 包、Java classifier JAR、native gem、Elixir Hex 包、Dart Native Assets、Swift XCFramework、Go `pkg-config`、Rust crate），核实实际加载路径/版本/ABI/架构、打开编辑保存重开与错误 ABI/缺失组件/错摘要负控。
- **暂存源与发布后切换**：发布前验证允许仅将下载源重定向至隔离暂存源，但禁止覆盖包内预期摘要；发布后外部冒烟必须同时清除 `WASMOFFICE_NATIVE_URL` 与 `WASMOFFICE_NATIVE_SHA256`，直连真实外部注册表/Release 校验。
- 修复 Go `.pc`：输出可迁移前缀并随 GitHub Release 归档分发。
- 平台下限兼容：Linux `manylinux_2_28` 在 `linux-x64` 与 `linux-arm64` 轻量容器中实际安装运行；macOS 对全部相关动态库/XCFramework/CLI 二进制用 `otool` 校验 `minos <= 13.0` 与动态依赖，并保留当前 macOS 真机消费（`minos` 仅证明静态部署目标，不宣称 macOS 13 已实机验证）。

#### 4. 4 平台 CLI 子命令契约
在 4 平台覆盖 6 子命令（`version`/`inspect`/`extract`/`exec`/`convert`/`render`）并保留 `p37-native-cli.test.ts` 既有事务/journal、转换矩阵、覆盖拒绝、失败不损原文件、Node 同字体交叉核对与 [exit.rs](../native/crates/wasmoffice-cli/src/exit.rs) 退出码 `0, 2–7` 及 Unicode 路径；Linux 两架构在干净容器实测 `.deb` / `.rpm` 安装运行。

#### 5. 4 平台 × 原生与 9 语言显式边界表（31 组合 + 4 CLI）

| 平台 | Rust + CLI | Python / .NET / Java / Dart / Ruby | Go（cgo） / Elixir（NIF） | Swift（XCFramework） |
| --- | --- | --- | --- | --- |
| `linux-x64`（8 语言） | 必测（含 `.deb` / `.rpm`） | 必测 | 必测 | 不纳入 |
| `linux-arm64`（8 语言） | 必测（含 `.deb` / `.rpm`） | 必测 | 必测 | 不纳入 |
| `darwin-arm64`（9 语言） | 必测 | 必测 | 必测 | 必测（含独立消费） |
| `windows-x64`（6 语言） | 必测 | 必测 | 明确不纳入（避免静默跳过） | 不纳入 |

## 5. 实施批次与正确依赖顺序（保留 R4.1–R4.6 编号）

修正前版三处依赖倒置（R4.2 依赖 R4.4、R4.3 依赖 L4 替代完成、R4.5 依赖 R4.6）：

```text
R4.1 现状冻结、测试发现分类、最小多 project 报告器、ODC2 静态检查、三引擎与真 Safari 探路
  ├── R4.2 L3 ODC2 等价合同与非 ODC2 Web 渲染路径
  ├── R4.4 L4 浏览器基础设施、核心宿主合同与真 Node 双版本回归
  └── R4.6 L5 Native / CLI / 31 组合加固与 Elixir/Go 修复（基于已交付 P54）
            ↓
R4.3 按断言级迁移清单分批下沉并删除已证明冗余的旧测试
            ↓
R4.5 并行 CI DAG 切换、发布就绪门禁、冷/热基线校准与支持声明更新
```

- **R4.1**：固定主仓与私库 gitlink SHA；实现 Discover→Classify→Execute→Verify 清单与 `moon test --outline` 核对；引入最小多 project 配置与双层不可变记录（构建前 `plan.json`、各生产端 `*-artifacts.json` 与汇总 `artifacts.json`）报告器；将 `check:scene-opcodes` 并入 `bun run check`；在本地与 `macos-15` 实测 Playwright Firefox/WebKit、`safaridriver` 及正式版 Chrome/Firefox/Safari 最低版本。
- **R4.2**：修复或界定 `integerScreenGlyphs` 等无头消费差异；扩展 `p38-native-raster-parity.spec.ts` 至同字节回放 + 全链路对照、分区域/语义容差、突变负控及绕过 `ODC2` 的渲染与增量序列，在三引擎全部通过。
- **R4.4**：剥离直接/间接 CDP 与权限耦合，适配 `Control+`；落地保存 5 场景矩阵、`OffscreenCanvas` 真实回退、Wasm/Clipboard/IME 状态机、网站/示例加载冒烟与真 Safari 脚本；补齐真 Node `26.15.1` / `24.0.0` 双版本回归与统一 `test:layer1`–`test:layer5` 入口。
- **R4.6（并行，基于 [P54](implemented/p54-full-platform-distribution.md) 已交付的 16 渠道加固）**：修复 Elixir NIF 互斥保护与 Go `.pc` 可迁移分发；拆分 Python 单测消除 Linux-only 耦合；补齐 C ABI 基础契约、31 组合语言验收、清覆盖变量仓外成品消费、4 平台 CLI 全契约与 Linux `.deb`/`.rpm` 容器安装。
- **R4.3（断言级迁移，禁止按文件前缀批量删除）**：`c0-*` 与 `canvas-*` 中包含非纯视觉断言（如 `c0-docx-password.spec.ts`、`c0-pptx-media.spec.ts`、`canvas-zoom.spec.ts`、`shared-docx.spec.ts`、`lo-docx.spec.ts`、`p14-environment.test.ts`）。每批迁移须建立清单（旧 `caseId`、旧断言、目标层/新 `caseId`、独立预期、负控、宿主保留项、同版本对照、删除状态），满足 **7 条前提**方可删除旧测试：断言 100% 登记、新测试等价或更强、保留浏览器交互断言、同 SDK/语料/字体完成一次对照、负控稳定失败、更新清单/报告器、同批删除不留双轨。**特别禁止删除 `test-lab/tests/probes/pdf/`**，直至 `ci.yml` 与 `test-lab/tools/server.ts` 的 `/pdf-probe.wasm` 调用链完全替代。同时清理无引用历史 `c0-*` 探针，并将浏览器依赖迁出 `test-lab/tests/unit/`。
- **R4.5**：切换第 3.4 节并行 DAG、[run-ci.sh](../docker/run-ci.sh) 共用执行计划、`ci-image` 固定 digest、路径感知 `main` 快检、全矩阵 `release`/Nightly 与 `release.yml` 统一发布门禁/发布后冒烟；在旧门禁仍有效时完成一次新旧完整对照，并用 2–3 次同类 CI 冷/热缓存基线完成初始分片与预算校准（少量样本仅作初始校准，后续持续遥测调整）；全绿且外部注册表验收完成后，再更新 `AGENTS.md`、[SDK 合同](references/sdk.md)、[测试说明](references/testing.md)、[检查范围](references/testing-scope.md) 与官网兼容声明，归档至 `docs/implemented/`。

## 6. 验收标准

| 维度 | 量化验收标准 |
| --- | --- |
| 执行完整性 | 缺失、多余、重复执行、错误归属、意外 skip 均为 `0`；报告器缺片/错片/错引擎/版本混用负控全部失败 |
| 来源可追溯 | 构建/生产任务校验 `plan.json` 并产出绑定其摘要的 `*-artifacts.json`；下游消费任务校验 `plan.json` 与所消费的 `*-artifacts.json`；`qualify-and-merge` 校验 `plan.json` 与全部 `*-artifacts.json` 并汇总不可变 `artifacts.json`（合并阶段零重算） |
| Layer 1 MoonBit | 公开 32 目录（黑盒 + 白盒 + 文档测试）与私有既有 2,170 项隔离运行；37 个未映射文件（36 个含 81 条测试声明 + 1 个辅助文件）全部显式归属、未归属阻断；经 `moon test --outline` 核对；`bun run check` 含 `check:scene-opcodes` |
| 真 Node 双版本 | 固定 `26.15.1`（`main`）与下限 `24.0.0`（`release`/Nightly 强制双版本）均执行真实 Node（记录版本号，禁用 Bun 替代），覆盖 tarball、P27/P28/P33/P42、P38 Node 模块、全部 7 个 `packages/collaboration*/tests/` 及 P52 服务端与子进程 |
| Layer 3 Parity | 25/25 操作码与枚举、非 `ODC2` 路径及保留场景增量序列三引擎通过；关键局部突变负控 100% 检出 |
| Layer 4 Web | Cr/Ff/macOS WebKit 共享套件零直接/间接 CDP 与零意外 skip；`chromium-only` 不重复；真 Safari 5–10 条独立通过（无则标未验收） |
| Layer 5 Native | 31 个声明语言×平台组合通过契约与清覆盖变量（含 `WASMOFFICE_NATIVE_SHA256`）仓外成品消费（含 Elixir 互斥与 Go `.pc`）；Linux 两架构容器实测与 macOS `otool` 静态目标校验；4 平台 CLI 全 6 子命令与退出码 `0, 2–7`；Linux `.deb`/`.rpm` 容器安装通过 |
| 发布与效能 | `release.yml` 仅接受全矩阵合格运行，先隔离暂存源验证全部候选并冻结同一批产物再发布，无 `|| moon check` 与不同摘要 `--clobber`，发布后清 `WASMOFFICE_NATIVE_URL` 冒烟；完成一次新旧完整对照与 2–3 次冷/热初始校准（持续遥测） |

## 7. 待实测风险项（R4.1 / R4.6 核销）

- **GitHub `macos-15` 的 `safaridriver` 稳定性**：权限启用、GUI 会话与弹窗阻塞；若不稳定须使用可控 macOS runner 并如实记录状态。
- **正式版浏览器最低版本**：需在真实 Chrome、Firefox、Safari 上核实 WasmGC `js-string` 最低支持版本。
- **Safari 剪贴板与下载交互**：手势上下文与系统确认气泡对自动化的影响。
- **Firefox / WebKit Worker `OffscreenCanvas` 回收**：连续渲染与释放后的位图/内存水位。
- **Elixir NIF 并发与 Windows DLL/CRT、macOS `@rpath`**：修复互斥后验证同 Session 并发安全，并在干净环境核验独立加载。
- **Linux `manylinux_2_28` 与 `.deb`/`.rpm` 最小容器依赖**：确认无开发工具链环境下动态库依赖完整且可干净卸载。
