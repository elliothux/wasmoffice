# 产品路线图

**当前目标：复刻 GenOffice 的文档、表格、PPT、PDF 全功能 SDK。** 本地 `references/genoffice` 是功能与 UI 交互参考，App 仅用于视觉对比验收和交互参考。Office 能力、布局、算法与兼容行为仍优先参考 ONLYOFFICE，其次 LibreOffice。完整目标与职责归 [SDK 合同](sdk.md)，当前文件覆盖与缺口见[文件兼容性矩阵](compatibility.md)。

项目处于 WIP，npm 已发布 [17 包 `0.0.5`](../p30-sdk-distribution.md#npm-005-发布记录)（上一基线：[16 包 `0.0.4`](../p30-sdk-distribution.md#npm-004-发布记录)）。按当前需求从 Day One 设计，可以直接修改最底层架构，只保留一条实现路径。兼容代码仅限文档格式。当前浏览器验收只覆盖 Chrome/Chromium。其他运行时的计划和证据分开登记。

阶段 P0–P52、P54 已完成各自声明范围（P30 npm 17 包与 P54 全平台 16 渠道已随 `0.0.5` 发布，Swift 已在 macOS arm64 验证，仅 P45 的 GPUI 与 Flutter 结论为 `defer`）；P53、P55 与 R4 处于 `planned`。[C0](../implemented/c0-real-file-compatibility.md) 解决首批真实文件可用性问题。后续实施顺序见 [P26–P52](#分步推进顺序)。功能优先级 P0/P1/P2 与阶段编号分开。

2026-11-11，[G4](../implemented/g4-office-sdk-productization.md) 已交付四格式无 UI 入口、资源配置、可组合编辑器和主要交互。G4 核对并接通已支持能力的开发者入口与默认界面，不扩大 C0 文件资格。阻塞编辑与保存的输入按所属格式阶段处理。

| 功能优先级 | 范围 | 对应阶段 |
| --- | --- | --- |
| P0 核心功能 | 可嵌入 SDK、默认 UI、文档操作、必要布局/计算、保存及常用转换；普通文件打开/显示/保存的阻塞修复与分级降级 | P9–P13、P15–P19、P20–P24、P26–P28、P30、C0 和 R2/R3 可用性基线 |
| P1 兼容与性能 | 复杂文件/格式变体、多生产工具与开源测试集覆盖、核心下沉与 ABI/算法性能优化 | P14、P15–P19、P25、P29、P31、C0 和 R2/R3 架构与性能 |
| P2 次要与外围能力 | AI、协作、Diff、OCR、校对、证书等接入，以及外部格式与次要宿主 | P32–P52 |

安全、保真、恢复、资源上限和无障碍随每个功能完成。使核心操作可用的布局、计算和格式支持属于 P0；不能以“兼容放 P1”为由留下不能保存的功能。卡死或无法交互的问题在阻塞的阶段处理。

## 已完成基础阶段

| 阶段 | 用户结果 | 状态 |
| --- | --- | --- |
| [P0 工程与运行底座](../implemented/p0-project-foundation.md) | 构建 SDK、文本会话与 Worker POC | implemented；不是 Office 功能 |
| [P1 字体与字形输出](../implemented/p1-sdk-foundation.md) | 塑形、BiDi、轮廓绘制和 PDF 路径验证 | implemented |
| [P2 文件与格式底座](../implemented/p2-format-foundation.md) | 有界 ZIP/XML/OPC、窄 DOCX 读写与保真保存 | implemented |
| [P3 DOCX 预览与 PDF](../implemented/p3-docx-preview.md) | 嵌入有限分页预览与同布局 PDF | implemented；非完整 Word 排版 |
| [P4 DOCX 编辑](../implemented/p4-docx-editing.md) | 限定正文/单个表格单元格编辑、撤销、剪贴板、保存重开 | implemented；非完整 Word 编辑器 |
| [P5 XLSX](../implemented/p5-xlsx-editing.md) | 网格、值、首批公式依赖、编辑、保存、基础打印 | implemented；限定公式与基础打印，非完整 Excel 兼容 |
| [P6 PPTX](../implemented/p6-pptx-editing.md) | 主题/版式、基础形状/文字/图片、编辑、保存/PDF | implemented；限定图文与静态 PDF，非完整 PowerPoint 兼容 |
| [P7 PDF 输入](../implemented/p7-pdf-input.md) | 有界解析、限定图文预览、页内选择、提取与搜索 | implemented；源坐标与独立文字映射，复用 R0 和固定 pdflite |
| [P8 PDF 文档操作](../implemented/p8-pdf-operations.md) | 页面重排/旋转/删除、便笺/高亮、文本字段/复选框、保存重开 | implemented；源对象图局部事务、保护规则与有界历史 |
| [P9 Web SDK 与默认 UI](../implemented/p9-web-sdk-ui.md) | 四格式现有操作的默认 UI、状态、保存/关闭与普通 JS 接入 | implemented；现有能力接入，不授予完整 GenOffice 功能 |

阶段 P0–P14 完成的是声明范围，不代表 GenOffice 功能已经齐全。PDF 正文编辑已在 P13 的明确范围交付；更广公式、效果与文件变体归 P14，OCR、数字签名等归外围阶段。完整 Microsoft Office/PDF 标准兼容、任意格式互转、宏执行和全语言绑定不由此自动成为承诺。

已有 Office → PDF writer 不依赖 P7 reader。P7 复用通用绘制，按 PDF 原坐标显示；P8 在原对象图上修改和保存，不通过页面重绘替代文档写回。共用同一核心/宿主合同，不按格式新建 Renderer。

## 后续阶段与顺序

| 阶段 | 用户结果 | 功能优先级 | 状态与依赖 |
| --- | --- | --- | --- |
| [P10 DOCX 核心功能](../implemented/p10-docx-core.md) | 创建、格式、页面/表格、图文、引用/审阅、图表/数学及保存输出 | P0 | `implemented`；六批最低范围已交付，复杂兼容归 P14 |
| [P11 XLSX 核心功能](../implemented/p11-xlsx-core.md) | 结构/格式、常用计算、数据规则、透视/绘图、交换与打印 | P0 | `implemented`；五批最低范围已交付，更广公式和复杂资源归 P14 |
| [P12 PPTX 核心功能](../implemented/p12-pptx-core.md) | 页面/对象、母版/文本、复合内容、放映媒体与输出 | P0 | `implemented`；五批最低范围已交付，复杂效果和导入变体归 P14 |
| [P13 PDF 核心功能](../implemented/p13-pdf-core.md) | 创建/阅读、页面/内容、批注/表单、脱敏与转换 | P0 | `implemented`；六批最低范围已交付，复杂 PDF 兼容归 P14 |
| [P14 兼容与性能](../implemented/p14-compatibility-performance.md) | 扩大真实文件覆盖，使复杂/大文件操作可用 | P1 | `implemented`；七个兼容批次、真实文件编辑与输出，以及 DOCX 首次布局优化 |
| [R2 架构精简、核心下沉与性能重构](../implemented/r2-architecture-and-performance.md) | 消除核心重算并缓存解析结果，统一命令协议与校验瘦身，渲染与图像逻辑下沉 MoonBit，响应合并与增量传输，排版/计算热点，单格式 Wasm 拆分与文档瘦身 | P0 / P1 | `implemented`。七个批次及登记兼容性复核已完成 |
| [C0 真实文件可用性与兼容补齐](../implemented/c0-real-file-compatibility.md) | 首批 51 份候选文件能打开、主要内容可见，已支持操作可安全保存 | P0 / P1 | `implemented`；48 份正向与 3 份控制符合预期，128 条登记浏览器流程通过 |
| [R3 保留场景渲染、按需媒体恢复与差分质量门禁](../implemented/r3-retained-scene-and-quality-gates.md) | 四格式增量编辑与保留场景、媒体按需采样与恢复、大型 PPTX 区间替图、同字体对照与独立质量门禁 | P0 / P1 | `implemented` |
| [P15 单格式引擎、区间流式读写与崩溃重放](../implemented/p15-streaming-runtime-and-recovery.md) | 按格式加载，大文件可按需读写，Worker 丢失后恢复编辑 | P0 / P1 | `implemented`。四格式本地及 HTTP 区间、首屏计量、恢复重放和首批容器验收 |
| [P16 XLSX 公式、动态数组与数据兼容](../implemented/p16-xlsx-calculation-and-data-parity.md) | 复杂公式、数组溢出、数据分析、区域显示可靠重算并保存 | P0 / P1 | `implemented`。814 份原件中 188 份通过完整流程，保留四项原探针的兼容差异 |
| [P17 DOCX 专业版式、CJK、表格绕排与内容控件](../implemented/p17-docx-layout-cjk-and-controls.md) | 编辑专业版式与模板，跨页保留布局和源结构 | P0 / P1 | `implemented`。147 份 DOCX 通过独立布局核对，138 份完成生命周期 |
| [P18 PDF 字体色彩、原位编辑与转换](../implemented/p18-pdf-rendering-editing-and-conversion.md) | 阅读、编辑和转换专业 PDF，安全处理受保护结构 | P0 / P1 | `implemented`。154 份新上游原件通过独立验证 |
| [P19 PPTX 复合几何、SmartArt、特效与放映](../implemented/p19-pptx-graphics-smartart-and-motion.md) | 编辑复合图稿、播放动画、输出整稿和讲义 | P0 / P1 | `implemented`。129 份上游 PPTX 通过视觉和完整编辑链 |
| [P20 SDK 目录、包边界与公开接口](../implemented/p20-sdk-package-boundaries.md) | 完成 MoonBit 与 npm 包重组，确定业务项目使用的调用方式 | P0 | `implemented`。R2、G4、P15 |
| [P21 MoonBit 命令合同与类型生成](../implemented/p21-typed-command-protocol.md) | 从同一份协议生成四格式公开命令、结果与类型检查 | P0 | `implemented`。P20 |
| [P22 Node.js SDK](../implemented/p22-node-sdk.md) | 从 Node.js 打开、编辑、保存与转换四格式文件 | P0 | `implemented`。P21 |
| [P23 Web 命令与 React SDK](../implemented/p23-web-commands-and-react.md) | 通过稳定的组件、实例和命令接口嵌入编辑器 | P0 | `implemented`。P21 |
| [P24 Node.js 与 React SDK 本地交付](../implemented/p24-sdk-local-delivery.md) | 在两个独立工程安装归档，用同一份文件跨端往返 | P0 | `implemented`。P22、P23 |
| [P25 XLSX 大表回访、局部编辑与流式保存](../implemented/p25-xlsx-sparse-streaming.md) | 编辑首屏单元格，回访远行，安全保存并恢复 | P1 | `implemented`（随 `0.0.2` 发布）。P15、P16 |
| [P26 统一文档 API 与格式识别](../implemented/p26-unified-document-api.md) | 网盘和文档管理系统用同一入口检查文件，按格式进入预览或编辑 | P0 | `implemented`（随 `0.0.2` 发布）。P21、P22、P23、P24 |
| [P27 无 DOM 绘制与缩略图](../implemented/p27-headless-rendering.md) | 服务端直接从原文件生成缩略图、指定区域和多页图像 | P0 | `implemented`（随 `0.0.2` 发布）。P22、P26 |
| [P28 结构化提取、遍历、搜索与定位](../implemented/p28-structured-extraction.md) | 企业搜索和 AI 在服务端提取可引用内容，用户在浏览器跳到原文并高亮 | P0 | `implemented`（随 `0.0.2` 发布）。P25、P26 |
| [P29 运行时兼容与第三方嵌入](../implemented/p29-runtime-embedding.md) | 宿主在加载前探测能力，离线嵌入编辑器并在保存失败后恢复 | P1 | `implemented`（随 `0.0.2` 发布；WebView2/Safari/WKWebView 未测）。P24、P26、P27、P28 |
| [P30 npm 分发、快速开始与外部工程验收](../p30-sdk-distribution.md) | 开发者从 npm 安装同版 SDK，在独立工程打开、修改和保存文件 | P0 | `implemented`（npm `0.0.5` 17 包与 Cloudflare 自动部署已上线；全平台多语言渠道已归 [P54](../implemented/p54-full-platform-distribution.md) 交付）。P24、P29 |
| [P31 分页复用、视口资源与交互](../implemented/p31-viewport-interaction.md) | 长文档连续编辑、跨页回访和命中保持一致 | P1 | `implemented`（随 `0.0.3` 发布）。R3、P15、P23 |
| [P32 Markdown 与 HTML 文件导入](../implemented/p32-markup-import.md) | 打开标记文件，编辑并另存为 DOCX | P2 | `implemented`（随 `0.0.3` 发布）。P10、P15、P26 |
| [P33 跨格式模板与批量生成](../implemented/p33-template-automation.md) | ERP 和自动化任务从一份模板批量生成合同、报表、演示稿与表单副本 | P2 | `implemented`（随 `0.0.3` 发布）。P22、P26、P28 |
| [P34 原子批量编辑与宿主插件](../implemented/p34-atomic-batches-and-plugins.md) | 组合编辑一次提交、撤销和恢复，接入受信任插件 | P2 | `implemented`（随 `0.0.3` 发布）。P23、P21 |
| [P35 文档比较与差异定位](../implemented/p35-document-diff.md) | 对照两份 DOCX 并跳转到具体差异 | P2 | `implemented`（随 `0.0.3` 发布）。P17、P21、P28、P34 |
| [P36 本地审计与 AI 修改审阅](../implemented/p36-reviewable-ai-edits.md) | 定位问题、预览改动，确认后一次写入 | P2 | `implemented`（随 `0.0.3` 发布）。P35、P34 |
| [P37 原生字节接口与 CLI](../implemented/p37-native-cli.md) | 无浏览器批量检查、提取、编辑和转换 | P2 | `implemented`（4 平台二进制与包管理器已随 `0.0.5` 经 [P54](../implemented/p54-full-platform-distribution.md) 发布）。R2、P21、P34、P26、P28 |
| [P38 Rust 宿主与原生绘制](../implemented/p38-native-raster.md) | 同一场景在首个原生宿主中输出图像 | P2 | `implemented`（已随 `0.0.5` 经 [P54](../implemented/p54-full-platform-distribution.md) 发布至 `crates.io`）。P27、P37 |
| [P39 Agent 工具、MCP 与 Copilot](../implemented/p39-agent-tools.md) | 跨入口使用同一套授权工具，按步骤生成与复核 | P2 | `implemented`（随 `0.0.3` 发布并部署 Cloudflare；P43 已接入自定义函数）。P36、P37 |
| [P40 OCR、校对与引文服务](../implemented/p40-host-providers.md) | 让扫描页可搜索，按建议修订正文和插入引文 | P2 | `implemented`（随 `0.0.4` 发布；本地模拟宿主）。P18、P34、P28 |
| [P41 PDF 验签与增量签署](../implemented/p41-pdf-signatures.md) | 查看签名覆盖范围，通过宿主签名器另存签署副本 | P2 | `implemented`（随 `0.0.4` 发布；本地 OpenSSL 签名器）。P18、P21 |
| [P42 按需导入器与外部格式](../implemented/p42-external-importers.md) | 按格式加载导入器，区分预览、可编辑内容与损失 | P2 | `implemented`（随 `0.0.4` 发布；23 种格式 / 5 个独立导入器 Wasm）。P24、P32 |
| [P43 自定义函数与嵌入对象](../implemented/p43-functions-and-objects.md) | 批量求值，缺少插件时仍能阅读并保存 | P2 | `implemented`（随 `0.0.4` 发布）。P34 |
| [P44 多语言 SDK 绑定](../implemented/p44-language-bindings.md) | 从 Python 复用核心与二进制附件，按宿主扩展 | P2 | `implemented`（9 种非 JS 语言绑定含 `macos-15` Swift、Ruby、Elixir 已通过 4 平台 CI 并随 `0.0.5` 经 [P54](../implemented/p54-full-platform-distribution.md) 发布）。P37、P38、P30 |
| [P45 多框架与原生客户端适配](../implemented/p45-client-adapters.md) | 验证自定义元素及候选桌面和移动宿主 | P2 | `completed`（研究完成：`web-element` 8/8 通过；GPUI/Flutter 结论 `defer`，仅无头 Linux 验证）。P23、P29、P31，原生另需 P38 |
| [P46 CRDT 核心、事务与同步协议](../implemented/p46-transaction-sync.md) | 同一文档的多个副本可离线编辑、交换增量，保留可恢复的冲突分支 | P2 | `implemented`（随 `0.0.4` 发布；`bobzhang/yrs@0.1.7`，独立 `collaboration.wasm`）。P21、P25、P34 |
| [P47 协作客户端与服务端 SDK](../implemented/p47-collaboration-sdk.md) | 两个用户从浏览器进入同一工作簿，断线重连后能从服务端保存并重开 | P2 | `implemented`（随 `0.0.4` 发布；零第三方运行时依赖，Chromium 3/3 + 回归通过）。P23、P26、P29、P46 |
| [P48 XLSX 行列身份、公式与个人撤销](../implemented/p48-xlsx-collaboration.md) | 多人同时插行、填值和输入公式，修改仍指向原来的数据 | P2 | `implemented`（随 `0.0.4` 发布；Chromium 3/3 + 回归通过）。P16、P25、P47 |
| [P49 DOCX 富文本、修订与批注协作](../implemented/p49-docx-collaboration.md) | 多人同时编辑正文和表格，批注、修订及格式跟随原文 | P2 | `implemented`（随 `0.0.4` 发布；Chromium 3/3 + 回归通过，含 IME 撤权无泄漏）。P17、P47 |
| [P50 PPTX 对象与 PDF 批注协作](../implemented/p50-pptx-pdf-collaboration.md) | 多人编排幻灯片、编辑对象，协作批注 PDF 和填写表单 | P2 | `implemented`（随 `0.0.4` 发布；Chromium 2/2 + 回归通过）。P18、P19、P47、P49 |
| [P51 多人光标、选区与冲突处理](../implemented/p51-collaboration-ui.md) | 用户能识别同伴位置、跟随编辑并安全处理分叉 | P2 | `implemented`（随 `0.0.4` 发布；Chromium 3/3 + 回归通过，100 参与者节流与纯键盘流）。P28、P31、P48、P49、P50 |
| [P52 协作服务部署、快照与版本恢复](../implemented/p52-collaboration-service.md) | 宿主可独立部署服务，在故障、扩容和历史恢复后找回已确认修改 | P2 | `implemented`（随 `0.0.4` 发布；SQLite WAL/CLI/规模 10k TX，真实 PostgreSQL 17 + RustFS S3 + Redis 7 Docker 与 CI 联调通过）。P47、P48、P49、P50、P51 |
| [P53 公开 DevTools 与开发期深度诊断 SDK](../p53-devtools-sdk.md) | 开发者在本地开发与诊断场景按需接入公开 DevTools，观察状态、命令、脏区、插件与协作并演练恢复 | P2 | `planned`。P23、P29、P30、P34、R3 |
| [P54 全平台、全语言发布矩阵与命名统一](../implemented/p54-full-platform-distribution.md) | 开发者可在全主流语言注册表与桌面/服务端包管理器一次性安装命名统一的同版 SDK 与 CLI | P2 | `implemented`（随 `0.0.5` 发布；16 渠道已上线/推送，Winget PR `#518515`）。P30、P37、P38、P44、P45 |
| [P55 字体发现、加载、排版与渲染系统重构](../p55-font-system.md) | 宿主与引擎按统一 manifest 发现并按需加载系统、官方与第三方字体，覆盖 TTC、OTF、Emoji 与变体字体 | P1 | `planned`。P14、R2、R3 |
| [R4 跨浏览器支持、ODC2 渲染等价契约与分层测试架构重构](../r4-cross-browser-and-tiered-testing.md) | 统一五层全栈测试架构，扩展至桌面端 Chrome/Firefox/Safari 并纳入 4 平台 CLI 与 9 语言 FFI 契约 | P1 | `planned`。P27、P29、P37、P38、P44、P54、R2、R3 |

### 分步推进顺序

P20–P21 已先调整目录、包边界和类型生成。P22–P24 随后交付 Node.js 和 React SDK 与本地归档。原有无浏览器核心证据见 [R2.3](../implemented/r2-architecture-and-performance.md#无浏览器核心验证)。[P25](../implemented/p25-xlsx-sparse-streaming.md) 已交付 XLSX 大表稀疏回访、局部编辑与流式保存。自 P26 起沿用同一组格式入口和 P24 外部工程。表中依赖列表示技术前置，以下顺序用于分阶段实施。

1. **P26–P30 交付通用 SDK 工作流**。统一识别、检查、会话和按需 UI。接入无 DOM 缩略图和多页绘制，再让服务端提取结果能在浏览器定位。按运行时验证嵌入、离线与保存恢复。用 npm 安装和独立样例验证分发。CDN、mooncakes、CLI 和新的正式发布均不阻塞这一步。
2. **P31–P33 改善交互与生成**。先按实测优化视口、分页和资源，再支持 Markdown/HTML 文件导入，最后在隔离副本中执行跨格式模板和批量生成。
3. **P34–P36 实现可审阅的修改**。先做原子提交、预演、撤销与崩溃恢复，再接宿主插件。比较器复用版本化位置和事务候选。AI 修改须经用户确认。
4. **P37–P39 扩展原生与工具入口**。先验证 C 字节接口和 CLI，再由 Rust 消费 P27 共用的场景协议。Agent 工具、MCP 和面板沿用同一授权与审阅流程。AI 自定义函数留到 P43 后接入。
5. **P40–P45 扩展生态**。按序推进 OCR、校对与引文，PDF 签名，外部格式，自定义函数与对象，多语言绑定。P45 只研究客户端适配。
6. **P46–P47 打通协作**。先验证 CRDT 增量、并发、拒绝恢复和个人撤销，再交付可嵌入的客户端与服务端 SDK。首个验收为两个浏览器编辑同一 XLSX，离线重连后由 Node 保存并重开。P45 的研究不阻塞 P46。
7. **P48–P50 逐格式开放并发编辑**。先验证 XLSX 行列身份与公式，再处理 DOCX 文字、修订与批注。随后实现 PPTX 对象树与 PDF 批注和表单。各格式根据验收结果单独启用能力。
8. **P51–P52 完成协作界面与独立部署**。扩展多人选区、跟随和冲突审阅，最后用同一 Server SDK 验证多进程接管、持久化与版本恢复。

### GitHub 议题归属

按议题编号列出首次交付和后续工作。阶段表维护实施状态，议题标题中的历史编号不作为新的路线。

| 议题 | 起点 | 后续范围 |
| --- | --- | --- |
| [#1 SDK](https://github.com/elliothux/wasmoffice/issues/1) | P20–P21 结构和类型，P22–P24 Node 与 React | P26–P30 通用 API、绘制、提取、嵌入和 npm，P33 生成，P37–P38 原生，P44 绑定 |
| [#2 插件](https://github.com/elliothux/wasmoffice/issues/2) | P20–P21 接口、P23 命令注册 | P34.1 原子事务，P34.2 三层插件，P43 自定义函数和对象 |
| [#3 多端](https://github.com/elliothux/wasmoffice/issues/3) | P20、P23 共用命令 | P26–P27 按需 UI 和绘制，P29 嵌入，P31 视口，P38 Rust 绘制，P45 客户端研究 |
| [#4 AI](https://github.com/elliothux/wasmoffice/issues/4) | P28 引用定位，P33 生成，P34–P36 事务、差异与审阅 | P37 CLI，P39 工具与面板，P43 后选配公式 |
| [#5 数据结构](https://github.com/elliothux/wasmoffice/issues/5) | P15 读取和恢复，P25 稀疏表 | P28 批量遍历，P31 分页与媒体，P34 扩展确认日志 |
| [#6 协作](https://github.com/elliothux/wasmoffice/issues/6) | P46 CRDT 内核与协议，P47 客户端和服务端 SDK | P48–P50 格式合并，P51 多人界面，P52 独立部署与恢复 |
| [#7 导入](https://github.com/elliothux/wasmoffice/issues/7) | P32 Markdown 与 HTML | P42 外部格式与按需模块 |

### P9 Web SDK 与默认 UI（已完成）

用户结果：宿主加载公开构建产物，用普通 JS 挂载和释放编辑器。用户能通过默认 UI 完成当前已有的打开、编辑、撤销、缩放、保存和输出，明确看到不支持或只读的原因。

交付与足够检查归 [P9](../implemented/p9-web-sdk-ui.md)。UI 使用 React + open Shadow DOM + Tailwind CSS + Base UI（`@base-ui/react`）。R1 后，领域 React 面板与编辑宿主归各格式包，共用外壳归 `packages/ui`，输入和薄 Renderer 归 `packages/web-core`。当前 UI 接通四格式已有能力。Office 新建与核心创作由 P10–P12 交付，PDF 核心扩展由 P13 交付。

### P10–P12 Office 核心功能（已完成）

[P10](../implemented/p10-docx-core.md)、[P11](../implemented/p11-xlsx-core.md)及 [P12](../implemented/p12-pptx-core.md) 已完成各自操作表的最低交付范围。核心、同步/Worker SDK、默认 UI、历史、保存重开及对应输出已接通。最近补齐脚注逐页编号、尾注位置、共享堆积折线图、合并计算和分类汇总，并通过所改流程的定向检查。

完成范围以三份结果和[格式合同](formats.md)为准。P14 已扩展选定的复杂排版、公式、效果及媒体能力，更广真实文件变体归 P15–P19。文档比较、AI 和校对见 P35、P36、P40，协作见 P46–P52。阶段完成不表示完整 Office 兼容，也不表示执行过当前工作树的全量测试。

### P13 PDF 核心功能（已完成）

用户结果：能够新建/整理 PDF，编辑受支持的文字和图片，完成批注、表单与真实脱敏，并进行常用输出和文本型 PDF 转 Office。

交付结果归 [P13](../implemented/p13-pdf-core.md)。创建/阅读、页面整理、正文/叠加、批注/表单、真实脱敏、输出/转换六批最低范围已交付。基于 R1 的领域包与共享 Wasm，扩展现有源对象事务和多页资源；PDF → Office 在 MoonBit 中复用 P10–P12 的创建与保存。真实脱敏使用独立清理输出，普通删除和裁剪不承担脱敏语义。

当前 API 与保护边界归[格式合同](formats/pdf.md#pdf-输入与文档操作)，定向证据归[测试说明](testing.md)。P14 已覆盖选定文件，更广 PDF 兼容归 [P18](../implemented/p18-pdf-rendering-editing-and-conversion.md)。OCR 归 [P40](../implemented/p40-host-providers.md)，证书签名归 [P41](../implemented/p41-pdf-signatures.md)。已有签名、资源和完整性保护随核心功能保留。

### P14 兼容与性能（已完成）

用户结果：P10–P13 的操作能用于更广的真实文件，复杂和大文件的交互达到可用。

交付结果归 [P14](../implemented/p14-compatibility-performance.md)。四份 XLSX、三份 DOCX、两份 PPTX、四份 PDF 及独立向量已完成声明的编辑、历史、保存重开与输出检查；其中一份 PDF 从上游向量派生，其余 12 份为上游原件。DOCX 4096 字符首次布局在固定的已就绪 Node 环境降低约 29.6%。完整资格基线与优化后定向结果分别绑定源码，详情归[测试说明](testing.md)。[C0](../implemented/c0-real-file-compatibility.md) 已完成首批登记范围，更广真实文件继续按 [P15–P19](#后续阶段与顺序)补齐。

按具体文件缺口推进：DOCX 复杂分节/浮动/表格/字段与字体排版，XLSX 更广函数/引用/格式规则与复杂结构，PPTX 图形/效果/动画/媒体和继承变体，PDF 字体/色彩/图像/透明与受保护输入。旧格式和加密输入逐条声明查看、转换和编辑范围；不自动承诺宏、任意 OLE 或全标准支持。

性能改进以实际瓶颈排序：核心增量布局/重算、可见范围计算、资源缓存与失效、Worker 传输、Canvas 执行和 UI 更新。能由共享核心解决的放入共享核心；Web 专属的调度、传输和表面复用留在 Web。沿 R0 增量修改，不新建另一套 Renderer 或先设计未知平台框架。

足够检查：兼容改动使用触发差距的样本及受影响的已有用例；性能改动记录同输入、同环境的前后结果，并检查文档输出和资源释放。没有实测依据时不设毫秒/体积门槛，不建立全量性能或浏览器矩阵。

## 实施与完成口径

新对话可直接指定阶段或批次。读取对应方案，先核对当前实现、已交付批次和依赖。指定整个阶段时按批次连续实现。只指定某一批时聚焦该批及其必要前置。研究阶段交付可复现证据和取舍，不自动扩大产品范围。

1. 对照方案中的首个用户操作，复用已有用例或先建立可复现输入。代码路径以当前工作树为准。MoonBit 持有文档语义，TypeScript 负责平台接入。
2. 每批完成后按验收表核对可观察结果。把实际输入、检查结果和未覆盖范围写回所属方案。涉及文件的变更须独立检查保存重开、未改内容与失败恢复。
3. 分批交付期间保留阶段状态。全阶段声明范围完成后更新合同、入口、状态与入站链接，按[文档规则](README.md)归档。计划中的名称和目标不表示已实现。

[文件兼容性矩阵](compatibility.md) 维护真实文件的证据与缺口。SDK 合同维护职责，格式合同维护已交付 API 与范围。

每个操作将核心、API、UI、保存和必要检查一起交付。完成 P0 核心功能不表示 P1/P2 已完成，也不把“有菜单”“能保留源文件”计为可编辑功能。文件读写、交互与视觉分别声明范围；执行细节见[测试说明](testing.md)。
