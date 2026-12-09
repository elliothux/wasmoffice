# P17 DOCX 专业版式、CJK 排版、复杂表格绕排与内容控件

状态为 `planned`。阶段基于 [P10](implemented/p10-docx-core.md) 与 [P14](implemented/p14-compatibility-performance.md) 的分页、原生编辑、保存和同布局输出。

## 用户结果与范围

- 用户可打开含 CJK、嵌套表、浮动图片与模板控件的专业文档，并核对正文、表格与对象的分页几何。
- 用户可输入文字、填写控件和编辑支持的浮动对象及表格。保存重开后保留其他部件，整稿 PDF 沿用编辑器布局。
- 对受保护的结构保留源和可用内容。编辑器说明涉及的对象和保护原因，其余操作按核心既有规则继续。

## 代码归属与参考

`modules/layout` 持有行内断行、字形、分页、栏位与绕排几何。`modules/formats/src/docx` 持有节、表格、锚点、控件、域、修订及原包持久化。`packages/docx` 接通输入法、命令、选择和控件 UI，Worker 复用布局场景。页级按需资源沿用 [P15](p15-streaming-runtime-and-recovery.md#p152-docx-与-xlsx-按需读取和-ooxml-流式保存)。

Office 行为优先对照 `references/onlyoffice/DocumentServer/sdkjs/word`，使用 `references/libreoffice-core` 的独立布局数据。`references/genoffice/apps/docs` 提供输入、分页和属性控件交互参考。[ONLYOFFICE Word](https://github.com/ONLYOFFICE/sdkjs/tree/b2f0aa1d5ca8c82e827ff3af6577d8edf913a2e7/word) · [GenOffice Docs 操作入口](https://github.com/genspark-ai/genoffice/blob/5eab98adc8d0ebf6ecea687e42400a791ef58d64/apps/docs/src/renderer/components/Ribbon.tsx)

## P17.1 CJK 排版与页面细节

- 支持行首行尾禁则（Kinsoku）、中西文自动间距、全角标点挤压、中文字号初号至八号的 pt 映射。
- 将稿纸字符网格、节级行号和首字下沉接入共享布局。分别验证节属性、跨页续排、缩放下光标与选区、竖排文本框及原生 PDF 输出。
- 用固定 CJK 与 Latin 字体测试中日韩混排、缺字回退、全角标点、列表编号、竖排及中英混排；核对字形位置、断行、中文字号和保存后原属性。

## P17.2 复杂表格布局与编辑

- 让嵌套表跨页断行并继续排版，保留合并单元格、重复表头和行高保护。绘制并写回斜线表头。
- 扩展完整表格条件样式和单元格公式求值。在核心检查单元格引用、值和错误反馈，编辑后同步布局。
- 验证跨页表头、续排位置、列宽和边框。对照独立表格几何及计算结果，检查修改、撤销、重开和整份 PDF。

## P17.3 多边形绕排、锚点与链接文本框

- 解析 `wrapTight` 和 `wrapThrough` 轮廓。根据边界计算行段可用宽度，对跨栏、跨页的锚点做避让。
- 接通链接文本框的正文光标、输入和溢出传递。文字编辑须保有框链身份及原关系。
- 对凹轮廓、变换、重叠锚点、异纸型分节与相邻表格核对几何。编辑文本后检查上下游框、历史、原部件及独立重开。

## P17.4 内容控件、复杂域与修订视图

- 支持结构化文档标签（SDT）的纯文本、富文本、下拉列表、日期选择及复选框读写和编辑。校验锁定或有绑定的内容控件，保留未改数据关系。
- 识别嵌套复杂域和范围边界。切换修订显示视图时保持修订身份和选区含义。
- 验证中文与混合脚本控件填写和保存、嵌套域更新、受保护区域拒绝、不同修订显示下的分页和导出。

## P17.5 多生产工具与 LibreOffice 布局 dump 黄金集

从 `references/apache-tika` 经 `git show` 读取 `test-documents`，复用 `openpreserve/format-corpus`、`python-docx` 测试文件及固定生产工具导出。覆盖 WPS Office、Google Docs、Apple Pages、LibreOffice、Apache POI 和脚本写入。登记工具身份并逐层检查打开、显示、编辑和外部工具重开。内容控件和 Office 变体利用 [P15 容器语料](p15-streaming-runtime-and-recovery.md#p155-ooxml-容器与鲁棒性验收)。[Open Preservation 语料](https://github.com/openpreserve/format-corpus) · [python-docx 测试资产](https://github.com/python-openxml/python-docx/tree/master/tests/test_files)

| LibreOffice 原件目录 | 原件数 | 独立预期 |
| --- | --- | --- |
| `sw/qa/extras/layout/data` | 468 | `sw/qa/extras/layout/layout*.cxx` 分页与异构版面 |
| `sw/qa/core/layout/data` | 96 | `sw/qa/core/layout/*.cxx` 框、浮动与表格几何 |
| `sw/qa/core/text/data` | 81 | 段落、行框、字符换行和文本组合 |

从 `references/libreoffice-core` 用 `git show 2821d29a87b:<path>` 读取，共 645 份 DOCX。提取 `parseLayoutDump()` 的 `(文档, XPath, 期望值)`，登记原件哈希和断言来源行。将页、段、行和框映射到核心 `regions`、`semantics` 与绘制坐标，按 twip 与 pt 换算并沿用现有冻结参考容差。[LibreOffice 布局测试](https://github.com/LibreOffice/core/tree/2821d29a87b28785d74fa64d975465e4c99d4416/sw/qa/extras/layout)

首批不少于 100 份 DOCX 通过布局断言，覆盖页数、行数、表格几何和浮动对象位置。失败按特征归档，保留原断言。对支持修改的样本另做历史、源保留、保存重开与同字体整稿 PDF 检查。[语料管理](references/corpus.md)
