import {
  describeSavedDocument,
  formatSnapshotSummary,
  readDemoConfig,
  requireElement,
} from "./demo-helpers.js";
import type {
  EditorMode,
  ElementLocale,
  ElementTheme,
} from "@wasmoffice/web-element";
import { bindVueEditor, computed, watch } from "./vue-adapter.js";
import {
  registerWasmOfficeEditor,
  type WasmOfficeEditorElement,
} from "@wasmoffice/web-element";

registerWasmOfficeEditor();

const config = readDemoConfig();
const editor = requireElement<WasmOfficeEditorElement>("#editor");
const openBlankBtn = requireElement<HTMLButtonElement>("#open-blank");
const fileInput = requireElement<HTMLInputElement>("#file-input");
const themeBtn = requireElement<HTMLButtonElement>("#toggle-theme");
const localeBtn = requireElement<HTMLButtonElement>("#toggle-locale");
const modeBtn = requireElement<HTMLButtonElement>("#toggle-mode");
const saveBtn = requireElement<HTMLButtonElement>("#save-btn");
const unmountBtn = requireElement<HTMLButtonElement>("#unmount-btn");
const statusOut = requireElement<HTMLElement>("#snapshot-status");
const openCountOut = requireElement<HTMLElement>("#open-count");
const docIdOut = requireElement<HTMLElement>("#doc-id");
const subsOut = requireElement<HTMLElement>("#subscription-count");
const errorOut = requireElement<HTMLElement>("#error-status");

editor.setAttribute("format", config.format);
editor.setAttribute("engine-mode", config.engineMode);
editor.resources = { directory: config.assetsDirectory };
editor.onSave = (saved) => {
  statusOut.textContent = describeSavedDocument(saved);
};

const bindings = bindVueEditor(editor, {
  theme: config.theme,
  locale: config.locale,
  mode: config.mode,
});

const labelSummary = computed(() =>
  formatSnapshotSummary(bindings.snapshot.value),
);

const stopWatches = [
  watch(
    bindings.theme,
    (next) => {
      themeBtn.textContent = `Theme: ${next}`;
    },
    { immediate: true },
  ),
  watch(
    bindings.locale,
    (next) => {
      localeBtn.textContent = `Locale: ${next}`;
    },
    { immediate: true },
  ),
  watch(
    bindings.mode,
    (next) => {
      modeBtn.textContent = `Mode: ${next}`;
    },
    { immediate: true },
  ),
  watch(
    bindings.snapshot,
    (snap) => {
      statusOut.textContent = labelSummary.value;
      docIdOut.textContent = snap ? snap.documentId : "none";
      subsOut.textContent = String(editor.activeSubscriptionCount);
    },
    { immediate: true },
  ),
  watch(
    bindings.openCount,
    (count) => {
      openCountOut.textContent = String(count);
    },
    { immediate: true },
  ),
  watch(
    bindings.saveCommand,
    (cmd) => {
      saveBtn.disabled = !cmd?.enabled;
    },
    { immediate: true },
  ),
  watch(
    bindings.lastError,
    (message) => {
      errorOut.textContent = message;
    },
    { immediate: true },
  ),
];

const themes: readonly ElementTheme[] = ["light", "dark", "system"];
const locales: readonly ElementLocale[] = ["en", "zh-CN"];
const modes: readonly EditorMode[] = ["edit", "view"];

themeBtn.addEventListener("click", () => {
  const nextIndex = (themes.indexOf(bindings.theme.value) + 1) % themes.length;
  bindings.theme.value = themes[nextIndex] ?? "light";
});

localeBtn.addEventListener("click", () => {
  const nextIndex =
    (locales.indexOf(bindings.locale.value) + 1) % locales.length;
  bindings.locale.value = locales[nextIndex] ?? "en";
});

modeBtn.addEventListener("click", () => {
  const nextIndex = (modes.indexOf(bindings.mode.value) + 1) % modes.length;
  bindings.mode.value = modes[nextIndex] ?? "edit";
});

openBlankBtn.addEventListener("click", () => {
  errorOut.textContent = "";
  void editor.open({ name: `vue-sample.${editor.format}`, blank: true });
});

fileInput.addEventListener("change", () => {
  const file = fileInput.files?.[0];
  fileInput.value = "";
  if (!file) return;
  errorOut.textContent = "";
  void editor.open(file);
});

saveBtn.addEventListener("click", () => {
  void editor.save().catch((error: unknown) => {
    errorOut.textContent =
      error instanceof Error ? error.message : String(error);
  });
});

unmountBtn.addEventListener("click", () => {
  while (stopWatches.length > 0) {
    stopWatches.pop()?.();
  }
  bindings.unmount();
  void editor.dispose().then(() => {
    subsOut.textContent = String(editor.activeSubscriptionCount);
    statusOut.textContent = "unmounted";
  });
});
