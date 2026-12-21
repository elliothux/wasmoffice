<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="apps/website/public/brand/logo-mark.svg" />
    <source media="(prefers-color-scheme: light)" srcset="apps/website/public/brand/logo-mark-light.svg" />
    <img alt="wasmoffice" src="apps/website/public/brand/logo-mark-light.svg" width="64" height="64" />
  </picture>
</p>

<h1 align="center">wasmoffice</h1>

<p align="center">
  The Office engine built for the future — a zero-dependency, embeddable, extensible open-source Office SDK.
</p>

> **WIP — Work in progress.** No public package has been released yet (0 external users; public distribution is planned in [P35](docs/p35-sdk-distribution.md)). The current baseline (`P0–P24`, `C0`, `R2/R3`, and `G4`) implements local `DOCX`, `XLSX`, `PPTX`, and `PDF` capabilities for Chrome/Chromium and Node.js. Additional features such as sparse large-sheet streaming, markup import, diff, plugins, AI/MCP tools, real-time sync, CLI, and non-JS language bindings remain planned or in research (`P25–P42`) on the [roadmap](docs/references/roadmap.md). See the [format contract](docs/references/formats.md) and [compatibility matrix](docs/references/compatibility.md) for verified support and limits.

## Introduction

wasmoffice provides document preview, editing, formula calculation, reading, writing, and format conversion through a single shared engine. Developers can embed customizable UI components into web applications or run the SDK headless in Node.js — without a headless browser, LibreOffice cluster, or external transcoding service.

| Format | Core Scope |
| --- | --- |
| **DOCX** | Rich text and table editing, CJK layout, headers/footers, comments, content controls, and same-layout PDF export |
| **XLSX** | Sparse grid editing, formula recalculation, dynamic arrays, pivot tables, charts, data rules, and print/export |
| **PPTX** | Slide masters and layouts, vector shapes, SmartArt, charts, media/slideshow playback, and PDF export |
| **PDF** | Bounded parsing, text search and selection, in-place editing, annotations, forms, true redaction, and Office conversion |

The current target covers Chrome/Chromium and Node.js through one MoonBit/WebAssembly core with typed command contracts. Other runtimes, CLI workflows, and ecosystem extensions follow the [roadmap](docs/references/roadmap.md).

## Documentation

| Document | Purpose |
| --- | --- |
| [Documentation index](docs/README.md) | Master index and phase status (`P0–P42`, `C0`, `R0–R3`, `G2`) |
| [SDK contract](docs/references/sdk.md) | Product goals and core/host responsibility boundaries |
| [Format contract](docs/references/formats.md) | Delivered APIs, fidelity, and safety budgets per format |
| [Compatibility matrix](docs/references/compatibility.md) | Real-file evidence, upstream baselines, and open gaps |
| [Product roadmap](docs/references/roadmap.md) | Phase ordering, priorities, and dependencies |
| [Development guide](docs/references/development.md) | Workspace layout, pinned toolchains, and commands |
| [Testing guide](docs/references/testing.md) | Focused verification workflow and evidence rules |
| [Documentation conventions](docs/references/README.md) | Structure, numbering, and technical writing rules |
| [Agent guidelines](AGENTS.md) | Execution, implementation, and validation rules |

## License

[Apache-2.0](LICENSE). Reference projects, fonts, and test fixtures retain their own licenses; using them for research does not change their licensing terms.
