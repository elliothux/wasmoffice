<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="apps/website/public/brand/logo-mark.svg" />
    <source media="(prefers-color-scheme: light)" srcset="apps/website/public/brand/logo-mark-light.svg" />
    <img alt="wasmoffice" src="apps/website/public/brand/logo-mark-light.svg" width="64" height="64" />
  </picture>
</p>

<h1 align="center">wasmoffice</h1>

<p align="center">
  A cross-platform, self-contained, high-performance Office engine and embeddable SDK — with zero external sidecar or headless-browser dependencies.
</p>

> **WIP — Work in progress.** Twenty-one npm packages are available at `0.0.6` (ABI `20`), alongside 9 public MoonBit modules, standalone native CLI binaries, and 9 non-JS language bindings (`wasmoffice.dev/sdk` for Go, `wasmoffice.dev/wasmoffice.git` for Swift). Start with the [installation guide](apps/website/src/content/docs/en/docs/get-started.mdx) for Node.js >=24 ESM and React/Vue/Svelte/Solid on desktop Chromium, Firefox, and macOS Safari. See the [compatibility guide](apps/website/src/content/docs/en/docs/reference/compatibility.md) for current limits and the [documentation site](https://wasmoffice.dev/en/docs/) for full usage guides.

## Introduction

wasmoffice delivers document preview, rendering, interactive editing, formula calculation, structured reading/writing, and format conversion through one self-contained engine across Web browsers, Node.js, native CLI, desktop hosts, and multi-language bindings. Embed customizable UI components in web apps or run headless in-process anywhere — with zero external runtime dependencies (no sidecar rendering/transcoding servers, LibreOffice clusters, or headless browsers).

| Format | Core Scope |
| --- | --- |
| **DOCX** | Rich text and table editing, CJK layout, headers/footers, comments, content controls, and same-layout PDF export |
| **XLSX** | Sparse grid editing, formula recalculation, dynamic arrays, pivot tables, charts, data rules, and print/export |
| **PPTX** | Slide masters and layouts, vector shapes, SmartArt, charts, media/slideshow playback, and PDF export |
| **PDF** | Bounded parsing, text search and selection, in-place editing, annotations, forms, true redaction, and Office conversion |

The current release covers desktop Chromium, Firefox, and macOS Safari, Node.js >=24, a standalone 4-platform native CLI, 9 language bindings (`P54`), and the ABI `20` on-demand font system (`P55`) built on one MoonBit core with typed command contracts. Internal engineering docs (`internal/docs/`), commercial Enterprise plugins (`internal/enterprise/`), and the verification lab (`internal/test-lab/`) live in the private `internal/` submodule.

## Documentation

| Document | Purpose |
| --- | --- |
| [Documentation site](https://wasmoffice.dev/en/docs/) | Published user guides, API docs, and examples |
| [Getting started](apps/website/src/content/docs/en/docs/get-started.mdx) | Installation, quick start, and static asset setup |
| [Formats overview](apps/website/src/content/docs/en/docs/formats/index.md) | Delivered capabilities and limits per format |
| [Packages & exports](apps/website/src/content/docs/en/docs/reference/packages.md) | Published npm packages, CLI, and language bindings |
| [Compatibility & limits](apps/website/src/content/docs/en/docs/reference/compatibility.md) | Runtime support matrix, Wasm budgets, and boundaries |
| [Architecture & roadmap](apps/website/src/content/docs/en/docs/reference/architecture.md) | Core/host boundaries, module layers, and planned direction |
| [Agent guidelines](AGENTS.md) | Execution, implementation, and validation rules |

## License

[Apache-2.0](LICENSE). Reference projects, fonts, and test fixtures retain their own licenses; using them for research does not change their licensing terms.
