import { useEffect, useLayoutEffect, useRef, useState, type Ref } from "react";
import { flushSync } from "react-dom";
import {
  DocumentError,
  inspectBytes,
  inspectRangeSource,
  loadInspectWasm,
  type InspectFormat,
  type InspectReport,
  type OfficeFormat,
} from "@wasmoffice/wasm";
import {
  blobRangeSource,
  httpRangeSource,
  openHttpRange,
} from "@wasmoffice/wasm/range-source";
import type {
  CommonOptions,
  EditorEvents,
  MountedSnapshot,
  OfficeDocument,
} from "@wasmoffice/ui/types";
import type { MountedEditor as MountedDocxEditor } from "./docx/types.js";
import type { MountedEditor as MountedXlsxEditor } from "./xlsx/types.js";
import type { MountedEditor as MountedPptxEditor } from "./pptx/types.js";
import type { MountedEditor as MountedPdfEditor } from "./pdf/types.js";

export type {
  EditorDocument,
  EditorMode,
  EditorResources,
  Locale,
  MountedSnapshot,
  OfficeDocument,
  SavedDocument,
  Theme,
} from "@wasmoffice/ui/types";

export type MountedOfficeEditor =
  MountedDocxEditor | MountedXlsxEditor | MountedPptxEditor | MountedPdfEditor;

export interface OfficeEditorOptions extends Omit<
  CommonOptions,
  "allowDropOpen"
> {
  readonly document: OfficeDocument | File;
  readonly allowDropOpen?: boolean | undefined;
}

export type OfficeEditorProps = OfficeEditorOptions &
  EditorEvents<MountedOfficeEditor>;

export type OfficeViewerOptions = Omit<
  OfficeEditorOptions,
  "mode" | "allowDropOpen" | "onSave"
>;

export type OfficeViewerProps = OfficeViewerOptions &
  EditorEvents<MountedOfficeEditor>;

type ForwardedEditorOptions = Omit<CommonOptions, "allowDropOpen"> & {
  readonly document: OfficeDocument | File;
  readonly allowDropOpen?: boolean;
};

interface FormatModule {
  mountEditor(
    container: HTMLElement,
    options: ForwardedEditorOptions,
  ): Promise<MountedOfficeEditor>;
}

interface MountedEntry {
  readonly instance: MountedOfficeEditor;
  readonly slot: HTMLDivElement;
  readonly unsubscribe: () => void;
}

const maxInspectFileBytes = 256 * 1024 * 1024;
const maxInspectWholeBytes = 64 * 1024 * 1024;

const isFileInput = (value: OfficeDocument | File): value is File =>
  typeof File !== "undefined" && value instanceof File;
const isAbortError = (error: unknown, signal?: AbortSignal): boolean =>
  Boolean(signal?.aborted) ||
  (error instanceof DOMException && error.name === "AbortError");
const isDisposedError = (error: unknown): boolean =>
  error instanceof Error && error.message === "Editor is disposed";

function isInstanceClosed(instance: MountedOfficeEditor): boolean {
  try {
    return instance.getSnapshot().closed;
  } catch {
    return true;
  }
}

function assignRef<T>(
  ref: Ref<T> | undefined,
  value: T | null,
): (() => void) | undefined {
  if (!ref) return undefined;
  if (typeof ref !== "function") {
    ref.current = value;
    return undefined;
  }
  const cleanup = ref(value);
  return typeof cleanup === "function" ? cleanup : undefined;
}

const isSupportedFormat = (format: InspectFormat): format is OfficeFormat =>
  format === "docx" ||
  format === "xlsx" ||
  format === "pptx" ||
  format === "pdf";

function inspectFailureError(report: InspectReport): DocumentError {
  const status = report.status !== "ok" ? report.status : "unsupported";
  const detail =
    report.diagnostics[0]?.message ??
    report.risks[0]?.message ??
    (report.missing.length > 0
      ? `missing ${report.missing.join(", ")}`
      : undefined);
  const message = detail
    ? `Document ${status} (${report.format}): ${detail}`
    : `Document ${status} (${report.format})`;
  return new DocumentError(
    status,
    message,
    report.diagnostics[0]?.part ?? "",
    -1,
    "container",
  );
}

async function probeDocumentFormat(
  document: OfficeDocument | File,
  resources: OfficeEditorOptions["resources"],
  signal?: AbortSignal,
): Promise<OfficeFormat> {
  signal?.throwIfAborted();
  const name = document.name;
  if (!isFileInput(document) && document.blank === true) {
    const dot = name.lastIndexOf(".");
    const ext = dot >= 0 ? name.slice(dot + 1).toLowerCase() : "";
    if (ext === "docx" || ext === "xlsx" || ext === "pptx" || ext === "pdf")
      return ext;
    throw new DocumentError(
      "unsupported",
      `Unsupported blank document format (${name})`,
      "",
      -1,
      "container",
    );
  }
  const handle = await loadInspectWasm(resources, signal);
  signal?.throwIfAborted();
  const hint =
    isFileInput(document) && document.type
      ? { filename: name, mime: document.type }
      : { filename: name };
  const opts = signal ? { hint, signal } : { hint };
  let report: InspectReport;
  if (isFileInput(document)) {
    report = await inspectRangeSource(handle, blobRangeSource(document), opts);
  } else if (document.url !== undefined) {
    const remote = await openHttpRange(
      document.url,
      maxInspectFileBytes,
      maxInspectWholeBytes,
      signal,
    );
    signal?.throwIfAborted();
    report =
      remote instanceof Uint8Array
        ? await inspectBytes(handle, remote, opts)
        : await inspectRangeSource(handle, httpRangeSource(remote), opts);
  } else if (document.bytes !== undefined) {
    report = await inspectBytes(handle, document.bytes, opts);
  } else {
    throw new DocumentError(
      "unsupported",
      `Document input has no readable source (${name})`,
      "",
      -1,
      "input",
    );
  }
  signal?.throwIfAborted();
  if (report.status !== "ok" || !isSupportedFormat(report.format)) {
    throw inspectFailureError(report);
  }
  return report.format;
}

const formatLoaders: Record<OfficeFormat, () => Promise<FormatModule>> = {
  docx: () => import("./docx/index.js"),
  xlsx: () => import("./xlsx/index.js"),
  pptx: () => import("./pptx/index.js"),
  pdf: () => import("./pdf/index.js"),
};

function forwardOptions(
  document: OfficeDocument | File,
  options: OfficeEditorOptions,
  signal?: AbortSignal,
): ForwardedEditorOptions {
  const { allowDropOpen, ...rest } = options;
  return {
    ...rest,
    document,
    ...(allowDropOpen !== undefined ? { allowDropOpen } : {}),
    ...(signal !== undefined ? { signal } : {}),
  };
}

function syncPresentation(
  instance: MountedOfficeEditor,
  {
    theme,
    locale,
    mode,
  }: Pick<OfficeEditorOptions, "theme" | "locale" | "mode">,
): void {
  if (theme !== undefined) instance.setTheme(theme);
  if (locale !== undefined) instance.setLocale(locale);
  if (mode === undefined) return;
  try {
    if (mode === instance.getSnapshot().mode) return;
  } catch {
    /* Fall through to setMode. */
  }
  instance.setMode(mode);
}

function viewerOptions<T extends OfficeViewerOptions>(
  options: T,
): T & { readonly mode: "view"; readonly allowDropOpen: false } {
  const safe = { ...options };
  Reflect.deleteProperty(safe, "onSave");
  return { ...safe, mode: "view", allowDropOpen: false };
}

function releaseEntry(entry: MountedEntry, disposeInstance: boolean): void {
  entry.unsubscribe();
  entry.slot.remove();
  if (disposeInstance) void entry.instance.dispose().catch(() => {});
}

function styleSlot(slot: HTMLDivElement, hidden: boolean): void {
  Object.assign(slot.style, {
    position: hidden ? "absolute" : "relative",
    inset: hidden ? "0" : "",
    height: "100%",
    minHeight: "0",
    visibility: hidden ? "hidden" : "visible",
    pointerEvents: hidden ? "none" : "auto",
  });
}

function subscribeSnapshots(
  instance: MountedOfficeEditor,
  getOnChange: () => ((snapshot: MountedSnapshot) => void) | undefined,
): () => void {
  let previous: MountedSnapshot | undefined;
  return instance.subscribe(() => {
    try {
      const snapshot = instance.getSnapshot();
      if (snapshot !== previous) {
        previous = snapshot;
        getOnChange()?.(snapshot);
      }
    } catch {
      /* Snapshot unavailable during teardown. */
    }
  });
}

export async function mountOfficeEditor(
  container: HTMLElement,
  options: OfficeEditorOptions,
): Promise<MountedOfficeEditor> {
  options.signal?.throwIfAborted();
  const format = await probeDocumentFormat(
    options.document,
    options.resources,
    options.signal,
  );
  options.signal?.throwIfAborted();
  const mod = await formatLoaders[format]();
  options.signal?.throwIfAborted();
  return mod.mountEditor(
    container,
    forwardOptions(options.document, options, options.signal),
  );
}

export async function mountOfficeViewer(
  container: HTMLElement,
  options: OfficeViewerOptions,
): Promise<MountedOfficeEditor> {
  return mountOfficeEditor(container, viewerOptions(options));
}

export function OfficeEditor(props: OfficeEditorProps) {
  if (typeof window === "undefined") {
    return <div className="wasmoffice-editor" data-wasmoffice-ssr="true" />;
  }
  return <OfficeEditorClient {...props} />;
}

function OfficeEditorClient({
  ref,
  onReady,
  onChange,
  onError,
  ...options
}: OfficeEditorProps) {
  const hostRef = useRef<HTMLDivElement>(null);
  const optionsRef = useRef(options);
  const eventsRef = useRef({ onReady, onChange, onError });
  const requestIdRef = useRef(0);
  const abortRef = useRef<AbortController | null>(null);
  const mountedRef = useRef<MountedEntry | null>(null);
  const inFlightOpRef = useRef<Promise<unknown> | null>(null);
  const unmountedRef = useRef(false);
  const [activeInstance, setActiveInstance] =
    useState<MountedOfficeEditor | null>(null);
  const [failure, setFailure] = useState<string>();

  useLayoutEffect(() => {
    optionsRef.current = options;
    eventsRef.current = { onReady, onChange, onError };
  }, [options, onReady, onChange, onError]);

  useLayoutEffect(() => {
    if (!activeInstance) return;
    const cleanup = assignRef(ref, activeInstance);
    return () => {
      if (cleanup) cleanup();
      else assignRef(ref, null);
    };
  }, [activeInstance, ref]);

  useEffect(() => {
    const current = mountedRef.current;
    if (!current || isInstanceClosed(current.instance)) return;
    try {
      syncPresentation(current.instance, options);
    } catch (error) {
      eventsRef.current.onError?.(error);
    }
  }, [options.theme, options.locale, options.mode]);

  useEffect(() => {
    unmountedRef.current = false;
    return () => {
      unmountedRef.current = true;
      requestIdRef.current += 1;
      abortRef.current?.abort(
        new DOMException("Editor unmounted", "AbortError"),
      );
      abortRef.current = null;
      const current = mountedRef.current;
      mountedRef.current = null;
      if (current) releaseEntry(current, true);
    };
  }, []);

  useEffect(() => {
    const reqId = ++requestIdRef.current;
    abortRef.current?.abort(
      new DOMException("Document source superseded", "AbortError"),
    );
    const controller = new AbortController();
    abortRef.current = controller;
    const externalSignal = optionsRef.current.signal;
    const onExternalAbort = () => controller.abort(externalSignal?.reason);
    if (externalSignal?.aborted) controller.abort(externalSignal.reason);
    else {
      externalSignal?.addEventListener("abort", onExternalAbort, {
        once: true,
      });
    }
    setFailure(undefined);

    const isStale = () =>
      controller.signal.aborted ||
      unmountedRef.current ||
      reqId !== requestIdRef.current;

    const clearCurrent = () => {
      const current = mountedRef.current;
      if (!current) return;
      mountedRef.current = null;
      releaseEntry(current, false);
      flushSync(() => setActiveInstance(null));
    };

    const trackOp = async <T,>(op: Promise<T>): Promise<T> => {
      inFlightOpRef.current = op;
      try {
        return await op;
      } finally {
        if (inFlightOpRef.current === op) inFlightOpRef.current = null;
      }
    };

    const runSwitch = async () => {
      const doc = options.document;
      const format = await probeDocumentFormat(
        doc,
        optionsRef.current.resources,
        controller.signal,
      );
      if (isStale()) return;
      if (inFlightOpRef.current) {
        await inFlightOpRef.current.catch(() => {});
        if (isStale()) return;
      }
      if (mountedRef.current && isInstanceClosed(mountedRef.current.instance)) {
        clearCurrent();
      }
      const active = mountedRef.current;
      if (active && active.instance.format === format) {
        try {
          const opened = await trackOp(active.instance.open(doc));
          if (opened && !unmountedRef.current) setFailure(undefined);
        } catch (error) {
          if (isDisposedError(error)) clearCurrent();
          else throw error;
        }
        if (mountedRef.current) return;
      }

      const mod = await formatLoaders[format]();
      const host = hostRef.current;
      if (isStale() || !host) return;
      const staging = host.ownerDocument.createElement("div");
      styleSlot(staging, mountedRef.current !== null);
      host.append(staging);

      let nextInstance: MountedOfficeEditor;
      try {
        nextInstance = await mod.mountEditor(
          staging,
          forwardOptions(doc, optionsRef.current, controller.signal),
        );
      } catch (error) {
        staging.remove();
        throw error;
      }
      const discardStaged = async () => {
        await nextInstance.dispose().catch(() => {});
        staging.remove();
      };
      if (isStale()) return discardStaged();

      const existing = mountedRef.current;
      if (existing) {
        if (isInstanceClosed(existing.instance)) {
          clearCurrent();
        } else {
          let closed = false;
          try {
            closed = await trackOp(existing.instance.close());
          } catch (error) {
            if (isDisposedError(error)) closed = true;
            else {
              await discardStaged();
              throw error;
            }
          }
          if (!closed) return discardStaged();
          clearCurrent();
        }
      }
      if (isStale()) return discardStaged();

      styleSlot(staging, false);
      const unsubscribe = subscribeSnapshots(
        nextInstance,
        () => eventsRef.current.onChange,
      );
      mountedRef.current = {
        instance: nextInstance,
        slot: staging,
        unsubscribe,
      };
      try {
        syncPresentation(nextInstance, optionsRef.current);
      } catch (error) {
        eventsRef.current.onError?.(error);
      }
      flushSync(() => {
        setFailure(undefined);
        setActiveInstance(nextInstance);
      });
      eventsRef.current.onReady?.(nextInstance);
    };

    void runSwitch()
      .catch((error: unknown) => {
        if (unmountedRef.current || reqId !== requestIdRef.current) return;
        if (
          isAbortError(error, controller.signal) &&
          !externalSignal?.aborted
        ) {
          return;
        }
        if (!mountedRef.current) {
          setFailure(error instanceof Error ? error.message : String(error));
        }
        eventsRef.current.onError?.(error);
      })
      .finally(() => {
        externalSignal?.removeEventListener("abort", onExternalAbort);
        if (abortRef.current === controller) abortRef.current = null;
      });

    return () => {
      requestIdRef.current += 1;
      controller.abort(
        new DOMException("Document source superseded", "AbortError"),
      );
      externalSignal?.removeEventListener("abort", onExternalAbort);
    };
  }, [options.document]);

  return (
    <div
      className="wasmoffice-editor-host"
      ref={hostRef}
      style={{ position: "relative", height: "100%", minHeight: 0 }}
    >
      {failure && !activeInstance && (
        <p role="alert" style={{ margin: 0 }}>
          {failure}
        </p>
      )}
    </div>
  );
}

export function OfficeViewer(props: OfficeViewerProps) {
  return <OfficeEditor {...viewerOptions(props)} />;
}
