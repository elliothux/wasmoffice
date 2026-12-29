import { parentPort } from "node:worker_threads";
import { DocumentError, type FontPolicyControlRequest } from "@wasmoffice/wasm";
import type { OfficeFormat } from "@wasmoffice/wasm/assets";
import { readDocumentRanges } from "@wasmoffice/wasm/range-session";
import {
  instantiateDocx,
  type DocxCommand,
  type FoundationSession,
} from "@wasmoffice/docx/core";
import {
  instantiateXlsx,
  type XlsxCommand,
  type XlsxSession,
} from "@wasmoffice/xlsx/core";
import {
  instantiatePptx,
  type PptxCommand,
  type PptxSession,
} from "@wasmoffice/pptx/core";
import {
  instantiatePdf,
  type PdfCommand,
  type PdfSession,
} from "@wasmoffice/pdf/core";
import { loadNodeModule } from "./assets.js";
import {
  clearPendingByteOutputs,
  dispatchFontControl,
  finalizeResumedByteOutput,
  tryExecuteByteOutput,
} from "./font-pull.js";
import { assertValidByteBudget, maxNodeByteBudget } from "./io.js";
import {
  renderTargetInWorker,
  type RenderRasterRequest,
  type WorkerRasterSessionEntry,
} from "./worker-raster.js";
import {
  createWorkerBudgetClient,
  reviveErrorPayload,
  type BudgetExpandReplyMessage,
  type BudgetReplyMessage,
  type WorkerErrorPayload,
} from "./worker-budget-client.js";

type AnySession = FoundationSession | XlsxSession | PptxSession | PdfSession;

interface FontPayload {
  readonly identity: string;
  readonly bytes: Uint8Array;
}

type FontControlBypassMessage =
  | {
      readonly kind?: "rpc";
      readonly id: number;
      readonly action: "setFontCatalog";
      readonly sessionId: number;
      readonly sourceKey: string;
      readonly sourceKind: string;
      readonly trust?: string;
      readonly manifestJson: string;
    }
  | {
      readonly kind?: "rpc";
      readonly id: number;
      readonly action: "setFontPolicy";
      readonly sessionId: number;
      readonly policy: FontPolicyControlRequest;
    }
  | {
      readonly kind?: "rpc";
      readonly id: number;
      readonly action: "getFontSnapshot";
      readonly sessionId: number;
    }
  | {
      readonly kind?: "rpc";
      readonly id: number;
      readonly action: "supplyFontResource";
      readonly sessionId: number;
      readonly operationId: number;
      readonly requestId: number;
      readonly status: "supplied" | "unavailable" | "cancelled";
      readonly bytes?: Uint8Array;
      readonly reason?: string;
    }
  | {
      readonly kind?: "rpc";
      readonly id: number;
      readonly action: "cancelFontOperation";
      readonly sessionId: number;
      readonly operationId: number;
    };

type ParentRpcMessage =
  | FontControlBypassMessage
  | {
      readonly kind?: "rpc";
      readonly id: number;
      readonly action: "resumeFontOperation";
      readonly sessionId: number;
      readonly operationId: number;
    }
  | {
      readonly kind?: "rpc";
      readonly id: number;
      readonly action: "create";
      readonly sessionId: number;
      readonly format: OfficeFormat;
      readonly fonts?: readonly FontPayload[];
      readonly date?: string;
      readonly width?: number;
      readonly height?: number;
    }
  | {
      readonly kind?: "rpc";
      readonly id: number;
      readonly action: "openBytes";
      readonly sessionId: number;
      readonly format: OfficeFormat;
      readonly bytes: Uint8Array;
      readonly fonts?: readonly FontPayload[];
      readonly password?: string;
      readonly date?: string;
    }
  | {
      readonly id: number;
      readonly action: "importMarkup";
      readonly sessionId: number;
      readonly format: "docx";
      readonly bytes: Uint8Array;
      readonly kind?: "markdown" | "html";
      readonly filename?: string;
      readonly maxBytes?: number;
      readonly maxChars?: number;
      readonly maxDepth?: number;
      readonly maxNodes?: number;
      readonly maxParagraphs?: number;
      readonly maxImages?: number;
      readonly maxImageBytes?: number;
      readonly fonts?: readonly FontPayload[];
    }
  | {
      readonly kind?: "rpc";
      readonly id: number;
      readonly action: "openRanged";
      readonly sessionId: number;
      readonly format: OfficeFormat;
      readonly size: number;
      readonly fonts?: readonly FontPayload[];
      readonly password?: string;
      readonly date?: string;
    }
  | {
      readonly kind?: "rpc";
      readonly id: number;
      readonly action: "execute";
      readonly sessionId: number;
      readonly command: unknown;
      readonly maxOutputBytes?: number;
    }
  | {
      readonly kind?: "rpc";
      readonly id: number;
      readonly action: "beginStream";
      readonly sessionId: number;
      readonly revision: number;
      readonly maxBytes?: number;
    }
  | {
      readonly kind?: "rpc";
      readonly id: number;
      readonly action: "pullStream";
      readonly sessionId: number;
    }
  | {
      readonly kind?: "rpc";
      readonly id: number;
      readonly action: "cancelStream";
      readonly sessionId: number;
    }
  | {
      readonly kind?: "rpc";
      readonly id: number;
      readonly action: "renderRaster";
      readonly sessionId: number;
      readonly request: RenderRasterRequest;
      readonly cancelBuffer?: SharedArrayBuffer;
    }
  | {
      readonly kind?: "rpc";
      readonly id: number;
      readonly action: "close";
      readonly sessionId: number;
    };

type ParentMessage =
  | ParentRpcMessage
  | {
      readonly kind: "rangeReply";
      readonly rangeId: number;
      readonly bytes?: Uint8Array;
      readonly error?: string;
      readonly errorPayload?: WorkerErrorPayload;
    }
  | BudgetReplyMessage
  | BudgetExpandReplyMessage
  | {
      readonly kind: "cancelRpc";
      readonly id: number;
    };

interface SessionEntry extends WorkerRasterSessionEntry {
  readonly format: OfficeFormat;
  readonly session: AnySession;
  readonly sourceSize: number | undefined;
  xlsxFontContextReady?: boolean;
  cachedOutlines?: Map<string, string>;
  queue: Promise<void>;
  bufferedSaveChunk: {
    offset: string;
    bytes: Uint8Array;
    more: boolean;
    validated: boolean;
  } | null;
}

const sessions = new Map<number, SessionEntry>();
const activeRpcControllers = new Map<number, AbortController>();
const cancelledRpcs = new Set<number>();

const pendingRanges = new Map<
  number,
  {
    readonly rpcId: number;
    resolve: (bytes: Uint8Array) => void;
    reject: (err: Error) => void;
  }
>();
let nextRangeId = 1;

const budgetClient = createWorkerBudgetClient(
  (message) => {
    if (!parentPort) {
      throw new Error("Worker parentPort is unavailable");
    }
    parentPort.postMessage(message);
  },
  (rpcId) => cancelledRpcs.has(rpcId),
  abortedError,
);

const unsupportedNodeActions = new Set([
  "insertExternalMedia",
  "fillExternalMedia",
]);

function abortedError(): DocumentError {
  return new DocumentError("aborted", "Operation was aborted", "", -1, "input");
}

function requestRangeFromParent(
  rpcId: number,
  sessionId: number,
  offset: number,
  length: number,
  signal?: AbortSignal,
): Promise<Uint8Array> {
  if (signal?.aborted || cancelledRpcs.has(rpcId)) {
    return Promise.reject(abortedError());
  }
  return new Promise((resolve, reject) => {
    const rangeId = nextRangeId++;
    pendingRanges.set(rangeId, { rpcId, resolve, reject });
    try {
      parentPort?.postMessage({
        kind: "rangeRequest",
        rpcId,
        rangeId,
        sessionId,
        offset,
        length,
      });
    } catch (error) {
      pendingRanges.delete(rangeId);
      reject(error instanceof Error ? error : new Error(String(error)));
    }
  });
}

function serializeError(error: unknown) {
  if (error instanceof DocumentError) {
    return {
      isDocumentError: true,
      code: error.code,
      message: error.message,
      part: error.part,
      offset: error.offset,
      stage: error.stage,
      resource: error.resource,
    };
  }
  if (error instanceof Error) {
    return {
      isDocumentError: false,
      name: error.name,
      message: error.message,
      code: (error as NodeJS.ErrnoException).code,
    };
  }
  return {
    isDocumentError: false,
    name: "Error",
    message: String(error),
  };
}

function isCommandRecord(
  value: unknown,
): value is Record<string, unknown> & { readonly operation: string } {
  return (
    typeof value === "object" &&
    value !== null &&
    "operation" in value &&
    typeof (value as { operation?: unknown }).operation === "string"
  );
}

async function instantiateFormat(format: OfficeFormat): Promise<AnySession> {
  const mod = await loadNodeModule(format);
  switch (format) {
    case "docx":
      return instantiateDocx(mod);
    case "xlsx":
      return instantiateXlsx(mod);
    case "pptx":
      return instantiatePptx(mod);
    case "pdf":
      return instantiatePdf(mod);
  }
}

function addInlineFonts(
  entry: SessionEntry,
  customFonts?: readonly FontPayload[],
): void {
  if (!customFonts) return;
  for (const font of customFonts) {
    entry.session.addFont(font.bytes, font.identity);
  }
}

async function runWithRanges<T>(
  rpcId: number,
  sessionId: number,
  entry: SessionEntry,
  signal: AbortSignal,
  fn: () => T,
): Promise<T> {
  const source =
    entry.sourceSize !== undefined
      ? {
          size: entry.sourceSize,
          read: (offset: number, length: number, readSignal?: AbortSignal) =>
            requestRangeFromParent(
              rpcId,
              sessionId,
              offset,
              length,
              readSignal,
            ),
        }
      : undefined;
  for (;;) {
    try {
      if (signal.aborted || cancelledRpcs.has(rpcId)) {
        throw abortedError();
      }
      if (source) {
        return await readDocumentRanges(
          source,
          fn,
          (bytes) => entry.session.supplyRange(bytes),
          signal,
        );
      }
      return fn();
    } catch (error) {
      if (error instanceof DocumentError && error.code === "pdf-work-pending") {
        await new Promise<void>((resolveTick) => setImmediate(resolveTick));
        continue;
      }
      if (source) {
        try {
          entry.session.cancelRange();
        } catch {
          // Ignore secondary cleanup error.
        }
      }
      throw error;
    }
  }
}

function getEntry(sessionId: number): SessionEntry {
  const entry = sessions.get(sessionId);
  if (!entry) {
    throw new DocumentError(
      "closed-session",
      "Session is closed",
      "",
      -1,
      "input",
    );
  }
  return entry;
}

function enqueueOnSession<T>(
  entry: SessionEntry,
  fn: () => Promise<T>,
): Promise<T> {
  const run = entry.queue.then(fn);
  entry.queue = run.then(
    () => undefined,
    () => undefined,
  );
  return run;
}

function executeOnEntry(
  sessionId: number,
  entry: SessionEntry,
  command: Record<string, unknown> & { readonly operation: string },
): unknown {
  if (unsupportedNodeActions.has(command.operation)) {
    throw new DocumentError(
      "unsupported-operation",
      `Operation "${command.operation}" is not supported in Node SDK`,
      "",
      -1,
      "input",
    );
  }
  if (command.operation === "editPptxObjects") {
    const change = command.change;
    if (
      typeof change === "object" &&
      change !== null &&
      "action" in change &&
      typeof (change as { action?: unknown }).action === "string" &&
      unsupportedNodeActions.has((change as { action: string }).action)
    ) {
      throw new DocumentError(
        "unsupported-operation",
        `Action "${(change as { action: string }).action}" is not supported in Node SDK`,
        "",
        -1,
        "input",
      );
    }
  }
  const raw: unknown = command;
  const byteAttempt = tryExecuteByteOutput(sessionId, entry.session, command);
  if (byteAttempt.handled) return byteAttempt.value;
  switch (entry.format) {
    case "docx":
      return (entry.session as FoundationSession).execute(raw as DocxCommand);
    case "xlsx":
      return (entry.session as XlsxSession).execute(raw as XlsxCommand);
    case "pptx":
      return (entry.session as PptxSession).execute(raw as PptxCommand);
    case "pdf":
      return (entry.session as PdfSession).execute(raw as PdfCommand);
  }
}

function registerSession(sessionId: number, entry: SessionEntry): void {
  if (sessions.has(sessionId)) {
    throw new DocumentError(
      "invalid-operation",
      `Duplicate worker session id: ${sessionId}`,
      "",
      -1,
      "input",
    );
  }
  sessions.set(sessionId, entry);
}

function handleFontControlBypass(msg: FontControlBypassMessage): unknown {
  return dispatchFontControl(getEntry(msg.sessionId).session, msg);
}

async function handleRequest(
  msg: ParentRpcMessage,
  signal: AbortSignal,
): Promise<unknown> {
  if (signal.aborted || cancelledRpcs.has(msg.id)) {
    throw abortedError();
  }
  switch (msg.action) {
    case "setFontCatalog":
    case "setFontPolicy":
    case "getFontSnapshot":
    case "supplyFontResource":
    case "cancelFontOperation":
      return handleFontControlBypass(msg);
    case "resumeFontOperation": {
      const entry = getEntry(msg.sessionId);
      return await enqueueOnSession(entry, async () => {
        if (signal.aborted || cancelledRpcs.has(msg.id)) {
          throw abortedError();
        }
        return await runWithRanges(msg.id, msg.sessionId, entry, signal, () => {
          const res = entry.session.resumeFontOperation(msg.operationId);
          return finalizeResumedByteOutput(
            msg.sessionId,
            msg.operationId,
            entry.session,
            res,
          );
        });
      });
    }
    case "create": {
      const session = await instantiateFormat(msg.format);
      if (signal.aborted || cancelledRpcs.has(msg.id)) {
        session.close();
        throw abortedError();
      }
      const entry: SessionEntry = {
        format: msg.format,
        session,
        sourceSize: undefined,
        queue: Promise.resolve(),
        bufferedSaveChunk: null,
      };
      registerSession(msg.sessionId, entry);
      try {
        addInlineFonts(entry, msg.fonts);
        if (signal.aborted || cancelledRpcs.has(msg.id)) {
          throw abortedError();
        }
        let result: unknown;
        if (msg.format === "docx") {
          const s = session as FoundationSession;
          result = s.execute({
            operation: "createDocx",
            budget: s.defaultBudget(),
          });
        } else if (msg.format === "xlsx") {
          const s = session as XlsxSession;
          result = s.execute({
            operation: "createXlsx",
            budget: s.defaultBudget(),
            ...(msg.date !== undefined ? { date: msg.date } : {}),
          });
        } else if (msg.format === "pptx") {
          const s = session as PptxSession;
          result = s.execute({
            operation: "createPptx",
            budget: s.defaultBudget(),
            ...(msg.date !== undefined ? { dateTime: msg.date } : {}),
          });
        } else {
          const s = session as PdfSession;
          result = s.execute({
            operation: "createPdf",
            width: msg.width ?? 612,
            height: msg.height ?? 792,
            budget: s.defaultPdfBudget(),
          });
        }
        return { sessionId: msg.sessionId, result };
      } catch (error) {
        sessions.delete(msg.sessionId);
        session.close();
        throw error;
      }
    }
    case "openBytes": {
      const session = await instantiateFormat(msg.format);
      if (signal.aborted || cancelledRpcs.has(msg.id)) {
        session.close();
        throw abortedError();
      }
      const entry: SessionEntry = {
        format: msg.format,
        session,
        sourceSize: undefined,
        queue: Promise.resolve(),
        bufferedSaveChunk: null,
      };
      registerSession(msg.sessionId, entry);
      try {
        addInlineFonts(entry, msg.fonts);
        if (signal.aborted || cancelledRpcs.has(msg.id)) {
          throw abortedError();
        }
        let result: unknown;
        if (msg.format === "docx") {
          const s = session as FoundationSession;
          result = s.execute({
            operation: "openDocx",
            bytes: msg.bytes,
            budget: s.defaultBudget(),
            ...(msg.password !== undefined ? { password: msg.password } : {}),
          });
        } else if (msg.format === "xlsx") {
          const s = session as XlsxSession;
          result = s.execute({
            operation: "openXlsx",
            bytes: msg.bytes,
            budget: s.defaultBudget(),
            ...(msg.date !== undefined ? { date: msg.date } : {}),
          });
        } else if (msg.format === "pptx") {
          const s = session as PptxSession;
          result = s.execute({
            operation: "openPptx",
            bytes: msg.bytes,
            budget: s.defaultBudget(),
            ...(msg.date !== undefined ? { dateTime: msg.date } : {}),
          });
        } else {
          const s = session as PdfSession;
          result = s.execute({
            operation: "openPdf",
            bytes: msg.bytes,
            budget: s.defaultPdfBudget(),
            ...(msg.password !== undefined ? { password: msg.password } : {}),
          });
        }
        return { sessionId: msg.sessionId, result };
      } catch (error) {
        sessions.delete(msg.sessionId);
        session.close();
        throw error;
      }
    }
    case "importMarkup": {
      const session = await instantiateFormat(msg.format);
      if (signal.aborted || cancelledRpcs.has(msg.id)) {
        session.close();
        throw abortedError();
      }
      const entry: SessionEntry = {
        format: msg.format,
        session,
        sourceSize: undefined,
        queue: Promise.resolve(),
        bufferedSaveChunk: null,
      };
      registerSession(msg.sessionId, entry);
      try {
        addInlineFonts(entry, msg.fonts);
        if (signal.aborted || cancelledRpcs.has(msg.id)) {
          throw abortedError();
        }
        const s = session as FoundationSession;
        const result = s.execute({
          operation: "importDocxMarkup",
          budget: s.defaultBudget(),
          bytes: msg.bytes,
          ...(msg.kind !== undefined ? { kind: msg.kind } : {}),
          ...(msg.filename !== undefined ? { filename: msg.filename } : {}),
          ...(msg.maxBytes !== undefined ? { maxBytes: msg.maxBytes } : {}),
          ...(msg.maxChars !== undefined ? { maxChars: msg.maxChars } : {}),
          ...(msg.maxDepth !== undefined ? { maxDepth: msg.maxDepth } : {}),
          ...(msg.maxNodes !== undefined ? { maxNodes: msg.maxNodes } : {}),
          ...(msg.maxParagraphs !== undefined
            ? { maxParagraphs: msg.maxParagraphs }
            : {}),
          ...(msg.maxImages !== undefined ? { maxImages: msg.maxImages } : {}),
          ...(msg.maxImageBytes !== undefined
            ? { maxImageBytes: msg.maxImageBytes }
            : {}),
        });
        return { sessionId: msg.sessionId, result };
      } catch (error) {
        sessions.delete(msg.sessionId);
        session.close();
        throw error;
      }
    }
    case "openRanged": {
      const session = await instantiateFormat(msg.format);
      if (signal.aborted || cancelledRpcs.has(msg.id)) {
        session.close();
        throw abortedError();
      }
      const entry: SessionEntry = {
        format: msg.format,
        session,
        sourceSize: msg.size,
        queue: Promise.resolve(),
        bufferedSaveChunk: null,
      };
      registerSession(msg.sessionId, entry);
      try {
        addInlineFonts(entry, msg.fonts);
        if (signal.aborted || cancelledRpcs.has(msg.id)) {
          throw abortedError();
        }
        let result: unknown;
        if (msg.format === "docx") {
          const s = session as FoundationSession;
          s.startReader(msg.size, s.fileBudget());
          await runWithRanges(msg.id, msg.sessionId, entry, signal, () => {
            s.indexReader();
          });
          result = await runWithRanges(
            msg.id,
            msg.sessionId,
            entry,
            signal,
            () => s.targetReader(),
          );
        } else if (msg.format === "xlsx") {
          const s = session as XlsxSession;
          s.startReader(msg.size, s.fileBudget(), msg.date);
          await runWithRanges(msg.id, msg.sessionId, entry, signal, () => {
            s.indexReader();
          });
          result = await runWithRanges(
            msg.id,
            msg.sessionId,
            entry,
            signal,
            () => s.targetReader(),
          );
        } else if (msg.format === "pptx") {
          const s = session as PptxSession;
          s.startReader(msg.size, s.fileBudget(), msg.date);
          result = await runWithRanges(
            msg.id,
            msg.sessionId,
            entry,
            signal,
            () => s.openReader(),
          );
        } else {
          const s = session as PdfSession;
          s.startReader(msg.size, s.defaultFileBudget());
          result = await runWithRanges(
            msg.id,
            msg.sessionId,
            entry,
            signal,
            () => s.openReader(),
          );
        }
        return { sessionId: msg.sessionId, result };
      } catch (error) {
        sessions.delete(msg.sessionId);
        session.close();
        throw error;
      }
    }
    case "execute": {
      const entry = getEntry(msg.sessionId);
      if (!isCommandRecord(msg.command)) {
        throw new DocumentError(
          "invalid-operation",
          "Command must be an object with a string operation field",
          "",
          -1,
          "input",
        );
      }
      const command = msg.command;
      return await enqueueOnSession(entry, async () => {
        if (signal.aborted || cancelledRpcs.has(msg.id)) {
          throw abortedError();
        }
        return await runWithRanges(msg.id, msg.sessionId, entry, signal, () =>
          executeOnEntry(msg.sessionId, entry, command),
        );
      });
    }
    case "beginStream": {
      const entry = getEntry(msg.sessionId);
      const maxBytes =
        msg.maxBytes !== undefined
          ? assertValidByteBudget(msg.maxBytes, "maxBytes", maxNodeByteBudget)
          : maxNodeByteBudget;
      return await enqueueOnSession(entry, async () => {
        if (signal.aborted || cancelledRpcs.has(msg.id)) {
          throw abortedError();
        }
        entry.bufferedSaveChunk = null;
        return await runWithRanges(msg.id, msg.sessionId, entry, signal, () => {
          if (entry.format === "pdf") {
            const s = entry.session as PdfSession;
            if (entry.sourceSize === undefined) {
              const saved = s.execute({
                operation: "savePdf",
                revision: msg.revision,
                ...(maxBytes < maxNodeByteBudget ? { maxBytes } : {}),
              });
              if (saved.bytes.byteLength > maxBytes) {
                throw new DocumentError(
                  "limit-exceeded",
                  `Saved document exceeds maxBytes limit (${maxBytes} bytes)`,
                  "",
                  -1,
                  "save",
                );
              }
              entry.bufferedSaveChunk = {
                offset: "0",
                bytes: saved.bytes,
                more: false,
                validated: true,
              };
            } else {
              s.beginStream(msg.revision);
            }
          } else if (entry.format === "pptx" || entry.format === "xlsx") {
            (entry.session as PptxSession | XlsxSession).beginStream(
              msg.revision,
            );
          } else {
            (entry.session as FoundationSession).beginStream();
          }
          return { ok: true };
        });
      });
    }
    case "pullStream": {
      const entry = getEntry(msg.sessionId);
      return await enqueueOnSession(entry, async () => {
        if (signal.aborted || cancelledRpcs.has(msg.id)) {
          throw abortedError();
        }
        if (entry.bufferedSaveChunk !== null) {
          const chunk = entry.bufferedSaveChunk;
          entry.bufferedSaveChunk = null;
          return chunk;
        }
        return await runWithRanges(msg.id, msg.sessionId, entry, signal, () =>
          entry.session.pullStream(),
        );
      });
    }
    case "cancelStream": {
      const entry = sessions.get(msg.sessionId);
      if (entry) {
        await enqueueOnSession(entry, async () => {
          entry.bufferedSaveChunk = null;
          if (!(entry.format === "pdf" && entry.sourceSize === undefined)) {
            entry.session.cancelStream();
          }
        });
      }
      return { ok: true };
    }
    case "renderRaster": {
      const entry = getEntry(msg.sessionId);
      const cancelFlag =
        msg.cancelBuffer instanceof SharedArrayBuffer &&
        msg.cancelBuffer.byteLength >= 4
          ? new Int32Array(msg.cancelBuffer)
          : undefined;
      return await enqueueOnSession(entry, async () => {
        if (
          signal.aborted ||
          cancelledRpcs.has(msg.id) ||
          (cancelFlag && Atomics.load(cancelFlag, 0) !== 0)
        ) {
          throw abortedError();
        }
        const reply = await renderTargetInWorker(
          entry,
          msg.request,
          signal,
          {
            runWithRanges: (targetEntry, runSignal, fn) =>
              runWithRanges(
                msg.id,
                msg.sessionId,
                targetEntry as SessionEntry,
                runSignal,
                fn,
              ),
            acquireBudget: (bytes, maxPoolBytes, budgetSignal) =>
              budgetClient.acquire(msg.id, bytes, maxPoolBytes, budgetSignal),
          },
          cancelFlag,
        );
        if (
          signal.aborted ||
          cancelledRpcs.has(msg.id) ||
          (cancelFlag && Atomics.load(cancelFlag, 0) !== 0)
        ) {
          throw abortedError();
        }
        return reply;
      });
    }
    case "close": {
      const entry = sessions.get(msg.sessionId);
      if (entry) {
        await enqueueOnSession(entry, async () => {
          sessions.delete(msg.sessionId);
          entry.session.close();
          clearPendingByteOutputs(msg.sessionId);
        });
      }
      return { ok: true };
    }
  }
}

function isParentMessage(value: unknown): value is ParentMessage {
  return typeof value === "object" && value !== null;
}

parentPort?.on("message", (raw: unknown) => {
  if (!isParentMessage(raw)) return;
  if (raw.kind === "rangeReply") {
    const pending = pendingRanges.get(raw.rangeId);
    if (!pending) return;
    pendingRanges.delete(raw.rangeId);
    if (raw.errorPayload) {
      pending.reject(reviveErrorPayload(raw.errorPayload));
    } else if (raw.error) {
      pending.reject(new Error(String(raw.error)));
    } else if (raw.bytes instanceof Uint8Array) {
      pending.resolve(raw.bytes);
    } else {
      pending.reject(new Error("Invalid range reply payload"));
    }
    return;
  }
  if (raw.kind === "budgetReply") {
    budgetClient.handleReply(raw);
    return;
  }
  if (raw.kind === "budgetExpandReply") {
    budgetClient.handleExpandReply(raw);
    return;
  }
  if (raw.kind === "cancelRpc") {
    const controller = activeRpcControllers.get(raw.id);
    if (!controller) return;
    cancelledRpcs.add(raw.id);
    controller.abort();
    for (const [rangeId, pending] of pendingRanges) {
      if (pending.rpcId === raw.id) {
        pendingRanges.delete(rangeId);
        pending.reject(abortedError());
      }
    }
    budgetClient.cancelRpc(raw.id, abortedError());
    return;
  }
  const msg = raw;
  const controller = new AbortController();
  activeRpcControllers.set(msg.id, controller);
  void handleRequest(msg, controller.signal)
    .then(
      (result) => {
        try {
          parentPort?.postMessage({ kind: "reply", id: msg.id, result });
        } catch (error) {
          parentPort?.postMessage({
            kind: "reply",
            id: msg.id,
            error: serializeError(error),
          });
        }
      },
      (error) => {
        parentPort?.postMessage({
          kind: "reply",
          id: msg.id,
          error: serializeError(error),
        });
      },
    )
    .finally(() => {
      activeRpcControllers.delete(msg.id);
      cancelledRpcs.delete(msg.id);
    });
});
