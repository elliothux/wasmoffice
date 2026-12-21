import type { WasmExports } from "../loader.js";

const maxInputBytes = 256 * 1024 * 1024;

export const byteTransportExports = [
  "abi_new_bytes",
  "abi_write_bytes",
  "abi_read_bytes",
  "abi_byte_length",
  "abi_new_inputs",
  "abi_push_bytes",
] as const;

function byteFunction(
  exports: WasmExports,
  name: (typeof byteTransportExports)[number],
) {
  const fn = exports[name];
  if (typeof fn !== "function") throw new Error(`Missing ${name} export`);
  return fn;
}

/** Copy blocks between JavaScript and GC-owned byte arrays through one page. */
export class ByteTransport {
  private readonly staging: Uint8Array<ArrayBuffer>;
  private readonly allocate;
  private readonly write;
  private readonly read;
  private readonly byteLength;
  private readonly makeInputs;
  private readonly push;

  constructor(exports: WasmExports) {
    const memory = exports.abi_memory;
    if (!(memory instanceof WebAssembly.Memory))
      throw new Error("Missing Wasm byte memory");
    this.staging = new Uint8Array(memory.buffer, 0, 65536);
    this.allocate = byteFunction(exports, "abi_new_bytes");
    this.write = byteFunction(exports, "abi_write_bytes");
    this.read = byteFunction(exports, "abi_read_bytes");
    this.byteLength = byteFunction(exports, "abi_byte_length");
    this.makeInputs = byteFunction(exports, "abi_new_inputs");
    this.push = byteFunction(exports, "abi_push_bytes");
  }

  input(bytes: Uint8Array): unknown {
    const output: unknown = this.allocate(bytes.length);
    for (let offset = 0; offset < bytes.length; offset += this.staging.length) {
      const chunk = bytes.subarray(offset, offset + this.staging.length);
      this.staging.set(chunk);
      this.write(output, offset, chunk.length);
    }
    return output;
  }

  attachments(parts: readonly Uint8Array[]): unknown {
    const inputs: unknown = this.makeInputs();
    for (const bytes of parts) this.push(inputs, this.input(bytes));
    return inputs;
  }

  output(input: unknown): Uint8Array<ArrayBuffer> {
    if (typeof input !== "object" || input === null)
      throw new Error("Missing Wasm byte output");
    const length: unknown = this.byteLength(input);
    if (
      typeof length !== "number" ||
      !Number.isSafeInteger(length) ||
      length < 0
    )
      throw new Error("Invalid Wasm byte output length");
    const output = new Uint8Array(length);
    for (
      let offset = 0;
      offset < output.length;
      offset += this.staging.length
    ) {
      const count = Math.min(this.staging.length, output.length - offset);
      this.read(input, offset, count);
      output.set(this.staging.subarray(0, count), offset);
    }
    return output;
  }
}

export function attachmentBudget(length: number): boolean {
  return length <= maxInputBytes;
}

const base64Alphabet =
  "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

/** Encode the public PPTX media metadata on hosts without Uint8Array.toBase64. */
export function base64Output(bytes: Uint8Array): string {
  if ("toBase64" in bytes && typeof bytes.toBase64 === "function") {
    const output: unknown = bytes.toBase64();
    if (typeof output === "string") return output;
  }
  const chunks: string[] = [];
  for (let start = 0; start < bytes.length; start += 12288) {
    let output = "";
    const end = Math.min(start + 12288, bytes.length);
    for (let i = start; i < end; i += 3) {
      const a = bytes[i]!;
      const b = bytes[i + 1];
      const c = bytes[i + 2];
      output +=
        base64Alphabet[a >> 2]! +
        base64Alphabet[((a & 3) << 4) | ((b ?? 0) >> 4)]! +
        (b === undefined
          ? "="
          : base64Alphabet[((b & 15) << 2) | ((c ?? 0) >> 6)]!) +
        (c === undefined ? "=" : base64Alphabet[c & 63]!);
    }
    chunks.push(output);
  }
  return chunks.join("");
}
