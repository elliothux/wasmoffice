const worksheetMessages: Readonly<Record<string, string>> = {
  "Cell is part of a dynamic array spill": "此单元格属于动态数组溢出区域",
  "Goal Seek did not converge": "单变量求解未收敛",
  "Goal Seek input must be a number or blank": "可变单元格须为数字或空白",
  "Goal Seek target formula must return a finite number":
    "目标公式须返回有限数值",
  "Goal Seek requires a formula cell and a separate editable input cell":
    "请选择公式单元格及另一个可编辑的可变单元格",
  "Retained conditional rule markup is protected":
    "此规则包含需要保留的原始标记，无法修改",
  "Extended conditional rule markup is protected":
    "此扩展规则使用暂不支持编辑的格式",
  "Conditional query exceeds text budget": "条件格式规则的文字总量超过限制",
  "Invalid color scale stop": "颜色节点需要六位十六进制颜色值",
  "Invalid color scale threshold": "颜色阈值无效，请检查数值和百分比范围",
  "Invalid data bar settings": "请检查数据条的颜色、最短长度和最长长度",
  "Missing conditional formula": "请输入条件格式公式",
  "Invalid conditional format formulas": "条件格式公式无效",
  "Conditional rule no longer exists": "条件格式规则已不存在",
  "Duplicate pane element": "同一工作表视图包含重复的窗格定义",
  "Duplicate sheetViews element": "工作表包含重复的视图设置",
  "Duplicate primary worksheet view": "工作表包含重复的主视图",
  "Invalid frozen row or column count": "冻结的行数或列数无效",
  "Invalid worksheet view flag: showGridLines": "工作表的网格线显示设置无效",
  "Invalid worksheet view flag: showRowColHeaders":
    "工作表的行列标题显示设置无效",
  "Invalid worksheet view flag: rightToLeft": "工作表的从右向左显示设置无效",
  "Invalid worksheet view flag: showFormulas": "工作表的公式显示设置无效",
  "Unknown view metadata requires pane editing support":
    "此工作表包含暂不支持修改的视图设置",
  "Worksheet view requires an unprotected normal view":
    "请在未受保护的普通视图中修改工作表视图设置",
  "Split panes are displayed in a single worksheet view":
    "此工作表的拆分窗格以单窗格显示，原有拆分设置会保留",
  "Unsupported worksheet pane state": "暂不支持此工作表的窗格类型",
  "Workbook windows are protected": "工作簿窗口受保护，无法修改视图设置",
  "Strict XLSX is read-only": "此工作簿采用严格格式，只能查看",
  "Duplicate sort condition":
    "此排序条件已存在。请选择其他行、列、排序依据、颜色或图标。",
  "Invalid sort settings": "排序设置无效",
  "Invalid sort key": "请输入有效的排序行号或列号",
  "Invalid sort kind": "请选择有效的排序依据",
  "Unexpected sort icon": "只有按图标排序时才能指定图标",
  "Invalid icon sort key": "请选择有效的排序图标",
  "Unexpected sort color": "按值排序时不能指定颜色",
  "Invalid color sort key": "请选择有效的排序颜色",
  "Invalid custom sort list": "自定义排序列表无效，最多可包含 4096 项",
  "Invalid custom sort label":
    "自定义排序列表应每行填写一项，各项不能留空、重复或包含逗号",
  "Sort conditions must be distinct and stay within the selected range":
    "排序条件须互不重复，排序行或列须在选区内",
  "Sorting exceeds 4096 cells": "一次最多可对 4096 个单元格排序",
  "Sorting requires 1 to 16 keys": "请选择 1 至 16 个排序条件",
  "Tables sort whole data rows within a single table":
    "请选择一个表格中的完整数据行进行排序",
  "Protected worksheet": "工作表已受保护",
  "Table or worksheet is protected": "表或工作表已受保护",
  "Table connections or extensions require support":
    "此表包含暂不支持编辑的数据连接或扩展",
  "Table resource relationships require support":
    "此表包含暂不支持编辑的资源引用",
  "Table differential styles or metadata require rendering support":
    "此表包含暂不支持渲染的差异格式或元数据",
  "Filter catalog exceeds text budget": "筛选值目录的文本总量超出限制",
  "Filter key exceeds normalization budget": "筛选值的文本规范化超出处理限制",
  "Filtering requires current formula values": "请先重新计算筛选范围内的公式",
  "Filters require a header and at most 4096 cells and 256 columns":
    "筛选范围须包含标题和数据，最多支持 4096 个单元格及 256 列",
  "Opaque filter source is protected":
    "原有筛选条件包含需要保留的标记，无法编辑",
  "Unknown filter metadata is protected": "筛选条件包含暂不支持编辑的属性",
  "Unknown filter content is protected": "筛选条件包含暂不支持编辑的内容",
  "Unknown filter values are protected": "筛选值包含暂不支持编辑的内容",
  "Unknown filter entry is protected": "筛选值列表包含暂不支持编辑的条目",
  "Filter value is missing": "筛选条件缺少值",
  "Too many filter values": "筛选条件最多可包含 4096 个值",
  "Invalid filter values or text budget": "筛选值无效或超出文本限制",
  "Invalid or duplicate source filter column": "原有筛选列无效或重复",
  "This filter kind requires evaluation support": "暂不支持计算此类筛选条件",
  "This dynamic filter requires evaluation support":
    "暂不支持计算此类动态筛选条件",
  "Extended icon filter is protected": "扩展图标筛选条件受保护",
  "Extended color filter is protected": "扩展颜色筛选条件受保护",
  "Extended rank filter is protected": "扩展排名筛选条件受保护",
  "Invalid rank filter cache": "原有排名筛选的缓存值无效",
  "Invalid dynamic filter cache": "原有动态筛选的缓存值无效",
  "Invalid relative date filter cache": "原有相对日期筛选的缓存范围无效",
  "Incomplete relative date filter cache": "原有相对日期筛选的缓存范围不完整",
  "Invalid custom filter count": "自定义筛选须包含一到两个条件",
  "Unknown custom filter content": "自定义筛选包含暂不支持编辑的内容",
  "Custom filter value is missing": "自定义筛选条件缺少值",
  "Unknown filter extensions are protected": "此筛选扩展受保护",
  "Unknown filter visibility metadata is protected":
    "原有筛选的行可见性设置受保护",
  "Filter visibility metadata no longer matches source rows":
    "原有筛选的可见性设置与工作表行不一致",
  "Combined filter visibility no longer matches source rows":
    "多组筛选的可见性设置与工作表行不一致",
  "Sort state is outside its filter range": "原有排序范围超出筛选范围",
  "Table filtering requires a header and data": "表筛选需要标题和至少一行数据",
  "Table filter range must include its header and data without totals":
    "表筛选范围须包含标题和数据行，并排除总计行",
  "Table sort state is outside its data range": "表排序设置超出数据范围",
  "Unknown table part metadata requires rendering support":
    "此表包含暂不支持渲染的元数据",
  "Table definitions require calculation support": "此表定义需要计算支持",
  "Table headers, totals or calculated columns require a table command":
    "请通过表格命令修改标题、总计或计算列",
  "Unknown table style": "无法识别此表样式",
  "Invalid custom table style name": "自定义表样式名称无效",
  "Invalid or duplicate custom table style name": "自定义表样式名称无效或重复",
  "Table style name is already in use": "此表样式名称已被使用",
  "Custom table style no longer exists": "此自定义表样式已不存在",
  "Custom table styles exceed 256": "最多可保留 256 个自定义表样式",
  "Custom table styles support at most 13 regions":
    "自定义表样式最多可包含 13 个区域",
  "Invalid or repeated custom table style region": "自定义表样式区域无效或重复",
  "Invalid custom table style element count": "自定义表样式的区域数量无效",
  "Unsupported custom table style element": "暂不支持此自定义表样式区域",
  "Unexpected custom table style text": "自定义表样式包含不支持的文字",
  "Pivot-only style cannot format a table":
    "数据透视表专用样式无法用于结构化表",
  "Custom table style differential format is missing":
    "缺少此自定义表样式引用的差异格式",
  "Custom table style source annotations are protected":
    "此自定义表样式含有需要保留的原始注释",
  "Default pivot style requires pivot style editing":
    "请在数据透视表样式设置中修改默认样式",
  "Deleting requires a custom table style": "请选择要删除的自定义表样式",
  "Deleted style cannot replace itself": "请选择其他样式作为替代",
  "Replacement table style is unknown": "无法识别所选替换样式",
  "Custom table styles exceed history budget":
    "自定义表样式更改超出撤销历史容量",
  "Duplicate conditional font property": "差异格式包含重复的字体属性",
  "Unsupported conditional patterned fill": "暂不支持此差异格式的图案填充",
  "Unsupported conditional diagonal border": "暂不支持此差异格式的斜线边框",
  "Conditional border color without a style is unsupported":
    "差异格式的边框指定了颜色，但缺少边框样式",
  "Unsupported conditional border style": "暂不支持此差异格式的边框样式",
  "Unsupported conditional inner border": "暂不支持此差异格式的内部边框",
  "Workbook resource references require renaming support":
    "工作簿包含暂不支持更新的资源引用",
  "Worksheet resource references require renaming support":
    "工作表包含暂不支持更新的资源引用",
  "Worksheet content requires reference-aware renaming":
    "工作表包含暂不支持更新引用的内容",
  "Worksheet extensions require reference-aware renaming":
    "工作表扩展包含暂不支持更新的引用",
  "Workbook extensions or custom views require sheet structure support":
    "工作簿扩展或自定义视图限制了此项编辑",
  "Three-dimensional name references require sheet structure support":
    "工作簿包含暂不支持更新的三维名称引用",
  "Formula groups require renaming support":
    "工作表包含暂不支持更新引用的公式组",
  "Measure worksheet picture anchors with an explicit font profile before structural editing":
    "请先使用明确的字体配置测量工作表图片锚点，再编辑结构",
  "Table sorting requires data rows": "表格至少需要一行数据才能排序",
  "Merged cells require sorting geometry support":
    "暂不支持对含合并单元格的区域排序",
  "Sort keys require current formula results": "请先重新计算排序条件所用的公式",
  "Invalid or conflicting color sort settings": "颜色排序设置无效或存在冲突",
  "Invalid or conflicting icon sort settings": "图标排序设置无效或存在冲突",
  "Value sort keys cannot specify a color": "按值排序时不能指定颜色",
  "Only icon sort keys can specify an icon": "只有按图标排序时才能指定图标",
  "Custom sort lists support at most 4096 labels":
    "自定义排序列表最多可包含 4096 项",
  "Custom sort labels must be distinct nonempty text without commas or line breaks and fit 32767 units":
    "自定义排序项须为互不重复的非空文本，不能含逗号或换行，列表总长不能超过 32767 个 UTF-16 编码单元",
  "Stored sort lists exceed text budget": "已保存的排序列表超出文本长度限制",
  "Encoded custom sort lists exceed text budget":
    "自定义排序列表编码后超出文本长度限制",
  "Custom sort keys exceed case mapping budget":
    "排序条件的大小写转换超出处理限制",
  "Custom sort labels exceed case mapping budget":
    "自定义排序项的大小写转换超出处理限制",
  "Normalized sort key exceeds text budget":
    "规范化后的排序条件超出文本长度限制",
  "Sorted cell source exceeds budget": "排序涉及的单元格数据超出处理限制",
  "Color sort style reference is missing": "找不到颜色排序引用的样式",
  "Color sort styles are missing": "工作簿缺少颜色排序所需的样式",
  "Missing color sort style": "缺少颜色排序所需的样式",
  "Invalid or duplicate sort key references": "排序条件的引用无效或重复",
  "Invalid sort key value": "排序条件值无效",
  "Duplicate sort states are protected": "工作表包含重复的排序设置，无法修改",
  "Sort states support at most 64 value keys":
    "已保存的排序设置最多支持 64 个值排序条件",
  "Opaque formula markup requires sorting support":
    "所选区域包含暂不支持排序的公式格式",
  "Unknown cell metadata requires sorting ownership support":
    "所选单元格包含暂不支持排序的元数据",
  "Unknown or conflicting sort properties": "排序属性无法识别或存在冲突",
  "Unknown sort conditions are protected": "所选区域包含暂不支持修改的排序条件",
  "Unknown sort metadata is protected": "所选区域包含暂不支持修改的排序元数据",
  "Worksheet relationships require sorting ownership support":
    "工作表包含暂不支持排序的资源引用",
  "Worksheet resources require sorting ownership support":
    "工作表包含暂不支持排序的资源",
  "Overlapping sorted cell source changes": "排序会产生相互重叠的单元格修改",
  "Cell text is invalid or exceeds 32767 UTF-16 units":
    "单元格文本无效，或超过 32767 个 UTF-16 编码单元",
  "Cell string exceeds budget": "单元格字符串超过 32767 个 UTF-16 编码单元",
  "Cell text layout exceeds budget": "单元格文本布局超出资源限制",
  "Worksheet effects require automatic fitting support":
    "工作表包含暂不支持自动调整行高或列宽的效果",
  "Automatic fitting exceeds 4096 axes": "一次最多可自动调整 4096 行或列",
  "Automatic row heights exceed 4096 ranges":
    "自动行高产生的连续区域超过 4096 个",
  "Automatic fitting text exceeds budget":
    "自动调整行高或列宽的文本处理量超出限制",
  "Zoom increased to fit the worksheet rendering limit":
    "已放大工作表以减少同时显示的单元格，使当前区域可以正常绘制",
  "Visible cells exceed 4096 cells": "可见单元格数量超过 4096 个",
  "Visible text exceeds budget": "可见单元格的文本总量超出布局限制",
  "Selection exceeds 256 areas": "最多可选择 256 个区域",
  "Invalid worksheet drawing rotation": "工作表对象的旋转角度无效",
  "Invalid worksheet object rotation": "工作表对象的旋转角度无效",
  "Worksheet drawing rotation is locked or unsupported":
    "此对象已锁定旋转或不支持旋转",
  "Unsupported worksheet drawing transform attribute":
    "暂不支持此工作表绘图变换属性",
  "Worksheet shape text is still initializing": "正在载入形状文字，请稍后再试",
  "Worksheet shape is no longer editable": "此形状已更改，无法继续编辑文字",
  "Worksheet shape text or preset is locked":
    "此形状已锁定文字或类型，无法应用这项修改",
  "Shape source annotations require preservation support":
    "此形状含有需要保留的原始批注，暂不支持修改",
  "Shape source extensions require preservation support":
    "此形状含有需要保留的扩展内容，暂不支持修改",
  "Shape transform text requires preservation support":
    "此形状的变换数据含有需要保留的文字，暂不支持修改",
  "Shape source attributes require preservation support":
    "此形状含有需要保留的原始属性，暂不支持修改",
  "Finish or cancel the draft before workbook history":
    "请先完成或取消当前编辑，再撤销或重做",
  "Worksheet drawing no longer exists": "此工作表对象已不存在",
  "Worksheet picture changes are locked": "此对象已锁定，无法进行这项修改",
  "Worksheet picture aspect ratio is locked": "此图片已锁定纵横比",
  "Worksheet object geometry changed": "对象的位置或大小已更改，请重新选择",
  "Worksheet object target changed": "所选工作表对象已更改",
  "Select a worksheet object first": "请先选择工作表对象",
  "Worksheet is protected": "工作表已受保护",
  "Workbook revision changed": "工作簿已更改，请取消当前编辑并刷新",
  "Cell input is busy": "正在处理单元格输入",
  "Select a visible cell first": "请先选择一个可见单元格",
  "Cell editing is unfinished: complete or cancel composition first":
    "请先确认或取消输入法候选文字",
  "Finish the accepted edit or composition first":
    "请先完成当前编辑或输入法选词",
  "Finish or cancel the cell draft before workbook history":
    "请先确认或取消单元格编辑，再撤销或重做",
  "Rich text cell is read-only": "富文本单元格为只读",
  "Unsupported cell editing semantics": "暂不支持编辑这种单元格",
  "Unsupported formula group": "暂不支持编辑这种公式组",
  "Cell affects an uncalculated formula":
    "此单元格影响尚未计算的公式，暂时无法编辑",
  "Unsupported worksheet protection metadata": "暂不支持此工作表的保护设置",
  "Worksheet selection restrictions require editing support":
    "暂不支持此工作表的选区限制",
  "Chart sheets have no cells": "图表工作表没有单元格",
  "Worksheet cell is locked": "单元格已锁定",
  "Select two or more cells to merge": "请至少选择两个单元格进行合并",
  "Merge ranges must not overlap": "要合并的区域不能重叠",
  "Merge ranges intersect the same merged cell":
    "多个区域包含同一个合并单元格，请调整选区",
  "Select 1 to 256 merge ranges": "请选择 1 至 256 个合并区域",
  "Merge editing exceeds 4096 cells":
    "一次最多可处理 4096 个待合并或取消合并的单元格",
  "Merged range count exceeds budget": "合并区域数量已达上限",
  "Formatting exceeds 4096 cells": "一次最多可设置 4096 个单元格的格式",
  "Formatting selection exceeds cell budget":
    "选中的单元格过多，请缩小区域再设置格式",
  "Formatting must include complete merged cells":
    "设置格式时，请选中完整的合并单元格",
  "Clear selection exceeds cell budget": "选中的单元格过多，请缩小区域再清除",
  "Multi-area clearing cannot change merged regions":
    "请单独选择合并区域再清除",
  "Multi-area clearing cannot split a hyperlink":
    "请完整选中超链接覆盖的区域再清除",
  "Rectangular writes cannot intersect merged cells":
    "写入区域与合并单元格重叠，请先调整选区",
  "Invalid function argument count": "函数参数个数不正确",
  "Chart sheets have no cell dimensions": "图表工作表没有单元格尺寸",
  "Extended data validation requires editing support":
    "暂不支持编辑扩展数据验证规则",
  "Unknown data validation container properties":
    "数据验证包含不受支持的容器属性",
  "Unknown or excessive data validations":
    "数据验证包含不受支持的规则，或规则数量超出限制",
  "Validation query exceeds range work budget":
    "数据验证查询的区域处理量超出限制",
  "Validation query fragments exceed budget": "数据验证查询涉及的区域片段过多",
  "Retained data validation markup is protected": "原有数据验证标记受保护",
  "Validation input method settings are protected":
    "数据验证的输入法设置受保护",
  "Unknown data validation properties": "数据验证包含不受支持的属性",
  "Unsupported data validation type, operator or error style":
    "暂不支持此数据验证类型、比较方式或错误样式",
  "Unknown data validation formula markup": "数据验证公式包含不受支持的标记",
  "Missing or excessive data validation formulas":
    "数据验证缺少公式，或公式数量超出限制",
  "Invalid data validation settings": "数据验证设置无效",
  "Select one cell to use the validation list":
    "请选中一个单元格以使用验证列表",
  "Validation list dropdown is disabled": "验证列表的下拉菜单已禁用",
  "Validation list requires a literal list or one row or column reference":
    "验证列表需要直接列出的值，或对单行或单列区域的引用",
  "Validation list exceeds 4096 entries": "验证列表最多包含 4096 项",
  "Validation list range exceeds 4096 cells":
    "验证列表引用的区域最多包含 4096 个单元格",
  "Validation list text exceeds budget": "验证列表的文本总量超出限制",
  "Cell rule formula requires unsupported calculation or references":
    "单元格规则公式包含暂不支持的计算或引用",
  "Formula source exceeds budget": "公式文本长度超出限制",
  "Formula token budget exceeded": "公式包含的标记过多",
  "Formula calculation work budget exceeded": "公式计算量超出限制",
  "Extended data validation requires input validation support":
    "暂不支持包含扩展数据验证的输入校验",
  "Select a cell with one validation list":
    "请选中一个包含下拉验证列表的单元格",
  "Invalid validation list option": "所选值不在数据验证列表中",
  "Validation list selection changed": "数据验证列表选区已更改，请重新选择",
  "Selected worksheets have no printable content": "所选工作表没有可打印内容",
  "Print titles and one row or column exceed the printable area":
    "打印标题与单行或单列之和超出可打印区域",
  "Show hidden worksheets before printing them": "请先取消隐藏工作表再打印",
  "Only A4 and Letter paper are supported": "目前仅支持 A4 和 Letter 纸张",
  "Print titles require whole rows or columns": "打印标题须选择整行或整列",
  "Expected one rectangular print range": "打印区域须为单个连续矩形区域",
  "Print title endpoints must be ordered": "打印标题的起止行或列顺序无效",
  "Invalid print paper, margins or scaling": "打印纸张、页边距或缩放设置无效",
  "Invalid print paper or margins": "打印纸张或页边距设置无效",
  "Invalid page margin": "页边距数值无效",
  "Invalid header/footer distance": "页眉或页脚边距无效",
  "Invalid header or footer distance": "页眉或页脚边距无效",
  "Unsupported print settings are protected": "此工作表包含受保护的打印设置",
  "Unknown print setting content is protected":
    "打印设置包含需要保留的未知内容",
  "Unknown worksheet print properties are protected":
    "工作表打印属性包含需要保留的未知内容",
  "Unknown page margins are protected": "页边距设置包含需要保留的未知内容",
  "Unknown page fitting is protected": "页面缩放设置包含需要保留的未知内容",
  "Unknown header/footer source is protected": "页眉页脚包含需要保留的原始标记",
  "Extended header/footer text is protected":
    "扩展页眉页脚内容受保护，无法修改",
  "Unscoped print definitions are protected": "未限定工作表的打印定义受保护",
  "Ambiguous or extended print definitions are protected":
    "存在冲突或扩展的打印定义，无法修改",
  "CSV/TSV requires valid UTF-8": "CSV/TSV 文件必须是有效的 UTF-8 编码",
  "CSV/TSV delimiter must be a comma or tab":
    "CSV/TSV 分隔符必须是逗号或制表符",
  "CSV cannot represent unsupported control characters":
    "CSV 无法表示不受支持的控制字符",
  "Unclosed quoted field": "文本字段存在未闭合的引号",
  "Unexpected text or quote outside a quoted field":
    "引号外存在意外的字符或引号",
  "At least one visible worksheet is required":
    "工作簿至少需要保留一个可见工作表",
  "Invalid worksheet name":
    "工作表名称无效（不能为空、不能超过 31 个字符且不能包含特殊符号）",
  "Worksheet name already exists": "已存在同名工作表",
  "Show a hidden worksheet before selecting it": "请先显示隐藏的工作表再选中",
  "Worksheet position is outside the workbook": "目标工作表位置超出范围",
  "Unprotect the workbook before changing its password":
    "请先取消工作簿保护，再修改密码",
  "Unprotect the worksheet before changing its password":
    "请先取消工作表保护，再修改密码",
  "Signed workbooks are unsupported": "暂不支持数字签名的工作簿",
  "Select one contiguous range for this operation": "此操作仅支持单个连续选区",
  "Expected one rectangular range": "请选择单个连续矩形区域",
  "Expected an A1 cell address": "请输入有效的 A1 单元格地址",
  "Cell address exceeds worksheet bounds": "单元格地址超出工作表范围",
  "Column exceeds XFD": "列号超出最大列 XFD",
  "Row exceeds worksheet bounds": "行号超出工作表最大行数",
  "Range endpoints must be ordered": "选区的起止位置顺序无效",
  "Copied cells leave the worksheet": "粘贴区域超出工作表边界",
  "Clipboard rectangle exceeds worksheet bounds": "剪贴板区域超出工作表边界",
  "Moved drawing would exceed the worksheet": "移动后的对象会超出工作表边界",
  "Pasted drawing would exceed the worksheet": "粘贴的对象会超出工作表边界",
  "Copied drawing would exceed the worksheet": "复制的对象会超出工作表边界",
  "External hyperlinks require an explicit platform open":
    "外部超链接需要在宿主应用中打开",
  "Hyperlink requires HTTP, HTTPS, mailto or an internal #range":
    "超链接仅支持 http、https、mailto 或内部 #区域 引用",
  "Internal hyperlink must resolve to one rectangle":
    "内部超链接须指向单个连续矩形区域",
  "Internal hyperlink requires a range or defined name":
    "内部超链接需要有效的区域地址或已定义名称",
  "Select one common hyperlink target": "请选择具有相同超链接目标的单元格",
  "Chart data requires a header row, categories and numeric series":
    "图表数据需要标题行、分类列和数值系列",
  "Chart data requires a worksheet cell range":
    "图表数据必须引用工作表单元格区域",
  "Chart range requires a header row, 1-256 data rows and 1-32 series":
    "图表范围需要标题行、1 至 256 行数据以及 1 至 32 个系列",
  "Chart formulas must be calculated": "图表引用的公式尚未完成计算",
  "Chart bindings or macros require support":
    "此图表包含暂不支持编辑的绑定或宏",
  "Chart identity requires support": "此图表包含暂不支持编辑的标识信息",
  "Rotated worksheet chart frames require support": "暂不支持旋转的图表外框",
  "Worksheet chart no longer exists": "此图表已不存在",
  "Worksheet shape no longer exists": "此形状已不存在",
  "Worksheet picture no longer exists": "此图片已不存在",
  "Worksheet object no longer exists": "此工作表对象已不存在",
  "Worksheet object is not visible": "所选工作表对象当前不可见",
  "Only ordinary worksheet pictures are supported": "仅支持普通工作表图片",
  "Only rectangular pictures are supported": "仅支持矩形图片",
  "Styled worksheet pictures require drawing support":
    "此图片包含暂不支持的样式",
  "Styled worksheet picture lines require support":
    "此图片包含暂不支持的边框线条",
  "Shape bindings and macros require support":
    "此形状包含暂不支持编辑的绑定或宏",
  "Shape adjustments require support": "此形状包含暂不支持编辑的控点调整",
  "Table name already exists": "已存在同名的结构化表",
  "Tables require a header and data row without overlapping tables, merges or filters":
    "创建表格需要标题行和数据行，且不能与现有表格、合并单元格或筛选区重叠",
  "Table range must keep its first row and data without overlapping tables, merges or filters":
    "表格范围须保留标题行和数据行，且不能与表格、合并单元格或筛选区重叠",
  "Structural editing must retain a table data row":
    "结构化表至少需要保留一行数据",
  "Use the native table filter for a table range": "请使用表格自带的筛选功能",
  "Defined name already exists in this scope": "此作用域中已存在同名定义",
  "Invalid or reserved defined name": "名称无效或为保留字",
  "Defined names cannot use an existing table name":
    "名称不能与现有结构化表重名",
  "Invalid defined name formula": "名称引用的公式无效",
  "Unknown defined name in this scope": "找不到此名称定义",
  "A cell thread already exists": "此单元格已存在批注会话",
  "Reopen the thread before replying": "请先重新打开该批注会话再回复",
  "Thread message no longer exists": "该条批注回复已不存在",
  "Thread root no longer exists": "该批注会话已不存在",
  "Text to columns requires at most 4096 cells in one column":
    "分列最多支持单列 4096 个单元格",
  "Select a type for every split column": "请为每个分列后的列选择数据类型",
  "Select at least one duplicate comparison column":
    "请至少选择一列用于查找重复项",
  "Duplicate columns must be distinct and inside the range":
    "查重列不能重复，且必须在所选范围内",
  "Subtotal source has no data rows": "分类汇总区域没有数据行",
  "Subtotals require a header, data, distinct grouping/value columns and a supported function":
    "分类汇总需要标题行、数据行、不同的分组列与汇总列及受支持的汇总函数",
  "Consolidation output overlaps a source":
    "合并计算的输出区域不能与源区域重叠",
  "Consolidation requires 1 to 32 sources and a supported function":
    "合并计算需要 1 至 32 个源区域和受支持的汇总函数",
  "Outline depth exceeds seven": "分级显示大纲层数不能超过 7 层",
  "Pivot output overlaps source or a structured range":
    "数据透视表输出位置不能与源区域或结构化表重叠",
  "Pivot fields require nonempty source headers":
    "数据透视表的源数据每一列都必须有非空标题",
  "Pivot source table belongs to another worksheet":
    "数据透视表引用的表格属于其他工作表",
  "Slicer name is already used": "此切片器名称已被使用",
  "Slicer pivot is unavailable": "切片器关联的数据透视表不可用",
  "Timeline name is already used": "此日程表名称已被使用",
  "Timeline pivot is unavailable": "日程表关联的数据透视表不可用",
  "Insertion would discard a worksheet cell":
    "插入操作会丢弃工作表边界外的单元格",
  "Insertion would discard a worksheet row": "插入操作会丢弃工作表边界外的行",
  "Insertion would discard table rows or columns":
    "插入操作会影响结构化表边界，无法执行",
  "Insertion would discard part of the filter range":
    "插入操作会影响筛选区域边界，无法执行",
  "Unsupported formula syntax": "暂不支持此公式语法",
  "Unsupported cell number format": "暂不支持此单元格数字格式",
  "Unsupported TEXT number format": "暂不支持 TEXT 函数中的此数字格式",
  "Unsupported table total function": "暂不支持此表格汇总函数",
  "Unsupported aggregate function": "暂不支持此汇总函数",
  "Uncalculated sparkline source": "迷你图引用的公式尚未完成计算",
  "Cell colors require six hexadecimal digits": "颜色值须为 6 位十六进制数",
  "Invalid cell font size": "字号超出有效范围",
  "Invalid cell indent": "缩进值无效",
  "Cell indent must be between 0 and 250": "缩进级别须在 0 到 250 之间",
  "Cell rotation must be 0 to 180 or 255":
    "文字旋转角度须在 0 到 180 之间或为 255",
  "Invalid row or column dimensions": "行高或列宽数值无效",
  "Search requires bounded nonempty literal text": "请输入有效的查找内容",
  "Show the totals row before setting a column total":
    "请先启用总计行，再设置列汇总方式",
  "Invalid worksheet edit": "工作表操作无效，请检查名称或参数",
  "Invalid cell note edit": "批注操作无效",
  "Invalid hyperlink fields": "超链接字段无效",
  "Invalid hyperlink range": "超链接区域无效",
  "Invalid XLSX hyperlink target": "超链接目标无效",
  "Invalid worksheet view": "工作表视图设置无效",
  "Invalid worksheet print setup": "打印设置无效",
  "Invalid worksheet print options": "打印选项无效",
  "Invalid worksheet print range": "打印区域无效",
  "Invalid worksheet header/footer": "页眉或页脚设置无效",
  "Invalid worksheet chart settings": "图表设置无效",
  "Invalid worksheet shape settings": "形状设置无效",
  "Invalid worksheet shape insertion": "插入形状的参数无效",
  "Invalid worksheet picture settings": "图片设置无效",
  "Invalid drawing frame": "对象位置或尺寸无效",
  "Invalid data validation type or operator": "数据验证类型或条件无效",
  "Invalid data validation range": "数据验证区域无效",
  "Missing data validation formula": "缺少数据验证公式",
  "Invalid duplicate settings": "删除重复项设置无效",
  "Invalid text to columns settings": "分列设置无效",
  "Invalid text delimiter": "文本分隔符无效",
  "Invalid fixed-width positions": "固定宽度分列位置无效",
  "Fixed-width positions must be increasing": "固定宽度分列位置必须严格递增",
  "Invalid consolidation settings": "合并计算设置无效",
  "Select one consolidation destination cell": "请先选择单个合并计算目标单元格",
  "Invalid subtotal settings": "分类汇总设置无效",
  "Invalid pivot settings": "数据透视表设置无效",
  "Invalid pivot creation": "创建数据透视表的参数无效",
  "Pivot destination must be one cell": "数据透视表目标位置必须为单个单元格",
  "Invalid sparkline command": "迷你图操作无效",
  "Invalid outline edit": "分组分级显示操作无效",
  "Invalid protection command": "工作表保护操作无效",
  "Invalid cell fill": "填充设置无效",
  "Invalid cell shift": "单元格移动方向无效",
  "Invalid structural row or column interval": "行列区间无效",
  "Invalid table rename": "表重命名无效",
  "Invalid table range edit": "表区域设置无效",
  "Invalid copied cell format": "复制的单元格格式无效",
  "Invalid cell paste mode": "粘贴模式无效",
  "Invalid delimiter": "分隔符无效",
  "Invalid delimited import options": "分隔文本导入选项无效",
};

const unrenderedTokens: Readonly<Record<string, string>> = {
  extLst: "扩展元素 (extLst)",
  legacyDrawing: "传统绘图对象 (legacyDrawing)",
  legacyDrawingHF: "页眉页脚传统绘图 (legacyDrawingHF)",
  controls: "表单控件 (controls)",
  oleObjects: "嵌入对象 (oleObjects)",
  drawing: "绘图对象 (drawing)",
  drawingHF: "页眉页脚绘图 (drawingHF)",
  conditionalFormatting: "条件格式 (conditionalFormatting)",
  tableParts: "结构化表 (tableParts)",
  hyperlinks: "超链接 (hyperlinks)",
  picture: "工作表背景图 (picture)",
  sparklineGroups: "迷你图 (sparklineGroups)",
  slicers: "切片器 (slicers)",
  timelines: "日程表 (timelines)",
  smartTags: "智能标记 (smartTags)",
  webPublishItems: "网页发布项 (webPublishItems)",
  customProperties: "自定义属性 (customProperties)",
};

function formatPartZh(part: string): string {
  const sheet = /^xl\/worksheets\/([^/]+)\.xml$/.exec(part);
  if (sheet) return `工作表 ${sheet[1]}`;
  const chartSheet = /^xl\/chartsheets\/([^/]+)\.xml$/.exec(part);
  if (chartSheet) return `图表工作表 ${chartSheet[1]}`;
  const chart = /^xl\/charts\/([^/]+)\.xml$/.exec(part);
  if (chart) return `图表 ${chart[1]}`;
  if (part === "xl/workbook.xml") return "工作簿";
  return part;
}

function formatUnrenderedZh(rest: string): string {
  const sep = rest.indexOf(":");
  if (sep <= 0) return `未渲染的内容：${rest}`;
  const part = rest.slice(0, sep);
  const detail = rest.slice(sep + 1);
  const partLabel = formatPartZh(part);
  const chartDetail = /^(xl\/charts\/[^:]+\.xml):([\s\S]+)$/.exec(detail);
  if (chartDetail) {
    const inner = worksheetMessage("zh-CN", chartDetail[2]!);
    return `未渲染的内容（${partLabel} / ${formatPartZh(chartDetail[1]!)}）：${inner}`;
  }
  const tagName = detail.includes(":")
    ? detail.slice(detail.lastIndexOf(":") + 1)
    : detail;
  const detailLabel = Object.hasOwn(unrenderedTokens, tagName)
    ? unrenderedTokens[tagName]!
    : worksheetMessage("zh-CN", detail);
  return `未渲染的内容（${partLabel}）：${detailLabel}`;
}

export function worksheetMessage(locale: string, message: string): string {
  if (locale !== "zh-CN" || !message) return message;
  if (message.startsWith("unrendered:"))
    return formatUnrenderedZh(message.slice("unrendered:".length));
  const validation =
    /^([\s\S]+?![A-Z]+[1-9]\d*: )Validation (stopped|warning): /.exec(message);
  if (validation) {
    const [prefix, address, style] = validation;
    const label = style === "stopped" ? "数据验证已阻止输入" : "数据验证警告";
    // The engine can prefix its default reason with a 32-character author title.
    const detail = message
      .slice(prefix.length)
      .replace(
        /^((?:.{1,32}: )?)Value does not satisfy data validation$/su,
        "$1输入值不符合数据验证规则",
      );
    return `${address}${label}：${detail}`;
  }
  if (message.startsWith("Unsupported function: "))
    return "暂不支持函数 " + message.slice("Unsupported function: ".length);
  if (message.startsWith("Uncalculated formula: "))
    return "公式尚未计算：" + message.slice("Uncalculated formula: ".length);
  if (message.startsWith("Unknown worksheet in formula: "))
    return (
      "公式引用了未知工作表：" +
      message.slice("Unknown worksheet in formula: ".length)
    );
  if (message.startsWith("Unsupported cell value: "))
    return (
      "暂不支持的单元格值类型：" +
      message.slice("Unsupported cell value: ".length)
    );
  const styleReason = /^Table style requires rendering support: (.+)$/s.exec(
    message,
  );
  if (styleReason) return `暂不支持渲染表样式：${styleReason[1]}`;
  const properties =
    /^Unsupported conditional formatting properties: (.+)$/s.exec(message);
  if (properties) return `暂不支持此样式属性：${properties[1]}`;
  return Object.hasOwn(worksheetMessages, message)
    ? worksheetMessages[message]!
    : message;
}
