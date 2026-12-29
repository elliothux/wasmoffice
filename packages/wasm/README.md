# @wasmoffice/wasm

Per-format WasmGC engines (`docx.wasm`, `xlsx.wasm`, `pptx.wasm`, `pdf.wasm`), runtime `assets.manifest.json`, bundled `fonts/fonts.manifest.json` pack, loader, and the `wasmoffice-assets` CLI.

[Website](https://wasmoffice.dev/) · [Static Assets Docs](https://wasmoffice.dev/en/docs/assets/) · [Deployment & CSP](https://wasmoffice.dev/en/docs/deployment/) · [GitHub](https://github.com/elliothux/wasmoffice)

Most applications should install `@wasmoffice/react`, `@wasmoffice/node`, or a format package (`@wasmoffice/docx`, `@wasmoffice/xlsx`, `@wasmoffice/pptx`, `@wasmoffice/pdf`) directly.

## Asset CLI

Copy verified engines, Workers, bundled font pack, and `assets.manifest.json` into your static directory:

```sh
npx wasmoffice-assets copy --out public/wasmoffice
```

## Key Exports

| Subpath                            | Description                                        |
| ---------------------------------- | -------------------------------------------------- |
| `@wasmoffice/wasm`                 | Core engine handle types and `DocumentError`       |
| `@wasmoffice/wasm/assets`          | `loadDocumentAssets` and `resolveBrowserResources` |
| `@wasmoffice/wasm/assets.manifest` | Version, ABI, and SHA-256 runtime manifest data    |
| `@wasmoffice/wasm/loader`          | Verified WasmGC instantiation helpers              |
| `@wasmoffice/wasm/engine-source`   | Engine source metadata                             |

## License

[Apache-2.0](https://github.com/elliothux/wasmoffice/blob/main/LICENSE)
