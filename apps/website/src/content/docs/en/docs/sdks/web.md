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

## `<wasmoffice-editor>` Custom Element (`@wasmoffice/web-element`)

`@wasmoffice/web-element` wraps all four editors behind a single open ShadowRoot with React 19 bundled as a direct dependency. Vue 3, Svelte 5, Solid, Angular, and plain HTML apps do not need to install React separately.

```sh
# npm
npm install --save-exact @wasmoffice/web-element@0.0.5 @wasmoffice/wasm@0.0.5

# pnpm
pnpm add --save-exact @wasmoffice/web-element@0.0.5 @wasmoffice/wasm@0.0.5

# bun
bun add --exact @wasmoffice/web-element@0.0.5 @wasmoffice/wasm@0.0.5
```

Copy static assets to `public/wasmoffice/` with `npx wasmoffice-assets copy --out public/wasmoffice` as described in [Static Assets & wasmoffice-assets](/en/docs/assets/).

### Vanilla JS / HTML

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

### Vue 3 (`@wasmoffice/web-element/vue`)

```vue
<script setup lang="ts">
import { registerWasmOfficeEditor } from "@wasmoffice/web-element/vue";

registerWasmOfficeEditor();
</script>

<template>
  <wasmoffice-editor
    format="docx"
    theme="dark"
    locale="en-US"
    style="display: block; height: 680px"
  />
</template>
```

### Svelte 5 (`@wasmoffice/web-element/svelte`)

```svelte
<script lang="ts">
  import { registerWasmOfficeEditor } from "@wasmoffice/web-element/svelte";

  registerWasmOfficeEditor();
</script>

<wasmoffice-editor
  format="docx"
  theme="dark"
  locale="en-US"
  style="display: block; height: 680px"
></wasmoffice-editor>
```

### Solid (`@wasmoffice/web-element/solid`)

```tsx
import { registerWasmOfficeEditor } from "@wasmoffice/web-element/solid";

registerWasmOfficeEditor();

export function App() {
  return (
    <wasmoffice-editor
      format="docx"
      theme="dark"
      locale="en-US"
      style={{ display: "block", height: "680px" }}
    />
  );
}
```

### Attributes & Events

- **Observed attributes**: `format` (`docx` \| `xlsx` \| `pptx` \| `pdf`), `theme` (`light` \| `dark` \| `system`), `locale` (`en` \| `en-US` \| `zh-CN`), `mode`, `engine-mode` (`react` \| `headless-canvas`), `style-nonce`, `style`.
- **Custom events**: `wasmoffice-ready`, `wasmoffice-change`, `wasmoffice-command`, `wasmoffice-error`, `wasmoffice-before-leave`.
- **Slots**: `toolbar`, `navigation`, `properties`, `status`, `actions`.

For shared sessions, see [Real-Time Collaboration SDK](/en/docs/sdks/collaboration/).
