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

## Framework Wrappers (`@wasmoffice/vue`, `@wasmoffice/svelte`, `@wasmoffice/solid`)

First-class thin wrappers expose the same 6 subpaths and component API as `@wasmoffice/react` (`.`, `./docx`, `./xlsx`, `./pptx`, `./pdf`, `./collaboration`), bundle React 19 as a direct dependency so apps never install React manually, and isolate each format into its own entrypoint so bundlers ship only the requested format's code and runtime assets.

### Vue 3 (`@wasmoffice/vue`)

```vue
<script setup lang="ts">
import { PptxEditor } from "@wasmoffice/vue/pptx";

const doc = { name: "deck.pptx", blank: true as const };
</script>

<template>
  <div style="height: 680px">
    <PptxEditor :document="doc" theme="dark" locale="en-US" />
  </div>
</template>
```

Supports named slots (`#toolbar`, `#navigation`, `#properties`, `#status`, `#actions`), `@ready`/`@change`/`@error`/`@save` events, `useCollaboration`, and `XlsxUdfStatus` / `useUdfRuntimeSnapshot` on `./xlsx`.

### Svelte 5 (`@wasmoffice/svelte`)

```svelte
<script lang="ts">
  import { PptxEditor } from "@wasmoffice/svelte/pptx";

  const doc = { name: "deck.pptx", blank: true as const };
  let editor = $state(null);
</script>

<div style="height: 680px">
  <PptxEditor document={doc} theme="dark" locale="en-US" bind:editor />
</div>
```

Supports Svelte 5 snippet slots, `bind:editor`, `useCollaboration` readable stores (`$snapshot`), and `XlsxUdfStatus` / `useUdfRuntimeSnapshot` on `./xlsx`.

### Solid (`@wasmoffice/solid`)

```tsx
import { PptxEditor } from "@wasmoffice/solid/pptx";

export function App() {
  return (
    <div style={{ height: "680px" }}>
      <PptxEditor
        document={{ name: "deck.pptx", blank: true }}
        theme="dark"
        locale="en-US"
      />
    </div>
  );
}
```

Supports `ref` callbacks, reactive `slots` JSX renderers, `useCollaboration` accessors, and `XlsxUdfStatus` / `useUdfRuntimeSnapshot` on `./xlsx`.

## Custom Elements (`@wasmoffice/web-element`)

`@wasmoffice/web-element` wraps the editors behind an open ShadowRoot with React 19 bundled as a direct dependency for Vanilla JS, HTML, Angular, and other hosts.

Use a format-isolated subpath when embedding a single format so other formats are excluded from the bundle and network requests:

```ts
import { registerPptxEditor } from "@wasmoffice/web-element/pptx";

registerPptxEditor();
```

```html
<wasmoffice-pptx-editor
  theme="light"
  locale="en-US"
  style="display: block; height: 680px"
></wasmoffice-pptx-editor>
```

Available format-isolated subpaths: `./docx` (`<wasmoffice-docx-editor>`), `./xlsx` (`<wasmoffice-xlsx-editor>`), `./pptx` (`<wasmoffice-pptx-editor>`), `./pdf` (`<wasmoffice-pdf-editor>`).

For multi-format switching in a single tag, import from the root package:

```ts
import { registerWasmOfficeEditor } from "@wasmoffice/web-element";

registerWasmOfficeEditor();
```

```html
<wasmoffice-editor
  format="docx"
  theme="light"
  locale="en-US"
  style="display: block; height: 680px"
></wasmoffice-editor>
```

Copy static assets to `public/wasmoffice/` with `npx wasmoffice-assets copy --out public/wasmoffice --formats pptx` (or omit `--formats` to copy all four) as described in [Static Assets & wasmoffice-assets](/en/docs/assets/).

### Attributes & Events

- **Observed attributes**: `format` (`docx` \| `xlsx` \| `pptx` \| `pdf`), `theme` (`light` \| `dark` \| `system`), `locale` (`en` \| `en-US` \| `zh-CN`), `mode`, `engine-mode` (`react` \| `headless-canvas`), `style-nonce`, `style`.
- **Custom events**: `wasmoffice-ready`, `wasmoffice-change`, `wasmoffice-command`, `wasmoffice-error`, `wasmoffice-before-leave`.
- **Slots**: `toolbar`, `navigation`, `properties`, `status`, `actions`.

For shared sessions, see [Real-Time Collaboration SDK](/en/docs/sdks/collaboration/).
