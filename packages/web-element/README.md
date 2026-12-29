# @wasmoffice/web-element

Framework-agnostic Custom Elements wrapping WasmOffice DOCX, XLSX, PPTX, and PDF editors behind an open ShadowRoot. React 19 is included as a direct dependency so plain HTML, Angular, and other hosts do not install React manually.

For Vue 3, Svelte 5, and Solid apps with idiomatic components matching `@wasmoffice/react`, prefer `@wasmoffice/vue`, `@wasmoffice/svelte`, and `@wasmoffice/solid`.

## Format-Isolated Usage

Import a single format entrypoint so bundlers emit only that format's code and runtime assets:

```ts
import { registerPptxEditor } from "@wasmoffice/web-element/pptx";

registerPptxEditor();
```

```html
<wasmoffice-pptx-editor theme="light" locale="en-US"></wasmoffice-pptx-editor>
```

Available format-isolated subpaths:

- `@wasmoffice/web-element/docx` (`<wasmoffice-docx-editor>`)
- `@wasmoffice/web-element/xlsx` (`<wasmoffice-xlsx-editor>`)
- `@wasmoffice/web-element/pptx` (`<wasmoffice-pptx-editor>`)
- `@wasmoffice/web-element/pdf` (`<wasmoffice-pdf-editor>`)

## Multi-Format Usage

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

Documentation: https://wasmoffice.dev/en/docs/sdks/web/
