# 已完成需求

| 阶段 | 已实现结果 |
| --- | --- |
| [P0 工程与 SDK 运行底座](p0-project-foundation.md) | 工程、纯文本 WasmGC/Worker POC 与测试反馈底座；不表示 Office 格式可用 |
| [P1 字体、塑形与字形输出](p1-sdk-foundation.md) | 固定字体、glyph/cluster/BiDi、Canvas 轮廓与 PDF 候选路径验证 |
| [P2 文件与格式公共底座](p2-format-foundation.md) | 有界 ZIP/XML/OPC 与 Transitional DOCX 已知文本节点保真保存 |
| [P3 DOCX 预览与 PDF 输出](p3-docx-preview.md) | 有限分页、表格/内联图片、只读 Canvas 预览与同布局 PDF |
| [P4 DOCX 编辑与保真保存](p4-docx-editing.md) | 普通正文与单个表格单元格内纯文本编辑、历史、剪贴板、保存重开及 PDF；仅 Chromium |
| [P5 XLSX 网格、计算与编辑](p5-xlsx-editing.md) | 稀疏网格、六个函数、编辑/历史、剪贴板、保存重开和基础打印；仅 Chromium |
| [P6 PPTX 预览、编辑与保真保存](p6-pptx-editing.md) | 单对象/文本框编辑、主题继承、图文、保存重开及静态 PDF；仅 Chromium |
| [P7 PDF 输入、预览与文字查询](p7-pdf-input.md) | 有界严格读取、源坐标图文、页内选择复制、提取与搜索；仅 Chromium |
| [P8 PDF 页面操作、批注与表单保存](p8-pdf-operations.md) | 页面整理、便笺/高亮、普通字段/复选框、局部历史和对象图保存；仅 Chromium |
| [P9 Web SDK 与默认 UI](p9-web-sdk-ui.md) | 四格式现有能力的 React/Shadow DOM UI、状态、保存回调、候选替换与普通 JS 接入；仅 Chromium |
| [P10 DOCX 核心功能](p10-docx-core.md) | 六批最低范围：格式、页面/表格、图文、引用/审阅、图表/数学及保存输出 |
| [P11 XLSX 核心功能](p11-xlsx-core.md) | 五批最低范围：工作簿/结构/格式、常用计算、数据规则、分析绘图与交换打印 |
| [P12 PPTX 核心功能](p12-pptx-core.md) | 五批最低范围：页面/对象、母版/文本、复合内容、放映媒体与输出 |
| [P13 PDF 核心功能](p13-pdf-core.md) | 六批最低范围：创建/阅读、页面/内容、批注/表单、独立脱敏与输出转换 |
| [P14 兼容与性能](p14-compatibility-performance.md) | 七个真实文件兼容批次、精确历史/保存输出，以及 DOCX 首次布局优化 |
| [P15 单格式引擎、区间流式读写与崩溃重放](p15-streaming-runtime-and-recovery.md) | 四格式本地及 HTTP 区间、恢复重放、首屏计量和首批 OOXML 容器验收 |
| [P16 XLSX 公式、动态数组与数据兼容](p16-xlsx-calculation-and-data-parity.md) | 动态数组、词法公式、可取消 Goal Seek、扩展格式与富文本、原生透视计算字段及拆分。188 份上游原件通过完整流程 |
| [P17 DOCX 专业版式、CJK、表格绕排与内容控件](p17-docx-layout-cjk-and-controls.md) | CJK、浮动表、多边形绕排、链接文本框、控件、复杂域和修订投影。138 份上游原件完成生命周期 |
| [P18 PDF 字体色彩、原位编辑与转换](p18-pdf-rendering-editing-and-conversion.md) | 专业字体、色彩与受保护恢复。原位多行编辑、FreeText、跨页表单、AESV2 另存及复杂版面转换。154 份新上游原件通过 |
| [P19 PPTX 复合几何、SmartArt、特效与放映](p19-pptx-graphics-smartart-and-motion.md) | 复合图表、放映、讲义和整稿输出。129 份上游原件同时通过视觉和完整编辑链 |
| [P20 SDK 目录、包边界与公开接口](p20-sdk-package-boundaries.md) | MoonBit 8 模块与 npm 9 包重组、收紧导出并迁出 `packages/react` |
| [P21 MoonBit 命令合同与类型生成](p21-typed-command-protocol.md) | 418 条逻辑操作（355 条公开、63 条内部含 12 项恢复分发；按格式和 wire 去重为 415 个独立 wire：352 条公开、63 条内部）、`tools/gen-sdk`、`--check` 漂移检查与类型断言 |
| [P22 Node.js SDK](p22-node-sdk.md) | `@wasmoffice/node` Node 26 ESM 有界线程池、18 个原子操作与本地安全 I/O |
| [P23 Web 命令与 React SDK](p23-web-commands-and-react.md) | 共享命令注册表、统一 `mountWebEditor`、React 19 `ref`/StrictMode、默认清单与保存屏障 |
| [P24 Node.js 与 React SDK 本地交付](p24-sdk-local-delivery.md) | `tools/pack-sdk` 打包 9 个 `0.0.1` 归档、隔离消费与四格式跨端往返验证 |
| [P25 XLSX 大表回访、局部编辑与流式保存](p25-xlsx-sparse-streaming.md) | 压缩/存储远行恢复点、1 MiB 行块与 2 MiB 字典预算、稀疏局部编辑/依赖审计/历史、256 KiB 分块流式写回及 HTTP/崩溃恢复 |
| [P26 统一文档 API 与格式识别](p26-unified-document-api.md) | `inspect.wasm`、`inspect`/`openDocument` 与统一 `OfficeEditor`/`OfficeViewer`（随 `0.0.2` 发布） |
| [P27 无 DOM 绘制与缩略图](p27-headless-rendering.md) | 纯 CPU `render`/`renderThumbnail`/`renderPages` 与有界工作集（随 `0.0.2` 发布） |
| [P28 结构化提取、遍历、搜索与定位](p28-structured-extraction.md) | 流式 `blocks`/`rows`/`searchText`、`DocumentLocation` 与四格式 Web `reveal()`（随 `0.0.2` 发布） |
| [P29 运行时兼容与第三方嵌入](p29-runtime-embedding.md) | `probeRuntime`、`staticAssets`/`cdnAssets`、`host-bridge` 与 `contentVersion`（随 `0.0.2` 发布；WebView2/Safari/WKWebView 未测） |
| [P31 分页复用、视口资源与交互](p31-viewport-interaction.md) | 500 页局部收敛、PPTX/PDF 视口预算固定与四格式 `PageGeometryIndex`（随 `0.0.3` 发布） |
| [P32 Markdown 与 HTML 文件导入](p32-markup-import.md) | UTF-8 `.md`/`.html`/`.htm` 安全导入、定位诊断与另存 DOCX（随 `0.0.3` 发布） |
| [P33 跨格式模板与批量生成](p33-template-automation.md) | 四格式编译模板、共享 `notesSlide` 保留与 Node 有界并发批量生成（随 `0.0.3` 发布） |
| [P34 原子批量编辑与宿主插件](p34-atomic-batches-and-plugins.md) | 四格式原子批次/崩溃重放、三层插件与 `web-mount` 提交后同步（随 `0.0.3` 发布） |
| [P35 文档比较与差异定位](p35-document-diff.md) | DOCX 只读差异导航、XLSX 同值公式与 PPTX 移动配对（随 `0.0.3` 发布） |
| [P36 本地审计与 AI 修改审阅](p36-reviewable-ai-edits.md) | 四格式确定性只读审计、P34 公开插件能力增强与解耦 `@wasmoffice/ai-review` 生态包（随 `0.0.3` 发布） |
| [P37 原生字节接口与 CLI](p37-native-cli.md) | C ABI 静态库、12 函数头文件与 `version`/`inspect`/`extract`/`exec`/`convert`/`render` CLI（工作树已验证，未发布二进制） |
| [P38 Rust 宿主与原生绘制](p38-native-raster.md) | `wasmoffice-host`、`tiny-skia` 25/25 ODC2 操作码栅格器、分块零差异与三方像素对比（工作树已验证，未发布 crates.io） |
| [P39 Agent 工具、MCP 与 Copilot](p39-agent-tools.md) | 四生态包（`agent-core`/`agent-mcp`/`copilot`/`dsh-wasmoffice`）、5 份捆绑技能、Worker Streamable HTTP `/mcp` 与 5 页 PPT 端到端审计（随 `0.0.3` 发布并部署 Cloudflare；P43 已接入自定义函数） |
| [P40 OCR、校对与引文服务](p40-host-providers.md) | 扫描 PDF OCR 图层、DOCX 校对与引文服务宿主接口（随 `0.0.4` 发布；本地模拟宿主） |
| [P41 PDF 验签与增量签署](p41-pdf-signatures.md) | PDF 签名覆盖检查与字节前缀一致增量签署（随 `0.0.4` 发布；本地 OpenSSL 签名器） |
| [P42 按需导入器与外部格式](p42-external-importers.md) | 23 种外部格式与 5 个独立按需 `*-import.wasm` 模块（随 `0.0.4` 发布） |
| [P43 自定义函数与嵌入对象](p43-functions-and-objects.md) | XLSX 批量 UDF 暂停恢复/重放与四格式自定义对象回退（随 `0.0.4` 发布） |
| [P44 多语言 SDK 绑定](p44-language-bindings.md) | Rust/Python/Go/Java/.NET/Dart 绑定（仓库已验证；Swift Linux 未验证；未发布各语言注册表） |
| [P45 多框架与原生客户端适配](p45-client-adapters.md) | `<wasmoffice-editor>` Chromium 8/8 通过；GPUI 与 Flutter 研究结论 `defer` |
| [P46 CRDT 核心、事务与同步协议](p46-transaction-sync.md) | `bobzhang/yrs@0.1.7`、WOCB v1 与独立 `collaboration.wasm`（随 `0.0.4` 发布） |
| [P47 协作客户端与服务端 SDK](p47-collaboration-sdk.md) | `@wasmoffice/collaboration` 与 `@wasmoffice/collaboration-server` 零第三方运行时依赖（随 `0.0.4` 发布） |
| [P48 XLSX 行列身份、公式与个人撤销](p48-xlsx-collaboration.md) | 稳定轴身份、公式重映射、MV-Register 与个人撤销（随 `0.0.4` 发布） |
| [P49 DOCX 富文本、修订与批注协作](p49-docx-collaboration.md) | Story 序列、锚定批注、修订审阅与 IME 撤权无泄漏（随 `0.0.4` 发布） |
| [P50 PPTX 对象与 PDF 批注协作](p50-pptx-pdf-collaboration.md) | PPTX 环路预防与 PDF 受限批注/表单协作（随 `0.0.4` 发布） |
| [P51 多人光标、选区与冲突处理](p51-collaboration-ui.md) | `@wasmoffice/react/collaboration`、100 参与者节流、跟随与键盘冲突审阅（随 `0.0.4` 发布） |
| [P52 协作服务部署、快照与版本恢复](p52-collaboration-service.md) | SQLite WAL、CLI、PG+S3+Redis 适配器、真实容器 CI 与 10k TX 压测（随 `0.0.4` 发布） |
| [P54 全平台、全语言发布矩阵与命名统一](p54-full-platform-distribution.md) | Day-1 `WasmOffice` 命名、`@wasmoffice/web-element`、4 平台原生/CLI、9 非 JS 绑定与 Infisical OIDC 全渠道发布（随 `0.0.5` 发布） |
| [C0 真实文件可用性与兼容补齐](c0-real-file-compatibility.md) | 首批 51 份候选按登记范围通过打开、内容显示、编辑与保存重开，含 3 份拒绝控制 |
| [R0 通用渲染架构与薄 Renderer](r0-renderer-foundation.md) | DOCX/XLSX/PPTX/PDF Web 接入；有序路径/矩阵/样式与核心指令、共用 Canvas 表面、独立覆盖层与资源身份；其他平台待需求 |
| [R1 领域拆包与共享 Wasm 加载](r1-domain-packages-shared-wasm.md) | 四格式独立 core/web/react/worker、领域 Bridge、共享加载与独立会话 |
| [R2 架构精简、核心下沉与性能重构](r2-architecture-and-performance.md) | 核心缓存、命令协议、绘制下沉、增量传输、单格式 Wasm 与登记兼容性复核 |
| [R3 保留场景渲染、按需媒体恢复与差分质量门禁](r3-retained-scene-and-quality-gates.md) | 增量编辑与保留场景、目标尺寸采样、PPTX 区间替图、对象隔离与会话恢复、同字体差分门禁 |
| [G2 测试流水线与 Agent 改进闭环](g2-test-pipeline.md) | 冻结双路径报告、真实文件、受控恢复、独立性能与本地 Docker；不声明远端 CI 或盲测 |
| [G4 Office SDK 集成与交互](g4-office-sdk-productization.md) | 四格式纯逻辑、Worker 和可组合编辑器。真实 Chrome 交互截图、打包接入与定向验证 |
| [P0–P3 审查与修复记录](p0-p3-review.md) | 2026-10-10 的原始审查、已修复问题和当时的验证边界 |

设计和调研不等于产品实现，活动工作见[文档索引](../README.md)。

本目录文档的收尾、编号与证据要求遵循[文档规范](../references/README.md)。
