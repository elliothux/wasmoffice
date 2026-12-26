---
title: Compatibility & Limits
description: Browser engine requirements, runtime support matrix, per-format size budgets, and explicit boundaries.
---

## Runtime Support

| Host Environment | Status | Notes |
| --- | --- | --- |
| Chrome / Chromium (WasmGC + OffscreenCanvas) | **Supported** | Verified on `Google Chrome 158.0.8127.36` (React `19.3.1` + Vite `8.3.5` from isolated `.tgz` tarballs) and `test-lab/` Playwright Chromium `153.0.8010.12` |
| Node.js >=24 (ESM) | **Supported** | Verified on Node.js `26.15.1` (24/24 P25–P29 checks, isolated `.tgz` tarball install, 4-format round-trip) and `24.24.0` (runtime probe, 4-format smoke, `node:sqlite` WAL, symlink CLI) |
| Bun (headless server) | **Headless server verified** | Verified on Bun `1.5.0` (24/24 P25–P29 checks); browser/bundler/production app integration not yet claimed |
| WebView2, Safari, WKWebView | **Unverified** | No host-specific verification or support claim yet |
| Firefox | Out of scope | No maintained test matrix |
| Standalone native CLI | Implemented in repo (P37) | Binary release not yet published |
| Rust / Python / Go / Java / .NET / Dart bindings | Implemented in repo (P44) | Verified on Linux x86_64 against `libwasmoffice_native.so`; registry packages not yet published |
| Swift bindings | Unverified (P44) | Source and SPM manifest present; no Swift toolchain on Linux |
| `<wasmoffice-editor>` custom element | Verified in Chromium (P45) | GPUI and Flutter prototypes remain `defer` (headless Linux only) |

## Build & Protocol Constraints

- **Per-format Wasm budget**: Each `<format>.wasm` optimized with `moon-wasm-opt -Oz` is hard-capped at `16 MiB` (16,777,216 B); `inspect.wasm`, `collaboration.wasm`, and each of the 5 `*-import.wasm` modules are capped at `4 MiB` (4,194,304 B).
- **Protocol surface**: 512 logical operations (449 public + 63 internal), all `typedRequest: true`.
- **ABI version**: Currently **ABI 19** (`js-string` plus 64 KiB linear memory scratchpad chunking).
- **Localization**: Default editor UI ships `zh-CN` and `en-US`; the website and examples support five locales (`en`, `zh`, `ja`, `ko`, `es`), and docs support `en` and `zh` (other locales fall back to `en`).

## Published Wasm Engine Sizes

The table below lists the **published Linux `0.0.4` sizes**, verified byte-for-byte against `@wasmoffice/wasm@0.0.4` and `https://wasmoffice.dev/wasmoffice/asset-manifest.json`. Prior published `0.0.3` baseline sizes remain archived in `docs/releases/0.0.3.md`.

| Artifact | Size (Bytes) | Hard Budget |
| --- | ---: | ---: |
| `docx.wasm` | 5,454,544 | 16 MiB (16,777,216 B) |
| `xlsx.wasm` | 4,810,045 | 16 MiB (16,777,216 B) |
| `pptx.wasm` | 5,254,680 | 16 MiB (16,777,216 B) |
| `pdf.wasm` | 8,988,653 | 16 MiB (16,777,216 B) |
| `inspect.wasm` | 264,135 | 4 MiB (4,194,304 B) |
| `collaboration.wasm` | 440,106 | 4 MiB (4,194,304 B) |
| `odf-import.wasm` | 255,612 | 4 MiB (4,194,304 B) |
| `xml-packages-import.wasm` | 224,069 | 4 MiB (4,194,304 B) |
| `publication-import.wasm` | 217,175 | 4 MiB (4,194,304 B) |
| `legacy-import.wasm` | 331,678 | 4 MiB (4,194,304 B) |
| `iwork-import.wasm` | 194,047 | 4 MiB (4,194,304 B) |

## Verification & Scope Summary

- **Verified in published `0.0.4`**:
  - P40–P43 host providers, PDF signature verification & incremental signing, 23 external format importers (5 on-demand Wasm modules), XLSX batched UDFs, and four-format custom objects.
  - P44 native C ABI bindings (Rust, Python, Go, Java 21 FFM, .NET 10, Dart FFI) on Linux x86_64 (`libwasmoffice_native.so`).
  - P45 `<wasmoffice-editor>` custom element in Chromium (Vanilla, Vue, Svelte harnesses).
  - P46–P52 real-time collaboration: `bobzhang/yrs@0.1.7`, WOCB v1 framing, zero-dependency `@wasmoffice/collaboration` & `@wasmoffice/collaboration-server`, per-format merging, React collaboration UI, and real PostgreSQL 17 + RustFS v1.1.0 (S3) + Redis 7 Docker/CI verification.
- **Unexecuted / deferred / out of scope**:
  - `WebView2`, `Safari`, `WKWebView`, and Bun browser/bundler app integration.
  - Swift binding verification on macOS/iOS/Linux Swift toolchain.
  - GPUI and Flutter host prototypes (`defer` pending GPU/mobile device verification).
  - Non-npm distribution channels (native CLI binaries, `crates.io`, PyPI, Maven, NuGet, `pub.dev`) and `mooncakes` updates beyond `0.0.2`.
  - Multi-region HA PostgreSQL/S3/Redis clusters and hardware power-loss durability tests.

## Explicitly Out of Scope (Current)

- VBA macro execution (legacy `.doc` / `.xls` / `.ppt` support best-effort import via on-demand `legacy-import.wasm`).
- Built-in remote OCR, proofing, Zotero, KMS/HSM, or OCSP/CRL services (hosts inject their own providers, signers, and verifiers).
- Collaborative editing of PDF body text, page reordering/rotation, signing, and redaction (blocked during shared sessions).
