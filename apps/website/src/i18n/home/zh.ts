import type { HomeMessages } from "../types";
import { integrationSnippets } from "./snippets";

export const zhHomeMessages: HomeMessages = {
  metadata: {
    title: "wasmoffice — 面向未来的 Office 引擎",
    description:
      "零依赖、可嵌入、可拓展、全生态覆盖的高性能开源 Office SDK。",
  },
  nav: {
    ariaLabel: "主导航",
    examples: "示例",
    docs: "文档",
    github: "GitHub",
    languageLabel: "切换语言",
    currentLocale: "简体中文",
    locales: [
      { code: "zh", label: "简体中文", active: true },
      { code: "en", label: "English" },
      { code: "ja", label: "日本語" },
      { code: "ko", label: "한국어" },
      { code: "es", label: "Español" },
    ],
    menuOpen: "打开菜单",
    menuClose: "关闭菜单",
  },
  hero: {
    title: "面向未来的 Office 引擎",
    subtitle: "零依赖、可嵌入、可拓展、全生态覆盖的高性能开源 Office SDK",
    primaryCta: "快速开始",
    installCmd: "npm i @wasmoffice/react",
    installTablistLabel: "选择安装语言",
    copiedLabel: "已复制",
  },
  demo: {
    openLocalFile: "打开文件",
    editMode: "编辑",
    viewMode: "只读",
    fullscreen: "全屏",
    tabs: [
      {
        id: "xlsx",
        label: "XLSX 表格",
        sampleUrl: "/samples/financial-model.xlsx",
        sampleName: "financial-model.xlsx",
        playgroundHref: "/zh/playground/xlsx/financial-model/",
        accent: "#34d399",
      },
      {
        id: "docx",
        label: "DOCX 文档",
        sampleUrl: "/samples/business-report.docx",
        sampleName: "business-report.docx",
        playgroundHref: "/zh/playground/docx/business-report/",
        accent: "#60a5fa",
      },
      {
        id: "pptx",
        label: "PPTX 演示",
        sampleUrl: "/samples/product-pitch.pptx",
        sampleName: "product-pitch.pptx",
        playgroundHref: "/zh/playground/pptx/product-pitch/",
        accent: "#fb923c",
      },
      {
        id: "pdf",
        label: "PDF 文档",
        sampleUrl: "/samples/architecture-brief.pdf",
        sampleName: "architecture-brief.pdf",
        playgroundHref: "/zh/playground/pdf/architecture-brief/",
        accent: "#f87171",
      },
    ],
  },
  integration: {
    heading: "用你熟悉的语言，\n原生构建 Office",
    subheading:
      "无论是嵌入可定制的前端编辑器，还是在服务端与原生应用中批量处理文档，一行安装即可开箱上手。",
    highlights: [
      {
        title: "几行代码，即刻嵌入产品 UI",
        description:
          "告别僵硬的第三方 iframe，直接挂载 React、Vue、Svelte、Solid 或 Web Components，自由定制工具栏插槽、主题与交互流。",
      },
      {
        title: "跨语言一致，无外部依赖",
        description:
          "浏览器、服务端与原生端共享同一高性能核心，无需部署转码服务或无头浏览器，数据全程本地可控。",
      },
      {
        title: "清晰类型接口，轻松面向未来扩展",
        description:
          "从模板填充、公式重算到格式互转，一套强类型命令 API 贯通全格式，无缝衔接插件与 AI 工作流。",
      },
    ],
    tablistLabel: "选择语言与运行时示例",
    copyInstallTitle: "点击复制安装命令",
    copyLabel: "复制",
    copiedLabel: "已复制",
    snippets: integrationSnippets,
  },
  formats: {
    heading: "四大格式，原生一体",
    isoLabelSuffix: "2.5D 等距示意图",
    items: [
      {
        id: "docx",
        ext: "DOCX",
        name: "文字文档",
        accentColor: "#60a5fa",
        tagline: "原位排版、批注修订、模板填充与一键导出 PDF",
        examplePath: "/zh/examples/docx/business-report/",
        docsPath: "/zh/docs/formats/docx/",
      },
      {
        id: "xlsx",
        ext: "XLSX",
        name: "电子表格",
        accentColor: "#34d399",
        tagline: "实时公式重算、动态数组、透视表与图表渲染",
        examplePath: "/zh/examples/xlsx/financial-model/",
        docsPath: "/zh/docs/formats/xlsx/",
      },
      {
        id: "pptx",
        ext: "PPTX",
        name: "演示文稿",
        accentColor: "#fb923c",
        tagline: "母版版式继承、矢量图形编排与幻灯片放映",
        examplePath: "/zh/examples/pptx/product-pitch/",
        docsPath: "/zh/docs/formats/pptx/",
      },
      {
        id: "pdf",
        ext: "PDF",
        name: "文档",
        accentColor: "#f87171",
        tagline: "全文检索、页面重排、真实脱敏与转 Office",
        examplePath: "/zh/examples/pdf/architecture-brief/",
        docsPath: "/zh/docs/formats/pdf/",
      },
    ],
  },
  features: {
    heading: "面向开发者的完整能力矩阵",
    subheading:
      "从排版渲染引擎、Headless SDK 到插件扩展、实时协作与 Agent 工具，覆盖文档全生命周期。",
    items: [
      {
        id: "layout",
        title: "统一排版与渲染引擎",
        description:
          "自研跨端布局、字形塑形与保留场景渲染，浏览器 Canvas 与原生离线光栅化输出完全一致。",
        accentColor: "#69ecbf",
      },
      {
        id: "headless",
        title: "Headless 无头 SDK",
        description:
          "不依赖 DOM 或浏览器，可在服务端、Worker 与原生进程中批量解析、编辑、计算与导出。",
        accentColor: "#38bdf8",
      },
      {
        id: "components",
        title: "组件插槽与多端适配",
        description:
          "提供 Shadow DOM 隔离的默认 UI、React 组件与 Web Components，支持自定义工具栏、主题与原生端嵌入。",
        accentColor: "#60a5fa",
      },
      {
        id: "formula",
        title: "公式与数据分析引擎",
        description:
          "支持动态数组、跨表依赖重算、数据透视表、条件格式、Goal Seek 与自定义函数批量求值。",
        accentColor: "#34d399",
      },
      {
        id: "streaming",
        title: "流式大文件与崩溃恢复",
        description:
          "支持 HTTP 区间按需读取、百万级稀疏大表局部编辑、分页视口复用与 Worker 异常重放恢复。",
        accentColor: "#2dd4bf",
      },
      {
        id: "plugins",
        title: "原子事务与插件扩展",
        description:
          "多步操作按原子批次提交与撤销，支持插件注册、自定义嵌入对象及无插件降级保真读写。",
        accentColor: "#fb923c",
      },
      {
        id: "ai",
        title: "AI 审阅与 MCP 工具",
        description:
          "原生提供 CLI 与 MCP 授权工具目录，支持文档问题审计、改动预演与人工确认后原子写入。",
        accentColor: "#c084fc",
      },
      {
        id: "collab",
        title: "实时协作与离线合并",
        description:
          "基于事务日志同步、断线恢复与离线并发合并，完整保留多人编辑上下文与独立个人撤销栈。",
        accentColor: "#f59e0b",
      },
      {
        id: "formats",
        title: "多格式转换与按需导入",
        description:
          "支持 DOCX / XLSX / PPTX / PDF 双向转换与印刷级导出，按需扩展 Markdown、HTML 及外部导入器。",
        accentColor: "#a78bfa",
      },
      {
        id: "diff",
        title: "文档对比与审阅追踪",
        description:
          "结构化比对文档并精确定位每一处差异，完整支持原位修订追踪、批注线程与内容控件。",
        accentColor: "#818cf8",
      },
      {
        id: "security",
        title: "真实脱敏与数字签名",
        description:
          "物理清理敏感文本与图像对象而非表面遮盖，支持 PDF 验签覆盖检查与宿主签名器增量签署。",
        accentColor: "#f87171",
      },
      {
        id: "providers",
        title: "宿主服务与生态扩展",
        description:
          "预留标准 Provider 接口，可灵活接入 OCR 扫描页可搜索化、语法校对、引文管理与字体资产托管。",
        accentColor: "#f472b6",
      },
    ],
  },
  cta: {
    heading: "面向未来的 Office 引擎",
    subheading: "零依赖、可嵌入、可拓展、全生态覆盖的高性能开源 Office SDK",
    primaryLabel: "快速开始",
    secondaryLabel: "示例",
  },
  footer: {
    tagline: "零依赖、可嵌入、可拓展、全生态覆盖的高性能开源 Office SDK",
    columns: [
      {
        title: "产品",
        links: [
          { label: "在线示例", href: "/zh/examples/" },
          { label: "DOCX 文档", href: "/zh/examples/docx/business-report/" },
          { label: "XLSX 表格", href: "/zh/examples/xlsx/financial-model/" },
          { label: "PPTX 演示", href: "/zh/examples/pptx/product-pitch/" },
          { label: "PDF 文档", href: "/zh/examples/pdf/architecture-brief/" },
        ],
      },
      {
        title: "开发者",
        links: [
          { label: "快速开始", href: "/zh/docs/get-started/" },
          { label: "React SDK", href: "/zh/docs/sdks/react/" },
          { label: "Node.js SDK", href: "/zh/docs/sdks/node/" },
          { label: "独立原生 CLI", href: "/zh/docs/sdks/cli/" },
          { label: "多语言绑定", href: "/zh/docs/sdks/bindings/" },
          { label: "兼容性与边界", href: "/zh/docs/reference/compatibility/" },
        ],
      },
      {
        title: "开源",
        links: [
          { label: "GitHub", href: "https://github.com/elliothux/wasmoffice" },
          { label: "包与子路径", href: "/zh/docs/reference/packages/" },
          { label: "架构文档", href: "/zh/docs/reference/architecture/" },
        ],
      },
    ],
    copyright: "© 2026 wasmoffice · Apache-2.0",
  },
};
