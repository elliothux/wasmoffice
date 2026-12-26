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
  CollaborationMountRoom,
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
import {
  assertValidEditorInput,
  CollaborationRoomOverlay,
  createCollaborationBinding,
  resolveCollaborationInput,
  wrapCollaborativeEditor,
  type CollaborationBindingOptions,
} from "./collaboration-mount.js";

export { createCollaborationBinding, type CollaborationBindingOptions };

export type {
  CollaborationAbortSignal,
  CollaborationCommitSummary,
  CollaborationEditorBinding,
  CollaborationMountRoom,
  CollaborationRoomSnapshot,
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

export {
  DISCONNECTED_COLLABORATION_SNAPSHOT,
  useCollaboration,
  CollaborationStatusBar,
  deriveCollaborationStatus,
  CollaborationPresenceBar,
  CollaborationConflictPanel,
  CollaborationOverlayHost,
  compareCollabSeq,
  formatCollabSeq,
  type CollaborationBranchItem,
  type CollaborationConflictAction,
  type CollaborationConflictCandidate,
  type CollaborationConflictItem,
  type CollaborationConflictKind,
  type CollaborationConflictPanelProps,
  type CollaborationConnectionState,
  type CollaborationErrorInfo,
  type CollaborationFollowStopReason,
  type CollaborationLabelCluster,
  type CollaborationOffscreenIndicator,
  type CollaborationOverlayFrame,
  type CollaborationOverlayHostProps,
  type CollaborationOverlayPeer,
  type CollaborationPeerInfo,
  type CollaborationPresenceBarProps,
  type CollaborationRoomEvent,
  type CollaborationRoomLike,
  type CollaborationSnapshot,
  type CollaborationStatusBarProps,
  type CollaborationViewport,
  type DerivedCollaborationStatus,
  type DerivedCollaborationSyncState,
} from "./collaboration/index.js";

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

type BaseOfficeEditorOptions = Omit<
  CommonOptions,
  "allowDropOpen" | "onSave"
> & {
  readonly previewOnly?: boolean | undefined;
  readonly onImport?: ((result: ExternalImportNotice) => void) | undefined;
};

export type OfficeEditorOptions =
  | (BaseOfficeEditorOptions & {
      readonly document: OfficeDocument | File;
      readonly collaboration?: never;
      readonly allowDropOpen?: boolean | undefined;
      readonly onSave?: CommonOptions["onSave"];
    })
  | (BaseOfficeEditorOptions & {
      readonly collaboration: CollaborationMountRoom;
      readonly document?: never;
      readonly allowDropOpen?: never;
      readonly onSave?: never;
    });

export type OfficeEditorProps = OfficeEditorOptions &
  EditorEvents<MountedOfficeEditor>;

export type OfficeViewerOptions =
  | (Omit<BaseOfficeEditorOptions, "mode"> & {
      readonly document: OfficeDocument | File;
      readonly collaboration?: never;
      readonly mode?: never;
      readonly allowDropOpen?: never;
      readonly onSave?: never;
    })
  | (Omit<BaseOfficeEditorOptions, "mode"> & {
      readonly collaboration: CollaborationMountRoom;
      readonly document?: never;
      readonly mode?: never;
      readonly allowDropOpen?: never;
      readonly onSave?: never;
    });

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
  readonly unbindRoom: (() => void) | undefined;
  readonly room: CollaborationMountRoom | undefined;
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

function getCollaborationRoom(
  options: OfficeEditorOptions | OfficeViewerOptions,
): CollaborationMountRoom | undefined {
  return "collaboration" in options ? options.collaboration : undefined;
}

function getSourceDocument(
  options: OfficeEditorOptions | OfficeViewerOptions,
): OfficeDocument | File | undefined {
  return "document" in options ? options.document : undefined;
}

function toHostOptions(
  options: OfficeEditorOptions,
  readOnlyLocked: boolean,
  collaborationMode: boolean,
): CommonOptions {
  const {
    document: _doc,
    collaboration: _collab,
    allowDropOpen,
    previewOnly: _previewOnly,
    onImport: _onImport,
    onSave,
    ...rest
  } = options as BaseOfficeEditorOptions & {
    readonly document?: OfficeDocument | File;
    readonly collaboration?: CollaborationMountRoom;
    readonly allowDropOpen?: boolean;
    readonly onSave?: CommonOptions["onSave"];
  };
  if (readOnlyLocked) {
    return { ...rest, mode: "view", allowDropOpen: false };
  }
  if (collaborationMode) {
    return { ...rest, allowDropOpen: false };
  }
  return {
    ...rest,
    ...(onSave !== undefined ? { onSave } : {}),
    ...(allowDropOpen !== undefined ? { allowDropOpen } : {}),
  };
}

function forwardOptions(
  document: OfficeDocument | File,
  options: OfficeEditorOptions,
  readOnlyLocked: boolean,
  collaborationMode: boolean,
  signal?: AbortSignal,
  resolved?: ResolvedDocumentInput,
): ForwardedEditorOptions {
  const hostOptions = toHostOptions(options, readOnlyLocked, collaborationMode);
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
  }: Pick<
    BaseOfficeEditorOptions,
    "theme" | "locale" | "mode" | "revealPolicy"
  >,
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

function viewerOptions(options: OfficeViewerOptions): OfficeEditorOptions {
  if (options.collaboration !== undefined) {
    const {
      document: _doc,
      allowDropOpen: _drop,
      onSave: _save,
      mode: _mode,
      ...rest
    } = options;
    return rest;
  }
  const {
    collaboration: _collab,
    allowDropOpen: _drop,
    onSave: _save,
    mode: _mode,
    ...rest
  } = options;
  return rest;
}

function releaseEntry(entry: MountedEntry, disposeInstance: boolean): void {
  entry.unsubscribe();
  entry.unbindRoom?.();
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

async function resolveMountTarget(
  options: OfficeEditorOptions,
  readOnlyLocked: boolean,
  signal: AbortSignal | undefined,
  expectedFormat?: OfficeFormat,
): Promise<{
  readonly format: OfficeFormat;
  readonly mountDocument: OfficeDocument | File;
  readonly resolved: ResolvedDocumentInput | undefined;
  readonly forceReadOnly: boolean;
  readonly externalImport: ExternalImportNotice | undefined;
  readonly room: CollaborationMountRoom | undefined;
}> {
  assertValidEditorInput(options, readOnlyLocked);
  const room = getCollaborationRoom(options);
  if (room !== undefined) {
    const collab = await resolveCollaborationInput(
      room,
      expectedFormat,
      signal,
    );
    const probed = await probeDocumentSource(
      collab.document,
      options.resources,
      readOnlyLocked || collab.snapshot.readOnly,
      options.previewOnly,
      signal,
    );
    if (probed.format !== collab.format) {
      throw new Error(
        `Collaboration format mismatch: room declared "${collab.format}", source probed as "${probed.format}".`,
      );
    }
    return {
      format: collab.format,
      mountDocument: probed.mountDocument,
      resolved:
        probed.resolved !== undefined
          ? {
              ...probed.resolved,
              ...(collab.version !== undefined
                ? { contentVersion: collab.version }
                : {}),
            }
          : undefined,
      forceReadOnly:
        readOnlyLocked || collab.snapshot.readOnly || probed.forceReadOnly,
      externalImport: probed.externalImport,
      room,
    };
  }
  const sourceDoc = getSourceDocument(options)!;
  const probed = await probeDocumentSource(
    sourceDoc,
    options.resources,
    readOnlyLocked,
    options.previewOnly,
    signal,
  );
  if (expectedFormat !== undefined && probed.format !== expectedFormat) {
    throw new Error(
      `Document format mismatch: expected "${expectedFormat}", got "${probed.format}".`,
    );
  }
  return {
    ...probed,
    room: undefined,
  };
}

async function mountInternal(
  container: HTMLElement,
  options: OfficeEditorOptions,
  readOnlyLocked: boolean,
  expectedFormat?: OfficeFormat,
): Promise<MountedOfficeEditor> {
  options.signal?.throwIfAborted();
  const target = await resolveMountTarget(
    options,
    readOnlyLocked,
    options.signal,
    expectedFormat,
  );
  options.signal?.throwIfAborted();
  const mod = await formatLoaders[target.format]();
  options.signal?.throwIfAborted();
  const effectiveReadOnly = readOnlyLocked || target.forceReadOnly;
  const rawInstance = await mod.mountEditor(
    container,
    forwardOptions(
      target.mountDocument,
      options,
      effectiveReadOnly,
      target.room !== undefined,
      options.signal,
      target.resolved,
    ),
  );
  if (target.externalImport) options.onImport?.(target.externalImport);
  if (target.room === undefined) {
    return rawInstance;
  }
  const binding = createCollaborationBinding(rawInstance, effectiveReadOnly, {
    room: target.room,
  });
  try {
    target.room.bindEditor(binding);
  } catch (error) {
    await rawInstance.dispose().catch(() => {});
    throw error;
  }
  return wrapCollaborativeEditor(
    rawInstance,
    target.room,
    binding,
    effectiveReadOnly,
  ).wrapped;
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
  assertValidEditorInput(options, true);
  return toMountedOfficeViewer(
    await mountInternal(container, viewerOptions(options), true),
  );
}

export function OfficeEditor(props: OfficeEditorProps) {
  const { ref, onReady, onChange, onError, onImport, ...options } = props;
  assertValidEditorInput(options, false);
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
  assertValidEditorInput(options, true);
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
  readonly expectedFormat?: OfficeFormat | undefined;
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
  expectedFormat,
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
  const activeKeyRef = useRef<
    OfficeDocument | File | CollaborationMountRoom | null
  >(null);
  const unmountedRef = useRef(false);
  const [activeEntry, setActiveEntry] = useState<MountedEntry | null>(null);
  const [failure, setFailure] = useState<string>();
  const [importNotice, setImportNotice] = useState<ExternalImportNotice>();

  const sourceKey: OfficeDocument | File | CollaborationMountRoom | undefined =
    getCollaborationRoom(options) ?? getSourceDocument(options);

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
      sourceKey !== activeKeyRef.current
    )
      return;
    try {
      syncPresentation(current.instance, options, current.readOnlyLocked);
    } catch (error) {
      eventsRef.current.onError?.(error);
    }
  }, [
    sourceKey,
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
      activeKeyRef.current = null;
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
      activeKeyRef.current = null;
      releaseEntry(current, false);
      flushSync(() => setActiveEntry(null));
    };

    const runSwitch = async () => {
      const currentKey =
        getCollaborationRoom(candidateOptions) ??
        getSourceDocument(candidateOptions);
      const {
        format,
        mountDocument,
        resolved,
        forceReadOnly,
        externalImport,
        room,
      } = await resolveMountTarget(
        candidateOptions,
        readOnlyLocked,
        controller.signal,
        expectedFormat,
      );
      if (isStale()) return;
      const effectiveReadOnly = readOnlyLocked || forceReadOnly;
      if (mountedRef.current && isInstanceClosed(mountedRef.current.instance))
        clearCurrent();
      const active = mountedRef.current;
      if (
        room === undefined &&
        active &&
        active.room === undefined &&
        active.instance.format === format &&
        active.readOnlyLocked === effectiveReadOnly
      ) {
        try {
          const opened = await active.instance.open(mountDocument, {
            signal: controller.signal,
            options: toHostOptions(candidateOptions, effectiveReadOnly, false),
            ...(resolved !== undefined ? { resolved } : {}),
          });
          if (opened && !isStale()) {
            activeKeyRef.current = currentKey ?? null;
            const liveKey =
              getCollaborationRoom(optionsRef.current) ??
              getSourceDocument(optionsRef.current);
            if (liveKey === currentKey) {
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

      let rawInstance: MountedOfficeEditor;
      try {
        rawInstance = await mod.mountEditor(
          staging,
          forwardOptions(
            mountDocument,
            candidateOptions,
            effectiveReadOnly,
            room !== undefined,
            controller.signal,
            resolved,
          ),
        );
      } catch (error) {
        staging.remove();
        throw error;
      }
      const discardStaged = async () => {
        await rawInstance.dispose().catch(() => {});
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

      let nextInstance: MountedOfficeEditor = rawInstance;
      let unbindRoom: (() => void) | undefined;
      if (room !== undefined) {
        const binding = createCollaborationBinding(
          rawInstance,
          effectiveReadOnly,
          { room },
        );
        try {
          room.bindEditor(binding);
        } catch (error) {
          await discardStaged();
          throw error;
        }
        const wrapped = wrapCollaborativeEditor(
          rawInstance,
          room,
          binding,
          effectiveReadOnly,
        );
        nextInstance = wrapped.wrapped;
        unbindRoom = wrapped.unbind;
      }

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
        unbindRoom,
        room,
        readOnlyLocked: effectiveReadOnly,
      };
      const previousEntry = mountedRef.current;
      mountedRef.current = nextEntry;
      activeKeyRef.current = currentKey ?? null;
      if (previousEntry) releaseEntry(previousEntry, true);
      const liveKey =
        getCollaborationRoom(optionsRef.current) ??
        getSourceDocument(optionsRef.current);
      if (liveKey === currentKey) {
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
  }, [sourceKey, options.previewOnly, readOnlyLocked, expectedFormat]);

  return (
    <div
      className="wasmoffice-editor-host"
      ref={hostRef}
      style={{ position: "relative", height: "100%", minHeight: 0 }}
    >
      {activeEntry?.room && (
        <CollaborationRoomOverlay
          room={activeEntry.room}
          slot={activeEntry.slot}
        />
      )}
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
