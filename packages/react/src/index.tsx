import {
  probeDocumentSource,
  type ExternalImportNotice,
} from "./probe-source.js";
export type { ExternalImportNotice };
import { useEffect, useLayoutEffect, useRef, useState, type Ref } from "react";
import { flushSync } from "react-dom";
import type { OfficeFormat } from "@wasmoffice/wasm";
import type { DocumentLocation, RevealResult } from "@wasmoffice/wasm/inspect";
import type { RevealOptions } from "@wasmoffice/web-core/reveal";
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
  readonly previewOnly?: boolean | undefined;
  readonly onImport?: ((result: ExternalImportNotice) => void) | undefined;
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
  readonly readOnlyLocked: boolean;
}

const useIsomorphicLayoutEffect =
  typeof window !== "undefined" ? useLayoutEffect : useEffect;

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
  const {
    document: _doc,
    allowDropOpen,
    previewOnly: _previewOnly,
    onImport: _onImport,
    ...rest
  } = options;
  if (readOnlyLocked) {
    const safe = { ...rest };
    Reflect.deleteProperty(safe, "onSave");
    return { ...safe, mode: "view", allowDropOpen: false };
  }
  return { ...rest, ...(allowDropOpen !== undefined ? { allowDropOpen } : {}) };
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
  const probed = await probeDocumentSource(
    options.document,
    options.resources,
    readOnlyLocked,
    options.previewOnly,
    options.signal,
  );
  options.signal?.throwIfAborted();
  const mod = await formatLoaders[probed.format]();
  options.signal?.throwIfAborted();
  const instance = await mod.mountEditor(
    container,
    forwardOptions(
      probed.mountDocument,
      options,
      readOnlyLocked || probed.forceReadOnly,
      options.signal,
      probed.resolved,
    ),
  );
  if (probed.externalImport) options.onImport?.(probed.externalImport);
  return instance;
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
  return toMountedOfficeViewer(
    await mountInternal(container, viewerOptions(options), true),
  );
}

export function OfficeEditor(props: OfficeEditorProps) {
  const { ref, onReady, onChange, onError, onImport, ...options } = props;
  return (
    <OfficeEditorClient
      editorRef={ref}
      onReady={onReady}
      onChange={onChange}
      onError={onError}
      onImport={onImport}
      options={options}
      readOnlyLocked={false}
    />
  );
}

export function OfficeViewer(props: OfficeViewerProps) {
  const { ref, onReady, onChange, onError, onImport, ...options } = props;
  return (
    <OfficeEditorClient
      viewerRef={ref}
      onViewerReady={onReady}
      onChange={onChange}
      onError={onError}
      onImport={onImport}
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
  readonly onImport?: ((result: ExternalImportNotice) => void) | undefined;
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
  onImport,
  options,
  readOnlyLocked,
}: OfficeEditorClientProps) {
  const hostRef = useRef<HTMLDivElement>(null);
  const optionsRef = useRef(options);
  const eventsRef = useRef({
    onReady,
    onViewerReady,
    onChange,
    onError,
    onImport,
  });
  const requestIdRef = useRef(0);
  const abortRef = useRef<AbortController | null>(null);
  const mountedRef = useRef<MountedEntry | null>(null);
  const activeDocumentRef = useRef<OfficeDocument | File | null>(null);
  const unmountedRef = useRef(false);
  const [activeEntry, setActiveEntry] = useState<MountedEntry | null>(null);
  const [failure, setFailure] = useState<string>();
  const [importNotice, setImportNotice] = useState<ExternalImportNotice>();

  useIsomorphicLayoutEffect(() => {
    optionsRef.current = options;
    eventsRef.current = { onReady, onViewerReady, onChange, onError, onImport };
  }, [options, onReady, onViewerReady, onChange, onError, onImport]);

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
    if (
      !current ||
      isInstanceClosed(current.instance) ||
      options.document !== activeDocumentRef.current
    )
      return;
    try {
      syncPresentation(current.instance, options, current.readOnlyLocked);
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
    else
      externalSignal?.addEventListener("abort", onExternalAbort, {
        once: true,
      });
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
      const { format, mountDocument, resolved, forceReadOnly, externalImport } =
        await probeDocumentSource(
          doc,
          candidateOptions.resources,
          readOnlyLocked,
          candidateOptions.previewOnly,
          controller.signal,
        );
      if (isStale()) return;
      const effectiveReadOnly = readOnlyLocked || forceReadOnly;
      if (mountedRef.current && isInstanceClosed(mountedRef.current.instance))
        clearCurrent();
      const active = mountedRef.current;
      if (
        active &&
        active.instance.format === format &&
        active.readOnlyLocked === effectiveReadOnly
      ) {
        try {
          const opened = await active.instance.open(mountDocument, {
            signal: controller.signal,
            options: toHostOptions(candidateOptions, effectiveReadOnly),
            ...(resolved !== undefined ? { resolved } : {}),
          });
          if (opened && !isStale()) {
            activeDocumentRef.current = doc;
            if (optionsRef.current.document === doc) {
              try {
                syncPresentation(
                  active.instance,
                  optionsRef.current,
                  effectiveReadOnly,
                );
              } catch (error) {
                eventsRef.current.onError?.(error);
              }
            }
            setFailure(undefined);
            setImportNotice(externalImport);
            if (externalImport) eventsRef.current.onImport?.(externalImport);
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
            mountDocument,
            candidateOptions,
            effectiveReadOnly,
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
      if (existing && !isInstanceClosed(existing.instance)) {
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
        readOnlyLocked: effectiveReadOnly,
      };
      const previousEntry = mountedRef.current;
      mountedRef.current = nextEntry;
      activeDocumentRef.current = doc;
      if (previousEntry) releaseEntry(previousEntry, true);
      if (optionsRef.current.document === doc) {
        try {
          syncPresentation(nextInstance, optionsRef.current, effectiveReadOnly);
        } catch (error) {
          eventsRef.current.onError?.(error);
        }
      }
      flushSync(() => {
        setFailure(undefined);
        setImportNotice(externalImport);
        setActiveEntry(nextEntry);
      });
      if (externalImport) eventsRef.current.onImport?.(externalImport);
      if (readOnlyLocked && viewer) eventsRef.current.onViewerReady?.(viewer);
      else eventsRef.current.onReady?.(nextInstance);
    };

    void runSwitch()
      .catch((error: unknown) => {
        if (unmountedRef.current || reqId !== requestIdRef.current) return;
        if (isAbortError(error, controller.signal) && !externalSignal?.aborted)
          return;
        if (!mountedRef.current)
          setFailure(error instanceof Error ? error.message : String(error));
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
  }, [options.document, options.previewOnly, readOnlyLocked]);

  return (
    <div
      className="wasmoffice-editor-host"
      ref={hostRef}
      style={{ position: "relative", height: "100%", minHeight: 0 }}
    >
      {importNotice && (
        <aside
          role="status"
          aria-live="polite"
          className="wasmoffice-import-notice"
          style={{
            position: "absolute",
            top: 8,
            right: 8,
            zIndex: 20,
            maxWidth: 420,
            padding: "8px 12px",
            fontSize: 12,
            lineHeight: 1.4,
            background: "rgba(255,251,235,0.96)",
            color: "#1f2937",
            border: "1px solid #d97706",
            borderRadius: 6,
          }}
        >
          <div
            style={{
              display: "flex",
              justifyContent: "space-between",
              gap: 8,
              alignItems: "center",
            }}
          >
            <strong>
              {importNotice.previewOnly
                ? `Read-only preview (${importNotice.sourceName})`
                : `Imported copy: ${importNotice.displayName} (original read-only)`}
            </strong>
            <button
              type="button"
              onClick={() => setImportNotice(undefined)}
              aria-label="Dismiss import notice"
              style={{
                cursor: "pointer",
                border: "none",
                background: "transparent",
                color: "inherit",
                fontSize: 14,
              }}
            >
              ×
            </button>
          </div>
          {(importNotice.lossReport.length > 0 ||
            importNotice.diagnostics.length > 0) && (
            <details style={{ marginTop: 4 }}>
              <summary style={{ cursor: "pointer" }}>
                {importNotice.lossReport.length} fidelity loss item(s),{" "}
                {importNotice.diagnostics.length} diagnostic(s)
              </summary>
              <ul style={{ margin: "4px 0 0", paddingLeft: 16 }}>
                {importNotice.lossReport.map((item, idx) => (
                  <li key={`loss-${idx}`}>
                    {item.sourceObject}: {item.reason}
                  </li>
                ))}
                {importNotice.diagnostics.map((item, idx) => (
                  <li key={`diag-${idx}`}>
                    [{item.severity}] {item.part ? `${item.part}: ` : ""}
                    {item.message}
                  </li>
                ))}
              </ul>
            </details>
          )}
        </aside>
      )}
      {failure && !activeEntry && (
        <p role="alert" style={{ margin: 0 }}>
          {failure}
        </p>
      )}
    </div>
  );
}
export { CustomObjectHostView } from "./custom-object-host.js";
