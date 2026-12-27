import {
  describeSavedDocument,
  formatSnapshotSummary,
  readDemoConfig,
  requireElement,
} from "./demo-helpers.js";
import type {
  EditorFormat,
  EditorMode,
  ElementLocale,
  ElementTheme,
  EngineMode,
  WasmOfficeCommandDetail,
  WasmOfficeErrorDetail,
  WasmOfficeReadyDetail,
} from "@wasmoffice/web-element";
import {
  registerWasmOfficeEditor,
  type WasmOfficeEditorElement,
} from "@wasmoffice/web-element";

registerWasmOfficeEditor();

const config = readDemoConfig();
const editor = requireElement<WasmOfficeEditorElement>("#editor");
const containerA = requireElement<HTMLElement>("#container-a");
const containerB = requireElement<HTMLElement>("#container-b");
const fileInput = requireElement<HTMLInputElement>("#file-input");
const formatSelect = requireElement<HTMLSelectElement>("#format-select");
const engineSelect = requireElement<HTMLSelectElement>("#engine-select");
const themeSelect = requireElement<HTMLSelectElement>("#theme-select");
const localeSelect = requireElement<HTMLSelectElement>("#locale-select");
const modeSelect = requireElement<HTMLSelectElement>("#mode-select");
const openBlankBtn = requireElement<HTMLButtonElement>("#open-blank");
const slottedSaveBtn = requireElement<HTMLButtonElement>("#slotted-save");
const slottedUndoBtn = requireElement<HTMLButtonElement>("#slotted-undo");
const reparentBtn = requireElement<HTMLButtonElement>("#reparent-btn");
const closeBtn = requireElement<HTMLButtonElement>("#close-btn");
const disposeBtn = requireElement<HTMLButtonElement>("#dispose-btn");
const snapshotOut = requireElement<HTMLElement>("#snapshot-status");
const subsOut = requireElement<HTMLElement>("#subscription-count");
const eventOut = requireElement<HTMLElement>("#event-status");
const errorOut = requireElement<HTMLElement>("#error-status");

formatSelect.value = config.format;
engineSelect.value = config.engineMode;
themeSelect.value = config.theme;
localeSelect.value = config.locale;
modeSelect.value = config.mode;

editor.setAttribute("format", config.format);
editor.setAttribute("engine-mode", config.engineMode);
editor.setAttribute("theme", config.theme);
editor.setAttribute("locale", config.locale);
editor.setAttribute("mode", config.mode);
editor.resources = { directory: config.assetsDirectory };

editor.onSave = (saved) => {
  eventOut.textContent = describeSavedDocument(saved);
};

let activeCleanups: (() => void)[] = [];
let mountedInA = true;

function updateSubscriptionCount(): void {
  subsOut.textContent = String(editor.activeSubscriptionCount);
}

function updateSnapshotView(): void {
  snapshotOut.textContent = formatSnapshotSummary(editor.getSnapshot());
  updateSubscriptionCount();
}

function bindCommandButtons(): void {
  while (activeCleanups.length > 0) {
    activeCleanups.pop()?.();
  }
  const commands = editor.commands;
  if (!commands) {
    slottedSaveBtn.disabled = true;
    slottedUndoBtn.disabled = true;
    updateSubscriptionCount();
    return;
  }
  const syncButton = (id: "save" | "undo", button: HTMLButtonElement) => {
    const state = commands.getSnapshot(id);
    button.disabled = !state?.enabled;
    button.title = state?.disabledReason ?? state?.label ?? id;
    button.setAttribute("aria-label", state?.label ?? id);
  };
  syncButton("save", slottedSaveBtn);
  syncButton("undo", slottedUndoBtn);
  if (commands.subscribeCommand) {
    activeCleanups.push(
      commands.subscribeCommand("save", () => {
        syncButton("save", slottedSaveBtn);
      }),
    );
    activeCleanups.push(
      commands.subscribeCommand("undo", () => {
        syncButton("undo", slottedUndoBtn);
      }),
    );
  }
  updateSubscriptionCount();
}

const unsubSnapshot = editor.subscribe(updateSnapshotView);

editor.addEventListener("wasmoffice-ready", (event) => {
  if (event instanceof CustomEvent) {
    const detail = event.detail as WasmOfficeReadyDetail;
    eventOut.textContent = `Ready: ${detail.format} (${detail.engineMode})`;
  }
  errorOut.textContent = "";
  bindCommandButtons();
  updateSnapshotView();
});

editor.addEventListener("wasmoffice-change", () => {
  updateSnapshotView();
});

editor.addEventListener("wasmoffice-command", (event) => {
  if (event instanceof CustomEvent) {
    const detail = event.detail as WasmOfficeCommandDetail;
    if (detail.commandId === "save") {
      slottedSaveBtn.disabled = !detail.state?.enabled;
    }
    if (detail.commandId === "undo") {
      slottedUndoBtn.disabled = !detail.state?.enabled;
    }
  }
  updateSubscriptionCount();
});

editor.addEventListener("wasmoffice-error", (event) => {
  if (event instanceof CustomEvent) {
    const detail = event.detail as WasmOfficeErrorDetail;
    errorOut.textContent = detail.message;
  }
});

editor.addEventListener("wasmoffice-before-leave", (event) => {
  const allowed = window.confirm(
    "You have unsaved changes. Leave this document?",
  );
  if (!allowed) {
    event.preventDefault();
    eventOut.textContent = "Leave canceled; unsaved document preserved.";
  }
});

themeSelect.addEventListener("change", () => {
  const next = themeSelect.value as ElementTheme;
  editor.setAttribute("theme", next);
  updateSubscriptionCount();
});

localeSelect.addEventListener("change", () => {
  const next = localeSelect.value as ElementLocale;
  editor.setAttribute("locale", next);
  updateSubscriptionCount();
});

modeSelect.addEventListener("change", () => {
  const next = modeSelect.value as EditorMode;
  editor.setAttribute("mode", next);
  updateSubscriptionCount();
});

formatSelect.addEventListener("change", () => {
  const next = formatSelect.value as EditorFormat;
  editor.setAttribute("format", next);
});

engineSelect.addEventListener("change", () => {
  const next = engineSelect.value as EngineMode;
  editor.setAttribute("engine-mode", next);
});

openBlankBtn.addEventListener("click", () => {
  errorOut.textContent = "";
  const format = editor.format;
  void editor
    .open({ name: `sample.${format}`, blank: true })
    .catch((error: unknown) => {
      errorOut.textContent =
        error instanceof Error ? error.message : String(error);
    });
});

fileInput.addEventListener("change", () => {
  const file = fileInput.files?.[0];
  fileInput.value = "";
  if (!file) return;
  errorOut.textContent = "";
  void editor.open(file).catch((error: unknown) => {
    errorOut.textContent =
      error instanceof Error ? error.message : String(error);
  });
});

slottedSaveBtn.addEventListener("click", () => {
  void editor.save().catch((error: unknown) => {
    errorOut.textContent =
      error instanceof Error ? error.message : String(error);
  });
});

slottedUndoBtn.addEventListener("click", () => {
  const commands = editor.commands;
  if (!commands) return;
  void commands.execute("undo").catch((error: unknown) => {
    errorOut.textContent =
      error instanceof Error ? error.message : String(error);
  });
});

reparentBtn.addEventListener("click", () => {
  mountedInA = !mountedInA;
  const target = mountedInA ? containerA : containerB;
  target.append(editor);
  eventOut.textContent = mountedInA
    ? "Reparented to Container A (no remount)."
    : "Reparented to Container B (no remount).";
  updateSubscriptionCount();
});

closeBtn.addEventListener("click", () => {
  void editor
    .close()
    .then((closed) => {
      eventOut.textContent = closed
        ? "Closed cleanly."
        : "Close canceled; unsaved document preserved.";
      if (closed) {
        bindCommandButtons();
        updateSnapshotView();
      }
    })
    .catch((error: unknown) => {
      errorOut.textContent =
        error instanceof Error ? error.message : String(error);
    });
});

disposeBtn.addEventListener("click", () => {
  unsubSnapshot();
  while (activeCleanups.length > 0) {
    activeCleanups.pop()?.();
  }
  void editor.dispose().then(() => {
    slottedSaveBtn.disabled = true;
    slottedUndoBtn.disabled = true;
    eventOut.textContent = "Disposed.";
    updateSnapshotView();
  });
});

updateSubscriptionCount();
