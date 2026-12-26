import { DocumentError } from "@wasmoffice/wasm/abi/session";

export interface PngLimits {
  readonly maxPngBytes: number;
  readonly maxPngDim: number;
  readonly maxPixels: number;
}

const pngSignature = new Uint8Array([137, 80, 78, 71, 13, 10, 26, 10]);

const crcTable = (() => {
  const table = new Uint32Array(256);
  for (let i = 0; i < 256; i++) {
    let c = i;
    for (let j = 0; j < 8; j++)
      c = (c & 1) !== 0 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
    table[i] = c >>> 0;
  }
  return table;
})();

const pngError = (
  code: "invalid-image" | "limit-exceeded",
  message: string,
): DocumentError => new DocumentError(code, message, "", -1);

const readU32Be = (bytes: Uint8Array, offset: number): number =>
  ((bytes[offset]! << 24) |
    (bytes[offset + 1]! << 16) |
    (bytes[offset + 2]! << 8) |
    bytes[offset + 3]!) >>>
  0;

function writeU32Be(target: Uint8Array, offset: number, value: number): void {
  target[offset] = (value >>> 24) & 0xff;
  target[offset + 1] = (value >>> 16) & 0xff;
  target[offset + 2] = (value >>> 8) & 0xff;
  target[offset + 3] = value & 0xff;
}

export function validateFallbackPngWithLimits(
  bytes: Uint8Array,
  limits: PngLimits,
): {
  readonly width: number;
  readonly height: number;
} {
  if (bytes.byteLength < 45 || bytes.byteLength > limits.maxPngBytes) {
    throw pngError(
      "invalid-image",
      "Custom object fallback PNG exceeds byte bounds or is truncated",
    );
  }
  for (let i = 0; i < pngSignature.byteLength; i++) {
    if (bytes[i] !== pngSignature[i])
      throw pngError(
        "invalid-image",
        "Custom object fallback image must have a valid PNG signature",
      );
  }
  if (
    readU32Be(bytes, 8) !== 13 ||
    bytes[12] !== 73 ||
    bytes[13] !== 72 ||
    bytes[14] !== 68 ||
    bytes[15] !== 82
  ) {
    throw pngError(
      "invalid-image",
      "Custom object fallback PNG requires a valid IHDR chunk",
    );
  }
  const width = readU32Be(bytes, 16);
  const height = readU32Be(bytes, 20);
  if (
    width < 1 ||
    width > limits.maxPngDim ||
    height < 1 ||
    height > limits.maxPngDim ||
    width * height > limits.maxPixels
  ) {
    throw pngError(
      "limit-exceeded",
      "Custom object fallback PNG dimensions exceed pixel budget",
    );
  }
  return { width, height };
}

function crc32(bytes: Uint8Array): number {
  let c = 0xffffffff;
  for (let i = 0; i < bytes.byteLength; i++)
    c = crcTable[(c ^ bytes[i]!) & 0xff]! ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
}

function adler32(bytes: Uint8Array): number {
  let s1 = 1;
  let s2 = 0;
  for (let i = 0; i < bytes.byteLength; i++) {
    s1 = (s1 + bytes[i]!) % 65521;
    s2 = (s2 + s1) % 65521;
  }
  return ((s2 << 16) | s1) >>> 0;
}

function makePngChunk(type: string, data: Uint8Array): Uint8Array {
  const out = new Uint8Array(12 + data.byteLength);
  writeU32Be(out, 0, data.byteLength);
  for (let i = 0; i < 4; i++) out[4 + i] = type.charCodeAt(i);
  out.set(data, 8);
  writeU32Be(
    out,
    8 + data.byteLength,
    crc32(out.subarray(4, 8 + data.byteLength)),
  );
  return out;
}

function zlibStore(raw: Uint8Array): Uint8Array {
  const maxBlock = 65_535;
  const blockCount = Math.max(1, Math.ceil(raw.byteLength / maxBlock));
  const out = new Uint8Array(2 + blockCount * 5 + raw.byteLength + 4);
  out[0] = 0x78;
  out[1] = 0x01;
  let readPos = 0;
  let writePos = 2;
  for (let i = 0; i < blockCount; i++) {
    const len = Math.min(maxBlock, raw.byteLength - readPos);
    const nlen = ~len & 0xffff;
    out[writePos++] = i === blockCount - 1 ? 0x01 : 0x00;
    out[writePos++] = len & 0xff;
    out[writePos++] = (len >>> 8) & 0xff;
    out[writePos++] = nlen & 0xff;
    out[writePos++] = (nlen >>> 8) & 0xff;
    out.set(raw.subarray(readPos, readPos + len), writePos);
    readPos += len;
    writePos += len;
  }
  writeU32Be(out, writePos, adler32(raw));
  return out;
}

/** Pure TypeScript RGBA-to-PNG encoder using stored zlib blocks; works without Canvas or Node zlib. */
export function encodeRgbaToPngWithLimits(
  width: number,
  height: number,
  rgba: Uint8Array,
  limits: PngLimits,
): Uint8Array {
  if (
    !Number.isSafeInteger(width) ||
    !Number.isSafeInteger(height) ||
    width < 1 ||
    height < 1 ||
    width > limits.maxPngDim ||
    height > limits.maxPngDim ||
    width * height > limits.maxPixels
  ) {
    throw pngError(
      "limit-exceeded",
      "PNG dimensions exceed custom object pixel budget",
    );
  }
  const stride = width * 4;
  if (rgba.byteLength !== stride * height) {
    throw pngError(
      "invalid-image",
      "RGBA buffer length does not match width * height * 4",
    );
  }
  const raw = new Uint8Array((stride + 1) * height);
  for (let y = 0; y < height; y++) {
    const dst = y * (stride + 1);
    raw[dst] = 0;
    raw.set(rgba.subarray(y * stride, (y + 1) * stride), dst + 1);
  }
  const ihdr = new Uint8Array(13);
  writeU32Be(ihdr, 0, width);
  writeU32Be(ihdr, 4, height);
  ihdr[8] = 8;
  ihdr[9] = 6;
  const ihdrChunk = makePngChunk("IHDR", ihdr);
  const idatChunk = makePngChunk("IDAT", zlibStore(raw));
  const iendChunk = makePngChunk("IEND", new Uint8Array(0));
  const out = new Uint8Array(
    pngSignature.byteLength +
      ihdrChunk.byteLength +
      idatChunk.byteLength +
      iendChunk.byteLength,
  );
  let offset = 0;
  for (const part of [pngSignature, ihdrChunk, idatChunk, iendChunk]) {
    out.set(part, offset);
    offset += part.byteLength;
  }
  return out;
}
