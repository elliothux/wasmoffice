---
title: Compatibility & Limits
description: Browser engine requirements, runtime support matrix, per-format size budgets, and explicit boundaries.
---

## Runtime Support

| Host Environment | Status | Notes |
| --- | --- | --- |
| Chrome / Chromium (WasmGC + OffscreenCanvas) | **Supported** | Desktop Chromium covered in R4 tiered CI (`layer4-chromium-shards` and `layer4-chromium-only`) |
| Firefox | **Supported** | Desktop Linux Firefox covered in R4 `layer4-cross-engine-linux-firefox` |
| macOS Safari (WebKit + `safaridriver`) | **Supported** | Covered by Playwright WebKit (`layer4-cross-engine-macos-webkit`) and serial real `/usr/bin/safaridriver` smoke (`layer4-macos-safari-smoke`) |
| Node.js >=24 (ESM) | **Supported** | Verified on Node.js `26.15.1` (24/24 P25–P29 checks, isolated tarball install, 4-format round-trip) and `24.24.0` (runtime probe, 4-format smoke, `node:sqlite` WAL, symlink CLI) |
| Bun (headless server) | **Headless server verified** | Verified on Bun `1.5.0` (24/24 P25–P29 checks); browser/bundler/production app integration not yet claimed |
| WebView2, WKWebView | **Unverified** | No host-specific verification or support claim yet |
| Windows / Word & VoiceOver | Out of scope | Outside current acceptance matrix |
| Standalone native CLI | **Published (`0.0.6`)** | 4-platform binaries (`.tar.gz`/`.zip`/`.deb`/`.rpm` on GitHub Releases), Homebrew Tap (`elliothux/tap/wasmoffice`), Scoop (`elliothux/scoop-bucket`), and Winget (`elliothux.WasmOffice`, submitted via `microsoft/winget-pkgs#520957`) |
| Rust / Python / Go / Java / .NET / Dart / Ruby / Elixir bindings | **Published (`0.0.6`; `pub.dev` pending)** | Built on 4-platform CI (`linux-x64`, `linux-arm64`, `darwin-arm64`, `windows-x64`; JDK 22+ official FFM, `.NET 8+`). Live/published on crates.io, PyPI, Go Modules (`wasmoffice.dev/sdk@v0.0.6`; prior `v0.0.5` on `github.com/elliothux/wasmoffice/bindings/go@v0.0.5`), Maven Central (portal bundle uploaded), NuGet, RubyGems, and Hex.pm; `pub.dev` `0.0.6` is pending (Trusted Publishing rejects `workflow_dispatch`) |
| Swift bindings | **Published (`0.0.6`, macOS arm64)** | Built on `macos-15` (`darwin-arm64`) via `WasmOffice.xcframework.zip` and SwiftPM (`https://wasmoffice.dev/wasmoffice.git` / `elliothux/wasmoffice-swift`, tag `0.0.6`) |
| `<wasmoffice-editor>` custom element | **Published (`@wasmoffice/web-element@0.0.6`)** | Format-isolated `<wasmoffice-{docx,xlsx,pptx,pdf}-editor>` subpaths; GPUI and Flutter prototypes remain `defer` |
| Framework wrappers | **Published (`@wasmoffice/{react,vue,svelte,solid}@0.0.6`)** | Thin React, Vue 3, Svelte 5, and Solid wrappers matching `.`, `./docx`, `./xlsx`, `./pptx`, `./pdf`, and `./collaboration` subpaths |

## Build & Protocol Constraints

- **Per-format Wasm budget**: Each `<format>.wasm` optimized with `moon-wasm-opt -Oz` is hard-capped at `16 MiB` (16,777,216 B); `inspect.wasm`, `collaboration.wasm`, and each of the 5 `*-import.wasm` modules are capped at `4 MiB` (4,194,304 B).
- **Protocol surface**: 536 logical operations (449 public + 87 internal), all `typedRequest: true`.
- **ABI version**: Currently **ABI 20** (`js-string` plus 64 KiB linear memory scratchpad chunking).
- **Runtime manifests**: Split into `assets.manifest.json` (`--no-fonts` runtime Wasm/Worker artifacts) and `fonts.manifest.json` (on-demand SIL OFL-1.1 packs hosted at `https://fonts.wasmoffice.dev`), with a single bundled `LiberationSans-Regular.ttf` (~401 KiB) offline fallback.
- **Localization**: Default editor UI ships `zh-CN` and `en-US`; the website and examples support five locales (`en`, `zh`, `ja`, `ko`, `es`), and docs support `en` and `zh` (other locales fall back to `en`).

## Wasm Engine Sizes (`0.0.6`)

The table below lists the **published Linux `0.0.6` sizes** from `@wasmoffice/wasm@0.0.6` (`dist/assets.manifest.json`). All 15 runtime artifacts (11 Wasm modules + 4 Workers, `version: "0.0.6"`, `abi: 20`) match `https://wasmoffice.dev/wasmoffice/assets.manifest.json` and `/wasmoffice/0.0.6/assets.manifest.json` byte-for-byte in size and SHA-256; Cloudflare omits `bundledFontsManifestSha256` because the website deploys runtime-only assets via `--no-fonts`. Prior published baselines remain archived in `internal/docs/releases/0.0.5.md`, `internal/docs/releases/0.0.4.md`, and `internal/docs/releases/0.0.3.md`.

| Artifact | Size (Bytes) | Hard Budget |
| --- | ---: | ---: |
| `docx.wasm` | 5,592,223 | 16 MiB (16,777,216 B) |
| `xlsx.wasm` | 4,795,682 | 16 MiB (16,777,216 B) |
| `pptx.wasm` | 5,390,170 | 16 MiB (16,777,216 B) |
| `pdf.wasm` | 9,027,315 | 16 MiB (16,777,216 B) |
| `inspect.wasm` | 257,048 | 4 MiB (4,194,304 B) |
| `collaboration.wasm` | 407,912 | 4 MiB (4,194,304 B) |
| `odf-import.wasm` | 246,566 | 4 MiB (4,194,304 B) |
| `xml-packages-import.wasm` | 215,859 | 4 MiB (4,194,304 B) |
| `publication-import.wasm` | 208,832 | 4 MiB (4,194,304 B) |
| `legacy-import.wasm` | 320,541 | 4 MiB (4,194,304 B) |
| `iwork-import.wasm` | 187,344 | 4 MiB (4,194,304 B) |

## Verification & Scope Summary

- **Included in `0.0.6` (ABI `20`)**:
  - P55 on-demand font system: `@wasmoffice/fonts`, `wasmoffice/fonts`, split `assets.manifest.json` / `fonts.manifest.json`, 8 official SIL OFL-1.1 packs (`v1.0.0`, 38 faces, 194.03 MiB) on `https://fonts.wasmoffice.dev`, TTC/OTC, OTF CFF/CFF2, Variable Fonts, `COLR v0/v1`, `sbix`, `CBDT/CBLC`, and Day-1 removal of internal font `profile` maps.
  - Framework thin wrappers & format isolation: `@wasmoffice/vue` (Vue 3), `@wasmoffice/svelte` (Svelte 5), `@wasmoffice/solid` (Solid), plus format-isolated `<wasmoffice-{docx,xlsx,pptx,pdf}-editor>` custom element subpaths.
  - R4 cross-browser five-layer tiered CI: desktop Chromium, Firefox, macOS Playwright WebKit, and serial real macOS Safari (`/usr/bin/safaridriver`) under `mode=full`, Scheme A pure-Linux `fast` push CI, and Smart Nightly (`17 5 * * *`, `05:17 UTC`).
  - Full-platform distribution: 21 npm packages, 9 `mooncakes.io` modules at `0.0.6`, 4-platform native CLI, and all 9 language bindings (including Go vanity import `wasmoffice.dev/sdk@v0.0.6` and Swift `https://wasmoffice.dev/wasmoffice.git`).
  - P40–P52 capabilities carried forward from `0.0.5`: host providers, PDF signatures, 23 external format importers, XLSX batched UDFs, custom objects, and real-time CRDT collaboration (`bobzhang/yrs@0.1.7`, WOCB v1, PostgreSQL 17 + RustFS S3 + Redis 7).
- **Unexecuted / deferred / out of scope**:
  - `WebView2`, `WKWebView`, and Bun browser/bundler app integration.
  - Windows / Word and VoiceOver acceptance.
  - GPUI and Flutter host prototypes (`defer` pending GPU/mobile device verification).
  - Multi-region HA PostgreSQL/S3/Redis clusters and hardware power-loss durability tests.

## Explicitly Out of Scope (Current)

- VBA macro execution (legacy `.doc` / `.xls` / `.ppt` support best-effort import via on-demand `legacy-import.wasm`).
- Built-in remote OCR, proofing, Zotero, KMS/HSM, or OCSP/CRL services (hosts inject their own providers, signers, and verifiers).
- Collaborative editing of PDF body text, page reordering/rotation, signing, and redaction (blocked during shared sessions).
