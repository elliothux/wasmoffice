---
title: wasmoffice Documentation
description: Documentation home for the zero-dependency, high-performance, embeddable Office SDK covering DOCX, XLSX, PPTX, and PDF.
---

wasmoffice is an open-source embeddable Office SDK powered by a single **MoonBit + WasmGC** core. Parsing, editing semantics, formula recalculation, glyph shaping, pagination, drawing commands, and PDF export all run inside that core locally in browsers and Node.js with **zero external rendering service dependencies**.

> **Status notice**: Version `0.0.3` (14 packages) is preparing for npm release. The SDK is a work in progress. Browsers target **Chrome / Chromium** first, and the server SDK targets **Node.js 26 ESM**. The native C ABI, CLI (P37), and Rust `tiny-skia` rasterizer (P38) are implemented in the repository; Go, Python, and Swift bindings remain on the roadmap.

## Key Capabilities

- **No headless browser or rendering cluster**: Zero dependency on Puppeteer, Chromium, or LibreOffice daemons.
- **Native four-format editing**: DOCX, XLSX, PPTX, and PDF parse and serialize natively instead of approximating documents through HTML.
- **Composable component embedding**: The default web UI uses React 19, open Shadow DOM, Tailwind CSS, and Base UI—not an `iframe`.
- **Per-format code splitting**: Ships `docx.wasm`, `xlsx.wasm`, `pptx.wasm`, and `pdf.wasm` separately, each capped at 16 MiB.

## Recommended Reading

- First integration: [Install & First Document](/en/docs/get-started/)
- Hosting static assets & fonts: [Static Assets & wasmoffice-assets](/en/docs/assets/)
- Production security & policies: [Deployment & CSP](/en/docs/deployment/)
- Format capabilities: [Formats Overview](/en/docs/formats/)
- Embedding components: [React SDK](/en/docs/sdks/react/) · [Web & Headless Worker](/en/docs/sdks/web/) · [Node.js SDK](/en/docs/sdks/node/)
- Live playground: [Interactive Examples & Source](/en/examples/)
