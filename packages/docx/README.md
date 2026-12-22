# @wasmoffice/docx

DOCX document engine, framework-agnostic Web editor, and headless Worker SDK powered by wasmoffice WasmGC.

[Website](https://wasmoffice.dev/) · [DOCX Docs](https://wasmoffice.dev/en/docs/formats/docx/) · [Live Example](https://wasmoffice.dev/en/examples/docx/business-report/) · [Web & Worker Docs](https://wasmoffice.dev/en/docs/sdks/web/) · [GitHub](https://github.com/elliothux/wasmoffice)

## Install

```sh
npm install @wasmoffice/docx
```

Stage the matching WasmGC assets into your static directory:

```sh
npx wasmoffice-assets copy --out public/wasmoffice
```

## Exports

| Subpath                     | Description                                                              |
| --------------------------- | ------------------------------------------------------------------------ |
| `@wasmoffice/docx/web`      | Framework-agnostic `mountWebEditor`, `DocumentEditor`, `DocumentPreview` |
| `@wasmoffice/docx/headless` | UI-free `DocxWorkerSession` for browser Workers                          |
| `@wasmoffice/docx/core`     | Types, generated protocol, and synchronous `openDocx` factory            |
| `@wasmoffice/docx/worker`   | Dedicated Worker entrypoint script                                       |

## Quick Start (Framework-Agnostic Web)

```ts
import { mountWebEditor } from "@wasmoffice/docx/web";

const mounted = await mountWebEditor(container, {
  document: bytes, // Uint8Array | File | { blank: true }
});

// Later, save or clean up
const saved = await mounted.save();
console.log(saved.revision);
await mounted.dispose();
```

For React 19 UI components, use `@wasmoffice/react/docx`. For Node.js batch processing, use `@wasmoffice/node`.

## License

[Apache-2.0](https://github.com/elliothux/wasmoffice/blob/main/LICENSE)
