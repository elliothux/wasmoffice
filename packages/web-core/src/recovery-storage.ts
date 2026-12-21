import type { RecoveryPoint } from "./protocol.js";
import { DocumentError } from "@wasmoffice/wasm/abi/session";
import { sealCredentials } from "./recovery-credentials.js";
import type { RecoveryCheckpoint } from "./recovery-checkpoint.js";

export type RecoveryOperation = { operation: string };

export interface JournalEntry {
  before: RecoveryPoint;
  after: RecoveryPoint;
  clock: string;
  command: RecoveryOperation;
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

function transactionEnd(tx: IDBTransaction): Promise<void> {
  return new Promise((resolve, reject) => {
    tx.oncomplete = () => resolve();
    tx.onabort = () =>
      reject(recoveryError("Recovery storage transaction failed"));
  });
}

function result<T>(request: IDBRequest<T>): Promise<T> {
  return new Promise((resolve, reject) => {
    request.onsuccess = () => resolve(request.result);
    request.onerror = () =>
      reject(recoveryError("Recovery storage read failed"));
  });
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
    return { head, entries, copy, checkpoint };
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
    const tx = this.db.transaction([storeName, entryName], "readwrite", {
      durability,
    });
    const done = transactionEnd(tx);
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
      tx.objectStore(storeName).put(
        {
          head: next,
          digest,
          version: next.version,
          copy: body,
          checkpoint: history,
        },
        this.key,
      );
      if (checkpoint && next.checkpoint)
        tx.objectStore(entryName).delete(
          IDBKeyRange.bound(
            [this.key, 0],
            [this.key, next.checkpoint.sequence],
          ),
        );
      for (const [index, entry] of entries.entries())
        tx.objectStore(entryName).add(records[index], [
          this.key,
          entry.after.sequence,
        ]);
    };
    await done.catch((error: unknown) => {
      throw conflict
        ? recoveryError("Another editor owns the recovery journal")
        : error;
    });
  }

  close(): void {
    this.db.close();
  }
}
