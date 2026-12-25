import { readFile } from "node:fs/promises";
import {
  AgentError,
  DEFAULT_MCP_SERVER_VERSION,
  toAgentError,
  type ProjectedToolDescriptor,
  type SkillRegistry,
  type ToolCatalog,
  type ToolMode,
  type ToolPolicy,
} from "@wasmoffice/agent-core";
import { inferFormatFromPath, type WorkspaceGuard } from "./workspace.js";

export type McpFraming = "auto" | "content-length" | "ndjson";

export interface McpServerOptions {
  readonly catalog: ToolCatalog;
  readonly policy: ToolPolicy;
  readonly skills?: SkillRegistry | undefined;
  readonly workspace?: WorkspaceGuard | undefined;
  readonly mode?: ToolMode | undefined;
  readonly framing?: McpFraming | undefined;
  readonly debug?: boolean | undefined;
  readonly maxMessageBytes?: number | undefined;
  readonly maxResourceBytes?: number | undefined;
  readonly serverName?: string | undefined;
  readonly serverVersion?: string | undefined;
  readonly onDispose?: (() => void | Promise<void>) | undefined;
  readonly input?: NodeJS.ReadableStream | undefined;
  readonly output?: NodeJS.WritableStream | undefined;
  readonly errorOutput?: NodeJS.WritableStream | undefined;
}

interface JsonRpcRequest {
  readonly jsonrpc: "2.0";
  readonly id?: string | number | null | undefined;
  readonly method: string;
  readonly params?: unknown;
}

interface JsonRpcResponse {
  readonly jsonrpc: "2.0";
  readonly id: string | number | null;
  readonly result?: unknown;
  readonly error?: {
    readonly code: number;
    readonly message: string;
    readonly data?: unknown;
  };
}

const DEFAULT_MAX_MESSAGE_BYTES = 16 * 1024 * 1024;
const DEFAULT_MAX_RESOURCE_BYTES = 16 * 1024 * 1024;

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function mimeForFormat(format: string): string {
  switch (format) {
    case "docx":
      return "application/vnd.openxmlformats-officedocument.wordprocessingml.document";
    case "xlsx":
      return "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet";
    case "pptx":
      return "application/vnd.openxmlformats-officedocument.presentationml.presentation";
    case "pdf":
      return "application/pdf";
    case "markdown":
      return "text/markdown";
    case "html":
      return "text/html";
    default:
      return "application/octet-stream";
  }
}

function toMcpTool(tool: ProjectedToolDescriptor): Record<string, unknown> {
  return {
    name: tool.name,
    description: tool.description,
    inputSchema: tool.parameters,
    ...(tool.examples !== undefined ? { examples: tool.examples } : {}),
  };
}

function encodeFrame(
  payload: JsonRpcResponse,
  mode: "content-length" | "ndjson",
): Buffer {
  const json = JSON.stringify(payload);
  if (mode === "ndjson") {
    return Buffer.from(`${json}\n`, "utf8");
  }
  const body = Buffer.from(json, "utf8");
  const header = Buffer.from(
    `Content-Length: ${body.byteLength}\r\n\r\n`,
    "ascii",
  );
  return Buffer.concat([header, body]);
}

function requestKey(id: string | number): string {
  return `${typeof id}:${String(id)}`;
}

/**
 * Local stdio JSON-RPC 2.0 MCP server sharing the exact same `ToolCatalog`,
 * `SkillRegistry`, `ToolPolicy`, and `WorkspaceGuard` as CLI and editor adapters.
 */
export class McpServer {
  private readonly catalog: ToolCatalog;
  private readonly policy: ToolPolicy;
  private readonly skills: SkillRegistry | undefined;
  private readonly workspace: WorkspaceGuard | undefined;
  private readonly mode: ToolMode;
  private readonly configuredFraming: McpFraming;
  private detectedFraming: "content-length" | "ndjson" = "content-length";
  private readonly debug: boolean;
  private readonly maxMessageBytes: number;
  private readonly maxResourceBytes: number;
  private readonly serverName: string;
  private readonly serverVersion: string;
  private readonly onDispose: (() => void | Promise<void>) | undefined;
  private readonly errorOutput: NodeJS.WritableStream;
  private readonly inFlight = new Map<string, AbortController>();
  private disposed = false;

  constructor(options: McpServerOptions) {
    this.catalog = options.catalog;
    this.policy = options.policy;
    this.skills = options.skills;
    this.workspace = options.workspace;
    this.mode = options.mode ?? "compact";
    this.configuredFraming = options.framing ?? "auto";
    if (options.framing === "ndjson") {
      this.detectedFraming = "ndjson";
    }
    this.debug = options.debug ?? false;
    this.maxMessageBytes = options.maxMessageBytes ?? DEFAULT_MAX_MESSAGE_BYTES;
    this.maxResourceBytes =
      options.maxResourceBytes ?? DEFAULT_MAX_RESOURCE_BYTES;
    this.serverName = options.serverName ?? "wasmoffice-agent-mcp";
    this.serverVersion = options.serverVersion ?? DEFAULT_MCP_SERVER_VERSION;
    this.onDispose = options.onDispose;
    this.errorOutput = options.errorOutput ?? process.stderr;
  }

  private logDebug(message: string): void {
    if (this.debug) {
      this.errorOutput.write(`[wasmoffice-mcp] ${message}\n`);
    }
  }

  async dispose(): Promise<void> {
    if (this.disposed) return;
    this.disposed = true;
    for (const controller of this.inFlight.values()) {
      controller.abort();
    }
    this.inFlight.clear();
    if (this.onDispose) {
      await this.onDispose();
    }
  }

  /**
   * Process a single decoded JSON-RPC 2.0 request/notification.
   * Returns `null` for notifications (no response should be sent).
   */
  async handleMessage(raw: unknown): Promise<JsonRpcResponse | null> {
    if (
      !isRecord(raw) ||
      raw.jsonrpc !== "2.0" ||
      typeof raw.method !== "string"
    ) {
      const id =
        isRecord(raw) &&
        (typeof raw.id === "string" || typeof raw.id === "number")
          ? raw.id
          : null;
      return {
        jsonrpc: "2.0",
        id,
        error: { code: -32600, message: "Invalid JSON-RPC 2.0 request" },
      };
    }

    const req: JsonRpcRequest = {
      jsonrpc: "2.0",
      id:
        typeof raw.id === "string" ||
        typeof raw.id === "number" ||
        raw.id === null
          ? raw.id
          : undefined,
      method: raw.method,
      params: raw.params,
    };

    const isNotification = req.id === undefined;

    if (req.method === "notifications/initialized") {
      return null;
    }

    if (req.method === "notifications/cancelled") {
      if (isRecord(req.params)) {
        const targetId = req.params.requestId;
        if (typeof targetId === "string" || typeof targetId === "number") {
          const controller = this.inFlight.get(requestKey(targetId));
          if (controller) {
            this.logDebug(`Cancelling request ${String(targetId)}`);
            controller.abort();
          }
        }
      }
      return null;
    }

    if (isNotification) {
      return null;
    }

    const id: string | number | null = req.id ?? null;

    try {
      const result = await this.dispatchRequest(req, id);
      return { jsonrpc: "2.0", id, result };
    } catch (cause) {
      const err = toAgentError(cause);
      if (cause instanceof Error && err.code === "TOOL_FAILED") {
        this.logDebug(`Request ${req.method} failed: ${err.message}`);
      }
      const rpcCode =
        err.code === "INVALID_INPUT"
          ? -32602
          : err.code === "FORBIDDEN"
            ? -32001
            : err.code === "CANCELLED"
              ? -32800
              : -32603;
      return {
        jsonrpc: "2.0",
        id,
        error: {
          code: rpcCode,
          message: err.message,
          data: err.toJSON(),
        },
      };
    }
  }

  private async dispatchRequest(
    req: JsonRpcRequest,
    id: string | number | null,
  ): Promise<unknown> {
    switch (req.method) {
      case "initialize":
        return {
          protocolVersion: "2024-11-05",
          capabilities: {
            tools: {},
            resources: {},
            prompts: {},
          },
          serverInfo: {
            name: this.serverName,
            version: this.serverVersion,
          },
        };

      case "ping":
        return {};

      case "tools/list": {
        const tools = this.catalog.list(this.policy, this.mode).map(toMcpTool);
        return { tools };
      }

      case "tools/call": {
        if (!isRecord(req.params) || typeof req.params.name !== "string") {
          throw new AgentError(
            "INVALID_INPUT",
            "tools/call requires string params.name",
          );
        }
        const toolName = req.params.name;
        const toolArgs = req.params.arguments ?? {};
        const controller = new AbortController();
        const key = id !== null ? requestKey(id) : undefined;
        if (key !== undefined) {
          this.inFlight.set(key, controller);
        }
        try {
          const result = await this.catalog.execute(toolName, toolArgs, {
            policy: this.policy,
            signal: controller.signal,
            ...(id !== null ? { callId: String(id) } : {}),
            ...(this.workspace !== undefined
              ? { workspaceRoot: this.workspace.rootDir }
              : {}),
          });
          const text = JSON.stringify(result.data);
          return {
            content: [{ type: "text", text }],
            ...(result.receipt !== undefined
              ? { _meta: { receipt: result.receipt } }
              : {}),
          };
        } catch (cause) {
          const err = toAgentError(cause);
          return {
            isError: true,
            content: [
              {
                type: "text",
                text: JSON.stringify(err.toJSON()),
              },
            ],
          };
        } finally {
          if (key !== undefined) {
            this.inFlight.delete(key);
          }
        }
      }

      case "resources/list": {
        if (!this.workspace) {
          return { resources: [] };
        }
        const docs = await this.workspace.listDocuments();
        return {
          resources: docs.map((doc) => ({
            uri: `wasmoffice://doc/${encodeURIComponent(doc.id)}`,
            name: doc.relativePath,
            mimeType: mimeForFormat(doc.format),
            size: doc.sizeBytes,
          })),
        };
      }

      case "resources/read": {
        if (!this.workspace) {
          throw new AgentError(
            "FORBIDDEN",
            "No workspace configured for resources/read",
          );
        }
        if (!isRecord(req.params) || typeof req.params.uri !== "string") {
          throw new AgentError(
            "INVALID_INPUT",
            "resources/read requires string params.uri",
          );
        }
        const uri = req.params.uri;
        const resolved = await this.workspace.resolveDocumentUri(uri);
        const raw = await readFile(resolved);
        if (raw.byteLength > this.maxResourceBytes) {
          throw new AgentError(
            "BUDGET_EXCEEDED",
            `Resource "${uri}" (${raw.byteLength} bytes) exceeds maxResourceBytes (${this.maxResourceBytes})`,
          );
        }
        const format = inferFormatFromPath(resolved);
        const mimeType = mimeForFormat(format);
        if (format === "markdown" || format === "html") {
          return {
            contents: [
              {
                uri,
                mimeType,
                text: raw.toString("utf8"),
              },
            ],
          };
        }
        return {
          contents: [
            {
              uri,
              mimeType,
              blob: raw.toString("base64"),
            },
          ],
        };
      }

      case "prompts/list": {
        if (!this.skills) {
          return { prompts: [] };
        }
        const list = this.skills.list({ approvedOnly: true });
        return {
          prompts: list.map((s) => ({
            name: s.name,
            description: s.description,
          })),
        };
      }

      case "prompts/get": {
        if (!this.skills) {
          throw new AgentError("INVALID_INPUT", "No skill registry configured");
        }
        if (!isRecord(req.params) || typeof req.params.name !== "string") {
          throw new AgentError(
            "INVALID_INPUT",
            "prompts/get requires string params.name",
          );
        }
        const skill = this.skills.load(req.params.name);
        return {
          description: skill.description,
          messages: [
            {
              role: "user",
              content: {
                type: "text",
                text: skill.body,
              },
            },
          ],
        };
      }

      default:
        return Promise.reject(
          new AgentError(
            "INVALID_INPUT",
            `Unsupported MCP method: ${req.method}`,
          ),
        );
    }
  }

  /**
   * Serve MCP over stdio (or supplied streams) until input EOF, then gracefully
   * drain/dispose all resources.
   */
  async serveStdio(
    input: NodeJS.ReadableStream = process.stdin,
    output: NodeJS.WritableStream = process.stdout,
  ): Promise<void> {
    let buffer: Buffer = Buffer.alloc(0);
    let writeChain: Promise<void> = Promise.resolve();
    const pendingTasks = new Set<Promise<void>>();

    const enqueueWrite = (response: JsonRpcResponse): void => {
      const frame = encodeFrame(response, this.detectedFraming);
      writeChain = writeChain.then(
        () =>
          new Promise<void>((resolveWrite, rejectWrite) => {
            output.write(frame, (err) => {
              if (err) rejectWrite(err);
              else resolveWrite();
            });
          }),
      );
    };

    const dispatchText = (jsonText: string): void => {
      let parsed: unknown;
      try {
        parsed = JSON.parse(jsonText);
      } catch {
        enqueueWrite({
          jsonrpc: "2.0",
          id: null,
          error: { code: -32700, message: "Parse error" },
        });
        return;
      }
      const task = this.handleMessage(parsed)
        .then((res) => {
          if (res !== null) {
            enqueueWrite(res);
          }
        })
        .catch((cause) => {
          const err = toAgentError(cause);
          this.logDebug(`Unhandled MCP error: ${err.message}`);
        })
        .finally(() => {
          pendingTasks.delete(task);
        });
      pendingTasks.add(task);
    };

    const drainBuffer = (): void => {
      while (buffer.byteLength > 0) {
        if (buffer.byteLength > this.maxMessageBytes) {
          this.logDebug("Input buffer exceeded maxMessageBytes; clearing");
          enqueueWrite({
            jsonrpc: "2.0",
            id: null,
            error: {
              code: -32600,
              message: "Message exceeded maximum byte limit",
            },
          });
          buffer = Buffer.alloc(0);
          return;
        }

        const useContentLength =
          this.configuredFraming === "content-length" ||
          (this.configuredFraming === "auto" &&
            buffer
              .subarray(0, 15)
              .toString("ascii")
              .toLowerCase()
              .startsWith("content-length:"));

        if (useContentLength) {
          const headerEnd = buffer.indexOf("\r\n\r\n");
          const lfHeaderEnd = headerEnd === -1 ? buffer.indexOf("\n\n") : -1;
          const sepIdx = headerEnd !== -1 ? headerEnd : lfHeaderEnd;
          const sepLen = headerEnd !== -1 ? 4 : 2;
          if (sepIdx === -1) return;

          const headerText = buffer.subarray(0, sepIdx).toString("ascii");
          const match = /content-length:\s*(\d+)/i.exec(headerText);
          if (!match || !match[1]) {
            enqueueWrite({
              jsonrpc: "2.0",
              id: null,
              error: { code: -32700, message: "Missing Content-Length header" },
            });
            buffer = buffer.subarray(sepIdx + sepLen);
            continue;
          }
          const contentLength = Number(match[1]);
          if (
            !Number.isSafeInteger(contentLength) ||
            contentLength < 0 ||
            contentLength > this.maxMessageBytes
          ) {
            enqueueWrite({
              jsonrpc: "2.0",
              id: null,
              error: { code: -32600, message: "Invalid Content-Length header" },
            });
            buffer = buffer.subarray(sepIdx + sepLen);
            continue;
          }
          const totalLen = sepIdx + sepLen + contentLength;
          if (buffer.byteLength < totalLen) return;
          this.detectedFraming = "content-length";
          const payload = buffer
            .subarray(sepIdx + sepLen, totalLen)
            .toString("utf8");
          buffer = buffer.subarray(totalLen);
          dispatchText(payload);
        } else {
          const nlIdx = buffer.indexOf("\n");
          if (nlIdx === -1) return;
          const line = buffer.subarray(0, nlIdx).toString("utf8").trim();
          buffer = buffer.subarray(nlIdx + 1);
          if (line.length === 0) continue;
          this.detectedFraming = "ndjson";
          dispatchText(line);
        }
      }
    };

    await new Promise<void>((resolveDone, rejectDone) => {
      const onData = (chunk: Buffer | string): void => {
        const bytes =
          typeof chunk === "string" ? Buffer.from(chunk, "utf8") : chunk;
        buffer = Buffer.concat([buffer, bytes]);
        drainBuffer();
      };
      const onEnd = (): void => {
        cleanup();
        resolveDone();
      };
      const onError = (err: Error): void => {
        cleanup();
        rejectDone(err);
      };
      const cleanup = (): void => {
        input.off("data", onData);
        input.off("end", onEnd);
        input.off("error", onError);
      };
      input.on("data", onData);
      input.on("end", onEnd);
      input.on("error", onError);
    });

    await Promise.allSettled(pendingTasks);
    await writeChain;
    await this.dispose();
  }
}
