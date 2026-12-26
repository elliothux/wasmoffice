---
title: Static Assets & wasmoffice-assets
description: Verify ABI 19 and SHA-256 digests while hosting per-format WasmGC engines, Workers, and font resources.
---

`@wasmoffice/wasm` ships the `wasmoffice-assets` CLI to copy the exact engines, Workers, bundled fonts, license notices, and `asset-manifest.json` matching your build into your static directory.

## Copy assets with the CLI

```sh
npx wasmoffice-assets copy --out public/wasmoffice
```

The CLI verifies the version, **ABI 19**, and the SHA-256 digest of every file. It refuses to write if paths contain symlinks or escape the target directory.

## Output layout (26 verified files)

- `docx.wasm`, `xlsx.wasm`, `pptx.wasm`, `pdf.wasm` (per-format engines, 16 MiB hard cap)
- `inspect.wasm` (format detection probe, 4 MiB cap)
- `collaboration.wasm` (on-demand CRDT collaboration core, 4 MiB cap; never fetched by single-user editors)
- `odf-import.wasm`, `xml-packages-import.wasm`, `publication-import.wasm`, `legacy-import.wasm`, `iwork-import.wasm` (on-demand external format importers, 4 MiB cap each)
- `docx-worker.js`, `xlsx-worker.js`, `pptx-worker.js`, `pdf-worker.js`
- `fonts/` bundled fonts and their license files, plus `adobe-cmaps.LICENSE`
- `asset-manifest.json` manifest

## Browser loading & verification

By default, React editors and `mountEditor` call `resolveBrowserResources` to read same-origin `/wasmoffice/asset-manifest.json` and verify version, ABI, and byte digests per file.

To customize the base URL, pass `resources` explicitly:

```ts
import { loadDocumentAssets } from "@wasmoffice/wasm/assets";

const assets = await loadDocumentAssets(
  "docx",
  new URL("/wasmoffice/", location.href),
);
```

Deploy matching `.js`, Worker, `.wasm`, and font artifacts together; never mix cached versions. Next: [Deployment & CSP](/en/docs/deployment/).
