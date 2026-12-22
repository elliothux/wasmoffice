# @wasmoffice/pdf

PDF viewer, in-place editor, redaction, and Office conversion SDK powered by wasmoffice WasmGC.

[Website](https://wasmoffice.dev/) · [PDF Docs](https://wasmoffice.dev/en/docs/formats/pdf/) · [Live Example](https://wasmoffice.dev/en/examples/pdf/architecture-brief/) · [Web & Worker Docs](https://wasmoffice.dev/en/docs/sdks/web/) · [GitHub](https://github.com/elliothux/wasmoffice)

## Install

```sh
npm install @wasmoffice/pdf
```

Stage the matching WasmGC assets into your static directory:

```sh
npx wasmoffice-assets copy --out public/wasmoffice
```

## Exports

| Subpath                    | Description                                                                |
| -------------------------- | -------------------------------------------------------------------------- |
| `@wasmoffice/pdf/web`      | Framework-agnostic `mountWebEditor`, `PdfViewer`, `PdfEditor`, `PdfCanvas` |
| `@wasmoffice/pdf/headless` | UI-free `PdfWorkerSession` for browser Workers                             |
| `@wasmoffice/pdf/core`     | Types, generated protocol, and synchronous `openPdf` factory               |
| `@wasmoffice/pdf/worker`   | Dedicated Worker entrypoint script                                         |

## Quick Start (Framework-Agnostic Web)

```ts
import { mountWebEditor } from "@wasmoffice/pdf/web";

const mounted = await mountWebEditor(container, {
  document: bytes,
});

// Later, save or clean up
const saved = await mounted.save();
console.log(saved.revision);
await mounted.dispose();
```

For React 19 UI components, use `@wasmoffice/react/pdf`. For Node.js batch processing, use `@wasmoffice/node`.

## License

[Apache-2.0](https://github.com/elliothux/wasmoffice/blob/main/LICENSE)
