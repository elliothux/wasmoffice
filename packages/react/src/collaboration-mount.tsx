import { useEffect, useLayoutEffect, useRef, useState, type Ref } from "react";
import { flushSync } from "react-dom";
import type { OfficeFormat } from "@wasmoffice/wasm";
import type {
  CollaborationCommitSummary,
  CollaborationEditorBinding,
  CollaborationMountRoom,
  CollaborationRoomSnapshot,
  EditorMode,
  Locale,
  MountedSnapshot,
  OfficeDocument,
  RevealHostPolicy,
  SavedDocument,
  Theme,
} from "@wasmoffice/ui/types";
import { CollaborationOverlayHost } from "./collaboration/overlay-host.js";
import type {
  CollaborationOverlayPeer,
  CollaborationViewport,
} from "./collaboration/types.js";
import type { MountedOfficeEditor } from "./index.js";

const VALID_FORMATS = new Set<string>(["docx", "xlsx", "pptx", "pdf"]);

export interface ResolvedCollaborationInput {
  readonly format: OfficeFormat;
  readonly document: OfficeDocument | File;
  readonly version: string | undefined;
  readonly snapshot: CollaborationRoomSnapshot;
}

function isOfficeFormat(value: unknown): value is OfficeFormat {
  return typeof value === "string" && VALID_FORMATS.has(value);
}

function collaborationDocumentName(
  documentId: string,
  format: OfficeFormat,
): string {
  const sanitized = documentId.trim().replaceAll(/[^A-Za-z0-9._-]+/g, "-");
  const base = sanitized.length > 0 ? sanitized : "document";
  return base.toLowerCase().endsWith(`.${format}`) ? base : `${base}.${format}`;
}

/** Validate mutually exclusive `document` vs `collaboration` inputs and read-only constraints at runtime. */
export function assertValidEditorInput(
  options: object,
  readOnlyLocked: boolean,
): void {
  const record = options as Readonly<Record<string, unknown>>;
  const hasDocument = "document" in record && record["document"] !== undefined;
  const hasCollaboration =
    "collaboration" in record && record["collaboration"] !== undefined;

  if (hasDocument && hasCollaboration) {
    throw new Error("Pass either 'document' or 'collaboration', not both.");
  }
  if (!hasDocument && !hasCollaboration) {
    throw new Error("Either 'document' or 'collaboration' is required.");
  }
  if (hasCollaboration) {
    if ("onSave" in record && record["onSave"] !== undefined) {
      throw new Error(
        "'onSave' cannot be used in collaboration mode; save results are delivered by the collaboration room.",
      );
    }
    if ("allowDropOpen" in record && record["allowDropOpen"] === true) {
      throw new Error("'allowDropOpen' is disabled in collaboration mode.");
    }
  }
  if (readOnlyLocked) {
    if ("onSave" in record && record["onSave"] !== undefined) {
      throw new Error("'onSave' is not allowed on OfficeViewer.");
    }
    if (
      "mode" in record &&
      record["mode"] !== undefined &&
      record["mode"] !== "view"
    ) {
      throw new Error(
        "OfficeViewer is strictly read-only and cannot set mode to 'edit'.",
      );
    }
  }
}

/** Extract and validate format, document source, and version from a connected collaboration room. */
export async function resolveCollaborationInput(
  room: CollaborationMountRoom,
  expectedFormat?: OfficeFormat,
  signal?: AbortSignal,
): Promise<ResolvedCollaborationInput> {
  signal?.throwIfAborted();
  const snapshot = room.getSnapshot();
  const format = snapshot.format;
  if (!isOfficeFormat(format)) {
    throw new Error(
      "Collaboration room snapshot does not provide a valid document format.",
    );
  }
  if (expectedFormat !== undefined && format !== expectedFormat) {
    throw new Error(
      `Collaboration format mismatch: expected "${expectedFormat}", got "${format}".`,
    );
  }
  if (
    snapshot.version !== undefined &&
    snapshot.version !== null &&
    (typeof snapshot.version !== "string" || snapshot.version.length === 0)
  ) {
    throw new Error(
      "Collaboration room snapshot contains an invalid document version.",
    );
  }
  const version =
    typeof snapshot.version === "string" && snapshot.version.length > 0
      ? snapshot.version
      : typeof snapshot.fileVersion === "string" &&
          snapshot.fileVersion.length > 0
        ? snapshot.fileVersion
        : undefined;

  let document: OfficeDocument | File;
  if (snapshot.source !== undefined) {
    document = snapshot.source;
  } else if (typeof room.exportLocalCopy === "function") {
    const copy = await room.exportLocalCopy(
      signal !== undefined ? { signal } : undefined,
    );
    signal?.throwIfAborted();
    if (
      copy.format !== undefined &&
      copy.format !== null &&
      copy.format !== format
    ) {
      throw new Error(
        `Collaboration local copy format mismatch: expected "${format}", got "${copy.format}".`,
      );
    }
    if (!(copy.bytes instanceof Uint8Array)) {
      throw new Error(
        "Collaboration room local copy did not return valid bytes.",
      );
    }
    document = {
      name: collaborationDocumentName(snapshot.documentId, format),
      bytes: copy.bytes,
    };
  } else {
    throw new Error(
      "Collaboration room has no verified document source; provide snapshot.source or exportLocalCopy().",
    );
  }

  return { format, document, version, snapshot };
}

let nextBindingSeq = 0;

export interface CollaborationBindingOptions {
  readonly room?: CollaborationMountRoom | undefined;
  readonly onRemoteCommit?:
    ((commit: CollaborationCommitSummary) => void) | undefined;
}

function isSupportedDocumentBytes(bytes: Uint8Array): boolean {
  if (bytes.byteLength < 5) return false;
  const isZip =
    bytes[0] === 0x50 &&
    bytes[1] === 0x4b &&
    bytes[2] === 0x03 &&
    bytes[3] === 0x04;
  const isPdf =
    bytes[0] === 0x25 &&
    bytes[1] === 0x50 &&
    bytes[2] === 0x44 &&
    bytes[3] === 0x46 &&
    bytes[4] === 0x2d;
  return isZip || isPdf;
}

/** Create a room binding handle scoped to one mounted editor/viewer instance. */
export function createCollaborationBinding(
  instance: Pick<MountedOfficeEditor, "setMode"> &
    Partial<Pick<MountedOfficeEditor, "open" | "getSnapshot">>,
  readOnlyLocked: boolean,
  options?: CollaborationBindingOptions,
): CollaborationEditorBinding {
  nextBindingSeq += 1;
  const bindingId = `react-editor-${nextBindingSeq}`;
  let detached = false;
  let activeRefresh: Promise<void> | null = null;
  let pendingCommit: CollaborationCommitSummary | null = null;

  const refreshFromCommit = async (
    commit: CollaborationCommitSummary,
  ): Promise<void> => {
    if (detached || typeof instance.open !== "function") return;
    let bytes: Uint8Array | undefined;
    if (isSupportedDocumentBytes(commit.payload)) {
      bytes = commit.payload;
    } else if (typeof options?.room?.exportLocalCopy === "function") {
      try {
        const copy = await options.room.exportLocalCopy();
        if (copy.bytes instanceof Uint8Array && copy.bytes.byteLength > 0) {
          bytes = copy.bytes;
        }
      } catch {
        return;
      }
    }
    if (detached || !bytes) return;
    const snap = instance.getSnapshot?.();
    const roomSnap = options?.room?.getSnapshot();
    const format = isOfficeFormat(roomSnap?.format) ? roomSnap.format : "docx";
    const name =
      snap?.name && snap.name.length > 0
        ? snap.name
        : collaborationDocumentName(commit.documentId, format);
    try {
      await instance.open({ name, bytes });
      if (!detached && (readOnlyLocked || roomSnap?.readOnly)) {
        try {
          instance.setMode("view");
        } catch {
          /* Mode lock may be deferred while a draft or teardown is active. */
        }
      }
    } catch {
      /* Ignore refresh errors triggered after editor disposal or teardown. */
    }
  };

  return {
    id: bindingId,
    ...(readOnlyLocked ? { readOnly: true } : {}),
    applyRemoteCommit(
      commit: CollaborationCommitSummary,
    ): Promise<void> | void {
      options?.onRemoteCommit?.(commit);
      if (detached || typeof instance.open !== "function") return;
      pendingCommit = commit;
      if (activeRefresh !== null) {
        return activeRefresh;
      }
      const runLoop = async (): Promise<void> => {
        while (!detached && pendingCommit !== null) {
          const next = pendingCommit;
          pendingCommit = null;
          await refreshFromCommit(next);
        }
      };
      activeRefresh = runLoop().finally(() => {
        activeRefresh = null;
      });
      return activeRefresh;
    },
    setReadOnly(readOnly: boolean): void {
      if (readOnlyLocked) return;
      try {
        instance.setMode(readOnly ? "view" : "edit");
      } catch {
        /* Mode changes may be deferred while a draft or teardown is active. */
      }
    },
    onDetach(): void {
      detached = true;
      pendingCommit = null;
    },
  };
}

/**
 * Wrap a mounted editor so `save()` flushes local edits and commits via
 * `room.save({ through })`, document replacement via `open()` is rejected, and
 * `dispose()` unbinds without closing or disposing the host-owned room.
 */
export function wrapCollaborativeEditor<T extends MountedOfficeEditor>(
  instance: T,
  room: CollaborationMountRoom,
  binding: CollaborationEditorBinding,
  readOnlyLocked: boolean,
): { readonly wrapped: T; readonly unbind: () => void } {
  let unbound = false;
  const unbind = () => {
    if (unbound) return;
    unbound = true;
    try {
      binding.onDetach?.();
    } catch {
      /* Ignore detach hook errors during teardown. */
    }
    try {
      room.unbindEditor(binding);
    } catch {
      /* Room may already have been disposed by the host during teardown. */
    }
  };

  const wrapped: T = {
    ...instance,
    getSnapshot: () => instance.getSnapshot(),
    subscribe: (listener) => instance.subscribe(listener),
    open: () =>
      Promise.reject(
        new Error(
          "Cannot replace document in collaboration mode; mount a new collaboration room instead.",
        ),
      ),
    async save(): Promise<SavedDocument> {
      const receipt = await room.flush();
      await room.save({ through: receipt.serverSeq });
      const snap = instance.getSnapshot();
      const roomSnap = room.getSnapshot();
      return {
        name: snap.name,
        documentId: roomSnap.documentId || snap.documentId,
        revision: snap.revision,
        ...(snap.contentRevision !== undefined
          ? { contentRevision: snap.contentRevision }
          : {}),
        format: instance.format,
        bytes: new Uint8Array(),
      };
    },
    saveAs: (name: string) => instance.saveAs(name),
    print: () => instance.print(),
    ...(instance.confirmLeave
      ? {
          confirmLeave: (signal?: AbortSignal) =>
            instance.confirmLeave!(signal),
        }
      : {}),
    async close(signal?: AbortSignal): Promise<boolean> {
      const closed = await instance.close(signal);
      if (closed) unbind();
      return closed;
    },
    async dispose(): Promise<void> {
      unbind();
      await instance.dispose();
    },
    setTheme: (theme) => instance.setTheme(theme),
    setLocale: (locale) => instance.setLocale(locale),
    setMode: (mode) => {
      if (readOnlyLocked && mode !== "view") {
        throw new Error(
          "OfficeViewer is strictly read-only and cannot set mode to 'edit'.",
        );
      }
      instance.setMode(mode);
    },
    setRevealPolicy: (policy) => instance.setRevealPolicy(policy),
    reveal: (location, options) => instance.reveal(location, options),
  };

  return { wrapped, unbind };
}

/** Validate and mount a format-specific collaborative editor via a caller-supplied document mounter. */
export async function mountCollaborativeFormat<
  T extends MountedOfficeEditor,
  O extends { readonly signal?: AbortSignal | undefined },
>(
  container: HTMLElement,
  expectedFormat: OfficeFormat,
  room: CollaborationMountRoom,
  options: O,
  mountDocument: (
    container: HTMLElement,
    document: OfficeDocument | File,
    readOnly: boolean,
  ) => Promise<T>,
): Promise<T> {
  assertValidEditorInput(options, false);
  const collab = await resolveCollaborationInput(
    room,
    expectedFormat,
    options.signal,
  );
  const effectiveReadOnly = collab.snapshot.readOnly;
  const rawInstance = await mountDocument(
    container,
    collab.document,
    effectiveReadOnly,
  );
  const binding = createCollaborationBinding(rawInstance, effectiveReadOnly, {
    room,
  });
  try {
    room.bindEditor(binding);
  } catch (error) {
    await rawInstance.dispose().catch(() => {});
    throw error;
  }
  return wrapCollaborativeEditor(rawInstance, room, binding, effectiveReadOnly)
    .wrapped;
}

function measureViewport(
  slot: HTMLDivElement,
  canvas: HTMLCanvasElement | null,
): CollaborationViewport {
  const width = canvas?.clientWidth || slot.clientWidth || 1;
  const height = canvas?.clientHeight || slot.clientHeight || 1;
  const dpr = typeof window !== "undefined" ? window.devicePixelRatio || 1 : 1;
  return {
    pageKey: "active",
    scrollX: slot.scrollLeft,
    scrollY: slot.scrollTop,
    width,
    height,
    zoom: 1,
    dpr,
  };
}

function toOverlayPeers(
  snapshot: CollaborationRoomSnapshot,
): readonly CollaborationOverlayPeer[] {
  return snapshot.peers.map((peer) => ({
    replicaId: peer.replicaId,
    displayName: peer.displayName,
    color: peer.color,
    ...(peer.isAgent !== undefined ? { isAgent: peer.isAgent } : {}),
    ...(peer.toolCategory !== undefined
      ? { toolCategory: peer.toolCategory }
      : {}),
    ...(peer.activity !== undefined ? { activity: peer.activity } : {}),
    ...(peer.online !== undefined ? { online: peer.online } : {}),
    ...(peer.pageKey !== undefined ? { pageKey: peer.pageKey } : {}),
    ...(peer.tabLabel !== undefined ? { tabLabel: peer.tabLabel } : {}),
  }));
}

export interface CollaborationRoomOverlayProps {
  readonly room: CollaborationMountRoom;
  readonly slot: HTMLDivElement;
}

/** Attaches `CollaborationOverlayHost` to a mounted collaborative editor slot safely under StrictMode. */
export function CollaborationRoomOverlay({
  room,
  slot,
}: CollaborationRoomOverlayProps) {
  const canvasRef = useRef<HTMLCanvasElement | null>(null);
  const scrollRef = useRef<HTMLDivElement | null>(slot);
  const [canvasEl, setCanvasEl] = useState<HTMLCanvasElement | null>(null);
  const [snapshot, setSnapshot] = useState<CollaborationRoomSnapshot>(() =>
    room.getSnapshot(),
  );
  const [viewport, setViewport] = useState<CollaborationViewport>(() =>
    measureViewport(slot, slot.querySelector("canvas")),
  );

  useEffect(() => {
    scrollRef.current = slot;
    let active = true;
    const syncCanvas = () => {
      if (!active) return;
      const found = slot.querySelector("canvas");
      canvasRef.current = found;
      setCanvasEl((prev) => (prev === found ? prev : found));
      setViewport(measureViewport(slot, found));
    };
    const syncSnapshot = () => {
      if (active) setSnapshot(room.getSnapshot());
    };
    syncCanvas();
    syncSnapshot();

    const stopPresence = room.on("presence", syncSnapshot);
    const stopStatus = room.on("status", syncSnapshot);
    const resizeObserver =
      typeof ResizeObserver !== "undefined"
        ? new ResizeObserver(syncCanvas)
        : undefined;
    resizeObserver?.observe(slot);
    const mutationObserver =
      typeof MutationObserver !== "undefined"
        ? new MutationObserver(() => {
            if (!canvasRef.current) syncCanvas();
          })
        : undefined;
    mutationObserver?.observe(slot, { childList: true, subtree: true });

    return () => {
      active = false;
      resizeObserver?.disconnect();
      mutationObserver?.disconnect();
      stopPresence();
      stopStatus();
      canvasRef.current = null;
      setCanvasEl(null);
    };
  }, [room, slot]);

  if (!canvasEl) return null;

  return (
    <CollaborationOverlayHost
      key={canvasEl.dataset["wasmofficeId"] ?? "collab-canvas"}
      sourceRef={canvasRef}
      scrollContainerRef={scrollRef}
      peers={toOverlayPeers(snapshot)}
      viewport={viewport}
      followingReplicaId={snapshot.followingReplicaId}
      onStopFollow={() => {
        room.stopFollowing?.();
      }}
    />
  );
}

interface FormatPresentationOptions {
  readonly theme?: Theme | undefined;
  readonly locale?: Locale | undefined;
  readonly mode?: EditorMode | undefined;
  readonly revealPolicy?: Partial<RevealHostPolicy> | undefined;
  readonly signal?: AbortSignal | undefined;
}

export interface CollaborativeFormatEditorProps<T extends MountedOfficeEditor> {
  readonly format: OfficeFormat;
  readonly collaboration: CollaborationMountRoom;
  readonly options: FormatPresentationOptions;
  readonly editorRef?: Ref<T> | undefined;
  readonly onReady?: ((instance: T) => void) | undefined;
  readonly onChange?: ((snapshot: MountedSnapshot) => void) | undefined;
  readonly onError?: ((error: unknown) => void) | undefined;
  readonly mountDocument: (
    container: HTMLElement,
    document: OfficeDocument | File,
    readOnly: boolean,
    signal: AbortSignal,
  ) => Promise<T>;
}

interface MountedCollaborativeEntry<T extends MountedOfficeEditor> {
  readonly instance: T;
  readonly slot: HTMLDivElement;
  readonly unsubscribe: () => void;
  readonly unbindRoom: () => void;
  readonly room: CollaborationMountRoom;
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

function syncFormatPresentation(
  instance: MountedOfficeEditor,
  { theme, locale, mode, revealPolicy }: FormatPresentationOptions,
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

function releaseEntry<T extends MountedOfficeEditor>(
  entry: MountedCollaborativeEntry<T>,
  disposeInstance: boolean,
): void {
  entry.unsubscribe();
  entry.unbindRoom();
  entry.slot.remove();
  if (disposeInstance) void entry.instance.dispose().catch(() => {});
}

/** Format-scoped collaborative editor host kept outside index.tsx to prevent HMR circular imports. */
export function CollaborativeFormatEditor<T extends MountedOfficeEditor>({
  format,
  collaboration,
  options,
  editorRef,
  onReady,
  onChange,
  onError,
  mountDocument,
}: CollaborativeFormatEditorProps<T>) {
  const hostRef = useRef<HTMLDivElement>(null);
  const optionsRef = useRef(options);
  const eventsRef = useRef({ onReady, onChange, onError });
  const mountDocumentRef = useRef(mountDocument);
  const requestIdRef = useRef(0);
  const abortRef = useRef<AbortController | null>(null);
  const mountedRef = useRef<MountedCollaborativeEntry<T> | null>(null);
  const activeRoomRef = useRef<CollaborationMountRoom | null>(null);
  const unmountedRef = useRef(false);
  const [activeEntry, setActiveEntry] =
    useState<MountedCollaborativeEntry<T> | null>(null);
  const [failure, setFailure] = useState<string>();

  useIsomorphicLayoutEffect(() => {
    optionsRef.current = options;
    eventsRef.current = { onReady, onChange, onError };
    mountDocumentRef.current = mountDocument;
  }, [options, onReady, onChange, onError, mountDocument]);

  useIsomorphicLayoutEffect(() => {
    if (!activeEntry) return;
    const cleanup = assignRef(editorRef, activeEntry.instance);
    return () => {
      if (cleanup) cleanup();
      else assignRef(editorRef, null);
    };
  }, [activeEntry, editorRef]);

  useEffect(() => {
    const current = mountedRef.current;
    if (
      !current ||
      isInstanceClosed(current.instance) ||
      collaboration !== activeRoomRef.current
    )
      return;
    try {
      syncFormatPresentation(current.instance, options, current.readOnlyLocked);
    } catch (error) {
      eventsRef.current.onError?.(error);
    }
  }, [
    collaboration,
    options.theme,
    options.locale,
    options.mode,
    options.revealPolicy,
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
      activeRoomRef.current = null;
      if (current) releaseEntry(current, true);
    };
  }, []);

  useEffect(() => {
    const reqId = ++requestIdRef.current;
    abortRef.current?.abort(
      new DOMException("Collaboration room superseded", "AbortError"),
    );
    const controller = new AbortController();
    abortRef.current = controller;
    const externalSignal = optionsRef.current.signal;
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

    const runMount = async () => {
      const collab = await resolveCollaborationInput(
        collaboration,
        format,
        controller.signal,
      );
      if (isStale()) return;
      const host = hostRef.current;
      if (!host) return;
      const effectiveReadOnly = collab.snapshot.readOnly;
      const staging = host.ownerDocument.createElement("div");
      styleSlot(staging, mountedRef.current !== null);
      host.append(staging);

      let rawInstance: T;
      try {
        rawInstance = await mountDocumentRef.current(
          staging,
          collab.document,
          effectiveReadOnly,
          controller.signal,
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

      const binding = createCollaborationBinding(
        rawInstance,
        effectiveReadOnly,
        { room: collaboration },
      );
      try {
        collaboration.bindEditor(binding);
      } catch (error) {
        await discardStaged();
        throw error;
      }
      const wrapped = wrapCollaborativeEditor(
        rawInstance,
        collaboration,
        binding,
        effectiveReadOnly,
      );

      styleSlot(staging, false);
      const unsubscribe = subscribeSnapshots(
        wrapped.wrapped,
        () => eventsRef.current.onChange,
      );
      const nextEntry: MountedCollaborativeEntry<T> = {
        instance: wrapped.wrapped,
        slot: staging,
        unsubscribe,
        unbindRoom: wrapped.unbind,
        room: collaboration,
        readOnlyLocked: effectiveReadOnly,
      };
      const previousEntry = mountedRef.current;
      mountedRef.current = nextEntry;
      activeRoomRef.current = collaboration;
      if (previousEntry) releaseEntry(previousEntry, true);
      try {
        syncFormatPresentation(
          wrapped.wrapped,
          optionsRef.current,
          effectiveReadOnly,
        );
      } catch (error) {
        eventsRef.current.onError?.(error);
      }
      flushSync(() => {
        setFailure(undefined);
        setActiveEntry(nextEntry);
      });
      eventsRef.current.onReady?.(wrapped.wrapped);
    };

    void runMount()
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
        new DOMException("Collaboration room superseded", "AbortError"),
      );
      externalSignal?.removeEventListener("abort", onExternalAbort);
    };
  }, [collaboration, format]);

  return (
    <div
      className="wasmoffice-editor-host"
      ref={hostRef}
      style={{ position: "relative", height: "100%", minHeight: 0 }}
    >
      {activeEntry && (
        <CollaborationRoomOverlay
          room={activeEntry.room}
          slot={activeEntry.slot}
        />
      )}
      {failure && !activeEntry && (
        <p role="alert" style={{ margin: 0 }}>
          {failure}
        </p>
      )}
    </div>
  );
}
