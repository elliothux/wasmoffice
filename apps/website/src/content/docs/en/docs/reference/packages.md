---
title: Packages & Exports
description: Summary of all public wasmoffice workspace packages, subpath exports, and responsibility boundaries.
---

All 17 packages below are targeted for npm at `0.0.5` (ABI `19`). Pin matching versions while the SDK is a work in progress.

| Package | Subpaths / Primary Exports | Responsibility |
| --- | --- | --- |
| `@wasmoffice/react` | `./docx`, `./xlsx`, `./pptx`, `./pdf`, `./collaboration` | React 19 editor components, imperative `mountEditor`, and collaboration UI |
| `@wasmoffice/web-element` | `.`, `./vue`, `./svelte`, `./solid` | `<wasmoffice-editor>` Custom Element wrapping React 19 UI with Vue/Svelte/Solid typings |
| `@wasmoffice/node` | `Docx`, `Xlsx`, `Pptx`, `Pdf`, collaboration APIs | Node.js >=24 ESM batching, Worker pool, importers, providers, signatures, and collaboration replica |
| `@wasmoffice/docx` | `./core`, `./headless`, `./web`, `./worker` | DOCX types, protocol, sync/Worker sessions, diff, proofing/citations, and host |
| `@wasmoffice/xlsx` | `./core`, `./headless`, `./web`, `./worker`, `./udf-host` | XLSX types, protocol, formula/UDF host, and Worker |
| `@wasmoffice/pptx` | `./core`, `./headless`, `./web`, `./worker` | PPTX types, protocol, presentation host, custom objects, and Worker |
| `@wasmoffice/pdf` | `./core`, `./headless`, `./web`, `./worker` | PDF viewing, editing, OCR, signatures, redaction, conversion, and Worker |
| `@wasmoffice/wasm` | `.`, `./assets`, `./importers`, `./collaboration`, `./loader`, `wasmoffice-assets` | Per-format WasmGC engines, `inspect.wasm`, `collaboration.wasm`, 5 importers, loader, and asset CLI |
| `@wasmoffice/web-core` | Internal / shared | Command queue, native input, Canvas, generic Renderer, providers, and overlays |
| `@wasmoffice/ui` | Internal / shared | Shadow DOM default shell, controls, l10n, plugin host, and themes |
| `@wasmoffice/ai-review` | `.`, `./plugin` | Local audit, privacy redaction, and reviewable AI edit plugin |
| `@wasmoffice/agent-core` | `.`, `./deck`, `./mcp-http` | Zero-DOM Agent tool catalog, skill registry, transport, and HTTP MCP |
| `@wasmoffice/agent-mcp` | `.`, `./mcp`, `./cli`, `wasmoffice-agent` | Local stdio MCP server, CLI, workspace guard, and Node adapter |
| `@wasmoffice/copilot` | `.`, `./plugin` | Decoupled Web/React AI Copilot plugin |
| `@wasmoffice/dsh-wasmoffice` | `.` | DSH plugin adapter bridging tool catalogs, skills, and approvals |
| `@wasmoffice/collaboration` | `.`, `./protocol`, `./presence`, `./types`, `./provider` | Zero-dependency CRDT client room, WOCB v1 protocol, presence, and offline queue |
| `@wasmoffice/collaboration-server` | `.`, `./protocol`, `./storage`, `./ws-server`, `./config`, `./cli`, `wasmoffice-collaboration` | Zero-dependency Node.js >=24 collaboration server, storage adapters, CLI, and `Dockerfile` |

`@wasmoffice/devtools` is a standalone development-time snapshot inspector excluded from release tarballs.
