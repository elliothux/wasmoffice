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

> **WIP — Work in progress.** Seventeen [npm packages](docs/p30-sdk-distribution.md#npm-005-发布记录) are available at `0.0.5`, alongside standalone native CLI binaries, MoonBit modules, and 9 non-JS language bindings across 16 distribution channels ([release notes](docs/releases/0.0.5.md)). Start with the [installation guide](apps/website/src/content/docs/en/docs/get-started.mdx) for Node.js >=24 ESM and React 19 on Chromium. See the [format contract](docs/references/formats.md) for current limits and the [roadmap](docs/references/roadmap.md) for planned work.

## Introduction

wasmoffice provides document preview, editing, formula calculation, reading, writing, and format conversion through a single shared engine. Developers can embed customizable UI components into web applications or run the SDK headless in Node.js — without a headless browser, LibreOffice cluster, or external transcoding service.

| Format | Core Scope |
| --- | --- |
| **DOCX** | Rich text and table editing, CJK layout, headers/footers, comments, content controls, and same-layout PDF export |
| **XLSX** | Sparse grid editing, formula recalculation, dynamic arrays, pivot tables, charts, data rules, and print/export |
| **PPTX** | Slide masters and layouts, vector shapes, SmartArt, charts, media/slideshow playback, and PDF export |
| **PDF** | Bounded parsing, text search and selection, in-place editing, annotations, forms, true redaction, and Office conversion |

The current release covers Chrome/Chromium, Node.js >=24, a standalone 4-platform native CLI, and 9 language bindings (`P54`) built on one MoonBit core with typed command contracts. Planned work follows the [roadmap](docs/references/roadmap.md).

## Documentation

| Document | Purpose |
| --- | --- |
| [Documentation index](docs/README.md) | Master index and phase status (`P0–P54`, `C0`, `R0–R3`, `G2`) |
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
