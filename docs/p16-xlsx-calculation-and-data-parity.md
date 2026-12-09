# P16 XLSX 公式引擎、动态数组与数据兼容补齐

状态为 `planned`。已有公式、数字格式和引用探针覆盖下文所列的固定输入。当前支持范围见 [XLSX 计算合同](references/formats/xlsx-calculation.md)。

## 用户结果与范围

用户能在普通和专业工作簿中录入数组公式、更新依赖、分析数据并保存。独立工具重开后能读到公式、缓存、单元格显示和有效的工作表结构。工作簿缺少可用外部源时，提示该状态并保护原引用和允许保留的缓存。

## 代码归属与参考

`modules/formats/src/xlsx` 持有公式值、依赖图、作用域、溢出、格式与透视计算。`modules/bridge/src/xlsx` 公布结构化命令和结果。`packages/xlsx` 接通编辑、视口、错误提示和分析控件。宿主显式提供已允许的外部工作簿字节，核心检查身份与预算。

查看 `references/onlyoffice/DocumentServer/sdkjs/cell` 的编辑、重算、格式与原生引用，以及 `references/univer/packages/engine-formula` 的 OSS 公式引擎和依赖。LibreOffice 提供独立计算样本，GenOffice Sheets 提供 UI 操作参考。[ONLYOFFICE 计算实现](https://github.com/ONLYOFFICE/sdkjs/tree/b2f0aa1d5ca8c82e827ff3af6577d8edf913a2e7/cell) · [Univer 公式引擎](https://github.com/dream-num/univer/tree/d61608dace76b0db299c552eb3d1dccf0f8986dc/packages/engine-formula/src)

## P16.1 动态数组与溢出

- 让 `FILTER`、`SORT`、`SORTBY`、`UNIQUE`、`SEQUENCE` 和 `XLOOKUP`/`INDEX` 返回数组。跟踪锚格、溢出范围与 `#` 引用的依赖。
- 验证阻挡格触发 `#SPILL!`、空数组 `#CALC!`、溢出范围扩大和缩小，以及插删后依赖更新。覆盖打开、重算、历史、缓存写出和独立重开。

## P16.2 词法作用域与高阶数组函数

- 支持 `LET`、`LAMBDA` 的参数绑定、作用域和函数调用。接通 `MAP`、`REDUCE`、`SCAN`、`MAKEARRAY`、`BYROW` 和 `BYCOL`。
- 用独立向量检查同名变量遮蔽、嵌套调用、非矩形结果、参数错误、迭代深度与预算。修改输入后验证增量重算和 OOXML 公式往返。

## P16.3 三维、外部引用与模拟分析

- 支持 `Sheet1:Sheet3!A1`、跨工作簿引用和有界循环迭代。单变量求解（Goal Seek）将成功试算作为一笔事务提交。
- 对照增删、重排以及重命名工作表后的区间。检查外链缺失、受保护、无授权和失效的安全处理。验证迭代收敛、不收敛、取消和撤销。

## P16.4 函数族、区域格式与格内富文本

- 按语料扩展高频数学、统计、财务、日期和文本函数。处理 `[$-...]` 区域数字格式掩码和格内富文本输入。
- 检查边界值、文本转换、错误传播、日期序列、不同区域显示与保存。测试输入法组合段与独立格式片段往返，保留 Calamine 的共享字符串、CDATA、共享公式及表格引用向量。[P15 容器验收](p15-streaming-runtime-and-recovery.md#p155-ooxml-容器与鲁棒性验收)

## P16.5 透视、拆分视图与上游黄金集

- 支持原生透视表计算字段，与筛选、已有聚合、重算和缓存刷新共同验证。独立多窗格拆分保持各窗格滚动位置、同一工作表选区和编辑结果。
- 从真实工作簿验证普通单元格输入、插删、重算、撤销、保存重开与外部工具可读性。首批不少于 100 份去重的 XLSX 上游原件。向量与派生转换产物单独登记。
- 按生产工具补 WPS、Google Sheets、Apple Numbers、LibreOffice、Apache POI、openpyxl 和 SheetJS `test_files`。用 `references/apache-tika` 的 `test-documents`、Open Preservation 语料及固定导出复核来源。[语料管理](references/corpus.md)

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

`bun run probe:c1-formula-scalars` 提取并比较首批 ONLYOFFICE 字面量断言。160 条覆盖 ABS、INT、MOD、ROUND、ROUNDUP 和 ROUNDDOWN，159 条精确匹配。

唯一差异是 `ROUND(9.99999999999999E+307, 0)`。ONLYOFFICE 断言期望 `1e308`，LibreOffice 26.8.1.1 与受测构建均保留输入值。保留现有行为和原断言。本批只比较六种函数的字面量断言。

`bun run probe:c1-ironcalc-caches` 比较五份原版工作簿。探针移除公式缓存，再用 SDK 重算、保存并重开，逐格比较原缓存。三份原件因函数参数数量触发重算保护。`ROUND.xlsx` 的 137 个缓存中有 122 个精确匹配。剩余 15 个差异包括 14 个范围或参数转换结果，以及一个 `ROUNDUP` 末位差异。

支持 `_xlfn.XOR` 后，`AND_OR_XOR.xlsx` 可以重算并重开。317 个缓存中有 305 个精确匹配。其余 12 个差异都涉及 `AND`、`OR` 或 `XOR` 的直接文本参数。IronCalc 转换或忽略这些参数，SDK 返回 `#VALUE!`。范围内的文本和空白按 Excel 文档忽略，奇数个真值返回 TRUE。[Excel XOR](https://support.microsoft.com/en-us/excel/functions/xor-function)

修复 `ROUND` 半值判断后，两格从 `0.0062` 改为匹配原缓存的 `0.0063`。LibreOffice 26.8.1.1 对照覆盖正负半值和略低于半值的输入。

`bun run probe:c1-excelize-numfmt` 比较 `TestNumFmt` 首张表的 4,290 条数字显示断言。探针保留三条非数值输入的原断言，单独登记。英文星期和月份首字母、尾逗号缩放、累计时长和部分中日韩日期格式依次将精确匹配从 101 增至 135、143、154 和 188。每次新增都保持了既有匹配。剩余 4,102 条差异中，4,042 条格式含 `[$-` 区域标记。台湾和日语的部分月份名称按 ONLYOFFICE 区域表显示，与 Excelize 断言不同。

`bun run probe:c1-excelize-adjust` 比较 `TestAdjustFormula` 中 19 条普通公式的行列插删断言。17 条在编辑后和保存重开后都精确匹配，涵盖混合引用、单格引用、矩形范围、整行与整列。另两条在写入时触发 `invalid-address`，原用例引用了未创建的工作表 `Sheet 1`。本批未比较数组、共享公式或链式范围。

### 探针之外的完成检查

按来源记录公式、错误码与原片段，保留独立预期。按实际操作登记资格。数字显示、公式重算、打开、编辑及保存重开各自记录。先用黄金向量覆盖函数和格式边界，再用原件验证整本工作簿及多生产工具差异。[文件兼容性矩阵](references/compatibility.md)
