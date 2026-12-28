---
title: Static Assets & wasmoffice-assets
description: Verify ABI 20 and SHA-256 digests while hosting per-format WasmGC engines, Workers, and decoupled font manifests.
---

`@wasmoffice/wasm` ships the `wasmoffice-assets` CLI to copy the exact engines, Workers, single offline fallback font (`LiberationSans-Regular.ttf`, ~401 KiB), license notices, `assets.manifest.json`, and `fonts/fonts.manifest.json` matching your build into your static directory.

## Copy assets with the CLI

```sh
npx wasmoffice-assets copy --out public/wasmoffice
```

Pass `--no-fonts` when serving all fonts from a dedicated CDN such as `https://fonts.wasmoffice.dev` (omits `fonts/` and `bundledFontsManifestSha256` from the deployed `assets.manifest.json` while still verifying the source package digest; outputs 17 verified files).

The CLI verifies the version, **ABI 20**, and the SHA-256 digest of every file (including `bundledFontsManifestSha256` anchoring `fonts/fonts.manifest.json`). It refuses to write if paths contain symlinks or escape the target directory.

## Output layout (21 verified files)

- `docx.wasm`, `xlsx.wasm`, `pptx.wasm`, `pdf.wasm` (per-format engines, 16 MiB hard cap)
- `inspect.wasm` (format detection probe, 4 MiB cap)
- `collaboration.wasm` (on-demand CRDT collaboration core, 4 MiB cap; never fetched by single-user editors)
- `odf-import.wasm`, `xml-packages-import.wasm`, `publication-import.wasm`, `legacy-import.wasm`, `iwork-import.wasm` (on-demand external format importers, 4 MiB cap each)
- `docx-worker.js`, `xlsx-worker.js`, `pptx-worker.js`, `pdf-worker.js`
- `fonts/LiberationSans-Regular.ttf`, `fonts/fonts.manifest.json` (v1), `fonts/LICENSE-OFL.txt`, `fonts/NOTICE`, plus `adobe-cmaps.LICENSE`
- `assets.manifest.json` runtime manifest (no `fonts`, `defaultProfile`, or `profile` fields)

## Browser loading & verification

By default, React editors and `mountEditor` call `resolveBrowserResources` to read same-origin `/wasmoffice/assets.manifest.json` and verify version, ABI, byte digests per file, and the `bundledFontsManifestSha256` trust anchor. Font catalogs and files load on demand through `@wasmoffice/fonts`.

To customize the base URL, pass `resources` explicitly:

```ts
import { loadDocumentAssets } from "@wasmoffice/wasm/assets";

const assets = await loadDocumentAssets(
  "docx",
  new URL("/wasmoffice/", location.href),
);
```

## Optional official font packs (`fonts.wasmoffice.dev`)

WasmOffice remains strictly offline by default (using the single bundled `LiberationSans-Regular.ttf` fallback). The `wasmoffice.dev` site itself hosts zero font files and loads all fonts from `https://fonts.wasmoffice.dev` via `staticAssets({ directory, fontSources: [officialFontPacks(...)] })`. To load optional SIL OFL-1.1 font packs on demand (all `OS/2.fsType == 0`, hosted on Cloudflare R2 with immutable 1-year caching and CORS), pass `OFFICIAL_FONT_ORIGIN` and `OFFICIAL_FONT_PACK_VERSION` explicitly. `@wasmoffice/fonts` automatically verifies each `fonts.manifest.json` against its built-in `OFFICIAL_FONT_PACK_DIGESTS` SHA-256 trust anchors:

```ts
import {
  OFFICIAL_FONT_ORIGIN,
  OFFICIAL_FONT_PACK_VERSION,
  officialFontPacks,
} from "@wasmoffice/fonts";

const fontSource = officialFontPacks({
  origin: OFFICIAL_FONT_ORIGIN,
  version: OFFICIAL_FONT_PACK_VERSION,
  packs: ["office-latin-metrics", "cjk-sc", "emoji-color"],
});
```

Published v1.0.0 packs at `https://fonts.wasmoffice.dev/1.0.0/<packId>/fonts.manifest.json`:

| Pack ID                |      Size | Contents                                                                                                                                                  |
| ---------------------- | --------: | --------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `office-latin-metrics` |  7.37 MiB | Carlito (Calibri), Caladea (Cambria), Liberation Serif (Times New Roman), Liberation Mono (Courier New), Gelasio (Georgia), Noto Sans Symbols / Symbols 2 |
| `cjk-sc`               | 90.24 MiB | Noto Sans SC VF, Noto Serif SC VF, LXGW WenKai Regular / Medium                                                                                           |
| `emoji-color`          | 10.23 MiB | Noto Color Emoji (`CBDT/CBLC`)                                                                                                                            |
| `cjk-tc`               | 27.46 MiB | Noto Sans TC VF, Noto Serif TC VF                                                                                                                         |
| `cjk-jp`               | 22.09 MiB | Noto Sans JP VF, Noto Serif JP VF                                                                                                                         |
| `cjk-kr`               | 32.63 MiB | Noto Sans KR VF, Noto Serif KR VF                                                                                                                         |
| `scripts-global`       |  1.73 MiB | Noto Sans Arabic / Hebrew / Thai / Devanagari VF                                                                                                          |
| `math-extended`        |  2.28 MiB | STIX Two Math Regular, STIX Two Text VF / Italic VF                                                                                                       |

Deploy matching `.js`, Worker, `.wasm`, and font artifacts together; never mix cached versions. Next: [Deployment & CSP](/en/docs/deployment/).
