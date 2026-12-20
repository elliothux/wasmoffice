const table = new Uint32Array(256);
for (let index = 0; index < 256; index += 1) {
  let value = index;
  for (let bit = 0; bit < 8; bit += 1)
    value = value & 1 ? 0xedb88320 ^ (value >>> 1) : value >>> 1;
  table[index] = value >>> 0;
}

/** Continue a ZIP CRC-32. `crc` is the running value before the final xor. */
export function crc32Update(crc: number, bytes: Uint8Array): number {
  let value = crc >>> 0;
  for (const byte of bytes)
    value = (table[(value ^ byte) & 0xff] ?? 0) ^ (value >>> 8);
  return value >>> 0;
}

/** CRC-32 of a file without reading it into one array. */
export async function crc32Blob(
  blob: Blob,
  signal?: AbortSignal,
): Promise<number> {
  let crc = 0xffffffff;
  const step = 8 * 1024 * 1024;
  for (let at = 0; at < blob.size; at += step) {
    signal?.throwIfAborted();
    const chunk = new Uint8Array(
      await blob.slice(at, Math.min(blob.size, at + step)).arrayBuffer(),
    );
    crc = crc32Update(crc, chunk);
  }
  return (crc ^ 0xffffffff) >>> 0;
}
