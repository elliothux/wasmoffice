import { describe, expect, it } from "bun:test";
import {
  ChunkAssembler,
  CollaborationError,
  FLAG_HAS_EXTENSIONS,
  MessageType,
  WOCB_HEADER_SIZE,
  WOCB_MAJOR_VERSION,
  bytesToHex,
  canonicalJsonStringify,
  decodeFrame,
  encodeFrame,
  formatSeq,
  parseSeq,
  sha256Hex,
  splitIntoChunks,
} from "../src/index.js";

describe("digest", () => {
  it("matches FIPS 180-4 SHA-256 vectors", () => {
    expect(sha256Hex(new Uint8Array(0))).toBe(
      "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
    );
    expect(sha256Hex(new TextEncoder().encode("abc"))).toBe(
      "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
    );
    expect(
      sha256Hex(
        new TextEncoder().encode(
          "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq",
        ),
      ),
    ).toBe("248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1");
  });
});

describe("WOCB v1 protocol codec", () => {
  it("encodes and decodes exact 16-byte header for all 9 message types", () => {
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
      const body = new Uint8Array([1, 2, 3, msgType]);
      const frame = encodeFrame({
        msgType,
        metadata: {
          z: "last",
          a: "first",
          seq: formatSeq(12345678901234567890n),
        },
        body,
      });

      expect(frame[0]).toBe(0x57); // W
      expect(frame[1]).toBe(0x4f); // O
      expect(frame[2]).toBe(0x43); // C
      expect(frame[3]).toBe(0x42); // B
      expect(frame[4]).toBe(WOCB_MAJOR_VERSION);
      expect(frame[5]).toBe(msgType);

      const view = new DataView(
        frame.buffer,
        frame.byteOffset,
        frame.byteLength,
      );
      expect(view.getUint16(6, true)).toBe(0);
      const headerLen = view.getUint32(8, true);
      const bodyLen = view.getUint32(12, true);
      expect(bodyLen).toBe(body.byteLength);
      expect(frame.byteLength).toBe(WOCB_HEADER_SIZE + headerLen + bodyLen);

      const metaText = new TextDecoder().decode(
        frame.subarray(WOCB_HEADER_SIZE, WOCB_HEADER_SIZE + headerLen),
      );
      expect(metaText).toBe(
        '{"a":"first","seq":"12345678901234567890","z":"last"}',
      );

      const decoded = decodeFrame(frame);
      expect(decoded.majorVersion).toBe(1);
      expect(decoded.msgType).toBe(msgType);
      expect(decoded.flags).toBe(0);
      expect(decoded.body).toEqual(body);
      expect(decoded.extensions).toEqual([]);
      expect(parseSeq(decoded.metadata["seq"])).toBe(12345678901234567890n);
    }
  });

  it("canonicalizes nested JSON keys and omits undefined properties", () => {
    const out = canonicalJsonStringify({
      b: { d: 1, c: true, skip: undefined },
      a: [null, "ok", { y: 2, x: 1 }],
    });
    expect(out).toBe('{"a":[null,"ok",{"x":1,"y":2}],"b":{"c":true,"d":1}}');
  });

  it("validates lossless u64 decimal strings", () => {
    expect(formatSeq(0n)).toBe("0");
    expect(parseSeq("0")).toBe(0n);
    expect(formatSeq(18446744073709551615n)).toBe("18446744073709551615");
    expect(parseSeq("18446744073709551615")).toBe(18446744073709551615n);

    expect(() => formatSeq(-1n)).toThrow(CollaborationError);
    expect(() => formatSeq(18446744073709551616n)).toThrow(CollaborationError);
    expect(() => parseSeq("01")).toThrow(CollaborationError);
    expect(() => parseSeq(123)).toThrow(CollaborationError);
    expect(() => parseSeq("-5")).toThrow(CollaborationError);
    expect(() => parseSeq("18446744073709551616")).toThrow(CollaborationError);
  });

  it("round-trips optional TLV extensions and skips unknown optional tags strictly by len", () => {
    const ext1 = new Uint8Array([0xde, 0xad, 0xbe, 0xef]);
    const ext2 = new Uint8Array([1, 2, 3]);
    const encoded = encodeFrame({
      msgType: MessageType.TX,
      metadata: { txId: "r1:1", digest: "0".repeat(64) },
      extensions: [
        { tag: 0x1001, data: ext1 },
        { tag: 0xfffe, data: ext2 },
      ],
      body: new Uint8Array([9, 8, 7]),
    });

    const view = new DataView(
      encoded.buffer,
      encoded.byteOffset,
      encoded.byteLength,
    );
    expect(view.getUint16(6, true) & FLAG_HAS_EXTENSIONS).toBe(
      FLAG_HAS_EXTENSIONS,
    );

    const decoded = decodeFrame(encoded);
    expect(decoded.extensions.length).toBe(2);
    expect(decoded.extensions[0]?.tag).toBe(0x1001);
    expect(bytesToHex(decoded.extensions[0]!.data)).toBe("deadbeef");
    expect(decoded.extensions[1]?.tag).toBe(0xfffe);
    expect(decoded.extensions[1]?.data).toEqual(ext2);
    expect(decoded.body).toEqual(new Uint8Array([9, 8, 7]));
  });

  it("rejects truncated, wrong magic, wrong version, unknown required flag, length mismatch, and oversize frames", () => {
    const valid = encodeFrame({
      msgType: MessageType.ACK,
      metadata: { txId: "r1:1" },
    });

    expect(() => decodeFrame(valid.subarray(0, 10))).toThrow(
      CollaborationError,
    );

    const badMagic = valid.slice();
    badMagic[0] = 0x58;
    expect(() => decodeFrame(badMagic)).toThrow(CollaborationError);

    const badVer = valid.slice();
    badVer[4] = 2;
    expect(() => decodeFrame(badVer)).toThrow(CollaborationError);

    const badType = valid.slice();
    badType[5] = 99;
    expect(() => decodeFrame(badType)).toThrow(CollaborationError);

    const badReqFlag = valid.slice();
    badReqFlag[6] = 0x01;
    expect(() => decodeFrame(badReqFlag)).toThrow(CollaborationError);

    const badLen = valid.slice();
    new DataView(badLen.buffer).setUint32(12, 999, true);
    expect(() => decodeFrame(badLen)).toThrow(CollaborationError);

    // Optional unknown flag bit (bit 9) is allowed.
    const optFlag = valid.slice();
    optFlag[7] = 0x02;
    expect(decodeFrame(optFlag).flags).toBe(0x0200);

    // Extended TLV bounds overflow rejected.
    const withExt = encodeFrame({
      msgType: MessageType.SYNC,
      metadata: { generation: "g1" },
      extensions: [{ tag: 7, data: new Uint8Array([1, 2]) }],
    });
    const badTlv = withExt.slice();
    const metaLen = new DataView(badTlv.buffer).getUint32(
      WOCB_HEADER_SIZE,
      true,
    );
    const tlvLenOffset = WOCB_HEADER_SIZE + 4 + metaLen + 2 + 2;
    new DataView(badTlv.buffer).setUint32(tlvLenOffset, 50, true);
    expect(() => decodeFrame(badTlv)).toThrow(CollaborationError);

    // PRESENCE <= 4096 enforced.
    expect(() =>
      encodeFrame({
        msgType: MessageType.PRESENCE,
        metadata: { pad: "x".repeat(4100) },
      }),
    ).toThrow(CollaborationError);
    expect(() =>
      encodeFrame({
        msgType: MessageType.TX,
        metadata: { ok: true },
        body: new Uint8Array(1_048_577),
      }),
    ).toThrow(CollaborationError);
  });

  it("splits and reassembles CHUNK transfers out-of-order with SHA-256 verification", () => {
    const payload = new Uint8Array(10_000);
    for (let i = 0; i < payload.length; i += 1) {
      payload[i] = i % 251;
    }
    const chunks = splitIntoChunks({
      transferId: "t-1",
      generation: "g-1",
      payload,
      maxChunkPayloadBytes: 2_500,
    });
    expect(chunks.length).toBe(4);

    const assembler = new ChunkAssembler();
    // Deliver out of order with duplicate chunk 1.
    expect(assembler.add(decodeFrame(chunks[2]!))).toBeNull();
    expect(assembler.add(decodeFrame(chunks[1]!))).toBeNull();
    expect(assembler.add(decodeFrame(chunks[1]!))).toBeNull(); // duplicate ok
    expect(assembler.add(decodeFrame(chunks[0]!))).toBeNull();
    const done = assembler.add(decodeFrame(chunks[3]!));
    expect(done).not.toBeNull();
    expect(done!.payload).toEqual(payload);
    expect(done!.digest).toBe(sha256Hex(payload));

    // Tampered chunk fails digest check.
    const assemblerBad = new ChunkAssembler();
    expect(assemblerBad.add(decodeFrame(chunks[0]!))).toBeNull();
    expect(assemblerBad.add(decodeFrame(chunks[1]!))).toBeNull();
    expect(assemblerBad.add(decodeFrame(chunks[2]!))).toBeNull();
    const tampered = chunks[3]!.slice();
    tampered[tampered.length - 1] = (tampered[tampered.length - 1] ?? 0) ^ 0xff;
    expect(() => assemblerBad.add(decodeFrame(tampered))).toThrow(
      CollaborationError,
    );
  });
});
