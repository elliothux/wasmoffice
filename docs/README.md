# 文档索引

项目处于 WIP。npm 已发布 [17 包 `0.0.5`](p30-sdk-distribution.md#npm-005-发布记录)（上一基线：[16 包 `0.0.4`](p30-sdk-distribution.md#npm-004-发布记录)）。目标是复刻 GenOffice 的文档、表格、PPT、PDF 全功能 SDK。GenOffice 提供功能与 UI 参考；Office 实现、布局和算法仍优先参考 ONLYOFFICE，其次 LibreOffice。

阶段 P0–P52、P54 已完成各自声明范围（P30 npm 17 包与 P54 全平台 16 渠道已随 `0.0.5` 发布，Swift 已在 macOS arm64 验证，仅 P45 的 GPUI/Flutter 结论为 `defer`）；P53、P55 与 R4 处于 `planned`。四类格式共用 [R0](implemented/r0-renderer-foundation.md) 与 [R1](implemented/r1-domain-packages-shared-wasm.md)。C0 已完成首批登记范围。[R2](implemented/r2-architecture-and-performance.md)、[R3](implemented/r3-retained-scene-and-quality-gates.md) 与 [G4](implemented/g4-office-sdk-productization.md) 已完成。功能优先级 P0/P1/P2 与历史阶段编号分开。浏览器支持范围为 Chrome/Chromium。文档完整性、恢复、资源安全和无障碍随功能保留。按风险选择[最小检查](references/testing.md)。

| 内容 | 权威入口 |
| --- | --- |
| 当前目标、选型与核心/宿主合同 | [SDK 合同](references/sdk.md) |
| 当前字体、DOCX/XLSX/PPTX/PDF 支持面与预算 | [格式合同](references/formats.md) |
| 固定依赖、许可与本地缺口 | [依赖记录](references/dependencies.md) |
| 产品阶段与依赖关系 | [Roadmap](references/roadmap.md) |
| 无 UI SDK、组件集成与交互交付 | [G4 SDK 产品化](implemented/g4-office-sdk-productization.md) |
| 实际模块、工具链与开发命令 | [开发说明](references/development.md) |
| 文档组织、编号与维护资料 | [文档与参考规范](references/README.md) |
| 上游源码阅读入口 | [上游参考项目](references/upstream-projects.md) |
| 测试执行、反馈与证据规则 | [测试说明](references/testing.md) |
| 按功能选择足够检查 | [检查范围](references/testing-scope.md) |
| 四格式兼容证据、缺口与上游测试矩阵 | [文件兼容性矩阵](references/compatibility.md) |
| 数据集准备状态与来源管理 | [语料管理](references/corpus.md) |
| 已实现需求的结果 | [完成索引](implemented/README.md) |
| 外部条件阻塞的事项 | [阻塞索引](blocked/README.md) |
| P0–P3 审查与修复记录 | [历史审查](implemented/p0-p3-review.md) |
| 全平台发布外部账号、OIDC 与 Infisical 密钥 | [全平台发布外部账号、OIDC 与 Infisical 密钥配置清单](references/release-setup-checklist.md) |

## 已完成产品阶段

| 编号 | 文档 | 当前状态 |
| --- | --- | --- |
| P0 | [工程与 SDK 运行底座](implemented/p0-project-foundation.md) | `implemented`：工程、纯文本 WasmGC/Worker POC 与测试反馈，不是 Office 功能 |
| P1 | [字体、塑形与字形输出](implemented/p1-sdk-foundation.md) | `implemented`：独立参考、真实 Worker/Canvas 与 PDF 候选探针 |
| P2 | [文件与格式公共底座](implemented/p2-format-foundation.md) | `implemented`：有界 ZIP/XML/OPC、窄 DOCX 查询/替换/保真保存 |
| P3 | [DOCX 预览与 PDF 输出](implemented/p3-docx-preview.md) | `implemented`：有限段落/页面/表格/内联图片、只读 Canvas 与同布局 PDF |
| P4 | [DOCX 编辑与保真保存](implemented/p4-docx-editing.md) | `implemented`：普通正文与单个表格单元格内纯文本编辑、历史、剪贴板、保存重开及 PDF；仅 Chromium |
| P5 | [XLSX 网格、计算与编辑](implemented/p5-xlsx-editing.md) | `implemented`：稀疏网格、六个函数、编辑/历史、剪贴板、保存与基础打印 |
| P6 | [PPTX 预览、编辑与保真保存](implemented/p6-pptx-editing.md) | `implemented`：限定主题/版式、基础图文、单对象/文本框编辑、保存重开与静态 PDF |
| P7 | [PDF 输入、预览与文字查询](implemented/p7-pdf-input.md) | `implemented`：有界读取、限定图文预览、页内选择、提取与搜索 |
| P8 | [PDF 页面操作、批注与表单保存](implemented/p8-pdf-operations.md) | `implemented`：页面整理、便笺/高亮、文本字段/复选框与保留源对象的保存 |
| P9 | [Web SDK 与默认 UI](implemented/p9-web-sdk-ui.md) | `implemented`：四格式现有操作、稳定状态、保存回调、候选替换、Shadow DOM 与普通 JS 接入 |
| P10 | [DOCX 核心功能](implemented/p10-docx-core.md) | `implemented`：六批最低交付范围、原生编辑/历史及保存输出；复杂兼容按 P14 扩展 |
| P11 | [XLSX 核心功能](implemented/p11-xlsx-core.md) | `implemented`：五批最低交付范围、计算/数据/分析及交换输出；更广公式与复杂资源按 P14 扩展 |
| P12 | [PPTX 核心功能](implemented/p12-pptx-core.md) | `implemented`：五批最低交付范围、对象/母版/复合内容、放映媒体及输出；复杂效果按 P14 扩展 |
| P13 | [PDF 核心功能](implemented/p13-pdf-core.md) | `implemented`：六批最低范围、源对象编辑/页面关系、批注/表单、独立脱敏及原生 Office/结构化输出；复杂兼容按 P14 扩展 |
| P14 | [兼容与性能](implemented/p14-compatibility-performance.md) | `implemented`：七个兼容批次、真实文件编辑与输出，以及 DOCX 首次布局优化 |
| P15 | [单格式引擎、区间流式读写与崩溃重放](implemented/p15-streaming-runtime-and-recovery.md) | `implemented`。四格式本地及 HTTP 区间、恢复重放、首屏计量和首批 OOXML 容器验收 |
| P16 | [XLSX 公式、动态数组与数据兼容](implemented/p16-xlsx-calculation-and-data-parity.md) | `implemented`：公式、富文本、透视、拆分视图及 188 份完整通过的上游原件 |
| P17 | [DOCX 专业版式、CJK、表格绕排与内容控件](implemented/p17-docx-layout-cjk-and-controls.md) | `implemented`。147 份上游原件通过独立布局核对，138 份完成生命周期 |
| P18 | [PDF 字体色彩、原位编辑与转换](implemented/p18-pdf-rendering-editing-and-conversion.md) | `implemented`。154 份新上游 PDF 原件通过独立验证 |
| P19 | [PPTX 复合几何、SmartArt、特效与放映](implemented/p19-pptx-graphics-smartart-and-motion.md) | `implemented`。复合图表、放映、讲义和整稿输出。129 份上游 PPTX 通过完整验收 |
| P20 | [SDK 目录、包边界与公开接口](implemented/p20-sdk-package-boundaries.md) | `implemented`。MoonBit 8 模块与 npm 9 包边界重组、收紧导出并迁出 `packages/react` |
| P21 | [MoonBit 命令合同与类型生成](implemented/p21-typed-command-protocol.md) | `implemented`。418 条逻辑操作（355 条公开、63 条内部含 12 项恢复分发；按格式和 wire 去重为 415 个独立 wire：352 条公开、63 条内部）、`tools/gen-sdk` 分模块生成器与 `--check` 漂移检查 |
| P22 | [Node.js SDK](implemented/p22-node-sdk.md) | `implemented`。`@wasmoffice/node` Node >=24 ESM 线程池、18 个原子操作与本地 I/O 边界 |
| P23 | [Web 命令与 React SDK](implemented/p23-web-commands-and-react.md) | `implemented`。共享命令注册表、统一 `mountWebEditor`、React 19 `ref`/StrictMode 与保存确认屏障 |
| P24 | [Node.js 与 React SDK 本地交付](implemented/p24-sdk-local-delivery.md) | `implemented`。9 个同版 `0.0.1` 归档、隔离安装、`wasmoffice-assets` 校验与四格式跨端往返 |
| P25 | [XLSX 大表回访、局部编辑与流式保存](implemented/p25-xlsx-sparse-streaming.md) | `implemented`。压缩/存储远行恢复点、稀疏局部编辑与重算、256 KiB 分块流式写回及 HTTP/崩溃恢复 |
| P26 | [统一文档 API 与格式识别](implemented/p26-unified-document-api.md) | `implemented`。`inspect.wasm`、`inspect`/`openDocument`、统一 `OfficeEditor`/`OfficeViewer`（已随 `0.0.2` 发布） |
| P27 | [无 DOM 绘制与缩略图](implemented/p27-headless-rendering.md) | `implemented`。纯 CPU `render`、`renderThumbnail` 与 `renderPages`（已随 `0.0.2` 发布） |
| P28 | [结构化提取、遍历、搜索与定位](implemented/p28-structured-extraction.md) | `implemented`。流式 `blocks`/`rows`/`searchText` 与四格式 `reveal()`（已随 `0.0.2` 发布） |
| P29 | [运行时兼容与第三方嵌入](implemented/p29-runtime-embedding.md) | `implemented`：`probeRuntime`、`staticAssets`/`cdnAssets`、`host-bridge` 与 `contentVersion`（WebView2/Safari/WKWebView 未测） |
| P31 | [分页复用、视口资源与交互](implemented/p31-viewport-interaction.md) | `implemented`：500 页局部收敛、PPTX/PDF 视口预算固定与四格式 `PageGeometryIndex`（已随 `0.0.3` 发布） |
| P32 | [Markdown 与 HTML 文件导入](implemented/p32-markup-import.md) | `implemented`：UTF-8 `.md`/`.html`/`.htm` 安全导入、诊断定位与另存 DOCX（已随 `0.0.3` 发布） |
| P33 | [跨格式模板与批量生成](implemented/p33-template-automation.md) | `implemented`：四格式编译模板、共享 `notesSlide` 保留与 Node 有界并发批量生成（已随 `0.0.3` 发布） |
| P34 | [原子批量编辑与宿主插件](implemented/p34-atomic-batches-and-plugins.md) | `implemented`：四格式原子批次/崩溃重放与三层插件体系（已随 `0.0.3` 发布） |
| P35 | [文档比较与差异定位](implemented/p35-document-diff.md) | `implemented`：DOCX 只读差异导航、XLSX 同值公式与 PPTX 移动配对（已随 `0.0.3` 发布） |
| P36 | [本地审计与 AI 修改审阅](implemented/p36-reviewable-ai-edits.md) | `implemented`：四格式只读审计、P34 公开插件能力增强与解耦 `@wasmoffice/ai-review` 插件包（已随 `0.0.3` 发布） |
| P37 | [原生字节接口与 CLI](implemented/p37-native-cli.md) | `implemented`：C ABI 静态库、12 函数头文件与六子命令 CLI（4 平台二进制与包管理器已随 `0.0.5` 经 [P54](implemented/p54-full-platform-distribution.md) 发布） |
| P38 | [Rust 宿主与原生绘制](implemented/p38-native-raster.md) | `implemented`：`wasmoffice-host`、`tiny-skia` 25/25 操作码栅格器与三方像素对比（已随 `0.0.5` 经 [P54](implemented/p54-full-platform-distribution.md) 发布至 `crates.io`） |
| P39 | [Agent 工具、MCP 与 Copilot](implemented/p39-agent-tools.md) | `implemented`：四生态包、5 份技能、Worker `/mcp` 与演示稿出图审计（已随 `0.0.3` 发布并部署 Cloudflare；P43 已接入自定义函数） |
| P40 | [OCR、校对与引文服务](implemented/p40-host-providers.md) | `implemented`：扫描 PDF OCR 图层、DOCX 校对与引文（随 `0.0.4` 发布；本地模拟宿主） |
| P41 | [PDF 验签与增量签署](implemented/p41-pdf-signatures.md) | `implemented`：签名覆盖检查与字节前缀一致增量签署（随 `0.0.4` 发布；本地 OpenSSL 签名器） |
| P42 | [按需导入器与外部格式](implemented/p42-external-importers.md) | `implemented`：23 种外部格式与 5 个独立按需导入器 Wasm（随 `0.0.4` 发布） |
| P43 | [自定义函数与嵌入对象](implemented/p43-functions-and-objects.md) | `implemented`：XLSX 批量 UDF 暂停恢复与四格式自定义对象（随 `0.0.4` 发布） |
| P44 | [多语言 SDK 绑定](implemented/p44-language-bindings.md) | `implemented`：9 种非 JS 语言绑定（含 `macos-15` Swift、Ruby、Elixir）通过 4 平台 CI 并随 `0.0.5` 经 [P54](implemented/p54-full-platform-distribution.md) 发布 |
| P45 | [多框架与原生客户端适配](implemented/p45-client-adapters.md) | `completed`：研究完成（`<wasmoffice-editor>` Chromium 8/8 通过；GPUI/Flutter 结论 `defer`） |
| P46 | [CRDT 核心、事务与同步协议](implemented/p46-transaction-sync.md) | `implemented`：`bobzhang/yrs@0.1.7`、WOCB v1 与独立 `collaboration.wasm`（随 `0.0.4` 发布） |
| P47 | [协作客户端与服务端 SDK](implemented/p47-collaboration-sdk.md) | `implemented`：`@wasmoffice/collaboration` 与 `@wasmoffice/collaboration-server` 零第三方运行时依赖（随 `0.0.4` 发布） |
| P48 | [XLSX 行列身份、公式与个人撤销](implemented/p48-xlsx-collaboration.md) | `implemented`：稳定轴身份、范围公式重映射、MV-Register 与个人撤销（随 `0.0.4` 发布） |
| P49 | [DOCX 富文本、修订与批注协作](implemented/p49-docx-collaboration.md) | `implemented`：Story 序列、锚定批注、修订审阅与 IME 撤权保护（随 `0.0.4` 发布） |
| P50 | [PPTX 对象与 PDF 批注协作](implemented/p50-pptx-pdf-collaboration.md) | `implemented`：可移动树环路预防与 PDF 受限批注/表单协作（随 `0.0.4` 发布） |
| P51 | [多人光标、选区与冲突处理](implemented/p51-collaboration-ui.md) | `implemented`：在线选区节流、Agent 标识、跟随与键盘冲突审阅（随 `0.0.4` 发布） |
| P52 | [协作服务部署、快照与版本恢复](implemented/p52-collaboration-service.md) | `implemented`：SQLite WAL/CLI/PG+S3+Redis 适配与真实容器 CI 验证（随 `0.0.4` 发布） |
| P54 | [全平台、全语言发布矩阵与命名统一](implemented/p54-full-platform-distribution.md) | `implemented`：Day-1 `WasmOffice` 命名、`@wasmoffice/web-element`、mooncakes 8 模块、4 平台原生/CLI、9 非 JS 绑定与 Infisical OIDC（随 `0.0.5` 发布） |

阶段顺序和依赖见[路线图](references/roadmap.md#后续阶段与顺序)。当前文件覆盖范围见[兼容性矩阵](references/compatibility.md)。

## 待实现方案

| 编号 | 文档 | 当前状态 |
| --- | --- | --- |
| P53 | [公开 DevTools 与开发期深度诊断 SDK](p53-devtools-sdk.md) | `planned`：公开可选 `@wasmoffice/devtools` 三入口、`development` 条件导出私有探针与本地调试面板 |
| P55 | [字体发现、加载、排版与渲染系统重构](p55-font-system.md) | `planned`：Day-1 统一 `assets.manifest.json` + `fonts.manifest.json`、系统/官方/第三方字体发现与按需加载、TTC/OTF/Emoji/变体字体下层 MoonBit 支持 |

## 持续分发与延后渠道

[P30](p30-sdk-distribution.md) 的 npm 17 包 `0.0.5` 与 Cloudflare 自动部署及 [P54](implemented/p54-full-platform-distribution.md) 的全平台多语言渠道已上线。顺序与依赖见[路线图](references/roadmap.md#分步推进顺序)。

| 编号 | 文档 | 当前状态 |
| --- | --- | --- |
| P30 | [npm 分发、快速开始与外部工程验收](p30-sdk-distribution.md) | `implemented`（npm 17 包 `0.0.5` 与 Cloudflare `wasmoffice.dev` 已上线；全平台多语言渠道见 [P54](implemented/p54-full-platform-distribution.md)） |

## 兼容性专项

| 编号 | 文档 | 当前状态 |
| --- | --- | --- |
| C0 | [真实文件可用性与兼容补齐](implemented/c0-real-file-compatibility.md) | `implemented`：51 份候选的登记范围完成，128 条浏览器流程通过 |

原 C1 的历史账本归并与分级降级基线已随 [R3](implemented/r3-retained-scene-and-quality-gates.md) 和[兼容性矩阵](references/compatibility.md)交付。开源黄金集及多生产工具验收并入 [P15–P19](references/roadmap.md#后续阶段与顺序)。

## 通用架构

| 编号 | 文档 | 当前状态 |
| --- | --- | --- |
| R0 | [通用渲染架构与薄 Renderer](implemented/r0-renderer-foundation.md) | `implemented`：DOCX/XLSX/PPTX/PDF Web 接入；有序图元、路径/矩阵/样式、共用 Canvas 表面与独立覆盖层 |
| R1 | [领域拆包与共享 Wasm 加载](implemented/r1-domain-packages-shared-wasm.md) | `implemented`：四格式独立入口、领域 Bridge、共享加载与编译与独立文档会话 |
| R2 | [架构精简、核心下沉与性能重构](implemented/r2-architecture-and-performance.md) | `implemented`：核心缓存、命令协议、绘制与图像处理、响应传输、单格式 Wasm 和证据索引 |
| R3 | [保留场景渲染、按需媒体恢复与差分质量门禁](implemented/r3-retained-scene-and-quality-gates.md) | `implemented`：保留场景与局部编辑、目标尺寸采样、大型 PPTX 区间替图、故障恢复与同字体差分门禁 |
| R4 | [跨浏览器支持、ODC2 渲染等价契约与分层测试架构重构](r4-cross-browser-and-tiered-testing.md) | `planned`：五层全栈测试架构（无头 Layer 1/2、25/25 `ODC2` 三引擎 Parity、Cr/Ff/macOS WebKit 与真 Safari 冒烟、4 平台 CLI 与 9 语言 FFI 契约） |

## 测试基础设施

| 编号 | 文档 | 当前状态 |
| --- | --- | --- |
| G2 | [测试流水线与 Agent 改进闭环](implemented/g2-test-pipeline.md) | `implemented`：授权的本地 A–F、双路径报告、受控恢复、性能及 Docker 验收；不包含远端启用或盲测 |

[P7](implemented/p7-pdf-input.md) 与 [P8](implemented/p8-pdf-operations.md) 已完成限定 PDF 输入和操作。Node 无 DOM 绘制见 [P27](implemented/p27-headless-rendering.md)。CLI 与 Rust 原生绘制分别见 [P37](implemented/p37-native-cli.md) 和 [P38](implemented/p38-native-raster.md)。测试实现、数据与详细证据在私有 `test-lab/`。

索引只维护入口与状态；产品合同归所属方案，文档规则归维护规范。历史测试结果不代表当前工作树已经验收。

返回[项目介绍](../README.md)。
