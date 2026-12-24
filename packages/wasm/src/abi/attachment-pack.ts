export const maxPackedAttachments = 256;
export const maxPackedTotalBytes = 67_108_864;

const utf8Encoder = new TextEncoder();

function checkTotalBudget(total: number): void {
  if (
    !Number.isSafeInteger(total) ||
    total < 0 ||
    total > maxPackedTotalBytes
  ) {
    throw new RangeError(
      `Packed attachments exceed byte budget (${maxPackedTotalBytes})`,
    );
  }
}

/**
 * Encodes named binary attachments into `[u32le count][u32le nameLen, utf8 name, u32le dataLen, bytes]...`
 * matching `modules/bridge/src/common/attachment-pack.mbt`.
 */
export function packNamedAttachments(
  entries: Readonly<Record<string, Uint8Array>>,
  maxCount: number = maxPackedAttachments,
): Uint8Array {
  const names = Object.keys(entries).sort();
  if (names.length === 0) return new Uint8Array(0);
  if (names.length > maxCount || names.length > maxPackedAttachments) {
    throw new RangeError(
      `Packed attachment count (${names.length}) exceeds budget`,
    );
  }
  const encoded: { nameBytes: Uint8Array; data: Uint8Array }[] = [];
  let total = 4;
  for (const name of names) {
    const data = entries[name];
    if (!data) continue;
    const nameBytes = utf8Encoder.encode(name);
    if (nameBytes.byteLength < 1 || nameBytes.byteLength > 256) {
      throw new RangeError(`Invalid attachment name length for "${name}"`);
    }
    total += 4 + nameBytes.byteLength + 4 + data.byteLength;
    checkTotalBudget(total);
    encoded.push({ nameBytes, data });
  }
  const out = new Uint8Array(total);
  const view = new DataView(out.buffer, out.byteOffset, out.byteLength);
  view.setUint32(0, encoded.length, true);
  let cursor = 4;
  for (const { nameBytes, data } of encoded) {
    view.setUint32(cursor, nameBytes.byteLength, true);
    cursor += 4;
    out.set(nameBytes, cursor);
    cursor += nameBytes.byteLength;
    view.setUint32(cursor, data.byteLength, true);
    cursor += 4;
    out.set(data, cursor);
    cursor += data.byteLength;
  }
  return out;
}

/**
 * Encodes ordered binary attachments into `[u32le count][u32le dataLen, bytes]...`
 * matching `modules/bridge/src/common/attachment-pack.mbt`.
 */
export function packIndexedAttachments(
  items: readonly Uint8Array[],
  maxCount: number = maxPackedAttachments,
): Uint8Array {
  if (items.length === 0) return new Uint8Array(0);
  if (items.length > maxCount || items.length > maxPackedAttachments) {
    throw new RangeError(
      `Packed attachment count (${items.length}) exceeds budget`,
    );
  }
  let total = 4;
  for (const data of items) {
    total += 4 + data.byteLength;
    checkTotalBudget(total);
  }
  const out = new Uint8Array(total);
  const view = new DataView(out.buffer, out.byteOffset, out.byteLength);
  view.setUint32(0, items.length, true);
  let cursor = 4;
  for (const data of items) {
    view.setUint32(cursor, data.byteLength, true);
    cursor += 4;
    out.set(data, cursor);
    cursor += data.byteLength;
  }
  return out;
}
