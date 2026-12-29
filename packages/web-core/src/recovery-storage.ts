import type { RecoveryPoint } from "./protocol.js";
import type {
  FontPolicyControlRequest,
  FontSnapshotFaceRecord,
} from "@wasmoffice/wasm/abi/session";
import { DocumentError } from "@wasmoffice/wasm/abi/session";
import { sealCredentials } from "./recovery-credentials.js";
import type { RecoveryCheckpoint } from "./recovery-checkpoint.js";

export type RecoveryOperation = { operation: string };

export interface SavedFontCatalogRecord {
  readonly sourceKey: string;
  readonly kind: string;
  readonly trust?: string | undefined;
  readonly manifestJson: string;
}

export interface JournalEntry {
  before: RecoveryPoint;
  after: RecoveryPoint;
  clock: string;
  command: RecoveryOperation;
  fontSnapshotId?: string;
  bytes: number;
  digest: string;
}

export interface JournalHead {
  binding: string;
  origin: RecoveryPoint;
  tail: RecoveryPoint;
  pending: boolean;
  savedRevision: number;
  savedContentRevision: number;
  savedSequence: number;
  savedCopy?: { digest: string; revision: number };
  checkpoint?: {
    sequence: number;
    digest: string;
    encodedBytes: number;
    commandBytes: number;
  };
  fontCatalogs?: readonly SavedFontCatalogRecord[];
  fontPolicy?: FontPolicyControlRequest;
  fontSnapshots?: Readonly<Record<string, readonly FontSnapshotFaceRecord[]>>;
  sourceTime?: string;
  version: number;
  bytes: number;
}

export interface RecoveryCopy {
  readonly source: Blob;
  readonly name: string;
  readonly revision: number;
}

export async function readRecoveryCopy(
  head: unknown,
  body: unknown,
  binding: string,
): Promise<RecoveryCopy | undefined> {
  if (
    !head ||
    typeof head !== "object" ||
    !("binding" in head) ||
    head.binding !== binding ||
    !("savedCopy" in head)
  )
    return undefined;
  const saved = head.savedCopy;
  if (
    !saved ||
    typeof saved !== "object" ||
    !("digest" in saved) ||
    !("revision" in saved) ||
    typeof saved.revision !== "number" ||
    !body ||
    typeof body !== "object" ||
    !("source" in body) ||
    !(body.source instanceof Blob) ||
    !("name" in body) ||
    typeof body.name !== "string"
  )
    return undefined;
  const identity = { source: body.source, name: body.name };
  if ((await fingerprint(identity)).digest !== saved.digest) return undefined;
  return { ...identity, revision: saved.revision };
}

const storeName = "documents";
const entryName = "commands";
const chunkSize = 4 * 1024 * 1024;
export const journalBytes = 4 * 1024 * 1024 * 1024;
export const journalEntries = 16_384;

export function retainedJournalBytes(head: JournalHead): number {
  return head.checkpoint
    ? head.checkpoint.encodedBytes + head.bytes - head.checkpoint.commandBytes
    : head.bytes;
}

export function recoveryError(message: string): DocumentError {
  return new DocumentError("worker", message, "", -1);
}

export function validPoint(value: unknown): value is RecoveryPoint {
  return (
    !!value &&
    typeof value === "object" &&
    "sequence" in value &&
    Number.isSafeInteger(value.sequence) &&
    Number(value.sequence) >= 0 &&
    "revision" in value &&
    Number.isSafeInteger(value.revision) &&
    Number(value.revision) >= 0
  );
}

export function samePoint(left: RecoveryPoint, right: RecoveryPoint): boolean {
  return left.revision === right.revision && left.sequence === right.sequence;
}

async function hash(
  bytes: Uint8Array<ArrayBuffer> | ArrayBuffer,
): Promise<string> {
  const digest = new Uint8Array(await crypto.subtle.digest("SHA-256", bytes));
  return Array.from(digest, (byte) => byte.toString(16).padStart(2, "0")).join(
    "",
  );
}

export async function fingerprint(input: unknown, signal?: AbortSignal) {
  let bytes = 0;
  const encoder = new TextEncoder();
  async function encode(value: unknown, depth: number): Promise<unknown> {
    signal?.throwIfAborted();
    if (depth > 64)
      throw recoveryError("Recovery input exceeds its depth budget");
    if (value instanceof Blob || value instanceof Uint8Array) {
      const length = value instanceof Blob ? value.size : value.byteLength;
      bytes += length;
      const parts: string[] = [];
      for (let start = 0; start < length; start += chunkSize) {
        signal?.throwIfAborted();
        const slice =
          value instanceof Blob
            ? value.slice(start, start + chunkSize)
            : value.subarray(start, start + chunkSize);
        parts.push(
          await hash(
            slice instanceof Blob
              ? await slice.arrayBuffer()
              : new Uint8Array(slice),
          ),
        );
      }
      return value instanceof Blob
        ? [
            "blob",
            length,
            value.type,
            value instanceof File ? [value.name, value.lastModified] : null,
            parts,
          ]
        : ["bytes", length, parts];
    }
    if (typeof value === "string") {
      bytes += value.length * 2;
      return ["string", value];
    }
    if (
      value == null ||
      typeof value === "boolean" ||
      (typeof value === "number" && Number.isFinite(value))
    ) {
      bytes += 8;
      return [typeof value, value];
    }
    if (Array.isArray(value)) {
      const members: unknown[] = [];
      for (const item of value) members.push(await encode(item, depth + 1));
      return ["array", members];
    }
    if (
      typeof value === "object" &&
      (Object.getPrototypeOf(value) === Object.prototype ||
        Object.getPrototypeOf(value) === null)
    ) {
      const members: unknown[] = [];
      for (const key of Object.keys(value).sort()) {
        const member: unknown = Reflect.get(value, key);
        bytes += key.length * 2;
        members.push([key, await encode(member, depth + 1)]);
      }
      return ["object", members];
    }
    throw recoveryError(
      "The command contains an unsupported recovery resource",
    );
  }
  const encoded = await encode(input, 0);
  return { bytes, digest: await hash(encoder.encode(JSON.stringify(encoded))) };
}

function transactionEnd(
  tx: IDBTransaction,
  onAbort?: () => void,
): Promise<void> {
  return new Promise((resolve, reject) => {
    tx.oncomplete = () => resolve();
    tx.onabort = () => {
      onAbort?.();
      reject(recoveryError("Recovery storage transaction failed"));
    };
  });
}

function result<T>(request: IDBRequest<T>): Promise<T> {
  return new Promise((resolve, reject) => {
    request.onsuccess = () => resolve(request.result);
    request.onerror = () =>
      reject(recoveryError("Recovery storage read failed"));
  });
}

const maxFallbackBlobBytes = 64 * 1024 * 1024;

interface EncodedRecoveryBlob {
  readonly __wasmofficeRecoveryBlob: 1;
  readonly type: string;
  readonly bytes: Uint8Array;
  readonly fileName?: string;
  readonly lastModified?: number;
}

class FallbackBudgetExceeded extends Error {}

class JournalConflictError extends Error {}

const retryableBlobErrorNames = new Set([
  "UnknownError",
  "DataCloneError",
  "NotReadableError",
]);

function isRetryableBlobError(error: DOMException | null): boolean {
  return error !== null && retryableBlobErrorNames.has(error.name);
}

class BlobStorageRejectedError extends Error {}

function isPlainObject(value: object): boolean {
  const proto: unknown = Object.getPrototypeOf(value);
  return proto === Object.prototype || proto === null;
}

function isEncodedRecoveryBlob(value: unknown): value is EncodedRecoveryBlob {
  if (value === null || typeof value !== "object") return false;
  if (Reflect.get(value, "__wasmofficeRecoveryBlob") !== 1) return false;
  if (typeof Reflect.get(value, "type") !== "string") return false;
  if (!(Reflect.get(value, "bytes") instanceof Uint8Array)) return false;
  const fileName: unknown = Reflect.get(value, "fileName");
  if (fileName !== undefined && typeof fileName !== "string") return false;
  const lastModified: unknown = Reflect.get(value, "lastModified");
  if (
    lastModified !== undefined &&
    (typeof lastModified !== "number" || !Number.isFinite(lastModified))
  )
    return false;
  return true;
}

function containsBlob(value: unknown, depth = 0): boolean {
  if (depth > 64 || value === null || typeof value !== "object") return false;
  if (value instanceof Blob) return true;
  if (Array.isArray(value))
    return value.some((item) => containsBlob(item, depth + 1));
  if (!isPlainObject(value)) return false;
  for (const key of Object.keys(value)) {
    const member: unknown = Reflect.get(value, key);
    if (containsBlob(member, depth + 1)) return true;
  }
  return false;
}

async function encodeBlobs(
  value: unknown,
  budget: { remaining: number },
  depth = 0,
): Promise<unknown> {
  if (depth > 64) throw new FallbackBudgetExceeded();
  if (value === null || typeof value !== "object") return value;
  if (value instanceof Blob) {
    if (value.size > budget.remaining) throw new FallbackBudgetExceeded();
    budget.remaining -= value.size;
    const bytes = new Uint8Array(await value.arrayBuffer());
    return value instanceof File
      ? ({
          __wasmofficeRecoveryBlob: 1,
          type: value.type,
          bytes,
          fileName: value.name,
          lastModified: value.lastModified,
        } satisfies EncodedRecoveryBlob)
      : ({
          __wasmofficeRecoveryBlob: 1,
          type: value.type,
          bytes,
        } satisfies EncodedRecoveryBlob);
  }
  if (Array.isArray(value)) {
    const encoded: unknown[] = [];
    for (const item of value)
      encoded.push(await encodeBlobs(item, budget, depth + 1));
    return encoded;
  }
  if (!isPlainObject(value)) return value;
  const encoded: Record<string, unknown> = {};
  for (const key of Object.keys(value)) {
    const member: unknown = Reflect.get(value, key);
    Object.defineProperty(encoded, key, {
      value: await encodeBlobs(member, budget, depth + 1),
      enumerable: true,
      writable: true,
      configurable: true,
    });
  }
  return encoded;
}

function reviveBlobs(value: unknown, depth = 0): unknown {
  if (depth > 64 || value === null || typeof value !== "object") return value;
  if (isEncodedRecoveryBlob(value)) {
    const copy = value.bytes.slice();
    if (value.fileName !== undefined) {
      const options: FilePropertyBag =
        value.lastModified === undefined
          ? { type: value.type }
          : { type: value.type, lastModified: value.lastModified };
      return new File([copy], value.fileName, options);
    }
    return new Blob([copy], { type: value.type });
  }
  if (Array.isArray(value))
    return value.map((item) => reviveBlobs(item, depth + 1));
  if (!isPlainObject(value)) return value;
  const revived: Record<string, unknown> = {};
  for (const key of Object.keys(value)) {
    const member: unknown = Reflect.get(value, key);
    Object.defineProperty(revived, key, {
      value: reviveBlobs(member, depth + 1),
      enumerable: true,
      writable: true,
      configurable: true,
    });
  }
  return revived;
}

export class RecoveryStorage {
  private constructor(
    private readonly db: IDBDatabase,
    private readonly key: string,
  ) {}

  static async open(key: string): Promise<RecoveryStorage> {
    const request = indexedDB.open("wasmoffice-recovery", 1);
    request.onupgradeneeded = () => {
      request.result.createObjectStore(storeName);
      request.result.createObjectStore(entryName);
    };
    const db = await result(request);
    db.onversionchange = () => db.close();
    return new RecoveryStorage(db, key);
  }

  async read(): Promise<{
    head: unknown;
    entries: unknown[];
    copy: unknown;
    checkpoint: unknown;
  }> {
    const tx = this.db.transaction([storeName, entryName]);
    const [record, entries] = await Promise.all([
      result<unknown>(tx.objectStore(storeName).get(this.key)),
      result<unknown[]>(
        tx
          .objectStore(entryName)
          .getAll(
            IDBKeyRange.bound(
              [this.key, 0],
              [this.key, Number.MAX_SAFE_INTEGER],
            ),
            journalEntries + 1,
          ),
      ),
    ]);
    let head: unknown;
    let copy: unknown;
    let checkpoint: unknown;
    if (record !== undefined) {
      if (
        !record ||
        typeof record !== "object" ||
        !("head" in record) ||
        !("digest" in record) ||
        (await fingerprint(record.head)).digest !== record.digest
      )
        throw recoveryError("Recovery checkpoint failed integrity validation");
      head = record.head;
      if ("copy" in record) copy = record.copy;
      if ("checkpoint" in record) checkpoint = record.checkpoint;
    }
    return {
      head,
      entries: entries.map((entry) => reviveBlobs(entry)),
      copy: reviveBlobs(copy),
      checkpoint: reviveBlobs(checkpoint),
    };
  }

  private async commit(
    previous: JournalHead | undefined,
    next: JournalHead,
    priorDigest: string | undefined,
    digest: string,
    entries: readonly JournalEntry[],
    records: readonly unknown[],
    copy: unknown,
    checkpoint: unknown,
    durability: IDBTransactionDurability,
  ): Promise<void> {
    const tx = this.db.transaction([storeName, entryName], "readwrite", {
      durability,
    });
    let blobWriteFailed = false;
    const done = transactionEnd(tx, () => {
      if (isRetryableBlobError(tx.error)) blobWriteFailed = true;
    });
    const watchBlobWrite = (req: IDBRequest<IDBValidKey>) => {
      req.onerror = () => {
        if (isRetryableBlobError(req.error)) blobWriteFailed = true;
      };
    };
    const writeBlobRequest = (write: () => IDBRequest<IDBValidKey>) => {
      try {
        watchBlobWrite(write());
      } catch (err: unknown) {
        if (err instanceof DOMException && isRetryableBlobError(err))
          blobWriteFailed = true;
        throw err;
      }
    };
    const request = tx.objectStore(storeName).get(this.key);
    let conflict = false;
    request.onsuccess = () => {
      const current: unknown = request.result;
      if (
        previous === undefined
          ? current !== undefined
          : !current ||
            typeof current !== "object" ||
            !("version" in current) ||
            current.version !== previous.version ||
            !("digest" in current) ||
            current.digest !== priorDigest
      ) {
        conflict = true;
        tx.abort();
        return;
      }
      const body =
        copy ??
        (current && typeof current === "object" && "copy" in current
          ? current.copy
          : undefined);
      const history =
        checkpoint ??
        (current && typeof current === "object" && "checkpoint" in current
          ? current.checkpoint
          : undefined);
      try {
        writeBlobRequest(() =>
          tx.objectStore(storeName).put(
            {
              head: next,
              digest,
              version: next.version,
              copy: body,
              checkpoint: history,
            },
            this.key,
          ),
        );
        if (checkpoint && next.checkpoint)
          tx.objectStore(entryName).delete(
            IDBKeyRange.bound(
              [this.key, 0],
              [this.key, next.checkpoint.sequence],
            ),
          );
        for (const [index, entry] of entries.entries())
          writeBlobRequest(() =>
            tx
              .objectStore(entryName)
              .add(records[index], [this.key, entry.after.sequence]),
          );
      } catch {
        tx.abort();
      }
    };
    await done.catch((error: unknown) => {
      if (conflict)
        throw new JournalConflictError(
          "Another editor owns the recovery journal",
        );
      if (blobWriteFailed)
        throw new BlobStorageRejectedError(
          "Recovery storage transaction failed",
        );
      throw error;
    });
  }

  async update(
    previous: JournalHead | undefined,
    next: JournalHead,
    entries: readonly JournalEntry[] = [],
    copy?: Pick<RecoveryCopy, "source" | "name">,
    checkpoint?: RecoveryCheckpoint,
    durability: IDBTransactionDurability = "strict",
  ): Promise<void> {
    const records = await Promise.all(entries.map(sealCredentials));
    const digest = (await fingerprint(next)).digest;
    const priorDigest = previous
      ? (await fingerprint(previous)).digest
      : undefined;
    try {
      await this.commit(
        previous,
        next,
        priorDigest,
        digest,
        entries,
        records,
        copy,
        checkpoint,
        durability,
      );
    } catch (error: unknown) {
      if (error instanceof JournalConflictError)
        throw recoveryError(error.message);
      if (!(error instanceof BlobStorageRejectedError)) throw error;
      if (
        !containsBlob(copy) &&
        !containsBlob(checkpoint) &&
        !containsBlob(records)
      )
        throw recoveryError(error.message);
      const budget = { remaining: maxFallbackBlobBytes };
      let encodedCopy: unknown;
      let encodedCheckpoint: unknown;
      let encodedRecords: unknown;
      try {
        encodedCopy =
          copy === undefined ? undefined : await encodeBlobs(copy, budget);
        encodedCheckpoint =
          checkpoint === undefined
            ? undefined
            : await encodeBlobs(checkpoint, budget);
        encodedRecords = await encodeBlobs(records, budget);
      } catch (fallbackError: unknown) {
        if (fallbackError instanceof FallbackBudgetExceeded)
          throw recoveryError(error.message);
        throw fallbackError;
      }
      if (!Array.isArray(encodedRecords)) throw recoveryError(error.message);
      try {
        await this.commit(
          previous,
          next,
          priorDigest,
          digest,
          entries,
          encodedRecords,
          encodedCopy,
          encodedCheckpoint,
          durability,
        );
      } catch (retryError: unknown) {
        if (
          retryError instanceof JournalConflictError ||
          retryError instanceof BlobStorageRejectedError
        )
          throw recoveryError(retryError.message);
        throw retryError;
      }
    }
  }

  close(): void {
    this.db.close();
  }
}
