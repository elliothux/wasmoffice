---
title: DOCX Documents
description: DOCX sessions, paragraph and table layout, CJK/IME input, template filling, comments, revisions, and same-layout PDF export.
---

`docx.wasm` holds the authoritative document state, undo/redo history, glyph shaping, and pagination inside the MoonBit core. The browser only paints `FlatSceneBuffer` and forwards native IME events.

## Core Capabilities

- **Create & open**: `blank: true` for empty documents, `Uint8Array` buffers, and HTTP `Range` 206 streaming opens.
- **Editing & formatting**: Body/table cells, styles, themes, lists, hyperlinks, headers/footers, footnotes/endnotes, sections, and math equations.
- **Review & templates**: Local comments and tracked changes, search and replace (`replaceAllText`), and placeholder filling (`fillTemplate`).
- **Save & export**: Preserves untouched XML and resource relationships on `.docx` write-back; exports same-layout PDF.

## Entrypoints

- React: `@wasmoffice/react/docx` (`DocxEditor` / `mountEditor`)
- Vanilla Web: `@wasmoffice/docx/web` (`mountWebEditor`)
- Headless Worker: `@wasmoffice/docx/headless` (`DocxWorkerSession`)
- Node.js: `@wasmoffice/node` (`Docx`)

Try it live: [Product Architecture Whitepaper](/en/examples/docx/business-report/) · [Service Agreement Template](/en/examples/docx/contract-review/).

## Current Boundaries

- Legacy binary `.doc` files support best-effort read-only import via on-demand `legacy-import.wasm` (P42); macro execution remains unsupported.
- Unsupported or unpreservable XML features emit diagnostics rather than dropping content silently.
- Proofing/citation providers (P40), custom embedded objects (P43), and real-time collaboration (P49) are opt-in and leave single-user sessions isolated.
