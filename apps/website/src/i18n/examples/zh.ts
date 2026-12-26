import type { ExampleLocaleBundle } from "./types";

export const zhExampleBundle: ExampleLocaleBundle = {
  categories: {
    all: { label: "全部案例", description: "覆盖四类格式、UI 定制与无头批处理" },
    docx: { label: "DOCX 文档", description: "报告、合同模板与空白编辑" },
    xlsx: { label: "XLSX 表格", description: "财务模型、公式重算与销售汇总" },
    pptx: { label: "PPTX 演示", description: "产品路演与工程复盘演示稿" },
    pdf: { label: "PDF 文档", description: "阅读检索、页面整理与脱敏核查" },
    sdk: { label: "SDK 与定制", description: "slots 插槽与 CSS 变量换肤" },
    headless: { label: "无头与零上传", description: "本地文件打开器与 Node.js 批处理" },
  },
  cases: {
    "docx/business-report": {
      title: "产品架构与性能白皮书",
      summary: "多段落中文 DOCX 文档，支持原位输入、中文 IME、撤销重做与同布局 PDF 导出。",
      tags: ["DOCX", "CJK 排版", "PDF 导出"],
      metrics: "WasmGC 本地渲染 · 零上传",
      whatToTry: [
        "直接在正文中输入中文与英文混排内容，观察光标与分页实时更新。",
        "使用顶部工具栏调整加粗、字号或撤销重做，确认无需刷新页面。",
        "点击保存并导出 PDF，打开 DevTools Network 验证文件未上传至任何服务器。",
      ],
    },
    "docx/contract-review": {
      title: "服务协议模板与审阅",
      summary: "由 Node.js SDK fillTemplate 自动填充占位符后生成，可在浏览器中继续批注与修订。",
      tags: ["模板填充", "批注修订", "跨端往返"],
      metrics: "Node 生成 → Web 编辑往返",
      whatToTry: [
        "检查甲方、合同编号与生效日期等已填充字段，尝试继续修改正文条款。",
        "切换到只读模式，确认编辑命令在浏览器边界被安全拦截。",
        "保存下载修改后的 DOCX，可直接在 LibreOffice 或 Word 中重开核对。",
      ],
    },
    "docx/blank-editor": {
      title: "新建空白 DOCX 文档",
      summary: "传入 blank: true 在浏览器核心内直接初始化空白 OOXML 文档，无需下载任何模板文件。",
      tags: ["空白新建", "OOXML", "离线可用"],
      metrics: "零样本请求 · 核心直接创建",
      whatToTry: [
        "输入多段内容并应用标题样式，体验从零创建的文档会话。",
        "保存导出为原生 .docx 字节流并下载到本地。",
        "切换明暗主题，观察文档纸张颜色不受编辑器外壳主题影响。",
      ],
    },
    "xlsx/financial-model": {
      title: "SaaS 季度财务模型",
      summary: "包含订阅收入、成本、净利润、SUM / AVERAGE 与净利率公式的真实电子表格模型。",
      tags: ["公式重算", "财务模型", "脏区绘制"],
      metrics: "多公式依赖链 · 实时重算",
      whatToTry: [
        "选中 B4（Q1 订阅收入）将 180 改为 300，按 Enter 观察 B6、B8、F4、F6、F8 与 F10 自动联动。",
        "点击 F10（全年净利率）检查公式栏中的表达式 =F8/F6。",
        "保存导出 XLSX 副本，确认计算结果与公式结构均完整保留。",
      ],
    },
    "xlsx/sales-analysis": {
      title: "区域季度销售达成分析",
      summary: "展示区域目标、实际成交与达成率自动计算公式，适合嵌入 BI 或运营后台。",
      tags: ["运营报表", "达成率公式", "XLSX → PDF"],
      metrics: "核心计算与视图分离",
      whatToTry: [
        "修改任意区域的实际成交金额（C4:C7），观察达成率（D4:D7）与合计行同步变化。",
        "尝试在空单元格输入新公式（如 =MAX(C4:C7)）验证即时求值。",
        "打开只读模式体验受控报表预览效果。",
      ],
    },
    "xlsx/blank-workbook": {
      title: "新建空白工作簿",
      summary: "使用 blank: true 在浏览器 Worker 中秒级初始化空白 XLSX 工作簿。",
      tags: ["空白新建", "公式引擎", "OffscreenCanvas"],
      metrics: "纯浏览器核心创建",
      whatToTry: [
        "在 A1、A2 输入数字，在 A3 输入 =SUM(A1:A2) 并按 Enter。",
        "新增或重命名工作表，测试撤销与重做历史。",
        "打开本地 .csv 或 .tsv 文件对比分隔文本导入体验。",
      ],
    },
    "pptx/product-pitch": {
      title: "产品演示文稿编辑器",
      summary: "加载独立的 pptx.wasm 引擎与 Worker，支持母版版式、形状文字编辑、放映与静态 PDF。",
      tags: ["主题继承", "图形变换", "幻灯片放映"],
      metrics: "独立 pptx.wasm 按需加载",
      whatToTry: [
        "新建多张幻灯片并插入形状或文本框，拖动调整位置与尺寸。",
        "也可以点击顶部「打开文件」拖入你自己的 .pptx 演示稿进行本地编辑。",
        "尝试导出静态 PDF 并检查版面与对象层级。",
      ],
    },
    "pptx/quarterly-review": {
      title: "工程季度复盘稿",
      summary: "演示 PPTX 会话的页面管理、撤销重做、本地保存与对象交互锁行为。",
      tags: ["页面管理", "PPTX → PDF", "本地保存"],
      metrics: "Worker 离屏渲染与缩略图缓存",
      whatToTry: [
        "在右侧/顶部工具中切换主题样式，插入文本与几何图形。",
        "观察编辑后左侧缩略图在空闲间隙异步更新。",
        "点击全屏 Playground 获得无干扰演示创作空间。",
      ],
    },
    "pdf/architecture-brief": {
      title: "架构简报 PDF 阅读与检索",
      summary: "由同一核心从 DOCX 导出而成，支持源坐标渲染、全文检索、页面整理与批注表单。",
      tags: ["源对象图", "全文检索", "页面旋转"],
      metrics: "DOCX → PDF 同核心输出",
      whatToTry: [
        "使用搜索功能查找文档中的关键词（如 MoonBit、WasmGC）。",
        "尝试旋转当前页面或插入批注，体验源对象图局部事务修改。",
        "保存下载修改后的 PDF 文件，确认无外部服务端参与。",
      ],
    },
    "pdf/release-checklist": {
      title: "安全发布与脱敏核查单",
      summary: "演示 PDF 批注、页面整理与真实脱敏（Redaction）流程，脱敏输出会彻底清理底层内容。",
      tags: ["真实脱敏", "批注", "PDF 整理"],
      metrics: "独立清理输出路径",
      whatToTry: [
        "定位示例邮箱 demo@example.invalid，体验文字选择与批注标记。",
        "打开页面整理面板检查旋转与重排操作。",
        "也可以通过本地文件打开任意多页 PDF 测试加载与检索。",
      ],
    },
    "sdk/custom-toolbar-slots": {
      title: "自定义 Toolbar 与 slots 插槽",
      summary: "不依赖 iframe：使用 slots.toolbar 替换默认工具栏，并直接通过 EditorCommand API 驱动核心命令。",
      tags: ["slots", "非 iframe", "命令订阅"],
      metrics: "完全可组合的 React 19 外壳",
      whatToTry: [
        "点击上方自定义的翡翠色工具栏按钮（加粗、斜体、撤销、保存），均直接调用核心命令。",
        "切换到「源码」标签查看 slots.toolbar 的完整实现代码。",
        "观察编辑区域与自定义工具栏共享同一个 ShadowRoot 与文档会话。",
      ],
    },
    "sdk/custom-theme-vars": {
      title: "CSS 变量动态换肤",
      summary: "在宿主容器设置 --wasmoffice-editor-* CSS 变量，无需修改源码或安装 Tailwind 即可定制配色与密度。",
      tags: ["Shadow DOM", "主题变量", "样式隔离"],
      metrics: "UI 主题不影响文档真实色彩",
      whatToTry: [
        "点击工作台顶部的主题预设按钮（翡翠暗黑 / 琥珀暖色 / 青蓝科技 / 宽松密度）实时切换。",
        "确认文档单元格与公式纸张色彩保持不变，仅编辑器外壳变量生效。",
        "切换到「源码」查看完整 CSS 变量清单。",
      ],
    },
    "headless/local-exchange": {
      title: "本地文件即时打开与转换器",
      summary: "拖入任意本地 .docx / .xlsx / .pptx / .pdf 文件，完全在浏览器 WasmGC 内解析、编辑与另存，零上传。",
      badge: "零上传",
      tags: ["本地拖拽", "四格式自动识别", "隐私安全"],
      metrics: "文件永不离开本机浏览器",
      whatToTry: [
        "打开浏览器 DevTools 的 Network 面板，确认整个流程没有任何文件上传请求。",
        "拖入你本地的任意 DOCX、XLSX、CSV、PPTX 或 PDF 文件，会自动识别并切换到对应单格式引擎。",
        "编辑后点击保存即可将新版本直接下载到本地磁盘。",
      ],
    },
    "headless/node-batch": {
      title: "Node.js >=24 无头批处理与导出 PDF",
      summary: "零无头浏览器、零 LibreOffice：直接在 Node.js 进程内通过 WasmGC 填充模板、重算公式并输出 PDF。",
      tags: ["Node 24+ ESM", "无 UI", "批处理"],
      metrics: "与浏览器共享同一套 WasmGC 引擎",
      whatToTry: [
        "切换到「源码」标签复制完整的 Node.js >=24 ESM 批处理脚本（四格式创建、改写、公式重算与 PDF 导出）。",
        "在「预览」视图中直接查看该脚本生成的 SaaS 财务模型结果。",
        "参考文档中的 Node.js SDK 章节了解有界 Worker 池与流式保存选项。",
      ],
    },
  },
};
