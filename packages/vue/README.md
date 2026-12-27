# @wasmoffice/vue

Vue 3 components and composables for WasmOffice DOCX, XLSX, PPTX, PDF, and real-time collaboration editors, with API parity with `@wasmoffice/react`. React 19 is included as a direct dependency so Vue apps do not install React manually.

## Single-Format Usage (Tree-Shaken)

Import from the format-specific subpath so bundlers include only that format's code and runtime assets:

```vue
<script setup lang="ts">
import { DocxEditor } from "@wasmoffice/vue/docx";

const doc = { name: "untitled.docx", blank: true as const };
</script>

<template>
  <div style="height: 680px">
    <DocxEditor :document="doc" theme="light" locale="en-US" />
  </div>
</template>
```

## Subpaths

- `@wasmoffice/vue` (`OfficeEditor`, `OfficeViewer`, `mountOfficeEditor`, `mountOfficeViewer`, `createCollaborationBinding`, collaboration exports)
- `@wasmoffice/vue/docx` (`DocxEditor`, `mountEditor`, `localizeError`)
- `@wasmoffice/vue/xlsx` (`XlsxEditor`, `mountEditor`, `localizeError`, `XlsxUdfStatus`, `useUdfRuntimeSnapshot`)
- `@wasmoffice/vue/pptx` (`PptxEditor`, `mountEditor`, `localizeError`)
- `@wasmoffice/vue/pdf` (`PdfEditor`, `mountEditor`, `localizeError`)
- `@wasmoffice/vue/collaboration` (`useCollaboration`, `CollaborationStatusBar`, `CollaborationPresenceBar`, `CollaborationConflictPanel`, `CollaborationOverlayHost`)

Documentation: https://wasmoffice.dev/en/docs/sdks/web/
