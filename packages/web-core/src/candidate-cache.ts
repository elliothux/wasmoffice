import {
  maxPackedAttachments,
  maxPackedTotalBytes,
} from "@wasmoffice/wasm/abi/attachment-pack";
import type {
  BatchCommand,
  TransactionFormat,
  TransactionWireCommand,
} from "./transaction.js";

/** Maximum number of prepared preview candidates retained per mounted editor session (aligned with MoonBit core max 4). */
export const DEFAULT_MAX_PREPARED_CANDIDATES = 4;

/** Maximum total byte size of raw attachments retained across cached candidates. */
export const DEFAULT_MAX_CACHED_ATTACHMENT_BYTES = 32 * 1024 * 1024;

export interface PreparedCandidateEntry {
  readonly candidateId: string;
  readonly format: TransactionFormat;
  readonly documentId: string;
  readonly revision: number;
  readonly selection: string;
  readonly label: string;
  readonly commands: readonly BatchCommand[];
  readonly commandsJson: string;
  readonly attachments: readonly Uint8Array[];
  readonly attachmentBytes: number;
  readonly profile?: Readonly<Record<string, string>>;
  readonly trackingAuthor?: string;
  readonly trackingDate?: string;
}

/**
 * Decodes ordered binary attachments packed as `[u32le count][u32le dataLen, bytes]...`
 * matching `packIndexedAttachments` in `@wasmoffice/wasm/abi/attachment-pack`.
 */
export function unpackIndexedAttachments(
  packed: Uint8Array | undefined,
  maxCount: number = maxPackedAttachments,
): readonly Uint8Array[] {
  if (!packed || packed.byteLength === 0) return Object.freeze([]);
  if (packed.byteLength > maxPackedTotalBytes || packed.byteLength < 4) {
    throw new RangeError("Invalid packed attachment buffer");
  }
  const view = new DataView(
    packed.buffer,
    packed.byteOffset,
    packed.byteLength,
  );
  const count = view.getUint32(0, true);
  if (count > maxCount || count > maxPackedAttachments) {
    throw new RangeError(`Packed attachment count (${count}) exceeds budget`);
  }
  const items: Uint8Array[] = [];
  let cursor = 4;
  for (let i = 0; i < count; i++) {
    if (cursor + 4 > packed.byteLength) {
      throw new RangeError("Truncated packed attachment length");
    }
    const len = view.getUint32(cursor, true);
    cursor += 4;
    if (cursor + len > packed.byteLength) {
      throw new RangeError("Truncated packed attachment payload");
    }
    items.push(Uint8Array.from(packed.subarray(cursor, cursor + len)));
    cursor += len;
  }
  if (cursor !== packed.byteLength) {
    throw new RangeError("Unexpected trailing bytes in packed attachments");
  }
  return Object.freeze(items);
}

/** Produces a canonical JSON string with sorted object keys for structural comparison. */
export function canonicalJson(value: unknown): string {
  if (value === null || typeof value !== "object") {
    return JSON.stringify(value) ?? "undefined";
  }
  if (Array.isArray(value)) {
    return `[${value.map((item) => canonicalJson(item)).join(",")}]`;
  }
  const record = value as Record<string, unknown>;
  const keys = Object.keys(record).sort();
  const pairs: string[] = [];
  for (const key of keys) {
    const entry = record[key];
    if (entry !== undefined) {
      pairs.push(`${JSON.stringify(key)}:${canonicalJson(entry)}`);
    }
  }
  return `{${pairs.join(",")}}`;
}

/** Byte-for-byte equality check for two Uint8Array buffers. */
export function bytesEqual(a: Uint8Array, b: Uint8Array): boolean {
  if (a.byteLength !== b.byteLength) return false;
  for (let i = 0; i < a.byteLength; i++) {
    if (a[i] !== b[i]) return false;
  }
  return true;
}

/**
 * Bounded FIFO store of effective batch wire commands prepared by `onBeforeCommand`
 * during `previewTransaction`, consumed once during `commitPreview` without
 * re-invoking plugin rewrite hooks.
 */
export class CandidateCommandCache {
  private readonly entries = new Map<string, PreparedCandidateEntry>();
  private totalAttachmentBytes = 0;

  constructor(
    private readonly maxEntries = DEFAULT_MAX_PREPARED_CANDIDATES,
    private readonly maxAttachmentBytes = DEFAULT_MAX_CACHED_ATTACHMENT_BYTES,
  ) {}

  get size(): number {
    return this.entries.size;
  }

  get attachmentBytes(): number {
    return this.totalAttachmentBytes;
  }

  private deleteEntry(candidateId: string): PreparedCandidateEntry | undefined {
    const existing = this.entries.get(candidateId);
    if (existing !== undefined) {
      this.entries.delete(candidateId);
      this.totalAttachmentBytes -= existing.attachmentBytes;
    }
    return existing;
  }

  store(params: {
    readonly candidateId: string;
    readonly format: TransactionFormat;
    readonly documentId: string;
    readonly revision: number;
    readonly selection: string;
    readonly label: string;
    readonly wire: TransactionWireCommand;
    readonly attachments: readonly Uint8Array[];
    readonly maxAttachments: number;
  }): PreparedCandidateEntry | undefined {
    this.deleteEntry(params.candidateId);
    let attachmentBytes = 0;
    for (const bytes of params.attachments) {
      attachmentBytes += bytes.byteLength;
    }
    if (attachmentBytes > this.maxAttachmentBytes) {
      return undefined;
    }
    const commands = Object.freeze(
      params.wire.commands.map((cmd) => Object.freeze(structuredClone(cmd))),
    );
    const copiedAttachments = Object.freeze(
      params.attachments.map((bytes) => Uint8Array.from(bytes)),
    );
    const profile =
      params.wire.profile !== undefined
        ? Object.freeze({ ...params.wire.profile })
        : undefined;
    const entry: PreparedCandidateEntry = Object.freeze({
      candidateId: params.candidateId,
      format: params.format,
      documentId: params.documentId,
      revision: params.revision,
      selection: params.selection,
      label: params.wire.label,
      commands,
      commandsJson: canonicalJson(commands),
      attachments: copiedAttachments,
      attachmentBytes,
      ...(profile !== undefined ? { profile } : {}),
      ...(params.wire.trackingAuthor !== undefined
        ? { trackingAuthor: params.wire.trackingAuthor }
        : {}),
      ...(params.wire.trackingDate !== undefined
        ? { trackingDate: params.wire.trackingDate }
        : {}),
    });
    while (
      this.entries.size > 0 &&
      (this.entries.size >= this.maxEntries ||
        this.totalAttachmentBytes + attachmentBytes > this.maxAttachmentBytes)
    ) {
      const oldest = this.entries.keys().next();
      if (oldest.done) break;
      this.deleteEntry(oldest.value);
    }
    this.entries.set(params.candidateId, entry);
    this.totalAttachmentBytes += attachmentBytes;
    return entry;
  }

  take(candidateId: string): PreparedCandidateEntry | undefined {
    return this.deleteEntry(candidateId);
  }

  prune(documentId: string, revision: number): void {
    for (const [id, entry] of this.entries) {
      if (entry.documentId !== documentId || entry.revision !== revision) {
        this.deleteEntry(id);
      }
    }
  }

  clear(): void {
    this.entries.clear();
    this.totalAttachmentBytes = 0;
  }
}
