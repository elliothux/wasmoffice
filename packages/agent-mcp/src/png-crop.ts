import { deflateSync, inflateSync } from "node:zlib";
import { AgentError } from "@wasmoffice/agent-core";

const PNG_SIGNATURE = Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]);

const CRC_TABLE: Uint32Array = (() => {
  const table = new Uint32Array(256);
  for (let n = 0; n < 256; n += 1) {
    let c = n;
    for (let k = 0; k < 8; k += 1) {
      c = (c & 1) !== 0 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
    }
    table[n] = c >>> 0;
  }
  return table;
})();

function crc32(data: Uint8Array): number {
  let c = 0xffffffff;
  for (let i = 0; i < data.length; i += 1) {
    const byte = data[i] ?? 0;
    const entry = CRC_TABLE[(c ^ byte) & 0xff] ?? 0;
    c = entry ^ (c >>> 8);
  }
  return (c ^ 0xffffffff) >>> 0;
}

function makeChunk(type: string, data: Uint8Array): Buffer {
  const typeBuf = Buffer.from(type, "ascii");
  const lenBuf = Buffer.alloc(4);
  lenBuf.writeUInt32BE(data.byteLength, 0);
  const crcInput = Buffer.concat([typeBuf, data]);
  const crcBuf = Buffer.alloc(4);
  crcBuf.writeUInt32BE(crc32(crcInput), 0);
  return Buffer.concat([lenBuf, typeBuf, data, crcBuf]);
}

function paethPredictor(a: number, b: number, c: number): number {
  const p = a + b - c;
  const pa = Math.abs(p - a);
  const pb = Math.abs(p - b);
  const pc = Math.abs(p - c);
  if (pa <= pb && pa <= pc) return a;
  if (pb <= pc) return b;
  return c;
}

interface DecodedPng {
  readonly width: number;
  readonly height: number;
  readonly rgba: Uint8Array;
}

function decodePngRgba(pngBytes: Uint8Array): DecodedPng {
  const buf = Buffer.from(
    pngBytes.buffer,
    pngBytes.byteOffset,
    pngBytes.byteLength,
  );
  if (buf.byteLength < 33 || !buf.subarray(0, 8).equals(PNG_SIGNATURE)) {
    throw new AgentError("TOOL_FAILED", "Invalid PNG signature during crop");
  }

  let offset = 8;
  let width = 0;
  let height = 0;
  let bitDepth = 0;
  let colorType = 0;
  let interlace = 0;
  const idatParts: Buffer[] = [];

  while (offset + 8 <= buf.byteLength) {
    const length = buf.readUInt32BE(offset);
    const type = buf.subarray(offset + 4, offset + 8).toString("ascii");
    const dataStart = offset + 8;
    const dataEnd = dataStart + length;
    if (dataEnd + 4 > buf.byteLength) {
      throw new AgentError("TOOL_FAILED", "Truncated PNG chunk during crop");
    }
    const data = buf.subarray(dataStart, dataEnd);
    offset = dataEnd + 4;

    if (type === "IHDR") {
      if (length !== 13) {
        throw new AgentError("TOOL_FAILED", "Invalid PNG IHDR chunk");
      }
      width = data.readUInt32BE(0);
      height = data.readUInt32BE(4);
      bitDepth = data[8] ?? 0;
      colorType = data[9] ?? 0;
      interlace = data[12] ?? 0;
    } else if (type === "IDAT") {
      idatParts.push(data);
    } else if (type === "IEND") {
      break;
    }
  }

  if (width === 0 || height === 0) {
    throw new AgentError("TOOL_FAILED", "PNG missing valid dimensions");
  }
  if (
    bitDepth !== 8 ||
    interlace !== 0 ||
    (colorType !== 6 && colorType !== 2)
  ) {
    throw new AgentError(
      "TOOL_FAILED",
      `Unsupported PNG format for crop (bitDepth=${bitDepth}, colorType=${colorType}, interlace=${interlace})`,
    );
  }

  const bpp = colorType === 6 ? 4 : 3;
  const rowBytes = width * bpp;
  const raw = inflateSync(Buffer.concat(idatParts));
  const expected = (rowBytes + 1) * height;
  if (raw.byteLength < expected) {
    throw new AgentError("TOOL_FAILED", "Decompressed PNG data is truncated");
  }

  const recon = new Uint8Array(rowBytes * height);
  for (let y = 0; y < height; y += 1) {
    const filter = raw[y * (rowBytes + 1)] ?? 0;
    const srcRow = y * (rowBytes + 1) + 1;
    const dstRow = y * rowBytes;
    const prevRow = (y - 1) * rowBytes;

    for (let x = 0; x < rowBytes; x += 1) {
      const val = raw[srcRow + x] ?? 0;
      const a = x >= bpp ? (recon[dstRow + x - bpp] ?? 0) : 0;
      const b = y > 0 ? (recon[prevRow + x] ?? 0) : 0;
      const c = y > 0 && x >= bpp ? (recon[prevRow + x - bpp] ?? 0) : 0;
      let decoded: number;
      if (filter === 0) {
        decoded = val;
      } else if (filter === 1) {
        decoded = (val + a) & 0xff;
      } else if (filter === 2) {
        decoded = (val + b) & 0xff;
      } else if (filter === 3) {
        decoded = (val + Math.floor((a + b) / 2)) & 0xff;
      } else if (filter === 4) {
        decoded = (val + paethPredictor(a, b, c)) & 0xff;
      } else {
        throw new AgentError(
          "TOOL_FAILED",
          `Unsupported PNG row filter: ${filter}`,
        );
      }
      recon[dstRow + x] = decoded;
    }
  }

  if (bpp === 4) {
    return { width, height, rgba: recon };
  }
  const rgba = new Uint8Array(width * height * 4);
  for (let i = 0, j = 0; i < recon.length; i += 3, j += 4) {
    rgba[j] = recon[i] ?? 0;
    rgba[j + 1] = recon[i + 1] ?? 0;
    rgba[j + 2] = recon[i + 2] ?? 0;
    rgba[j + 3] = 255;
  }
  return { width, height, rgba };
}

function encodePngRgba(
  width: number,
  height: number,
  rgba: Uint8Array,
): Uint8Array {
  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(width, 0);
  ihdr.writeUInt32BE(height, 4);
  ihdr[8] = 8; // bit depth
  ihdr[9] = 6; // color type RGBA
  ihdr[10] = 0; // compression
  ihdr[11] = 0; // filter
  ihdr[12] = 0; // interlace

  const rowBytes = width * 4;
  const raw = Buffer.alloc((rowBytes + 1) * height);
  for (let y = 0; y < height; y += 1) {
    const dst = y * (rowBytes + 1);
    raw[dst] = 0; // filter: None
    const srcStart = y * rowBytes;
    raw.set(rgba.subarray(srcStart, srcStart + rowBytes), dst + 1);
  }
  const idat = deflateSync(raw);
  return Buffer.concat([
    PNG_SIGNATURE,
    makeChunk("IHDR", ihdr),
    makeChunk("IDAT", idat),
    makeChunk("IEND", Buffer.alloc(0)),
  ]);
}

/**
 * Crop a non-interlaced 8-bit RGB/RGBA PNG to integer pixel bounds `[x, y, width, height]`.
 */
export function cropPngRgba(
  pngBytes: Uint8Array,
  rect: {
    readonly x: number;
    readonly y: number;
    readonly width: number;
    readonly height: number;
  },
): Uint8Array {
  const decoded = decodePngRgba(pngBytes);
  const left = Math.max(0, Math.min(decoded.width, Math.floor(rect.x)));
  const top = Math.max(0, Math.min(decoded.height, Math.floor(rect.y)));
  const right = Math.max(
    0,
    Math.min(decoded.width, Math.floor(rect.x + rect.width)),
  );
  const bottom = Math.max(
    0,
    Math.min(decoded.height, Math.floor(rect.y + rect.height)),
  );
  const outW = right - left;
  const outH = bottom - top;
  if (outW <= 0 || outH <= 0) {
    throw new AgentError(
      "INVALID_INPUT",
      "Crop rectangle lies outside PNG bounds",
    );
  }
  const cropped = new Uint8Array(outW * outH * 4);
  const srcStride = decoded.width * 4;
  const dstStride = outW * 4;
  for (let y = 0; y < outH; y += 1) {
    const srcOff = (top + y) * srcStride + left * 4;
    const dstOff = y * dstStride;
    cropped.set(decoded.rgba.subarray(srcOff, srcOff + dstStride), dstOff);
  }
  return encodePngRgba(outW, outH, cropped);
}
