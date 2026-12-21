# @wasmoffice/pptx

PPTX presentation engine, slideshow player, framework-agnostic Web editor, and headless Worker SDK powered by wasmoffice WasmGC.

[Website](https://wasmoffice.dev/) · [PPTX Docs](https://wasmoffice.dev/en/docs/formats/pptx/) · [Live Example](https://wasmoffice.dev/en/examples/pptx/product-pitch/) · [Web & Worker Docs](https://wasmoffice.dev/en/docs/sdks/web/) · [GitHub](https://github.com/elliothux/wasmoffice)

## Install

```sh
npm install @wasmoffice/pptx
```

Stage the matching WasmGC assets into your static directory:

```sh
npx wasmoffice-assets copy --out public/wasmoffice
```

## Exports

| Subpath                     | Description                                                                     |
| --------------------------- | ------------------------------------------------------------------------------- |
| `@wasmoffice/pptx/web`      | Framework-agnostic `mountWebEditor`, `PresentationEditor`, `PresentationCanvas` |
| `@wasmoffice/pptx/headless` | UI-free `PptxWorkerSession` for browser Workers                                 |
| `@wasmoffice/pptx/core`     | Types, generated protocol, and synchronous `openPptx` factory                   |
| `@wasmoffice/pptx/worker`   | Dedicated Worker entrypoint script                                              |

## Quick Start (Framework-Agnostic Web)

```ts
import { mountWebEditor } from "@wasmoffice/pptx/web";

const mounted = await mountWebEditor(container, {
  document: bytes,
});

// Later, save or clean up
const saved = await mounted.save();
console.log(saved.revision);
await mounted.dispose();
```

For React 19 UI components, use `@wasmoffice/react/pptx`. For Node.js batch processing, use `@wasmoffice/node`.

## License

[Apache-2.0](https://github.com/elliothux/wasmoffice/blob/main/LICENSE)
