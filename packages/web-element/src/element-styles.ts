export const SHADOW_STYLES = `
:host {
  display: block;
  position: relative;
  height: 100%;
  min-height: 0;
  color: var(--wasmoffice-editor-ink, #1c1d21);
  background: var(--wasmoffice-editor-surface, #fff);
  font-size: var(--wasmoffice-editor-font-size, 13px);
  color-scheme: light;
}
:host([data-theme="dark"]) {
  color: var(--wasmoffice-editor-ink, #e7e7ea);
  background: var(--wasmoffice-editor-surface, #17181b);
  color-scheme: dark;
}
.host-shell {
  display: flex;
  flex-direction: column;
  height: 100%;
  min-height: 0;
  width: 100%;
  background: inherit;
}
.host-middle {
  display: flex;
  flex: 1;
  min-height: 0;
  min-width: 0;
}
.editor-mount {
  flex: 1;
  min-width: 0;
  min-height: 0;
  height: 100%;
  position: relative;
}
.slot-area {
  flex: none;
  box-sizing: border-box;
  border-color: var(--wasmoffice-editor-line, #e6e6ea);
  background: var(--wasmoffice-editor-subtle, #f8f8f9);
}
:host([data-theme="dark"]) .slot-area {
  border-color: var(--wasmoffice-editor-line, #2a2b31);
  background: var(--wasmoffice-editor-subtle, #1c1d21);
}
.slot-toolbar {
  display: flex;
  align-items: center;
  gap: 8px;
  padding: 6px 10px;
  border-bottom: 1px solid var(--wasmoffice-editor-line, #e6e6ea);
}
.slot-actions {
  display: flex;
  align-items: center;
  justify-content: flex-end;
  gap: 8px;
  padding: 4px 10px;
  border-bottom: 1px solid var(--wasmoffice-editor-line, #e6e6ea);
}
.slot-navigation {
  border-right: 1px solid var(--wasmoffice-editor-line, #e6e6ea);
  overflow: auto;
}
.slot-properties {
  border-left: 1px solid var(--wasmoffice-editor-line, #e6e6ea);
  overflow: auto;
}
.slot-status {
  display: flex;
  align-items: center;
  gap: 8px;
  padding: 4px 10px;
  border-top: 1px solid var(--wasmoffice-editor-line, #e6e6ea);
}
.slot-area[hidden] {
  display: none;
}
`;
