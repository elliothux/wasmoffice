# @wasmoffice/node

Zero-dependency Node.js SDK for reading, editing, recalculating, and converting DOCX, XLSX, PPTX, and PDF without Puppeteer, Playwright, Chromium, or LibreOffice.

[Website](https://wasmoffice.dev/) · [Node.js SDK Docs](https://wasmoffice.dev/en/docs/sdks/node/) · [Batch Example](https://wasmoffice.dev/en/examples/headless/node-batch/) · [GitHub](https://github.com/elliothux/wasmoffice)

## Requirements

- Node.js `>=24.0.0` (ESM)

## Install

```sh
npm install @wasmoffice/node
```

## Exports

| Subpath            | Primary Exports               |
| ------------------ | ----------------------------- |
| `@wasmoffice/node` | `Docx`, `Xlsx`, `Pptx`, `Pdf` |

## Quick Start

```ts
import { Docx, Xlsx } from "@wasmoffice/node";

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

Every session also exposes typed `execute(command)` calls sharing the same protocol used in browsers. See the [Node.js SDK docs](https://wasmoffice.dev/en/docs/sdks/node/) for details.

## Bounded PDF OCR Rendering

`applyPdfOcrWithProvider` passes page geometry and `remainingPixels` to `imageProvider` before each page is rasterized so callers can enforce the pixel budget before allocating a bitmap:

```ts
import {
  applyPdfOcrWithProvider,
  createBoundedPdfOcrImageProvider,
  Pdf,
} from "@wasmoffice/node";

const pdf = await Pdf.open("./scan.pdf");
try {
  const [page] = await pdf.pages();
  await applyPdfOcrWithProvider(pdf, ocrProvider, {
    pageIds: [page!.id],
    budgets: { maxPixels: 2_000_000 },
    // Or pass createBoundedPdfOcrImageProvider(pdf, { scale: 2 }) to auto-downscale.
    async imageProvider(_pageId, signal, context) {
      const rendered = await pdf.render({
        target: { kind: "page", page: context.pageNumber },
        limits: { maxPixels: context.remainingPixels },
        signal,
      });
      return {
        imageWidth: rendered.width,
        imageHeight: rendered.height,
        imageBytes: rendered.bytes,
      };
    },
  });
} finally {
  await pdf.close();
}
```

Use `createBoundedPdfOcrImageProvider(pdf, options)` when you want built-in `"downscale"` (default) or `"reject"` handling for `context.remainingPixels`.

## License

[Apache-2.0](https://github.com/elliothux/wasmoffice/blob/main/LICENSE)
