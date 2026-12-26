# @wasmoffice/web-element

Framework-agnostic `<wasmoffice-editor>` Custom Element wrapping WasmOffice DOCX, XLSX, PPTX, and PDF editors behind a single open ShadowRoot. React 19 is included as a direct dependency so Vue, Svelte, Solid, Angular, and plain HTML apps do not install React manually.

## Usage

```ts
import { registerWasmOfficeEditor } from "@wasmoffice/web-element";

registerWasmOfficeEditor();
```

```html
<wasmoffice-editor
  format="docx"
  theme="light"
  locale="en-US"
></wasmoffice-editor>
```

Framework type entrypoints:

- `@wasmoffice/web-element/vue`
- `@wasmoffice/web-element/svelte`
- `@wasmoffice/web-element/solid`
