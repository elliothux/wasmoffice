import { describe, expect, test } from "bun:test";
import { createServer } from "node:http";
import type { AddressInfo } from "node:net";
import { createConnection } from "node:net";
import { randomBytes } from "node:crypto";
import { createWebSocketServer } from "../src/ws-server.js";

function buildMaskedClientFrame(
  opcode: number,
  payload: Uint8Array,
  fin = true,
): Uint8Array {
  const mask = randomBytes(4);
  const len = payload.byteLength;
  const headerLen = len <= 125 ? 2 : len <= 0xffff ? 4 : 10;
  const out = new Uint8Array(headerLen + 4 + len);
  out[0] = (fin ? 0x80 : 0x00) | (opcode & 0x0f);
  if (len <= 125) {
    out[1] = 0x80 | len;
  } else if (len <= 0xffff) {
    out[1] = 0x80 | 126;
    out[2] = (len >>> 8) & 0xff;
    out[3] = len & 0xff;
  } else {
    out[1] = 0x80 | 127;
    const view = new DataView(out.buffer, out.byteOffset, out.byteLength);
    view.setBigUint64(2, BigInt(len), false);
  }
  out.set(mask, headerLen);
  for (let i = 0; i < len; i += 1) {
    out[headerLen + 4 + i] = (payload[i] ?? 0) ^ (mask[i & 3] ?? 0);
  }
  return out;
}

function createCloseCodeWaiter() {
  const closeCodes: number[] = [];
  const waiters = new Map<number, Array<() => void>>();
  return {
    closeCodes,
    record(code: number): void {
      closeCodes.push(code);
      const pending = waiters.get(code);
      if (pending) {
        waiters.delete(code);
        for (const resolve of pending) resolve();
      }
    },
    waitFor(code: number, timeoutMs = 5_000): Promise<void> {
      if (closeCodes.includes(code)) return Promise.resolve();
      return new Promise<void>((resolve, reject) => {
        const timer = setTimeout(() => {
          const list = waiters.get(code);
          if (list) {
            const idx = list.indexOf(onMatch);
            if (idx >= 0) list.splice(idx, 1);
            if (list.length === 0) waiters.delete(code);
          }
          reject(
            new Error(
              `Timed out waiting for WS close code ${code}; received [${closeCodes.join(", ")}]`,
            ),
          );
        }, timeoutMs);
        const onMatch = () => {
          clearTimeout(timer);
          resolve();
        };
        const existing = waiters.get(code);
        if (existing) existing.push(onMatch);
        else waiters.set(code, [onMatch]);
      });
    },
  };
}

describe("RFC 6455 WebSocket server", () => {
  test("rejects duplicate attach on the same path", async () => {
    const httpServer = createServer();
    const s1 = createWebSocketServer({ onConnection: () => {} });
    const s2 = createWebSocketServer({ onConnection: () => {} });
    s1.attach(httpServer, { path: "/collab" });
    expect(() => s2.attach(httpServer, { path: "/collab/" })).toThrow();
    await s1.close();
    await s2.close();
  });

  test("enforces origin validation hook", async () => {
    const ws = createWebSocketServer({
      validateOrigin: (origin) => origin === "https://allowed.example",
      onConnection: () => {},
    });
    const bound = await ws.listen(0, "127.0.0.1");
    try {
      const status = await new Promise<string>((resolve, reject) => {
        const socket = createConnection({
          host: "127.0.0.1",
          port: bound.port,
        });
        socket.on("error", reject);
        socket.once("data", (buf) => {
          resolve(buf.toString("utf8").split("\r\n")[0] ?? "");
          socket.destroy();
        });
        const key = randomBytes(16).toString("base64");
        socket.write(
          `GET /collab HTTP/1.1\r\nHost: 127.0.0.1:${bound.port}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: ${key}\r\nSec-WebSocket-Version: 13\r\nOrigin: https://evil.example\r\n\r\n`,
        );
      });
      expect(status).toContain("403");
    } finally {
      await ws.close();
    }
  });

  test("handles fragmented binary frames, ping/pong, and rejects unmasked client frames", async () => {
    const received: Uint8Array[] = [];
    const closeWaiter = createCloseCodeWaiter();
    const ws = createWebSocketServer({
      maxFrameBytes: 1024,
      onConnection: (conn) => {
        conn.onMessage((data, isBinary) => {
          if (isBinary) {
            received.push(data);
            conn.sendBinary(data);
          }
        });
        conn.onClose((code) => {
          closeWaiter.record(code);
        });
      },
    });
    const httpServer = createServer();
    ws.attach(httpServer, { path: "/ws" });
    await new Promise<void>((resolve) =>
      httpServer.listen(0, "127.0.0.1", resolve),
    );
    const port = (httpServer.address() as AddressInfo).port;

    try {
      // Fragmented frame + interleaved ping
      const reply = await new Promise<{ gotPong: boolean; echoed: Uint8Array }>(
        (resolve, reject) => {
          const socket = createConnection({ host: "127.0.0.1", port });
          let upgraded = false;
          let raw = Buffer.alloc(0);
          let gotPong = false;

          socket.on("error", reject);
          socket.on("data", (chunk: Buffer) => {
            raw = Buffer.concat([raw, chunk]);
            if (!upgraded) {
              const idx = raw.indexOf("\r\n\r\n");
              if (idx === -1) return;
              const head = raw.subarray(0, idx).toString("utf8");
              expect(head.startsWith("HTTP/1.1 101")).toBe(true);
              upgraded = true;
              raw = raw.subarray(idx + 4);
              // Send first fragment, interleaved ping, then final continuation fragment
              socket.write(
                buildMaskedClientFrame(
                  0x2,
                  new Uint8Array([10, 20, 30]),
                  false,
                ),
              );
              socket.write(
                buildMaskedClientFrame(0x9, new Uint8Array([7, 8]), true),
              );
              socket.write(
                buildMaskedClientFrame(0x0, new Uint8Array([40, 50]), true),
              );
            }

            while (raw.byteLength >= 2) {
              const opcode = (raw[0] ?? 0) & 0x0f;
              const len = (raw[1] ?? 0) & 0x7f;
              if (raw.byteLength < 2 + len) break;
              const payload = new Uint8Array(raw.subarray(2, 2 + len));
              raw = raw.subarray(2 + len);
              if (
                opcode === 0x0a &&
                payload.byteLength === 2 &&
                payload[0] === 7 &&
                payload[1] === 8
              ) {
                gotPong = true;
              } else if (opcode === 0x02) {
                socket.write(
                  buildMaskedClientFrame(
                    0x8,
                    new Uint8Array([0x03, 0xe8]),
                    true,
                  ),
                );
                socket.end();
                resolve({ gotPong, echoed: payload });
                return;
              }
            }
          });
          const key = randomBytes(16).toString("base64");
          socket.write(
            `GET /ws HTTP/1.1\r\nHost: 127.0.0.1:${port}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: ${key}\r\nSec-WebSocket-Version: 13\r\n\r\n`,
          );
        },
      );

      expect(reply.gotPong).toBe(true);
      expect(Array.from(reply.echoed)).toEqual([10, 20, 30, 40, 50]);
      expect(received.length).toBe(1);

      // Unmasked client frame must be rejected with close 1002
      await new Promise<void>((resolve, reject) => {
        const socket = createConnection({ host: "127.0.0.1", port });
        let upgraded = false;
        let raw = Buffer.alloc(0);
        socket.on("error", reject);
        socket.on("data", (chunk: Buffer) => {
          raw = Buffer.concat([raw, chunk]);
          if (!upgraded) {
            const idx = raw.indexOf("\r\n\r\n");
            if (idx === -1) return;
            upgraded = true;
            // Send unmasked binary frame (invalid per RFC 6455)
            socket.write(new Uint8Array([0x82, 0x02, 1, 2]));
            return;
          }
          socket.destroy();
          resolve();
        });
        socket.on("close", () => resolve());
        const key = randomBytes(16).toString("base64");
        socket.write(
          `GET /ws HTTP/1.1\r\nHost: 127.0.0.1:${port}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: ${key}\r\nSec-WebSocket-Version: 13\r\n\r\n`,
        );
      });
      await closeWaiter.waitFor(1002);
      expect(closeWaiter.closeCodes.includes(1002)).toBe(true);
    } finally {
      await ws.close();
      await new Promise<void>((resolve) => httpServer.close(() => resolve()));
    }
  });

  test("disconnects slow consumers cleanly when send queue exceeds limit", async () => {
    const closeWaiter = createCloseCodeWaiter();
    const ws = createWebSocketServer({
      maxFrameBytes: 4096,
      maxSendQueueBytes: 512,
      onConnection: (conn) => {
        conn.onClose((code) => closeWaiter.record(code));
        // Push more than maxSendQueueBytes synchronously in one tick.
        const chunk = new Uint8Array(400);
        conn.sendBinary(chunk);
        conn.sendBinary(chunk);
      },
    });
    const bound = await ws.listen(0, "127.0.0.1");
    try {
      const client = new WebSocket(bound.address);
      await new Promise<void>((resolve) => {
        client.addEventListener("close", () => resolve());
      });
      await closeWaiter.waitFor(1008);
      expect(closeWaiter.closeCodes.includes(1008)).toBe(true);
    } finally {
      await ws.close();
    }
  });
});
