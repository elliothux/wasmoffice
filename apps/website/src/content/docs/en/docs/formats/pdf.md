---
title: PDF Documents
description: PDF source object graph reading, full-text search, page organizing, annotations/forms, true redaction, and PDF to Office conversion.
---

`pdf.wasm` parses the PDF source object graph directly while preserving original coordinates and text maps, applying local transactional updates instead of rasterizing pages into images.

## Core Capabilities

- **Reading & search**: Source-coordinate pagination, text selection, text extraction (`extractText`), and keyword search (`search`).
- **Page organizing**: Rotate, reorder, delete, and insert blank pages; large files support integrity-verified page rotation and chunked saving.
- **Annotations & forms**: Sticky notes, highlights, text fields, and checkboxes sharing a single draft candidate across inline fields and side panels.
- **True redaction**: Physically removes underlying content via a dedicated sanitized output path instead of painting black rectangles.
- **Reverse conversion**: Text-based PDFs convert to DOCX, XLSX, or PPTX.

## Entrypoints

- React: `@wasmoffice/react/pdf` (`PdfEditor` / `mountEditor`)
- Vanilla Web: `@wasmoffice/pdf/web` (includes standalone `PdfViewer.create`)
- Headless Worker: `@wasmoffice/pdf/headless` (`PdfWorkerSession`)
- Node.js: `@wasmoffice/node` (`Pdf`)

Try it live: [Architecture Brief PDF Viewer](/en/examples/pdf/architecture-brief/) · [Security Release & Redaction Checklist](/en/examples/pdf/release-checklist/).

## Current Boundaries

- OCR for scanned pages (P30) and digital certificate verification/signing (P31) are planned roadmap phases.
