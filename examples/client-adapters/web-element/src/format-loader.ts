import type {
  EditorHost,
  EditorSlots,
  Locale,
  MountedProduct,
  OfficeDocument,
  ReactEditorPlugin,
  SavedDocument,
} from "@wasmoffice/ui/types";
import type {
  EditorFormat,
  EditorMode,
  ElementDocumentInput,
  ElementPluginsInput,
  MountAdapterOptions,
  MountedAdapter,
  SlotName,
  Theme,
} from "./types.js";
import type { MountedWebEditor } from "@wasmoffice/web-core/web-host";
import type { WebHostPlugin } from "@wasmoffice/web-core/plugins";

type HeadlessDocInput = Uint8Array | File | { readonly blank: true };

interface HeadlessEditorControl {
  setReadOnly(readOnly: boolean): void;
  setLocale(locale: Locale): void;
}

function defaultFileName(format: EditorFormat): string {
  return `untitled.${format}`;
}

function toOfficeDocument(
  format: EditorFormat,
  input: ElementDocumentInput,
): OfficeDocument | File {
  if (input instanceof File) return input;
  if (input instanceof Uint8Array) {
    return { name: defaultFileName(format), bytes: input };
  }
  if ("name" in input) return input;
  return { name: defaultFileName(format), blank: true };
}

function extractDocumentName(
  format: EditorFormat,
  input: ElementDocumentInput,
): string {
  if (input instanceof File) return input.name;
  if ("name" in input) return input.name;
  return defaultFileName(format);
}

async function toHeadlessDocument(
  input: ElementDocumentInput,
  signal: AbortSignal,
): Promise<HeadlessDocInput> {
  if (input instanceof File || input instanceof Uint8Array) return input;
  if ("blank" in input && input.blank) return { blank: true };
  if ("bytes" in input && input.bytes) return input.bytes;
  if ("url" in input && input.url) {
    const response = await fetch(input.url, { signal });
    if (!response.ok) {
      throw new Error(
        `Failed to fetch document (${response.status} ${response.statusText})`,
      );
    }
    return new Uint8Array(await response.arrayBuffer());
  }
  return { blank: true };
}

function buildSuppressedSlots<E extends EditorHost, F extends EditorFormat>(
  assigned: ReadonlySet<SlotName>,
): EditorSlots<E, F> | undefined {
  if (assigned.size === 0) return undefined;
  return {
    ...(assigned.has("toolbar") ? { toolbar: null } : {}),
    ...(assigned.has("navigation") ? { navigation: null } : {}),
    ...(assigned.has("properties") ? { properties: null } : {}),
    ...(assigned.has("status") ? { status: null } : {}),
    ...(assigned.has("actions") ? { actions: null } : {}),
  };
}

function toReactPlugins(
  plugins: ElementPluginsInput | undefined,
): readonly ReactEditorPlugin[] | undefined {
  return plugins;
}

function toWebPlugins(
  plugins: ElementPluginsInput | undefined,
): readonly WebHostPlugin[] | undefined {
  return plugins;
}

function adaptReactInstance<E extends EditorHost, F extends EditorFormat>(
  instance: MountedProduct<E, F>,
): MountedAdapter {
  return {
    format: instance.format,
    engineMode: "react",
    commands: instance.commands,
    getSnapshot: () => instance.getSnapshot(),
    subscribe: (listener) => instance.subscribe(listener),
    open: (document, options) =>
      instance.open(toOfficeDocument(instance.format, document), options),
    save: () => instance.save(),
    confirmLeave: (signal) =>
      instance.confirmLeave
        ? instance.confirmLeave(signal)
        : Promise.resolve(!instance.getSnapshot().modified),
    close: (signal) => instance.close(signal),
    setTheme: (theme) => instance.setTheme(theme),
    setLocale: (locale) => instance.setLocale(locale),
    setMode: (mode) => instance.setMode(mode),
    dispose: () => instance.dispose(),
  };
}

function applyHeadlessPresentation(
  container: HTMLElement,
  editor: HeadlessEditorControl,
  theme: Theme,
  locale: Locale,
  mode: EditorMode,
): void {
  container.dataset.theme = theme;
  container.lang = locale;
  container.style.colorScheme = theme;
  editor.setLocale(locale);
  editor.setReadOnly(mode === "view");
}

function adaptHeadlessInstance<Host extends HeadlessEditorControl>(
  format: EditorFormat,
  container: HTMLElement,
  instance: MountedWebEditor<Host, HeadlessDocInput>,
  initialName: string,
  options: MountAdapterOptions,
): MountedAdapter {
  let currentName = initialName;
  let currentTheme: Theme = options.theme;
  let currentLocale: Locale = options.locale;
  let currentMode: EditorMode = options.mode;
  let disposed = false;

  applyHeadlessPresentation(
    container,
    instance.editor,
    currentTheme,
    currentLocale,
    currentMode,
  );

  const checkLeave = (signal?: AbortSignal): Promise<boolean> => {
    if (signal?.aborted) return Promise.resolve(false);
    const snapshot = instance.getSnapshot();
    if (!snapshot.modified) return Promise.resolve(true);
    const allowed = options.onBeforeLeave?.(snapshot, signal) ?? false;
    return Promise.resolve(allowed);
  };

  return {
    format,
    engineMode: "headless-canvas",
    commands: instance.commands,
    getSnapshot: () => instance.getSnapshot(),
    subscribe: (listener) => instance.subscribe(listener),
    async open(document, openOptions) {
      const allowed = await checkLeave(openOptions?.signal);
      if (!allowed) return false;
      const nextSignal = openOptions?.signal ?? new AbortController().signal;
      const payload = await toHeadlessDocument(document, nextSignal);
      const opened = await instance.open(payload);
      if (opened) {
        currentName = extractDocumentName(format, document);
        applyHeadlessPresentation(
          container,
          instance.editor,
          currentTheme,
          currentLocale,
          currentMode,
        );
      }
      return opened;
    },
    async save(): Promise<SavedDocument> {
      const output = await instance.save();
      const saved: SavedDocument = Object.freeze({
        ...output,
        name: currentName,
      });
      await options.onSave?.(saved);
      return saved;
    },
    confirmLeave: (signal) => checkLeave(signal),
    async close(signal) {
      const allowed = await checkLeave(signal);
      if (!allowed) return false;
      await this.dispose();
      return true;
    },
    setTheme(theme) {
      currentTheme = theme;
      applyHeadlessPresentation(
        container,
        instance.editor,
        currentTheme,
        currentLocale,
        currentMode,
      );
    },
    setLocale(locale) {
      currentLocale = locale;
      applyHeadlessPresentation(
        container,
        instance.editor,
        currentTheme,
        currentLocale,
        currentMode,
      );
    },
    setMode(mode) {
      currentMode = mode;
      applyHeadlessPresentation(
        container,
        instance.editor,
        currentTheme,
        currentLocale,
        currentMode,
      );
    },
    async dispose() {
      if (disposed) return;
      disposed = true;
      await instance.dispose();
    },
  };
}

function buildReactOptions<E extends EditorHost, F extends EditorFormat>(
  options: MountAdapterOptions,
  format: F,
) {
  const slots = buildSuppressedSlots<E, F>(options.assignedSlots);
  const plugins = toReactPlugins(options.plugins);
  return {
    document: toOfficeDocument(format, options.document),
    theme: options.theme,
    locale: options.locale,
    mode: options.mode,
    signal: options.signal,
    ...(options.resources !== undefined
      ? { resources: options.resources }
      : {}),
    ...(options.recovery !== undefined ? { recovery: options.recovery } : {}),
    ...(options.styleNonce !== undefined
      ? { styleNonce: options.styleNonce }
      : {}),
    ...(slots !== undefined ? { slots } : {}),
    ...(plugins !== undefined ? { plugins } : {}),
    ...(options.onSave !== undefined ? { onSave: options.onSave } : {}),
  };
}

/**
 * Format-scoped dynamic loader.
 * Each branch statically names exactly one format entry so bundlers emit
 * isolated chunks and initial load downloads only the requested format.
 */
export async function mountFormatAdapter(
  options: MountAdapterOptions,
): Promise<MountedAdapter> {
  if (options.engineMode === "react") {
    switch (options.format) {
      case "docx": {
        const mod = await import("@wasmoffice/react/docx");
        const instance = await mod.mountEditor(
          options.container,
          buildReactOptions(options, "docx"),
        );
        return adaptReactInstance(instance);
      }
      case "xlsx": {
        const mod = await import("@wasmoffice/react/xlsx");
        const instance = await mod.mountEditor(
          options.container,
          buildReactOptions(options, "xlsx"),
        );
        return adaptReactInstance(instance);
      }
      case "pptx": {
        const mod = await import("@wasmoffice/react/pptx");
        const instance = await mod.mountEditor(
          options.container,
          buildReactOptions(options, "pptx"),
        );
        return adaptReactInstance(instance);
      }
      case "pdf": {
        const mod = await import("@wasmoffice/react/pdf");
        const instance = await mod.mountEditor(
          options.container,
          buildReactOptions(options, "pdf"),
        );
        return adaptReactInstance(instance);
      }
    }
  }

  const document = await toHeadlessDocument(options.document, options.signal);
  const name = extractDocumentName(options.format, options.document);
  const plugins = toWebPlugins(options.plugins);
  const shared = {
    document,
    signal: options.signal,
    ...(options.resources !== undefined
      ? { resources: options.resources }
      : {}),
    ...(plugins !== undefined ? { plugins } : {}),
  };

  switch (options.format) {
    case "docx": {
      const mod = await import("@wasmoffice/docx/web");
      const instance = await mod.mountWebEditor(options.container, shared);
      return adaptHeadlessInstance(
        "docx",
        options.container,
        instance,
        name,
        options,
      );
    }
    case "xlsx": {
      const mod = await import("@wasmoffice/xlsx/web");
      const instance = await mod.mountWebEditor(options.container, shared);
      return adaptHeadlessInstance(
        "xlsx",
        options.container,
        instance,
        name,
        options,
      );
    }
    case "pptx": {
      const mod = await import("@wasmoffice/pptx/web");
      const instance = await mod.mountWebEditor(options.container, shared);
      return adaptHeadlessInstance(
        "pptx",
        options.container,
        instance,
        name,
        options,
      );
    }
    case "pdf": {
      const mod = await import("@wasmoffice/pdf/web");
      const instance = await mod.mountWebEditor(options.container, shared);
      return adaptHeadlessInstance(
        "pdf",
        options.container,
        instance,
        name,
        options,
      );
    }
  }
}
