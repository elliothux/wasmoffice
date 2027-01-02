const u16 = (v: number): number[] => [(v >>> 8) & 0xff, v & 0xff];
const u32 = (v: number): number[] => [
  (v >>> 24) & 0xff,
  (v >>> 16) & 0xff,
  (v >>> 8) & 0xff,
  v & 0xff,
];

/**
 * Self-contained minimal proportional TrueType SFNT fallback used only when no
 * system TTF exists on the host machine. Includes valid cmap/glyf/head/hhea/hmtx/loca/maxp.
 */
export function makeFallbackSfnt(): Uint8Array {
  const codepoints: number[] = [];
  for (let cp = 0x20; cp <= 0x7e; cp += 1) codepoints.push(cp);
  const numGlyphs = codepoints.length + 1;

  const boxGlyph = new Uint8Array([
    0x00, 0x01, 0x00, 0x32, 0x00, 0x00, 0x01, 0xc2, 0x02, 0xbc, 0x00, 0x03,
    0x00, 0x00, 0x31, 0x11, 0x11, 0x11, 0x32, 0x01, 0x90, 0x00, 0x01, 0x90,
    0x00, 0x00, 0x02, 0xbc, 0x00, 0x02, 0xbc, 0x00,
  ]);
  const head = new Uint8Array(54);
  const headV = new DataView(head.buffer);
  headV.setUint32(0, 0x00010000, false);
  headV.setUint32(12, 0x5f0f3cf5, false);
  headV.setUint16(18, 1000, false);
  headV.setInt16(50, 1, false);

  const hhea = new Uint8Array(36);
  const hheaV = new DataView(hhea.buffer);
  hheaV.setUint32(0, 0x00010000, false);
  hheaV.setInt16(4, 800, false);
  hheaV.setInt16(6, -200, false);
  hheaV.setUint16(34, numGlyphs, false);

  const maxp = new Uint8Array(6);
  const maxpV = new DataView(maxp.buffer);
  maxpV.setUint32(0, 0x00005000, false);
  maxpV.setUint16(4, numGlyphs, false);

  const hmtx = new Uint8Array(numGlyphs * 4);
  const hmtxV = new DataView(hmtx.buffer);
  hmtxV.setUint16(0, 520, false);
  for (let i = 0; i < codepoints.length; i += 1) {
    const cp = codepoints[i] ?? 0x20;
    const width =
      cp === 0x20 || cp === 0x69 || cp === 0x6c || cp === 0x49
        ? 280
        : cp === 0x57 || cp === 0x4d
          ? 840
          : 560;
    hmtxV.setUint16((i + 1) * 4, width, false);
  }

  const loca = new Uint8Array((numGlyphs + 1) * 4);
  const locaV = new DataView(loca.buffer);
  const glyfChunks: Uint8Array[] = [boxGlyph];
  let glyfPos = boxGlyph.byteLength;
  locaV.setUint32(0, 0, false);
  for (let gid = 1; gid < numGlyphs; gid += 1) {
    locaV.setUint32(gid * 4, glyfPos, false);
    if (codepoints[gid - 1] !== 0x20) {
      glyfChunks.push(boxGlyph);
      glyfPos += boxGlyph.byteLength;
    }
  }
  locaV.setUint32(numGlyphs * 4, glyfPos, false);
  const glyf = new Uint8Array(glyfPos);
  let writeAt = 0;
  for (const chunk of glyfChunks) {
    glyf.set(chunk, writeAt);
    writeAt += chunk.byteLength;
  }

  const fmt4: number[] = [
    ...u16(4),
    ...u16(32),
    ...u16(0),
    ...u16(4),
    ...u16(4),
    ...u16(1),
    ...u16(0),
    ...u16(0x7e),
    ...u16(0xffff),
    ...u16(0),
    ...u16(0x20),
    ...u16(0xffff),
    ...u16((1 - 0x20) & 0xffff),
    ...u16(1),
    ...u16(0),
    ...u16(0),
  ];
  const cmap = new Uint8Array([
    ...u16(0),
    ...u16(1),
    ...u16(3),
    ...u16(1),
    ...u32(12),
    ...fmt4,
  ]);
  const tables: ReadonlyArray<readonly [string, Uint8Array]> = [
    ["cmap", cmap],
    ["glyf", glyf],
    ["head", head],
    ["hhea", hhea],
    ["hmtx", hmtx],
    ["loca", loca],
    ["maxp", maxp],
  ];
  const headerSize = 12 + tables.length * 16;
  let offset = headerSize;
  const header: number[] = [
    ...u32(0x00010000),
    ...u16(tables.length),
    ...u16(64),
    ...u16(2),
    ...u16(tables.length * 16 - 64),
  ];
  const chunks: Uint8Array[] = [];
  for (const [tag, body] of tables) {
    for (let i = 0; i < 4; i += 1) header.push(tag.charCodeAt(i));
    header.push(...u32(0), ...u32(offset), ...u32(body.byteLength));
    const padded = new Uint8Array((body.byteLength + 3) & ~3);
    padded.set(body);
    chunks.push(padded);
    offset += padded.byteLength;
  }
  const out = new Uint8Array(offset);
  out.set(header, 0);
  let cursor = headerSize;
  for (const chunk of chunks) {
    out.set(chunk, cursor);
    cursor += chunk.byteLength;
  }
  return out;
}
