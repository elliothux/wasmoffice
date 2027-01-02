// Minimal ambient Node declarations so this example typechecks cleanly in
// offline isolated consumer directories without installing @types/node.
interface ImportMeta {
  resolve(specifier: string): string;
}

declare const console: {
  log(...data: readonly unknown[]): void;
};

interface Buffer extends Uint8Array {
  writeUInt32LE(value: number, offset?: number): number;
  writeUInt16LE(value: number, offset?: number): number;
  copy(target: Uint8Array, targetStart?: number): number;
  subarray(start?: number, end?: number): Buffer;
  toString(encoding?: string): string;
}

declare const Buffer: {
  from(input: string | ArrayBufferView): Buffer;
  alloc(size: number): Buffer;
  concat(list: readonly Uint8Array[]): Buffer;
};

declare module "node:fs" {
  export function readFileSync(path: string): Buffer;
}

declare module "node:url" {
  export function fileURLToPath(url: string): string;
}
