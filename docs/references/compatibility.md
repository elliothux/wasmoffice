# 文件兼容性矩阵

本文维护输入覆盖、证据强度和未补齐项。[格式合同](formats.md)维护已交付 API，[C0](../implemented/c0-real-file-compatibility.md)维护首批 51 份候选原件修复，[语料管理](corpus.md)维护来源与预期规则。[G4](../implemented/g4-office-sdk-productization.md)交付 SDK 入口与默认交互。

C0 首批 51 份候选已完成登记范围。48 份正向输入通过，3 份控制按预期拒绝。核心 251/251、四格式登记浏览器流程 128/128 通过。C43 原始工作表 30/30、重算后完整可见页 32/32 均为 0/0；原数据和属性保持。构建身份与复用范围归[测试说明](testing.md#当前兼容证据入口)。

**这批 C0 原件可以打开、显示主要内容，并完成登记编辑与保存重开。** 后续按文件与操作登记更广生产工具、复杂组合和长尾编码的资格。

统一账本按内容哈希合并各阶段清单，登记 635 个唯一输入。P16 的 814 份去重 XLSX 原件中，188 份通过打开、输入、四种行列操作、清缓存重算、精确历史及保存重开。85 份完整通过的原件有可比公式缓存。全库失败、原探针差异及 Calc 转换件分别记录。 [P16](../implemented/p16-xlsx-calculation-and-data-parity.md) · [测试说明](testing.md#当前兼容证据入口)

[R3](../implemented/r3-retained-scene-and-quality-gates.md) 已交付四格式分级降级、对象级只读保护、恢复基线、PPTX 区间替图和同字体差分门禁。[P15](../implemented/p15-streaming-runtime-and-recovery.md) 承接四格式的区间读写与容器验收，[P17](../implemented/p17-docx-layout-cjk-and-controls.md)、[P18](../implemented/p18-pdf-rendering-editing-and-conversion.md) 和 [P19](../implemented/p19-pptx-graphics-smartart-and-motion.md) 覆盖各格式的专业布局和多生产工具原件。三阶段均有独立原件验收。

P19 已接通有界复合图表工作簿、对象 Morph、曲线路径、点击触发、排练和讲义。360 份上游原件中，129 份通过锁定字体视觉和完整编辑链，265 份整稿 PDF 通过结构检查。[整稿验收](../implemented/p19-pptx-graphics-smartart-and-motion.md#整稿验收)

## 历史修复批次

以下保留各批当时的结果，当前资格以上方最终记录为准。下文 C43「仍失败」或「仍开放」记录修复过程中的中间结果，已被 C0 最终资格取代。

前批固定构建的全部 28 项登记 PPTX 兼容测试通过，覆盖 16 份固定原件的登记操作和补充控制。C13 的 130 组严格比较保持 0/0，整稿 48 份 SDK PDF 与获批正式批次相同。证据与构建、操作范围归[测试说明](testing.md#当前兼容证据入口)。

同一构建的 28 条登记 PDF 浏览器用例全部通过。C17 的 14 页及旋转共 28 组均为 0/0，保存、精确历史和 997 个源对象检查通过。私有 Poppler 参考工具已固定通用缓存范围修复，SDK 输出、原件与阈值保持。旧工具和失败证据保留，C43 仍未完成。[测试说明](testing.md#当前兼容证据入口)

C43 的两张复合饼图已按选定 ONLYOFFICE 外观显示为普通饼图，原始数据和属性保留。该批 69 项核心检查及两条正式组件流程通过，完整 Canvas/PDF 四组均为 0/0。组件参考统一固定 Arimo，并按原生工作区和打印路线分别比较。该批整表从 10/30 提高到 12/30。[测试说明](testing.md#当前兼容证据入口)

C43 散点图现匹配主引擎的逐点配色显示与稀疏缓存画笔。70 项相关核心和原始隔离图的完整 Canvas/PDF 对照通过，源保存及新 Worker 的 PDF 一致。整表第 5 页新增两组 0/0，严格结果提高到 14/30；其他 28 张 SDK 栅格和全部参考保持。完整 C43 仍失败。[测试说明](testing.md#当前兼容证据入口)

前批圆形图通过 34 项相关核心和两条正式隔离流程，完整 Canvas/PDF 四组均为 0/0。打印沿主引擎省略扇区底纹，保留轮廓、矩形底纹与源属性；工作区保持。整表第 4 页新增两组 0/0，该批严格结果提高到 16/30；其他 28 张 SDK 栅格及全部参考保持。[测试说明](testing.md#当前兼容证据入口)

前批使自动深度轴标题沿主引擎保持不可见，保留源属性、显式位置及布局留量。70 项相关核心通过。三张曲面图及堆积条图的完整 Canvas/PDF 均为 0/0，透视柱图 PDF 为 0/0，Canvas 仍为 0/5。该批整表第 1 页新增两组 0/0，结果提高到 18/30；第 14 页差异减少，其余 26 张 SDK 栅格及全部冻结参考保持。[测试说明](testing.md#当前兼容证据入口)

前批三维堆积面积批次通过 70 项相关核心检查。原件和独立真实零值控制的完整 Canvas/PDF 四组均为 0/0，源数据、原样保存及新 Worker 的相同 PDF 检查通过。范围累计和首点选面沿选定主引擎。整表第 8 页新增两组 0/0，结果提高到 20/30；其余 28 张 SDK 栅格及全部 30 张冻结参考保持。第 10–14 页仍失败。[测试说明](testing.md#当前兼容证据入口)

最新气泡图与曲面网格批次通过 73 项相关核心及八条正式流程。两张气泡图跟随主引擎显示为散点，保留原始尺寸和属性；曲面分类网格按边界绘制。原始工作表 15 页 Canvas/PDF 全部为 0/0，共 30/30。冻结参考及此前通过的 20 张 SDK 栅格保持。气泡图的完整工作区、重开和 62%/65% 整页打印对照通过。完整 C43 验收仍开放。[测试说明](testing.md#当前兼容证据入口)

共享填充直线描边修复后，透视柱图工作区 Canvas 从 0/5 降为 0/0，整页 PDF 保持 0/0。两张三维柱图正式流程及六项渲染回归通过。源保存、新 Worker 重开、参考与阈值保持。完整登记 XLSX 和跨格式验收仍在执行。[测试说明](testing.md#当前兼容证据入口)

C34 双页表单的原件、两页独立输入、精确历史、源对象保留和新 Worker 重开现已通过。核心重复闭合修复后，四组整页对照均为 0/0；按钮动作继续保护。该原件只有独立字段，具体范围与原生外观放置的证据限制归[测试说明](testing.md#当前兼容证据入口)。

C13 已采用用户批准的完整独立参考。48 页原稿的 96 组、三页修改后的六组和组件 28 组正式严格比较均为 0/0。七条 Chromium 用例通过，包含六条 C13 流程和一条共享 WMF 回归。SDK 输出、阈值、源保存及历史保持。旧参考的 78/96 与 5/6 失败证据保留。[测试说明](testing.md#当前兼容证据入口)

C13 第 28 页的居中表头和粗体后正文采用精确字宽，两处原点与原生绘图指令相差小于 0.001 pt。采用获批矢量与原生字形位置参考后，原件及去双色控制的四组整页比较均为 0/0。[测试说明](testing.md#当前兼容证据入口)

C43 两种面积图的数据目录现区分已知源错误和真实零值。55 项相关核心及默认编辑器、原样保存和新 Worker 检查通过。15 张打印预览和整份 PDF 与前批相同，整表仍沿用 10/30。[测试说明](testing.md#当前兼容证据入口)

C43 自动标题的行高现与等价显式标题一致。独立 PDF 的字形轮廓及基线坐标已核对。55 项相关核心通过；两张隔离图和整表的正式视觉复跑仍失败，整表保持 10/30。源保存、重开与完整拆分绘制保持。[测试说明](testing.md#当前兼容证据入口)

## 读取矩阵的方式

每份输入分别记录以下结果。成功解析、出现画布或输出了文件，都不能替代其他列。

| 操作 | 正向结果 | 不能计为正向通过 |
| --- | --- | --- |
| 打开 | 识别容器，建立会话，返回页/幻灯片/工作表及诊断 | 拒绝符合声明范围的文件；只保存原字节 |
| 显示 | 指定页面的文字、对象、位置、裁剪和层次与独立参考相符 | 空白页、缺对象、局部降级；只检查非空像素 |
| 读取语义 | 文字、顺序、数值、公式/缓存及选择位置正确 | 有字形却无法复制；缓存被当成重算结果 |
| 编辑 | 指定操作产生正确结果，失败不改源，可撤销/重做 | 仅新建内容可编辑；原对象只读 |
| 保存重开 | SDK 与独立工具能读取输出；目标变化正确，非目标内容保留 | 只检查 ZIP/XML 合法；只由 SDK 自己重开 |
| 输出 | 选定 PDF/图片/转换保留声明内容，损失有明确范围 | 出口返回 bytes，但漏页、缺图或语义不全 |

状态分别使用“已记录通过”“本轮实测通过”“失败”“未执行”“不支持”“部分/只读”。准备完成另记，不能当执行结果。“不支持”的拒绝可以通过保护检查，仍是兼容性缺口。引擎差异、参考缺失和环境阻塞单列，不归入通过。

覆盖按**内容 hash、操作、构建与环境**统计。同文件的多个操作不是多个独立样本。未经生产工具和特征分层，不报告笼统的“兼容率”。上游仓库文件数量也不是我们的覆盖率分母。

## 当前证据账本

C47 的 Strict XLSX 可只读打开。默认界面显示三张工作表、样式和公式结果，并逐字节保存原件。横向滚出原格后仍显示长文本尾部。两张有内容的工作表共四组独立同字体的整页预览和 PDF 对照均为 0/0。LibreOffice 另存及新 Worker 重开通过。[测试说明](testing.md#当前兼容证据入口)

C18 原件可在默认编辑器显式换用可嵌入字体替换正文。保存保留受限的源字体和原内容流。改后整页笔画覆盖为 0/0，独立提取文字、精确历史及新 Worker 重开通过。[测试说明](testing.md#当前兼容证据入口)

C23 原件的 CMYK 图片已通过默认编辑器移动、精确历史、源保留及保存重开。改后 Canvas 和独立重开的保存 PDF 均为 0/0。[测试说明](testing.md#当前兼容证据入口)

C39 两个链接文本框的原件及改后文件共四组 Canvas/PDF 整页对照为 0/0。源保留、精确历史及 SDK 和 LibreOffice 重开通过。[测试说明](testing.md#当前兼容证据入口)

C01 原件的 11 个版式按源顺序可用。继承标题输入、精确历史、源保留和 SDK/ONLYOFFICE 重开通过。原件与改后文件的四组整页 Canvas/PDF 均为 0/0。[测试说明](testing.md#当前兼容证据入口)

C13 第 28 页的原生表格与 WMF 图标已恢复正常显示及 PDF 导出。普通标题沿演示稿默认样式读取 Arial Bold，表格显式 Calibri 保持。原件与去除双色效果的整页控制均通过输入、精确历史、新 Worker 重开、完整单元格属性和 282 个非目标部件保留。获批参考下的两条正式用例及原色、双色 WMF 组件均为 0/0。参考范围见[测试说明](testing.md#当前兼容证据入口)。

下表由私有 `cases/documentation.json` 和 `cases/ledger.json` 生成，列出已有证据的范围。更新方式见[测试说明](testing.md#文档与证据索引)。

<!-- compatibility-evidence:start -->
| 证据入口（私有 `test-lab/`） | 已记录范围 | 证据边界 |
| --- | --- | --- |
| `cases/compatibility.json` | 三份有限 P3 DOCX 正向、WithGIF 原件的 C1 浮动图片与编辑复核、两份 PDF 准备记录 | WithGIF 视觉证据限于图片像素及尺寸，其他结果沿原记录范围 |
| `cases/lo-docx.json` | 20 份 LibreOffice DOCX 的读取/保留，四份 CJK 原件的编号和 18 pt 行网格，cjklist34 原件编辑重开 | 行网格核对限于行框、相对行位和页数，整页视觉仍待验证 |
| `cases/p5-xlsx.json`、`cases/p6-pptx.json` | ONLYOFFICE new/sample 原件与功能派生输入 | 基础编辑、保护和源保留；复杂 sample 不等于整文件渲染通过 |
| `cases/p7-p8-pdf.json` | P7/P8 功能链及 P13 checkpoint | 支持范围内的功能证据；P13 多轮定向结果不能合并成当前全量资格 |
| `cases/p14-xlsx.json` | 四份 XLSX，共享公式和删行引用 | 准备记录与 `p14-current.json` 的执行记录分开读取 |
| `cases/p14-office.json` | 三份 DOCX：分栏、嵌套表、框架；两份 PPTX：文字自动适配 | 不能推导任意文档、演示稿的布局覆盖 |
| `cases/p14-pdf.json` | 三份 PDFium 原件；一份从 PDF.js 向量派生的 `smask-matte.pdf`；CMap/RGBA 向量 | 不是四份独立上游 PDF 原件，也没有覆盖广泛字体、色彩与图片编码 |
| `cases/p14-current.json` | A 构建 2749 项完整运行；B 优化后 132 项布局和 13 条 Chromium 定向结果 | 均为已记录结果。本次未重跑；本机未找到所指原始运行目录，不能称本轮复核通过 |
| `cases/c0-upstream-candidates.json` | 固定上游 revision、原件 hash、测试入口及候选范围 | 保留候选准备时的状态；后续执行另记 |
| `cases/c0-current.json` | 51 份固定候选；251 项登记核心与四格式 128 条浏览器流程 | `finalCompatibilityQualification` 记录当前构建及适用的共享 Renderer 复查。48 份正向通过、3 份控制按预期拒绝；C13 130 组、C17 28 组、C43 原始 30 组及重算后 32 组严格比较全部为 0/0。历史失败、参考身份与未支持边界分别保留 |
| `cases/p16-xlsx-originals.json` | P16 原件的编辑、清缓存重算及保存重开。按 SHA-256 去重并通过全部操作的原件登记于此。 | 全库逐件记录保留失败原因。零公式原件执行重算流程，公式缓存比对数为零。LibreOffice 转换派生件及独立引擎对照另记。 |
| `cases/p17-docx-originals.json` | 1,038 份 SHA-256 去重原件中，147 份通过独立布局核对，138 份完成生命周期。含 18 份表格、1 份浮动表和 1 份有三枚浮动图形的原件。 | 130 份真实编辑，8 份验证明确保护。整稿同字体 PDF 对照通过 322/655 组。生产工具及逐份资格按原件哈希登记。 |
| `cases/p18-pdf-originals.json` | 315 份固定 PDF 输入中，154 份新原件通过独立首屏、文字、源保存及适用的编辑与脱敏检查。60 份通过物理脱敏。 | 4 份历史对照及未通过文件单列。支持的拒绝需要核对保护原因与原字节。PDFium PNG 是附加对照。 |
| `cases/ledger.json` | 281 个唯一输入，48 份 C0 原件打开通过，3 份控制按预期拒绝 | 打开、视觉、编辑和重开按文件与运行分别记录。缺少运行关联的条目只登记输入身份 |
<!-- compatibility-evidence:end -->

历史复核把公开测试原件 `WithGIF.docx` 从 P3 拒绝记录迁移为独立视觉、编辑及重开证据。Chromium 核对 GIF 颜色与尺寸、正文输入、精确历史和重开。四份 CJK 原件分别核对天干、地支、繁体财务数字和繁体计数，并验证 18 pt 正文行框及单页 PDF。`cjklist34.docx` 另验证正文编辑、历史和重开。两份 `table-style-border` 原件分别核对右边线和底边颜色。

P16 的 ONLYOFFICE 六函数字面量为 160/160，Excelize `TestNumFmt` 为 666/4290，`TestAdjustFormula` 为 17/19。IronCalc 五份原件均完成缓存重算，有三份存在值差异。探针发现差异时以失败退出，原件资格按完整流程验证。 [P16 探针对照](../implemented/p16-xlsx-calculation-and-data-parity.md#已测探针基线)

P14 的 13 份文件实际为 **12 份上游原件 + 1 份派生 PDF**。2749 项是多层测试执行数，既不等于 2749 份真实文件，也不覆盖下列所有组合。A/B 和原始记录边界详见[测试说明](../../test-lab/cases/history/testing-p14.json)。

## 按格式维护的能力矩阵

下表“有限实现”指代码与合同已有支持，不表示本轮用新语料验证过。证据列只列直接相关的已有范围；缺证据按未知处理，不臆测通过或失败。

| 格式 / 输入族 | 打开、显示与语义 | 编辑、保存与输出 | 证据及主要缺口 | 后续 |
| --- | --- | --- | --- | --- |
| 共同：Transitional OOXML / 合法 PDF | 有界解析、Worker、Canvas 已接通 | 原子事务、历史和源保留已实现 | C0 首批打开已记录。缺整份复杂文档的系统抽样；解析、字体和首屏失败未分层统计 | [R3](../implemented/r3-retained-scene-and-quality-gates.md) / [P15](../implemented/p15-streaming-runtime-and-recovery.md) |
| 共同：字体与脚本 | TrueType、显式回退、BiDi/塑形有限实现 | 输出受嵌入许可与子集能力约束 | CFF/TTC、完整字形回退、彩色 emoji 等不足；CJK/RTL 组合缺广泛原件证据 | [P17](../implemented/p17-docx-layout-cjk-and-controls.md) / [P18](../implemented/p18-pdf-rendering-editing-and-conversion.md) / [P19](../implemented/p19-pptx-graphics-smartart-and-motion.md) |
| DOCX：正文、样式、节、页眉页脚、字段 | P10 分页和语义。P17 扩展嵌套域与四种修订视图 | 支持已列编辑及同布局 PDF | C0 裁剪和双栏原件通过。P17 逐件核对混合节、字段和页眉页脚，复杂组合仍有差异 | [P17](../implemented/p17-docx-layout-cjk-and-controls.md) |
| DOCX：浮动、嵌套表、文本框、绕排 | 支持多边形绕排、浮动表、嵌套续页及限定链接框 | 支持原生输入、精确历史和同布局 PDF。框链结构命令受保护 | 18 份完整生命周期核对表格几何，含 1 份浮动表。`tdf138782.docx` 的三枚浮动图形通过原件和改件的物理几何检查 | [P17](../implemented/p17-docx-layout-cjk-and-controls.md) |
| DOCX：图表、数学、审阅与嵌入对象 | 已列原生能力和受限预览 | 不是任意 OLE、公式对象或修订结构编辑 | 新建/小型用例不能证明外部文件的混合对象布局 | [P15](../implemented/p15-streaming-runtime-and-recovery.md) / [P17](../implemented/p17-docx-layout-cjk-and-controls.md) |
| XLSX：数值、样式、公式、引用 | 常用函数、依赖和已列规则 | P11 编辑/计算；P14 共享公式、删行更新 | C41 上游八次赋值、二十个依赖值、默认输入、精确历史、源保留和新 Worker 重开通过。缓存自动行已按五份独立原生对照重测；原件与修改后全部六页 Canvas/PDF 均为 0/0，固定 Noto 替代、页序、源保存及新 Worker 重开通过。函数族、外部引用及其他格式组合继续补齐 | [P16](../implemented/p16-xlsx-calculation-and-data-parity.md) |
| XLSX：图表、透视、规则、绘图与打印 | C43 十九张图表均已接通读取与缓存数据更新。显示沿选定 ONLYOFFICE 外观，复合饼图显示为普通饼图，保留拆分数据及属性。自动深度轴标题不可见，保留源文字、显式位置和布局留量。C44 原生条件格式与单元格度量已读取 | 跨表输入、精确历史、源保留与新 Worker 重开通过。已计算绑定数据可更新缓存；原生图表配置改写与未知扩展继续保护。C43 原件手工缓存、默认输入、显式重算及三轮缓存历史通过，104 个非随机结果匹配独立原生输出 | C43 按 100% 预览及导出 15 页。完整工作表 15 页 Canvas/PDF 均为 0/0，共 30/30，冻结参考保持。主折线、双轴折线、百分比及三维堆积面积、两张雷达、散点、圆形及普通饼图外观的复合饼图已有完整独立对照。三张曲面图与堆积条图的完整 Canvas/PDF 均为 0/0；透视柱图 Canvas/PDF 均为 0/0。气泡组件的完整工作区、原样重开及 62%/65% 整页打印对照通过。混合图修改控制、原生保存及独立重开通过，重算后全部可见页的 32 组完整 Canvas/PDF 均为 0/0。C44 原件/改后双表 PDF、四处 Canvas 单元格内部和独立重开共十组均为 0/0；整视口及其他文件未授予资格。[证据与边界](testing.md#当前兼容证据入口) | [P16](../implemented/p16-xlsx-calculation-and-data-parity.md) |
| XLSX：原生大纲透视表 | C45 的报表和字段可读取，网格显示灰底、粗体和边线 | 单行字段和单值刷新保留紧凑行标题、样式和已识别的扩展 | 汇总值独立核对。工作簿 100% 比例下，原件和刷新版各三页，12 组整页为 0/0。转换器自动适页参考单列 | [P15](../implemented/p15-streaming-runtime-and-recovery.md) / [P16](../implemented/p16-xlsx-calculation-and-data-parity.md) |
| XLSX：重合绘图锚点 | C46 的五个对象已读取，重合锚点图片保持隐藏 | 单元格输入与首列前插列通过。打印区域和五个锚点同步移动，Mac 元数据、精确历史及新 Worker 重开通过 | 相同字体及源 80% 缩放下，原件、单元格改后和插列后各两页，12 组整页 Canvas/PDF 对照均为 0/0 | [P15](../implemented/p15-streaming-runtime-and-recovery.md) / [P16](../implemented/p16-xlsx-calculation-and-data-parity.md) |
| PPTX：母版、版式、主题、占位符 | 有限继承、图文布局；C12 显示版式共享文字和源页脚，隐藏母版占位提示 | C12 副标题输入、精确历史及 SDK、LibreOffice 重开通过 | C12 两页原件和改后 Canvas/PDF 共八组整页均为 0/0，覆盖继承样式和上标；多母版/多版式整稿仍缺证据 | [P19](../implemented/p19-pptx-graphics-smartart-and-motion.md) |
| PPTX：文字、RTL、自动适配 | P14 适配、行距、字偶距已记录。C08 支持符号字体与 RTL 悬挂列表的正文和标记对齐 | C08 原生输入、精确历史、保存及 SDK、LibreOffice 重开通过。C11 首屏副标题编辑、精确历史和源保留通过 | C08 原件和改后 Canvas/PDF 四组整页均为 0/0。C11 两页原件和改后 Canvas、PDF 和外部重开十组均为 0/0。主题字体、嵌入字体、竖排、混合脚本与长文本组合待测 | [P19](../implemented/p19-pptx-graphics-smartart-and-motion.md) |
| PPTX：组、裁剪、自定义几何、填充/效果 | 已列形状、变换、渐变及有限 WMF 多边形/双色实现 | 已识别对象可编辑、静态输出。C13 的矩形 WMF 裁剪保留媒体及双色效果，精确历史和重开通过 | 独立 WMF 裁剪控制的 Canvas/PDF 均为 0/0。长尾记录和原色边缘，以及复杂组、图片填充、EMF、阴影等需按原件对照 | [P19](../implemented/p19-pptx-graphics-smartart-and-motion.md) |
| PPTX：表格、图表、SmartArt、OLE | 有限原生表格/图表；原生 SmartArt 可读独立文字框的 DrawingML 缓存与默认只读层级布局，简化图示另用形状组 | 原生 diagram 不是完整可编辑对象；未知对象保护 | 两份表格文字编辑流程通过；SmartArt 缓存的原件及背景编辑结果、Canvas/PDF 和保存重开已匹配独立参考；空缓存组织图的默认两层结构及背景编辑已通过独立对照；C13 第 7–14 页的九个缓存图已恢复，`hierarchy4` 已接通同组字号重算；显示、PDF、背景编辑、历史和新 Worker 重开通过，获批参考下的整页视觉通过；原生编辑和其他布局仍有缺口 | C0.2 / C0.3 / [P19](../implemented/p19-pptx-graphics-smartart-and-motion.md) |
| PPTX：动画、媒体、放映 | 已列时间线/媒体和 Chromium 编码范围；C09 读取版式的空媒体槽 | C09 填充 VP8 WebM 并保留占位符和分组限制；精确历史、新 Worker 重开及播放通过 | C09 原件和 ONLYOFFICE 重开改后文件共四组 Canvas/PDF 整页为 0/0；LibreOffice 26.8.1.1 另存会丢失占位符身份。完整动画和其他编码组合待测 | C0.3 / C0.5 / [P19](../implemented/p19-pptx-graphics-smartart-and-motion.md) |
| PDF：结构与页面 | 未加密 1.0–1.7 与 PDF 2.0 只读，受支持的密码加密只读。经典 xref、对象流、增量、页框和旋转 | 未加密 1.0–1.7 支持有限页面操作及对象图保存。受保护或有界恢复的 PDF 保留原字节 | P18 独立核对只读恢复、负向结构控制和 AESV2 派生输出。损坏或歧义结构按预算拒绝 | C0.1 / C0.5 / [P18](../implemented/p18-pdf-rendering-editing-and-conversion.md) |
| PDF：TrueType、编码、提取 | 有限嵌入 glyf、Identity-H、Identity-V、CMap/ActualText | 显示和 Unicode 完整性分开，竖排源正文改写和脱敏受保护 | PDF.js 竖排原件三页 Canvas 对 Poppler 均为 0/0。未知映射复制受保护 | C0.2 / [P18](../implemented/p18-pdf-rendering-editing-and-conversion.md) |
| PDF：Type3 字形程序 | 水平 FontMatrix 的 `d0/d1`，复用内容解释器 | 源重构、转换和脱敏仍保护 | 原件六个图形及旋转页视觉通过；缺可信 Unicode 仍标为不完整，图像遮罩等未支持 | C0.2 / [P18](../implemented/p18-pdf-rendering-editing-and-conversion.md) |
| PDF：Type1/CFF、竖排字体 | 受支持的二进制或十六进制 Type1、PFB、CFF1、OpenType CFF2 默认实例、Identity-V 与预定义 CJK CMap | 源文字重构、原生转换和脱敏按可逆编码及字形范围保护 | P18 独立核对 Type1、CFF2 和竖排。未知映射、多主字体与字体集合仍受保护 | C0.2 / [P18](../implemented/p18-pdf-rendering-editing-and-conversion.md) |
| PDF：色彩、编码、图案与透明 | 有界 CMYK ICC、Separation、DeviceN、函数与径向和网格着色、嵌套 Form 裁剪与 Luminosity 软遮罩 | 原格式保存保留原色彩数据。源对象重构沿各自能力范围 | P18 独立核对 CMYK LUT16、有限着色及遮罩像素。挖空、复杂组、叠印与额外滤镜变体仍受保护 | C0.2 / [P18](../implemented/p18-pdf-rendering-editing-and-conversion.md) |
| PDF：表单、批注与外观 | 支持已有 normal appearance、受支持的 NeedAppearances 控件及 FreeText、箭头和线性测量 | 同父跨页字段共享值并同步 AP 与选中状态。支持受保护关系之外的批注移动及样式编辑 | PDF.js 带值缺 AP 控件和双页字段控制通过填值、独立结构及重开检查。XFA、动作、复杂外观等继续保护 | C0.3 / [P18](../implemented/p18-pdf-rendering-editing-and-conversion.md) |
| PDF：源正文编辑、脱敏、转换 | 保持原字体资源的有界横排重排，双栏和三栏 DOCX、合并和对齐数值表 XLSX、源几何与层序 PPTX | 可隔离对象原子变更。派生 AESV2 另存及物理脱敏使用独立输出 | 154 份新上游原件通过分层验收，其中 60 份物理脱敏。不可隔离的资源与复杂关系继续保护。扫描页另需 OCR | C0.3 / [P18](../implemented/p18-pdf-rendering-editing-and-conversion.md) |
| 扩展格式：`.doc/.xls/.ppt`、Strict、加密、宏 | Strict XLSX 基础工作表、指定 Standard/Agile 配置的加密 DOCX 和已支持的密码加密 PDF 可只读显示及原样保存 | 混合关系命名空间拒绝；签名按现有合同拒绝或只读 | C47、C49、C50 及 Word 2010、2013 Agile 原件可只读查看。旧版 PPT 和损坏 PDF 仍拒绝。换文件失败后保留原文档 | C0.5 |
| 大文档、密集图片、超长表格 | 有预算与有限缓存 | 失败需保留会话和可恢复操作 | Node 局部提速不能证明浏览器启动、滚动或内存可用 | C0.5 / [P15](../implemented/p15-streaming-runtime-and-recovery.md) |

PDF 尾部的错误 `startxref` 偏移可用同一文件尾的完整经典交叉引用表恢复。C22 派生对照通过只读显示、原样保存与新 Worker 重开。C51 的文件头和 trailer 损坏，按预期拒绝。[测试说明](testing.md#当前兼容证据入口)

C43 圆环图的扇区路径、绘制顺序和标签顺序已与原生核对。独立同倍率工作区对照中，圆环图 93% 和 75%、普通饼图 93% 均为 0/0。圆环图的隔离 PDF 对正式参考为 0/0，普通饼图 PDF 对恢复原生底纹的候选为 0/0。获批独立工作区对照及原始工作表 30 组、重算后完整可见页 32 组均为 0/0。[测试说明](testing.md#当前兼容证据入口)

C43 的 LibreOffice 另存件可在首张工作表显示和打印条形复合饼图。第二张工作表可预览两张复合饼图、普通饼图、圆环图、两张雷达图、百分比面积图和两张气泡图，并报告其余 9 张图表的部件路径。源文件可原样保存。第二张工作表的绘图编辑与打印继续受保护。[测试说明](testing.md#当前兼容证据入口)

PDF V4/R4 的 AESV2 与 RC4 均可用密码只读打开。C50 原件及 AESV2 对照的整页笔画覆盖均为 0/0。原样保存、权限拒绝和新 Worker 重开通过。[测试说明](testing.md#当前兼容证据入口)

PPTX/PDF 的候选替换现区分容器、解析、字体和绘制失败。Chromium 用真实旧版 PPT 和损坏 PDF 核对容器和解析阶段，另模拟字体和画布失败。各次都清理候选并保留旧编辑器。[测试说明](testing.md#当前兼容证据入口)

C13 SmartArt 第 14 页的字号与空格混排行高已修正。整稿的 48 次导出及原样保存通过。获批完整独立参考下，原稿、改后及组件的 130 组严格比较均为 0/0；旧 78/96 与候选证据保留。[测试说明](testing.md#当前兼容证据入口)

### 本地 PDF 与 PPTX 打开

Chrome 开发示例打开当前语料的 4 份 PPTX，均可从首张跳到末张。Chrome 内的 SDK Worker 将最大一份约 152 MiB 的 PPTX 按区间打开，修改首页背景，保存后用新 Worker 重开，保留 56 张幻灯片和修改后的背景。独立 ZIP 读取检查覆盖跨段读取、损坏条目拒绝和未改资源保留。 [OOXML 区间读取](formats/shared.md#ooxml-按区间读取)

`04/` 目录内属于现有支持范围的 18 份文件均在 Chrome 打开。检查覆盖 14 份 PDF 的首屏和 4 份 PPTX 的首末页。

## 上游矩阵与可用语料

准备阶段读取固定 Git 对象。以下是指定目录下的**文件路径数量**，没有按内容去重，不是上游或 SDK 测试结果。后续 SDK 扫描只覆盖候选原件，结果另记。完整 revision 和本地目录在私有候选清单中。仅有 `.git` 的副本通过 `git show <revision>:<path>` 读取，不要求重新下载或切换参考工作树。

| 项目及固定测试入口 | 目录与可用文件 | 应复用的检查方式 |
| --- | --- | --- |
| [ONLYOFFICE core x2tTester](https://github.com/ONLYOFFICE/core/blob/3250a848ee4ef20c2fb8c38dc86350ec579124b8/Test/Applications/x2tTester/README.md) | `Test/`、`OOXML/`、`PdfFile/`：DOCX 1、XLSX 34、XLS 1；本次范围无 PPTX/PDF 文件 | 格式转出矩阵、逐文件报告、固定字体和超时；转出成功后仍需内容检查 |
| [ONLYOFFICE sdkjs 测试套件](https://github.com/ONLYOFFICE/sdkjs/tree/b2f0aa1d5ca8c82e827ff3af6577d8edf913a2e7/tests) | 本机 `references/onlyoffice/DesktopEditors/sdkjs/tests`（v9.3.1.11）：`cell/spreadsheet-calculation/formula-tests` 11 个文件 159,957 行、544 个 QUnit 块、60,539 条断言；另有 `NumFormatParse`、`conditionalFormattingTests`、`DataValidationTests`、`PivotTests`、`DynamicArraysTests`、`common/color-mods`、`ChartsDrawTest`，以及 `word/` 的 numbering、styles、revisions、document-calculation、math-ml、forms。浅克隆 `DocumentServer/sdkjs` 没有 `tests/` | AGPL-3.0：不复制代码，只在私有 `test-lab` 提取 `(公式, 输入, 期望)` 数据向量并记录来源行号；作为首选参考归 [P16](../implemented/p16-xlsx-calculation-and-data-parity.md#黄金向量来源) |
| [ONLYOFFICE-QA x2t-testing](https://github.com/ONLYOFFICE-QA/x2t-testing/blob/540e4308ce1fd4d7ea41220cc66b85fd03a74ae7/README.md) | 全树 DOCX 1、XLSX 2、PPTX 1，其中含错误扩展名输入；大语料走 S3 | 旧仓库已归档；后继 [wrapper](https://github.com/ONLYOFFICE-QA/x2ttester_wrapper/blob/master/readme.md)支持选择文件和格式，但字体库是私有的，不能宣称完整语料已可复现 |
| [LibreOffice Writer 测试说明](https://github.com/LibreOffice/core/blob/2821d29a87b28785d74fa64d975465e4c99d4416/sw/qa/extras/README) | `sw/qa`、`sd/qa`、`sc/qa`、`vcl/qa`、`filter/qa`：DOCX 2159、XLSX 396、PPTX 441、PDF 59；另 DOC 351、XLS 344、PPT 72 | 导入模型、布局 XML、导出 OOXML XPath、保存后重载；不能只搬文件、不搬对应断言 |
| [LibreOffice 函数自校验表与布局 dump](https://github.com/LibreOffice/core/tree/2821d29a87b28785d74fa64d975465e4c99d4416/sc/qa/unit/data/functions) | `sc/qa/unit/data/functions/<类别>/fods` 548 份（statistical 147、mathematical 79、financial 51、addin 49、spreadsheet 45、text 44、date_time 32 等）；`sw/qa/extras/layout/data` 468、`sw/qa/core/layout/data` 96、`sw/qa/core/text/data` 81 份 DOCX 配 `parseLayoutDump()` XPath 断言；`sd/qa/unit/data/pptx` 433、`chart2/qa/extras/data` xlsx 159 / docx 69 / pptx 41 | 函数表用固定 LibreOffice headless 转 XLSX 后由核心清缓存重算，对比汇总列；布局 dump 作为 DOCX 分页与浮动对象的独立几何黄金；MPL-2.0 随资产保留，归 [P16](../implemented/p16-xlsx-calculation-and-data-parity.md#黄金向量来源)、[P17](../implemented/p17-docx-layout-cjk-and-controls.md#p175-多生产工具与-libreoffice-布局-dump-黄金集) 和 [P19](../implemented/p19-pptx-graphics-smartart-and-motion.md#p195-放映讲义与整稿验收) |
| [Apache POI slideshow 测试](https://github.com/apache/poi/tree/ae62bb5116b9aee19ebd5834e3a82066132c9f7f/poi-ooxml/src/test/java/org/apache/poi/xslf) | `test-data/`：DOCX 181、XLSX 371、PPTX 103、PDF 1；另 DOC 175、XLS 420、PPT 146 | 完整示例、文本/对象读取、关系和写回；结构断言不代替 Office 布局参考 |
| [PDFium pixel runner](https://github.com/chromium/pdfium/blob/a84323421e94f484faca52dd9d027934eba42ab8/testing/tools/run_pixel_tests.py) | `testing/resources/`：PDF 301、`.in` 模板 508 | embedder API、像素参考与资源限制；`.in` 用上游生成器，不能算现成 PDF；[DEPS](https://github.com/chromium/pdfium/blob/a84323421e94f484faca52dd9d027934eba42ab8/DEPS)还指向独立 `pdfium_tests` corpus，本轮未导入。[P18](../implemented/p18-pdf-rendering-editing-and-conversion.md#黄金集与鲁棒性入口) |
| [PDF.js manifest](https://github.com/mozilla/pdf.js/blob/24de17e81b3357b30ffd710ec080be00d65ac98d/test/test_manifest.json) / [runner](https://github.com/mozilla/pdf.js/blob/24de17e81b3357b30ffd710ec080be00d65ac98d/test/test.mjs) | `test/pdfs/`：PDF 989、`.link` 460；manifest 1403 条：eq 1240、text 80、load 57、other 20、fbf 2、highlight 2、extract 2 | `eq` 比较参考图；`text` 检查文字层的栅格结果；`load` 不授予像素一致；同文件可多条，523 个 link 条目不等于 523 个已下载文件。[P18](../implemented/p18-pdf-rendering-editing-and-conversion.md#黄金集与鲁棒性入口) |
| [Collabora Cypress](https://github.com/CollaboraOnline/online.mirror/blob/033854ea356ba65dae6618297257366cddb05bdf/cypress_test/README) | `cypress_test/`、`test/`：DOCX 8、XLSX 5、PPTX 2、PDF 4，另有旧格式与大量 ODF | 文件打开后的输入、选择、剪贴板、保存与浏览器状态；本项目只取 Chromium 桌面所需流程 |
| [GenOffice PPTX fixtures](https://github.com/genspark-ai/genoffice/blob/5eab98adc8d0ebf6ecea687e42400a791ef58d64/packages/pptx-engine/tests/fixtures/README.md) | 全树 DOCX 39、XLSX 1、PPTX 3、PDF 3；PPTX 包中的两个示例由 python-pptx 生成，PDF 文件集中于 shell 错误/密码场景 | 功能与交互参考；不能把生成的小例子、测试名称或计划中的 golden 当成成熟跨格式兼容矩阵 |
| `references/IronCalc`（MIT / Apache-2.0） | `xlsx/tests/calc_tests/`（8 大函数目录 + 综合表）与 `xlsx/tests/*.xlsx` 共 50+ 份；`base/src/test/` 156 份测试 | 表格公式求值、错误传播、动态数组、定义名称与条件格式；可直接提取 `<v>` 缓存作为公式黄金预期（[P16](../implemented/p16-xlsx-calculation-and-data-parity.md#黄金向量来源)） |
| `references/calamine`（MIT） | `tests/` 下 70+ 份真实 issue 样本（含 XLSX、XLSM、XLSB、XLS、ODS） | 怪异 OOXML 容器、内联字符串/CDATA、非标命名空间前缀、绝对路径关系、多轴共享公式与 OOM 边界（[P15](../implemented/p15-streaming-runtime-and-recovery.md#p155-ooxml-容器与鲁棒性验收)、[P16](../implemented/p16-xlsx-calculation-and-data-parity.md)） |
| `references/Open-XML-SDK`（MIT） | `test/DocumentFormat.OpenXml.Tests.Assets/assets/TestFiles/` 下 70+ 份官方测试资产 | Office 2010–2016 复杂特性、Markup Compatibility（`mcdoc`/`mcppt`）、缺失 `calcChain`、SVG 与 1.5 MB 性能基准（[P15](../implemented/p15-streaming-runtime-and-recovery.md#p155-ooxml-容器与鲁棒性验收)） |
| `references/excelize`（BSD-3-Clause） | `numfmt_test.go`（443 KB）、`calc_test.go`（348 KB）、`adjust_test.go` 与 `test/*.xlsx` | 数字格式掩码表驱动向量、公式计算与行列增删引用平移断言（[P16](../implemented/p16-xlsx-calculation-and-data-parity.md#黄金向量来源)） |
| `references/office_oxide` & `references/anydoc`（MIT / Apache-2.0） | `office_oxide/tests/`（31 份集成/保真/预算测试）与 `anydoc/tests/` | 包完整性、分配预算拒绝、往返幂等性（Idempotence）与畸形输入恢复（[P15](../implemented/p15-streaming-runtime-and-recovery.md#p155-ooxml-容器与鲁棒性验收)） |
| `references/apache-tika`（Apache-2.0） | 本地 `.git` 对象库中的 `test-documents` 多生产工具样本 | 按生产工具（WPS、Google、Apple、POI 等）抽样验证容器与结构兼容（[P16](../implemented/p16-xlsx-calculation-and-data-parity.md)、[P17](../implemented/p17-docx-layout-cjk-and-controls.md)、[P18](../implemented/p18-pdf-rendering-editing-and-conversion.md)、[P19](../implemented/p19-pptx-graphics-smartart-and-motion.md)） |

本地 Univer 的两个 XLSX 位于剪贴板测试资产目录，主要服务粘贴行为，不是 Office 解析/导出的完整文件语料。BetterOffice 的文档所列本地目录在本次环境中不存在，未将其记为已审计输入来源；现有语料已足够启动修复。

### 首批可直接复用的原件

私有 `cases/c0-upstream-candidates.json` 选定 **51 个候选**：16 PPTX、20 PDF、7 DOCX、7 XLSX、1 PPT。当前登记 47 个正向候选和四个旧格式、加密或损坏控制项。C47 的 Strict XLSX 原件已从拒绝控制转为正向用例。原件共 4,357,619 字节，现已从本地固定 Git 对象复制到私有 `fixtures/upstream/c0/`，核对 SHA-256 并保留来源声明。准备阶段曾补取浅克隆缺少的 blob；未改动参考工作树。文件名不自动证明特征或合法性；清单保留选取主题和源测试位置，当前扫描结果另记。

48 个候选已定位到上游测试代码或 manifest。`nonembedded_type1_tounicode.pdf`、`shading_extend.pdf`、`form_two_pages.pdf` 尚未定位到直接上游测试条目。前两份已用固定 Poppler 建立独立预期并通过定向视觉；`form_two_pages.pdf` 的独立预期仍待准备。已有条目也需审阅具体断言，不直接导入上游 PASS。

| 候选组 | 代表原件 | 要回答的问题 |
| --- | --- | --- |
| 整份演示稿/继承 | POI `SampleShow.pptx`、`WithMaster.pptx`；LO `master-and-eleven-layouts.pptx` | 多页、母版、版式和文本是否同时可见，是否漏页漏对象 |
| 演示对象 | LO `group-rot.pptx`、`crop-to-shape.pptx`、`smartart-background-drawingml-fallback.pptx`、`ole-emf_min.pptx`；POI `customGeo.pptx`、两份 table-with-* | 变换、裁剪、主题表格与 fallback 是否正确；未知原对象是否保留 |
| 完整 PDF 与字体 | PDF.js `tracemonkey.pdf`、`pdfkit_compressed.pdf`、`ArabicCIDTrueType.pdf`、`cid_cff.pdf`、`simpletype3font.pdf` | 文件是否能打开，首/中/末页是否完整，显示和文字提取分别缺什么 |
| PDF 图像/颜色/合成 | PDF.js `cmykjpeg.pdf`、`jpx_smaskindata.pdf`、`jbig2_file_header.pdf`、`ccitt_EndOfBlock_false.pdf`、`transparency_group.pdf`、`tiling_patterns_variations.pdf` | 缺图、错色、透明组与图案造成的空白来自哪里 |
| PDF 外观/关系 | PDF.js `annotation-text-widget.pdf`、`annotation-choice-widget.pdf`、`annotation-line-without-appearance.pdf`、`form_two_pages.pdf`、`issue14023.pdf` | 阅读外观与编辑权限分开；共享字段保存后是否一致 |
| 文档与工作簿 | LO `090716_Studentische_Arbeit_VWS.docx`、`LinkedTextBoxes.docx`、`EmbeddedExcelChart.docx`；ONLYOFFICE `Formula_complex_dependencies.xlsx`、`NumberFormat.xlsx`、`chart_7_full_1.xlsx`；LO 规则/透视/锚点文件 | 完整文档、嵌入对象、计算与缓存、打印和保存是否一致 |
| 控制项 | POI `SampleSS.strict.xlsx`、`SampleShow.ppt`；LO `Encrypted_LO_Standard_abc.docx`；GenOffice 密码/损坏 PDF | 区分格式缺口、密码需求与非法输入；拒绝不能冲掉原会话 |

断言必须对应输入。例如 LO `testCropToShape` 检查形状类型及位图填充，`testBackgroundDrawingmlFallback` 检查背景覆盖范围和颜色，`testGroupsRotatedPosition` 检查保存后的坐标。它们可以作为结构依据，但不是当前 SDK 的整页像素 golden。Office 像素参考仍优先由固定 ONLYOFFICE 生成，LibreOffice 补充；PDF 采用固定 PDFium/Poppler，并保留 PDF.js 已有断言与差异。

### 公开补充来源

本轮已检查以下公开入口；尚未下载或赋予 SDK 通过状态。先用本地原件，出现明确缺口再引入。

| 来源 | 可补范围 | 使用边界 |
| --- | --- | --- |
| [Open Preservation format-corpus](https://github.com/openpreserve/format-corpus) | `office`、`office-examples`、`fully-featured-pdf` 等，补生产工具与格式版本 | README 声明除另有说明外 CC0；逐文件查元数据和例外；不是像素参考库 |
| [PDF Association pdf-corpora](https://github.com/pdf-association/pdf-corpora) | 查找 PDFium、PDF.js、其他公开 PDF 集 | 这是索引；链接公开不等于允许再分发，也不等于本机已有文件 |
| [veraPDF corpus](https://github.com/veraPDF/veraPDF-corpus) | PDF/A、PDF/UA 与部分 ISO 32000 条款的原子 pass/fail 输入 | CC BY 4.0；用于声明对应标准范围时，不能替代视觉或编辑兼容检查 |
| [SheetJS test_files](https://github.com/SheetJS/test_files) | 多生产工具 XLSX/XLS/ODS，含 POI、roo、ParseXLSX、LibreOffice 导出变体与损坏 CFB 等边界文件；另有 CC0 的 `enron_xls` | 根目录 Apache-2.0，外部来源文件许可不一且默认目标已排除来源不明者；逐文件核对后登记 |
| [PDF Association Stressful PDF Corpus](https://pdfa.org/stressful-pdf-corpus) | 35 个 issue tracker 的 32,500 份畸形 PDF（PDFBox 3,832、qpdf 111、pdfcpu 100 等） | 31 GB、未过滤、含恶意样本；只在隔离环境抽样用于预算与恢复检查，不入仓 |
| [Digital Corpora govdocs1](https://digitalcorpora.org/corpora/file-corpora/files/) | 近 100 万份可再分发政府文档，含 DOC/DOCX/XLS/PPT/PDF | 公共领域；下载链接曾报 403，先验证可达再抽样 |
| [openjpeg-data](https://github.com/uclouvain/openjpeg-data) 与 [jbig2dec UBC 位流](https://jbig2dec.com/tests/) | JPEG 2000 一致性（约 1 GB）与 JBIG2 UBC 位流 | 分别为 BSD 与 UBC 测试条款；补 C0 的 JPX/JBIG2 覆盖 |
| [unicode-org/text-rendering-tests](https://github.com/unicode-org/text-rendering-tests) | OpenType 塑形与渲染一致性用例，HarfBuzz 自动导入该套件 | Apache-2.0 与 OFL 字体；作为塑形与轮廓的独立黄金 |
| [ooxmlsdk-test-suite](https://docs.rs/crate/ooxmlsdk) | 5,477 份来自 POI、LibreOffice、Open-XML-SDK、Pandoc、ClosedXML 的容器往返语料索引 | 指向 Pandoc 与 ClosedXML 两个尚未使用的生产工具语料 |
| [python-docx 测试文件](https://github.com/python-openxml/python-docx/tree/master/tests/test_files)、python-pptx、openpyxl | 脚本生成器产出的 DOCX/PPTX/XLSX | MIT；补 [P16](../implemented/p16-xlsx-calculation-and-data-parity.md)、[P17](../implemented/p17-docx-layout-cjk-and-controls.md) 和 [P19](../implemented/p19-pptx-graphics-smartart-and-motion.md) 的脚本生成语料 |

不批量抓取 `.link`、不先镜像海量 corpus，也不扩建多浏览器验收。完整文件与定向回归原件搭配，按下一批缺口增加。
