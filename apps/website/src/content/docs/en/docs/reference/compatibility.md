---
title: Compatibility & Limits
description: Browser engine requirements, runtime support matrix, per-format size budgets, and explicit boundaries.
---

## Runtime Support

| Host Environment | Status | Notes |
| --- | --- | --- |
| Chrome / Chromium (WasmGC + OffscreenCanvas) | **Supported** | Verified on `Google Chrome 158.0.8127.36` (React `19.3.1` + Vite `8.3.5` from isolated `.tgz` tarballs) and `internal/test-lab/` Playwright Chromium `153.0.8010.12` |
| Node.js >=24 (ESM) | **Supported** | Verified on Node.js `26.15.1` (24/24 P25–P29 checks, isolated `.tgz` tarball install, 4-format round-trip) and `24.24.0` (runtime probe, 4-format smoke, `node:sqlite` WAL, symlink CLI) |
| Bun (headless server) | **Headless server verified** | Verified on Bun `1.5.0` (24/24 P25–P29 checks); browser/bundler/production app integration not yet claimed |
| WebView2, Safari, WKWebView | **Unverified** | No host-specific verification or support claim yet |
| Firefox | Out of scope | No maintained test matrix |
| Standalone native CLI | **Published (`0.0.5`)** | 4-platform binaries (`.tar.gz`/`.zip`/`.deb`/`.rpm` on GitHub Releases), Homebrew Tap (`elliothux/tap/wasmoffice`), Scoop (`elliothux/scoop-bucket`), and Winget PR `#518515` |
| Rust / Python / Go / Java / .NET / Dart / Ruby / Elixir bindings | **Published (`0.0.5`)** | Verified on 4-platform CI (`linux-x64`, `linux-arm64`, `darwin-arm64`, `windows-x64`; JDK 22+ official FFM, `.NET 8+`) and published to crates.io, PyPI, Go Modules (`github.com/elliothux/wasmoffice/bindings/go@v0.0.5`; vanity `wasmoffice.dev/sdk` from `v0.0.6+`), Maven Central, NuGet, pub.dev, RubyGems, and Hex.pm |
| Swift bindings | **Published (`0.0.5`, macOS arm64)** | Verified on `macos-15` (`darwin-arm64`) via `WasmOffice.xcframework.zip` and SwiftPM (`https://wasmoffice.dev/wasmoffice.git` / `elliothux/wasmoffice-swift` tag `0.0.5`) |
| `<wasmoffice-editor>` custom element | **Published (`@wasmoffice/web-element@0.0.5`)** | Verified in Chromium across Vanilla JS, Vue 3, Svelte 5, and Solid; GPUI and Flutter prototypes remain `defer` |

## Build & Protocol Constraints

- **Per-format Wasm budget**: Each `<format>.wasm` optimized with `moon-wasm-opt -Oz` is hard-capped at `16 MiB` (16,777,216 B); `inspect.wasm`, `collaboration.wasm`, and each of the 5 `*-import.wasm` modules are capped at `4 MiB` (4,194,304 B).
- **Protocol surface**: 512 logical operations (449 public + 63 internal), all `typedRequest: true`.
- **ABI version**: Currently **ABI 19** (`js-string` plus 64 KiB linear memory scratchpad chunking).
- **Localization**: Default editor UI ships `zh-CN` and `en-US`; the website and examples support five locales (`en`, `zh`, `ja`, `ko`, `es`), and docs support `en` and `zh` (other locales fall back to `en`).

## Published Wasm Engine Sizes

The table below lists the **published Linux `0.0.5` sizes**, verified byte-for-byte against `@wasmoffice/wasm@0.0.5` and `https://wasmoffice.dev/wasmoffice/asset-manifest.json`. Prior published baselines remain archived in `internal/docs/releases/0.0.4.md` and `internal/docs/releases/0.0.3.md`.

| Artifact | Size (Bytes) | Hard Budget |
| --- | ---: | ---: |
| `docx.wasm` | 5,488,602 | 16 MiB (16,777,216 B) |
| `xlsx.wasm` | 4,843,159 | 16 MiB (16,777,216 B) |
| `pptx.wasm` | 5,293,049 | 16 MiB (16,777,216 B) |
| `pdf.wasm` | 9,002,052 | 16 MiB (16,777,216 B) |
| `inspect.wasm` | 264,135 | 4 MiB (4,194,304 B) |
| `collaboration.wasm` | 440,106 | 4 MiB (4,194,304 B) |
| `odf-import.wasm` | 255,612 | 4 MiB (4,194,304 B) |
| `xml-packages-import.wasm` | 224,069 | 4 MiB (4,194,304 B) |
| `publication-import.wasm` | 217,175 | 4 MiB (4,194,304 B) |
| `legacy-import.wasm` | 331,678 | 4 MiB (4,194,304 B) |
| `iwork-import.wasm` | 194,047 | 4 MiB (4,194,304 B) |

## Verification & Scope Summary

- **Verified in published `0.0.5`**:
  - P40–P43 host providers, PDF signature verification & incremental signing, 23 external format importers (5 on-demand Wasm modules), XLSX batched UDFs, and four-format custom objects.
  - P44 & P54 full-platform distribution: 17 npm packages (incl. `@wasmoffice/web-element`), 8 `mooncakes.io` modules at `0.0.5`, 4-platform native CLI, and all 9 language bindings (Rust, Python, Go, Java 22+ official FFM, .NET 8+, Dart FFI, macOS arm64 Swift, Ruby, and Elixir).
  - P45 `<wasmoffice-editor>` custom element in Chromium (Vanilla, Vue 3, Svelte 5, and Solid consumers).
  - P46–P52 real-time collaboration: `bobzhang/yrs@0.1.7`, WOCB v1 framing, zero-dependency `@wasmoffice/collaboration` & `@wasmoffice/collaboration-server`, per-format merging, React collaboration UI, and real PostgreSQL 17 + RustFS v1.1.0 (S3) + Redis 7 Docker/CI verification.
- **Unexecuted / deferred / out of scope**:
  - `WebView2`, `Safari`, `WKWebView`, and Bun browser/bundler app integration.
  - GPUI and Flutter host prototypes (`defer` pending GPU/mobile device verification).
  - Multi-region HA PostgreSQL/S3/Redis clusters and hardware power-loss durability tests.

## Explicitly Out of Scope (Current)

- VBA macro execution (legacy `.doc` / `.xls` / `.ppt` support best-effort import via on-demand `legacy-import.wasm`).
- Built-in remote OCR, proofing, Zotero, KMS/HSM, or OCSP/CRL services (hosts inject their own providers, signers, and verifiers).
- Collaborative editing of PDF body text, page reordering/rotation, signing, and redaction (blocked during shared sessions).
