# P16 XLSX 公式引擎、动态数组与数据兼容补齐

状态为 `implemented`。当前支持范围见 [XLSX 计算合同](../references/formats/xlsx-calculation.md)。

## 用户结果与范围

用户能在普通和专业工作簿中录入数组公式、更新依赖、分析数据并保存。独立工具重开后能读到公式、缓存、单元格显示和有效的工作表结构。工作簿缺少可用外部源时，提示该状态并保护原引用和允许保留的缓存。

## 代码归属与参考

`modules/formats/src/xlsx` 持有公式值、依赖图、作用域、溢出、格式与透视计算。`modules/bridge/src/xlsx` 公布结构化命令和结果。`packages/xlsx` 接通编辑、视口、错误提示和分析控件。宿主显式提供已允许的外部工作簿字节，核心检查身份与预算。

查看 `references/onlyoffice/DocumentServer/sdkjs/cell` 的编辑、重算、格式与原生引用，以及 `references/univer/packages/engine-formula` 的 OSS 公式引擎和依赖。LibreOffice 提供独立计算样本，GenOffice Sheets 提供 UI 操作参考。[ONLYOFFICE 计算实现](https://github.com/ONLYOFFICE/sdkjs/tree/b2f0aa1d5ca8c82e827ff3af6577d8edf913a2e7/cell) · [Univer 公式引擎](https://github.com/dream-num/univer/tree/d61608dace76b0db299c552eb3d1dccf0f8986dc/packages/engine-formula/src)

## P16.1 动态数组与溢出

- `FILTER`、`SORT`、`SORTBY`、`UNIQUE`、`SEQUENCE`、`XLOOKUP` 和 `INDEX` 可返回数组。核心跟踪锚格、范围、影子格与 `#` 引用，保存原生数组属性与逐格缓存。
- 私有白盒覆盖 `#SPILL!` 阻挡、`#CALC!` 空数组、范围变化、依赖顺序和行列调整。Chrome 验证网格保护、真实 Worker 重算与保存后的原生缓存。

## P16.2 词法作用域与高阶数组函数

- `LET` 和 `LAMBDA` 支持词法作用域、缺省参数、嵌套及受预算约束的递归。`MAP`、`REDUCE`、`SCAN`、`MAKEARRAY`、`BYROW` 和 `BYCOL` 共用数组值与依赖模型。
- 私有白盒检查遮蔽、嵌套调用、结果形状、参数错误、递归深度及保存重开。原生保存写入标准公式前缀与 LAMBDA 参数名。

## P16.3 三维、外部引用与模拟分析

- 三维聚合按标签顺序读取 `Sheet1:Sheet3!A1`。外部引用读取原缓存或宿主显式绑定的工作簿，原生部件保留。`calcPr` 保存迭代设置，未收敛分量提供诊断。
- Goal Seek 以隔离试算运行，成功时提交一项历史。Worker 分批接受 `AbortSignal`，默认 React 面板可取消未提交的试算。取消后保留原文档、选区和历史。

## P16.4 函数族、区域格式与格内富文本

- 增加数学、统计、财务、日期、文本、信息、查找及数组重组函数，读写受支持函数的 OOXML 前缀。区域格式处理常用日期名、货币标记、编号颜色和条件分节。
- 格内富文本可输入、选段格式化、IME 组合和结构剪贴板往返。编辑共享字符串格时仅该格转内联。独立检查含空索引、CDATA、多轴共享公式及受支持的表格引用。 [P15 容器验收](../p15-streaming-runtime-and-recovery.md#p155-ooxml-容器与鲁棒性验收)

## P16.5 透视、拆分视图与上游黄金集

- 原生透视计算字段支持新增与改写。按筛选后的源汇总求值，受支持的分组和共享缓存沿同一刷新与历史路径更新。普通多窗格拆分支持独立滚动、同表选择和分界线拖动，保存原生视图。
- 814 份 SHA-256 去重原件中，188 份通过普通输入、行列各自插删、精确历史、清缓存重算和保存重开。原件来自 IronCalc、Excelize、ONLYOFFICE Core、LibreOffice、Calamine、Apache POI 和 Apache Tika。85 份完整通过的原件有可比公式缓存，103 份执行了无可比缓存的重算流程。
- 首波严格运行完成 26/122。全库失败逐件保留，主要编辑保护涉及关系、扩展、自定义视图和透视定义。生产工具身份按独立证据登记，集合来源与生产工具分别记录。 [语料管理](../references/corpus.md)

### 黄金向量来源

1. **IronCalc 公式黄金测试集（MIT / Apache-2.0）**
   - 入口：`references/IronCalc/xlsx/tests/calc_tests/`（含 `DATE_AND_TIME`、`FINANCIAL`、`INFORMATION`、`LOGICAL`、`LOOKUP_AND_REFERENCE`、`MATH_AND_TRIGONOMETRY`、`STATISTICAL`、`TEXT` 八大目录及 `arithmetic.xlsx`、`defined_names.xlsx`、`range_operator.xlsx` 等）与 `references/IronCalc/base/src/test/`。
   - 方法：读取工作簿公式单元格，清除缓存后由 MoonBit `Session::recalculate` 重算，保存重开后与原文件缓存值 `<v>` 及错误码逐格比对。
2. **Excelize 数字格式与引用调整向量（BSD-3-Clause）**
   - 入口：`references/excelize/numfmt_test.go`（443 KB 格式掩码用例）、`calc_test.go`（348 KB 公式用例）、`adjust_test.go`（行列插删引用平移用例）及 `references/excelize/test/*.xlsx`。
   - 方法：提取表驱动测试中的 `(format_code, raw_value, expected_display)` 与引用偏移断言，转化为 `modules/formats/src/xlsx` 的 `wbtest` 向量。
3. **ONLYOFFICE Core 剩余专项工作簿**
   - 入口：`references/onlyoffice/DocumentServer/core/Test/Applications/AVSOfficeEWSEditorTest/AVSOfficeEWSEditorTest/TestFiles/`。
   - 纳入样本：`DeleteRowsComplex.xlsx`、`MergeWrongValueSetAsTopLeft.xlsx`、`MergedAreas.xlsx`、`NameRanges_simple.xlsx`、`ChartsSheets.xlsx`、`CSV_confuser.xlsx`、`DataOfVarTypes.xlsx`、`Fibonacci_chain.xlsx`、`Hyperlinks.xlsx`、`MathTwoArgs*Template.xlsx`（8 份双参数数学函数全组合表）及西里尔字母空格文件名样本，专项原件合计 20 余份。
4. **ONLYOFFICE sdkjs 公式与数字格式断言（AGPL-3.0，仅提取数据）**
   - 入口：`references/onlyoffice/DesktopEditors/sdkjs/tests/cell/spreadsheet-calculation/formula-tests/`（11 个文件、544 个 QUnit 块、60,539 条断言）与同目录 `NumFormatParse.js`、`conditionalFormattingTests.js`、`DataValidationTests.js`、`DynamicArraysTests.js`、`PivotTests.js`。
   - 方法：私有 `.mbtx` 脚本解析 `oParser.parse(...)`/`assert.strictEqual(...)` 对，产出 `(公式, 工作表输入, 期望值或错误码, 来源文件:行)` 向量，在私有 `test-lab` 保留提取后的数据及来源。先跑已实现函数族，按失败函数登记后续工作。
5. **LibreOffice 函数自校验表（MPL-2.0）**
   - 入口：`references/libreoffice-core` 的 `sc/qa/unit/data/functions/<类别>/fods`，548 份，固定 revision `2821d29a87b`，用 `git show` 读取。
   - 方法：用固定 LibreOffice headless 转为 XLSX，核心清缓存重算后对比第一张表的 TRUE/FALSE 汇总列；转换产物与原件 hash 一并登记。

### 已测探针基线

在 `test-lab/` 运行以下命令。探针按原断言报告差异，并在有差异或拒绝时以失败退出。基线对应原登记构建与输入，来源版本、哈希、断言行号和逐项结果由私有测试记录定位。

| 探针 | 登记基线 | P16 最终 |
| --- | --- | --- |
| `probe:c1-formula-scalars` | 159/160 | 160/160 |
| `probe:c1-excelize-adjust` | 17/19 | 17/19，退出 1 |
| `probe:c1-ironcalc-caches` | ROUND 120/137，其余四份拒绝 | arithmetic 59/59、逻辑 305/317、ABS 13/13、MOD/QUOTIENT 83/93、ROUND 122/137，退出 1 |
| `probe:c1-excelize-numfmt` | 188/4290 | 666/4290，退出 1 |

标量探针覆盖 ABS、INT、MOD、ROUND、ROUNDUP 和 ROUNDDOWN。引用调整的两条差异均在初始化写入阶段引用未创建的 `Sheet 1`。独立跨表专项覆盖实际存在的工作表。

IronCalc 的 12 条逻辑差异涉及直接文本参数，10 条 MOD/QUOTIENT 差异涉及近零与转换，15 条 ROUND 差异涉及范围或参数转换及一个末位结果。LibreOffice 26.8.1.1 的五份原件独立对照中，SDK 与原缓存匹配 84/84，Calc 导出与 SDK 匹配 71/84。固定 FODS 派生样本 4/6 的自校验格为 TRUE，XIRR 转换后为超出参数数量的调用，XLOOKUP 派生公式要求引用型区间端点。

### Excelize 数字显示残差

P16 最终探针精确匹配 666/4290，登记基线为 188/4290。原断言继续以 1 退出。下表按纯区域标记 `[$-十六进制 LCID]`、解析结果及掩码互斥统计。

| 3624 条差异的掩码类别 | 数量 | 占差异 |
| --- | ---: | ---: |
| 纯区域标记，解析成功 | 3104 | 85.65% |
| 纯区域标记，含 `aaa` 或 `aaaa` 且解析拒绝 | 416 | 11.48% |
| 纯区域标记，其他解析拒绝 | 40 | 1.10% |
| 无纯区域标记，14 条解析成功、50 条解析拒绝 | 64 | 1.77% |

去掉纯区域标记后，差异最多的前三个掩码为 `mmm dd yyyy  h:mm AM/PM`（918）、`mmmm dd yyyy  h:mm AM/PM`（659）及 `mmmmm dd yyyy  h:mm AM/PM`（522），共 2099 条，占 57.92%。阿尔巴尼亚语 `0x1C`／`0x41C` 的 `jan`、`janar`、`p.d.` 和阿尔萨斯方言 `0x84` 的 `Januar`、`vorm.` 在目前词表外，沿默认英语文化显示。解析成功的差异也含已有语言的简称及 AM/PM 文本。`aaa` 和 `aaaa` 的工作表日期用法限已支持的中日韩掩码。日历、纪元、`DBNum`、可选小数及多组数字占位仍有覆盖差异。

零填充 LCID、常用区域日期、前后缀货币和段首颜色条件组合有独立正向与保护控制。较早的 101 条匹配逐项记录中有一条显示变化。Excelize 对 `[$-111]MM/DD/YYYY` 期望原序列 `43528`，SDK 按 ONLYOFFICE 未知地区回退到默认文化，显示 `03/04/2019`。188 条历史匹配仅有汇总。 [Excelize 原向量](https://github.com/qax-os/excelize/blob/efb59188b3f56bbffdd614408ad85634292642db/numfmt_test.go#L83-L98) · [ONLYOFFICE 文化回退](https://github.com/ONLYOFFICE/sdkjs/blob/b2f0aa1d5ca8c82e827ff3af6577d8edf913a2e7/common/NumFormat.js#L2108-L2116)

### 探针之外的完成检查

最终 XLSX 白盒 744/744，P16 Chromium 专项 7/7。POI 拆分原件覆盖独立滚动、分界线、点击、原生保存重开和视图历史。该工作表的既有 `INDIRECT` 保护保留，可编辑拆分对照覆盖次窗格点击和公式栏提交。六份 LibreOffice 透视原件与一份 Calamine 共享缓存原件覆盖计算字段、分组及刷新。四个单格式 Wasm 均小于 16 MiB。 [文件兼容性矩阵](../references/compatibility.md) · [运行入口](../references/testing.md#当前兼容证据入口)
