# @wasmoffice/xlsx

XLSX spreadsheet engine, formula calculator, framework-agnostic Web editor, and headless Worker SDK powered by wasmoffice WasmGC.

[Website](https://wasmoffice.dev/) · [XLSX Docs](https://wasmoffice.dev/en/docs/formats/xlsx/) · [Live Example](https://wasmoffice.dev/en/examples/xlsx/financial-model/) · [Web & Worker Docs](https://wasmoffice.dev/en/docs/sdks/web/) · [GitHub](https://github.com/elliothux/wasmoffice)

## Install

```sh
npm install @wasmoffice/xlsx
```

Stage the matching WasmGC assets into your static directory:

```sh
npx wasmoffice-assets copy --out public/wasmoffice
```

## Exports

| Subpath                     | Description                                                                   |
| --------------------------- | ----------------------------------------------------------------------------- |
| `@wasmoffice/xlsx/web`      | Framework-agnostic `mountWebEditor`, `SpreadsheetEditor`, `SpreadsheetCanvas` |
| `@wasmoffice/xlsx/headless` | UI-free `XlsxWorkerSession` for browser Workers                               |
| `@wasmoffice/xlsx/core`     | Types, generated protocol, and synchronous `openXlsx` factory                 |
| `@wasmoffice/xlsx/worker`   | Dedicated Worker entrypoint script                                            |

## Quick Start (Headless Worker)

```ts
import { loadDocumentAssets } from "@wasmoffice/wasm/assets";
import { XlsxWorkerSession } from "@wasmoffice/xlsx/headless";

const assets = await loadDocumentAssets(
  "xlsx",
  new URL("/wasmoffice/", location.href),
);
const session = await XlsxWorkerSession.open(assets.engine, assets.workerUrl);

try {
  await session.execute({ operation: "createXlsx" });
  const result = await session.execute({ operation: "exportXlsxPdf" });
  console.log(result);
} finally {
  await session.dispose();
}
```

For React 19 UI components, use `@wasmoffice/react/xlsx`. For Node.js batch processing, use `@wasmoffice/node`.

## License

[Apache-2.0](https://github.com/elliothux/wasmoffice/blob/main/LICENSE)
