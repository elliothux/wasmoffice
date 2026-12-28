import { DocumentError } from "@wasmoffice/wasm";
import type { OfficeFormat } from "@wasmoffice/wasm/assets";
import { Docx } from "./docx.js";
import { checkAborted, isRandomAccessReader } from "./io.js";
import { Pdf } from "./pdf.js";
import { Pptx } from "./pptx.js";
import { Xlsx } from "./xlsx.js";
import {
  err,
  isFormat,
  isRecord,
  isWocb,
  sha256Hex,
  signalOpt,
  type CollaborationBatchOp,
  type CollaborationBatchPayload,
  type CollaborationSource,
  type CollabWasmRuntime,
  type CollabWasmSessionLike,
  type SheetRef,
} from "./collaboration-types.js";
import { parseBatchPayload } from "./collaboration-ops.js";

let cachedRuntime: Promise<CollabWasmRuntime> | undefined;

export async function loadCollabRuntime(
  signal?: AbortSignal,
): Promise<CollabWasmRuntime> {
  checkAborted(signal);
  if (!cachedRuntime) {
    const pending = (async (): Promise<CollabWasmRuntime> => {
      const [
        { readFile },
        { fileURLToPath },
        { collaborationBuildId, sdkAbi },
        { assetsManifest },
        { loadEngine },
        { CollaborationWasmSession, instantiateCollaboration },
      ] = await Promise.all([
        import("node:fs/promises"),
        import("node:url"),
        import("@wasmoffice/wasm/engine-source"),
        import("@wasmoffice/wasm/assets.manifest"),
        import("@wasmoffice/wasm/loader"),
        import("@wasmoffice/wasm/collaboration"),
      ]);
      const specifier = "@wasmoffice/wasm/collaboration.wasm";
      const buf = await readFile(fileURLToPath(import.meta.resolve(specifier)));
      const bytes = new Uint8Array(buf.buffer, buf.byteOffset, buf.byteLength);
      const actual = sha256Hex(bytes);
      const entry = assetsManifest.collaboration;
      if (
        !entry ||
        assetsManifest.abi !== sdkAbi ||
        actual !== collaborationBuildId ||
        actual !== entry.sha256
      ) {
        throw new DocumentError(
          "engine-load",
          `Collaboration engine integrity mismatch (@wasmoffice/wasm): expected ${collaborationBuildId}, got ${actual}`,
          "",
          -1,
          "engine",
          { resource: specifier },
        );
      }
      const mod = await WebAssembly.compile(bytes, {
        builtins: ["js-string"],
        importedStringConstants: "_",
      });
      const engine = await loadEngine(mod);
      instantiateCollaboration(engine);
      return { engine, SessionCtor: CollaborationWasmSession };
    })();
    cachedRuntime = pending;
    void pending.catch(() => {
      if (cachedRuntime === pending) cachedRuntime = undefined;
    });
  }
  const runtime = await cachedRuntime;
  checkAborted(signal);
  return runtime;
}

export async function resolveSourceBytes(
  source: CollaborationSource,
  maxBytes: number,
  signal?: AbortSignal,
): Promise<{
  readonly bytes: Uint8Array;
  readonly inferred?: OfficeFormat | undefined;
}> {
  checkAborted(signal);
  const checkSize = (n: number): void => {
    if (n > maxBytes)
      throw err(
        "limit-exceeded",
        `Source exceeds maxBytes limit (${maxBytes} bytes)`,
        "open",
      );
  };
  if (source instanceof Uint8Array) {
    checkSize(source.byteLength);
    return { bytes: source.slice() };
  }
  if (
    source instanceof Docx ||
    source instanceof Xlsx ||
    source instanceof Pptx ||
    source instanceof Pdf
  ) {
    const bytes = await source.saveBytes(signalOpt(signal));
    checkSize(bytes.byteLength);
    return { bytes: bytes.slice(), inferred: source.format };
  }
  if (isRandomAccessReader(source)) {
    checkSize(source.size);
    return { bytes: (await source.read(0, source.size, signal)).slice() };
  }
  throw err("invalid-operation", "Unsupported collaboration source");
}

export function resolveFormat(
  bytes: Uint8Array,
  explicit?: OfficeFormat,
  inferred?: OfficeFormat,
): OfficeFormat {
  if (explicit !== undefined) {
    if (!isFormat(explicit))
      throw err(
        "unsupported",
        `Unsupported collaboration format: ${String(explicit)}`,
        "open",
      );
    if (inferred !== undefined && inferred !== explicit) {
      throw err(
        "conflict",
        `Explicit format "${explicit}" does not match source format "${inferred}"`,
        "open",
      );
    }
    return explicit;
  }
  if (inferred !== undefined) return inferred;
  if (
    bytes.byteLength >= 4 &&
    bytes[0] === 0x25 &&
    bytes[1] === 0x50 &&
    bytes[2] === 0x44 &&
    bytes[3] === 0x46
  )
    return "pdf";
  const latin1 = Buffer.from(bytes).toString("latin1");
  if (latin1.includes("xl/workbook.xml")) return "xlsx";
  if (latin1.includes("ppt/presentation.xml")) return "pptx";
  if (latin1.includes("word/document.xml")) return "docx";
  throw err(
    "unsupported",
    "Cannot infer collaboration format from source bytes; specify options.format",
    "open",
  );
}

export async function loadXlsxSheets(
  bytes: Uint8Array,
  signal?: AbortSignal,
): Promise<readonly SheetRef[]> {
  const wb = await Xlsx.open(bytes, signalOpt(signal));
  try {
    return (await wb.sheets(signalOpt(signal))).map((s) => ({
      id: s.id,
      name: s.name,
    }));
  } finally {
    await wb.close().catch(() => undefined);
  }
}

export function initWasmSession(
  runtime: CollabWasmRuntime,
  format: OfficeFormat,
  generation: string,
  replicaId: string,
  actorId: string,
  sheets: readonly SheetRef[],
  signal?: AbortSignal,
): CollabWasmSessionLike {
  const session = new runtime.SessionCtor(runtime.engine);
  try {
    session.call(
      {
        operation: "openSession",
        format,
        replicaId,
        generation,
        actorId,
        clientId: 1,
      },
      [],
      signal,
    );
    if (format === "xlsx") {
      for (const s of sheets) {
        session.call(
          {
            operation: "xlsxAddSheet",
            sheetId: s.id,
            name: s.name,
            initialRows: 1000,
            initialCols: 100,
          },
          [],
          signal,
        );
      }
    }
    return session;
  } catch (error) {
    session.close();
    throw error;
  }
}

function resolveSheetId(
  sheets: readonly SheetRef[],
  id?: string,
  name?: string,
): string {
  const key = id ?? name;
  if (key !== undefined) {
    return (
      sheets.find((s) => s.id === key)?.id ??
      sheets.find((s) => s.name === key)?.id ??
      key
    );
  }
  if (!sheets[0]) throw err("conflict", "Workbook has no sheets");
  return sheets[0].id;
}

export function applyOpToWasm(
  session: CollabWasmSessionLike,
  op: CollaborationBatchOp,
  sheets: SheetRef[],
  signal?: AbortSignal,
): void {
  switch (op.op) {
    case "xlsxAddSheet":
      session.call(
        {
          operation: op.op,
          sheetId: op.sheetId,
          name: op.name,
          ...(op.initialRows !== undefined
            ? { initialRows: op.initialRows }
            : {}),
          ...(op.initialCols !== undefined
            ? { initialCols: op.initialCols }
            : {}),
        },
        [],
        signal,
      );
      if (!sheets.some((s) => s.id === op.sheetId))
        sheets.push({ id: op.sheetId, name: op.name });
      return;
    case "xlsxRenameSheet": {
      const sheetId = resolveSheetId(sheets, op.sheetId);
      session.call({ operation: op.op, sheetId, name: op.name }, [], signal);
      const idx = sheets.findIndex((s) => s.id === sheetId);
      if (idx >= 0) sheets[idx] = { id: sheetId, name: op.name };
      return;
    }
    case "xlsxInsertRows":
    case "xlsxDeleteRows":
      session.call(
        {
          operation: op.op,
          sheetId: resolveSheetId(sheets, op.sheetId),
          index: op.index,
          count: op.count,
        },
        [],
        signal,
      );
      return;
    case "xlsxSetCell":
      session.call(
        {
          operation: op.op,
          sheetId: resolveSheetId(sheets, op.sheetId, op.sheet),
          cell: op.cell,
          value: op.value,
        },
        [],
        signal,
      );
      return;
    case "xlsxSetFormula":
      session.call(
        {
          operation: op.op,
          sheetId: resolveSheetId(sheets, op.sheetId, op.sheet),
          cell: op.cell,
          formula: op.formula,
        },
        [],
        signal,
      );
      return;
    case "docxInsertText":
      session.call(
        {
          operation: op.op,
          storyId: op.storyId ?? "main",
          utf16Offset: op.utf16Offset,
          text: op.text,
        },
        [],
        signal,
      );
      return;
    case "docxDeleteText":
      session.call(
        {
          operation: op.op,
          storyId: op.storyId ?? "main",
          utf16Offset: op.utf16Offset,
          length: op.length,
        },
        [],
        signal,
      );
      return;
    case "docxReplaceText":
      return;
    case "docxCreateComment":
      session.call(
        {
          operation: op.op,
          threadId: op.threadId,
          storyId: op.storyId ?? "main",
          startUtf16: op.startUtf16,
          endUtf16: op.endUtf16,
          body: op.body,
        },
        [],
        signal,
      );
      return;
    case "docxReplyComment":
      session.call(
        {
          operation: op.op,
          threadId: op.threadId,
          replyId: op.replyId,
          text: op.text,
        },
        [],
        signal,
      );
      return;
    case "pptxCreateNode":
      session.call(
        {
          operation: op.op,
          nodeId: op.nodeId,
          kind: op.kind,
          ...(op.parentId !== undefined ? { parentId: op.parentId } : {}),
          ...(op.beforeId !== undefined ? { beforeId: op.beforeId } : {}),
          ...(op.fill !== undefined ? { fill: op.fill } : {}),
        },
        [],
        signal,
      );
      return;
    case "pptxMoveNode":
      session.call(
        {
          operation: op.op,
          nodeId: op.nodeId,
          parentId: op.parentId,
          ...(op.beforeId !== undefined ? { beforeId: op.beforeId } : {}),
        },
        [],
        signal,
      );
      return;
    case "pptxDeleteNode":
      session.call({ operation: op.op, nodeId: op.nodeId }, [], signal);
      return;
    case "pdfAddHighlight":
      session.call(
        {
          operation: op.op,
          pageId: op.pageId,
          ...(op.rect !== undefined
            ? {
                rect: {
                  x0: op.rect[0],
                  y0: op.rect[1],
                  x1: op.rect[2],
                  y1: op.rect[3],
                },
              }
            : {}),
        },
        [],
        signal,
      );
      return;
    case "pdfSetFormField":
      session.call(
        { operation: op.op, fieldId: op.fieldId, value: op.value },
        [],
        signal,
      );
      return;
  }
}

export function readSessionDigest(
  session: CollabWasmSessionLike,
  signal?: AbortSignal,
): string {
  const res = session.call({ operation: "sessionInfo" }, [], signal);
  return isRecord(res.value) && typeof res.value.digest === "string"
    ? res.value.digest
    : "";
}

export function decodeAndParseEnvelope(
  runtime: CollabWasmRuntime,
  input: Uint8Array,
  expectedFormat: OfficeFormat,
  expectedGeneration: string,
  maxUpdateBytes: number,
  maxBatchSteps: number,
  signal?: AbortSignal,
): {
  readonly batch: CollaborationBatchPayload;
  readonly payload: Uint8Array;
  readonly digest: string;
  readonly serverSeq?: bigint | undefined;
} {
  let payload = input;
  let envTxId: string | undefined;
  let envGen: string | undefined;
  let envDigest: string | undefined;
  let serverSeq: bigint | undefined;
  if (isWocb(input)) {
    const session = new runtime.SessionCtor(runtime.engine);
    try {
      const res = session.call(
        { operation: "decodeFrame", frameSlot: 0 },
        [input],
        signal,
      );
      const val = isRecord(res.value) ? res.value : {};
      if (val.msgType !== "tx")
        throw err(
          "unsupported",
          `Expected WOCB tx frame, received "${String(val.msgType)}"`,
        );
      const meta = isRecord(val.meta) ? val.meta : {};
      const body = res.outputs[0];
      if (!body) throw err("unsupported", "Decoded WOCB tx frame has no body");
      payload = body.slice();
      envTxId = typeof meta.txId === "string" ? meta.txId : undefined;
      envGen =
        typeof meta.generation === "string" ? meta.generation : undefined;
      envDigest = typeof meta.digest === "string" ? meta.digest : undefined;
      if (typeof meta.serverSeq === "string" && /^[0-9]+$/.test(meta.serverSeq))
        serverSeq = BigInt(meta.serverSeq);
    } finally {
      session.close();
    }
  }
  if (envGen !== undefined && envGen !== expectedGeneration)
    throw err(
      "wrong-generation",
      `Envelope generation "${envGen}" does not match "${expectedGeneration}"`,
    );
  const batch = parseBatchPayload(payload, maxUpdateBytes, maxBatchSteps);
  if (batch.generation !== expectedGeneration)
    throw err(
      "wrong-generation",
      `Batch generation "${batch.generation}" does not match "${expectedGeneration}"`,
    );
  if (batch.format !== expectedFormat)
    throw err(
      "conflict",
      `Batch format "${batch.format}" does not match replica format "${expectedFormat}"`,
    );
  if (envTxId !== undefined && envTxId !== batch.txId)
    throw err(
      "conflict",
      `Envelope txId "${envTxId}" does not match payload txId "${batch.txId}"`,
    );
  const digest = sha256Hex(payload);
  if (envDigest !== undefined && envDigest !== digest)
    throw err("conflict", "Envelope digest mismatch");
  return {
    batch,
    payload: payload.slice(),
    digest,
    ...(serverSeq !== undefined ? { serverSeq } : {}),
  };
}

async function exportXlsxWithOps(
  baseBytes: Uint8Array,
  ops: readonly CollaborationBatchOp[],
  signal?: AbortSignal,
): Promise<Uint8Array> {
  const opts = signalOpt(signal);
  const wb = await Xlsx.open(baseBytes, opts);
  try {
    const sheetRefs = (await wb.sheets(opts)).map((s) => ({
      id: s.id,
      name: s.name,
    }));
    const idMap = new Map<string, string>();
    for (const s of sheetRefs) {
      idMap.set(s.id, s.id);
      idMap.set(s.name, s.id);
    }
    const resolveWb = (sheetId?: string, name?: string): string => {
      const k = sheetId ?? name;
      if (k !== undefined) return idMap.get(k) ?? k;
      if (!sheetRefs[0]) throw err("conflict", "Workbook has no sheets");
      return sheetRefs[0].id;
    };
    for (const op of ops) {
      if (op.op === "xlsxSetCell")
        await wb.setCell(
          resolveWb(op.sheetId, op.sheet),
          op.cell,
          op.value,
          opts,
        );
      else if (op.op === "xlsxSetFormula")
        await wb.setFormula(
          resolveWb(op.sheetId, op.sheet),
          op.cell,
          op.formula,
          opts,
        );
      else if (op.op === "xlsxAddSheet") {
        const before = new Set((await wb.sheets(opts)).map((s) => s.id));
        await wb.execute(
          {
            operation: "editXlsxSheet",
            revision: wb.revision,
            sheet: sheetRefs[0]?.id ?? "",
            change: { action: "add" },
          },
          opts,
        );
        const created = (await wb.sheets(opts)).find((s) => !before.has(s.id));
        if (created) {
          idMap.set(op.sheetId, created.id);
          idMap.set(op.name, created.id);
          sheetRefs.push({ id: created.id, name: op.name });
          if (created.name !== op.name) {
            await wb.execute(
              {
                operation: "editXlsxSheet",
                revision: wb.revision,
                sheet: created.id,
                change: { action: "rename", name: op.name },
              },
              opts,
            );
          }
        }
      } else if (op.op === "xlsxRenameSheet") {
        const tid = resolveWb(op.sheetId);
        await wb.execute(
          {
            operation: "editXlsxSheet",
            revision: wb.revision,
            sheet: tid,
            change: { action: "rename", name: op.name },
          },
          opts,
        );
        idMap.set(op.name, tid);
      } else if (op.op === "xlsxInsertRows" || op.op === "xlsxDeleteRows") {
        await wb.execute(
          {
            operation: "editXlsxSheet",
            revision: wb.revision,
            sheet: resolveWb(op.sheetId),
            change: {
              action: op.op === "xlsxInsertRows" ? "insertRows" : "deleteRows",
              first: op.index + 1,
              count: op.count,
            },
          },
          opts,
        );
      }
    }
    await wb.recalculate(opts);
    return await wb.saveBytes(opts);
  } finally {
    await wb.close().catch(() => undefined);
  }
}

async function exportDocxWithOps(
  baseBytes: Uint8Array,
  ops: readonly CollaborationBatchOp[],
  signal?: AbortSignal,
): Promise<Uint8Array> {
  const opts = signalOpt(signal);
  const doc = await Docx.open(baseBytes, opts);
  try {
    for (const op of ops) {
      if (op.op === "docxReplaceText")
        await doc.replaceAllText(op.search, op.replacement, opts);
      else if (op.op === "docxInsertText") {
        const first = (await doc.execute({ operation: "flow" }, opts))
          .paragraphs[0];
        if (first) {
          await doc.execute(
            {
              operation: "replaceRange",
              revision: doc.revision,
              selection: {
                anchor: {
                  paragraph: first.id,
                  offset: op.utf16Offset,
                  affinity: "after",
                },
                focus: {
                  paragraph: first.id,
                  offset: op.utf16Offset,
                  affinity: "after",
                },
              },
              text: op.text,
            },
            opts,
          );
        }
      }
    }
    return await doc.saveBytes(opts);
  } finally {
    await doc.close().catch(() => undefined);
  }
}

export async function exportFileWithOps(
  format: OfficeFormat,
  baseBytes: Uint8Array,
  ops: readonly CollaborationBatchOp[],
  signal?: AbortSignal,
): Promise<Uint8Array> {
  if (ops.length === 0) return baseBytes.slice();
  if (format === "xlsx") return await exportXlsxWithOps(baseBytes, ops, signal);
  if (format === "docx") return await exportDocxWithOps(baseBytes, ops, signal);
  const opts = signalOpt(signal);
  const handle =
    format === "pptx"
      ? await Pptx.open(baseBytes, opts)
      : await Pdf.open(baseBytes, opts);
  try {
    return await handle.saveBytes(opts);
  } finally {
    await handle.close().catch(() => undefined);
  }
}
