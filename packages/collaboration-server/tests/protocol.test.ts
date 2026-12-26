import { describe, expect, test } from "bun:test";
import {
  CollaborationError,
  decodeFrame,
  encodeFrame,
  FLAG_HAS_EXTENSIONS,
  formatBigIntDecimal,
  MAX_PRESENCE_FRAME_BYTES,
  MessageType,
  parseBigIntDecimal,
  WOCB_HEADER_SIZE,
  WOCB_MAJOR_VERSION,
} from "../src/protocol.js";

describe("WOCB v1 protocol codec", () => {
  test("round-trips all 9 message types with canonical JSON and exact header", () => {
    const types = [
      MessageType.HELLO,
      MessageType.WELCOME,
      MessageType.SYNC,
      MessageType.TX,
      MessageType.ACK,
      MessageType.GAP,
      MessageType.REJECT,
      MessageType.PRESENCE,
      MessageType.CHUNK,
    ];
    for (const msgType of types) {
      const body =
        msgType === MessageType.PRESENCE
          ? new Uint8Array([1, 2])
          : new Uint8Array([9, 8, 7]);
      const encoded = encodeFrame({
        msgType,
        metadata: {
          z: "last",
          a: "first",
          seq: formatBigIntDecimal(9007199254740993n),
        },
        body,
      });
      expect(encoded[0]).toBe(0x57); // W
      expect(encoded[1]).toBe(0x4f); // O
      expect(encoded[2]).toBe(0x43); // C
      expect(encoded[3]).toBe(0x42); // B
      expect(encoded[4]).toBe(WOCB_MAJOR_VERSION);
      expect(encoded[5]).toBe(msgType);

      const decoded = decodeFrame(encoded);
      expect(decoded.version).toBe(1);
      expect(decoded.msgType).toBe(msgType);
      expect(decoded.flags).toBe(0);
      expect(decoded.extensions.length).toBe(0);
      expect(decoded.metadata).toEqual({
        a: "first",
        seq: "9007199254740993",
        z: "last",
      });
      expect(parseBigIntDecimal(decoded.metadata.seq, "seq")).toBe(
        9007199254740993n,
      );
      expect(Array.from(decoded.body)).toEqual(Array.from(body));

      // Verify canonical key ordering inside header bytes
      const view = new DataView(
        encoded.buffer,
        encoded.byteOffset,
        encoded.byteLength,
      );
      const headerLen = view.getUint32(8, true);
      const metaText = new TextDecoder().decode(
        encoded.subarray(WOCB_HEADER_SIZE, WOCB_HEADER_SIZE + headerLen),
      );
      expect(metaText).toBe(
        '{"a":"first","seq":"9007199254740993","z":"last"}',
      );
    }
  });

  test("round-trips optional TLV extensions and skips unknown tags by length", () => {
    const ext1 = new Uint8Array([0xde, 0xad, 0xbe, 0xef]);
    const ext2 = new Uint8Array([1, 2, 3, 4, 5]);
    const encoded = encodeFrame({
      msgType: MessageType.TX,
      flags: 0x0200, // extra optional flag bit
      metadata: { txId: "tx-1", generation: "1" },
      extensions: [
        { tag: 0x0042, data: ext1 },
        { tag: 0x9999, data: ext2 },
      ],
      body: new Uint8Array([0xaa, 0xbb]),
    });
    const decoded = decodeFrame(encoded);
    expect((decoded.flags & FLAG_HAS_EXTENSIONS) !== 0).toBe(true);
    expect((decoded.flags & 0x0200) !== 0).toBe(true);
    expect(decoded.extensions.length).toBe(2);
    expect(decoded.extensions[0]?.tag).toBe(0x0042);
    expect(Array.from(decoded.extensions[0]?.data ?? [])).toEqual(
      Array.from(ext1),
    );
    expect(decoded.extensions[1]?.tag).toBe(0x9999);
    expect(Array.from(decoded.extensions[1]?.data ?? [])).toEqual(
      Array.from(ext2),
    );
    expect(Array.from(decoded.body)).toEqual([0xaa, 0xbb]);
  });

  test("rejects wrong magic, wrong version, unknown msgType, and unknown required flags", () => {
    const valid = encodeFrame({
      msgType: MessageType.HELLO,
      metadata: { documentId: "d1" },
    });

    const badMagic = valid.slice();
    badMagic[0] = 0x00;
    expect(() => decodeFrame(badMagic)).toThrow(CollaborationError);

    const badVersion = valid.slice();
    badVersion[4] = 2;
    expect(() => decodeFrame(badVersion)).toThrow(CollaborationError);

    const badType = valid.slice();
    badType[5] = 99;
    expect(() => decodeFrame(badType)).toThrow(CollaborationError);

    const badReqFlag = valid.slice();
    badReqFlag[6] = 0x01; // bit 0 is required/must-understand
    expect(() => decodeFrame(badReqFlag)).toThrow(CollaborationError);
  });

  test("rejects truncated headers, overflow headerLen, and length mismatch", () => {
    const valid = encodeFrame({
      msgType: MessageType.ACK,
      metadata: { txId: "1" },
      body: new Uint8Array([1]),
    });
    expect(() => decodeFrame(valid.subarray(0, 10))).toThrow(
      CollaborationError,
    );
    expect(() => decodeFrame(valid.subarray(0, valid.byteLength - 1))).toThrow(
      CollaborationError,
    );

    const overflow = valid.slice();
    const view = new DataView(
      overflow.buffer,
      overflow.byteOffset,
      overflow.byteLength,
    );
    view.setUint32(8, 0xffff_ffff, true);
    expect(() => decodeFrame(overflow)).toThrow(CollaborationError);
  });

  test("enforces 4 KiB cap on PRESENCE frames", () => {
    const tooLarge = new Uint8Array(MAX_PRESENCE_FRAME_BYTES);
    expect(() =>
      encodeFrame({
        msgType: MessageType.PRESENCE,
        metadata: { peer: "p1" },
        body: tooLarge,
      }),
    ).toThrow(CollaborationError);
  });

  test("rejects non-canonical decimal bigint strings", () => {
    expect(() => parseBigIntDecimal("01", "seq")).toThrow(CollaborationError);
    expect(() => parseBigIntDecimal("-1", "seq")).toThrow(CollaborationError);
    expect(() => parseBigIntDecimal(123, "seq")).toThrow(CollaborationError);
    expect(parseBigIntDecimal("0", "seq")).toBe(0n);
    expect(parseBigIntDecimal("18446744073709551615", "seq")).toBe(
      0xffff_ffff_ffff_ffffn,
    );
    expect(() => parseBigIntDecimal("18446744073709551616", "seq")).toThrow(
      CollaborationError,
    );
  });
});
