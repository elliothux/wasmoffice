export const slideReasons: Readonly<Record<string, string>> = {
  "Ambiguous footer template placeholders": "页脚模板中有多个可能匹配的占位符",
  "Ambiguous gradient background": "无法确定使用哪种渐变背景",
  "Ambiguous or external presentation view properties":
    "无法确定演示文稿视图属性，或视图属性来自外部文件",
  "Ambiguous or grouped target layout placeholders":
    "目标版式中的占位符不唯一，或位于组合内",
  "Automatic dates require an explicit presentation time":
    "自动日期需要指定演示文稿的时间",
  "Background angle must be 0..360 degrees": "背景角度须在 0 到 360 度之间",
  "Background colors require six hexadecimal digits":
    "背景颜色须为六位十六进制数",
  "Gradient requires 2..32 supported stops": "渐变需要 2 到 32 个受支持的色标",
  "Background requires supported gradient stops": "此背景需要受支持的渐变色标",
  "Complex or protected slide footer content requires editing support":
    "此幻灯片的页脚包含复杂或受保护的内容，暂不支持编辑",
  "Copied master sources exceed history budget":
    "复制的母版源数据超出撤销历史容量",
  "Copied object identities exhausted": "可用于复制对象的标识已用尽",
  "Copied object reference has no local target":
    "在当前文件中找不到所复制对象引用的目标",
  "Copied relationships exceed history budget":
    "复制的关系数据超出撤销历史容量",
  "Copied slide exceeds history budget": "复制的幻灯片超出撤销历史容量",
  "Copied slide relationships exceed history budget":
    "复制的幻灯片关系数据超出撤销历史容量",
  "Copied slide resources exceed history budget":
    "复制的幻灯片资源超出撤销历史容量",
  "Cyclic slide inheritance": "幻灯片存在循环继承关系",
  "Cyclic slide resource ownership": "幻灯片资源的归属关系形成了循环",
  "Cyclic theme color": "主题颜色存在循环引用",
  "Deferred query requires a slide copy or deletion":
    "仅在复制或删除幻灯片后支持延迟查询",
  "Deleted slide exceeds history budget":
    "删除此幻灯片所需的撤销历史空间超出限制",
  "Duplicate copied object identity": "复制的对象标识重复",
  "Duplicate section extension": "节的扩展定义重复",
  "Duplicate theme font slot": "主题字体位置重复",
  "Extended slide number fields require numbering support":
    "暂不支持为这种扩展幻灯片编号字段设置编号",
  "External slide charts cannot be copied":
    "暂不支持复制引用外部文件的幻灯片图表",
  "External slide resources cannot be copied": "暂不支持复制外部幻灯片资源",
  "First slide number must be an unsigned 32-bit integer":
    "幻灯片起始编号须为 32 位无符号整数",
  "Footer editing requires a font probe and profile":
    "编辑页脚需要字体测量和字体配置",
  "Footer template relationships require copying support":
    "暂不支持复制此页脚模板的引用关系",
  "Gradient stop positions must use whole thousandths of a percent":
    "渐变色标位置的精度最多为 0.001%",
  "Guide annotations require editing support": "暂不支持编辑带附加标记的辅助线",
  "Guide dragging does not use object handles":
    "拖动辅助线时不能使用对象控制点",
  "Image backgrounds require a relationship": "图片背景缺少图像引用关系",
  "Image destination insets require a stretched background":
    "只有拉伸模式的图片背景可以设置目标区域边距",
  "Implicit incoming slide reference requires ownership support":
    "暂不支持处理隐式指向此幻灯片的引用",
  "Import the destination of the slide hyperlink as well":
    "请一并导入超链接指向的幻灯片",
  "Imported author resources require ownership support":
    "暂不支持处理导入资源与作者之间的归属关系",
  "Imported comment author is missing": "找不到导入批注的作者",
  "Imported comments exceed allocation budget": "导入批注所需的空间超出限制",
  "Imported design catalog exceeds256 owners":
    "导入的设计目录包含超过 256 个资源归属项",
  "Imported design identities exhausted": "可用于导入设计的标识已用尽",
  "Imported design relationship identities exhausted":
    "可用于导入设计引用关系的标识已用尽",
  "Imported page requires supported layout": "导入的幻灯片需要受支持的版式",
  "Imported part count exceeds budget": "导入文件部件的数量超出限制",
  "Imported part has no content type": "导入的文件部件缺少内容类型",
  "Imported part identities exhausted": "可用于导入文件部件的标识已用尽",
  "Imported part path exceeds256 units": "导入的部件路径超过 256 个字符单元",
  "Imported slide identities exhausted": "可用于导入幻灯片的标识已用尽",
  "Imported slide index is out of range": "要导入的幻灯片序号超出范围",
  "Imported slide indices must be unique and bounded":
    "要导入的幻灯片序号须在允许范围内且不能重复",
  "Imported slide resources exceed history budget":
    "导入的幻灯片资源超出撤销历史容量",
  "Imported table style identities exhausted": "可用于导入表格样式的标识已用尽",
  "Imported table style is unresolved": "无法解析导入的表格样式",
  "Insert placeholders in a master or layout source":
    "请在母版或版式视图中插入占位符",
  "Inserted layout placeholders exceed budget": "插入的版式占位符数量超出限制",
  "Invalid automatic slide date format or language": "自动日期的格式或语言无效",
  "Invalid background": "背景设置无效",
  "Invalid color opacity": "颜色不透明度无效",
  "Invalid guide point or tolerance": "辅助线的位置或命中容差无效",
  "Invalid master paragraph alignment or nested level":
    "母版段落的对齐方式或缩进级别无效",
  "Invalid master text style or level": "母版文字样式或级别无效",
  "Invalid opacity multiplier": "不透明度倍数无效",
  "Invalid or excessive slide footer text": "幻灯片页脚文字无效或过长",
  "Invalid or repeated listed slide layout": "文稿中列出的幻灯片版式无效或重复",
  "Invalid page section synchronization": "幻灯片与节的同步信息无效",
  "Invalid placeholder definition": "占位符定义无效",
  "Invalid placeholder type or text": "占位符类型或文字无效",
  "Invalid presentation view properties content type":
    "演示文稿视图属性部件的内容类型无效",
  "Invalid sRGB color": "sRGB 颜色值无效",
  "Invalid saturation multiplier": "饱和度倍数无效",
  "Invalid section command": "节操作无效",
  "Invalid section identity or name": "节的标识或名称无效",
  "Invalid section position": "节的位置无效",
  "Invalid slide layout relationship": "幻灯片版式的引用关系无效",
  "Invalid slide transition": "幻灯片切换设置无效",
  "Invalid table dimensions": "表格尺寸无效",
  "Invalid theme color slot": "主题颜色位置无效",
  "Invalid theme font slot": "主题字体位置无效",
  "Invalid theme style reference": "主题样式引用无效",
  "Invalid tint or shade percentage": "变亮或变暗的百分比无效",
  "Invalid transition speed": "切换速度无效",
  "Layout footer namespaces exceed budget": "版式页脚的 XML 命名空间超出限制",
  "Layout footer relationships require copying support":
    "暂不支持复制此版式页脚的引用关系",
  "Layout footer text exceeds budget": "版式页脚文字过长",
  "Layout identities exhausted": "可用的版式标识已用尽",
  "Layout identity exhausted": "可用的布局标识已用尽",
  "Layout matching name exceeds budget": "用于匹配版式的名称过长",
  "Master identities exhausted": "可用的母版标识已用尽",
  "Master text reflow requires a font probe and profile":
    "重新排版母版文字需要字体测量和字体配置",
  "Missing slide number geometry": "缺少幻灯片编号的位置和尺寸",
  "Missing source slide relationships": "缺少源幻灯片的引用关系",
  "Missing target chart placeholder geometry": "目标图表占位符缺少位置和尺寸",
  "Missing target frame placeholder geometry": "目标框架占位符缺少位置和尺寸",
  "Mixed date field content requires editing support":
    "暂不支持编辑混有其他内容的日期字段",
  "Multiple slide notes or comment owners are unsupported":
    "暂不支持处理分属多个来源的幻灯片备注或批注",
  "Multiple slide resource owners": "同一幻灯片资源有多个归属对象",
  "Notes exceed paragraph budget": "备注段落数超出限制",
  "Notes require valid text within 32767 UTF-16 units":
    "备注须为有效文字，且不超过 32767 个 UTF-16 编码单元",
  "Only circular radial gradients are supported": "仅支持圆形径向渐变",
  "Picture replacement requires one object": "请选择一个对象来替换图片",
  "Placeholder definition requires one object": "请选择一个对象来设置占位符",
  "Placeholder indices exhausted": "可用的占位符索引已用尽",
  "Placeholder requires known geometry": "需要先确定占位符的位置和尺寸",
  "Placeholder type and index already exist": "已存在相同类型和索引的占位符",
  "Presentation PDF links exceed budget": "导出为 PDF 的链接数量超出限制",
  "Presentation PDF primitives exceed budget":
    "导出为 PDF 的绘图元素数量超出限制",
  "Presentation images exceed 256": "演示文稿中的图片超过 256 张",
  "Radial gradients require a point": "径向渐变需要指定中心点",
  "Replacement master has no layouts": "替换用的母版没有可用版式",
  "Section coverage is incomplete": "部分幻灯片未归入节",
  "Section identity exhausted": "可用的节标识已用尽",
  "Section name requires 1 to 255 XML text units":
    "节名称须包含 1 至 255 个 XML 文本单元",
  "Section no longer exists": "该节已不存在",
  "Section slide count changed": "节中的幻灯片数量已更改",
  "Section slides were omitted": "遗漏了节中的部分幻灯片",
  "Sections exceed 256": "节数超过 256",
  "Sections require ordered contiguous slide identities":
    "每个节的幻灯片须按顺序连续排列",
  "Set a picture background before changing its format":
    "请先设置图片背景，再更改其格式",
  "Shared slide notes or comments require ownership support":
    "暂不支持处理由多张幻灯片共享的备注或批注",
  "Shared slide number frames require different sizes":
    "共享的幻灯片编号框需要不同的尺寸",
  "Shared source text frames require different sizes":
    "共享的源文本框需要不同的尺寸",
  "Slide advance must be within one hour": "自动换片的等待时间须在一小时以内",
  "Slide footer cannot be displayed safely": "无法正确显示幻灯片页脚",
  "Slide footer changes exceed history budget": "页脚修改超出撤销历史容量",
  "Slide footer source exceeds budget": "幻灯片页脚的源数据超出限制",
  "Slide identity changed": "幻灯片标识已更改",
  "Slide identity exhausted": "可用的幻灯片标识已用尽",
  "Slide layout belongs to a different master": "此版式属于另一个母版",
  "Slide list changed unexpectedly": "幻灯片列表发生了意外变化",
  "Slide numbering requires a font probe and profile":
    "设置幻灯片编号需要字体测量和字体配置",
  "Slide resource identity budget exceeded": "可用的幻灯片资源标识超出限制",
  "Slide resource ownership requires copying support":
    "暂不支持复制具有此归属关系的幻灯片资源",
  "Slide resource requires cross-presentation import support":
    "此幻灯片资源需要跨文稿导入支持",
  "Source edit introduces unsupported content or unresolved page geometry":
    "此次修改引入了不支持的内容，或使页面布局无法确定",
  "Source text reflow requires a font probe and profile":
    "重新排版源文字需要字体测量和字体配置",
  "Table layout changes require a font probe and profile":
    "更改表格布局需要字体测量和字体配置",
  "Table placeholder requires known unrotated target geometry":
    "表格占位符需要位置和尺寸已知且未旋转的目标",
  "Target layout introduces unsupported table content":
    "目标版式引入了暂不支持的表格内容",
  "Target layout introduces unsupported visible content or unresolved geometry":
    "目标版式引入了暂不支持的可见内容，或使对象位置和尺寸无法确定",
  "Target placeholder cannot be displayed and edited safely":
    "无法正确显示和编辑目标占位符",
  "Theme colors require six hexadecimal digits": "主题颜色须为六位十六进制数",
  "Theme font editing requires a font probe and profile":
    "编辑主题字体需要字体测量和字体配置",
  "Theme font slots exceed 256": "主题字体位置超过 256 个",
  "Transition duration must be whole milliseconds": "切换时长须为整数毫秒",
  "Transparent text or background is unsupported": "暂不支持透明文字或透明背景",
  "Unknown XML reference to the deleted slide":
    "已删除的幻灯片仍被无法识别的 XML 内容引用",
  "Unknown color transform markup": "无法识别颜色变换标记",
  "Unknown incoming slide resource reference":
    "有无法识别的引用指向此幻灯片资源",
  "Unknown layout catalog identity": "版式目录标识无法识别",
  "Unknown master catalog relationship": "母版目录中的引用关系无法识别",
  "Unknown presentation slide layout": "演示文稿中找不到此幻灯片版式",
  "Unknown presentation source identity": "演示文稿中找不到此来源",
  "Unknown presentation source root": "无法识别演示文稿源部件的根元素",
  "Unknown reference to the master or its layouts":
    "存在无法识别的引用，指向母版或其版式",
  "Unknown reference to the master relationship": "存在指向母版关系的未知引用",
  "Unknown section list placement": "无法识别节列表所在的位置",
  "Unknown section slide": "节中包含无法识别的幻灯片",
  "Unresolved theme font": "无法解析主题字体",
  "Unsupported color declaration": "暂不支持此颜色定义",
  "Unsupported gradient angle markup": "暂不支持此渐变角度定义",
  "Unsupported gradient background markup": "暂不支持此渐变背景定义",
  "Unsupported gradient color": "暂不支持此渐变色",
  "Unsupported gradient color transform": "暂不支持此渐变颜色变换",
  "Unsupported gradient rectangle markup": "暂不支持此渐变矩形定义",
  "Unsupported gradient tile rectangle": "暂不支持此渐变平铺区域",
  "Unsupported image background properties": "暂不支持此图片背景属性",
  "Unsupported local placeholder object": "暂不支持此页中的占位符对象",
  "Unsupported placeholder type": "暂不支持此占位符类型",
  "Unsupported radial gradient target": "暂不支持此径向渐变目标",
  "Unsupported slide transition effect": "暂不支持此幻灯片切换效果",
  "Unsupported transition direction": "暂不支持此切换方向",
  "Use the background image operation": "请使用图片背景设置",
};
