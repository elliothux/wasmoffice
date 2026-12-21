---
title: Architecture & Roadmap
description: Division between MoonBit core and host runtime, rendering pipeline, and evolution from WasmGC to native multi-language bindings.
---

## Core vs. Host Responsibilities

wasmoffice follows the principle **"keep document logic inside MoonBit; keep platform adapters thin"**:

| Layer | MoonBit / Wasm Core | TypeScript / Host |
| --- | --- | --- |
| Files & model | ZIP/OPC, XML, authoritative state, object IDs | Fetching input bytes, saving outputs |
| Editing & compute | Command semantics, formula dependency graph, undo/redo | Capturing events and dispatching commands |
| Layout & painting | Glyph shaping, pagination, hit-testing, `FlatSceneBuffer` | Canvas / OffscreenCanvas draw execution, bitmap decode |
| Platform & UI | — | DOM, IME lifecycle, clipboard, a11y, Shadow DOM shell |

## Rendering & Transport Pipeline

All four formats encode `FlatSceneBuffer` directly in MoonBit (semantic node IDs, dirty bounds, and draw command offsets). Workers rasterize static backdrops and dirty regions onto `OffscreenCanvas`, while the main thread overlays carets and selections to avoid full-page repaints.

## Multi-Language & Ecosystem Roadmap

- **Completed core baseline**: P0–P24, C0, and R2/R3 shipped their declared scopes; all four Web SDKs and the Node.js SDK run locally.
- **Data & document depth**: P25 (XLSX large-sheet editing & streaming save), P26 (Markdown/HTML importers), P27 (DOCX document diff).
- **AI & collaboration**: P28 (atomic batches & plugins), P29 (local audit & AI review), P32 / P42 (transaction sync & concurrent merge).
- **Cross-language & release**: P33 (native CLI), P34 (native drawing hosts), P35 (public release & hosted assets), P40 (Go / Rust / Python / Swift bindings).
