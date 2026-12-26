---
title: React SDK
description: Embed composable React 19 editors for four formats with @wasmoffice/react, custom slots, and CSS theme variables.
---

React entrypoints live at `@wasmoffice/react/<format>` and export `DocxEditor`, `XlsxEditor`, `PptxEditor`, `PdfEditor`, and imperative `mountEditor`.

## Basic Mounting

```tsx
import { useRef } from "react";
import { DocxEditor, type MountedEditor, type SavedDocument } from "@wasmoffice/react/docx";

type Props = {
  bytes: Uint8Array;
  persist: (output: SavedDocument) => Promise<void>;
};

export function MyDocx({ bytes, persist }: Props) {
  const ref = useRef<MountedEditor>(null);
  return (
    <div style={{ height: 680 }}>
      <DocxEditor
        ref={ref}
        document={{ name: "demo.docx", bytes }}
        locale="en-US"
        theme="dark"
        mode="edit"
        onSave={persist}
      />
    </div>
  );
}
```

Implement `persist` in the host. If the output includes a `stream`, consume it to the end. Resolve only after storage succeeds. Reject on failure to keep the document marked as unsaved.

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

## Real-Time Collaboration UI

Import `useCollaboration`, `CollaborationStatusBar`, `CollaborationPresenceBar`, `CollaborationConflictPanel`, and `CollaborationOverlayHost` from `@wasmoffice/react/collaboration`, and pass `collaboration={room}` to `OfficeEditor` instead of `document`. See [Real-Time Collaboration SDK](/en/docs/sdks/collaboration/).
