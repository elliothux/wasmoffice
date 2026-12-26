---
title: Node.js SDK
description: Process DOCX, XLSX, PPTX, and PDF in Node.js >=24 with zero external dependencies using @wasmoffice/node.
---

`@wasmoffice/node` provides Node.js >=24 ESM named exports: `Docx`, `Xlsx`, `Pptx`, and `Pdf`, backed by a bounded `node:worker_threads` pool running the same WasmGC engine as browsers.

**No Puppeteer, Playwright, Chromium, or LibreOffice required.**

## Common High-Level Operations

```ts
import { Docx, Pdf, Pptx, Xlsx } from "@wasmoffice/node";

// DOCX: fill template, export PDF, and save
const doc = await Docx.create();
try {
  await doc.fillTemplate({ client: "Nova Labs", contractId: "WO-2026-0142" });
  const pdf = await doc.exportPdf();
  console.log("PDF bytes:", pdf.byteLength);
  await doc.save("./out/contract.docx", { overwrite: true });
} finally {
  await doc.close();
}

// XLSX: write values and formulas, then recalculate
const book = await Xlsx.create();
try {
  const [{ id: sheet }] = await book.sheets();
  await book.setCell(sheet!, "A1", 1200);
  await book.setCell(sheet!, "A2", 3400);
  await book.setFormula(sheet!, "A3", "=SUM(A1:A2)");
  await book.recalculate();
  console.log((await book.getCell(sheet!, "A3")).display);
} finally {
  await book.close();
}
```

## Typed Low-Level `execute()`

Beyond high-level atomic methods, every session exposes `execute(command)` to run the exact same typed protocol commands used in browsers. See the complete runnable script in [Node.js Batch Example](/en/examples/headless/node-batch/).

Optional APIs in `@wasmoffice/node` also cover external format importers (P42), host OCR/proofing/citation providers (P40), PDF signature inspection & incremental signing (P41), XLSX UDF hosts (P43), and lazy collaboration replicas (`createCollaborationSeed`, `openCollaborationReplica`, `openCollaborativeDocument`). See [Real-Time Collaboration SDK](/en/docs/sdks/collaboration/).
