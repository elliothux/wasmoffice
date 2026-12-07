import { documentErrorMessage } from "@open-document/web-core/document-error-message";
import { validationReasons } from "./presentation-validation-messages.js";
import { reviewReasons } from "./presentation-review-messages.js";
import { contentReasons } from "./presentation-content-messages.js";
import { metafileReasons } from "./presentation-metafile-messages.js";
import { objectReasons } from "./presentation-object-messages.js";
import { slideReasons } from "./presentation-slide-messages.js";

// Engine diagnostics stay in the source language in the public query.
const reasons: Readonly<Record<string, string>> = {
  ...slideReasons,
  ...objectReasons,
  ...contentReasons,
  ...metafileReasons,
  ...reviewReasons,
  ...validationReasons,
  "Invalid slide notes": "幻灯片备注无效",
  "Duplicate sldLayoutIdLst": "母版的版式列表重复（sldLayoutIdLst）",
  "Invalid slideMaster relationship":
    "版式引用的幻灯片母版关系无效（slideMaster）",
  "Duplicate guideLst": "辅助线列表重复（guideLst）",
  "Duplicate gridSpacing": "网格间距设置重复（gridSpacing）",
  "Speaker notes draft belongs to another slide": "此备注草稿属于另一张幻灯片",
  "Clipboard media exceeds 64 resources or 64MiB":
    "剪贴板媒体超过 64 个资源或 64 MiB",
  "Imported file exceeds32MiB": "导入文件超过 32 MiB",
  "Imported image exceeds 2MiB": "导入图片超过 2 MiB",
  "Invalid clipboard media JSON": "剪贴板媒体的 JSON 数据无效",
  "Invalid object clipboard JSON": "剪贴板对象的 JSON 数据无效",
  "Media volume must be within 0–100000": "媒体音量值须在 0 至 100000 之间",
  "Object clipboard image exceeds 2MiB": "剪贴板对象中的图片超过 2 MiB",
  "Decoded image budget exceeded": "本次操作需要解码的图片超过 16 MiB 限制",
  "Image count budget exceeded": "本次操作需要的图片超过 256 张限制",
  "Unsupported or malformed PNG, JPEG or GIF image header":
    "无法识别图片编码，或图片文件头已损坏",
  "Presentation has no slides": "演示文稿中没有幻灯片",
  "Expected a PPTX file": "请选择 PPTX 文件",
  "PPTX session is closed": "演示文稿已关闭",
  "Unsupported presentation output": "暂不支持此演示文稿输出格式",
  "Canvas is unavailable": "画布不可用",
  "Core did not begin composition": "未能开始输入法组合输入",
  "Core did not begin drag": "未能开始拖动",
  "Core did not begin move": "未能开始移动对象",
  "Decoded media frame exceeds budget": "解码后的媒体帧超出大小限制",
  "Decoded media kind differs from the declared kind":
    "解码出的媒体类型与文件声明不一致",
  "Decoded media kind or cumulative frame budget is unsupported":
    "解码后的媒体类型不受支持，或累计帧大小超出限制",
  "Editor queue exceeds budget": "待处理的编辑操作过多",
  "Image pages exceed byte budget": "导出的页面图片超出总大小限制",
  "Ink pointer buffer exceeds budget": "手写笔迹采样点过多",
  "Invalid grid visibility": "网格显示设置无效",
  "Invalid image output budget": "图片输出大小限制无效",
  "Invalid slideshow start": "放映起始位置无效",
  "Invalid zoom": "缩放比例无效",
  "Media decoding cancelled": "媒体解码已取消",
  "Media decoding timed out": "媒体解码超时",
  "Media poster encoding failed": "媒体封面编码失败",
  "Media poster exceeds byte budget": "媒体封面超出大小限制",
  "Await the previous operation": "请等待上一步操作完成",
  "Invalid PPTX table divider hit request": "无法识别要拖动的表格分隔线",
  "Invalid PPTX table divider preview request": "表格分隔线的预览参数无效",
  "Invalid table divider drag": "表格分隔线的拖动位置无效",
  "Missing table divider candidate": "找不到正在拖动的表格分隔线",
  "No editable divider in the selected table": "当前位置没有可调整的表格分隔线",
  "Select one table before dragging a divider":
    "请先选中一个表格，再拖动分隔线",
  "Missing guide gesture identity": "找不到正在拖动的辅助线",
  "Presentation changed before exporting": "演示文稿在导出前已更改",
  "Presentation layout is unavailable": "演示文稿的布局不可用",
  "Search match is missing": "找不到这条搜索结果",
  "Selection changed during media preparation": "准备媒体时选区已更改",
  "The selected objects have changed": "所选对象已更改",
  "Selection changed during object paste preparation":
    "准备粘贴对象时选区已更改",
  "Selection changed during slide import preparation":
    "准备导入幻灯片时选区已更改",
  "Slide changed while preparing layout": "准备布局时当前幻灯片已切换",
  "Slide layout is stale; refresh before exporting":
    "幻灯片布局已过期，请刷新后再导出",
  "Slide layout is unavailable": "幻灯片布局不可用",
  "Slide preview is stale": "幻灯片预览已过期",
  "Slideshow changed before drawing": "绘制前放映状态已更改",
  "Slideshow ended before ink input": "放映已结束，无法添加笔迹",
  "Slideshow ended before media input": "放映已结束，无法控制媒体",
  "Slideshow frame is unavailable": "放映画面不可用",
  "Slideshow is already active or disposed": "放映已开始，或放映窗口已关闭",
  "Slideshow is inactive or busy": "放映尚未开始或正在处理操作",
  "Unsupported image output format": "暂不支持此图片输出格式",
  "Unsupported media container": "暂不支持此媒体封装格式",
  "Invalid or repeated listed slide master": "文稿中列出的幻灯片母版无效或重复",
  "Slide master name exceeds budget": "幻灯片母版名称过长",
  "Source catalog exceeds budget": "母版和版式目录超出大小限制",
  "Source view objects exceed 4096": "母版或版式视图中的对象超过 4096 个",
  "Complete or cancel composition or drag first":
    "请先完成或取消当前输入或拖动",
  "Presentation revision changed": "演示文稿版本已更改",
  "Unknown slide identity": "找不到这张幻灯片",
  Show: "显示",
  Hide: "隐藏",
  "This editor is in view mode": "当前为只读视图",
  "This object is hidden": "此对象已隐藏",
  "Selection contains duplicate or empty identities":
    "选区内含有重复或缺失标识的对象",
  "Active object must belong to the selection": "活动对象必须位于当前选区",
  "Text mode requires exactly one object": "请选中一个对象以编辑文字",
  "Selection must use grapheme boundaries":
    "文本选区必须从完整字符的边界开始和结束",
  "A presentation must retain at least one slide":
    "演示文稿至少需要保留一张幻灯片",
  "Slide position is outside the presentation": "幻灯片位置超出文稿范围",
  "Slide dimensions must be between 1 and 14400 points":
    "幻灯片宽度和高度须在 1 至 14400 磅之间",
  "Resized table grid exceeds bounds": "调整后的表格网格超出范围",
  "Resized object coordinates exceed bounds": "调整大小后的对象坐标超出范围",
  "Invalid selection bounds": "选区边界无效",
  "A zero selection extent cannot expand": "选区尺寸为零的方向无法拉伸",
  "Selection scale must be positive": "选区缩放比例必须大于零",
  "Unknown guide orientation": "无法识别辅助线方向",
  "Invalid presentation guide": "幻灯片辅助线无效",
  "Resized guide exceeds native coordinates":
    "调整后的辅助线位置超出文件格式支持的坐标范围",
  "Source range required": "需要继续读取源文件",
  "PPTX geometry requires the displayed layout":
    "请等待当前幻灯片完成布局，再调整对象位置",
  "Unsupported background reference": "此背景引用暂不支持",
  "Unsupported theme background": "此主题背景暂不支持",
  "Unresolved object bounds prevent direct canvas editing":
    "无法确定对象边界，当前页面不能直接在画布上编辑",
  "Object bounds cannot be resolved": "无法确定对象边界",
  "Paragraph has no usable line area": "缩进超出了可用文字宽度，请减小段落缩进",
  "Text exceeds the fixed frame": "文字超出了固定文本框",
  "Invalid TIFF pixel data": "TIFF 图片的像素数据无效",
  "Unsupported TIFF encoding or dimensions": "暂不支持此 TIFF 图片的编码或尺寸",
  "Unsupported or external image": "此图片格式暂不支持，或图片来自外部链接",
  "Unsupported theme fill": "此主题填充暂不支持",
  "Background-linked image fills are unsupported":
    "暂不支持与背景关联的图片填充",
  "Connectors do not have editable text": "连接线没有可编辑的文字",
  "Date fields require a supported format, language and explicit time":
    "日期字段需要受支持的格式和语言，以及明确的时间值",
  "Slide objects exceed 4096": "幻灯片对象超过 4096 个",
  "Group depth exceeds 16": "组合嵌套超过 16 层",
  "Object name exceeds budget": "对象名称超过长度限制",
  "SmartArt preview objects exceed budget": "SmartArt 预览对象超过数量限制",
  "Slide geometry exceeds drawing budget": "幻灯片图形超出绘制上限",
  "Slide metafile drawing exceeds budget": "幻灯片中的图元文件超出绘制上限",
  "Slide glyphs exceed budget": "幻灯片字形超出绘制上限",
  "Table glyphs exceed budget": "表格字形超出绘制上限",
  "Table height exceeds budget": "表格高度超出上限",
  "Native table height exceeds budget": "原生表格高度超出上限",
  "Absolute animation path is protected": "使用绝对坐标的动画路径受保护",
  "Ambiguous bullet formatting is protected": "定义不明确的项目符号格式受保护",
  "Ambiguous comment authors are protected": "身份不明确的批注作者受保护",
  "Ambiguous comment extensions are protected": "定义不明确的批注扩展受保护",
  "Ambiguous list definitions are protected": "定义不明确的列表受保护",
  "Ambiguous notes body placeholders are protected":
    "定义不明确的备注正文占位符受保护",
  "Ambiguous shape fill is protected": "定义不明确的形状填充受保护",
  "Annotated comment anchors are protected": "带附加标记的批注锚点受保护",
  "Annotated comment text is protected": "带附加标记的批注文字受保护",
  "Annotated slide footer text is protected": "带附加标记的页脚文字受保护",
  "Cross-slide or hidden-poster media is protected":
    "跨页媒体或封面已隐藏的媒体受保护",
  "Dangling or nested comment replies are protected":
    "找不到原批注的回复或嵌套回复受保护",
  "Extended bullet color is protected": "项目符号的扩展颜色受保护",
  "Extended bullet formatting is protected": "项目符号的扩展格式受保护",
  "Extended character formatting is protected": "字符扩展格式受保护",
  "Extended comment text is protected": "批注的扩展文字内容受保护",
  "Extended custom geometry is protected": "扩展自定义几何形状受保护",
  "Extended custom show content is protected": "自定义放映中的扩展内容受保护",
  "Extended hyperlink actions are protected": "超链接的扩展动作受保护",
  "Extended inner shadow metadata is protected": "内阴影的扩展属性受保护",
  "Extended master font is protected": "母版字体的扩展属性受保护",
  "Extended master paragraph content is protected": "母版段落的扩展内容受保护",
  "Extended master paragraph metadata is protected": "母版段落的扩展属性受保护",
  "Extended master spacing is protected": "母版的扩展间距设置受保护",
  "Extended media duration is protected": "媒体的扩展时长设置受保护",
  "Extended object 3D metadata is protected": "对象的三维扩展属性受保护",
  "Extended object bevel is protected": "对象的扩展棱台效果受保护",
  "Extended object bevel or contour is protected":
    "对象的扩展棱台或轮廓效果受保护",
  "Extended object contour color is protected": "对象轮廓的扩展颜色受保护",
  "Extended object material is protected": "对象的扩展材质受保护",
  "Extended object scene rotation is protected": "对象场景的扩展旋转设置受保护",
  "Extended or duplicate object 3D metadata is protected":
    "对象中扩展或重复的三维属性受保护",
  "Extended or duplicate object effects are protected":
    "对象中扩展或重复的效果受保护",
  "Extended or picture lists are protected": "带扩展或使用图片的列表受保护",
  "Extended picture bullets are protected": "扩展图片项目符号受保护",
  "Extended slide transitions are protected": "扩展幻灯片过渡效果受保护",
  "Extended table cell formatting is protected": "单元格扩展格式受保护",
  "Extended text highlight is protected": "文字突出显示的扩展属性受保护",
  "Extended text shadow color is protected": "文字阴影的扩展颜色受保护",
  "Extended theme 3D metadata is protected": "主题的三维扩展属性受保护",
  "Extended theme 3D style is protected": "主题的三维扩展样式受保护",
  "Extended theme bevel is protected": "主题的扩展棱台效果受保护",
  "Extended theme color is protected": "主题颜色的扩展属性受保护",
  "Extended theme font is protected": "主题字体的扩展属性受保护",
  "Extended theme rotation is protected": "主题的扩展旋转设置受保护",
  "Extended underline settings are protected": "扩展下划线设置受保护",
  "External or shared notes are protected": "外部或共享的备注受保护",
  "External or unknown image fill references are protected":
    "外部或无法识别的图片填充引用受保护",
  "External slide design is protected": "外部幻灯片设计受保护",
  "External table styles are protected": "外部表格样式受保护",
  "Finite media repeat counts are protected": "指定重复播放次数的媒体受保护",
  "Fixed-angle shape gradients are protected": "固定角度的形状渐变受保护",
  "Fullscreen and narration media are protected": "全屏媒体和旁白媒体受保护",
  "Media bookmarks, trim and extended commands are protected":
    "媒体书签、剪辑及扩展播放命令受保护",
  "Multiple comment owners are protected": "多方共有的批注受保护",
  "Multiple notes owners are protected": "多方共有的备注受保护",
  "Nested media timelines are protected": "嵌套的媒体时间线受保护",
  "Nonflat or extended theme scene is protected":
    "非平面或带扩展的主题场景受保护",
  "Nonflat theme camera is protected": "非平面主题相机受保护",
  "Nonfront object camera is protected": "非正视角的对象相机受保护",
  "Nonfront or extended object scene is protected":
    "非正视角或带扩展的对象场景受保护",
  "Nonlinear animation path is protected": "非线性动画路径受保护",
  "Notes fields and unknown text nodes are protected":
    "备注字段及无法识别的文字节点受保护",
  "Opaque animation source is protected": "无法解析的动画源受保护",
  "Opaque comment text is protected": "无法解析的批注文字受保护",
  "Opaque custom show source is protected": "无法解析的自定义放映源受保护",
  "Opaque notes text is protected": "无法解析的备注文字受保护",
  "Opaque show selection is protected": "无法解析的放映选区受保护",
  "Orphan modern comment entry is protected": "缺少关联的新版批注受保护",
  "Presentation modification is protected": "此演示文稿已启用编辑保护",
  "Retained color markup is protected": "需原样保留的颜色定义受保护",
  "Retained connector endpoint markup is protected":
    "需原样保留的连接线端点定义受保护",
  "Retained connector geometry is protected":
    "需原样保留的连接线几何形状受保护",
  "Retained section markup is protected": "需原样保留的章节定义受保护",
  "Retained table border dash is protected": "需原样保留的表格边框虚线受保护",
  "Retained table border markup is protected": "需原样保留的表格边框定义受保护",
  "Retained table fill markup is protected": "需原样保留的表格填充定义受保护",
  "Sequential animation containers are protected": "顺序播放的动画容器受保护",
  "Shared or external comment parts are protected":
    "共享或外部引用的批注部件受保护",
  "Unknown comment extension is protected": "无法识别的批注扩展受保护",
  "Unknown comment source is protected": "无法识别的批注源受保护",
  "Unknown connector endpoint is protected": "无法识别的连接线端点受保护",
  "Unknown connector metadata is protected": "无法识别的连接线属性受保护",
  "Unknown image fill crop is protected": "无法识别的图片填充裁剪设置受保护",
  "Unknown image tile metadata is protected": "无法识别的图片平铺属性受保护",
  "Unknown inherited color markup is protected": "无法识别的继承颜色定义受保护",
  "Unknown layout header and footer settings are protected":
    "无法识别的版式页眉和页脚设置受保护",
  "Unknown layout placeholder locks are protected":
    "无法识别的版式占位符锁定设置受保护",
  "Unknown layout placeholder markup is protected":
    "无法识别的版式占位符定义受保护",
  "Unknown modern comment status is protected": "无法识别的新版批注状态受保护",
  "Unknown no-fill markup is protected": "无法识别的无填充定义受保护",
  "Unknown notes break content is protected": "无法识别的备注换行内容受保护",
  "Unknown notes text atom is protected": "无法识别的备注文字单元受保护",
  "Unknown notes text body is protected": "无法识别的备注文本框受保护",
  "Unknown notes text content is protected": "无法识别的备注正文内容受保护",
  "Unknown notes text is protected": "无法识别的备注文字受保护",
  "Unknown placeholder transform markup is protected":
    "无法识别的占位符变换定义受保护",
  "Unknown section content is protected": "无法识别的章节内容受保护",
  "Unknown section extension is protected": "无法识别的章节扩展受保护",
  "Unknown shape color is protected": "无法识别的形状颜色受保护",
  "Unknown shape color transform is protected": "无法识别的形状颜色变换受保护",
  "Unknown shape fill markup is protected": "无法识别的形状填充定义受保护",
  "Unknown table border source is protected": "无法识别的表格边框来源受保护",
  "Unknown transform coordinates are protected": "无法识别的变换坐标受保护",
  "Source resource ownership requires copying support":
    "当前资源的归属关系不支持复制",
  "Unlisted layout ownership requires copying support":
    "此版式未列入目录，暂不支持复制",
  "No slides selected for PDF": "请先选择要导出为 PDF 的幻灯片",
  "Missing slide master": "找不到幻灯片母版",
  "Missing slide layout": "找不到幻灯片版式",
  "Missing master theme": "找不到母版主题",
  "Missing embedded image": "找不到嵌入的图片",
  "Missing object geometry": "缺少对象的位置和尺寸信息",
  "Missing table grid": "缺少表格网格定义",
  "Cannot insert through an existing merged cell":
    "插入位置不能跨越已有的合并单元格",
  "Cannot split a protected text atom": "此段文字受保护，无法拆分",
  audio: "音频",
  video: "视频",
  "Refresh or undo before editing": "请先刷新或撤销，再继续编辑",
  "End the slideshow before editing": "请先结束放映，再继续编辑",
  "Complete or cancel the active gesture first": "请先完成或取消当前拖动",
  "Editor input is paused": "编辑输入已暂停",
  "Select a text frame or table cell to paste text":
    "请选择文本框或表格单元格，再粘贴文字",
  "Selection changed during clipboard read":
    "读取剪贴板时选区已改变，请重新粘贴",
  "Selection changed during clipboard write":
    "写入剪贴板时选区已改变，请重新选择",
  "Clipboard requires presentation text or plain text":
    "请粘贴演示文稿文字或纯文本",
  "Presentation clipboard exceeds byte budget": "剪贴板内容超过大小上限",
  "Playback was blocked; select Play to retry": "播放已被阻止，请点“播放”重试",
  "Unknown media metadata is protected": "媒体含有无法识别的附加信息，已保护",
  "Missing media relationship": "找不到媒体文件的引用",
  "External media requires explicitly supplied local bytes":
    "请先提供外部媒体的本地文件",
  "Conflicting media relationships are protected": "媒体引用互相冲突，已保护",
  "Slide guides require size support": "暂不支持调整含这些辅助线的页面尺寸",
  "Unknown object extensions prevent grouping":
    "对象含有无法识别的扩展，无法组合",
  "Missing childTnLst": "动画缺少子时间节点列表",
  "Extended object animation is protected": "对象含有受保护的扩展动画",
  "Slide layout catalog exceeds budget": "幻灯片版式数量超过上限",
  "Slide master catalog exceeds budget": "幻灯片母版数量超过上限",
  "Slideshow decoded media input exceeds budget": "解码的媒体超过大小上限",
  "Image fill mode is protected": "图片填充模式受保护",
  rotate: "旋转",
  flip: "翻转",
  arrange: "排列",
  transform: "移动或缩放",
  duplicate: "创建副本",
  delete: "删除",
  ungroup: "取消组合",
  image: "图片",
  shape: "形状",
  group: "组合",
  table: "表格",
  chart: "图表",
  diagram: "图示",
  text: "文字",
  media: "媒体",
  connector: "连接线",
  ole: "嵌入对象",
  unknown: "未知对象",
  "Invalid comment edit": "批注内容无效",
  "Invalid comment author, date or reply parent":
    "批注作者、日期或回复对象无效",
  "Adjustments require local preset geometry": "调节点仅适用于本页的预设形状",
  "Ambiguous background color is protected": "背景颜色定义不明确，已保护",
  "Ambiguous background fill is protected": "背景填充定义不明确，已保护",
  "Ambiguous background reference is protected": "背景引用不明确，已保护",
  "Ambiguous text fit properties are protected": "文字自适应设置不明确，已保护",
  "Appearance editing requires a local object":
    "请选择当前编辑视图中的对象来设置外观",
  "Appearance editing requires a shape": "请选择形状来设置外观",
  "Automatic shape resizing is locked": "自动调整形状大小已锁定",
  "Background effects are protected": "此背景使用了受保护的效果",
  "Background extensions are protected": "此背景含有受保护的扩展",
  "Chart data editing is locked": "图表数据已锁定",
  "Chart frame requires at least 180 x 150 points":
    "图表框至少需要 180 × 150 磅",
  "Connections must share their coordinate owner":
    "连接对象必须位于同一坐标系中",
  "Connections must stay in the same source part":
    "连接对象必须位于同一文档部件中",
  "Connector endpoint editing is locked": "连接线端点已锁定",
  "Connector type editing is locked": "连接线类型已锁定",
  "Copy charts in a slide view": "请返回幻灯片视图复制图表",
  "Create and edit charts in a slide view": "请返回幻灯片视图创建或编辑图表",
  "Current slide layout is not listed by the presentation masters":
    "当前幻灯片的版式未列入母版目录",
  "Duplicate border dashes are unsupported": "同一边框定义了多种线型",
  "Invalid custom border dash pattern": "自定义虚线的线段和间隔组合无效",
  "Invalid custom border dash length": "自定义虚线的线段或间隔长度无效",
  "Custom border dash length exceeds thousandth-percent precision":
    "自定义虚线的长度百分比最多支持三位小数",
  "Unknown custom border dash properties": "自定义虚线包含无法识别的属性",
  "Unknown custom border dash stop properties":
    "自定义虚线的线段或间隔包含无法识别的属性",
  "Date fields are read-only": "日期字段为只读",
  "Direct chart rotation and flipping require support":
    "暂不支持直接旋转或翻转图表",
  "Duplicate border properties are protected": "边框属性有重复定义，已保护",
  "Duplicating inherited placeholders is not supported yet":
    "暂不支持复制继承的占位符",
  "Edit chart text through chart data": "请通过图表数据编辑图表文字",
  "Edit connected endpoints or disconnect them before transforming this connector":
    "请先调整已连接的端点或断开连接，再变换此连接线",
  "Existing placeholder actions or media metadata are protected":
    "占位符已有的动作或媒体信息受保护",
  "Expected Transitional sld": "此操作需要标准的过渡型幻灯片部件",
  "Extended master text properties are protected": "母版文字的扩展属性受保护",
  "Extended or incomplete text runs require formatting support":
    "暂不支持设置含扩展或不完整文字片段的格式",
  "Extended paragraph spacing requires editing support":
    "暂不支持编辑扩展段落间距",
  "Extended placeholder content is protected": "占位符含有受保护的扩展内容",
  "Extended text properties require formatting support":
    "暂不支持设置扩展文字属性的格式",
  "External presentation properties are protected":
    "此演示文稿的外部属性受保护",
  "Fields are read-only": "字段为只读",
  "Fill frame placeholders in the slide view": "请在幻灯片视图中填充内容占位符",
  "Fill media placeholders in the slide view": "请在幻灯片视图中填充媒体占位符",
  "Group member appearance editing is locked": "组内对象的外观已锁定",
  "Group member grouping is locked": "组内对象的组合操作已锁定",
  "Group member rotation is locked": "组内对象的旋转已锁定",
  "Group member transforms are locked": "组内对象的位置和大小已锁定",
  "Group members are read-only": "组合内的对象为只读",
  "Group metadata requires editing support": "暂不支持编辑此组合的附加信息",
  "Unknown group fill markup is protected":
    "组合填充含有无法识别的设置，已保护原定义",
  "Retained group properties prevent collapse during deletion":
    "删除所选成员会自动取消组合，并丢失需保留的组合设置",
  "Retained group properties prevent ungrouping":
    "取消组合会丢失原有的组合设置",
  "Annotated group fills require portable copying support":
    "组合填充包含需保留的标记，暂时无法复制",
  "Group paint and effects require editing support":
    "暂不支持编辑此组合的填充或效果",
  "Group removal is locked": "取消组合已锁定",
  "Group text editing is locked": "组内文字已锁定",
  "Groups do not have a text frame": "组合本身没有文本框",
  "Image destination insets require a stretched image":
    "仅拉伸模式的图片可设置目标内缩",
  "Image fills require a closed shape with positive bounds":
    "图片填充需要有宽度和高度的闭合形状",
  "Independent table cell text orientation requires cell text matrices":
    "暂不支持单独设置此单元格的文字方向",
  "Inherited image fill opacity requires a local override":
    "请先在当前对象上设置图片填充，再调整透明度",
  "Inherited objects are read-only": "继承的对象在当前视图中为只读",
  "Keep at least one slide master": "请至少保留一个幻灯片母版",
  "Layout is referenced by a page or another part":
    "有幻灯片或其他部件正在使用此版式",
  "Layout objects are read-only": "版式对象在当前视图中为只读",
  "Line end editing is locked": "线端样式已锁定",
  "Line ends require a supported line": "此线条不支持设置线端样式",
  "Locked or extended placeholder properties are protected":
    "占位符属性已锁定或含有受保护的扩展",
  "Master objects are read-only": "母版对象在当前视图中为只读",
  "Mathematical content editing is locked": "公式内容已锁定",
  "Media poster replacement requires an explicit media operation":
    "请使用媒体编辑命令替换媒体封面",
  "Missing editable placeholder properties": "占位符缺少可编辑属性",
  "Missing editable shape properties": "形状缺少可编辑属性",
  "Missing local shape properties": "此形状没有本地属性",
  "Native SmartArt cached drawing is read-only": "此 SmartArt 的缓存图像为只读",
  "Native SmartArt hierarchy is read-only": "此 SmartArt 的层次结构为只读",
  "Chart requires a known internal relationship":
    "图表引用的资源需要保存在文稿内，并通过有效的内部链接关联",
  "Missing chart title": "暂不支持读取这种无标题图表或坐标轴",
  "Missing chart title paragraph": "图表标题缺少可读取的文本段落",
  "Missing chart series title": "图表数据系列缺少可读取的名称",
  "Missing chart externalData": "图表没有指明关联的数据源",
  "Native chart requires circular layout": "此图表无法按饼图或圆环图绘制",
  "Unsupported fill: grpFill": "暂不支持此组合的填充方式",
  "Unsupported object effect: effectLst": "该对象包含暂不支持的视觉效果",
  "Unsupported object geometry: sp/curvedRightArrow": "暂不支持向右弯曲箭头",
  "Unsupported picture effect": "暂不支持该图片效果，显示原图",
  "Transparent text color is approximated over white":
    "透明文字颜色按白色背景近似显示",
  "Transparent background color is approximated over white":
    "透明背景颜色按白色背景近似显示",
  "Picture duotone is protected during portable copying":
    "跨文稿复制时保护图片双色效果",
  "Connector bend lies outside its editable frame": "连接线拐点超出可编辑范围",
  "Unsupported object geometry: sp/mathPlus": "暂不支持加号形状",
  "Unsupported object geometry: sp/mathEqual": "暂不支持等号形状",
  "Native circular chart appearance is read-only": "此圆形图表的外观为只读",
  "Native frames do not support rotation or flipping":
    "此对象框不支持旋转或翻转",
  "Native table frames do not support rotation or flipping":
    "表格框不支持旋转或翻转",
  "Object grouping is locked": "对象组合已锁定",
  "Object has no text frame": "此对象没有文本框",
  "Canvas crop requires a stretched picture that rotates with its frame and has no destination insets":
    "画布裁剪需要图片随外框旋转、采用拉伸填充且未设置目标内缩",
  "Picture position is locked": "图片位置已锁定",
  "Picture size is locked": "图片大小已锁定",
  "Object transform is locked": "对象位置和大小已锁定",
  "Opacity editing requires a solid or image fill, or a solid border":
    "只有纯色填充、图片填充和纯色边框可调整透明度",
  "Picture cropping is locked": "图片裁剪已锁定",
  "Picture editing requires a local picture": "请选择当前编辑视图中的图片",
  "Picture editing requires one embedded image": "请选择只含一张嵌入图片的对象",
  "Placeholder definition is locked": "占位符定义已锁定",
  "Placeholder requires known positive geometry":
    "占位符需要有效的位置和正的尺寸",
  "Placeholder text must be empty before inserting content":
    "请先清空占位符中的文字，再插入内容",
  "Presentation extensions or sections require slide ordering support":
    "此演示文稿含扩展或章节，暂不支持调整页序",
  "Presentation properties extensions require slide ordering support":
    "演示文稿属性含扩展，暂不支持调整页序",
  "Referenced objects require connector or timing updates before deletion":
    "删除前请先更新引用此对象的连接线或动画",
  "Retained border dash markup is protected": "已有的边框虚线定义受保护",
  "Retained border join markup is protected": "已有的边框连接样式受保护",
  "Retained line end markup is protected": "已有的线端定义受保护",
  "Retained shape geometry is protected": "已有的形状几何定义受保护",
  "Return to slide view for page settings": "请返回幻灯片视图更改页面设置",
  "Select a connector endpoint handle": "请选择连接线端点",
  "Select a layout source": "请选择幻灯片版式",
  "Select a layout source to copy": "请选择要复制的版式",
  "Select a listed layout source": "请从列表中选择版式",
  "Select a listed master or layout source": "请从列表中选择母版或版式",
  "Select a local empty placeholder of the required type":
    "请选择当前页中类型匹配的空占位符",
  "Select a master or layout source": "请选择幻灯片母版或版式",
  "Select a master source": "请选择幻灯片母版",
  "Select a master source to copy": "请选择要复制的母版",
  "Expected a transform gesture": "当前操作需要移动、缩放或旋转对象",
  "Expected an adjustment gesture": "当前操作需要拖动形状调节点",
  "Unknown drag gesture kind": "不支持此拖动操作",
  "Transform preview does not accept candidateOnly":
    "对象变换预览需要返回对象的变化",
  "Adjustment preview does not accept candidateOnly":
    "形状调节预览需要返回对象的变化",
  "Transform preview requires a candidateId or kind transform":
    "请先开始对象变换，再继续预览",
  "Adjustment preview requires a candidateId or kind adjustment":
    "请先开始拖动形状调节点，再继续预览",
  "Select a shape adjustment handle": "请选择形状调节点",
  "Select a text frame first": "请先选择文本框",
  "Select an editable chart": "请选择可编辑的图表",
  "Select an editable table": "请选择可编辑的表格",
  "Select an editable text frame": "请选择可编辑的文本框",
  "Select an editable text range": "请选择可编辑的文字范围",
  "Select at least two objects to group": "请至少选择两个要组合的对象",
  "Select complete merged rows or columns before deleting":
    "请选中合并区域的完整行或列，再删除",
  "Select editable text first": "请先选择可编辑的文字",
  "Select groups to ungroup": "请选择要取消组合的对象",
  "Select multiple cells to merge": "请选择多个单元格进行合并",
  "Select objects before transforming": "请先选择要移动或调整的对象",
  "Select objects from one parent group": "请选择同一组合内的对象",
  "Select objects to change their shape type": "请选择要更改类型的形状",
  "Select one cell to split": "请选择一个要拆分的单元格",
  "Select one chart placeholder": "请选择一个图表占位符",
  "Select one chart to edit data": "请选择一个图表以编辑数据",
  "Select one connector before dragging an endpoint":
    "请先选择一条连接线，再拖动端点",
  "Select one connector before editing endpoints":
    "请先选择一条连接线，再编辑端点",
  "Select one linked object or text range": "请选择一个含链接的对象或一段文字",
  "Select one local media object": "请选择当前页中的一个媒体对象",
  "Select one local top-level shape or picture":
    "请选择当前页顶层的一个形状或图片",
  "Select one media object": "请选择一个媒体对象",
  "Select one media placeholder": "请选择一个媒体占位符",
  "Select one merged cell to unmerge": "请选择要取消合并的单元格",
  "Select one shape before dragging an adjustment":
    "请先选择一个形状，再拖动调节点",
  "Select one table before changing its structure": "请先选择要调整结构的表格",
  "Select one table placeholder": "请选择一个表格占位符",
  "Select one table to apply a style": "请选择要应用样式的表格",
  "Select one table to change its direction": "请选择要更改方向的表格",
  "Select one table to resize its rows or columns":
    "请选择要调整行高或列宽的表格",
  "Select one text frame": "请选择一个文本框",
  "Select pictures or image-filled shapes": "请选择图片或以图片填充的形状",
  "Select shapes before setting an image fill": "请先选择形状，再设置图片填充",
  "Select text within one table cell": "请在同一个表格单元格内选择文字",
  "Select the connector and all its linked targets together":
    "请同时选中连接线及其连接的所有对象",
  "Set a local image fill before changing its destination":
    "请先为当前对象设置图片填充，再调整填充区域",
  "Shape adjustments are locked": "形状调节点已锁定",
  "Shape has no editable text frame": "此形状没有可编辑的文本框",
  "Shape type editing is locked": "形状类型已锁定",
  "Shape type editing requires a supported closed shape":
    "请选择支持更改类型的闭合形状",
  "Shared chart resources require independent copying before editing":
    "请先独立复制共享的图表资源，再进行编辑",
  "Slide identity extensions require copying support":
    "幻灯片标识含有扩展，暂不支持复制",
  "Slide list extensions require ordering support":
    "幻灯片列表含扩展，暂不支持调整页序",
  "Slide number fields are read-only": "页码字段为只读",
  "Slide object copying is locked": "幻灯片对象的复制已锁定",
  "Slide relationship references require object deletion support":
    "此对象被幻灯片关系引用，暂不支持删除",
  "Stored OLE previews are read-only": "嵌入 OLE 对象的预览图为只读",
  "Text frame editing requires a local shape": "请选择当前页的形状来编辑文本框",
  "Text is locked": "文字已锁定",
  "This layout placeholder requires content or field insertion support":
    "此版式占位符暂不支持插入内容或字段",
  "This navigation action requires a slideshow": "请进入放映视图执行此跳转",
  "This operation requires a real slide": "请返回幻灯片视图执行此操作",
  "This operation requires local top-level shapes and pictures":
    "此操作需要当前页顶层的形状或图片",
  "This operation requires one selected object": "此操作需要选中一个对象",
  "This preset does not have adjustment guides": "此预设形状没有调节辅助线",
  "This shape has no supported adjustments": "此形状没有可调整的控制点",
  "This slide object requires size support": "暂不支持调整此对象的尺寸",
  "Unknown background color is protected": "背景颜色无法识别，已保护",
  "Unknown background color structure is protected":
    "背景颜色结构无法识别，已保护",
  "Unknown background markup is protected": "背景定义无法识别，已保护",
  "Unknown background properties are protected": "背景属性无法识别，已保护",
  "Unknown background transform is protected": "背景变换无法识别，已保护",
  "Unknown crop markup is protected": "裁剪定义无法识别，已保护",
  "Unknown group members prevent bounds normalization":
    "组合含有无法识别的成员，无法调整组合边界",
  "Unknown object extensions prevent duplication":
    "对象含有无法识别的扩展，无法复制",
  "Unknown opacity markup is protected": "透明度定义无法识别，已保护",
  "Unknown placeholder markup is protected": "占位符定义无法识别，已保护",
  "Unknown placeholder metadata is protected": "占位符附加信息无法识别，已保护",
  "Unknown shape adjustment guide is protected":
    "形状调节辅助线无法识别，已保护",
  "Unknown shape adjustment markup is protected":
    "形状调节定义无法识别，已保护",
  "Unknown text fit properties are protected": "文本自适应属性无法识别，已保护",
  "Unknown text frame content": "文本框含有无法识别的内容",
  "Unsupported background fill is protected": "此背景填充暂不支持编辑",
  "Unsupported gradient background properties": "此渐变背景属性暂不支持编辑",
  "Unsupported group attributes": "此组合属性暂不支持编辑",
  "Unsupported group member or metadata":
    "此组合含有不支持编辑的成员或附加信息",
  "Unsupported group metadata": "此组合的附加信息暂不支持编辑",
  "Unsupported paragraph alignment": "此段落对齐方式暂不支持编辑",
  "Unsupported text frame direction": "此文本框文字方向暂不支持编辑",
};

// Keep XML names, fonts, document-defined styles and record numbers verbatim.
const detailPrefixes: ReadonlyArray<readonly [string, string]> = [
  [
    "Decoded image dimensions differ from isolated preview: ",
    "图片解码后的尺寸与预览尺寸不一致",
  ],
  ["Fullscreen change failed: ", "无法切换全屏"],
  ["Invalid numeric attribute: ", "无效的数值属性"],
  ["Missing imported font profile: ", "缺少导入字体的配置"],
  ["Missing replacement master font profile: ", "缺少替换母版所需的字体配置"],
  ["Missing source font profile: ", "缺少源字体配置"],
  ["Missing theme font profile: ", "缺少主题字体配置"],
  [
    "Target layout has no unambiguous position for placeholder: ",
    "无法在目标版式中确定此占位符的位置",
  ],
  ["Unknown table style: ", "无法识别表格样式"],
  ["Unknown theme color: ", "无法识别主题颜色"],
  ["Unsupported EMF record: ", "暂不支持的 EMF 记录"],
  ["Unsupported WMF drawing record: ", "暂不支持的 WMF 绘制记录"],
  ["Unsupported color transform: ", "暂不支持此颜色变换"],
  ["Unsupported color: ", "暂不支持此颜色"],
  ["Unsupported fill: ", "暂不支持此填充"],
  ["Unsupported object effect: ", "暂不支持此对象效果"],
  ["Unsupported preset color: ", "暂不支持此预设颜色"],
  ["Unsupported table content: ", "此表格元素含有暂不支持的内容"],
  ["Unsupported text effect: ", "暂不支持此文字效果"],
  ["Unsupported text overflow: ", "暂不支持此文字溢出方式"],
  ["Unsupported theme effect: ", "暂不支持此主题效果"],
  ["Missing or ambiguous SmartArt ", "SmartArt 项缺失或不唯一"],
  ["Expected Transitional ", "需要过渡版 OOXML 元素"],
];

export function pptxReason(
  locale: string | undefined,
  reason: string | undefined,
): string {
  if (!reason || locale !== "zh-CN") return reason ?? "";
  return documentErrorMessage(locale, reason, (detail) =>
    pptxDetail(locale, detail),
  );
}

function pptxDetail(locale: string | undefined, reason: string): string {
  if (Object.hasOwn(reasons, reason)) return reasons[reason]!;
  const suffix =
    ". Committed edits remain available. Refresh or undo to recover.";
  if (reason.endsWith(suffix))
    return (
      pptxReason(locale, reason.slice(0, -suffix.length)) +
      "。已提交的编辑仍然保留，请刷新或撤销以继续。"
    );
  const source = /^([^:]+\.xml(?:#[^:]*)?):(.+)$/.exec(reason);
  if (source) {
    // PDF export joins per-object diagnostics. Preserve semicolons inside details.
    const entries = reason.split(/; (?=[^:;]+\.xml(?:#[^:;]*)?:)/);
    if (entries.length > 1)
      return entries.map((entry) => pptxReason(locale, entry)).join("；");
    return source[1] + "：" + pptxReason(locale, source[2]!.trimStart());
  }
  const geometry = "Unsupported object geometry: ";
  if (reason.startsWith(geometry))
    return "暂不支持此对象形状：" + reason.slice(geometry.length);
  if (reason.startsWith("Error: ")) return pptxReason(locale, reason.slice(7));
  const mediaCode = /^Media decoding failed \((\d+)\)$/.exec(reason);
  if (mediaCode) return `媒体解码失败（错误代码 ${mediaCode[1]}）`;
  const mediaLimit = /^Media input must contain 1 to (\d+) bytes$/.exec(reason);
  if (mediaLimit) return `输入媒体的大小必须为 1 至 ${mediaLimit[1]} 字节`;
  const textNode =
    /^Unsupported text node: ([\p{L}_][\p{L}\p{M}\p{N}_.·-]*)$/u.exec(reason);
  if (textNode) return `暂不支持此文本节点：${textNode[1]}`;
  const animationAttribute =
    /^Unsupported animation (nextAc|evt|delay|dur|nodeType|type|calcmode|valueType|tm|val|origin|from|to|presetID|restart)$/.exec(
      reason,
    );
  if (animationAttribute)
    return `暂不支持此动画属性值：${animationAttribute[1]}`;
  const limit = /^Select up to (\d+) objects at a time$/.exec(reason);
  if (limit) return `一次最多可选择 ${limit[1]} 个对象`;
  if (reason.startsWith("This browser cannot decode "))
    return (
      "浏览器无法解码此媒体格式：" +
      reason.slice("This browser cannot decode ".length)
    );
  const cause = "A protected connector prevents moving its target: ";
  if (reason.startsWith(cause))
    return (
      "受保护的连接线阻止移动其目标：" +
      pptxReason(locale, reason.slice(cause.length))
    );
  const lock = /^(Object|Group member) operation is locked: (.+)$/.exec(reason);
  if (lock)
    return `${lock[1] === "Object" ? "对象" : "组内对象"}的操作已锁定：${pptxReason(locale, lock[2])}`;
  for (const [prefix, label] of detailPrefixes)
    if (reason.startsWith(prefix))
      return label + "：" + reason.slice(prefix.length);
  const element = /^(Missing|Duplicate) ([a-zA-Z_][\w.-]*)$/.exec(reason);
  if (element)
    return element[1] === "Missing"
      ? `缺少必需项：${element[2]}`
      : `存在重复项：${element[2]}`;
  const relationship = /^Invalid ([a-zA-Z_][\w.-]*) relationship$/.exec(reason);
  if (relationship) return `文档部件的引用关系无效：${relationship[1]}`;
  const count =
    /^(Presentation guides|Section slides|Slides) exceed (\d+)$/.exec(reason);
  if (count) {
    const label =
      count[1] === "Presentation guides"
        ? "辅助线"
        : count[1] === "Section slides"
          ? "节中的幻灯片"
          : "幻灯片";
    return `${label}数量超过 ${count[2]}`;
  }
  const note =
    /^Comments require nonempty text within (\d+) UTF-16 units$/.exec(reason);
  if (note) return `批注不能为空，且不能超过 ${note[1]} 个 UTF-16 编码单元`;
  const ink = /^Ink requires at most (\d+) points inside the slide$/.exec(
    reason,
  );
  if (ink) return `笔迹须位于幻灯片内，每批最多 ${ink[1]} 个采样点`;
  const imports =
    /^Imported pages require space in the\s*(\d+)-slide budget$/.exec(reason);
  if (imports) return `导入后幻灯片总数不能超过 ${imports[1]} 张`;
  const bounds =
    /^Numeric attribute (\S+) outside bounds (\S+) through (\S+)$/.exec(reason);
  if (bounds)
    return `数值属性 ${bounds[1]} 超出范围（${bounds[2]} 至 ${bounds[3]}）`;
  return reason;
}
