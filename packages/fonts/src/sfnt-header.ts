import type { FileHandle } from "node:fs/promises";
import type {
  FontAxisRange,
  FontColorKind,
  FontFileFormat,
  FontGenericFamily,
} from "./types.js";

const MAX_TTC_FACES = 256;
const MAX_SFNT_TABLES = 512;
const MAX_NAME_RECORDS = 2048;
const MAX_NAME_BYTES = 1024;
const MAX_FVAR_AXES = 64;

const WIDTH_CLASS_STRETCH: Readonly<Record<number, number>> = {
  1: 50,
  2: 62.5,
  3: 75,
  4: 87.5,
  5: 100,
  6: 112.5,
  7: 125,
  8: 150,
  9: 200,
};

const WINDOWS_LCID_TO_BCP47: Readonly<Record<number, string>> = {
  0x0404: "zh-TW",
  0x0407: "de-DE",
  0x0409: "en-US",
  0x040c: "fr-FR",
  0x0410: "it-IT",
  0x0411: "ja-JP",
  0x0412: "ko-KR",
  0x0416: "pt-BR",
  0x0419: "ru-RU",
  0x0804: "zh-CN",
  0x0809: "en-GB",
  0x0c04: "zh-HK",
  0x0c0a: "es-ES",
};

interface TableRecord {
  readonly tag: string;
  readonly offset: number;
  readonly length: number;
}

export interface ParsedSfntFaceHeader {
  readonly faceIndex: number;
  readonly families: readonly string[];
  readonly localizedFamilies: Readonly<Record<string, string>>;
  readonly weight: number;
  readonly stretch: number;
  readonly italic: boolean;
  readonly axes?: Readonly<Record<string, FontAxisRange>> | undefined;
  readonly generic: FontGenericFamily;
  readonly colorKind: FontColorKind;
  readonly os2Version?: number | undefined;
  readonly fsTypeRaw?: number | undefined;
}

export interface ParsedSfntFileHeader {
  readonly format: Exclude<FontFileFormat, "woff2">;
  readonly faces: readonly ParsedSfntFaceHeader[];
}

async function readExactAt(
  handle: FileHandle,
  position: number,
  length: number,
  fileSize: number,
): Promise<Uint8Array | undefined> {
  if (
    position < 0 ||
    length < 0 ||
    position + length > fileSize ||
    length > 8 * 1024 * 1024
  ) {
    return undefined;
  }
  const buf = new Uint8Array(length);
  let filled = 0;
  while (filled < length) {
    const res = await handle.read(
      buf,
      filled,
      length - filled,
      position + filled,
    );
    if (res.bytesRead === 0) return undefined;
    filled += res.bytesRead;
  }
  return buf;
}

function readU16BE(buf: Uint8Array, offset: number): number {
  return ((buf[offset] ?? 0) << 8) | (buf[offset + 1] ?? 0);
}

function readU32BE(buf: Uint8Array, offset: number): number {
  return (
    (((buf[offset] ?? 0) << 24) |
      ((buf[offset + 1] ?? 0) << 16) |
      ((buf[offset + 2] ?? 0) << 8) |
      (buf[offset + 3] ?? 0)) >>>
    0
  );
}

function readI32BE(buf: Uint8Array, offset: number): number {
  return readU32BE(buf, offset) | 0;
}

function readTag(buf: Uint8Array, offset: number): string {
  return String.fromCharCode(
    buf[offset] ?? 0,
    buf[offset + 1] ?? 0,
    buf[offset + 2] ?? 0,
    buf[offset + 3] ?? 0,
  );
}

function decodeUtf16BE(bytes: Uint8Array): string {
  let out = "";
  for (let i = 0; i + 1 < bytes.byteLength; i += 2) {
    const u = ((bytes[i] ?? 0) << 8) | (bytes[i + 1] ?? 0);
    if (u >= 0xd800 && u <= 0xdbff && i + 3 < bytes.byteLength) {
      const low = ((bytes[i + 2] ?? 0) << 8) | (bytes[i + 3] ?? 0);
      if (low >= 0xdc00 && low <= 0xdfff) {
        const cp = 0x10000 + ((u - 0xd800) << 10) + (low - 0xdc00);
        out += String.fromCodePoint(cp);
        i += 2;
        continue;
      }
    }
    out += u >= 0xd800 && u <= 0xdfff ? "\uFFFD" : String.fromCharCode(u);
  }
  return out.trim();
}

function decodeMacRomanBasic(bytes: Uint8Array): string {
  let out = "";
  for (let i = 0; i < bytes.byteLength; i += 1) {
    out += String.fromCharCode(bytes[i] ?? 0);
  }
  return out.trim();
}

function pushUnique(list: string[], value: string): void {
  if (value.length > 0 && !list.includes(value)) list.push(value);
}

function inferGeneric(
  families: readonly string[],
  colorKind: FontColorKind,
  hasMath: boolean,
  isFixedPitch: boolean,
): FontGenericFamily {
  if (colorKind !== "none") return "emoji";
  if (hasMath) return "math";
  const joined = families.join(" ").toLowerCase();
  if (joined.includes("emoji")) return "emoji";
  if (joined.includes("math")) return "math";
  if (
    isFixedPitch ||
    joined.includes("mono") ||
    joined.includes("courier") ||
    joined.includes("consolas") ||
    joined.includes("menlo")
  ) {
    return "monospace";
  }
  if (
    joined.includes("cjk") ||
    joined.includes("pingfang") ||
    joined.includes("songti") ||
    joined.includes("heiti") ||
    joined.includes("hiragino") ||
    joined.includes("noto sans sc") ||
    joined.includes("microsoft yahei")
  ) {
    return "cjk";
  }
  if (
    joined.includes("sans") ||
    joined.includes("helvetica") ||
    joined.includes("arial") ||
    joined.includes("inter")
  ) {
    return "sans-serif";
  }
  if (
    joined.includes("serif") ||
    joined.includes("times") ||
    joined.includes("georgia") ||
    joined.includes("garamond")
  ) {
    return "serif";
  }
  return "unknown";
}

async function parseNameTable(
  handle: FileHandle,
  table: TableRecord,
  fileSize: number,
): Promise<{
  readonly families: string[];
  readonly localizedFamilies: Record<string, string>;
  readonly subfamilyLower: string;
}> {
  const buf = await readExactAt(handle, table.offset, table.length, fileSize);
  const localized: Record<string, string> = {};
  const typographic: string[] = [];
  const basic: string[] = [];
  let subfamilyLower = "";
  if (!buf || buf.byteLength < 6) {
    return { families: [], localizedFamilies: localized, subfamilyLower };
  }
  const count = Math.min(readU16BE(buf, 2), MAX_NAME_RECORDS);
  const stringOffset = readU16BE(buf, 4);
  if (stringOffset > buf.byteLength) {
    return { families: [], localizedFamilies: localized, subfamilyLower };
  }
  for (let i = 0; i < count; i += 1) {
    const rec = 6 + i * 12;
    if (rec + 12 > buf.byteLength) break;
    const platformId = readU16BE(buf, rec);
    const encodingId = readU16BE(buf, rec + 2);
    const languageId = readU16BE(buf, rec + 4);
    const nameId = readU16BE(buf, rec + 6);
    const strLen = readU16BE(buf, rec + 8);
    const strOff = readU16BE(buf, rec + 10);
    if (nameId !== 1 && nameId !== 2 && nameId !== 16 && nameId !== 17) {
      continue;
    }
    if (strLen === 0 || strLen > MAX_NAME_BYTES) continue;
    const start = stringOffset + strOff;
    const end = start + strLen;
    if (start < stringOffset || end > buf.byteLength) continue;
    const slice = buf.subarray(start, end);
    let value = "";
    if (platformId === 3 && (encodingId === 1 || encodingId === 10)) {
      value = decodeUtf16BE(slice);
    } else if (platformId === 1 && encodingId === 0) {
      value = decodeMacRomanBasic(slice);
    } else {
      continue;
    }
    if (value.length === 0) continue;
    if (nameId === 16) {
      pushUnique(typographic, value);
      if (platformId === 3) {
        const bcp47 = WINDOWS_LCID_TO_BCP47[languageId];
        if (bcp47 && !Object.hasOwn(localized, bcp47)) {
          localized[bcp47] = value;
        }
      }
    } else if (nameId === 1) {
      pushUnique(basic, value);
      if (platformId === 3) {
        const bcp47 = WINDOWS_LCID_TO_BCP47[languageId];
        if (bcp47 && !Object.hasOwn(localized, bcp47)) {
          localized[bcp47] = value;
        }
      }
    } else if (nameId === 2 || nameId === 17) {
      subfamilyLower += ` ${value.toLowerCase()}`;
    }
  }
  const families: string[] = [];
  for (const name of typographic) pushUnique(families, name);
  for (const name of basic) pushUnique(families, name);
  return { families, localizedFamilies: localized, subfamilyLower };
}

async function parseFvarTable(
  handle: FileHandle,
  table: TableRecord,
  fileSize: number,
): Promise<Record<string, FontAxisRange> | undefined> {
  if (table.length < 16) return undefined;
  const buf = await readExactAt(handle, table.offset, table.length, fileSize);
  if (!buf || buf.byteLength < 16) return undefined;
  const major = readU16BE(buf, 0);
  const minor = readU16BE(buf, 2);
  if (major !== 1 || minor !== 0) return undefined;
  const axesOffset = readU16BE(buf, 4);
  const axisCount = readU16BE(buf, 8);
  const axisSize = readU16BE(buf, 10);
  if (axisCount === 0 || axisCount > MAX_FVAR_AXES || axisSize < 20) {
    return undefined;
  }
  const axes: Record<string, FontAxisRange> = {};
  for (let i = 0; i < axisCount; i += 1) {
    const pos = axesOffset + i * axisSize;
    if (pos + 20 > buf.byteLength) return undefined;
    const tag = readTag(buf, pos);
    const min = readI32BE(buf, pos + 4) / 65536;
    const def = readI32BE(buf, pos + 8) / 65536;
    const max = readI32BE(buf, pos + 12) / 65536;
    if (
      Number.isFinite(min) &&
      Number.isFinite(def) &&
      Number.isFinite(max) &&
      min <= def &&
      def <= max
    ) {
      axes[tag] = [min, def, max];
    }
  }
  return Object.keys(axes).length > 0 ? axes : undefined;
}

/**
 * Parse minimal SFNT / OTF / TTC / OTC metadata from an open `FileHandle`
 * using positioned reads so large collections never load wholly into RAM.
 */
export async function inspectSfntHandle(
  handle: FileHandle,
  fileSize: number,
): Promise<ParsedSfntFileHeader | undefined> {
  if (fileSize < 12) return undefined;
  const header = await readExactAt(handle, 0, 12, fileSize);
  if (!header) return undefined;
  const magic = readU32BE(header, 0);
  let dirOffsets: number[] = [];
  let isCollection = false;

  if (magic === 0x74746366) {
    isCollection = true;
    const major = readU16BE(header, 4);
    if (major !== 1 && major !== 2) return undefined;
    const faceCount = readU32BE(header, 8);
    if (faceCount === 0 || faceCount > MAX_TTC_FACES) return undefined;
    const offBuf = await readExactAt(handle, 12, faceCount * 4, fileSize);
    if (!offBuf) return undefined;
    for (let i = 0; i < faceCount; i += 1) {
      dirOffsets.push(readU32BE(offBuf, i * 4));
    }
  } else if (
    magic === 0x00010000 ||
    magic === 0x74727565 ||
    magic === 0x4f54544f
  ) {
    dirOffsets = [0];
  } else {
    return undefined;
  }

  let hasCff = magic === 0x4f54544f;
  const faces: ParsedSfntFaceHeader[] = [];

  for (let faceIndex = 0; faceIndex < dirOffsets.length; faceIndex += 1) {
    const dirOffset = dirOffsets[faceIndex];
    if (dirOffset === undefined) break;
    const faceHdr = await readExactAt(handle, dirOffset, 12, fileSize);
    if (!faceHdr) return undefined;
    const scaler = readU32BE(faceHdr, 0);
    if (
      scaler !== 0x00010000 &&
      scaler !== 0x74727565 &&
      scaler !== 0x4f54544f
    ) {
      return undefined;
    }
    if (scaler === 0x4f54544f) hasCff = true;
    const numTables = readU16BE(faceHdr, 4);
    if (numTables > MAX_SFNT_TABLES) return undefined;
    const recordsBuf = await readExactAt(
      handle,
      dirOffset + 12,
      numTables * 16,
      fileSize,
    );
    if (!recordsBuf) return undefined;
    const byTag = new Map<string, TableRecord>();
    for (let i = 0; i < numTables; i += 1) {
      const pos = i * 16;
      const tag = readTag(recordsBuf, pos);
      // Table offsets in SFNT/TTC are ALWAYS relative to byte 0 of the file.
      const offset = readU32BE(recordsBuf, pos + 8);
      const length = readU32BE(recordsBuf, pos + 12);
      if (offset + length > fileSize) continue;
      byTag.set(tag, { tag, offset, length });
    }
    if (byTag.has("CFF ") || byTag.has("CFF2")) hasCff = true;

    let os2Version: number | undefined;
    let fsTypeRaw: number | undefined;
    let weight = 400;
    let stretch = 100;
    let fsSelection = 0;
    const os2 = byTag.get("OS/2");
    if (os2 && os2.length >= 10) {
      const os2Buf = await readExactAt(
        handle,
        os2.offset,
        Math.min(os2.length, 64),
        fileSize,
      );
      if (os2Buf && os2Buf.byteLength >= 10) {
        os2Version = readU16BE(os2Buf, 0);
        const w = readU16BE(os2Buf, 4);
        if (w >= 1 && w <= 1000) weight = w;
        const width = readU16BE(os2Buf, 6);
        stretch = WIDTH_CLASS_STRETCH[width] ?? 100;
        fsTypeRaw = readU16BE(os2Buf, 8);
        if (os2Buf.byteLength >= 64) {
          fsSelection = readU16BE(os2Buf, 62);
        }
      }
    }

    let isFixedPitch = false;
    const post = byTag.get("post");
    if (post && post.length >= 16) {
      const postBuf = await readExactAt(handle, post.offset, 16, fileSize);
      if (postBuf) {
        isFixedPitch = readU32BE(postBuf, 12) !== 0;
      }
    }

    let colorKind: FontColorKind = "none";
    const colr = byTag.get("COLR");
    if (colr && colr.length >= 2) {
      const colrBuf = await readExactAt(handle, colr.offset, 2, fileSize);
      if (colrBuf) {
        colorKind = readU16BE(colrBuf, 0) === 0 ? "colr-v0" : "colr-v1";
      }
    } else if (byTag.has("sbix")) {
      colorKind = "sbix";
    } else if (byTag.has("CBDT") && byTag.has("CBLC")) {
      colorKind = "cbdt";
    }

    const nameTable = byTag.get("name");
    const parsedName = nameTable
      ? await parseNameTable(handle, nameTable, fileSize)
      : { families: [], localizedFamilies: {}, subfamilyLower: "" };
    const fvarTable = byTag.get("fvar");
    const axes = fvarTable
      ? await parseFvarTable(handle, fvarTable, fileSize)
      : undefined;

    const families =
      parsedName.families.length > 0 ? parsedName.families : ["Unknown"];
    const italic =
      (fsSelection & 0x0001) !== 0 ||
      (fsSelection & 0x0200) !== 0 ||
      parsedName.subfamilyLower.includes("italic") ||
      parsedName.subfamilyLower.includes("oblique");

    faces.push({
      faceIndex,
      families,
      localizedFamilies: parsedName.localizedFamilies,
      weight,
      stretch,
      italic,
      ...(axes !== undefined ? { axes } : {}),
      generic: inferGeneric(
        families,
        colorKind,
        byTag.has("MATH"),
        isFixedPitch,
      ),
      colorKind,
      ...(os2Version !== undefined ? { os2Version } : {}),
      ...(fsTypeRaw !== undefined ? { fsTypeRaw } : {}),
    });
  }

  const format: Exclude<FontFileFormat, "woff2"> = isCollection
    ? hasCff
      ? "otc"
      : "ttc"
    : hasCff
      ? "otf"
      : "ttf";
  return { format, faces };
}
