import { createHash, randomBytes } from "node:crypto";
import { createServer } from "node:http";
import type {
  IncomingMessage,
  Server as HttpServer,
  ServerResponse,
} from "node:http";
import type { AddressInfo, Socket } from "node:net";
import {
  CollaborationError,
  DEFAULT_MAX_FRAME_BYTES,
  DEFAULT_MAX_PENDING_BYTES,
} from "./protocol.js";

const WS_GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11";
const MAX_CONTROL_FRAME_BYTES = 125;
const WS_KEY_PATTERN = /^[A-Za-z0-9+/]{22}==$/;

const OPCODE_CONTINUATION = 0x0;
const OPCODE_TEXT = 0x1;
const OPCODE_BINARY = 0x2;
const OPCODE_CLOSE = 0x8;
const OPCODE_PING = 0x9;
const OPCODE_PONG = 0xa;

const utf8FatalDecoder = new TextDecoder("utf-8", { fatal: true });
const attachedPathsByServer = new WeakMap<HttpServer, Set<string>>();

export interface WebSocketConnection {
  readonly id: string;
  readonly request: IncomingMessage;
  readonly url: URL;
  readonly origin: string | undefined;
  readonly isClosed: boolean;
  readonly queuedBytes: number;
  sendBinary(data: Uint8Array): boolean;
  sendBinaryFlushed(data: Uint8Array): Promise<boolean>;
  sendText(text: string): boolean;
  ping(payload?: Uint8Array): boolean;
  close(code?: number, reason?: string): void;
  onMessage(
    handler: (data: Uint8Array, isBinary: boolean) => void | Promise<void>,
  ): () => void;
  onClose(handler: (code: number, reason: string) => void): () => void;
  onPong(handler: (payload: Uint8Array) => void): () => void;
  onError(handler: (error: Error) => void): () => void;
}

export interface WebSocketServerOptions {
  readonly maxFrameBytes?: number | undefined;
  readonly maxSendQueueBytes?: number | undefined;
  readonly validateOrigin?:
    | ((
        origin: string | undefined,
        request: IncomingMessage,
      ) => boolean | Promise<boolean>)
    | undefined;
  readonly onConnection: (
    connection: WebSocketConnection,
  ) => void | Promise<void>;
  readonly onHttpRequest?:
    | ((
        request: IncomingMessage,
        response: ServerResponse,
      ) => void | Promise<void>)
    | undefined;
  readonly onError?: ((error: Error) => void) | undefined;
}

export interface AttachOptions {
  readonly path: string;
}

export interface ListenResult {
  readonly host: string;
  readonly port: number;
  readonly address: string;
}

export interface CloseOptions {
  readonly signal?: AbortSignal | undefined;
}

export interface WebSocketServer {
  listen(port: number, host?: string): Promise<ListenResult>;
  attach(httpServer: HttpServer, options: AttachOptions): void;
  close(options?: CloseOptions): Promise<void>;
  getConnectionCount(): number;
  getConnections(): readonly WebSocketConnection[];
  isAccepting(): boolean;
}

interface FrameEncoderInput {
  readonly opcode: number;
  readonly payload: Uint8Array;
}

function encodeServerFrame(input: FrameEncoderInput): Uint8Array {
  const len = input.payload.byteLength;
  let headerLen: number;
  if (len <= 125) {
    headerLen = 2;
  } else if (len <= 0xffff) {
    headerLen = 4;
  } else {
    headerLen = 10;
  }

  const out = new Uint8Array(headerLen + len);
  out[0] = 0x80 | (input.opcode & 0x0f);
  if (len <= 125) {
    out[1] = len;
  } else if (len <= 0xffff) {
    out[1] = 126;
    out[2] = (len >>> 8) & 0xff;
    out[3] = len & 0xff;
  } else {
    out[1] = 127;
    const view = new DataView(out.buffer, out.byteOffset, out.byteLength);
    view.setBigUint64(2, BigInt(len), false);
  }
  out.set(input.payload, headerLen);
  return out;
}

function encodeClosePayload(code: number, reason: string): Uint8Array {
  const reasonBytes = Buffer.from(reason, "utf8");
  const maxReason = Math.min(
    reasonBytes.byteLength,
    MAX_CONTROL_FRAME_BYTES - 2,
  );
  const out = new Uint8Array(2 + maxReason);
  out[0] = (code >>> 8) & 0xff;
  out[1] = code & 0xff;
  if (maxReason > 0) {
    out.set(reasonBytes.subarray(0, maxReason), 2);
  }
  return out;
}

function normalizePath(path: string): string {
  if (!path.startsWith("/")) {
    throw new CollaborationError(
      "unsupported",
      `WebSocket path must start with '/': ${path}`,
    );
  }
  if (path.length > 1 && path.endsWith("/")) {
    return path.slice(0, -1);
  }
  return path;
}

function writeHttpError(socket: Socket, status: number, text: string): void {
  if (socket.destroyed || !socket.writable) {
    return;
  }
  const body = `${text}\r\n`;
  socket.write(
    `HTTP/1.1 ${status} ${text}\r\nContent-Type: text/plain\r\nContent-Length: ${Buffer.byteLength(body)}\r\nConnection: close\r\n\r\n${body}`,
  );
  socket.end();
}

function computeAcceptKey(secKey: string): string {
  return createHash("sha1")
    .update(secKey + WS_GUID)
    .digest("base64");
}

function hasHeaderToken(
  value: string | string[] | undefined,
  token: string,
): boolean {
  if (value === undefined) {
    return false;
  }
  const raw = Array.isArray(value) ? value.join(",") : value;
  const target = token.toLowerCase();
  return raw
    .split(",")
    .map((part) => part.trim().toLowerCase())
    .includes(target);
}

class WsConnectionImpl implements WebSocketConnection {
  readonly id: string;
  readonly request: IncomingMessage;
  readonly url: URL;
  readonly origin: string | undefined;

  private readonly socket: Socket;
  private readonly maxFrameBytes: number;
  private readonly maxSendQueueBytes: number;
  private readonly onDispose: () => void;

  private closed = false;
  private closeSent = false;
  private closeCode = 1006;
  private closeReason = "";
  private buffer: Uint8Array = new Uint8Array(0);
  private queued = 0;

  private fragmentOpcode: number | null = null;
  private fragmentParts: Uint8Array[] = [];
  private fragmentBytes = 0;

  private readonly messageHandlers = new Set<
    (data: Uint8Array, isBinary: boolean) => void | Promise<void>
  >();
  private readonly closeHandlers = new Set<
    (code: number, reason: string) => void
  >();
  private readonly pongHandlers = new Set<(payload: Uint8Array) => void>();
  private readonly errorHandlers = new Set<(error: Error) => void>();

  constructor(
    id: string,
    request: IncomingMessage,
    url: URL,
    socket: Socket,
    maxFrameBytes: number,
    maxSendQueueBytes: number,
    onDispose: () => void,
  ) {
    this.id = id;
    this.request = request;
    this.url = url;
    const rawOrigin = request.headers.origin;
    this.origin = typeof rawOrigin === "string" ? rawOrigin : undefined;
    this.socket = socket;
    this.maxFrameBytes = maxFrameBytes;
    this.maxSendQueueBytes = maxSendQueueBytes;
    this.onDispose = onDispose;

    this.socket.setNoDelay(true);
    this.socket.on("data", (chunk: Buffer) => {
      this.handleData(
        new Uint8Array(chunk.buffer, chunk.byteOffset, chunk.byteLength),
      );
    });
    this.socket.on("error", (err: Error) => {
      this.emitError(err);
      this.finalize(1006, "socket error");
    });
    this.socket.on("close", () => {
      this.finalize(this.closeCode, this.closeReason);
    });
    this.socket.on("end", () => {
      this.finalize(this.closeCode, this.closeReason);
    });
  }

  get isClosed(): boolean {
    return this.closed;
  }

  get queuedBytes(): number {
    return this.queued;
  }

  onMessage(
    handler: (data: Uint8Array, isBinary: boolean) => void | Promise<void>,
  ): () => void {
    this.messageHandlers.add(handler);
    return () => {
      this.messageHandlers.delete(handler);
    };
  }

  onClose(handler: (code: number, reason: string) => void): () => void {
    this.closeHandlers.add(handler);
    return () => {
      this.closeHandlers.delete(handler);
    };
  }

  onPong(handler: (payload: Uint8Array) => void): () => void {
    this.pongHandlers.add(handler);
    return () => {
      this.pongHandlers.delete(handler);
    };
  }

  onError(handler: (error: Error) => void): () => void {
    this.errorHandlers.add(handler);
    return () => {
      this.errorHandlers.delete(handler);
    };
  }

  sendBinary(data: Uint8Array): boolean {
    if (this.closed || this.closeSent) {
      return false;
    }
    if (data.byteLength > this.maxFrameBytes) {
      this.emitError(
        new CollaborationError(
          "limit-exceeded",
          `Outgoing frame ${data.byteLength} exceeds maxFrameBytes ${this.maxFrameBytes}`,
        ),
      );
      return false;
    }
    return this.writeFrame(OPCODE_BINARY, data);
  }

  sendBinaryFlushed(data: Uint8Array): Promise<boolean> {
    if (this.closed || this.closeSent) {
      return Promise.resolve(false);
    }
    if (data.byteLength > this.maxFrameBytes) {
      this.emitError(
        new CollaborationError(
          "limit-exceeded",
          `Outgoing frame ${data.byteLength} exceeds maxFrameBytes ${this.maxFrameBytes}`,
        ),
      );
      return Promise.resolve(false);
    }
    return new Promise<boolean>((resolve) => {
      this.writeFrame(OPCODE_BINARY, data, resolve);
    });
  }

  sendText(text: string): boolean {
    if (this.closed || this.closeSent) {
      return false;
    }
    const bytes = Buffer.from(text, "utf8");
    const payload = new Uint8Array(
      bytes.buffer,
      bytes.byteOffset,
      bytes.byteLength,
    );
    if (payload.byteLength > this.maxFrameBytes) {
      this.emitError(
        new CollaborationError(
          "limit-exceeded",
          `Outgoing text frame ${payload.byteLength} exceeds maxFrameBytes ${this.maxFrameBytes}`,
        ),
      );
      return false;
    }
    return this.writeFrame(OPCODE_TEXT, payload);
  }

  ping(payload: Uint8Array = new Uint8Array(0)): boolean {
    if (this.closed || this.closeSent) {
      return false;
    }
    if (payload.byteLength > MAX_CONTROL_FRAME_BYTES) {
      return false;
    }
    return this.writeFrame(OPCODE_PING, payload);
  }

  close(code = 1000, reason = ""): void {
    if (this.closed) {
      return;
    }
    if (!this.closeSent) {
      this.closeSent = true;
      this.closeCode = code;
      this.closeReason = reason;
      const frame = encodeServerFrame({
        opcode: OPCODE_CLOSE,
        payload: encodeClosePayload(code, reason),
      });
      if (!this.socket.destroyed && this.socket.writable) {
        this.socket.write(frame, () => {
          this.socket.end();
        });
      }
      const timer = setTimeout(() => {
        if (!this.socket.destroyed) {
          this.socket.destroy();
        }
        this.finalize(code, reason);
      }, 2_000);
      timer.unref();
    }
  }

  private writeFrame(
    opcode: number,
    payload: Uint8Array,
    onFlushed?: (ok: boolean) => void,
  ): boolean {
    if (this.socket.destroyed || !this.socket.writable) {
      this.finalize(1006, "socket destroyed");
      onFlushed?.(false);
      return false;
    }
    const frame = encodeServerFrame({ opcode, payload });
    const projectedQueue = this.queued + frame.byteLength;
    if (projectedQueue > this.maxSendQueueBytes) {
      this.emitError(
        new CollaborationError(
          "limit-exceeded",
          `Slow consumer send queue exceeded ${this.maxSendQueueBytes} bytes`,
          { retryable: true, recovery: "reconnect" },
        ),
      );
      this.closeCode = 1008;
      this.closeReason = "slow consumer";
      this.closeSent = true;
      if (!this.socket.destroyed && this.socket.writable) {
        const closeFrame = encodeServerFrame({
          opcode: OPCODE_CLOSE,
          payload: encodeClosePayload(1008, "slow consumer"),
        });
        this.socket.write(closeFrame);
      }
      this.socket.destroy();
      this.finalize(1008, "slow consumer");
      onFlushed?.(false);
      return false;
    }

    this.queued = projectedQueue;
    this.socket.write(frame, (err) => {
      this.queued = Math.max(0, this.queued - frame.byteLength);
      if (err) {
        this.emitError(err);
        this.finalize(1006, "write error");
        onFlushed?.(false);
        return;
      }
      onFlushed?.(true);
    });
    return true;
  }

  private handleData(chunk: Uint8Array): void {
    if (this.closed) {
      return;
    }
    if (chunk.byteLength === 0) {
      return;
    }
    const combined = new Uint8Array(this.buffer.byteLength + chunk.byteLength);
    combined.set(this.buffer, 0);
    combined.set(chunk, this.buffer.byteLength);
    this.buffer = combined;

    while (!this.closed && this.buffer.byteLength >= 2) {
      const b0 = this.buffer[0];
      const b1 = this.buffer[1];
      if (b0 === undefined || b1 === undefined) {
        return;
      }

      const fin = (b0 & 0x80) !== 0;
      const rsv = b0 & 0x70;
      const opcode = b0 & 0x0f;
      const masked = (b1 & 0x80) !== 0;
      let payloadLen = b1 & 0x7f;

      if (rsv !== 0) {
        this.failProtocol(1002, "reserved bits must be zero");
        return;
      }
      if (!masked) {
        this.failProtocol(1002, "client frames must be masked");
        return;
      }

      let offset = 2;
      if (payloadLen === 126) {
        if (this.buffer.byteLength < 4) {
          return;
        }
        const hi = this.buffer[2];
        const lo = this.buffer[3];
        if (hi === undefined || lo === undefined) {
          return;
        }
        payloadLen = (hi << 8) | lo;
        offset = 4;
      } else if (payloadLen === 127) {
        if (this.buffer.byteLength < 10) {
          return;
        }
        const view = new DataView(
          this.buffer.buffer,
          this.buffer.byteOffset,
          this.buffer.byteLength,
        );
        const bigLen = view.getBigUint64(2, false);
        if (bigLen > BigInt(this.maxFrameBytes)) {
          this.failProtocol(1009, "frame exceeds maxFrameBytes");
          return;
        }
        payloadLen = Number(bigLen);
        offset = 10;
      }

      const isControl = (opcode & 0x08) !== 0;
      if (isControl) {
        if (!fin) {
          this.failProtocol(1002, "control frames must not be fragmented");
          return;
        }
        if (payloadLen > MAX_CONTROL_FRAME_BYTES) {
          this.failProtocol(1002, "control frame payload exceeds 125 bytes");
          return;
        }
      } else if (payloadLen > this.maxFrameBytes) {
        this.failProtocol(1009, "frame exceeds maxFrameBytes");
        return;
      }

      const maskStart = offset;
      const dataStart = maskStart + 4;
      const frameEnd = dataStart + payloadLen;
      if (this.buffer.byteLength < frameEnd) {
        return;
      }

      const m0 = this.buffer[maskStart] ?? 0;
      const m1 = this.buffer[maskStart + 1] ?? 0;
      const m2 = this.buffer[maskStart + 2] ?? 0;
      const m3 = this.buffer[maskStart + 3] ?? 0;
      const mask = [m0, m1, m2, m3];

      const payload = new Uint8Array(payloadLen);
      for (let i = 0; i < payloadLen; i += 1) {
        const raw = this.buffer[dataStart + i] ?? 0;
        payload[i] = raw ^ (mask[i & 3] ?? 0);
      }

      this.buffer = this.buffer.slice(frameEnd);
      this.handleFrame(opcode, fin, payload);
    }
  }

  private handleFrame(opcode: number, fin: boolean, payload: Uint8Array): void {
    if (opcode === OPCODE_PING) {
      if (!this.closeSent) {
        this.writeFrame(OPCODE_PONG, payload);
      }
      return;
    }
    if (opcode === OPCODE_PONG) {
      for (const handler of this.pongHandlers) {
        handler(payload);
      }
      return;
    }
    if (opcode === OPCODE_CLOSE) {
      let code = 1000;
      let reason = "";
      if (payload.byteLength === 1) {
        this.failProtocol(1002, "invalid close frame length");
        return;
      }
      if (payload.byteLength >= 2) {
        const hi = payload[0] ?? 0;
        const lo = payload[1] ?? 0;
        code = (hi << 8) | lo;
        if (payload.byteLength > 2) {
          try {
            reason = utf8FatalDecoder.decode(payload.subarray(2));
          } catch {
            this.failProtocol(1007, "invalid UTF-8 in close reason");
            return;
          }
        }
      }
      if (!this.closeSent) {
        this.closeSent = true;
        this.closeCode = code;
        this.closeReason = reason;
        if (!this.socket.destroyed && this.socket.writable) {
          const reply = encodeServerFrame({
            opcode: OPCODE_CLOSE,
            payload: encodeClosePayload(code, reason),
          });
          this.socket.write(reply, () => {
            this.socket.end();
          });
        }
      }
      this.finalize(code, reason);
      return;
    }

    if (opcode === OPCODE_CONTINUATION) {
      if (this.fragmentOpcode === null) {
        this.failProtocol(1002, "unexpected continuation frame");
        return;
      }
      if (this.fragmentBytes + payload.byteLength > this.maxFrameBytes) {
        this.failProtocol(1009, "fragmented message exceeds maxFrameBytes");
        return;
      }
      this.fragmentParts.push(payload);
      this.fragmentBytes += payload.byteLength;
      if (fin) {
        const assembled = this.assembleFragments();
        const messageOpcode = this.fragmentOpcode;
        this.fragmentOpcode = null;
        this.fragmentParts = [];
        this.fragmentBytes = 0;
        this.deliverDataMessage(messageOpcode, assembled);
      }
      return;
    }

    if (opcode === OPCODE_TEXT || opcode === OPCODE_BINARY) {
      if (this.fragmentOpcode !== null) {
        this.failProtocol(
          1002,
          "received new data frame before previous fragment completed",
        );
        return;
      }
      if (fin) {
        this.deliverDataMessage(opcode, payload);
      } else {
        this.fragmentOpcode = opcode;
        this.fragmentParts = [payload];
        this.fragmentBytes = payload.byteLength;
      }
      return;
    }

    this.failProtocol(1002, `unsupported opcode: ${opcode}`);
  }

  private assembleFragments(): Uint8Array {
    const out = new Uint8Array(this.fragmentBytes);
    let offset = 0;
    for (const part of this.fragmentParts) {
      out.set(part, offset);
      offset += part.byteLength;
    }
    return out;
  }

  private deliverDataMessage(opcode: number, data: Uint8Array): void {
    const isBinary = opcode === OPCODE_BINARY;
    if (!isBinary) {
      try {
        utf8FatalDecoder.decode(data);
      } catch {
        this.failProtocol(1007, "invalid UTF-8 in text frame");
        return;
      }
    }
    for (const handler of this.messageHandlers) {
      Promise.resolve(handler(data, isBinary)).catch((err: unknown) => {
        this.emitError(err instanceof Error ? err : new Error(String(err)));
      });
    }
  }

  private failProtocol(code: number, reason: string): void {
    this.closeCode = code;
    this.closeReason = reason;
    if (!this.closeSent && !this.socket.destroyed && this.socket.writable) {
      this.closeSent = true;
      const frame = encodeServerFrame({
        opcode: OPCODE_CLOSE,
        payload: encodeClosePayload(code, reason),
      });
      this.socket.write(frame);
    }
    this.socket.destroy();
    this.finalize(code, reason);
  }

  private emitError(error: Error): void {
    for (const handler of this.errorHandlers) {
      handler(error);
    }
  }

  private finalize(code: number, reason: string): void {
    if (this.closed) {
      return;
    }
    this.closed = true;
    this.buffer = new Uint8Array(0);
    this.fragmentParts = [];
    this.fragmentBytes = 0;
    this.onDispose();
    for (const handler of this.closeHandlers) {
      handler(code, reason);
    }
    this.messageHandlers.clear();
    this.closeHandlers.clear();
    this.pongHandlers.clear();
    this.errorHandlers.clear();
  }
}

export function createWebSocketServer(
  options: WebSocketServerOptions,
): WebSocketServer {
  const maxFrameBytes = options.maxFrameBytes ?? DEFAULT_MAX_FRAME_BYTES;
  const maxSendQueueBytes =
    options.maxSendQueueBytes ?? DEFAULT_MAX_PENDING_BYTES;
  const connections = new Set<WsConnectionImpl>();

  let ownedHttpServer: HttpServer | null = null;
  let accepting = true;
  const detachments: Array<() => void> = [];

  const emitServerError = (error: Error): void => {
    options.onError?.(error);
  };

  const handleUpgradeForPath = (
    expectedPath: string | null,
    request: IncomingMessage,
    socket: Socket,
    head: Buffer,
  ): void => {
    const rawUrl = request.url ?? "/";
    const hostHeader = request.headers.host ?? "localhost";
    let parsedUrl: URL;
    try {
      parsedUrl = new URL(rawUrl, `http://${hostHeader}`);
    } catch {
      writeHttpError(socket, 400, "Bad Request");
      return;
    }

    const requestPath =
      parsedUrl.pathname.length > 1 && parsedUrl.pathname.endsWith("/")
        ? parsedUrl.pathname.slice(0, -1)
        : parsedUrl.pathname;
    if (expectedPath !== null && requestPath !== expectedPath) {
      return;
    }

    if (!accepting) {
      writeHttpError(socket, 503, "Service Unavailable");
      return;
    }
    if (request.method !== "GET") {
      writeHttpError(socket, 405, "Method Not Allowed");
      return;
    }
    if (
      !hasHeaderToken(request.headers.upgrade, "websocket") ||
      !hasHeaderToken(request.headers.connection, "upgrade")
    ) {
      writeHttpError(socket, 400, "Bad Request");
      return;
    }
    if (request.headers["sec-websocket-version"] !== "13") {
      writeHttpError(socket, 426, "Upgrade Required");
      return;
    }
    const secKey = request.headers["sec-websocket-key"];
    if (typeof secKey !== "string" || !WS_KEY_PATTERN.test(secKey)) {
      writeHttpError(socket, 400, "Bad Request");
      return;
    }

    const finishUpgrade = async (): Promise<void> => {
      if (options.validateOrigin) {
        const rawOrigin = request.headers.origin;
        const origin = typeof rawOrigin === "string" ? rawOrigin : undefined;
        let allowed = false;
        try {
          allowed = await options.validateOrigin(origin, request);
        } catch (err) {
          emitServerError(err instanceof Error ? err : new Error(String(err)));
          writeHttpError(socket, 403, "Forbidden");
          return;
        }
        if (!allowed) {
          writeHttpError(socket, 403, "Forbidden");
          return;
        }
      }

      if (!accepting || socket.destroyed || !socket.writable) {
        writeHttpError(socket, 503, "Service Unavailable");
        return;
      }

      const accept = computeAcceptKey(secKey);
      socket.write(
        "HTTP/1.1 101 Switching Protocols\r\n" +
          "Upgrade: websocket\r\n" +
          "Connection: Upgrade\r\n" +
          `Sec-WebSocket-Accept: ${accept}\r\n\r\n`,
      );

      const id = randomBytes(12).toString("hex");
      const conn = new WsConnectionImpl(
        id,
        request,
        parsedUrl,
        socket,
        maxFrameBytes,
        maxSendQueueBytes,
        () => {
          connections.delete(conn);
        },
      );
      connections.add(conn);

      try {
        await options.onConnection(conn);
      } catch (err) {
        emitServerError(err instanceof Error ? err : new Error(String(err)));
        conn.close(1011, "internal error");
        return;
      }

      if (head.byteLength > 0 && !conn.isClosed) {
        socket.unshift(head);
      }
    };

    void finishUpgrade().catch((err: unknown) => {
      emitServerError(err instanceof Error ? err : new Error(String(err)));
      writeHttpError(socket, 500, "Internal Server Error");
    });
  };

  const registerPath = (httpServer: HttpServer, path: string): void => {
    const normalized = normalizePath(path);
    let paths = attachedPathsByServer.get(httpServer);
    if (!paths) {
      paths = new Set<string>();
      attachedPathsByServer.set(httpServer, paths);
    }
    if (paths.has(normalized)) {
      throw new CollaborationError(
        "conflict",
        `Duplicate WebSocket upgrade handler registered for path: ${normalized}`,
      );
    }
    paths.add(normalized);

    const listener = (
      req: IncomingMessage,
      socket: Socket,
      head: Buffer,
    ): void => {
      handleUpgradeForPath(normalized, req, socket, head);
    };
    httpServer.on("upgrade", listener);
    detachments.push(() => {
      httpServer.off("upgrade", listener);
      paths.delete(normalized);
    });
  };

  return {
    async listen(port: number, host = "127.0.0.1"): Promise<ListenResult> {
      if (ownedHttpServer !== null) {
        throw new CollaborationError(
          "conflict",
          "WebSocket server is already listening",
        );
      }
      const server = createServer((req, res) => {
        if (options.onHttpRequest) {
          Promise.resolve(options.onHttpRequest(req, res)).catch(
            (err: unknown) => {
              emitServerError(
                err instanceof Error ? err : new Error(String(err)),
              );
              if (!res.headersSent) {
                res.writeHead(500, { "Content-Type": "text/plain" });
              }
              if (!res.writableEnded) {
                res.end("Internal Server Error\n");
              }
            },
          );
          return;
        }
        res.writeHead(404, { "Content-Type": "text/plain" });
        res.end("Not Found\n");
      });

      const listener = (
        req: IncomingMessage,
        socket: Socket,
        head: Buffer,
      ): void => {
        handleUpgradeForPath(null, req, socket, head);
      };
      server.on("upgrade", listener);
      detachments.push(() => {
        server.off("upgrade", listener);
      });

      ownedHttpServer = server;
      accepting = true;

      await new Promise<void>((resolve, reject) => {
        const onError = (err: Error): void => {
          server.off("listening", onListening);
          ownedHttpServer = null;
          reject(err);
        };
        const onListening = (): void => {
          server.off("error", onError);
          resolve();
        };
        server.once("error", onError);
        server.once("listening", onListening);
        server.listen(port, host);
      });

      const info = server.address() as AddressInfo | null;
      const boundPort = info?.port ?? port;
      const boundHost = info?.address ?? host;
      return {
        host: boundHost,
        port: boundPort,
        address: `ws://${boundHost}:${boundPort}`,
      };
    },

    attach(httpServer: HttpServer, attachOptions: AttachOptions): void {
      accepting = true;
      registerPath(httpServer, attachOptions.path);
    },

    async close(closeOptions: CloseOptions = {}): Promise<void> {
      accepting = false;
      for (const detach of detachments.splice(0, detachments.length)) {
        detach();
      }
      const active = Array.from(connections);
      for (const conn of active) {
        conn.close(1001, "server shutting down");
      }

      const server = ownedHttpServer;
      ownedHttpServer = null;
      if (server !== null) {
        await new Promise<void>((resolve) => {
          let settled = false;
          const finish = (): void => {
            if (!settled) {
              settled = true;
              resolve();
            }
          };
          const signal = closeOptions.signal;
          const onAbort = (): void => {
            server.closeAllConnections?.();
            finish();
          };
          if (signal) {
            if (signal.aborted) {
              onAbort();
              return;
            }
            signal.addEventListener("abort", onAbort, { once: true });
          }
          server.close(() => {
            signal?.removeEventListener("abort", onAbort);
            finish();
          });
        });
      }
    },

    getConnectionCount(): number {
      return connections.size;
    },

    getConnections(): readonly WebSocketConnection[] {
      return Array.from(connections);
    },

    isAccepting(): boolean {
      return accepting;
    },
  };
}
