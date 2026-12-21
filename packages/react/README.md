# @wasmoffice/react

Composable React 19 editors for DOCX, XLSX, PPTX, and PDF powered by the zero-dependency wasmoffice WasmGC engine.

[Website](https://wasmoffice.dev/) · [React SDK Docs](https://wasmoffice.dev/en/docs/sdks/react/) · [Live Examples](https://wasmoffice.dev/en/examples/) · [GitHub](https://github.com/elliothux/wasmoffice)

## Install

```sh
npm install @wasmoffice/react @wasmoffice/ui react react-dom
```

Stage the matching WasmGC engines, Workers, fonts, and manifest into your static directory:

```sh
npx wasmoffice-assets copy --out public/wasmoffice
```

## Exports

| Subpath                  | Primary Exports             |
| ------------------------ | --------------------------- |
| `@wasmoffice/react/docx` | `DocxEditor`, `mountEditor` |
| `@wasmoffice/react/xlsx` | `XlsxEditor`, `mountEditor` |
| `@wasmoffice/react/pptx` | `PptxEditor`, `mountEditor` |
| `@wasmoffice/react/pdf`  | `PdfEditor`, `mountEditor`  |

## Quick Start

```tsx
import { useRef } from "react";
import { DocxEditor, type MountedEditor } from "@wasmoffice/react/docx";

export function MyDocx({ bytes }: { bytes: Uint8Array }) {
  const ref = useRef<MountedEditor>(null);
  return (
    <div style={{ height: 680 }}>
      <DocxEditor
        ref={ref}
        document={{ name: "demo.docx", bytes }}
        locale="en-US"
        theme="dark"
        mode="edit"
        onSave={async (saved) => {
          console.log(saved.name, saved.revision);
        }}
      />
    </div>
  );
}
```

The container requires a measurable height. See the [React SDK docs](https://wasmoffice.dev/en/docs/sdks/react/) for slot customization (`toolbar`, `navigation`, `properties`, `status`, `actions`) and `--wasmoffice-editor-*` CSS variable theming.

## License

[Apache-2.0](https://github.com/elliothux/wasmoffice/blob/main/LICENSE)
