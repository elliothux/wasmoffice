---
title: Packages & Exports
description: Summary of all public wasmoffice workspace packages, subpath exports, and responsibility boundaries.
---

All 17 packages below are published on npm at `0.0.5` (ABI `19`). Pin matching versions while the SDK is a work in progress.

| Package | Subpaths / Primary Exports | Responsibility |
| --- | --- | --- |
| `@wasmoffice/react` | `./bridge`, `./docx`, `./xlsx`, `./pptx`, `./pdf`, `./collaboration` | React 19 editor components, mount bridge, imperative `mountEditor`, and collaboration UI |
| `@wasmoffice/vue` | `.`, `./docx`, `./xlsx`, `./pptx`, `./pdf`, `./collaboration` | Vue 3 thin wrapper components and composables matching `@wasmoffice/react` (workspace; next npm release) |
| `@wasmoffice/svelte` | `.`, `./docx`, `./xlsx`, `./pptx`, `./pdf`, `./collaboration` | Svelte 5 thin wrapper components and readable stores matching `@wasmoffice/react` (workspace; next npm release) |
| `@wasmoffice/solid` | `.`, `./docx`, `./xlsx`, `./pptx`, `./pdf`, `./collaboration` | Solid thin wrapper components and accessors matching `@wasmoffice/react` (workspace; next npm release) |
| `@wasmoffice/web-element` | `.`, `./docx`, `./xlsx`, `./pptx`, `./pdf` | `<wasmoffice-editor>` and format-isolated `<wasmoffice-{docx,xlsx,pptx,pdf}-editor>` Custom Elements |
| `@wasmoffice/node` | `Docx`, `Xlsx`, `Pptx`, `Pdf`, collaboration APIs | Node.js >=24 ESM batching, Worker pool, importers, providers, signatures, and collaboration replica |
| `@wasmoffice/docx` | `./core`, `./headless`, `./web`, `./worker` | DOCX types, protocol, sync/Worker sessions, diff, proofing/citations, and host |
| `@wasmoffice/xlsx` | `./core`, `./headless`, `./web`, `./worker`, `./udf-host` | XLSX types, protocol, formula/UDF host, and Worker |
| `@wasmoffice/pptx` | `./core`, `./headless`, `./web`, `./worker` | PPTX types, protocol, presentation host, custom objects, and Worker |
| `@wasmoffice/pdf` | `./core`, `./headless`, `./web`, `./worker` | PDF viewing, editing, OCR, signatures, redaction, conversion, and Worker |
| `@wasmoffice/fonts` | `.`, `./node`, `./dsh` | On-demand `fonts.manifest.json` (v1) validation, `FontHub` deduplication, offline bundled/local/system/DSH/HTTP font adapters (workspace; next npm release) |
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

## Full-Platform Distribution Matrix (16 Channels)

All channels below correspond to release `0.0.5` (ABI `19`). Arch Linux (AUR) is not published.

| Channel | Artifacts / Coordinates | Platforms |
| --- | --- | --- |
| **npm** | 17 `@wasmoffice/*@0.0.5` packages (incl. `@wasmoffice/web-element`) | Browser (Chrome/Chromium), Node.js >=24 |
| **Cloudflare (`wasmoffice.dev`)** | `/wasmoffice/asset-manifest.json` (`0.0.5` published baseline; workspace uses `--no-fonts` `assets.manifest.json` with fonts on `https://fonts.wasmoffice.dev`), `/wasmoffice.git`, `/sdk?go-get=1`, `/mcp`, docs | Web / CDN / Redirects |
| **mooncakes.io** | 8 modules: `core`, `protocol`, `importers`, `collaboration`, `layout`, `formats`, `sdk`, `bridge` (`0.0.5`) | MoonBit (WasmGC & Native) |
| **crates.io** | 5 crates: `wasmoffice`, `wasmoffice-host`, `wasmoffice-raster`, `wasmoffice-sys`, `wasmoffice-cli` | 4 platforms |
| **PyPI** | `wasmoffice==0.0.5` (`sdist` + 4 wheels: `manylinux_2_28_x86_64`, `manylinux_2_28_aarch64`, `macosx_13_0_arm64`, `win_amd64`) | 4 platforms |
| **NuGet** | `WasmOffice` + 4 `WasmOffice.Native.<rid>` packages (`linux-x64`, `linux-arm64`, `osx-arm64`, `win-x64`) | 4 platforms (`.NET 8+`) |
| **Maven Central** | `dev.wasmoffice:wasmoffice:0.0.5` + classifiers: `linux-x86_64`, `linux-aarch64`, `osx-aarch64`, `windows-x86_64` | 4 platforms (JDK 22+ FFM) |
| **Go Modules** | `github.com/elliothux/wasmoffice/bindings/go@v0.0.5` (`wasmoffice.dev/sdk` from `v0.0.6+`) | Linux x64/arm64, macOS arm64 |
| **pub.dev** | `wasmoffice` `0.0.5` (Native Assets hooks) | 4 platforms (Dart `>=3.10.0`) |
| **SwiftPM** | `https://wasmoffice.dev/wasmoffice.git` (mirror: `elliothux/wasmoffice-swift`, tag `0.0.5`) | macOS arm64 |
| **RubyGems** | `wasmoffice` `0.0.5` (universal `ruby` + `x86_64-linux`, `aarch64-linux`, `arm64-darwin`, `x64-mingw-ucrt`) | 4 platforms (Ruby 3.3+) |
| **Hex.pm** | `wasmoffice` `0.0.5` (dirty-CPU C NIF) | Linux x64/arm64, macOS arm64 |
| **GitHub Releases** | [`v0.0.5`](https://github.com/elliothux/wasmoffice/releases/tag/v0.0.5) (14 assets below + build attestations) | 4 platforms |
| **Homebrew Tap** | `elliothux/homebrew-tap` (`Formula/wasmoffice.rb`) | macOS arm64, Linux x64/arm64 |
| **Scoop Bucket** | `elliothux/scoop-bucket` (`bucket/wasmoffice.json`) | Win x64 |
| **Winget** | `elliothux.WasmOffice` `0.0.5` (PR [`microsoft/winget-pkgs#518515`](https://github.com/microsoft/winget-pkgs/pull/518515) in review) | Win x64 |

### GitHub Release `v0.0.5` Assets (14 files)

- **CLI archives (4)**: `wasmoffice-cli-linux-x64.tar.gz`, `wasmoffice-cli-linux-arm64.tar.gz`, `wasmoffice-cli-darwin-arm64.tar.gz`, `wasmoffice-cli-windows-x64.zip`
- **Linux packages (4)**: `wasmoffice_0.0.5_amd64.deb`, `wasmoffice_0.0.5_arm64.deb`, `wasmoffice-0.0.5-1.x86_64.rpm`, `wasmoffice-0.0.5-1.aarch64.rpm`
- **Native C ABI archives (4)**: `wasmoffice-native-linux-x64.tar.gz`, `wasmoffice-native-linux-arm64.tar.gz`, `wasmoffice-native-darwin-arm64.tar.gz`, `wasmoffice-native-windows-x64.zip`
- **Apple XCFramework (1)**: `WasmOffice.xcframework.zip`
- **Checksums (1)**: `SHA256SUMS.txt`

See [Standalone CLI](/en/docs/sdks/cli/) and [Language Bindings & MoonBit](/en/docs/sdks/bindings/) for install instructions and usage examples.
