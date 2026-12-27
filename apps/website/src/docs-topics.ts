import type {
  StarlightSidebarTopicsUserConfig,
  StarlightSidebarTopicsUserOptions,
} from "starlight-sidebar-topics";
import { docsLocales } from "./i18n/config";

type LocalizedLabels = {
  en: string;
  zh: string;
  "zh-CN": string;
};

type SidebarTranslations = {
  "zh-CN": string;
};

type NavigationNode =
  | { label: string; translations: SidebarTranslations; route: string }
  | {
      collapsed?: boolean;
      icon: string;
      items: NavigationNode[];
      label: string;
      translations: SidebarTranslations;
    };

type TopicScope = { nested?: boolean; prefix: string };

type TopicDefinition = {
  icon: string;
  id: string;
  label: LocalizedLabels;
  link: string;
  items: NavigationNode[];
  scope: TopicScope[];
};

type TopicSidebarItem =
  | { label: string; translations: SidebarTranslations; slug: string }
  | {
      collapsed: boolean;
      items: TopicSidebarItem[];
      label: string;
      translations: SidebarTranslations;
    };

const topicIcons = {
  start: "i-tabler:rocket",
  formats: "i-tabler:files",
  sdks: "i-tabler:code",
  reference: "i-tabler:book-2",
} as const;

const groupIcons = {
  start: "i-tabler:flag",
  formats: "i-tabler:layout-grid",
  sdks: "i-tabler:packages",
  reference: "i-tabler:braces",
} as const;

export const docsNavigationIconClasses = [
  "i-tabler:home",
  "i-tabler:player-play",
  ...Object.values(topicIcons),
  ...Object.values(groupIcons),
];

const labels = (en: string, zh: string): LocalizedLabels => ({
  en,
  zh,
  "zh-CN": zh,
});

const tr = (zh: string): SidebarTranslations => ({ "zh-CN": zh });

const link = (
  label: string,
  translations: SidebarTranslations,
  route: string,
): NavigationNode => ({
  label,
  translations,
  route,
});

const group = (
  label: string,
  translations: SidebarTranslations,
  icon: string,
  items: NavigationNode[],
  collapsed = false,
): NavigationNode => ({ collapsed, icon, items, label, translations });

const topics: TopicDefinition[] = [
  {
    icon: topicIcons.start,
    id: "start",
    label: labels("Start", "开始"),
    link: "",
    items: [
      group("Quick Start", tr("快速开始"), groupIcons.start, [
        link("Overview", tr("文档总览"), ""),
        link("Install & First Document", tr("安装与跑通首个文档"), "/get-started"),
        link(
          "Static Assets & wasmoffice-assets",
          tr("静态资产与 wasmoffice-assets"),
          "/assets",
        ),
        link("Deployment & CSP", tr("部署与 CSP 配置"), "/deployment"),
      ]),
    ],
    scope: [
      { prefix: "" },
      { prefix: "/get-started" },
      { prefix: "/assets" },
      { prefix: "/deployment" },
    ],
  },
  {
    icon: topicIcons.formats,
    id: "formats",
    label: labels("Formats", "格式能力"),
    link: "/formats",
    items: [
      group("Document Formats", tr("四类文档格式"), groupIcons.formats, [
        link("Formats Overview", tr("格式能力总览"), "/formats"),
        link("DOCX Documents", tr("DOCX 文字文档"), "/formats/docx"),
        link("XLSX Spreadsheets", tr("XLSX 电子表格"), "/formats/xlsx"),
        link("PPTX Presentations", tr("PPTX 演示文稿"), "/formats/pptx"),
        link("PDF Documents", tr("PDF 文档"), "/formats/pdf"),
      ]),
    ],
    scope: [{ nested: true, prefix: "/formats" }],
  },
  {
    icon: topicIcons.sdks,
    id: "sdks",
    label: labels("SDKs", "开发接入"),
    link: "/sdks/react",
    items: [
      group("SDKs & Runtime", tr("SDK 与运行时"), groupIcons.sdks, [
        link("React SDK", tr("React SDK"), "/sdks/react"),
        link(
          "Web & Headless Worker",
          tr("Web 与 Headless Worker"),
          "/sdks/web",
        ),
        link("Node.js SDK", tr("Node.js SDK"), "/sdks/node"),
        link("Standalone CLI", tr("独立原生 CLI"), "/sdks/cli"),
        link(
          "Language Bindings & MoonBit",
          tr("多语言绑定与 MoonBit"),
          "/sdks/bindings",
        ),
        link(
          "Collaboration SDK",
          tr("实时协作 SDK"),
          "/sdks/collaboration",
        ),
        link(
          "Engine Loading & Recovery",
          tr("引擎加载与崩溃恢复"),
          "/sdks/runtime",
        ),
      ]),
    ],
    scope: [{ nested: true, prefix: "/sdks" }],
  },
  {
    icon: topicIcons.reference,
    id: "reference",
    label: labels("Reference", "参考"),
    link: "/reference/packages",
    items: [
      group("Engineering & Limits", tr("工程与边界"), groupIcons.reference, [
        link("Packages & Exports", tr("包与子路径索引"), "/reference/packages"),
        link(
          "Compatibility & Limits",
          tr("兼容性矩阵与限制"),
          "/reference/compatibility",
        ),
        link(
          "Architecture & Roadmap",
          tr("架构与多语言路线图"),
          "/reference/architecture",
        ),
      ]),
    ],
    scope: [{ nested: true, prefix: "/reference" }],
  },
];

function docsSlug(route: string): string {
  const clean = route.replace(/^\/+|\/+$/g, "");
  return clean ? `docs/${clean}` : "docs";
}

function docsTopicLink(route: string): string {
  const clean = route.replace(/^\/+|\/+$/g, "");
  return clean ? `/docs/${clean}/` : "/docs/";
}

function docsScopeId(locale: string, route: string): string {
  const clean = route.replace(/^\/+|\/+$/g, "");
  return clean ? `/${locale}/docs/${clean}` : `/${locale}/docs`;
}

function toSidebarItem(node: NavigationNode): TopicSidebarItem {
  if ("route" in node) {
    return {
      label: node.label,
      translations: node.translations,
      slug: docsSlug(node.route),
    };
  }
  return {
    collapsed: node.collapsed ?? false,
    items: node.items.map(toSidebarItem),
    label: node.label,
    translations: node.translations,
  };
}

export const docsSidebarTopics = topics.map((topic) => ({
  icon: topic.icon,
  id: topic.id,
  items: topic.items.map(toSidebarItem),
  label: topic.label,
  link: docsTopicLink(topic.link),
})) satisfies StarlightSidebarTopicsUserConfig;

export const docsSidebarTopicOptions = {
  topics: Object.fromEntries(
    topics.map((topic) => [
      topic.id,
      docsLocales.flatMap((locale) =>
        topic.scope.flatMap(({ nested, prefix }) => {
          const id = docsScopeId(locale, prefix);
          return nested ? [id, `${id}/**/*`] : [id];
        }),
      ),
    ]),
  ),
} satisfies StarlightSidebarTopicsUserOptions;

export function docsSidebarGroupIcon(label: string): string | undefined {
  for (const topic of topics) {
    const node = topic.items.find(
      (item) =>
        !("route" in item) &&
        (item.label === label ||
          Object.values(item.translations).includes(label)),
    );
    if (node && !("route" in node)) return node.icon;
  }
  return undefined;
}
