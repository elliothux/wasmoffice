import { sealCredentials } from "./recovery-credentials.js";
import {
  fingerprint,
  recoveryError,
  type JournalEntry,
} from "./recovery-storage.js";

export const checkpointInterval = 64;
const metadataLimit = 32 * 1024 * 1024;
type Resource = Blob | Uint8Array | ArrayBuffer | CryptoKey;

export interface RecoveryCheckpoint {
  readonly body: Blob;
  readonly resources: readonly Resource[];
}

export async function packCheckpoint(entries: readonly JournalEntry[]) {
  const resources: Resource[] = [];
  const identities = new Map<string, number>();
  const known = new WeakMap<Resource, number>();

  async function encode(value: unknown): Promise<unknown> {
    if (value === undefined) return ["undefined"];
    if (value === null || typeof value !== "object") return value;
    if (isResource(value)) {
      const existing = known.get(value);
      if (existing !== undefined) return ["resource", existing];
      const bytes =
        value instanceof ArrayBuffer ? new Uint8Array(value) : value;
      const identity =
        bytes instanceof CryptoKey
          ? undefined
          : (await fingerprint(bytes)).digest;
      const id =
        identity === undefined
          ? undefined
          : identities.get(`${value.constructor.name}:${identity}`);
      if (id !== undefined) return ["resource", id];
      const index = resources.push(value) - 1;
      if (identity !== undefined)
        identities.set(`${value.constructor.name}:${identity}`, index);
      known.set(value, index);
      return ["resource", index];
    }
    if (Array.isArray(value)) {
      const members: unknown[] = [];
      for (const member of value) members.push(await encode(member));
      return ["array", members];
    }
    const members = [];
    for (const key of Object.keys(value)) {
      const member: unknown = Reflect.get(value, key);
      members.push([key, await encode(member)]);
    }
    return ["object", members];
  }

  const encoder = new TextEncoder();
  const lines: Uint8Array<ArrayBuffer>[] = [];
  let length = 0;
  for (const entry of entries) {
    const line = encoder.encode(
      JSON.stringify(await encode(await sealCredentials(entry))) + "\n",
    );
    length += line.byteLength;
    if (length > metadataLimit) return undefined;
    lines.push(line);
  }
  const compressed = new Blob(lines)
    .stream()
    .pipeThrough(new CompressionStream("gzip"));
  const body = await new Response(compressed).blob();
  const digest = (await fingerprint(body)).digest;
  return {
    checkpoint: { body, resources },
    digest,
    bytes: body.size + resourceBytes(resources),
  };
}

export async function unpackCheckpoint(
  value: unknown,
  digest: string,
  count: number,
): Promise<{ entries: unknown[]; bytes: number }> {
  if (
    !value ||
    typeof value !== "object" ||
    !("body" in value) ||
    !(value.body instanceof Blob) ||
    value.body.size > metadataLimit ||
    !("resources" in value) ||
    !Array.isArray(value.resources) ||
    value.resources.length > 65_536 ||
    (await fingerprint(value.body)).digest !== digest
  )
    throw recoveryError("Recovery checkpoint failed integrity validation");
  const resources: unknown[] = value.resources;
  const used = new Set<number>();
  const reader = value.body
    .stream()
    .pipeThrough(new DecompressionStream("gzip"))
    .getReader();
  const decoder = new TextDecoder("utf-8", { fatal: true });
  const entries: unknown[] = [];
  let partial = "";
  let read = 0;
  try {
    for (;;) {
      const chunk = await reader.read();
      if (chunk.done) break;
      read += chunk.value.byteLength;
      if (read > metadataLimit)
        throw recoveryError("Expanded recovery checkpoint exceeds its budget");
      const lines = (
        partial + decoder.decode(chunk.value, { stream: true })
      ).split("\n");
      partial = lines.pop()!;
      for (const line of lines) {
        if (entries.length >= count)
          throw recoveryError("Recovery checkpoint contains extra records");
        const parsed: unknown = JSON.parse(line);
        entries.push(decode(parsed, resources, used));
      }
    }
  } finally {
    await reader.cancel().catch(() => {});
    reader.releaseLock();
  }
  if (
    partial + decoder.decode() ||
    entries.length !== count ||
    used.size !== resources.length
  )
    throw recoveryError("Recovery checkpoint is incomplete");
  return { entries, bytes: value.body.size + resourceBytes(resources) };
}

function resourceBytes(resources: readonly unknown[]): number {
  return resources.reduce<number>(
    (total, item) =>
      total +
      (item instanceof Blob
        ? item.size
        : item instanceof Uint8Array || item instanceof ArrayBuffer
          ? item.byteLength
          : 256),
    0,
  );
}

function isResource(value: unknown): value is Resource {
  return (
    value instanceof Blob ||
    value instanceof Uint8Array ||
    value instanceof ArrayBuffer ||
    value instanceof CryptoKey
  );
}

function decode(
  value: unknown,
  resources: unknown[],
  used: Set<number>,
  depth = 0,
): unknown {
  if (depth > 72)
    throw recoveryError("Recovery checkpoint nesting exceeds its budget");
  if (value === null || typeof value !== "object") return value;
  if (Array.isArray(value)) {
    const [type, data]: unknown[] = value;
    if (type === "undefined" && value.length === 1) return undefined;
    if (
      type === "resource" &&
      typeof data === "number" &&
      Number.isSafeInteger(data) &&
      data >= 0
    ) {
      const resource = resources[data];
      if (isResource(resource)) {
        used.add(data);
        return resource;
      }
    }
    if (type === "array" && Array.isArray(data))
      return data.map((item: unknown) =>
        decode(item, resources, used, depth + 1),
      );
    if (type === "object" && Array.isArray(data)) {
      const members: [string, unknown][] = [];
      const keys = new Set<string>();
      for (const pair of data) {
        if (
          !Array.isArray(pair) ||
          pair.length !== 2 ||
          typeof pair[0] !== "string" ||
          keys.has(pair[0])
        )
          throw recoveryError("Invalid recovery checkpoint field");
        keys.add(pair[0]);
        members.push([pair[0], decode(pair[1], resources, used, depth + 1)]);
      }
      return Object.fromEntries(members);
    }
  }
  throw recoveryError("Invalid recovery checkpoint value");
}
