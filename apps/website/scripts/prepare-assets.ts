import { execFileSync } from "node:child_process";
import { mkdir, stat } from "node:fs/promises";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { Docx, Pptx, Xlsx } from "@wasmoffice/node";

const scriptDir = dirname(fileURLToPath(import.meta.url));
const websiteRoot = resolve(scriptDir, "..");
const repoRoot = resolve(websiteRoot, "../..");
const assetsOut = join(websiteRoot, "public/wasmoffice");
const samplesOut = join(websiteRoot, "public/samples");
const copyAssetsCli = join(repoRoot, "packages/wasm/dist/copy-assets.js");

async function writeDocxReport(targetPath: string, lines: readonly string[]) {
  const doc = await Docx.create();
  try {
    const flow = await doc.execute({ operation: "flow" });
    const first = flow.paragraphs[0];
    if (first) {
      await doc.execute({
        operation: "replaceRange",
        revision: doc.revision,
        selection: {
          anchor: { paragraph: first.id, offset: 0, affinity: "after" },
          focus: { paragraph: first.id, offset: 0, affinity: "after" },
        },
        text: lines.join("\n"),
      });
    }
    await doc.save(targetPath, { overwrite: true });
    return doc;
  } catch (err) {
    await doc.close();
    throw err;
  }
}

async function generateSamples(): Promise<void> {
  await mkdir(samplesOut, { recursive: true });

  // 1. DOCX: Business report + export PDF counterpart
  const reportDoc = await writeDocxReport(join(samplesOut, "business-report.docx"), [
    "wasmoffice Architecture & Performance Whitepaper (2026 Sample)",
    "",
    "1. Core Design Philosophy",
    "wasmoffice is an open-source, embeddable Office SDK powered by a single MoonBit + WasmGC core.",
    "Parsing, editing semantics, formula recalculation, glyph shaping, pagination, and PDF export all run locally in-process.",
    "No Puppeteer or Chromium headless browser, no LibreOffice daemon, and no remote transcoding service required.",
    "",
    "2. Four Native Formats",
    "1. DOCX: In-place editing, CJK/IME input, comments and tracked changes, math equations, template fill, and same-layout PDF export.",
    "2. XLSX: Dependency-graph formula recalculation, dynamic arrays, pivot tables, conditional formatting, charts, and print output.",
    "3. PPTX: Master and layout inheritance, compound vector shapes, tables and charts, slideshow playback, and static PDF export.",
    "4. PDF: Source object graph reading, full-text search, page reorder/rotate/delete, annotations/forms, true redaction, and PDF to Office.",
    "",
    "3. Cross-Runtime Roadmap",
    "Browsers (Chrome/Chromium) and Node.js >=24 ESM run today; native C ABI bindings cover Rust, Python, Go, Java, .NET, Dart, Swift, Ruby, and Elixir.",
  ]);
  try {
    const pdfResult = await reportDoc.exportPdf();
    const { writeFile } = await import("node:fs/promises");
    await writeFile(join(samplesOut, "architecture-brief.pdf"), pdfResult);
  } finally {
    await reportDoc.close();
  }

  // 2. DOCX: Contract review (template filled) + release checklist PDF
  const contractDoc = await Docx.create();
  try {
    const flow = await contractDoc.execute({ operation: "flow" });
    const first = flow.paragraphs[0];
    if (first) {
      await contractDoc.execute({
        operation: "replaceRange",
        revision: contractDoc.revision,
        selection: {
          anchor: { paragraph: first.id, offset: 0, affinity: "after" },
          focus: { paragraph: first.id, offset: 0, affinity: "after" },
        },
        text: [
          "Software Services Agreement (Sample Template)",
          "",
          "Client: {{client}}",
          "Provider: wasmoffice Demo Team",
          "Contract ID: {{contractId}}",
          "Effective Date: {{effectiveDate}}",
          "",
          "Section 1. Scope of Services",
          "Both parties confirm that document preview, editing, and PDF export run locally on the user device so sensitive files never leave the endpoint.",
          "",
          "Section 2. Acceptance Checklist (For Review & Comments)",
          "1. Verify every template placeholder has been populated automatically.",
          "2. Verify comments and tracked revisions remain intact after saving and reopening.",
          "3. Verify exported PDF pagination matches the editor view.",
        ].join("\n"),
      });
    }
    await contractDoc.fillTemplate({
      client: "Nova Labs Inc.",
      contractId: "WO-2026-0142",
      effectiveDate: "2026-12-21",
    });
    await contractDoc.save(join(samplesOut, "contract-review.docx"), {
      overwrite: true,
    });
  } finally {
    await contractDoc.close();
  }

  const checklistDoc = await writeDocxReport(
    join(samplesOut, "_tmp-checklist.docx"),
    [
      "Release & Security Redaction Checklist (PDF Sample)",
      "",
      "Project: wasmoffice SDK Pre-release Demo",
      "Review Date: 2026-12-21",
      "Internal Contact: demo@example.invalid",
      "",
      "Check 1: Confirm each per-format Wasm engine stays below the 16 MiB hard cap.",
      "Check 2: Confirm every SHA-256 digest in asset-manifest.json passes verification.",
      "Check 3: Confirm page rotation, reordering, deletion, and true redaction cleanup.",
      "Check 4: Confirm Worker boot and styleNonce work under same-origin strict CSP.",
    ],
  );
  try {
    const pdfResult = await checklistDoc.exportPdf();
    const { writeFile, rm } = await import("node:fs/promises");
    await writeFile(join(samplesOut, "release-checklist.pdf"), pdfResult);
    await rm(join(samplesOut, "_tmp-checklist.docx"), { force: true });
  } finally {
    await checklistDoc.close();
  }

  // 3. XLSX: SaaS financial model with real formulas
  const finBook = await Xlsx.create();
  try {
    const firstSheet = (await finBook.sheets())[0];
    if (!firstSheet) throw new Error("XLSX create returned no sheets");
    const sheet = firstSheet.id;
    await finBook.setCell(sheet, "A1", "SaaS Quarterly Financial Model (Edit numbers to test live recalculation)");
    await finBook.setCell(sheet, "A3", "Metric");
    await finBook.setCell(sheet, "B3", "Q1");
    await finBook.setCell(sheet, "C3", "Q2");
    await finBook.setCell(sheet, "D3", "Q3");
    await finBook.setCell(sheet, "E3", "Q4");
    await finBook.setCell(sheet, "F3", "Full Year");

    await finBook.setCell(sheet, "A4", "Subscription ($k)");
    await finBook.setCell(sheet, "B4", 180);
    await finBook.setCell(sheet, "C4", 245);
    await finBook.setCell(sheet, "D4", 310);
    await finBook.setCell(sheet, "E4", 390);
    await finBook.setFormula(sheet, "F4", "=SUM(B4:E4)");

    await finBook.setCell(sheet, "A5", "Enterprise License ($k)");
    await finBook.setCell(sheet, "B5", 60);
    await finBook.setCell(sheet, "C5", 95);
    await finBook.setCell(sheet, "D5", 140);
    await finBook.setCell(sheet, "E5", 185);
    await finBook.setFormula(sheet, "F5", "=SUM(B5:E5)");

    await finBook.setCell(sheet, "A6", "Total Revenue");
    await finBook.setFormula(sheet, "B6", "=B4+B5");
    await finBook.setFormula(sheet, "C6", "=C4+C5");
    await finBook.setFormula(sheet, "D6", "=D4+D5");
    await finBook.setFormula(sheet, "E6", "=E4+E5");
    await finBook.setFormula(sheet, "F6", "=SUM(B6:E6)");

    await finBook.setCell(sheet, "A7", "R&D Cost");
    await finBook.setCell(sheet, "B7", 145);
    await finBook.setCell(sheet, "C7", 160);
    await finBook.setCell(sheet, "D7", 180);
    await finBook.setCell(sheet, "E7", 205);
    await finBook.setFormula(sheet, "F7", "=SUM(B7:E7)");

    await finBook.setCell(sheet, "A8", "Net Income");
    await finBook.setFormula(sheet, "B8", "=B6-B7");
    await finBook.setFormula(sheet, "C8", "=C6-C7");
    await finBook.setFormula(sheet, "D8", "=D6-D7");
    await finBook.setFormula(sheet, "E8", "=E6-E7");
    await finBook.setFormula(sheet, "F8", "=SUM(B8:E8)");

    await finBook.setCell(sheet, "A9", "Quarterly Avg");
    await finBook.setFormula(sheet, "B9", "=AVERAGE(B6:E6)");

    await finBook.setCell(sheet, "A10", "Net Margin");
    await finBook.setFormula(sheet, "F10", "=ROUND(F8/F6,4)");

    await finBook.recalculate();
    await finBook.execute({
      operation: "editXlsxSheet",
      revision: finBook.revision,
      sheet,
      change: { action: "columnWidth", first: 1, last: 1, size: 26 },
    });
    await finBook.execute({
      operation: "editXlsxSheet",
      revision: finBook.revision,
      sheet,
      change: { action: "columnWidth", first: 6, last: 6, size: 13 },
    });
    await finBook.save(join(samplesOut, "financial-model.xlsx"), {
      overwrite: true,
    });
  } finally {
    await finBook.close();
  }

  // 4. XLSX: Regional sales summary
  const salesBook = await Xlsx.create();
  try {
    const firstSheet = (await salesBook.sheets())[0];
    if (!firstSheet) throw new Error("XLSX create returned no sheets");
    const sheet = firstSheet.id;
    await salesBook.setCell(sheet, "A1", "Regional Quarterly Sales Attainment (Live Formula Demo)");
    await salesBook.setCell(sheet, "A3", "Region");
    await salesBook.setCell(sheet, "B3", "Target ($k)");
    await salesBook.setCell(sheet, "C3", "Actual ($k)");
    await salesBook.setCell(sheet, "D3", "Attainment");

    const rows: readonly [string, number, number][] = [
      ["East", 420, 468],
      ["South", 310, 298],
      ["North", 280, 315],
      ["West", 190, 212],
    ];
    for (const [idx, [region, goal, actual]] of rows.entries()) {
      const r = idx + 4;
      await salesBook.setCell(sheet, `A${r}`, region);
      await salesBook.setCell(sheet, `B${r}`, goal);
      await salesBook.setCell(sheet, `C${r}`, actual);
      await salesBook.setFormula(sheet, `D${r}`, `=C${r}/B${r}`);
    }
    await salesBook.setCell(sheet, "A8", "Total");
    await salesBook.setFormula(sheet, "B8", "=SUM(B4:B7)");
    await salesBook.setFormula(sheet, "C8", "=SUM(C4:C7)");
    await salesBook.setFormula(sheet, "D8", "=C8/B8");

    await salesBook.recalculate();
    await salesBook.execute({
      operation: "editXlsxSheet",
      revision: salesBook.revision,
      sheet,
      change: { action: "columnWidth", first: 1, last: 4, size: 14 },
    });
    await salesBook.save(join(samplesOut, "sales-analysis.xlsx"), {
      overwrite: true,
    });
  } finally {
    await salesBook.close();
  }

async function addPptxBox(
  deck: Pptx,
  slideId: string,
  options: {
    kind: "text" | "roundRect" | "rect";
    x: number;
    y: number;
    width: number;
    height: number;
    text: string;
    fill?: string;
    stroke?: string;
    strokeWidth?: number;
    color?: string;
    size?: number;
    bold?: boolean;
    align?: "left" | "center" | "right";
  },
): Promise<void> {
  const beforeSlides = await deck.slides();
  const beforeIds = new Set(
    beforeSlides.find((s) => s.id === slideId)?.objects.map((o) => o.id) ?? [],
  );
  await deck.execute({
    operation: "editPptxObjects",
    revision: deck.revision,
    change: {
      action: "insert",
      kind: options.kind,
      x: options.x,
      y: options.y,
      width: options.width,
      height: options.height,
      text: options.text,
    },
    profile: {},
  });
  const afterSlide = (await deck.slides()).find((s) => s.id === slideId);
  const created = afterSlide?.objects.find((o) => !beforeIds.has(o.id));
  if (!created) return;

  await deck.execute({
    operation: "selectPptx",
    revision: deck.revision,
    slide: slideId,
    object: created.id,
    objects: [created.id],
    mode: "object",
    anchor: 0,
    focus: 0,
  });

  if (options.fill) {
    await deck.execute({
      operation: "editPptxObjects",
      revision: deck.revision,
      change: { action: "fill", color: options.fill },
      profile: {},
    });
  }
  if (options.stroke !== undefined) {
    await deck.execute({
      operation: "editPptxObjects",
      revision: deck.revision,
      change: {
        action: "stroke",
        color: options.stroke || null,
        width: options.strokeWidth ?? 1,
      },
      profile: {},
    });
  }
  if (options.align) {
    await deck.execute({
      operation: "editPptxObjects",
      revision: deck.revision,
      change: { action: "textAlign", alignment: options.align },
      profile: {},
    });
  }
  if (options.text) {
    await deck.execute({
      operation: "editPptxObjects",
      revision: deck.revision,
      change: {
        action: "textFormat",
        format: {
          size: options.size ?? 18,
          bold: options.bold ?? false,
          color: options.color ?? "F4F7F5",
        },
      },
      profile: {},
    });
  }
}

async function selectSlideByIndex(deck: Pptx, index: number): Promise<string> {
  const slide = (await deck.slides())[index];
  if (!slide) throw new Error(`Missing slide at index ${index}`);
  await deck.execute({
    operation: "selectPptx",
    revision: deck.revision,
    slide: slide.id,
    object: "",
    objects: [],
    mode: "object",
    anchor: 0,
    focus: 0,
  });
  return slide.id;
}

async function buildPitchDeck(targetPath: string): Promise<void> {
  const deck = await Pptx.create();
  try {
    const slide1 = await selectSlideByIndex(deck, 0);
    await deck.execute({
      operation: "editPptxSlides",
      revision: deck.revision,
      slide: slide1,
      change: { action: "size", width: 960, height: 540 },
      profile: {},
    });
    await deck.execute({
      operation: "editPptxSlides",
      revision: deck.revision,
      slide: slide1,
      change: {
        action: "background",
        value: { kind: "solid", color: "010907" },
      },
      profile: {},
    });
    await addPptxBox(deck, slide1, {
      kind: "rect",
      x: 72,
      y: 84,
      width: 68,
      height: 6,
      text: "",
      fill: "09BC8A",
      stroke: "",
    });
    await addPptxBox(deck, slide1, {
      kind: "text",
      x: 72,
      y: 112,
      width: 816,
      height: 40,
      text: "WASMOFFICE · 2026 PRODUCT PITCH",
      color: "69ECBF",
      size: 16,
      bold: true,
    });
    await addPptxBox(deck, slide1, {
      kind: "text",
      x: 72,
      y: 168,
      width: 816,
      height: 156,
      text: "Zero-Dependency,\nEmbeddable Office SDK",
      color: "F4F7F5",
      size: 46,
      bold: true,
    });
    await addPptxBox(deck, slide1, {
      kind: "text",
      x: 72,
      y: 332,
      width: 816,
      height: 96,
      text: "One MoonBit + WasmGC core for DOCX, XLSX, PPTX, and PDF in browsers and Node.js >=24.\nNo headless browser, no LibreOffice, no remote transcoding service.",
      color: "B7C6C0",
      size: 17,
    });
    await addPptxBox(deck, slide1, {
      kind: "roundRect",
      x: 72,
      y: 444,
      width: 280,
      height: 44,
      text: "4 Formats · Local Execution",
      fill: "0A1D17",
      stroke: "09BC8A",
      color: "69ECBF",
      size: 14,
      bold: true,
      align: "center",
    });

    // Slide 2: Architecture pillars
    await deck.execute({
      operation: "editPptxSlides",
      revision: deck.revision,
      slide: slide1,
      change: { action: "add" },
      profile: {},
    });
    const slide2 = await selectSlideByIndex(deck, 1);
    await deck.execute({
      operation: "editPptxSlides",
      revision: deck.revision,
      slide: slide2,
      change: {
        action: "background",
        value: { kind: "solid", color: "04120E" },
      },
      profile: {},
    });
    await addPptxBox(deck, slide2, {
      kind: "text",
      x: 64,
      y: 48,
      width: 832,
      height: 58,
      text: "Why a Single WasmGC Core",
      color: "F4F7F5",
      size: 32,
      bold: true,
    });
    const cards: readonly [string, string, string][] = [
      ["Zero External Services", "Parsing, editing, formula recalculation, layout, and PDF export run in-process so sensitive files stay local.", "0A1D17"],
      ["Per-Format Splitting", "Each Wasm engine stays under the 16 MiB hard cap and ships with a SHA-256 verified asset manifest.", "0A1D17"],
      ["Cross-Runtime Roadmap", "Runs in Chrome/Chromium and Node.js >=24 today; native C ABI covers Rust, Python, Go, Java, .NET, Dart, Swift, Ruby, and Elixir.", "0A1D17"],
    ];
    for (const [idx, [title, body, bg]] of cards.entries()) {
      const cardX = 64 + idx * 284;
      await addPptxBox(deck, slide2, {
        kind: "roundRect",
        x: cardX,
        y: 148,
        width: 264,
        height: 280,
        text: "",
        fill: bg,
        stroke: "1D493C",
      });
      await addPptxBox(deck, slide2, {
        kind: "text",
        x: cardX + 20,
        y: 178,
        width: 224,
        height: 56,
        text: title,
        color: "69ECBF",
        size: 18,
        bold: true,
      });
      await addPptxBox(deck, slide2, {
        kind: "text",
        x: cardX + 20,
        y: 244,
        width: 224,
        height: 168,
        text: body,
        color: "D8E4DF",
        size: 14,
      });
    }
    await addPptxBox(deck, slide2, {
      kind: "text",
      x: 64,
      y: 468,
      width: 832,
      height: 36,
      text: "wasmoffice.dev · Sample presentation (click any text box to edit or drag cards)",
      color: "7D968D",
      size: 13,
    });

    await deck.save(targetPath, { overwrite: true });
  } finally {
    await deck.close();
  }
}

async function buildQuarterlyReviewDeck(targetPath: string): Promise<void> {
  const deck = await Pptx.create();
  try {
    const slide1 = await selectSlideByIndex(deck, 0);
    await deck.execute({
      operation: "editPptxSlides",
      revision: deck.revision,
      slide: slide1,
      change: { action: "size", width: 960, height: 540 },
      profile: {},
    });
    await deck.execute({
      operation: "editPptxSlides",
      revision: deck.revision,
      slide: slide1,
      change: {
        action: "background",
        value: { kind: "solid", color: "061511" },
      },
      profile: {},
    });
    await addPptxBox(deck, slide1, {
      kind: "text",
      x: 72,
      y: 120,
      width: 816,
      height: 36,
      text: "2026 Q4 ENGINEERING REVIEW",
      color: "69ECBF",
      size: 15,
      bold: true,
    });
    await addPptxBox(deck, slide1, {
      kind: "text",
      x: 72,
      y: 170,
      width: 816,
      height: 136,
      text: "Quarterly Engineering &\nCompatibility Review",
      color: "F4F7F5",
      size: 42,
      bold: true,
    });
    await addPptxBox(deck, slide1, {
      kind: "text",
      x: 72,
      y: 328,
      width: 816,
      height: 84,
      text: "Covering P14 compatibility tuning, C0 real-file gates, R2 performance, and G4 SDK productization milestones.",
      color: "B7C6C0",
      size: 17,
    });

    await deck.execute({
      operation: "editPptxSlides",
      revision: deck.revision,
      slide: slide1,
      change: { action: "add" },
      profile: {},
    });
    const slide2 = await selectSlideByIndex(deck, 1);
    await deck.execute({
      operation: "editPptxSlides",
      revision: deck.revision,
      slide: slide2,
      change: {
        action: "background",
        value: { kind: "solid", color: "010907" },
      },
      profile: {},
    });
    await addPptxBox(deck, slide2, {
      kind: "text",
      x: 64,
      y: 48,
      width: 832,
      height: 54,
      text: "Key Constraints & Current Metrics",
      color: "F4F7F5",
      size: 32,
      bold: true,
    });
    const stats: readonly [string, string][] = [
      ["4", "Native document formats (DOCX / XLSX / PPTX / PDF)"],
      ["<= 16 MiB", "Per-format WasmGC engine hard cap"],
      ["0", "External services or headless browsers"],
    ];
    for (const [idx, [num, label]] of stats.entries()) {
      const cardX = 64 + idx * 284;
      await addPptxBox(deck, slide2, {
        kind: "roundRect",
        x: cardX,
        y: 156,
        width: 264,
        height: 220,
        text: "",
        fill: "0A1D17",
        stroke: "09BC8A",
      });
      await addPptxBox(deck, slide2, {
        kind: "text",
        x: cardX + 20,
        y: 196,
        width: 224,
        height: 64,
        text: num,
        color: "69ECBF",
        size: 36,
        bold: true,
        align: "center",
      });
      await addPptxBox(deck, slide2, {
        kind: "text",
        x: cardX + 20,
        y: 274,
        width: 224,
        height: 86,
        text: label,
        color: "D8E4DF",
        size: 14,
        align: "center",
      });
    }

    await deck.save(targetPath, { overwrite: true });
  } finally {
    await deck.close();
  }
}

  // 5. PPTX: Product pitch & Quarterly review
  await buildPitchDeck(join(samplesOut, "product-pitch.pptx"));
  await buildQuarterlyReviewDeck(join(samplesOut, "quarterly-review.pptx"));
}

async function main() {
  console.log("Copying SHA-256 verified WasmGC assets into public/wasmoffice ...");
  execFileSync(
    process.execPath,
    [copyAssetsCli, "copy", "--out", assetsOut],
    {
      cwd: repoRoot,
      stdio: "inherit",
    },
  );

  console.log("Generating English sample files with @wasmoffice/node ...");
  await generateSamples();

  const expected = [
    "business-report.docx",
    "contract-review.docx",
    "financial-model.xlsx",
    "sales-analysis.xlsx",
    "product-pitch.pptx",
    "quarterly-review.pptx",
    "architecture-brief.pdf",
    "release-checklist.pdf",
  ];
  for (const name of expected) {
    const info = await stat(join(samplesOut, name));
    if (info.size === 0) throw new Error(`Sample file is empty: ${name}`);
    console.log(`  OK sample: ${name} (${info.size} bytes)`);
  }
}

void main();
