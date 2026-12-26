---
title: XLSX Spreadsheets
description: XLSX grid editing, formula dependency recalculation, dynamic arrays, pivot tables, conditional formatting, and CSV/TSV import.
---

`xlsx.wasm` manages the sheet model, formula dependency graph, computed values, pivot tables, and viewport state inside the core. Visible cell windows cross Wasm and Worker boundaries in compact arrays.

## Core Capabilities

- **Grid & formulas**: Cell read/write, automatic dependency recalculation, dynamic array spills, and date/number formatting.
- **Analytics**: Pivot tables, conditional formatting, sorting/filtering, text-to-columns, deduplication, consolidation, subtotals, and Goal Seek (cancellable via `AbortSignal`).
- **Delimited text import**: `.csv` / `.tsv` files import as text by default; enable number, date, or formula parsing explicitly.
- **Save & print**: Native `.xlsx` save and basic print / PDF export.

## Entrypoints

- React: `@wasmoffice/react/xlsx` (`XlsxEditor` / `mountEditor`)
- Vanilla Web: `@wasmoffice/xlsx/web`
- Headless Worker: `@wasmoffice/xlsx/headless` (`XlsxWorkerSession`)
- Node.js: `@wasmoffice/node` (`Xlsx`)

Try it live: [SaaS Quarterly Financial Model](/en/examples/xlsx/financial-model/) · [Regional Quarterly Sales Attainment](/en/examples/xlsx/sales-analysis/).

## Current Boundaries

- VBA macro execution is not supported; legacy `.xls` / `.xlsb` files support best-effort import via on-demand `legacy-import.wasm` (P42).
- Sparse large-sheet partial edits and streaming saves (P25), batched custom UDFs (P43), and real-time axis/formula collaboration (P48) are implemented.
