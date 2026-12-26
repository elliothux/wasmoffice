import {
  describeSavedDocument,
  formatSnapshotSummary,
  readDemoConfig,
  requireElement,
} from "./demo-helpers.js";
import { bindSvelteEditor } from "./svelte-adapter.js";
import type { ElementTheme } from "@wasmoffice/web-element";
import {
  registerWasmOfficeEditor,
  type WasmOfficeEditorElement,
} from "@wasmoffice/web-element";

registerWasmOfficeEditor();

const config = readDemoConfig();

interface InstancePanel {
  readonly prefix: string;
  readonly editor: WasmOfficeEditorElement;
  readonly defaultTheme: ElementTheme;
  readonly accentVar: string;
}

const panels: readonly InstancePanel[] = [
  {
    prefix: "left",
    editor: requireElement<WasmOfficeEditorElement>("#editor-left"),
    defaultTheme: "light",
    accentVar: "#0f766e",
  },
  {
    prefix: "right",
    editor: requireElement<WasmOfficeEditorElement>("#editor-right"),
    defaultTheme: "dark",
    accentVar: "#d97706",
  },
];

for (const panel of panels) {
  const { prefix, editor } = panel;
  const openBtn = requireElement<HTMLButtonElement>(`#${prefix}-open`);
  const themeBtn = requireElement<HTMLButtonElement>(`#${prefix}-theme`);
  const saveBtn = requireElement<HTMLButtonElement>(`#${prefix}-save`);
  const disposeBtn = requireElement<HTMLButtonElement>(`#${prefix}-dispose`);
  const snapOut = requireElement<HTMLElement>(`#${prefix}-snapshot`);
  const focusOut = requireElement<HTMLElement>(`#${prefix}-focus`);
  const subsOut = requireElement<HTMLElement>(`#${prefix}-subs`);
  const logOut = requireElement<HTMLElement>(`#${prefix}-events`);

  editor.setAttribute("format", config.format);
  editor.setAttribute("engine-mode", config.engineMode);
  editor.style.setProperty("--wasmoffice-editor-accent", panel.accentVar);
  editor.resources = { directory: config.assetsDirectory };
  editor.onSave = (saved) => {
    snapOut.textContent = describeSavedDocument(saved);
  };

  const store = bindSvelteEditor(editor, {
    theme: panel.defaultTheme,
    locale: config.locale,
    mode: config.mode,
  });

  const cleanups = [
    store.theme.subscribe((theme) => {
      themeBtn.textContent = `Theme: ${theme}`;
    }),
    store.snapshot.subscribe((snap) => {
      snapOut.textContent = formatSnapshotSummary(snap);
      subsOut.textContent = String(editor.activeSubscriptionCount);
    }),
    store.saveCommand.subscribe((cmd) => {
      saveBtn.disabled = !cmd?.enabled;
    }),
    store.events.subscribe((entries) => {
      logOut.textContent = entries
        .map((item) => `[${item.type}] ${item.summary}`)
        .join("\n");
    }),
  ];

  const onFocusIn = () => {
    focusOut.textContent = "focused";
  };
  const onFocusOut = () => {
    focusOut.textContent = "blurred";
  };
  editor.addEventListener("focusin", onFocusIn);
  editor.addEventListener("focusout", onFocusOut);

  openBtn.addEventListener("click", () => {
    void editor.open({
      name: `${prefix}-sample.${editor.format}`,
      blank: true,
    });
  });

  themeBtn.addEventListener("click", () => {
    store.theme.update((current) => (current === "light" ? "dark" : "light"));
  });

  saveBtn.addEventListener("click", () => {
    void editor.save().catch(() => {});
  });

  disposeBtn.addEventListener("click", () => {
    while (cleanups.length > 0) {
      cleanups.pop()?.();
    }
    editor.removeEventListener("focusin", onFocusIn);
    editor.removeEventListener("focusout", onFocusOut);
    store.destroy();
    void editor.dispose().then(() => {
      subsOut.textContent = String(editor.activeSubscriptionCount);
      snapOut.textContent = "disposed";
    });
  });
}
