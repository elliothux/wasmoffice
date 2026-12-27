---
title: Web & Headless Worker
description: Run document logic in the browser with framework-agnostic mountWebEditor or UI-free *WorkerSession.
---

If your app does not use React (such as Vue, Svelte, Angular, or vanilla JS), or if you only need headless document processing inside a Worker, import the `web`, `headless`, or `core` subpaths of each format package.

## UI-Free Worker Sessions

All four format packages export `*WorkerSession`:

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

## Priority Queues & Cancellation

- `interactive` (P0, default) runs strictly in FIFO order.
- `viewport` (P1) coalesces requests by key to prevent backlog during drag or zoom.
- `background` (P2) supports cancellation; thumbnails yield between interactions.
- Every async entrypoint accepts `AbortSignal`; always call `dispose()` to release the Worker.

## Synchronous Core Entrypoint

`@wasmoffice/<format>/core` exports types, generated protocols (`protocol.generated.ts`), and synchronous factories (`openDocx`, `openXlsx`, `openPptx`, `openPdf`) for custom Workers or test harnesses. Call `close()` when finished.

For framework-agnostic mounting across Vanilla JS, Vue 3, Svelte 5, or Solid, install the published `@wasmoffice/web-element` package (providing `<wasmoffice-editor>` plus `./vue`, `./svelte`, and `./solid` subpaths). For shared sessions, see [Real-Time Collaboration SDK](/en/docs/sdks/collaboration/).
