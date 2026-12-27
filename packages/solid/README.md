# @wasmoffice/solid

Solid components and reactive helpers for WasmOffice DOCX, XLSX, PPTX, PDF, and real-time collaboration editors, with API parity with `@wasmoffice/react`. React 19 is included as a direct dependency so Solid apps do not install React manually.

## Single-Format Usage (Tree-Shaken)

Import from the format-specific subpath so bundlers include only that format's code and runtime assets:

```tsx
import { DocxEditor } from "@wasmoffice/solid/docx";

export function App() {
  return (
    <div style={{ height: "680px" }}>
      <DocxEditor
        document={{ name: "untitled.docx", blank: true }}
        theme="light"
        locale="en-US"
      />
    </div>
  );
}
```

## Subpaths

- `@wasmoffice/solid` (`OfficeEditor`, `OfficeViewer`, `mountOfficeEditor`, `mountOfficeViewer`, `createCollaborationBinding`, collaboration exports)
- `@wasmoffice/solid/docx` (`DocxEditor`, `mountEditor`, `localizeError`)
- `@wasmoffice/solid/xlsx` (`XlsxEditor`, `mountEditor`, `localizeError`, `XlsxUdfStatus`, `useUdfRuntimeSnapshot`)
- `@wasmoffice/solid/pptx` (`PptxEditor`, `mountEditor`, `localizeError`)
- `@wasmoffice/solid/pdf` (`PdfEditor`, `mountEditor`, `localizeError`)
- `@wasmoffice/solid/collaboration` (`useCollaboration`, `CollaborationStatusBar`, `CollaborationPresenceBar`, `CollaborationConflictPanel`, `CollaborationOverlayHost`)

Documentation: https://wasmoffice.dev/en/docs/sdks/web/
