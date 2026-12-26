import {
  CollaborationError,
  MessageType,
  encodeFrame,
  formatSeq,
  parseSeq,
  type CanonicalJsonValue,
  type DecodedFrame,
  type FrameMetadata,
} from "./protocol.js";
import {
  cancelTimeout,
  isRecord,
  monotonicNow,
  scheduleTimeout,
  type TimerHandle,
} from "./runtime.js";
import {
  DEFAULT_COLLABORATION_BUDGET,
  type PeerInfo,
  type PresenceActivity,
  type PresenceChange,
  type PresenceState,
  type RelativeSelection,
  type StickyAnchor,
} from "./types.js";

const FORBIDDEN_PRESENCE_KEYS = new Set([
  "prompt",
  "prompts",
  "clipboard",
  "ime",
  "imedraft",
  "draft",
  "unapprovedtext",
  "secret",
  "token",
  "password",
  "apikey",
  "rawpath",
  "filehandle",
]);

const VALID_ACTIVITIES = new Set<PresenceActivity>([
  "viewing",
  "editing",
  "commenting",
  "reviewing",
  "agent-working",
]);

function hasForbiddenKey(value: unknown, depth = 0): boolean {
  if (depth > 8 || value === null || typeof value !== "object") {
    return false;
  }
  if (Array.isArray(value)) {
    return value.some((item) => hasForbiddenKey(item, depth + 1));
  }
  for (const [key, entry] of Object.entries(value)) {
    if (FORBIDDEN_PRESENCE_KEYS.has(key.toLowerCase())) {
      return true;
    }
    if (hasForbiddenKey(entry, depth + 1)) {
      return true;
    }
  }
  return false;
}

function serializeAnchor(anchor: StickyAnchor): CanonicalJsonValue {
  return {
    itemId: anchor.itemId,
    offset: anchor.offset,
    assoc: anchor.assoc,
  };
}

function serializeSelection(
  selection: RelativeSelection | null,
): CanonicalJsonValue {
  if (selection === null) {
    return null;
  }
  switch (selection.format) {
    case "docx":
      return {
        format: "docx",
        storyId: selection.storyId,
        anchor: serializeAnchor(selection.anchor),
        focus: serializeAnchor(selection.focus),
      };
    case "xlsx":
      return {
        format: "xlsx",
        sheetId: selection.sheetId,
        rowIds: selection.rowIds ? [...selection.rowIds] : undefined,
        colIds: selection.colIds ? [...selection.colIds] : undefined,
        activeRowId: selection.activeRowId,
        activeColId: selection.activeColId,
        anchor: selection.anchor
          ? serializeAnchor(selection.anchor)
          : undefined,
        focus: selection.focus ? serializeAnchor(selection.focus) : undefined,
        direction: selection.direction,
      };
    case "pptx":
      return {
        format: "pptx",
        slideId: selection.slideId,
        objectIds: selection.objectIds ? [...selection.objectIds] : undefined,
        anchor: selection.anchor
          ? serializeAnchor(selection.anchor)
          : undefined,
        x: selection.x,
        y: selection.y,
      };
    case "pdf":
      return {
        format: "pdf",
        pageId: selection.pageId,
        objectIds: selection.objectIds ? [...selection.objectIds] : undefined,
        rect: selection.rect ? [...selection.rect] : undefined,
        x: selection.x,
        y: selection.y,
      };
  }
}

function parseAnchor(value: unknown): StickyAnchor | null {
  if (!isRecord(value)) {
    return null;
  }
  const itemId = value["itemId"];
  const offset = value["offset"];
  const assoc = value["assoc"];
  if (
    typeof itemId !== "string" ||
    typeof offset !== "number" ||
    !Number.isFinite(offset) ||
    (assoc !== "before" && assoc !== "after")
  ) {
    return null;
  }
  return { itemId, offset, assoc };
}

function parseStringArray(value: unknown): readonly string[] | undefined {
  if (!Array.isArray(value)) {
    return undefined;
  }
  const out: string[] = [];
  for (const item of value) {
    if (typeof item === "string") {
      out.push(item);
    }
  }
  return out;
}

function parseFiniteNumber(value: unknown): number | undefined {
  return typeof value === "number" && Number.isFinite(value)
    ? value
    : undefined;
}

function parseSelection(value: unknown): RelativeSelection | null {
  if (value === null || !isRecord(value)) {
    return null;
  }
  const format = value["format"];
  if (format === "docx") {
    const storyId = value["storyId"];
    const anchor = parseAnchor(value["anchor"]);
    const focus = parseAnchor(value["focus"]);
    if (typeof storyId !== "string" || anchor === null || focus === null) {
      return null;
    }
    return { format: "docx", storyId, anchor, focus };
  }
  if (format === "xlsx") {
    const sheetId = value["sheetId"];
    if (typeof sheetId !== "string") {
      return null;
    }
    const direction =
      value["direction"] === "forward" || value["direction"] === "backward"
        ? value["direction"]
        : undefined;
    const anchor = parseAnchor(value["anchor"]) ?? undefined;
    const focus = parseAnchor(value["focus"]) ?? undefined;
    return {
      format: "xlsx",
      sheetId,
      rowIds: parseStringArray(value["rowIds"]),
      colIds: parseStringArray(value["colIds"]),
      activeRowId:
        typeof value["activeRowId"] === "string"
          ? value["activeRowId"]
          : undefined,
      activeColId:
        typeof value["activeColId"] === "string"
          ? value["activeColId"]
          : undefined,
      anchor,
      focus,
      direction,
    };
  }
  if (format === "pptx") {
    const slideId = value["slideId"];
    if (typeof slideId !== "string") {
      return null;
    }
    return {
      format: "pptx",
      slideId,
      objectIds: parseStringArray(value["objectIds"]),
      anchor: parseAnchor(value["anchor"]) ?? undefined,
      x: parseFiniteNumber(value["x"]),
      y: parseFiniteNumber(value["y"]),
    };
  }
  if (format === "pdf") {
    const pageId = value["pageId"];
    if (typeof pageId !== "string") {
      return null;
    }
    const rectRaw = value["rect"];
    let rect: readonly [number, number, number, number] | undefined;
    if (
      Array.isArray(rectRaw) &&
      rectRaw.length === 4 &&
      rectRaw.every(
        (v): v is number => typeof v === "number" && Number.isFinite(v),
      )
    ) {
      rect = [rectRaw[0]!, rectRaw[1]!, rectRaw[2]!, rectRaw[3]!];
    }
    return {
      format: "pdf",
      pageId,
      objectIds: parseStringArray(value["objectIds"]),
      rect,
      x: parseFiniteNumber(value["x"]),
      y: parseFiniteNumber(value["y"]),
    };
  }
  return null;
}

export function sanitizePresenceState(state: PresenceState): PresenceState {
  if (hasForbiddenKey(state)) {
    throw new CollaborationError(
      "forbidden",
      "Presence payload must not contain prompts, clipboard, IME drafts, or secrets",
      { retryable: false },
    );
  }
  const activity: PresenceActivity = VALID_ACTIVITIES.has(state.activity)
    ? state.activity
    : "viewing";
  const toolCategory =
    state.isAgent === true && typeof state.toolCategory === "string"
      ? state.toolCategory.slice(0, 64)
      : state.toolCategory !== undefined
        ? state.toolCategory.slice(0, 64)
        : undefined;
  return {
    selection: state.selection,
    activity,
    toolCategory,
    displayName: state.displayName?.slice(0, 64),
    color: state.color?.slice(0, 32),
    isAgent: state.isAgent,
  };
}

export interface PresenceFrameEncodeInput {
  readonly documentId: string;
  readonly generation: string;
  readonly replicaId: string;
  readonly sessionId: string;
  readonly actorId: string;
  readonly seq: bigint;
  readonly leaving?: boolean | undefined;
  readonly state: PresenceState | null;
  readonly maxPresenceBytes?: number | undefined;
}

export function encodePresenceFrame(
  input: PresenceFrameEncodeInput,
): Uint8Array {
  const maxPresenceBytes =
    input.maxPresenceBytes ?? DEFAULT_COLLABORATION_BUDGET.maxPresenceBytes;
  const sanitized =
    input.state !== null ? sanitizePresenceState(input.state) : null;
  const metadata: FrameMetadata = {
    documentId: input.documentId,
    generation: input.generation,
    replicaId: input.replicaId,
    sessionId: input.sessionId,
    actorId: input.actorId,
    seq: formatSeq(input.seq),
    leaving: input.leaving === true || sanitized === null,
    activity: sanitized?.activity ?? "viewing",
    displayName: sanitized?.displayName,
    color: sanitized?.color,
    isAgent: sanitized?.isAgent === true ? true : undefined,
    toolCategory: sanitized?.toolCategory,
    selection:
      sanitized !== null ? serializeSelection(sanitized.selection) : null,
  };
  return encodeFrame(
    { msgType: MessageType.PRESENCE, metadata },
    { maxPresenceBytes, maxFrameBytes: maxPresenceBytes },
  );
}

export interface DecodedPresencePayload {
  readonly documentId: string;
  readonly generation: string;
  readonly replicaId: string;
  readonly sessionId: string;
  readonly actorId: string;
  readonly seq: bigint;
  readonly leaving: boolean;
  readonly peer: PeerInfo | null;
}

export function decodePresenceFrame(
  frame: DecodedFrame,
  nowMs: number,
): DecodedPresencePayload {
  if (frame.msgType !== MessageType.PRESENCE) {
    throw new CollaborationError("unsupported", "Expected PRESENCE frame");
  }
  const meta = frame.metadata;
  const documentId = meta["documentId"];
  const generation = meta["generation"];
  const replicaId = meta["replicaId"];
  const sessionId = meta["sessionId"];
  const actorId = meta["actorId"];
  if (
    typeof documentId !== "string" ||
    typeof generation !== "string" ||
    typeof replicaId !== "string" ||
    typeof sessionId !== "string" ||
    typeof actorId !== "string"
  ) {
    throw new CollaborationError(
      "unsupported",
      "Malformed PRESENCE identity fields",
    );
  }
  const seq = parseSeq(meta["seq"], "seq");
  const leaving = meta["leaving"] === true;
  if (leaving) {
    return {
      documentId,
      generation,
      replicaId,
      sessionId,
      actorId,
      seq,
      leaving: true,
      peer: null,
    };
  }
  if (hasForbiddenKey(meta)) {
    throw new CollaborationError(
      "forbidden",
      "Incoming PRESENCE frame contains forbidden field",
    );
  }
  const rawActivity = meta["activity"];
  const activity: PresenceActivity =
    typeof rawActivity === "string" &&
    VALID_ACTIVITIES.has(rawActivity as PresenceActivity)
      ? (rawActivity as PresenceActivity)
      : "viewing";
  const displayName =
    typeof meta["displayName"] === "string"
      ? meta["displayName"].slice(0, 64)
      : actorId;
  const color =
    typeof meta["color"] === "string" ? meta["color"].slice(0, 32) : "#2563eb";
  const isAgent = meta["isAgent"] === true;
  const toolCategory =
    typeof meta["toolCategory"] === "string"
      ? meta["toolCategory"].slice(0, 64)
      : undefined;
  const selection = parseSelection(meta["selection"]);

  return {
    documentId,
    generation,
    replicaId,
    sessionId,
    actorId,
    seq,
    leaving: false,
    peer: {
      replicaId,
      sessionId,
      actorId,
      displayName,
      color,
      isAgent,
      toolCategory,
      activity,
      selection,
      seq,
      updatedAtMs: nowMs,
    },
  };
}

export interface PresenceManagerOptions {
  readonly documentId: string;
  readonly replicaId: string;
  readonly sessionId: string;
  readonly actorId: string;
  readonly displayName?: string | undefined;
  readonly color?: string | undefined;
  readonly isAgent?: boolean | undefined;
  readonly sharePresence: boolean;
  readonly coalesceMs?: number | undefined;
  readonly heartbeatMs?: number | undefined;
  readonly expiryMs?: number | undefined;
  readonly maxPresenceBytes?: number | undefined;
  readonly maxPresencePeers?: number | undefined;
  readonly sendFrame: (frame: Uint8Array) => boolean;
  readonly onChange: (change: PresenceChange) => void;
  readonly now?: (() => number) | undefined;
}

interface SessionWatermark {
  sessionId: string;
  maxSeq: bigint;
  closed: boolean;
}

export class PresenceManager {
  readonly #documentId: string;
  readonly #replicaId: string;
  readonly #sessionId: string;
  readonly #actorId: string;
  readonly #displayName: string;
  readonly #color: string;
  readonly #isAgent: boolean;
  readonly #coalesceMs: number;
  readonly #heartbeatMs: number;
  readonly #expiryMs: number;
  readonly #maxPresenceBytes: number;
  readonly #maxPresencePeers: number;
  readonly #sendFrame: (frame: Uint8Array) => boolean;
  readonly #onChange: (change: PresenceChange) => void;
  readonly #now: () => number;

  #generation: string | null = null;
  #sharePresence: boolean;
  #localState: PresenceState | null = null;
  #outgoingSeq = 0n;
  #coalesceTimer: TimerHandle | null = null;
  #heartbeatTimer: TimerHandle | null = null;
  #expiryTimer: TimerHandle | null = null;
  #disposed = false;

  readonly #peers = new Map<string, PeerInfo>();
  readonly #overflowReplicas = new Set<string>();
  readonly #watermarks = new Map<string, SessionWatermark>();
  #cachedPeers: readonly PeerInfo[] = [];

  constructor(options: PresenceManagerOptions) {
    this.#documentId = options.documentId;
    this.#replicaId = options.replicaId;
    this.#sessionId = options.sessionId;
    this.#actorId = options.actorId;
    this.#displayName = options.displayName ?? options.actorId;
    this.#color = options.color ?? "#2563eb";
    this.#isAgent = options.isAgent === true;
    this.#sharePresence = options.sharePresence;
    this.#coalesceMs =
      options.coalesceMs ?? DEFAULT_COLLABORATION_BUDGET.presenceCoalesceMs;
    this.#heartbeatMs =
      options.heartbeatMs ?? DEFAULT_COLLABORATION_BUDGET.presenceHeartbeatMs;
    this.#expiryMs =
      options.expiryMs ?? DEFAULT_COLLABORATION_BUDGET.presenceExpiryMs;
    this.#maxPresenceBytes =
      options.maxPresenceBytes ?? DEFAULT_COLLABORATION_BUDGET.maxPresenceBytes;
    this.#maxPresencePeers =
      options.maxPresencePeers ?? DEFAULT_COLLABORATION_BUDGET.maxPresencePeers;
    this.#sendFrame = options.sendFrame;
    this.#onChange = options.onChange;
    this.#now = options.now ?? monotonicNow;
  }

  get sharePresence(): boolean {
    return this.#sharePresence;
  }

  get peers(): readonly PeerInfo[] {
    return this.#cachedPeers;
  }

  get overflowPeerCount(): number {
    return this.#overflowReplicas.size;
  }

  setGeneration(generation: string | null): void {
    if (this.#generation === generation) {
      return;
    }
    this.#generation = generation;
    this.#outgoingSeq = 0n;
    const left = [...this.#peers.keys(), ...this.#overflowReplicas];
    this.#peers.clear();
    this.#overflowReplicas.clear();
    this.#watermarks.clear();
    this.#cachedPeers = [];
    this.stopTimers();
    if (left.length > 0) {
      this.#onChange({ peers: [], overflowPeerCount: 0, joined: [], left });
    }
  }

  onConnected(): void {
    if (this.#disposed || this.#generation === null) {
      return;
    }
    this.#scheduleExpirySweep();
    if (this.#sharePresence && this.#localState !== null) {
      this.#flushOutgoing(false);
      this.#scheduleHeartbeat();
    }
  }

  setLocalPresence(state: PresenceState | null): void {
    if (this.#disposed) {
      return;
    }
    if (state === null) {
      const hadState = this.#localState !== null;
      this.#localState = null;
      this.#cancelCoalesce();
      this.#cancelHeartbeat();
      if (hadState) {
        this.#flushOutgoing(true);
      }
      return;
    }
    const sanitized = sanitizePresenceState({
      ...state,
      displayName: state.displayName ?? this.#displayName,
      color: state.color ?? this.#color,
      isAgent: state.isAgent ?? this.#isAgent,
    });
    this.#localState = sanitized;
    if (!this.#sharePresence || this.#generation === null) {
      return;
    }
    this.#scheduleCoalesce();
    this.#scheduleHeartbeat();
  }

  setSharePresence(share: boolean): void {
    if (this.#disposed || this.#sharePresence === share) {
      return;
    }
    this.#sharePresence = share;
    if (!share) {
      this.#cancelCoalesce();
      this.#cancelHeartbeat();
      this.#flushOutgoing(true);
    } else if (this.#localState !== null && this.#generation !== null) {
      this.#flushOutgoing(false);
      this.#scheduleHeartbeat();
    }
  }

  applyRemoteFrame(frame: DecodedFrame): boolean {
    if (this.#disposed || this.#generation === null) {
      return false;
    }
    const now = this.#now();
    const payload = decodePresenceFrame(frame, now);
    if (
      payload.documentId !== this.#documentId ||
      payload.generation !== this.#generation
    ) {
      return false;
    }
    if (payload.replicaId === this.#replicaId) {
      return false;
    }

    const watermark = this.#watermarks.get(payload.replicaId);
    if (watermark !== undefined) {
      if (watermark.sessionId === payload.sessionId) {
        if (watermark.closed || payload.seq <= watermark.maxSeq) {
          return false;
        }
        watermark.maxSeq = payload.seq;
        if (payload.leaving) {
          watermark.closed = true;
        }
      } else {
        // Accept a new sessionId only when it starts fresh or is strictly different
        // while keeping closed status for the old sessionId via replacement watermark.
        this.#watermarks.set(payload.replicaId, {
          sessionId: payload.sessionId,
          maxSeq: payload.seq,
          closed: payload.leaving,
        });
      }
    } else {
      this.#watermarks.set(payload.replicaId, {
        sessionId: payload.sessionId,
        maxSeq: payload.seq,
        closed: payload.leaving,
      });
    }

    if (payload.leaving) {
      const removedPeer = this.#peers.delete(payload.replicaId);
      const removedOverflow = this.#overflowReplicas.delete(payload.replicaId);
      if (removedPeer || removedOverflow) {
        this.#emitChange([], [payload.replicaId]);
        return true;
      }
      return false;
    }

    const peer = payload.peer;
    if (peer === null) {
      return false;
    }
    this.#scheduleExpirySweep();

    const existed = this.#peers.has(peer.replicaId);
    if (!existed && this.#peers.size >= this.#maxPresencePeers) {
      const addedOverflow = !this.#overflowReplicas.has(peer.replicaId);
      this.#overflowReplicas.add(peer.replicaId);
      if (addedOverflow) {
        this.#emitChange([], []);
      }
      return addedOverflow;
    }

    this.#overflowReplicas.delete(peer.replicaId);
    this.#peers.set(peer.replicaId, peer);
    this.#emitChange(existed ? [] : [peer.replicaId], []);
    return true;
  }

  expireStale(nowOverride?: number): readonly string[] {
    if (this.#disposed) {
      return [];
    }
    const now = nowOverride ?? this.#now();
    const expired: string[] = [];
    for (const [replicaId, peer] of this.#peers.entries()) {
      if (now - peer.updatedAtMs >= this.#expiryMs) {
        this.#peers.delete(replicaId);
        const wm = this.#watermarks.get(replicaId);
        if (wm !== undefined && wm.sessionId === peer.sessionId) {
          wm.closed = true;
        }
        expired.push(replicaId);
      }
    }
    if (expired.length > 0) {
      this.#emitChange([], expired);
    }
    if (this.#peers.size > 0 && !this.#disposed) {
      this.#scheduleExpirySweep();
    }
    return expired;
  }

  stopTimers(): void {
    this.#cancelCoalesce();
    this.#cancelHeartbeat();
    cancelTimeout(this.#expiryTimer);
    this.#expiryTimer = null;
  }

  dispose(): void {
    if (this.#disposed) {
      return;
    }
    this.#disposed = true;
    this.stopTimers();
    this.#peers.clear();
    this.#overflowReplicas.clear();
    this.#watermarks.clear();
    this.#cachedPeers = [];
  }

  #emitChange(joined: readonly string[], left: readonly string[]): void {
    this.#cachedPeers = [...this.#peers.values()].sort((a, b) =>
      a.replicaId < b.replicaId ? -1 : a.replicaId > b.replicaId ? 1 : 0,
    );
    this.#onChange({
      peers: this.#cachedPeers,
      overflowPeerCount: this.#overflowReplicas.size,
      joined,
      left,
    });
  }

  #cancelCoalesce(): void {
    cancelTimeout(this.#coalesceTimer);
    this.#coalesceTimer = null;
  }

  #cancelHeartbeat(): void {
    cancelTimeout(this.#heartbeatTimer);
    this.#heartbeatTimer = null;
  }

  #scheduleCoalesce(): void {
    if (this.#coalesceTimer !== null || this.#disposed) {
      return;
    }
    this.#coalesceTimer = scheduleTimeout(() => {
      this.#coalesceTimer = null;
      this.#flushOutgoing(false);
    }, this.#coalesceMs);
  }

  #scheduleHeartbeat(): void {
    this.#cancelHeartbeat();
    if (this.#disposed || !this.#sharePresence || this.#localState === null) {
      return;
    }
    this.#heartbeatTimer = scheduleTimeout(() => {
      this.#heartbeatTimer = null;
      if (this.#disposed || !this.#sharePresence || this.#localState === null) {
        return;
      }
      this.#flushOutgoing(false);
      this.#scheduleHeartbeat();
    }, this.#heartbeatMs);
  }

  #scheduleExpirySweep(): void {
    if (this.#expiryTimer !== null || this.#disposed) {
      return;
    }
    const sweepMs = Math.max(
      50,
      Math.min(5_000, Math.floor(this.#expiryMs / 4)),
    );
    this.#expiryTimer = scheduleTimeout(() => {
      this.#expiryTimer = null;
      if (this.#disposed) {
        return;
      }
      this.expireStale();
    }, sweepMs);
  }

  #flushOutgoing(leaving: boolean): void {
    if (this.#disposed || this.#generation === null) {
      return;
    }
    if (!leaving && (!this.#sharePresence || this.#localState === null)) {
      return;
    }
    this.#outgoingSeq += 1n;
    try {
      const frame = encodePresenceFrame({
        documentId: this.#documentId,
        generation: this.#generation,
        replicaId: this.#replicaId,
        sessionId: this.#sessionId,
        actorId: this.#actorId,
        seq: this.#outgoingSeq,
        leaving,
        state: leaving ? null : this.#localState,
        maxPresenceBytes: this.#maxPresenceBytes,
      });
      // Backpressure policy: drop presence silently if transport returns false.
      this.#sendFrame(frame);
    } catch {
      // Never block transaction delivery on an oversized or rejected presence update.
    }
  }
}
