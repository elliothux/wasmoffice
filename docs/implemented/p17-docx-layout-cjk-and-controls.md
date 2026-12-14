# P17 DOCX 专业版式、CJK 排版、复杂表格绕排与内容控件

状态为 `implemented`。阶段基于 [P10](p10-docx-core.md) 和 [P14](p14-compatibility-performance.md) 的原生编辑、分页、精确历史及输出。

MoonBit 持有源属性、分页、原生事务和精确历史。Web SDK 接通控件、选择和输入法。Canvas 与 PDF 复用原生页面几何。Office 布局优先对照 ONLYOFFICE 实现，并用 LibreOffice 原件和独立输出核对。

## P17.1 CJK 排版与页面细节

支持混合脚本禁则、标点压缩、中西文间距、中文字号、字符及行网格、节级行号、竖排和首字下沉。文字编辑、选择和 PDF 使用同一份字形与页面几何。范围及源属性见 [DOCX 页面](../references/formats/docx-pages.md) 和 [DOCX 输出](../references/formats/docx-output.md)。

## P17.2 复杂表格布局与编辑

嵌套表可续页，沿用重复表头、合并格、行高和条件样式。支持斜线边框与常用单元格公式，默认表格面板可编辑原生简单公式域。普通浮动表读取 `w:tblpPr` 定位与间距，正文可绕排，表格可续页。格内输入、撤销重做和保存保留位置属性。支持范围见 [DOCX 表格](../references/formats/docx-tables.md)。

## P17.3 多边形绕排、锚点与链接文本框

紧密和穿越绕排读取多边形轮廓，并按可用行段排字。支持跨栏、跨页的锚点避让。限定原生链接矩形文本框支持跨框选区、原生输入和溢出接续，保存保留框链身份。主题图形保留受支持的填充、描边及字形属性。复杂效果、更多定位基准及编辑框链结构仍有保护。支持范围见 [DOCX 内容](../references/formats/docx-content.md)。

## P17.4 内容控件、复杂域与修订视图

读取及填写受支持的行内、块级文本、富文本、下拉、组合框、日期和复选框。内容和包装锁按源生效。原生输入、组合输入、占位替换及 customXml 文本叶子绑定沿用原生事务和精确历史。保留未知关系与源部件。

嵌套复杂域按故事范围识别配对，已知指令按依赖求值，未知结构保留。四种修订视图与选区、命中、分页、Canvas 和 PDF 共用投影。控件和字段边界见 [DOCX 内容](../references/formats/docx-content.md) 及 [DOCX 页面](../references/formats/docx-pages.md)。

## P17.5 多生产工具与 LibreOffice 布局 dump 黄金集

在 1,038 份 SHA-256 去重上游原件中，147 份通过独立布局核对，138 份通过完整生命周期。130 份执行真实编辑、精确撤销重做、未改部件保留、SDK 重开及同字体整稿 PDF。Writer 独立打开了这些原件和保存件。另有 8 份验证了原有保护。完整生命周期中 18 份通过表格几何核对，含 1 份浮动表。`tdf138782.docx` 的三枚浮动图形在原件和编辑件中均通过物理页坐标核对，最大差 12 twips。

布局来自冻结的 `parseLayoutDump()` 断言及 LibreOffice Writer 26.8.1.1 的独立物理页输出。同字体 PDF 使用 Poppler 26.12.0 核对页、嵌入字体、文本顺序和行框。整稿对照通过 322 组，含 169 份原件 PDF 和 153 份编辑件 PDF。原件与改件各自保留哈希。原始断言、阈值、每份限定结果及生产工具身份见 [语料管理](../references/corpus.md) 和私有 `test-lab/cases/p17-docx-originals.json`。

原件来源涵盖 Microsoft Word、LibreOffice、WPS Office、Google Docs、python-docx 和 Apache POI。文件进入语料或通过部分检查只记录到相应层级。Apple Pages 的生产工具身份尚无可验证原件。
