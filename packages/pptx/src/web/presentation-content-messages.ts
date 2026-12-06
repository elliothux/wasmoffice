export const contentReasons: Readonly<Record<string, string>> = {
  "A shared border covers only part of an adjacent merged cell":
    "共享边框仅覆盖相邻合并单元格的一部分",
  "Ambiguous SmartArt drawing relationship": "SmartArt 绘图关系不明确",
  "Cached SmartArt root transform requires support":
    "暂不支持缓存 SmartArt 的根级变换",
  "Cached SmartArt text has no shape transform":
    "缓存 SmartArt 的文本缺少形状变换",
  "Cached SmartArt text transform requires support":
    "暂不支持缓存 SmartArt 的文本变换",
  "Cached text requires a nonzero shape frame":
    "缓存文本需要尺寸非零的形状外框",
  "Cell color requires six hexadecimal digits or null":
    "单元格颜色须为 6 位十六进制字符或 null",
  "Cell margins leave no text width": "单元格边距未给文字留出可用宽度",
  "Cell margins leave no vertical text width":
    "单元格边距未给竖排文字留出可用宽度",
  "Cell margins must be within 0 and 14400 points":
    "单元格边距须在 0 至 14400 磅之间",
  "Cell margins require a wider column before unmerging":
    "受单元格边距限制，取消合并前须加宽列",
  "Cell-local list styles require materialization before merging":
    "合并前须将单元格内的列表样式转换为显式定义",
  "Chart cache and embedded workbook disagree": "图表缓存与嵌入的工作簿不一致",
  "Chart data exceeds 65536 characters": "图表数据超过 65536 个字符",
  "Chart identities exhausted": "可用的图表标识符已用尽",
  "Chart resource ownership requires copying support":
    "暂不支持复制具有此归属关系的图表资源",
  "Combined table font definitions": "表格同时使用了字体引用和字体定义",
  "Combined table style fills": "表格样式使用了组合填充",
  "Copied chart identities exhausted": "复制图表时可用的标识符已用尽",
  "Copied chart resources exceed history budget":
    "复制的图表资源超出编辑历史记录的容量限制",
  "Cyclic SmartArt content": "SmartArt 内容存在循环引用",
  "Disconnected SmartArt content": "SmartArt 内容未连通",
  "DrawingML math requires one OMML expression":
    "DrawingML 数学公式必须包含一个 OMML 表达式",
  "Duplicate SmartArt sibling order": "SmartArt 同级节点的排序值重复",
  "Duplicate table border end": "表格边框的端点定义重复",
  "Empty table cell text body": "表格单元格的文本主体为空",
  "Equation insertion requires an editable local text frame":
    "插入公式需要当前幻灯片上可编辑的文本框",
  "Extended mathematical compatibility wrapper": "数学公式包含扩展的兼容性封装",
  "Extended mathematical fallback formatting": "数学公式的备用内容包含扩展格式",
  "Extended mathematical paragraph properties": "数学公式段落包含扩展属性",
  "Incomplete split table grid": "拆分后的表格网格不完整",
  "Inconsistent table continuation spans": "表格合并区域的延续单元格跨度不一致",
  "Inserted table column exceeds history budget":
    "插入的表格列超出编辑历史记录的容量限制",
  "Inserted table row exceeds history budget":
    "插入的表格行超出编辑历史记录的容量限制",
  "Invalid SmartArt connection identity": "SmartArt 连接标识无效",
  "Invalid SmartArt constraint number": "SmartArt 约束数值无效",
  "Invalid SmartArt content parent": "SmartArt 内容的父节点无效",
  "Invalid SmartArt font range": "SmartArt 字号范围无效",
  "Invalid SmartArt point identity": "SmartArt 节点标识无效",
  "Invalid SmartArt text association": "SmartArt 文本关联无效",
  "Invalid diagram template or labels": "图示模板或标签无效",
  "Invalid mathematical appearance": "数学公式外观设置无效",
  "Invalid or duplicate table style identity": "表格样式标识无效或重复",
  "Invalid split cell dimensions": "拆分单元格的行数或列数无效",
  "Invalid table style border": "表格样式的边框无效",
  "Invalid table style fill": "表格样式的填充无效",
  "Mathematical XML exceeds node budget": "数学公式 XML 的节点数量超出限制",
  "Mathematical paragraph requires one expression":
    "数学公式段落必须包含一个表达式",
  "Mathematical source contains opaque content":
    "数学公式源数据包含无法解析的内容",
  "Mathematical target is not selected": "未选中要操作的数学公式",
  "Mathematical text editing requires the expression editor":
    "编辑数学公式文本需要使用表达式编辑器",
  "Merged cell paragraphs exceed budget": "合并后的单元格段落数量超出限制",
  "Merged table text exceeds history budget":
    "合并后的表格文本超出编辑历史记录的容量限制",
  "Missing OLE picture data": "缺少 OLE 图片数据",
  "Missing OLE picture fill": "缺少 OLE 图片填充",
  "Missing OLE preview object": "缺少 OLE 预览对象",
  "Missing SmartArt color list": "缺少 SmartArt 颜色列表",
  "Missing SmartArt connector style": "缺少 SmartArt 连接线样式",
  "Missing SmartArt content text": "缺少 SmartArt 内容文本",
  "Missing SmartArt font reference": "缺少 SmartArt 字体引用",
  "Missing SmartArt parent transition": "缺少 SmartArt 父节点过渡",
  "Missing SmartArt style reference": "缺少 SmartArt 样式引用",
  "Missing SmartArt text presentation association":
    "缺少 SmartArt 文本与呈现节点的关联",
  "Missing internal SmartArt data relationship":
    "缺少指向内部 SmartArt 数据的关系",
  "Missing internal SmartArt drawing relationship":
    "缺少指向内部 SmartArt 绘图的关系",
  "Missing internal SmartArt diagramLayout relationship":
    "缺少 SmartArt 版式的内部引用",
  "Missing internal SmartArt diagramQuickStyle relationship":
    "缺少 SmartArt 快速样式的内部引用",
  "Missing internal SmartArt diagramColors relationship":
    "缺少 SmartArt 配色的内部引用",
  "Missing native table border color": "缺少原生表格的边框颜色",
  "Missing native text paragraph": "缺少原生文本段落",
  "Missing stored OLE picture": "缺少已存储的 OLE 图片",
  "Missing table cell text": "缺少表格单元格文本",
  "Multiple table style resources": "存在多个表格样式资源",
  "Multiple table text colors": "表格文本定义了多种颜色",
  "Native chart styling requires copying support": "暂不支持复制原生图表的样式",
  "Native table dimensions must remain positive": "原生表格的宽高须保持为正数",
  "OLE picture crop or geometry requires support":
    "暂不支持此 OLE 图片的裁剪或几何形状",
  "OLE picture effects or external source require support":
    "暂不支持此 OLE 图片的效果或外部来源",
  "OLE preview effects or transform require support":
    "暂不支持此 OLE 预览的效果或变换",
  "OLE preview requires a stored fallback": "OLE 预览需要已存储的备用内容",
  "OLE preview requires an internal image": "OLE 预览需要文档内部的图片",
  "Opacity editing cannot replace differing segments of a merged border":
    "编辑不透明度时无法替换合并边框中彼此不同的区段",
  "Opacity editing requires a solid table cell fill":
    "编辑不透明度需要单元格使用纯色填充",
  "Opacity editing requires a visible table border":
    "编辑不透明度需要可见的表格边框",
  "Opacity must be between zero and one": "不透明度须在 0 至 1 之间",
  "Orphan table continuation": "表格延续单元格缺少对应的合并起始单元格",
  "Overlapping table spans": "表格中的单元格跨行或跨列范围重叠",
  "PPTX metafile bitmaps require resource exposure":
    "暂不支持 PPTX 图元文件中的嵌入位图",
  "Position exceeds table text": "位置超出表格文本范围",
  "Separate OLE picture placement requires support":
    "暂不支持单独设置 OLE 图片的位置",
  "SmartArt branch override requires support": "暂不支持 SmartArt 分支设置覆盖",
  "SmartArt cached drawing exceeds object budget":
    "SmartArt 缓存绘图的对象数量超出限制",
  "SmartArt camera requires support": "暂不支持 SmartArt 的相机设置",
  "SmartArt cannot satisfy shared font constraints":
    "SmartArt 无法满足共享的字体约束",
  "SmartArt connections exceed budget": "SmartArt 连接数量超出限制",
  "SmartArt constraint exceeds supported bounds": "SmartArt 约束超出支持范围",
  "SmartArt content exceeds depth budget": "SmartArt 内容的层级深度超出限制",
  "SmartArt content exceeds node budget": "SmartArt 内容的节点数量超出限制",
  "SmartArt hierarchy has no content": "SmartArt 层次结构没有内容",
  "SmartArt hierarchy requires deeper branch layout":
    "此 SmartArt 层次结构需要更深层级的分支布局",
  "SmartArt hierarchy requires further assistant layout":
    "此 SmartArt 层次结构需要更多助理节点布局支持",
  "SmartArt hierarchy requires positive spacing":
    "SmartArt 层次结构的间距须大于零",
  "SmartArt hierarchy requires rectangular text nodes":
    "SmartArt 层次结构需要矩形文本节点",
  "SmartArt layout choice requires another algorithm":
    "所选 SmartArt 布局需要其他算法",
  "SmartArt node overrides require support": "暂不支持 SmartArt 节点设置覆盖",
  "SmartArt paragraph overrides require support":
    "暂不支持 SmartArt 段落设置覆盖",
  "SmartArt presentation exceeds connection budget":
    "SmartArt 呈现结构中的连接数量超出限制",
  "SmartArt presentation exceeds point budget":
    "SmartArt 呈现结构中的节点数量超出限制",
  "SmartArt requires a repeated single color":
    "SmartArt 要求重复使用同一种颜色",
  "SmartArt requires another native layout algorithm":
    "SmartArt 需要其他原生布局算法",
  "SmartArt requires bounded font constraints":
    "SmartArt 的字体约束须有明确范围",
  "SmartArt requires default hierarchy direction":
    "SmartArt 要求使用默认层次方向",
  "SmartArt requires flat shape styling": "SmartArt 要求使用平面形状样式",
  "SmartArt requires native layout without a cached drawing":
    "SmartArt 没有缓存绘图时需要使用原生布局",
  "SmartArt requires one content root": "SmartArt 内容须有一个根节点",
  "SmartArt requires uniform node heights": "SmartArt 节点须具有统一的高度",
  "SmartArt requires uniform text margins": "SmartArt 文本须具有统一的边距",
  "SmartArt shape overrides require support": "暂不支持 SmartArt 形状设置覆盖",
  "SmartArt text cannot fit its minimum font size":
    "SmartArt 文本以最小字号显示时仍超出可用空间",
  "SmartArt text color-list overrides require support":
    "暂不支持 SmartArt 文本颜色列表覆盖",
  "SmartArt text exceeds content budget": "SmartArt 文本量超出限制",
  "SmartArt text frame overrides require support":
    "暂不支持 SmartArt 文本框设置覆盖",
  "SmartArt whole-diagram overrides require support":
    "暂不支持 SmartArt 整图设置覆盖",
  "Split columns leave no cell text width":
    "拆分后的列未给单元格文本留出可用宽度",
  "Split grid dimensions must remain positive": "拆分后的网格尺寸须保持为正数",
  "Split row count must divide the existing vertical merge":
    "拆分行数须能整除现有纵向合并区域的行数",
  "Split table exceeds row column or cell budget":
    "拆分后的表格行数、列数或单元格数量超出限制",
  "Split table exceeds source budget": "拆分后的表格超出源数据大小限制",
  "Split table row exceeds source budget": "拆分后的表格行超出源数据大小限制",
  "Supplemental table fonts require resolution": "需要解析表格的补充字体定义",
  "Table cell margins leave no text width":
    "表格单元格的边距未给文字留出可用宽度",
  "Table cell must exist": "目标单元格必须存在",
  "Table cell template exceeds history budget":
    "表格单元格模板超出编辑历史记录的容量限制",
  "Table columns leave no text width": "表格列未给文字留出可用宽度",
  "Table continuation contains hidden text": "表格延续单元格包含隐藏文字",
  "Table dimensions exceed budget": "表格行数、列数或单元格数量超出限制",
  "Table dimensions must be within 0.1 and 14400 points":
    "表格宽高须在 0.1 至 14400 磅之间",
  "Table extent exceeds 14400 points": "表格整体尺寸超过 14400 磅",
  "Table extent exceeds budget": "表格整体尺寸超出限制",
  "Table grid and frame widths differ": "表格网格宽度与外框宽度不一致",
  "Table grid dimensions must remain positive": "表格网格尺寸须保持为正数",
  "Table insertion template contains identity extensions or links":
    "插入表格所用的模板包含标识扩展或链接",
  "Table row heights and frame differ": "表格总行高与外框高度不一致",
  "Table rows require complete cell grids": "表格各行须具有完整的单元格网格",
  "Table span exceeds its grid": "表格中的单元格跨度超出网格范围",
  "Table structure changes require remapping its animation subtargets":
    "更改表格结构需要重新映射其动画子目标",
  "Table style relationship identities exhausted":
    "可用的表格样式关系标识符已用尽",
  "Table text exceeds budget": "表格文本量超出限制",
  "Unknown cell anchor": "无法识别单元格的垂直对齐方式",
  "Unknown grid column metadata prevents splitting":
    "存在无法识别的网格列元数据，无法拆分",
  "Unknown mathematical target": "无法识别要操作的数学公式",
  "Unknown table cell attributes": "无法识别表格单元格的属性",
  "Unknown table cell format": "无法识别表格单元格的格式",
  "Unknown table cell properties": "无法识别表格单元格的设置",
  "Unknown table cell style attributes": "无法识别表格单元格的样式属性",
  "Unknown table font color": "无法识别表格的字体颜色",
  "Unknown table font reference": "无法识别表格的字体引用",
  "Unknown table graphic data": "无法识别表格的图形数据",
  "Unknown table region attributes": "无法识别表格区域的属性",
  "Unknown table row attributes": "无法识别表格行的属性",
  "Unknown table structure operation": "无法识别表格结构操作",
  "Unknown table style attributes": "无法识别表格样式的属性",
  "Unknown table style catalog attributes": "无法识别表格样式目录的属性",
  "Unknown table style flags": "无法识别表格样式标志",
  "Unknown table style identity": "无法识别表格样式标识",
  "Unknown table text style attributes": "无法识别表格文本样式的属性",
  "Unknown table text style flag": "无法识别表格文本样式标志",
  "Unsupported OLE object source": "暂不支持此 OLE 对象来源",
  "Unsupported OLE preview frame": "暂不支持此 OLE 预览框",
  "Unsupported SmartArt connection declaration": "暂不支持此 SmartArt 连接定义",
  "Unsupported SmartArt connection type": "暂不支持此 SmartArt 连接类型",
  "Unsupported SmartArt frame": "暂不支持此 SmartArt 外框",
  "Unsupported SmartArt hierarchy algorithm":
    "暂不支持此 SmartArt 层次结构算法",
  "Unsupported SmartArt hierarchy constraint":
    "暂不支持此 SmartArt 层次结构约束",
  "Unsupported SmartArt hierarchy parameters":
    "暂不支持此 SmartArt 层次结构参数",
  "Unsupported SmartArt layout choice": "暂不支持所选的 SmartArt 布局",
  "Unsupported SmartArt point declaration": "暂不支持此 SmartArt 节点定义",
  "Unsupported SmartArt point type": "暂不支持此 SmartArt 节点类型",
  "Unsupported SmartArt text content": "暂不支持此 SmartArt 文本内容",
  "Unsupported SmartArt text margins": "暂不支持此 SmartArt 文本边距",
  "Unsupported cached SmartArt object": "暂不支持此缓存 SmartArt 对象",
  "Unsupported mathematical compatibility choice":
    "暂不支持此数学公式兼容性选项",
  "Unsupported mathematical fallback": "暂不支持此数学公式备用内容",
  "Unsupported mathematical fallback run":
    "暂不支持此数学公式备用内容中的文本片段",
  "Unsupported mathematical paragraph": "暂不支持此数学公式段落",
  "Unsupported mathematical paragraph alignment":
    "暂不支持此数学公式段落的对齐方式",
  "Unsupported native chart color mapping": "暂不支持此原生图表的颜色映射",
  "Unsupported table border end": "暂不支持此表格边框端点",
  "Unsupported table cell anchor": "暂不支持此单元格垂直对齐方式",
  "Unsupported table cell direction": "暂不支持此表格单元格方向",
  "Unsupported table cell pen": "暂不支持此表格单元格的边框线条样式",
  "Unsupported table cell text direction": "暂不支持此表格单元格的文字方向",
  "Unsupported table frame transform": "暂不支持此表格外框变换",
  "Unsupported table style catalog": "暂不支持此表格样式目录",
  "Unsupported theme table fill": "暂不支持此表格主题填充",
};
