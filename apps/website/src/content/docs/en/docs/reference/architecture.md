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
- P25–P31 cover large sheets, unified APIs, headless rendering, extraction, runtime embedding, npm consumption checks, and viewport interaction.
- P32–P36 cover markup import, templates, atomic edits and plugins, diff, and AI review.
- P37–P44 cover the CLI, Rust rendering, agent tools, host services, PDF signatures, importers, functions and objects, and language bindings.
- P45 evaluates client adapters. Collaboration is planned for P46–P52.
- P46–P47 cover CRDT merges and client and server SDKs. P48–P50 cover XLSX, DOCX, PPTX, and PDF annotations and forms.
- P51–P52 cover shared selections, conflict resolution, service deployment, and version recovery.
