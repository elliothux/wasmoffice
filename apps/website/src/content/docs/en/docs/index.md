---
title: wasmoffice Documentation
description: Documentation home for the zero-dependency, high-performance, embeddable Office SDK covering DOCX, XLSX, PPTX, and PDF.
---

wasmoffice is an open-source embeddable Office SDK powered by a single **MoonBit + WasmGC** core. Parsing, editing semantics, formula recalculation, glyph shaping, pagination, drawing commands, and PDF export all run inside that core locally in browsers and Node.js with **zero external rendering service dependencies**.

> **Status notice**: Version `0.0.6` (21 npm packages, 9 public MoonBit modules, ABI `20`) targets 16 distribution channels (including standalone CLI and 9 non-JS language bindings). The SDK is a work in progress. Browsers target desktop **Chrome / Chromium**, **Firefox**, and **macOS Safari**, and the server SDK targets **Node.js >=24 ESM**. P55 on-demand fonts (`@wasmoffice/fonts`, `fonts.manifest.json`, `https://fonts.wasmoffice.dev`), Vue 3 / Svelte 5 / Solid thin wrappers, optional real-time collaboration (P46–P52), `@wasmoffice/web-element` (P54), 5 on-demand external importers (P42), host OCR/proofing/citation providers (P40), PDF signature verification/incremental signing (P41), and custom functions/objects (P43) are included. Native C ABI bindings cover Rust, Python, Go (`wasmoffice.dev/sdk`), Java, .NET, Dart, Swift, Ruby, and Elixir (P44/P54).

## Key Capabilities

- **No headless browser or rendering cluster**: Zero dependency on Puppeteer, Chromium, or LibreOffice daemons.
- **Native four-format editing + 23 external importers**: DOCX, XLSX, PPTX, and PDF parse and serialize natively; 5 optional `*-import.wasm` modules load on demand for ODF, XML packages, publication/email, legacy binary, and iWork files.
- **Composable component embedding**: The default web UI uses React 19, open Shadow DOM, Tailwind CSS, and Base UI—not an `iframe`. Dedicated `@wasmoffice/vue`, `@wasmoffice/svelte`, and `@wasmoffice/solid` wrappers mirror `@wasmoffice/react` (workspace, next npm release), and `@wasmoffice/web-element` exposes format-isolated Custom Elements for Vanilla JS and HTML.
- **Per-format code splitting & optional collaboration**: Ships `docx.wasm`, `xlsx.wasm`, `pptx.wasm`, and `pdf.wasm` separately (16 MiB cap each), plus standalone on-demand `collaboration.wasm` (4 MiB cap).

## Recommended Reading

- First integration: [Install & First Document](/en/docs/get-started/)
- Hosting static assets & fonts: [Static Assets & wasmoffice-assets](/en/docs/assets/)
- Production security & policies: [Deployment & CSP](/en/docs/deployment/)
- Format capabilities: [Formats Overview](/en/docs/formats/)
- Embedding & runtimes: [React SDK](/en/docs/sdks/react/) · [Web & Headless Worker](/en/docs/sdks/web/) · [Node.js SDK](/en/docs/sdks/node/) · [Standalone CLI](/en/docs/sdks/cli/) · [Language Bindings & MoonBit](/en/docs/sdks/bindings/)
- Live playground: [Interactive Examples & Source](/en/examples/)
