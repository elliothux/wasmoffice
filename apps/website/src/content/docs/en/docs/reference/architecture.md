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

- **Completed core & ecosystem baseline (`0.0.6`)**: P0–P55 and R4 have delivered their declared scopes (21 npm packages, 9 public MoonBit modules, ABI `20`).
- P25–P31 cover large sheets, unified APIs, headless rendering, extraction, runtime embedding, npm distribution, and viewport interaction.
- P32–P39 cover markup import, templates, atomic edits and plugins, diff, AI review, native C ABI/CLI (P37), Rust `tiny-skia` rasterizer (P38), and Agent tools/MCP/Copilot (P39).
- P40–P45 cover host OCR/proofing/citation providers, PDF signatures, 5 on-demand external importers (23 formats), custom functions & objects, multi-language C ABI bindings, and `<wasmoffice-editor>` client adapter research (GPUI/Flutter deferred).
- P46–P52 deliver real-time collaboration: standalone `collaboration.wasm` (`bobzhang/yrs@0.1.7`), `@wasmoffice/collaboration`, `@wasmoffice/collaboration-server`, format-specific merging (XLSX/DOCX/PPTX/PDF), `@wasmoffice/react/collaboration`, and Docker/CI-verified PostgreSQL 17 + RustFS (S3) + Redis 7 storage.
- P54 delivers full-platform distribution: unified `WasmOffice` naming, productized `@wasmoffice/web-element`, 4-platform native libraries (`linux-x64`, `linux-arm64`, `darwin-arm64`, `windows-x64`), 9 non-JS bindings (including Ruby and Elixir), CLI packaging, and Infisical OIDC CI/Release pipelines.
