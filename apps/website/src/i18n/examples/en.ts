import type { ExampleLocaleBundle } from "./types";

export const enExampleBundle: ExampleLocaleBundle = {
  categories: {
    all: { label: "All Cases", description: "Four formats, UI customization, and headless batching" },
    docx: { label: "DOCX Docs", description: "Reports, contract templates, and blank docs" },
    xlsx: { label: "XLSX Sheets", description: "Financial models, formulas, and sales rollups" },
    pptx: { label: "PPTX Slides", description: "Product pitches and engineering reviews" },
    pdf: { label: "PDF", description: "Search, page organizing, and redaction" },
    sdk: { label: "SDK & UI", description: "slots customization and CSS variable theming" },
    headless: { label: "Headless", description: "Local file opener and Node.js batching" },
  },
  cases: {
    "docx/business-report": {
      title: "Product Architecture Whitepaper",
      summary: "Multi-paragraph DOCX document with inline editing, IME input, undo/redo, and matching PDF export.",
      tags: ["DOCX", "CJK Layout", "PDF Export"],
      metrics: "Local WasmGC render · Zero upload",
      whatToTry: [
        "Type mixed English and CJK text directly in the body and watch cursor and pagination update live.",
        "Use the top toolbar for bold, font size, or undo/redo with zero page reload.",
        "Export to PDF and check DevTools Network to verify no file leaves your browser.",
      ],
    },
    "docx/contract-review": {
      title: "Service Agreement Template",
      summary: "Populated by Node.js SDK fillTemplate and ready for further comments and revisions in the browser.",
      tags: ["Template Fill", "Comments", "Round-trip"],
      metrics: "Node generate → Web edit round-trip",
      whatToTry: [
        "Inspect populated fields like party name, contract ID, and effective date, then edit body clauses.",
        "Switch to Read-only mode to verify edits are blocked at the browser boundary.",
        "Download the updated DOCX and open it in LibreOffice or Word to confirm fidelity.",
      ],
    },
    "docx/blank-editor": {
      title: "New Blank DOCX Document",
      summary: "Pass blank: true to initialize an empty OOXML document in-browser with zero template downloads.",
      tags: ["Blank Doc", "OOXML", "Offline"],
      metrics: "Zero sample requests · Core initialized",
      whatToTry: [
        "Type multiple paragraphs and apply heading styles in a fresh session.",
        "Save and export native .docx bytes straight to disk.",
        "Toggle light and dark themes and note that document paper colors stay accurate.",
      ],
    },
    "xlsx/financial-model": {
      title: "SaaS Quarterly Financial Model",
      summary: "Real spreadsheet with subscription revenue, costs, net income, SUM / AVERAGE, and margin formulas.",
      tags: ["Formula Recalc", "Finance", "Dirty Repaint"],
      metrics: "Chained formulas · Live recalculation",
      whatToTry: [
        "Select B4 (Q1 Subscription) and change 180 to 300; watch B6, B8, F4, F6, F8, and F10 recalculate.",
        "Click F10 (Annual Margin) and inspect =F8/F6 in the formula bar.",
        "Save an XLSX copy and confirm both values and formula expressions remain intact.",
      ],
    },
    "xlsx/sales-analysis": {
      title: "Regional Quarterly Sales Attainment",
      summary: "Tracks regional quotas, actuals, and attainment formulas tailored for BI dashboards and ops portals.",
      tags: ["Ops Report", "Attainment", "XLSX → PDF"],
      metrics: "Calculation separated from view",
      whatToTry: [
        "Edit actuals (C4:C7) to see attainment percentages (D4:D7) and totals update immediately.",
        "Enter a new formula like =MAX(C4:C7) in an empty cell to verify instant evaluation.",
        "Switch to Read-only mode to preview locked reporting UX.",
      ],
    },
    "xlsx/blank-workbook": {
      title: "New Blank Workbook",
      summary: "Initialize an empty XLSX workbook inside the browser Worker using blank: true.",
      tags: ["Blank Sheet", "Formula Engine", "OffscreenCanvas"],
      metrics: "Created purely in browser core",
      whatToTry: [
        "Enter numbers in A1 and A2, then type =SUM(A1:A2) in A3 and press Enter.",
        "Add or rename sheets and test undo/redo history.",
        "Open a local .csv or .tsv file to compare delimited text import.",
      ],
    },
    "pptx/product-pitch": {
      title: "Product Pitch Deck Editor",
      summary: "Loads the standalone pptx.wasm engine and Worker with master layouts, shape editing, slideshow, and PDF export.",
      tags: ["Masters", "Shapes", "Slideshow"],
      metrics: "Lazy-loaded pptx.wasm engine",
      whatToTry: [
        "Insert new slides, shapes, or text boxes and drag to reposition or resize.",
        "Click Open File above to load your own .pptx deck locally.",
        "Export a static PDF and verify layout and object layering.",
      ],
    },
    "pptx/quarterly-review": {
      title: "Engineering Quarterly Review",
      summary: "Demonstrates slide management, undo/redo, local save, and object interaction locking.",
      tags: ["Slides", "PPTX → PDF", "Local Save"],
      metrics: "Worker offscreen thumbnail cache",
      whatToTry: [
        "Switch theme styles and insert text or geometric shapes from the toolbar.",
        "Watch sidebar thumbnails update asynchronously during idle time.",
        "Open fullscreen Playground for a distraction-free editing canvas.",
      ],
    },
    "pdf/architecture-brief": {
      title: "Architecture Brief PDF Viewer",
      summary: "Exported from DOCX by the same core, supporting source-coordinate rendering, search, page tools, and annotations.",
      tags: ["Source Graph", "Full-Text Search", "Page Rotate"],
      metrics: "Same-core DOCX → PDF output",
      whatToTry: [
        "Search for keywords like MoonBit or WasmGC across the document.",
        "Rotate a page or add an annotation using local transactional updates.",
        "Download the modified PDF with zero backend involvement.",
      ],
    },
    "pdf/release-checklist": {
      title: "Security Release & Redaction Checklist",
      summary: "Demonstrates annotations, page ordering, and true redaction that physically removes underlying content.",
      tags: ["True Redaction", "Annotations", "Organize"],
      metrics: "Dedicated sanitized output path",
      whatToTry: [
        "Locate the sample email demo@example.invalid to test selection and markup.",
        "Open the page organizer to inspect rotate and reorder controls.",
        "Load any multi-page local PDF to test search and rendering speed.",
      ],
    },
    "sdk/custom-toolbar-slots": {
      title: "Custom Toolbar with slots",
      summary: "Zero iframes: replace the default toolbar using slots.toolbar and drive core commands via EditorCommand API.",
      tags: ["slots", "No iframe", "Commands"],
      metrics: "Composable React 19 shell",
      whatToTry: [
        "Click the custom emerald toolbar buttons (Bold, Italic, Undo, Save) wired directly to core commands.",
        "Switch to the Source tab to inspect the full slots.toolbar implementation.",
        "Notice the editor surface and custom toolbar share one ShadowRoot and session.",
      ],
    },
    "sdk/custom-theme-vars": {
      title: "Dynamic CSS Variable Theming",
      summary: "Style the editor shell via --wasmoffice-editor-* CSS variables without modifying source or adding Tailwind.",
      tags: ["Shadow DOM", "CSS Vars", "Isolated"],
      metrics: "Shell theme preserves document colors",
      whatToTry: [
        "Toggle the preset pills above (Emerald / Amber / Teal Light / Spacious) in real time.",
        "Confirm worksheet colors stay unchanged while shell variables update.",
        "Switch to Source to inspect the complete CSS variable list.",
      ],
    },
    "headless/local-exchange": {
      title: "Local File Opener & Converter",
      summary: "Drop any .docx, .xlsx, .pptx, or .pdf to parse, edit, and save completely inside browser WasmGC with zero uploads.",
      badge: "Local",
      tags: ["Drag & Drop", "Auto-detect", "Privacy"],
      metrics: "Files never leave your browser",
      whatToTry: [
        "Open DevTools Network and confirm zero upload requests happen.",
        "Drop a local DOCX, XLSX, CSV, PPTX, or PDF to auto-select its single-format engine.",
        "Edit and click Save to download the updated file directly to disk.",
      ],
    },
    "headless/node-batch": {
      title: "Node.js >=24 Headless Batch & PDF Export",
      summary: "No headless browser, no LibreOffice: fill templates, recalculate formulas, and export PDF inside Node.js.",
      tags: ["Node 24+ ESM", "No UI", "Batch"],
      metrics: "Shares the browser WasmGC engine",
      whatToTry: [
        "Switch to Source to copy the Node.js >=24 ESM script covering all four formats.",
        "Preview the resulting SaaS financial model directly in this workspace.",
        "Read the Node.js SDK docs for bounded Worker pools and streaming saves.",
      ],
    },
  },
};
