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
import type { DocumentLocation, RevealResult } from "@wasmoffice/wasm/inspect";
import {
  computeBytesDigest,
  type RevealOptions,
} from "@wasmoffice/web-core/reveal";
import { isMarkupFileName, readFile } from "@wasmoffice/ui/file";
import type {
  CommonOptions,
  EditorEvents,
  Locale,
  MountedSnapshot,
  OfficeDocument,
  ResolvedDocumentInput,
  RevealHostPolicy,
  Theme,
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
  MarkupImportOptions,
  MountedSnapshot,
  OfficeDocument,
  PluginErrorHandler,
  ReactEditorPlugin,
  RevealHostPolicy,
  SavedDocument,
  Theme,
} from "@wasmoffice/ui/types";

export type MountedOfficeEditor =
  MountedDocxEditor | MountedXlsxEditor | MountedPptxEditor | MountedPdfEditor;

export interface MountedOfficeViewer {
  readonly format: OfficeFormat;
  getSnapshot(): MountedSnapshot;
  subscribe(listener: () => void): () => void;
  print(): Promise<void>;
  close(signal?: AbortSignal): Promise<boolean>;
  dispose(): Promise<void>;
  setTheme(theme: Theme): void;
  setLocale(locale: Locale): void;
  setRevealPolicy(policy?: Partial<RevealHostPolicy>): void;
  reveal(
    location: DocumentLocation,
    options?: RevealOptions,
  ): Promise<RevealResult>;
}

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
  EditorEvents<MountedOfficeViewer>;

type ForwardedEditorOptions = Omit<CommonOptions, "allowDropOpen"> & {
  readonly document: OfficeDocument | File;
  readonly allowDropOpen?: boolean;
  readonly readOnlyLocked?: boolean;
  readonly resolved?: ResolvedDocumentInput;
};

interface FormatModule {
  mountEditor(
    container: HTMLElement,
    options: ForwardedEditorOptions,
  ): Promise<MountedOfficeEditor>;
}

interface MountedEntry {
  readonly instance: MountedOfficeEditor;
  readonly viewer: MountedOfficeViewer | undefined;
  readonly slot: HTMLDivElement;
  readonly unsubscribe: () => void;
}

interface ProbedDocument {
  readonly format: OfficeFormat;
  readonly resolved: ResolvedDocumentInput | undefined;
}

const maxInspectFileBytes = 256 * 1024 * 1024;
const maxInspectWholeBytes = 64 * 1024 * 1024;
const maxDigestFileBytes = 16 * 1024 * 1024;

const useIsomorphicLayoutEffect =
  typeof window !== "undefined" ? useLayoutEffect : useEffect;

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

const isNativeOfficeFormat = (format: InspectFormat): format is OfficeFormat =>
  format === "docx" ||
  format === "xlsx" ||
  format === "pptx" ||
  format === "pdf";

const isMarkupFormat = (format: InspectFormat): format is "markdown" | "html" =>
  format === "markdown" || format === "html";

function isMarkupHint(name: string, mime?: string): boolean {
  if (isMarkupFileName(name)) return true;
  const normalized = mime?.split(";", 1)[0]?.trim().toLowerCase();
  return (
    normalized === "text/markdown" ||
    normalized === "text/x-markdown" ||
    normalized === "text/html" ||
    normalized === "application/xhtml+xml"
  );
}

function resolveProbedRoute(
  report: InspectReport,
  name: string,
  explicitKind: "markdown" | "html" | undefined,
  mime?: string,
): {
  format: OfficeFormat;
  detectedFormat: OfficeFormat | "markdown" | "html";
} {
  if (
    report.status === "conflict" ||
    report.status === "corrupt" ||
    report.status === "encrypted"
  ) {
    throw inspectFailureError(report);
  }
  if (isNativeOfficeFormat(report.format)) {
    if (report.status !== "ok") throw inspectFailureError(report);
    if (explicitKind !== undefined) {
      throw new DocumentError(
        "conflict",
        `Declared markup kind "${explicitKind}" conflicts with detected format "${report.format}"`,
        "",
        -1,
        "container",
      );
    }
    return { format: report.format, detectedFormat: report.format };
  }
  if (isMarkupFormat(report.format)) {
    if (report.status !== "ok") throw inspectFailureError(report);
    if (explicitKind !== undefined && explicitKind !== report.format) {
      throw new DocumentError(
        "conflict",
        `Declared markup kind "${explicitKind}" conflicts with detected format "${report.format}"`,
        "",
        -1,
        "container",
      );
    }
    if (explicitKind === undefined && !isMarkupHint(name, mime)) {
      throw new DocumentError(
        "unsupported",
        `Ambiguous text input requires explicit markup kind ("markdown" or "html") (${name})`,
        "",
        -1,
        "container",
      );
    }
    return { format: "docx", detectedFormat: explicitKind ?? report.format };
  }
  if (report.format === "unknown" && explicitKind !== undefined) {
    return { format: "docx", detectedFormat: explicitKind };
  }
  throw inspectFailureError(report);
}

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

async function probeDocumentSource(
  document: OfficeDocument | File,
  resources: OfficeEditorOptions["resources"],
  signal?: AbortSignal,
): Promise<ProbedDocument> {
  // Capture caller byte buffer synchronously before the first await.
  const copiedInputBytes =
    !isFileInput(document) && document.bytes !== undefined
      ? document.bytes.slice()
      : undefined;
  signal?.throwIfAborted();
  const name = document.name;
  if (!isFileInput(document) && document.blank === true) {
    const dot = name.lastIndexOf(".");
    const ext = dot >= 0 ? name.slice(dot + 1).toLowerCase() : "";
    if (ext === "docx" || ext === "xlsx" || ext === "pptx" || ext === "pdf") {
      return { format: ext, resolved: undefined };
    }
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
  const explicitKind = !isFileInput(document)
    ? document.markup?.kind
    : undefined;
  const fileMime =
    isFileInput(document) && document.type ? document.type : undefined;
  const hint = fileMime
    ? { filename: name, mime: fileMime }
    : { filename: name };
  const opts = signal ? { hint, signal } : { hint };
  let report: InspectReport;
  let resolved: ResolvedDocumentInput;
  if (isFileInput(document)) {
    if (document.size <= maxDigestFileBytes) {
      const readAbort = signal ?? new AbortController().signal;
      const snapshot = (await readFile(document, readAbort)).slice();
      signal?.throwIfAborted();
      report = await inspectBytes(handle, snapshot, opts);
      signal?.throwIfAborted();
      const route = resolveProbedRoute(report, name, explicitKind, fileMime);
      const isMarkup = isMarkupFormat(route.detectedFormat);
      const contentVersion = await computeBytesDigest(snapshot);
      signal?.throwIfAborted();
      resolved = {
        source: snapshot,
        bytes: snapshot,
        ...(isMarkup ? {} : { originalBytes: snapshot }),
        contentVersion,
        detectedFormat: route.detectedFormat,
      };
      return { format: route.format, resolved };
    }
    report = await inspectRangeSource(handle, blobRangeSource(document), opts);
    signal?.throwIfAborted();
    const route = resolveProbedRoute(report, name, explicitKind, fileMime);
    resolved = {
      source: document,
      ranged: document,
      detectedFormat: route.detectedFormat,
    };
    return { format: route.format, resolved };
  }
  if (document.url !== undefined) {
    const remote = await openHttpRange(
      document.url,
      maxInspectFileBytes,
      maxInspectWholeBytes,
      signal,
    );
    signal?.throwIfAborted();
    if (remote instanceof Uint8Array) {
      const snapshot = remote.slice();
      report = await inspectBytes(handle, snapshot, opts);
      signal?.throwIfAborted();
      const route = resolveProbedRoute(report, name, explicitKind);
      const isMarkup = isMarkupFormat(route.detectedFormat);
      const contentVersion = await computeBytesDigest(snapshot);
      signal?.throwIfAborted();
      resolved = {
        source: snapshot,
        bytes: snapshot,
        ...(isMarkup ? {} : { originalBytes: snapshot }),
        contentVersion,
        detectedFormat: route.detectedFormat,
      };
      return { format: route.format, resolved };
    }
    report = await inspectRangeSource(handle, httpRangeSource(remote), opts);
    signal?.throwIfAborted();
    const route = resolveProbedRoute(report, name, explicitKind);
    resolved = {
      source: remote,
      ranged: remote,
      detectedFormat: route.detectedFormat,
    };
    return { format: route.format, resolved };
  }
  if (copiedInputBytes !== undefined) {
    report = await inspectBytes(handle, copiedInputBytes, opts);
    signal?.throwIfAborted();
    const route = resolveProbedRoute(report, name, explicitKind);
    const isMarkup = isMarkupFormat(route.detectedFormat);
    const contentVersion = await computeBytesDigest(copiedInputBytes);
    signal?.throwIfAborted();
    resolved = {
      source: copiedInputBytes,
      bytes: copiedInputBytes,
      ...(isMarkup ? {} : { originalBytes: copiedInputBytes }),
      contentVersion,
      detectedFormat: route.detectedFormat,
    };
    return { format: route.format, resolved };
  }
  throw new DocumentError(
    "unsupported",
    `Document input has no readable source (${name})`,
    "",
    -1,
    "input",
  );
}

const formatLoaders: Record<OfficeFormat, () => Promise<FormatModule>> = {
  docx: () => import("./docx/index.js"),
  xlsx: () => import("./xlsx/index.js"),
  pptx: () => import("./pptx/index.js"),
  pdf: () => import("./pdf/index.js"),
};

function toHostOptions(
  options: OfficeEditorOptions,
  readOnlyLocked: boolean,
): CommonOptions {
  const { document: _doc, allowDropOpen, ...rest } = options;
  if (readOnlyLocked) {
    const safe = { ...rest };
    Reflect.deleteProperty(safe, "onSave");
    return { ...safe, mode: "view", allowDropOpen: false };
  }
  return {
    ...rest,
    ...(allowDropOpen !== undefined ? { allowDropOpen } : {}),
  };
}

function forwardOptions(
  document: OfficeDocument | File,
  options: OfficeEditorOptions,
  readOnlyLocked: boolean,
  signal?: AbortSignal,
  resolved?: ResolvedDocumentInput,
): ForwardedEditorOptions {
  const hostOptions = toHostOptions(options, readOnlyLocked);
  return {
    ...hostOptions,
    document,
    ...(readOnlyLocked ? { readOnlyLocked: true } : {}),
    ...(signal !== undefined ? { signal } : {}),
    ...(resolved !== undefined ? { resolved } : {}),
  };
}

function toMountedOfficeViewer(
  instance: MountedOfficeEditor,
): MountedOfficeViewer {
  return Object.freeze({
    format: instance.format,
    getSnapshot: () => instance.getSnapshot(),
    subscribe: (listener: () => void) => instance.subscribe(listener),
    print: () => instance.print(),
    close: (signal?: AbortSignal) => instance.close(signal),
    dispose: () => instance.dispose(),
    setTheme: (theme: Theme) => instance.setTheme(theme),
    setLocale: (locale: Locale) => instance.setLocale(locale),
    setRevealPolicy: (policy?: Partial<RevealHostPolicy>) =>
      instance.setRevealPolicy(policy),
    reveal: (location: DocumentLocation, options?: RevealOptions) =>
      instance.reveal(location, options),
  });
}

function syncPresentation(
  instance: MountedOfficeEditor,
  {
    theme,
    locale,
    mode,
    revealPolicy,
  }: Pick<OfficeEditorOptions, "theme" | "locale" | "mode" | "revealPolicy">,
  readOnlyLocked: boolean,
): void {
  if (theme !== undefined) instance.setTheme(theme);
  if (locale !== undefined) instance.setLocale(locale);
  instance.setRevealPolicy(revealPolicy);
  if (readOnlyLocked || mode === undefined) return;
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

async function mountInternal(
  container: HTMLElement,
  options: OfficeEditorOptions,
  readOnlyLocked: boolean,
): Promise<MountedOfficeEditor> {
  options.signal?.throwIfAborted();
  const { format, resolved } = await probeDocumentSource(
    options.document,
    options.resources,
    options.signal,
  );
  options.signal?.throwIfAborted();
  const mod = await formatLoaders[format]();
  options.signal?.throwIfAborted();
  return mod.mountEditor(
    container,
    forwardOptions(
      options.document,
      options,
      readOnlyLocked,
      options.signal,
      resolved,
    ),
  );
}

export async function mountOfficeEditor(
  container: HTMLElement,
  options: OfficeEditorOptions,
): Promise<MountedOfficeEditor> {
  return mountInternal(container, options, false);
}

export async function mountOfficeViewer(
  container: HTMLElement,
  options: OfficeViewerOptions,
): Promise<MountedOfficeViewer> {
  const instance = await mountInternal(container, viewerOptions(options), true);
  return toMountedOfficeViewer(instance);
}

export function OfficeEditor(props: OfficeEditorProps) {
  const { ref, onReady, onChange, onError, ...options } = props;
  return (
    <OfficeEditorClient
      editorRef={ref}
      onReady={onReady}
      onChange={onChange}
      onError={onError}
      options={options}
      readOnlyLocked={false}
    />
  );
}

export function OfficeViewer(props: OfficeViewerProps) {
  const { ref, onReady, onChange, onError, ...options } = props;
  return (
    <OfficeEditorClient
      viewerRef={ref}
      onViewerReady={onReady}
      onChange={onChange}
      onError={onError}
      options={viewerOptions(options)}
      readOnlyLocked={true}
    />
  );
}

interface OfficeEditorClientProps {
  readonly editorRef?: Ref<MountedOfficeEditor> | undefined;
  readonly viewerRef?: Ref<MountedOfficeViewer> | undefined;
  readonly onReady?: ((instance: MountedOfficeEditor) => void) | undefined;
  readonly onViewerReady?:
    ((instance: MountedOfficeViewer) => void) | undefined;
  readonly onChange?: ((snapshot: MountedSnapshot) => void) | undefined;
  readonly onError?: ((error: unknown) => void) | undefined;
  readonly options: OfficeEditorOptions;
  readonly readOnlyLocked: boolean;
}

function OfficeEditorClient({
  editorRef,
  viewerRef,
  onReady,
  onViewerReady,
  onChange,
  onError,
  options,
  readOnlyLocked,
}: OfficeEditorClientProps) {
  const hostRef = useRef<HTMLDivElement>(null);
  const optionsRef = useRef(options);
  const eventsRef = useRef({ onReady, onViewerReady, onChange, onError });
  const requestIdRef = useRef(0);
  const abortRef = useRef<AbortController | null>(null);
  const mountedRef = useRef<MountedEntry | null>(null);
  const activeDocumentRef = useRef<OfficeDocument | File | null>(null);
  const unmountedRef = useRef(false);
  const [activeEntry, setActiveEntry] = useState<MountedEntry | null>(null);
  const [failure, setFailure] = useState<string>();

  useIsomorphicLayoutEffect(() => {
    optionsRef.current = options;
    eventsRef.current = { onReady, onViewerReady, onChange, onError };
  }, [options, onReady, onViewerReady, onChange, onError]);

  useIsomorphicLayoutEffect(() => {
    if (!activeEntry) return;
    if (readOnlyLocked && activeEntry.viewer) {
      const cleanup = assignRef(viewerRef, activeEntry.viewer);
      return () => {
        if (cleanup) cleanup();
        else assignRef(viewerRef, null);
      };
    }
    const cleanup = assignRef(editorRef, activeEntry.instance);
    return () => {
      if (cleanup) cleanup();
      else assignRef(editorRef, null);
    };
  }, [activeEntry, editorRef, viewerRef, readOnlyLocked]);

  useEffect(() => {
    const current = mountedRef.current;
    if (!current || isInstanceClosed(current.instance)) return;
    if (options.document !== activeDocumentRef.current) return;
    try {
      syncPresentation(current.instance, options, readOnlyLocked);
    } catch (error) {
      eventsRef.current.onError?.(error);
    }
  }, [
    options.document,
    options.theme,
    options.locale,
    options.mode,
    options.revealPolicy,
    readOnlyLocked,
  ]);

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
      activeDocumentRef.current = null;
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
    const candidateOptions: OfficeEditorOptions = { ...optionsRef.current };
    const externalSignal = candidateOptions.signal;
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
      activeDocumentRef.current = null;
      releaseEntry(current, false);
      flushSync(() => setActiveEntry(null));
    };

    const runSwitch = async () => {
      const doc = options.document;
      const { format, resolved } = await probeDocumentSource(
        doc,
        candidateOptions.resources,
        controller.signal,
      );
      if (isStale()) return;

      if (mountedRef.current && isInstanceClosed(mountedRef.current.instance)) {
        clearCurrent();
      }

      const active = mountedRef.current;
      if (active && active.instance.format === format) {
        try {
          const opened = await active.instance.open(doc, {
            signal: controller.signal,
            options: toHostOptions(candidateOptions, readOnlyLocked),
            ...(resolved !== undefined ? { resolved } : {}),
          });
          if (opened && !isStale()) {
            activeDocumentRef.current = doc;
            if (optionsRef.current.document === doc) {
              try {
                syncPresentation(
                  active.instance,
                  optionsRef.current,
                  readOnlyLocked,
                );
              } catch (error) {
                eventsRef.current.onError?.(error);
              }
            }
            setFailure(undefined);
          }
          return;
        } catch (error) {
          if (isStale()) return;
          if (isDisposedError(error)) clearCurrent();
          else throw error;
        }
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
          forwardOptions(
            doc,
            candidateOptions,
            readOnlyLocked,
            controller.signal,
            resolved,
          ),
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
          if (isStale()) return discardStaged();
        } else {
          let confirmed = false;
          try {
            confirmed = existing.instance.confirmLeave
              ? await existing.instance.confirmLeave(controller.signal)
              : await existing.instance.close(controller.signal);
          } catch (error) {
            if (isDisposedError(error)) confirmed = true;
            else {
              await discardStaged();
              throw error;
            }
          }
          if (!confirmed || isStale()) return discardStaged();
        }
      }
      if (isStale()) return discardStaged();

      styleSlot(staging, false);
      const unsubscribe = subscribeSnapshots(
        nextInstance,
        () => eventsRef.current.onChange,
      );
      const viewer = readOnlyLocked
        ? toMountedOfficeViewer(nextInstance)
        : undefined;
      const nextEntry: MountedEntry = {
        instance: nextInstance,
        viewer,
        slot: staging,
        unsubscribe,
      };
      // Atomic commit point: swap active ref synchronously before disposing previous entry.
      const previousEntry = mountedRef.current;
      mountedRef.current = nextEntry;
      activeDocumentRef.current = doc;
      if (previousEntry) releaseEntry(previousEntry, true);
      if (optionsRef.current.document === doc) {
        try {
          syncPresentation(nextInstance, optionsRef.current, readOnlyLocked);
        } catch (error) {
          eventsRef.current.onError?.(error);
        }
      }
      flushSync(() => {
        setFailure(undefined);
        setActiveEntry(nextEntry);
      });
      if (readOnlyLocked && viewer) {
        eventsRef.current.onViewerReady?.(viewer);
      } else {
        eventsRef.current.onReady?.(nextInstance);
      }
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
  }, [options.document, readOnlyLocked]);

  return (
    <div
      className="wasmoffice-editor-host"
      ref={hostRef}
      style={{ position: "relative", height: "100%", minHeight: 0 }}
    >
      {failure && !activeEntry && (
        <p role="alert" style={{ margin: 0 }}>
          {failure}
        </p>
      )}
    </div>
  );
}
