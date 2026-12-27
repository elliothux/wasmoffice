import type { HomeMessages } from "../types";
import { integrationSnippets } from "./snippets";

export const enHomeMessages: HomeMessages = {
  metadata: {
    title: "wasmoffice — The Office Engine for the Future",
    description:
      "Zero-dependency, embeddable, extensible, high-performance open-source Office SDK across every ecosystem.",
  },
  nav: {
    ariaLabel: "Primary navigation",
    examples: "Examples",
    docs: "Docs",
    github: "GitHub",
    languageLabel: "Switch language",
    currentLocale: "English",
    locales: [
      { code: "en", label: "English", active: true },
      { code: "zh", label: "简体中文" },
      { code: "ja", label: "日本語" },
      { code: "ko", label: "한국어" },
      { code: "es", label: "Español" },
    ],
    menuOpen: "Open menu",
    menuClose: "Close menu",
  },
  hero: {
    title: "The Office Engine for the Future",
    subtitle:
      "Zero-dependency, embeddable, extensible, high-performance open-source Office SDK",
    primaryCta: "Quick Start",
    installCmd: "npm i @wasmoffice/react",
    installTablistLabel: "Select install language",
    copiedLabel: "Copied",
  },
  demo: {
    openLocalFile: "Open File",
    editMode: "Edit",
    viewMode: "Read-only",
    fullscreen: "Fullscreen",
    tabs: [
      {
        id: "xlsx",
        label: "XLSX Sheets",
        sampleUrl: "/samples/financial-model.xlsx",
        sampleName: "financial-model.xlsx",
        playgroundHref: "/en/playground/xlsx/financial-model/",
        accent: "#34d399",
      },
      {
        id: "docx",
        label: "DOCX Docs",
        sampleUrl: "/samples/business-report.docx",
        sampleName: "business-report.docx",
        playgroundHref: "/en/playground/docx/business-report/",
        accent: "#60a5fa",
      },
      {
        id: "pptx",
        label: "PPTX Slides",
        sampleUrl: "/samples/product-pitch.pptx",
        sampleName: "product-pitch.pptx",
        playgroundHref: "/en/playground/pptx/product-pitch/",
        accent: "#fb923c",
      },
      {
        id: "pdf",
        label: "PDF",
        sampleUrl: "/samples/architecture-brief.pdf",
        sampleName: "architecture-brief.pdf",
        playgroundHref: "/en/playground/pdf/architecture-brief/",
        accent: "#f87171",
      },
    ],
  },
  integration: {
    heading: "Build Office Natively\nin Your Language",
    subheading:
      "Embed a customizable editor in your UI or process documents in batch on servers and native apps with a single install.",
    highlights: [
      {
        title: "Embed into your product UI in lines",
        description:
          "Skip rigid third-party iframes. Mount React, Vue, Svelte, Solid, or Web Components directly with custom toolbar slots, themes, and workflows.",
      },
      {
        title: "Consistent everywhere, zero dependencies",
        description:
          "Browsers, servers, and native targets share one high-performance core with no headless browser or transcoding service.",
      },
      {
        title: "Typed APIs built to extend",
        description:
          "From template filling and formula recalculation to format conversion, one typed command API powers plugins and AI workflows.",
      },
    ],
    tablistLabel: "Select language and runtime example",
    copyInstallTitle: "Click to copy install command",
    copyLabel: "Copy",
    copiedLabel: "Copied",
    snippets: integrationSnippets,
  },
  formats: {
    heading: "Four Formats, One Native Core",
    isoLabelSuffix: "2.5D isometric diagram",
    items: [
      {
        id: "docx",
        ext: "DOCX",
        name: "Documents",
        accentColor: "#60a5fa",
        tagline: "In-place layout, comments, template fill, and PDF export",
        examplePath: "/en/examples/docx/business-report/",
        docsPath: "/en/docs/formats/docx/",
      },
      {
        id: "xlsx",
        ext: "XLSX",
        name: "Spreadsheets",
        accentColor: "#34d399",
        tagline: "Live formula recalc, dynamic arrays, pivots, and charts",
        examplePath: "/en/examples/xlsx/financial-model/",
        docsPath: "/en/docs/formats/xlsx/",
      },
      {
        id: "pptx",
        ext: "PPTX",
        name: "Presentations",
        accentColor: "#fb923c",
        tagline: "Master layouts, vector shapes, and slideshow playback",
        examplePath: "/en/examples/pptx/product-pitch/",
        docsPath: "/en/docs/formats/pptx/",
      },
      {
        id: "pdf",
        ext: "PDF",
        name: "Documents",
        accentColor: "#f87171",
        tagline: "Full-text search, page editing, true redaction, and Office conversion",
        examplePath: "/en/examples/pdf/architecture-brief/",
        docsPath: "/en/docs/formats/pdf/",
      },
    ],
  },
  features: {
    heading: "Complete Capability Matrix for Developers",
    subheading:
      "From layout and rendering to headless SDKs, plugin extensions, real-time collaboration, and Agent tools across the document lifecycle.",
    items: [
      {
        id: "layout",
        title: "Unified Layout & Rendering Engine",
        description:
          "Cross-platform layout, glyph shaping, and retained-scene rendering deliver identical output on browser Canvas and offline rasterizers.",
        accentColor: "#69ecbf",
      },
      {
        id: "headless",
        title: "Headless SDK",
        description:
          "No DOM or browser required. Parse, edit, recalculate, and export in batch inside servers, Workers, and native processes.",
        accentColor: "#38bdf8",
      },
      {
        id: "components",
        title: "Component Slots & Multi-Target UI",
        description:
          "Ships Shadow DOM isolated default UI, React components, and Web Components with custom toolbars, themes, and native embeds.",
        accentColor: "#60a5fa",
      },
      {
        id: "formula",
        title: "Formula & Analytics Engine",
        description:
          "Supports dynamic arrays, cross-sheet dependency recalc, pivot tables, conditional formatting, Goal Seek, and custom functions.",
        accentColor: "#34d399",
      },
      {
        id: "streaming",
        title: "Streaming Large Files & Recovery",
        description:
          "HTTP range reads, partial edits on million-row sparse sheets, paged viewport reuse, and Worker crash-replay recovery.",
        accentColor: "#2dd4bf",
      },
      {
        id: "plugins",
        title: "Atomic Transactions & Plugins",
        description:
          "Multi-step edits commit and undo atomically, with plugin registration, custom embeds, and lossless fallback without plugins.",
        accentColor: "#fb923c",
      },
      {
        id: "ai",
        title: "AI Review & MCP Tools",
        description:
          "Built-in CLI and MCP tool catalog for document audits, dry-run diffs, and atomic writes after human approval.",
        accentColor: "#c084fc",
      },
      {
        id: "collab",
        title: "Real-Time Collab & Offline Merge",
        description:
          "Transaction-log sync, reconnect recovery, and concurrent offline merge preserving shared context and personal undo stacks.",
        accentColor: "#f59e0b",
      },
      {
        id: "formats",
        title: "Format Conversion & Importers",
        description:
          "Bidirectional DOCX / XLSX / PPTX / PDF conversion and print-grade export, extensible with Markdown, HTML, and custom importers.",
        accentColor: "#a78bfa",
      },
      {
        id: "diff",
        title: "Document Diff & Track Changes",
        description:
          "Structural diffing down to every change, complete with tracked revisions, comment threads, and content controls.",
        accentColor: "#818cf8",
      },
      {
        id: "security",
        title: "True Redaction & Signatures",
        description:
          "Physically purges sensitive text and image objects rather than masking them, plus PDF signature verification and incremental signing.",
        accentColor: "#f87171",
      },
      {
        id: "providers",
        title: "Host Providers & Ecosystem",
        description:
          "Standard provider hooks for searchable OCR, grammar checking, citation management, and hosted font assets.",
        accentColor: "#f472b6",
      },
    ],
  },
  cta: {
    heading: "The Office Engine for the Future",
    subheading:
      "Zero-dependency, embeddable, extensible, high-performance open-source Office SDK",
    primaryLabel: "Quick Start",
    secondaryLabel: "Examples",
  },
  footer: {
    tagline:
      "Zero-dependency, embeddable, extensible, high-performance open-source Office SDK",
    columns: [
      {
        title: "Product",
        links: [
          { label: "Live Examples", href: "/en/examples/" },
          { label: "DOCX Docs", href: "/en/examples/docx/business-report/" },
          { label: "XLSX Sheets", href: "/en/examples/xlsx/financial-model/" },
          { label: "PPTX Slides", href: "/en/examples/pptx/product-pitch/" },
          { label: "PDF", href: "/en/examples/pdf/architecture-brief/" },
        ],
      },
      {
        title: "Developers",
        links: [
          { label: "Quick Start", href: "/en/docs/get-started/" },
          { label: "React SDK", href: "/en/docs/sdks/react/" },
          { label: "Node.js SDK", href: "/en/docs/sdks/node/" },
          { label: "Standalone CLI", href: "/en/docs/sdks/cli/" },
          { label: "Language Bindings", href: "/en/docs/sdks/bindings/" },
          { label: "Compatibility", href: "/en/docs/reference/compatibility/" },
        ],
      },
      {
        title: "Open Source",
        links: [
          { label: "GitHub", href: "https://github.com/elliothux/wasmoffice" },
          { label: "Packages & Exports", href: "/en/docs/reference/packages/" },
          { label: "Architecture", href: "/en/docs/reference/architecture/" },
        ],
      },
    ],
    copyright: "© 2026 wasmoffice · Apache-2.0",
  },
};
