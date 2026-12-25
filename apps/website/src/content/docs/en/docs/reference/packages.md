---
title: Packages & Exports
description: Summary of all public wasmoffice workspace packages, subpath exports, and responsibility boundaries.
---

All 14 packages below are live on npm at `0.0.3`. Pin matching versions while the SDK is a work in progress.

| Package | Subpaths / Primary Exports | Responsibility |
| --- | --- | --- |
| `@wasmoffice/react` | `./docx`, `./xlsx`, `./pptx`, `./pdf` | React 19 editor components and imperative `mountEditor` |
| `@wasmoffice/node` | `Docx`, `Xlsx`, `Pptx`, `Pdf` | Node.js 26 ESM batching and Worker pool |
| `@wasmoffice/docx` | `./core`, `./headless`, `./web`, `./worker` | DOCX types, protocol, sync/Worker sessions, and host |
| `@wasmoffice/xlsx` | `./core`, `./headless`, `./web`, `./worker` | XLSX types, protocol, formula host, and Worker |
| `@wasmoffice/pptx` | `./core`, `./headless`, `./web`, `./worker` | PPTX types, protocol, presentation host, and Worker |
| `@wasmoffice/pdf` | `./core`, `./headless`, `./web`, `./worker` | PDF viewing, editing, redaction, conversion, and Worker |
| `@wasmoffice/wasm` | `.`, `./assets`, `./loader`, `wasmoffice-assets` | Per-format WasmGC engines, loader, and asset CLI |
| `@wasmoffice/web-core` | Internal / shared | Command queue, native input, Canvas, and generic Renderer |
| `@wasmoffice/ui` | Internal / shared | Shadow DOM default shell, controls, l10n, and themes |
| `@wasmoffice/ai-review` | `.`, `./plugin` | Local audit, privacy redaction, and reviewable AI edit plugin |
| `@wasmoffice/agent-core` | `.`, `./deck`, `./mcp-http` | Zero-DOM Agent tool catalog, skill registry, transport, and HTTP MCP |
| `@wasmoffice/agent-mcp` | `.`, `./mcp`, `./cli`, `wasmoffice-agent` | Local stdio MCP server, CLI, workspace guard, and Node adapter |
| `@wasmoffice/copilot` | `.`, `./plugin` | Decoupled Web/React AI Copilot plugin |
| `@wasmoffice/dsh-wasmoffice` | `.` | DSH plugin adapter bridging tool catalogs, skills, and approvals |

`@wasmoffice/devtools` is a standalone development-time snapshot inspector excluded from release tarballs.
