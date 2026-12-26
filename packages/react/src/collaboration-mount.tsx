import { useEffect, useRef, useState } from "react";
import type { OfficeFormat } from "@wasmoffice/wasm";
import type {
  CollaborationEditorBinding,
  CollaborationMountRoom,
  CollaborationRoomSnapshot,
  OfficeDocument,
  SavedDocument,
} from "@wasmoffice/ui/types";
import {
  CollaborationOverlayHost,
  type CollaborationOverlayPeer,
  type CollaborationViewport,
} from "./collaboration/index.js";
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

/** Create a room binding handle scoped to one mounted editor/viewer instance. */
export function createCollaborationBinding(
  instance: Pick<MountedOfficeEditor, "setMode">,
  readOnlyLocked: boolean,
): CollaborationEditorBinding {
  nextBindingSeq += 1;
  const bindingId = `react-editor-${nextBindingSeq}`;
  return {
    id: bindingId,
    ...(readOnlyLocked ? { readOnly: true } : {}),
    applyRemoteCommit(): void {
      /* Remote commits are observed by the room snapshot and engine bridge. */
    },
    setReadOnly(readOnly: boolean): void {
      if (readOnlyLocked) return;
      try {
        instance.setMode(readOnly ? "view" : "edit");
      } catch {
        /* Mode changes may be deferred while a draft or teardown is active. */
      }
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
  const binding = createCollaborationBinding(rawInstance, effectiveReadOnly);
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
