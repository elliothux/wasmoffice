---
title: Formats Overview
description: Overview of reading, rendering, editing, saving, and converting DOCX, XLSX, PPTX, and PDF in wasmoffice.
---

wasmoffice splits into four standalone per-format engines and package entrypoints sharing one MoonBit foundation (ZIP/OPC, XML, glyph shaping, pagination, and scene drawing). Reading, rendering, editing, lossless saving, and conversion each carry explicit scope statements.

| Format | Engine | Core Capabilities | Export & Conversion | Live Example |
| --- | --- | --- | --- | --- |
| **DOCX** | `docx.wasm` | Paragraph/table layout, CJK/IME, comments, tracked changes, formulas, templates | DOCX save, same-layout PDF | [Open example](/en/examples/docx/business-report/) |
| **XLSX** | `xlsx.wasm` | Grid editing, formula recalc, dynamic arrays, pivot tables, conditional formatting | XLSX save, print / PDF | [Open example](/en/examples/xlsx/financial-model/) |
| **PPTX** | `pptx.wasm` | Master inheritance, vector shapes, text boxes, tables/charts, slideshow | PPTX save, static PDF | [Open example](/en/examples/pptx/product-pitch/) |
| **PDF** | `pdf.wasm` | Source-coordinate render, full-text search, page tools, annotations/forms, true redaction | PDF save, text PDF → Office | [Open example](/en/examples/pdf/architecture-brief/) |

## Format Guides

- [DOCX Documents](/en/docs/formats/docx/)
- [XLSX Spreadsheets](/en/docs/formats/xlsx/)
- [PPTX Presentations](/en/docs/formats/pptx/)
- [PDF Documents](/en/docs/formats/pdf/)

For file-level compatibility evidence and boundaries, see [Compatibility & Limits](/en/docs/reference/compatibility/).
