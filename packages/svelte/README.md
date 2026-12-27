# @wasmoffice/svelte

Svelte 5 components and readable stores for WasmOffice DOCX, XLSX, PPTX, PDF, and real-time collaboration editors, with API parity with `@wasmoffice/react`. React 19 is included as a direct dependency so Svelte apps do not install React manually.

## Single-Format Usage (Tree-Shaken)

Import from the format-specific subpath so bundlers include only that format's code and runtime assets:

```svelte
<script lang="ts">
  import { DocxEditor } from "@wasmoffice/svelte/docx";

  const doc = { name: "untitled.docx", blank: true as const };
</script>

<div style="height: 680px">
  <DocxEditor document={doc} theme="light" locale="en-US" />
</div>
```

## Subpaths

- `@wasmoffice/svelte` (`OfficeEditor`, `OfficeViewer`, `mountOfficeEditor`, `mountOfficeViewer`, `createCollaborationBinding`, collaboration exports)
- `@wasmoffice/svelte/docx` (`DocxEditor`, `mountEditor`, `localizeError`)
- `@wasmoffice/svelte/xlsx` (`XlsxEditor`, `mountEditor`, `localizeError`, `XlsxUdfStatus`, `useUdfRuntimeSnapshot`)
- `@wasmoffice/svelte/pptx` (`PptxEditor`, `mountEditor`, `localizeError`)
- `@wasmoffice/svelte/pdf` (`PdfEditor`, `mountEditor`, `localizeError`)
- `@wasmoffice/svelte/collaboration` (`useCollaboration`, `CollaborationStatusBar`, `CollaborationPresenceBar`, `CollaborationConflictPanel`, `CollaborationOverlayHost`)

Documentation: https://wasmoffice.dev/en/docs/sdks/web/
