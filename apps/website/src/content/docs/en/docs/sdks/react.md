---
title: React SDK
description: Embed composable React 19 editors for four formats with @wasmoffice/react, custom slots, and CSS theme variables.
---

React entrypoints live at `@wasmoffice/react/<format>` and export `DocxEditor`, `XlsxEditor`, `PptxEditor`, `PdfEditor`, and imperative `mountEditor`.

## Basic Mounting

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

The container must have a measurable height. Unmounting automatically disposes the instance and Worker; to prompt users for unsaved edits beforehand, call `ref.current?.close()` before unmounting.

## Composing Custom UI with `slots`

The default shell supports overriding five slots: `toolbar`, `navigation`, `properties`, `status`, and `actions`. Pass a render function to customize, `null` to hide, or omit for the default UI.

- Every slot receives `EditorSlotContext` with `commands`, `snapshot`, `mode`, `portal`, and `focus()`.
- For popovers that act on selections, call `commands.captureTarget()` first and pass it into `commands.execute(id, target)`.
- Live demo: [Custom Toolbar with slots](/en/examples/sdk/custom-toolbar-slots/).

## Dynamic Theming with CSS Variables

Set `--wasmoffice-editor-*` variables on the editor host or any ancestor. **UI themes never alter document paper colors**:

```css
.host {
  --wasmoffice-editor-accent: #09bc8a;
  --wasmoffice-editor-surface: #04120e;
  --wasmoffice-editor-workspace: #010907;
  --wasmoffice-editor-radius: 10px;
  --wasmoffice-editor-font-size: 14px;
  --wasmoffice-editor-density: 1.05; /* range 0.8–1.25 */
}
```

Live demo: [Dynamic CSS Variable Theming](/en/examples/sdk/custom-theme-vars/).
