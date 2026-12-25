---
title: Compatibility & Limits
description: Browser engine requirements, runtime support matrix, per-format size budgets, and explicit boundaries.
---

## Runtime Support

| Host Environment | Status | Notes |
| --- | --- | --- |
| Chrome / Chromium (WasmGC + OffscreenCanvas) | **Supported** | Verified on `Google Chrome 158.0.8127.36` (React `19.3.1` + Vite `8.3.5` from isolated `.tgz` tarballs) and `test-lab/` Playwright Chromium `153.0.8010.12` |
| Node.js 26 (ESM) | **Supported** | Verified on Node.js `26.15.1` (24/24 P25–P29 checks, isolated `.tgz` tarball install, 4-format round-trip) |
| Bun (headless server) | **Headless server verified** | Verified on Bun `1.5.0` (24/24 P25–P29 checks); browser/bundler/production app integration not yet claimed |
| WebView2, Safari, WKWebView | **Unverified** | No host-specific verification or support claim yet |
| Firefox | Out of scope | No maintained test matrix |
| Standalone native CLI | Implemented in repo (P37) | Binary release not yet published |
| Go / Rust / Python / Swift bindings | Planned (P44) | Built on the same MoonBit core + native C ABI |

## Build & Protocol Constraints

- **Per-format Wasm budget**: Each `<format>.wasm` optimized with `moon-wasm-opt -Oz` is hard-capped at `16 MiB` (16,777,216 B); `inspect.wasm` is capped at `4 MiB` (4,194,304 B).
- **Protocol surface**: 418 operations (355 public + 63 internal), all `typedRequest: true`.
- **ABI version**: Currently **ABI 19** (`js-string` plus 64 KiB linear memory scratchpad chunking).
- **Localization**: Default editor UI ships `zh-CN` and `en-US`; the website and examples support five locales (`en`, `zh`, `ja`, `ko`, `es`), and docs support `en` and `zh` (other locales fall back to `en`).

## Current Wasm Engine Sizes

The exact byte counts below are **historical published Linux `0.0.2` baseline sizes** from `asset-manifest.json` until `0.0.3` publishes on Linux CI and Cloudflare Workers Builds (the table will be refreshed with published Linux `0.0.3` sizes post-publish). They represent Wasm artifact sizes, distinct from each npm package's `unpackedSize`.

| Artifact | Size (Bytes) | Size | Hard Budget |
| --- | --- | --- | --- |
| `docx.wasm` | 5,140,963 | 4.90 MiB | 16 MiB (16,777,216 B) |
| `xlsx.wasm` | 4,582,525 | 4.37 MiB | 16 MiB (16,777,216 B) |
| `pptx.wasm` | 5,065,654 | 4.83 MiB | 16 MiB (16,777,216 B) |
| `pdf.wasm` | 8,778,356 | 8.37 MiB | 16 MiB (16,777,216 B) |
| `inspect.wasm` | 210,032 | 205.1 KiB | 4 MiB (4,194,304 B) |

## Working-Tree P25–P30 Verification Status

- **Verified in local working tree**:
  - **Node.js `26.15.1` (ESM)**: Verified 24/24 P25–P29 checks and isolated `.tgz` tarball install (0 symlinks, 4-format round-trip, `examples/node-sdk` typecheck OK). `inspect(filePath, { maxBytes })` follows `NodeOpenOptions.maxBytes` (hard limit for non-ranged reads; files above threshold switch to ranged reads bounded by `budget.maxReadBytes`).
  - **Bun `1.5.0`**: Verified 24/24 P25–P29 checks (`probeRuntime` reports `runtime.kind: "bun"`, identical 24/24 pass to Node.js `26.15.1`). Browser, bundler, and production app integration are not yet claimed beyond the headless server suite.
  - **Browser (`Google Chrome 158.0.8127.36`) + React `19.3.1` + Vite `8.3.5`**: Verified from isolated local `.tgz` tarballs (0 symlinks, 20 assets copied by `wasmoffice-assets`, negative manifest/font checks rejected, `OfficeViewer` read-only blocks save/edit and fetches `inspect.wasm` + `docx.wasm` only, `OfficeEditor` switches DOCX -> XLSX -> PDF cleanly with 0 console/page errors, `reveal()` highlight renders and `Escape` clears it).
  - **Core capabilities**: Node.js `inspect` and `openDocument` format detection; pure-CPU headless `render`, `renderThumbnail`, and `renderPages`; streaming `blocks`, `rows`, and `searchText` APIs plus `DocumentLocation` navigation; `probeRuntime`, unified React `OfficeEditor` / `OfficeViewer`, and 4-format `reveal()`; `host-bridge` bindings and ZIP64 stream writer.
- **Verified in `test-lab/` (`elliothux/wasmoffice-test` @ `628e10c59f807f60be8432828a0fb165758307d2`)**:
  - **Environment**: Playwright Chromium `153.0.8010.12`, `xmllint 20914`, `qpdf 11.9.0`, `pdftotext 24.02.0`, `ffmpeg`.
  - **Unit & integration suites passed**: `p21-protocol-generator` (3/3, 438 ops), `engine-loader` / `worker-output` / `command-queue` / `editor-store` (all passed), `node-sdk` (7/7), `node-sdk-regressions` (7/7), `ui-package` (3/3, 3109 expect calls), `p24-local-delivery` (5/5), `p25-p29-sdk` (5/5, 334 expect calls), `p30-distribution` (3/3, 71 expect calls).
  - **Playwright Chromium suites passed**: `p26-p30-unified-sdk` (4/4), `p24-cross-end-delivery` (6/6), `p23-sdk-lifecycle` (7/7), `p23-regressions` (3/3), `react-sdk` (2/2), `sdk-deployment` (2/2), `p15-2-stream` (4/4), `p15-http-range` (6/6), `wasmoffice-p15-4-checkpoint` (5/5), `wasmoffice-p15-4-crash-replay` (12/12).
  - **Static checks passed**: `typecheck` (0 errors), `lint` (1128 files, 0 warnings/errors), `format:check`, `check:lines`.
  - **Regressions caught and fixed**: `packages/ui/src/singleton.ts` (`globalThis` singleton guard restored for Node/SSR) and `packages/node/src/pool.ts` (P22 `close()` queue drain restored).
- **Unexecuted / deferred / out of scope**:
  - Full private loop (`bun run test`) and external upstream corpus originals.
  - `WebView2`, `Safari`, `WKWebView`, and Bun browser/bundler app integration.
  - `mooncakes` `wasmoffice/bridge` publishing (depends on 5 private internal modules).
  - Cloudflare deploy and non-npm distribution channels beyond `0.0.3`.
  - Reader-side ZIP64 data-descriptor guard in `modules/core/src/archive/package.mbt`.

## Explicitly Out of Scope (Current)

- VBA macro execution and legacy binary formats (`.doc` / `.xls` / `.ppt`).
- OCR (P40), PDF certificate verification/signing (P41), and real-time multi-user sync (P46 / P47).
