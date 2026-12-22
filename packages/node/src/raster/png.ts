import { deflateSync, inflateSync } from "node:zlib";
import type { WorkingSetLease, WorkingSetTracker } from "./budget.js";

export interface DecodedPng {
  readonly width: number;
  readonly height: number;
  readonly rgba: Uint8Array;
}

export interface EncodePngOptions {
  readonly checkCancelled?: (() => void) | undefined;
  readonly tracker?: WorkingSetTracker | undefined;
}

const PNG_SIG = [137, 80, 78, 71, 13, 10, 26, 10] as const;

const CRC_TABLE = (() => {
  const t = new Uint32Array(256);
  for (let n = 0; n < 256; n++) {
    let c = n;
    for (let k = 0; k < 8; k++)
      c = (c & 1) !== 0 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
    t[n] = c >>> 0;
  }
  return t;
})();

function crc32(bytes: Uint8Array, start = 0, end = bytes.length): number {
  let c = 0xffffffff;
  for (let i = start; i < end; i++)
    c = CRC_TABLE[(c ^ bytes[i]!) & 0xff]! ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
}

function writeChunk(
  out: Uint8Array,
  offset: number,
  type: string,
  data: Uint8Array,
): number {
  const view = new DataView(out.buffer, out.byteOffset, out.byteLength);
  view.setUint32(offset, data.byteLength, false);
  for (let i = 0; i < 4; i++) out[offset + 4 + i] = type.charCodeAt(i);
  out.set(data, offset + 8);
  view.setUint32(
    offset + 8 + data.byteLength,
    crc32(out, offset + 4, offset + 8 + data.byteLength),
    false,
  );
  return offset + 12 + data.byteLength;
}

function maxDeflateBytes(rawBytes: number): number {
  const overhead =
    Math.ceil(rawBytes / 4096) + Math.ceil(rawBytes / 16384) + 1024;
  if (rawBytes > Number.MAX_SAFE_INTEGER - overhead) {
    throw new RangeError(
      `PNG deflate reserve overflows safe integer for ${rawBytes} bytes`,
    );
  }
  return rawBytes + overhead;
}

/** Conservative pre-compression working-set reserve for encoding an RGBA PNG. */
export function estimatePngEncodeReserve(
  width: number,
  height: number,
): number {
  const rawStride = 1 + width * 4;
  const rawBytes = rawStride * height;
  if (!Number.isSafeInteger(rawBytes) || rawBytes <= 0) {
    throw new RangeError(
      `PNG scanline size overflows safe integer for ${width}x${height}`,
    );
  }
  const deflateReserve = maxDeflateBytes(rawBytes);
  if (rawBytes > Number.MAX_SAFE_INTEGER - deflateReserve) {
    throw new RangeError(
      `PNG working-set reserve overflows safe integer for ${width}x${height}`,
    );
  }
  const deflatePeak = rawBytes + deflateReserve;
  if (deflateReserve > Math.floor((Number.MAX_SAFE_INTEGER - 128) / 2)) {
    throw new RangeError(
      `PNG working-set reserve overflows safe integer for ${width}x${height}`,
    );
  }
  // Peak is max(raw + deflateReserve during deflateSync, idat + out during chunk write).
  return Math.max(deflatePeak, 2 * deflateReserve + 128);
}

/** Encode straight-alpha RGBA8888 pixels as a valid sRGB 8-bit RGBA PNG. */
export function encodePngRgba(
  width: number,
  height: number,
  rgba: Uint8Array,
  options?: EncodePngOptions,
): Uint8Array {
  options?.checkCancelled?.();
  if (!Number.isSafeInteger(width) || width <= 0 || width > 0x7fffffff) {
    throw new RangeError(`Invalid PNG width: ${width}`);
  }
  if (!Number.isSafeInteger(height) || height <= 0 || height > 0x7fffffff) {
    throw new RangeError(`Invalid PNG height: ${height}`);
  }
  const stride = width * 4;
  const expected = stride * height;
  if (!Number.isSafeInteger(expected) || rgba.byteLength !== expected) {
    throw new RangeError(
      `RGBA length ${rgba.byteLength} !== ${width}x${height}x4 (${expected})`,
    );
  }

  const ihdr = new Uint8Array(13);
  const ihdrView = new DataView(ihdr.buffer);
  ihdrView.setUint32(0, width, false);
  ihdrView.setUint32(4, height, false);
  ihdr[8] = 8; // bit depth 8
  ihdr[9] = 6; // color type RGBA

  const srgb = new Uint8Array([0]); // perceptual intent
  const rawStride = 1 + stride;
  const rawBytes = rawStride * height;
  if (!Number.isSafeInteger(rawBytes) || rawBytes <= 0) {
    throw new RangeError(
      `PNG scanline buffer size overflows safe integer for ${width}x${height}`,
    );
  }
  const deflateReserve = maxDeflateBytes(rawBytes);
  const tracker = options?.tracker;
  let rawLease = tracker?.reserve(rawBytes, "png-scanlines");
  let deflateBoundLease: WorkingSetLease | undefined;
  let idatLease: WorkingSetLease | undefined;
  let outLease: WorkingSetLease | undefined;
  try {
    let raw: Uint8Array | undefined = new Uint8Array(rawBytes);
    for (let y = 0; y < height; y++) {
      if ((y & 63) === 0) options?.checkCancelled?.();
      const src = y * stride;
      const dst = y * rawStride;
      raw[dst] = 1; // Sub filter
      for (let x = 0; x < 4 && x < stride; x++) {
        raw[dst + 1 + x] = rgba[src + x]!;
      }
      for (let x = 4; x < stride; x++) {
        raw[dst + 1 + x] = (rgba[src + x]! - rgba[src + x - 4]!) & 0xff;
      }
    }

    options?.checkCancelled?.();
    deflateBoundLease = tracker?.reserve(deflateReserve, "png-deflate");
    const deflated = deflateSync(raw);
    raw = undefined;
    rawLease?.release();
    rawLease = undefined;
    deflateBoundLease?.release();
    deflateBoundLease = undefined;
    options?.checkCancelled?.();
    const idat = new Uint8Array(
      deflated.buffer,
      deflated.byteOffset,
      deflated.byteLength,
    );
    idatLease = tracker?.reserve(idat.byteLength, "png-deflate");
    const empty = new Uint8Array(0);
    const outLength =
      PNG_SIG.length +
      12 +
      ihdr.byteLength +
      12 +
      srgb.byteLength +
      12 +
      idat.byteLength +
      12;
    outLease = tracker?.reserve(outLength, "png-output");
    const out = new Uint8Array(outLength);
    out.set(PNG_SIG, 0);
    let pos: number = PNG_SIG.length;
    pos = writeChunk(out, pos, "IHDR", ihdr);
    pos = writeChunk(out, pos, "sRGB", srgb);
    pos = writeChunk(out, pos, "IDAT", idat);
    writeChunk(out, pos, "IEND", empty);
    return out;
  } finally {
    outLease?.release();
    idatLease?.release();
    deflateBoundLease?.release();
    rawLease?.release();
  }
}

function paeth(a: number, b: number, c: number): number {
  const p = a + b - c;
  const pa = Math.abs(p - a),
    pb = Math.abs(p - b),
    pc = Math.abs(p - c);
  return pa <= pb && pa <= pc ? a : pb <= pc ? b : c;
}

function unfilterPass(
  src: Uint8Array,
  srcOffset: number,
  passHeight: number,
  bpp: number,
  scanlineBytes: number,
): { raw: Uint8Array; nextOffset: number } {
  const raw = new Uint8Array(passHeight * scanlineBytes);
  let pos = srcOffset;
  for (let y = 0; y < passHeight; y++) {
    if (pos >= src.byteLength)
      throw new Error("Truncated PNG scanline filter byte");
    const filter = src[pos++]!;
    if (pos + scanlineBytes > src.byteLength)
      throw new Error("Truncated PNG scanline data");
    const row = y * scanlineBytes;
    const prev = (y - 1) * scanlineBytes;
    for (let x = 0; x < scanlineBytes; x++) {
      const val = src[pos++]!;
      const a = x >= bpp ? raw[row + x - bpp]! : 0;
      const b = y > 0 ? raw[prev + x]! : 0;
      const c = y > 0 && x >= bpp ? raw[prev + x - bpp]! : 0;
      let recon: number;
      if (filter === 0) recon = val;
      else if (filter === 1) recon = val + a;
      else if (filter === 2) recon = val + b;
      else if (filter === 3) recon = val + ((a + b) >> 1);
      else if (filter === 4) recon = val + paeth(a, b, c);
      else throw new Error(`Unsupported PNG filter: ${filter}`);
      raw[row + x] = recon & 0xff;
    }
  }
  return { raw, nextOffset: pos };
}

function sampleAt(
  row: Uint8Array,
  rowOffset: number,
  px: number,
  ch: number,
  channels: number,
  depth: number,
): number {
  const idx = px * channels + ch;
  if (depth === 8) return row[rowOffset + idx]!;
  if (depth === 16) return row[rowOffset + idx * 2]!;
  const perByte = 8 / depth;
  const shift = 8 - depth * (1 + (idx % perByte));
  return (
    (row[rowOffset + Math.floor(idx / perByte)]! >> shift) & ((1 << depth) - 1)
  );
}

function decodePass(
  raw: Uint8Array,
  rgba: Uint8Array,
  fullWidth: number,
  passW: number,
  passH: number,
  sx: number,
  stepX: number,
  sy: number,
  stepY: number,
  colorType: number,
  depth: number,
  scanlineBytes: number,
  palette: Uint8Array | undefined,
  trns: Uint8Array | undefined,
): void {
  const channels =
    colorType === 0 || colorType === 3
      ? 1
      : colorType === 2
        ? 3
        : colorType === 4
          ? 2
          : 4;
  const trnsGray =
    trns && trns.byteLength >= 2 && colorType === 0
      ? (trns[0]! << 8) | trns[1]!
      : -1;
  const trnsRgb =
    trns && trns.byteLength >= 6 && colorType === 2
      ? ([
          depth === 16 ? (trns[0]! << 8) | trns[1]! : trns[1]!,
          depth === 16 ? (trns[2]! << 8) | trns[3]! : trns[3]!,
          depth === 16 ? (trns[4]! << 8) | trns[5]! : trns[5]!,
        ] as const)
      : undefined;
  const grayMax = (1 << depth) - 1;

  for (let py = 0; py < passH; py++) {
    const rOff = py * scanlineBytes;
    const dy = sy + py * stepY;
    for (let px = 0; px < passW; px++) {
      const out = (dy * fullWidth + sx + px * stepX) * 4;
      if (colorType === 0) {
        const s = sampleAt(raw, rOff, px, 0, channels, depth);
        const v =
          depth === 8 || depth === 16 ? s : Math.round((s * 255) / grayMax);
        const raw16 =
          depth === 16
            ? (raw[rOff + px * 2]! << 8) | raw[rOff + px * 2 + 1]!
            : s;
        rgba[out] = rgba[out + 1] = rgba[out + 2] = v;
        rgba[out + 3] =
          trnsGray >= 0 &&
          raw16 === (depth === 16 ? trnsGray : trnsGray & grayMax)
            ? 0
            : 255;
      } else if (colorType === 2) {
        const r = sampleAt(raw, rOff, px, 0, channels, depth);
        const g = sampleAt(raw, rOff, px, 1, channels, depth);
        const b = sampleAt(raw, rOff, px, 2, channels, depth);
        const rawR =
          depth === 16
            ? (raw[rOff + px * 6]! << 8) | raw[rOff + px * 6 + 1]!
            : r;
        const rawG =
          depth === 16
            ? (raw[rOff + px * 6 + 2]! << 8) | raw[rOff + px * 6 + 3]!
            : g;
        const rawB =
          depth === 16
            ? (raw[rOff + px * 6 + 4]! << 8) | raw[rOff + px * 6 + 5]!
            : b;
        rgba[out] = r;
        rgba[out + 1] = g;
        rgba[out + 2] = b;
        rgba[out + 3] =
          trnsRgb &&
          rawR === trnsRgb[0] &&
          rawG === trnsRgb[1] &&
          rawB === trnsRgb[2]
            ? 0
            : 255;
      } else if (colorType === 3) {
        if (!palette) throw new Error("PNG palette missing PLTE chunk");
        const idx = sampleAt(raw, rOff, px, 0, channels, depth);
        if (idx * 3 + 2 >= palette.byteLength)
          throw new Error(`PNG palette index out of range: ${idx}`);
        rgba[out] = palette[idx * 3]!;
        rgba[out + 1] = palette[idx * 3 + 1]!;
        rgba[out + 2] = palette[idx * 3 + 2]!;
        rgba[out + 3] = trns && idx < trns.byteLength ? trns[idx]! : 255;
      } else if (colorType === 4) {
        const v = sampleAt(raw, rOff, px, 0, channels, depth);
        rgba[out] = rgba[out + 1] = rgba[out + 2] = v;
        rgba[out + 3] = sampleAt(raw, rOff, px, 1, channels, depth);
      } else {
        rgba[out] = sampleAt(raw, rOff, px, 0, channels, depth);
        rgba[out + 1] = sampleAt(raw, rOff, px, 1, channels, depth);
        rgba[out + 2] = sampleAt(raw, rOff, px, 2, channels, depth);
        rgba[out + 3] = sampleAt(raw, rOff, px, 3, channels, depth);
      }
    }
  }
}

const ADAM7 = [
  [0, 8, 0, 8],
  [4, 8, 0, 8],
  [0, 4, 4, 8],
  [2, 4, 0, 4],
  [0, 2, 2, 4],
  [1, 2, 0, 2],
  [0, 1, 1, 2],
] as const;

/** Decode a PNG buffer (RGB, RGBA, Grayscale, GrayAlpha, or Palette) into straight RGBA8888. */
export function decodePngRgba(png: Uint8Array): DecodedPng {
  if (png.byteLength < 8) throw new Error("Invalid PNG: too short");
  for (let i = 0; i < PNG_SIG.length; i++) {
    if (png[i] !== PNG_SIG[i]) throw new Error("Invalid PNG signature");
  }
  const view = new DataView(png.buffer, png.byteOffset, png.byteLength);
  let offset = 8,
    width = 0,
    height = 0,
    bitDepth = 0,
    colorType = 0,
    interlace = 0;
  let seenIhdr = false,
    seenIend = false;
  let palette: Uint8Array | undefined, trns: Uint8Array | undefined;
  const idatChunks: Uint8Array[] = [];

  while (offset < png.byteLength) {
    if (offset + 12 > png.byteLength) throw new Error("Truncated PNG chunk");
    const length = view.getUint32(offset, false);
    if (length > 0x7fffffff || offset + 12 + length > png.byteLength)
      throw new Error("Invalid PNG chunk length");
    const type = String.fromCharCode(
      png[offset + 4]!,
      png[offset + 5]!,
      png[offset + 6]!,
      png[offset + 7]!,
    );
    const dataEnd = offset + 8 + length;
    if (crc32(png, offset + 4, dataEnd) !== view.getUint32(dataEnd, false)) {
      throw new Error(`Invalid PNG CRC32 in ${type}`);
    }
    const chunk = png.subarray(offset + 8, dataEnd);
    offset = dataEnd + 4;
    if (!seenIhdr) {
      if (type !== "IHDR" || length !== 13)
        throw new Error("PNG missing valid IHDR");
      const iv = new DataView(chunk.buffer, chunk.byteOffset, 13);
      width = iv.getUint32(0, false);
      height = iv.getUint32(4, false);
      bitDepth = chunk[8]!;
      colorType = chunk[9]!;
      interlace = chunk[12]!;
      if (
        !width ||
        !height ||
        chunk[10] !== 0 ||
        chunk[11] !== 0 ||
        (interlace !== 0 && interlace !== 1)
      ) {
        throw new Error("Unsupported PNG IHDR header");
      }
      seenIhdr = true;
    } else if (type === "PLTE") {
      if (length === 0 || length % 3 !== 0) throw new Error("Invalid PNG PLTE");
      palette = chunk;
    } else if (type === "tRNS") trns = chunk;
    else if (type === "IDAT") idatChunks.push(chunk);
    else if (type === "IEND") {
      seenIend = true;
      break;
    }
  }

  if (!seenIhdr || !seenIend || idatChunks.length === 0)
    throw new Error("Incomplete PNG stream");
  const channels = ({ 0: 1, 2: 3, 3: 1, 4: 2, 6: 4 } as Record<number, number>)[
    colorType
  ];
  if (channels === undefined)
    throw new Error(`Unsupported PNG color type: ${colorType}`);
  const validDepths =
    colorType === 0
      ? [1, 2, 4, 8, 16]
      : colorType === 3
        ? [1, 2, 4, 8]
        : [8, 16];
  if (!validDepths.includes(bitDepth))
    throw new Error(`Unsupported PNG bit depth ${bitDepth}`);

  const totalIdat = idatChunks.reduce((acc, c) => acc + c.byteLength, 0);
  const compressed = new Uint8Array(totalIdat);
  for (let i = 0, p = 0; i < idatChunks.length; i++) {
    compressed.set(idatChunks[i]!, p);
    p += idatChunks[i]!.byteLength;
  }
  const inf = inflateSync(compressed);
  const rawStream = new Uint8Array(inf.buffer, inf.byteOffset, inf.byteLength);
  const bpp = Math.max(1, Math.ceil((channels * bitDepth) / 8));
  const rgba = new Uint8Array(width * height * 4);

  if (interlace === 0) {
    const scanBytes = Math.ceil((width * channels * bitDepth) / 8);
    const pass = unfilterPass(rawStream, 0, height, bpp, scanBytes);
    if (pass.nextOffset !== rawStream.byteLength)
      throw new Error("Trailing bytes in PNG IDAT");
    decodePass(
      pass.raw,
      rgba,
      width,
      width,
      height,
      0,
      1,
      0,
      1,
      colorType,
      bitDepth,
      scanBytes,
      palette,
      trns,
    );
  } else {
    let pos = 0;
    for (const [sx, stepX, sy, stepY] of ADAM7) {
      if (sx >= width || sy >= height) continue;
      const pw = Math.ceil((width - sx) / stepX);
      const ph = Math.ceil((height - sy) / stepY);
      if (pw <= 0 || ph <= 0) continue;
      const scanBytes = Math.ceil((pw * channels * bitDepth) / 8);
      const pass = unfilterPass(rawStream, pos, ph, bpp, scanBytes);
      pos = pass.nextOffset;
      decodePass(
        pass.raw,
        rgba,
        width,
        pw,
        ph,
        sx,
        stepX,
        sy,
        stepY,
        colorType,
        bitDepth,
        scanBytes,
        palette,
        trns,
      );
    }
    if (pos !== rawStream.byteLength)
      throw new Error("Trailing bytes in interlaced PNG IDAT");
  }
  return { width, height, rgba };
}
