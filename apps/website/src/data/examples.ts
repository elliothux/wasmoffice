import type { Locale } from "../i18n/config";
import { getExampleLocaleBundle } from "../i18n/examples";
import type { FormatId } from "../i18n/types";

export type ExampleCategoryId =
  | "docx"
  | "xlsx"
  | "pptx"
  | "pdf"
  | "sdk"
  | "headless";

export interface ExampleSourceFile {
  readonly path: string;
  readonly language: string;
  readonly content: string;
}

export interface ExampleCategory {
  readonly id: ExampleCategoryId | "all";
  readonly label: string;
  readonly description: string;
  readonly accent: string;
}

export interface ExampleCase {
  readonly category: ExampleCategoryId;
  readonly slug: string;
  readonly format: FormatId;
  readonly title: string;
  readonly summary: string;
  readonly badge: string;
  readonly tags: readonly string[];
  readonly metrics: string;
  readonly mode:
    | "sample"
    | "blank"
    | "custom-slots"
    | "custom-theme"
    | "local-exchange"
    | "node-guide";
  readonly sampleUrl?: string;
  readonly sampleName?: string;
  readonly accent: string;
  readonly whatToTry: readonly string[];
  readonly related: readonly string[];
  readonly sourceFiles: readonly ExampleSourceFile[];
}

interface ExampleCategoryBase {
  readonly id: ExampleCategoryId | "all";
  readonly accent: string;
}

interface ExampleCaseBase {
  readonly category: ExampleCategoryId;
  readonly slug: string;
  readonly format: FormatId;
  readonly badge: string;
  readonly mode: ExampleCase["mode"];
  readonly sampleUrl?: string;
  readonly sampleName?: string;
  readonly accent: string;
  readonly related: readonly string[];
  readonly sourceFiles: readonly ExampleSourceFile[];
}

const EXAMPLE_CATEGORY_BASES: readonly ExampleCategoryBase[] = [
  { id: "all", accent: "#69ecbf" },
  { id: "docx", accent: "#4592ed" },
  { id: "xlsx", accent: "#09bc8a" },
  { id: "pptx", accent: "#eb7644" },
  { id: "pdf", accent: "#f87171" },
  { id: "sdk", accent: "#69ecbf" },
  { id: "headless", accent: "#38bdf8" },
];

function reactSampleFiles(
  componentName: string,
  pkg: string,
  sampleName: string,
  extraProps = "",
): readonly ExampleSourceFile[] {
  return [
    {
      path: "src/App.tsx",
      language: "tsx",
      content: `import { useEffect, useRef, useState } from "react";
import { ${componentName}, type MountedEditor } from "${pkg}";

export function App() {
  const editorRef = useRef<MountedEditor>(null);
  const [bytes, setBytes] = useState<Uint8Array>();

  useEffect(() => {
    void fetch("/samples/${sampleName}")
      .then((res) => res.arrayBuffer())
      .then((buf) => setBytes(new Uint8Array(buf)));
  }, []);

  if (!bytes) return <p>Loading sample…</p>;

  return (
    <div style={{ height: "100vh" }}>
      <${componentName}
        ref={editorRef}
        document={{ name: "${sampleName}", bytes }}
        locale="en-US"
        theme="dark"
        recovery={false}${extraProps}
        onSave={async (saved) => {
          console.log("Saved:", saved.name, saved.bytes?.byteLength);
        }}
      />
    </div>
  );
}
`,
    },
    {
      path: "src/main.tsx",
      language: "tsx",
      content: `import { StrictMode } from "react";
import { createRoot } from "react-dom/client";
import { App } from "./App";

createRoot(document.getElementById("root")!).render(
  <StrictMode>
    <App />
  </StrictMode>,
);
`,
    },
    {
      path: "package.json",
      language: "json",
      content: `{
  "name": "wasmoffice-example",
  "private": true,
  "type": "module",
  "scripts": {
    "dev": "vite",
    "build": "vite build"
  },
  "dependencies": {
    "@wasmoffice/react": "0.0.4",
    "@wasmoffice/ui": "0.0.4",
    "@wasmoffice/wasm": "0.0.4",
    "react": "^19.0.0",
    "react-dom": "^19.0.0"
  }
}
`,
    },
  ];
}

const EXAMPLE_CASE_BASES: readonly ExampleCaseBase[] = [
  {
    category: "docx",
    slug: "business-report",
    format: "docx",
    badge: "DOCX",
    mode: "sample",
    sampleUrl: "/samples/business-report.docx",
    sampleName: "business-report.docx",
    accent: "#4592ed",
    related: ["docx/contract-review", "sdk/custom-toolbar-slots", "pdf/architecture-brief"],
    sourceFiles: reactSampleFiles(
      "DocxEditor",
      "@wasmoffice/react/docx",
      "business-report.docx",
    ),
  },
  {
    category: "docx",
    slug: "contract-review",
    format: "docx",
    badge: "DOCX",
    mode: "sample",
    sampleUrl: "/samples/contract-review.docx",
    sampleName: "contract-review.docx",
    accent: "#4592ed",
    related: ["docx/business-report", "headless/node-batch", "docx/blank-editor"],
    sourceFiles: reactSampleFiles(
      "DocxEditor",
      "@wasmoffice/react/docx",
      "contract-review.docx",
    ),
  },
  {
    category: "docx",
    slug: "blank-editor",
    format: "docx",
    badge: "DOCX",
    mode: "blank",
    sampleName: "untitled.docx",
    accent: "#4592ed",
    related: ["docx/business-report", "xlsx/blank-workbook", "sdk/custom-theme-vars"],
    sourceFiles: [
      {
        path: "src/App.tsx",
        language: "tsx",
        content: `import { DocxEditor } from "@wasmoffice/react/docx";

export function App() {
  return (
    <div style={{ height: "100vh" }}>
      <DocxEditor
        document={{ name: "untitled.docx", blank: true }}
        locale="en-US"
        theme="dark"
        recovery={false}
      />
    </div>
  );
}
`,
      },
      {
        path: "package.json",
        language: "json",
        content: `{
  "dependencies": {
    "@wasmoffice/react": "0.0.4",
    "@wasmoffice/ui": "0.0.4",
    "@wasmoffice/wasm": "0.0.4"
  }
}
`,
      },
    ],
  },
  {
    category: "xlsx",
    slug: "financial-model",
    format: "xlsx",
    badge: "XLSX",
    mode: "sample",
    sampleUrl: "/samples/financial-model.xlsx",
    sampleName: "financial-model.xlsx",
    accent: "#09bc8a",
    related: ["xlsx/sales-analysis", "xlsx/blank-workbook", "headless/node-batch"],
    sourceFiles: reactSampleFiles(
      "XlsxEditor",
      "@wasmoffice/react/xlsx",
      "financial-model.xlsx",
    ),
  },
  {
    category: "xlsx",
    slug: "sales-analysis",
    format: "xlsx",
    badge: "XLSX",
    mode: "sample",
    sampleUrl: "/samples/sales-analysis.xlsx",
    sampleName: "sales-analysis.xlsx",
    accent: "#09bc8a",
    related: ["xlsx/financial-model", "sdk/custom-theme-vars", "xlsx/blank-workbook"],
    sourceFiles: reactSampleFiles(
      "XlsxEditor",
      "@wasmoffice/react/xlsx",
      "sales-analysis.xlsx",
    ),
  },
  {
    category: "xlsx",
    slug: "blank-workbook",
    format: "xlsx",
    badge: "XLSX",
    mode: "blank",
    sampleName: "workbook.xlsx",
    accent: "#09bc8a",
    related: ["xlsx/financial-model", "docx/blank-editor", "headless/local-exchange"],
    sourceFiles: [
      {
        path: "src/App.tsx",
        language: "tsx",
        content: `import { XlsxEditor } from "@wasmoffice/react/xlsx";

export function App() {
  return (
    <div style={{ height: "100vh" }}>
      <XlsxEditor
        document={{ name: "workbook.xlsx", blank: true }}
        locale="en-US"
        theme="dark"
        recovery={false}
      />
    </div>
  );
}
`,
      },
    ],
  },
  {
    category: "pptx",
    slug: "product-pitch",
    format: "pptx",
    badge: "PPTX",
    mode: "sample",
    sampleUrl: "/samples/product-pitch.pptx",
    sampleName: "product-pitch.pptx",
    accent: "#eb7644",
    related: ["pptx/quarterly-review", "headless/local-exchange", "sdk/custom-toolbar-slots"],
    sourceFiles: reactSampleFiles(
      "PptxEditor",
      "@wasmoffice/react/pptx",
      "product-pitch.pptx",
    ),
  },
  {
    category: "pptx",
    slug: "quarterly-review",
    format: "pptx",
    badge: "PPTX",
    mode: "sample",
    sampleUrl: "/samples/quarterly-review.pptx",
    sampleName: "quarterly-review.pptx",
    accent: "#eb7644",
    related: ["pptx/product-pitch", "pdf/architecture-brief", "docx/business-report"],
    sourceFiles: reactSampleFiles(
      "PptxEditor",
      "@wasmoffice/react/pptx",
      "quarterly-review.pptx",
    ),
  },
  {
    category: "pdf",
    slug: "architecture-brief",
    format: "pdf",
    badge: "PDF",
    mode: "sample",
    sampleUrl: "/samples/architecture-brief.pdf",
    sampleName: "architecture-brief.pdf",
    accent: "#eac66a",
    related: ["pdf/release-checklist", "docx/business-report", "headless/local-exchange"],
    sourceFiles: reactSampleFiles(
      "PdfEditor",
      "@wasmoffice/react/pdf",
      "architecture-brief.pdf",
    ),
  },
  {
    category: "pdf",
    slug: "release-checklist",
    format: "pdf",
    badge: "PDF",
    mode: "sample",
    sampleUrl: "/samples/release-checklist.pdf",
    sampleName: "release-checklist.pdf",
    accent: "#eac66a",
    related: ["pdf/architecture-brief", "headless/local-exchange", "docx/contract-review"],
    sourceFiles: reactSampleFiles(
      "PdfEditor",
      "@wasmoffice/react/pdf",
      "release-checklist.pdf",
    ),
  },
  {
    category: "sdk",
    slug: "custom-toolbar-slots",
    format: "docx",
    badge: "SDK",
    mode: "custom-slots",
    sampleUrl: "/samples/business-report.docx",
    sampleName: "business-report.docx",
    accent: "#69ecbf",
    related: ["sdk/custom-theme-vars", "docx/business-report", "headless/node-batch"],
    sourceFiles: [
      {
        path: "src/App.tsx",
        language: "tsx",
        content: `import { DocxEditor } from "@wasmoffice/react/docx";
import type { EditorSlotContext } from "@wasmoffice/ui/types";

function CustomToolbar(ctx: EditorSlotContext) {
  const exec = (id: string) => {
    const snap = ctx.commands.getSnapshot(id);
    if (snap && snap.enabled) void ctx.commands.execute(id);
  };
  return (
    <div style={{ display: "flex", gap: 8, padding: "8px 14px", background: "#041510" }}>
      <button onClick={() => exec("undo")}>Undo</button>
      <button onClick={() => exec("bold")}>Bold</button>
      <button onClick={() => exec("italic")}>Italic</button>
      <button onClick={() => exec("save")}>Save</button>
    </div>
  );
}

export function App({ bytes }: { bytes: Uint8Array }) {
  return (
    <DocxEditor
      document={{ name: "business-report.docx", bytes }}
      locale="en-US"
      theme="dark"
      recovery={false}
      slots={{ toolbar: (ctx) => <CustomToolbar {...ctx} /> }}
    />
  );
}
`,
      },
    ],
  },
  {
    category: "sdk",
    slug: "custom-theme-vars",
    format: "xlsx",
    badge: "SDK",
    mode: "custom-theme",
    sampleUrl: "/samples/financial-model.xlsx",
    sampleName: "financial-model.xlsx",
    accent: "#69ecbf",
    related: ["sdk/custom-toolbar-slots", "xlsx/financial-model", "docx/blank-editor"],
    sourceFiles: [
      {
        path: "src/theme.css",
        language: "css",
        content: `.custom-office-host {
  --wasmoffice-editor-accent: #09bc8a;
  --wasmoffice-editor-surface: #04120e;
  --wasmoffice-editor-workspace: #010907;
  --wasmoffice-editor-ink: #f4f7f5;
  --wasmoffice-editor-radius: 10px;
  --wasmoffice-editor-font-size: 14px;
  --wasmoffice-editor-density: 1.05;
}
`,
      },
      {
        path: "src/App.tsx",
        language: "tsx",
        content: `import { XlsxEditor } from "@wasmoffice/react/xlsx";
import "./theme.css";

export function App({ bytes }: { bytes: Uint8Array }) {
  return (
    <div className="custom-office-host" style={{ height: "100vh" }}>
      <XlsxEditor
        document={{ name: "financial-model.xlsx", bytes }}
        locale="en-US"
        theme="dark"
        recovery={false}
      />
    </div>
  );
}
`,
      },
    ],
  },
  {
    category: "headless",
    slug: "local-exchange",
    format: "docx",
    badge: "Local",
    mode: "local-exchange",
    sampleUrl: "/samples/business-report.docx",
    sampleName: "business-report.docx",
    accent: "#69ecbf",
    related: ["headless/node-batch", "docx/business-report", "xlsx/financial-model"],
    sourceFiles: [
      {
        path: "src/detect-and-open.ts",
        language: "ts",
        content: `export type Format = "docx" | "xlsx" | "pptx" | "pdf";

export function detectFormat(fileName: string): Format | null {
  const ext = fileName.split(".").at(-1)?.toLowerCase();
  if (ext === "docx") return "docx";
  if (ext === "xlsx" || ext === "csv" || ext === "tsv") return "xlsx";
  if (ext === "pptx") return "pptx";
  if (ext === "pdf") return "pdf";
  return null;
}

export async function mountLocalFile(container: HTMLElement, file: File) {
  const format = detectFormat(file.name);
  if (!format) throw new Error("Unsupported file format");
  if (format === "docx") {
    const { mountEditor } = await import("@wasmoffice/react/docx");
    const bytes = new Uint8Array(await file.arrayBuffer());
    return mountEditor(container, { document: { name: file.name, bytes }, recovery: false });
  }
  if (format === "xlsx") {
    const { mountEditor } = await import("@wasmoffice/react/xlsx");
    const bytes = new Uint8Array(await file.arrayBuffer());
    return mountEditor(container, { document: { name: file.name, bytes }, recovery: false });
  }
  if (format === "pptx") {
    const { mountEditor } = await import("@wasmoffice/react/pptx");
    return mountEditor(container, { document: file, recovery: false });
  }
  const { mountEditor } = await import("@wasmoffice/react/pdf");
  return mountEditor(container, { document: file, recovery: false });
}
`,
      },
    ],
  },
  {
    category: "headless",
    slug: "node-batch",
    format: "xlsx",
    badge: "NODE.JS",
    mode: "node-guide",
    sampleUrl: "/samples/financial-model.xlsx",
    sampleName: "financial-model.xlsx",
    accent: "#69ecbf",
    related: ["headless/local-exchange", "xlsx/financial-model", "docx/contract-review"],
    sourceFiles: [
      {
        path: "src/run.ts",
        language: "ts",
        content: `import { Docx, Pdf, Pptx, Xlsx } from "@wasmoffice/node";

// Runs directly in Node.js — no Puppeteer, Chromium, or LibreOffice
const doc = await Docx.create();
try {
  await doc.fillTemplate({ client: "Nova Labs", id: "WO-2026-0142" });
  const pdf = await doc.exportPdf();
  console.log("DOCX -> PDF bytes:", pdf.byteLength);
  await doc.save("./out/contract.docx", { overwrite: true });
} finally {
  await doc.close();
}

const book = await Xlsx.create();
try {
  const [{ id: sheet }] = await book.sheets();
  await book.setCell(sheet!, "A1", 180);
  await book.setCell(sheet!, "A2", 245);
  await book.setFormula(sheet!, "A3", "=SUM(A1:A2)");
  await book.recalculate();
  console.log("A3:", (await book.getCell(sheet!, "A3")).display);
  await book.save("./out/model.xlsx", { overwrite: true });
} finally {
  await book.close();
}

const deck = await Pptx.create();
try {
  await deck.exportPdf();
  await deck.save("./out/deck.pptx", { overwrite: true });
} finally {
  await deck.close();
}

const pdf = await Pdf.create();
try {
  await pdf.rotatePages([0], 90);
  await pdf.save("./out/rotated.pdf", { overwrite: true });
} finally {
  await pdf.close();
}
`,
      },
      {
        path: "package.json",
        language: "json",
        content: `{
  "name": "wasmoffice-node-batch",
  "private": true,
  "type": "module",
  "scripts": {
    "start": "node src/run.ts"
  },
  "dependencies": {
    "@wasmoffice/node": "0.0.4"
  }
}
`,
      },
    ],
  },
];

export function getExampleCategories(locale: Locale): readonly ExampleCategory[] {
  const bundle = getExampleLocaleBundle(locale);
  return EXAMPLE_CATEGORY_BASES.map((base) => {
    const copy = bundle.categories[base.id];
    return {
      id: base.id,
      accent: base.accent,
      label: copy?.label ?? base.id,
      description: copy?.description ?? "",
    };
  });
}

export function getExampleCases(locale: Locale): readonly ExampleCase[] {
  const bundle = getExampleLocaleBundle(locale);
  return EXAMPLE_CASE_BASES.map((base) => {
    const key = `${base.category}/${base.slug}`;
    const copy = bundle.cases[key];
    return {
      category: base.category,
      slug: base.slug,
      format: base.format,
      badge: copy?.badge ?? base.badge,
      mode: base.mode,
      ...(base.sampleUrl ? { sampleUrl: base.sampleUrl } : {}),
      ...(base.sampleName ? { sampleName: base.sampleName } : {}),
      accent: base.accent,
      related: base.related,
      title: copy?.title ?? base.slug,
      summary: copy?.summary ?? "",
      tags: copy?.tags ?? [],
      metrics: copy?.metrics ?? "",
      whatToTry: copy?.whatToTry ?? [],
      sourceFiles: base.sourceFiles,
    };
  });
}

export function findExample(
  category: string,
  slug: string,
  locale: Locale = "en",
): ExampleCase | undefined {
  return getExampleCases(locale).find(
    (item) => item.category === category && item.slug === slug,
  );
}

export function relatedExamples(
  item: ExampleCase,
  locale: Locale = "en",
): readonly ExampleCase[] {
  const cases = getExampleCases(locale);
  return item.related
    .map((key) => {
      const [cat, sl] = key.split("/");
      return cat && sl
        ? cases.find((c) => c.category === cat && c.slug === sl)
        : undefined;
    })
    .filter((x): x is ExampleCase => x !== undefined);
}

export const EXAMPLE_CATEGORIES: readonly ExampleCategory[] = getExampleCategories("zh");
export const EXAMPLE_CASES: readonly ExampleCase[] = getExampleCases("zh");
