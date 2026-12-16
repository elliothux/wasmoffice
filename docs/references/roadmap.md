# 产品路线图

**当前目标：复刻 GenOffice 的文档、表格、PPT、PDF 全功能 SDK。** 本地 `references/genoffice` 是功能与 UI 交互参考，App 仅用于视觉对比验收和交互参考。Office 能力、布局、算法与兼容行为仍优先参考 ONLYOFFICE，其次 LibreOffice。完整目标与职责归 [SDK 合同](sdk.md)，当前文件覆盖与缺口见[文件兼容性矩阵](compatibility.md)。

项目未发布，当前有 0 个用户。按当前需求从 Day One 设计，可以直接修改最底层架构，只保留一条实现路径。兼容代码仅限文档格式。浏览器只覆盖 Chrome/Chromium，发布和规模化建设按真实需求安排。

阶段 P0–P14 已完成各自声明范围。[C0](../implemented/c0-real-file-compatibility.md) 解决首批真实文件可用性问题。后续先补核心功能与真实性兼容（P15–P19），再接外围能力和跨宿主（P20–P21）。功能优先级 P0/P1/P2 与阶段编号分开。

2026-11-11，[G4](../implemented/g4-office-sdk-productization.md) 已交付四格式无 UI 入口、资源配置、可组合编辑器和主要交互。G4 核对并接通已支持能力的开发者入口与默认界面，不扩大 C0 文件资格。阻塞编辑与保存的输入按所属格式阶段处理。

| 功能优先级 | 范围 | 对应阶段 |
| --- | --- | --- |
| P0 核心功能 | 可嵌入 SDK、默认 UI、文档操作、必要布局/计算、保存及常用转换；普通文件打开/显示/保存的阻塞修复与分级降级 | P9–P13、P15–P19 核心缺口、C0 和 R2/R3 可用性基线 |
| P1 兼容与性能 | 复杂文件/格式变体、多生产工具与开源测试集覆盖、核心下沉与 ABI/算法性能优化 | P14、P15–P19 兼容扩展、C0 和 R2/R3 架构与性能 |
| P2 次要与外围能力 | AI、协作、Diff、OCR、校对、证书等接入，以及次要宿主 | P20、P21 |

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
| [P15 单格式引擎、区间流式读写与崩溃重放](../p15-streaming-runtime-and-recovery.md) | 按格式加载，大文件可按需读写，Worker 丢失后恢复编辑 | P0 / P1 | P15.1 与 P15.2 `implemented`，P15.3–P15.5 `planned`。沿用 R3 区间读取与降级基线 |
| [P16 XLSX 公式、动态数组与数据兼容](../implemented/p16-xlsx-calculation-and-data-parity.md) | 复杂公式、数组溢出、数据分析、区域显示可靠重算并保存 | P0 / P1 | `implemented`。814 份原件中 188 份通过完整流程，保留四项原探针的兼容差异 |
| [P17 DOCX 专业版式、CJK、表格绕排与内容控件](../implemented/p17-docx-layout-cjk-and-controls.md) | 编辑专业版式与模板，跨页保留布局和源结构 | P0 / P1 | `implemented`。147 份 DOCX 通过独立布局核对，138 份完成生命周期 |
| [P18 PDF 字体色彩、原位编辑与转换](../implemented/p18-pdf-rendering-editing-and-conversion.md) | 阅读、编辑和转换专业 PDF，安全处理受保护结构 | P0 / P1 | `implemented`。154 份新上游原件通过独立验证 |
| [P19 PPTX 复合几何、SmartArt、特效与放映](../implemented/p19-pptx-graphics-smartart-and-motion.md) | 编辑复合图稿、播放动画、输出整稿和讲义 | P0 / P1 | `implemented`。129 份上游 PPTX 通过视觉和完整编辑链 |
| [P20 次要与外围能力](../p20-peripheral-capabilities.md) | Diff、AI 命令、OCR/校对、签名与协作 | P2 | `planned`。基于 P15–P19 的核心能力及 P21.1 已验证入口 |
| [P21 跨宿主与非浏览器运行时](../p21-cross-host-runtime.md) | CLI 和一个明确的非浏览器宿主复用核心，以及可分发 SDK | P2 | P21.1 探针已通过。P21.2–P21.3 `planned`，在 P20 后推进；P21.4 发布与分发 `planned`，无 P20 依赖，可并行 |

### 分步推进顺序

R2、R3 和 C0 已交付增量传输、核心缓存、对象级降级和首批真实文件验收。统一账本按文件及操作登记后续资格。[兼容性矩阵](compatibility.md#当前证据账本)

1. **P15** 收口单格式引擎，继续四格式区间读写、崩溃重放和 OOXML 容器验收。
2. **P16（已完成）** 交付 XLSX 公式、数据兼容与工作簿独立重算对照。
3. **P17（已完成）** 交付 DOCX 专业布局、控件与 LibreOffice 独立验收。
4. **P18（已完成）** 交付 PDF 专业阅读、原位编辑、表单、加密另存及复杂转换。
5. **P19（已完成）** 交付 PPTX 复合图稿、整稿输出、动画放映和讲义。
6. **P20** 在核心功能与独立性探针基础上接入外围能力。
7. **P21** 复用 P21.1 探针验证的入口，交付 CLI、非浏览器宿主与发布分发。

四格式各有独立前端入口和 Wasm，公共 Loader 负责共享编译。R1 完成领域拆包，R2 开始分发单格式 Wasm，P15.1 完成分发收口。[开发说明](development.md#公开入口与共享加载)

### P9 Web SDK 与默认 UI（已完成）

用户结果：宿主加载公开构建产物，用普通 JS 挂载和释放编辑器。用户能通过默认 UI 完成当前已有的打开、编辑、撤销、缩放、保存和输出，明确看到不支持或只读的原因。

交付与足够检查归 [P9](../implemented/p9-web-sdk-ui.md)。UI 使用 React + open Shadow DOM + Tailwind CSS + Base UI（`@base-ui/react`）。R1 后，领域 React 面板与编辑宿主归各格式包，共用外壳归 `packages/ui`，输入和薄 Renderer 归 `packages/web-core`。当前 UI 接通四格式已有能力。Office 新建与核心创作由 P10–P12 交付，PDF 核心扩展由 P13 交付。

### P10–P12 Office 核心功能（已完成）

[P10](../implemented/p10-docx-core.md)、[P11](../implemented/p11-xlsx-core.md)及 [P12](../implemented/p12-pptx-core.md) 已完成各自操作表的最低交付范围。核心、同步/Worker SDK、默认 UI、历史、保存重开及对应输出已接通。最近补齐脚注逐页编号、尾注位置、共享堆积折线图、合并计算和分类汇总，并通过所改流程的定向检查。

完成范围以三份结果和[格式合同](formats.md)为准。P14 已扩展选定的复杂排版、公式、效果及媒体能力，更广真实文件变体归 P15–P19。AI、协作、Diff 和校对归 P20。阶段完成不表示完整 Office 兼容，也不表示执行过当前工作树的全量测试。

### P13 PDF 核心功能（已完成）

用户结果：能够新建/整理 PDF，编辑受支持的文字和图片，完成批注、表单与真实脱敏，并进行常用输出和文本型 PDF 转 Office。

交付结果归 [P13](../implemented/p13-pdf-core.md)。创建/阅读、页面整理、正文/叠加、批注/表单、真实脱敏、输出/转换六批最低范围已交付。基于 R1 的领域包与共享 Wasm，扩展现有源对象事务和多页资源；PDF → Office 在 MoonBit 中复用 P10–P12 的创建与保存。真实脱敏使用独立清理输出，普通删除和裁剪不承担脱敏语义。

当前 API 与保护边界归[格式合同](formats/pdf.md#pdf-输入与文档操作)，定向证据归[测试说明](testing.md)。P14 已覆盖选定文件，更广 PDF 兼容归 [P18](../implemented/p18-pdf-rendering-editing-and-conversion.md)。OCR 和证书签名归 [P20](../p20-peripheral-capabilities.md)。已有签名、资源和完整性保护随核心功能保留。

### P14 兼容与性能（已完成）

用户结果：P10–P13 的操作能用于更广的真实文件，复杂和大文件的交互达到可用。

交付结果归 [P14](../implemented/p14-compatibility-performance.md)。四份 XLSX、三份 DOCX、两份 PPTX、四份 PDF 及独立向量已完成声明的编辑、历史、保存重开与输出检查；其中一份 PDF 从上游向量派生，其余 12 份为上游原件。DOCX 4096 字符首次布局在固定的已就绪 Node 环境降低约 29.6%。完整资格基线与优化后定向结果分别绑定源码，详情归[测试说明](testing.md)。[C0](../implemented/c0-real-file-compatibility.md) 已完成首批登记范围，更广真实文件继续按 [P15–P19](#后续阶段与顺序)补齐。

按具体文件缺口推进：DOCX 复杂分节/浮动/表格/字段与字体排版，XLSX 更广函数/引用/格式规则与复杂结构，PPTX 图形/效果/动画/媒体和继承变体，PDF 字体/色彩/图像/透明与受保护输入。旧格式和加密输入逐条声明查看、转换和编辑范围；不自动承诺宏、任意 OLE 或全标准支持。

性能改进以实际瓶颈排序：核心增量布局/重算、可见范围计算、资源缓存与失效、Worker 传输、Canvas 执行和 UI 更新。能由共享核心解决的放入共享核心；Web 专属的调度、传输和表面复用留在 Web。沿 R0 增量修改，不新建另一套 Renderer 或先设计未知平台框架。

足够检查：兼容改动使用触发差距的样本及受影响的已有用例；性能改动记录同输入、同环境的前后结果，并检查文档输出和资源释放。没有实测依据时不设毫秒/体积门槛，不建立全量性能或浏览器矩阵。

## 实施与完成口径

以上是阶段范围，不要求一次生成全部详细方案或一次完成整阶段。进入某阶段时，仅细化下一批用户操作及代码归属。[文件兼容性矩阵](compatibility.md) 维护真实文件的证据与缺口。SDK 合同维护职责，格式合同维护已交付 API 与范围。

每个操作将核心、API、UI、保存和必要检查一起交付。完成 P0 核心功能不表示 P1/P2 已完成，也不把“有菜单”“能保留源文件”计为可编辑功能。文件读写、交互与视觉分别声明范围；执行细节见[测试说明](testing.md)。
