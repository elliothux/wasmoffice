import type { OfficeFormat } from "@wasmoffice/wasm/assets";
import {
  A1_PATTERN,
  COLLABORATION_BATCH_SCHEMA,
  decoder,
  encoder,
  err,
  isFormat,
  isRecord,
  PPTX_KINDS,
  type CollaborationBatchOp,
  type CollaborationBatchPayload,
  type CollaborationCapability,
  type CollaborationGrant,
} from "./collaboration-types.js";

function assertKeys(
  obj: Record<string, unknown>,
  allowed: readonly string[],
  label: string,
): void {
  for (const key of Object.keys(obj)) {
    if (!allowed.includes(key))
      throw err("unsupported", `Unexpected field "${key}" in ${label}`);
  }
}
const reqStr = (
  o: Record<string, unknown>,
  k: string,
  label: string,
): string => {
  if (typeof o[k] !== "string" || (o[k] as string).length === 0)
    throw err("invalid-operation", `${label} requires non-empty string "${k}"`);
  return o[k] as string;
};
const optStr = (o: Record<string, unknown>, k: string): string | undefined =>
  typeof o[k] === "string" ? (o[k] as string) : undefined;
const reqInt = (
  o: Record<string, unknown>,
  k: string,
  min: number,
  label: string,
): number => {
  const v = o[k];
  if (typeof v !== "number" || !Number.isInteger(v) || v < min)
    throw err(
      "invalid-operation",
      `${label} requires integer "${k}" >= ${min}`,
    );
  return v;
};
export function normalizeA1Cell(cell: unknown): string {
  if (typeof cell !== "string")
    throw err("invalid-operation", "XLSX cell address must be a string");
  const norm = cell.trim().toUpperCase();
  if (!A1_PATTERN.test(norm))
    throw err("invalid-operation", `Invalid XLSX cell address: ${cell}`);
  return norm.replaceAll("$", "");
}

export function validateBatchOp(raw: unknown): CollaborationBatchOp {
  if (!isRecord(raw) || typeof raw.op !== "string")
    throw err("unsupported", "Each collaboration op must be an object");
  const label = raw.op;
  switch (label) {
    case "xlsxSetCell": {
      assertKeys(raw, ["op", "sheetId", "sheet", "cell", "value"], label);
      const val = raw.value;
      if (
        val !== null &&
        typeof val !== "string" &&
        typeof val !== "boolean" &&
        !(typeof val === "number" && Number.isFinite(val))
      ) {
        throw err("invalid-operation", "Invalid xlsxSetCell value");
      }
      return {
        op: label,
        ...(optStr(raw, "sheetId") !== undefined
          ? { sheetId: optStr(raw, "sheetId") }
          : {}),
        ...(optStr(raw, "sheet") !== undefined
          ? { sheet: optStr(raw, "sheet") }
          : {}),
        cell: normalizeA1Cell(raw.cell),
        value: val,
      };
    }
    case "xlsxSetFormula": {
      assertKeys(raw, ["op", "sheetId", "sheet", "cell", "formula"], label);
      const f = reqStr(raw, "formula", label).trim();
      return {
        op: label,
        ...(optStr(raw, "sheetId") !== undefined
          ? { sheetId: optStr(raw, "sheetId") }
          : {}),
        ...(optStr(raw, "sheet") !== undefined
          ? { sheet: optStr(raw, "sheet") }
          : {}),
        cell: normalizeA1Cell(raw.cell),
        formula: f.startsWith("=") ? f : `=${f}`,
      };
    }
    case "xlsxAddSheet": {
      assertKeys(
        raw,
        ["op", "sheetId", "name", "initialRows", "initialCols"],
        label,
      );
      const ir =
        typeof raw.initialRows === "number" && Number.isInteger(raw.initialRows)
          ? raw.initialRows
          : undefined;
      const ic =
        typeof raw.initialCols === "number" && Number.isInteger(raw.initialCols)
          ? raw.initialCols
          : undefined;
      return {
        op: label,
        sheetId: reqStr(raw, "sheetId", label),
        name: reqStr(raw, "name", label),
        ...(ir !== undefined ? { initialRows: ir } : {}),
        ...(ic !== undefined ? { initialCols: ic } : {}),
      };
    }
    case "xlsxRenameSheet":
      assertKeys(raw, ["op", "sheetId", "name"], label);
      return {
        op: label,
        sheetId: reqStr(raw, "sheetId", label),
        name: reqStr(raw, "name", label),
      };
    case "xlsxInsertRows":
    case "xlsxDeleteRows":
      assertKeys(raw, ["op", "sheetId", "index", "count"], label);
      return {
        op: label,
        sheetId: reqStr(raw, "sheetId", label),
        index: reqInt(raw, "index", 0, label),
        count: reqInt(raw, "count", 1, label),
      };
    case "docxInsertText":
      assertKeys(raw, ["op", "storyId", "utf16Offset", "text"], label);
      if (typeof raw.text !== "string")
        throw err("invalid-operation", "docxInsertText requires string text");
      return {
        op: label,
        ...(optStr(raw, "storyId") !== undefined
          ? { storyId: optStr(raw, "storyId") }
          : {}),
        utf16Offset: reqInt(raw, "utf16Offset", 0, label),
        text: raw.text,
      };
    case "docxDeleteText":
      assertKeys(raw, ["op", "storyId", "utf16Offset", "length"], label);
      return {
        op: label,
        ...(optStr(raw, "storyId") !== undefined
          ? { storyId: optStr(raw, "storyId") }
          : {}),
        utf16Offset: reqInt(raw, "utf16Offset", 0, label),
        length: reqInt(raw, "length", 0, label),
      };
    case "docxReplaceText":
      assertKeys(raw, ["op", "search", "replacement"], label);
      if (typeof raw.replacement !== "string")
        throw err(
          "invalid-operation",
          "docxReplaceText requires string replacement",
        );
      return {
        op: label,
        search: reqStr(raw, "search", label),
        replacement: raw.replacement,
      };
    case "docxCreateComment":
      assertKeys(
        raw,
        ["op", "threadId", "storyId", "startUtf16", "endUtf16", "body"],
        label,
      );
      if (typeof raw.body !== "string")
        throw err(
          "invalid-operation",
          "docxCreateComment requires string body",
        );
      return {
        op: label,
        threadId: reqStr(raw, "threadId", label),
        ...(optStr(raw, "storyId") !== undefined
          ? { storyId: optStr(raw, "storyId") }
          : {}),
        startUtf16: reqInt(raw, "startUtf16", 0, label),
        endUtf16: reqInt(raw, "endUtf16", 0, label),
        body: raw.body,
      };
    case "docxReplyComment":
      assertKeys(raw, ["op", "threadId", "replyId", "text"], label);
      if (typeof raw.text !== "string")
        throw err("invalid-operation", "docxReplyComment requires string text");
      return {
        op: label,
        threadId: reqStr(raw, "threadId", label),
        replyId: reqStr(raw, "replyId", label),
        text: raw.text,
      };
    case "pptxCreateNode": {
      assertKeys(
        raw,
        ["op", "nodeId", "kind", "parentId", "beforeId", "fill"],
        label,
      );
      if (typeof raw.kind !== "string" || !PPTX_KINDS.has(raw.kind))
        throw err("invalid-operation", "Invalid pptxCreateNode kind");
      return {
        op: label,
        nodeId: reqStr(raw, "nodeId", label),
        kind: raw.kind as
          | "slide"
          | "group"
          | "shape"
          | "connector"
          | "textbox"
          | "tablecell"
          | "image",
        ...(optStr(raw, "parentId") !== undefined
          ? { parentId: optStr(raw, "parentId") }
          : {}),
        ...(optStr(raw, "beforeId") !== undefined
          ? { beforeId: optStr(raw, "beforeId") }
          : {}),
        ...(optStr(raw, "fill") !== undefined
          ? { fill: optStr(raw, "fill") }
          : {}),
      };
    }
    case "pptxMoveNode":
      assertKeys(raw, ["op", "nodeId", "parentId", "beforeId"], label);
      return {
        op: label,
        nodeId: reqStr(raw, "nodeId", label),
        parentId: reqStr(raw, "parentId", label),
        ...(optStr(raw, "beforeId") !== undefined
          ? { beforeId: optStr(raw, "beforeId") }
          : {}),
      };
    case "pptxDeleteNode":
      assertKeys(raw, ["op", "nodeId"], label);
      return { op: label, nodeId: reqStr(raw, "nodeId", label) };
    case "pdfAddHighlight": {
      assertKeys(raw, ["op", "pageId", "rect", "text"], label);
      let rect: readonly [number, number, number, number] | undefined;
      if (raw.rect !== undefined) {
        if (
          !Array.isArray(raw.rect) ||
          raw.rect.length !== 4 ||
          !raw.rect.every((n) => typeof n === "number" && Number.isFinite(n))
        ) {
          throw err("invalid-operation", "Invalid pdfAddHighlight rect");
        }
        rect = [
          raw.rect[0] as number,
          raw.rect[1] as number,
          raw.rect[2] as number,
          raw.rect[3] as number,
        ];
      }
      return {
        op: label,
        pageId: reqStr(raw, "pageId", label),
        ...(rect !== undefined ? { rect } : {}),
        ...(optStr(raw, "text") !== undefined
          ? { text: optStr(raw, "text") }
          : {}),
      };
    }
    case "pdfSetFormField":
      assertKeys(raw, ["op", "fieldId", "value"], label);
      if (typeof raw.value !== "string")
        throw err("invalid-operation", "pdfSetFormField requires string value");
      return {
        op: label,
        fieldId: reqStr(raw, "fieldId", label),
        value: raw.value,
      };
    default:
      throw err("unsupported", `Unsupported collaboration op: ${label}`);
  }
}

export const neededCap = (op: CollaborationBatchOp): "comment" | "edit" =>
  op.op === "docxCreateComment" ||
  op.op === "docxReplyComment" ||
  op.op === "pdfAddHighlight"
    ? "comment"
    : "edit";
export const opFormat = (op: CollaborationBatchOp): OfficeFormat =>
  op.op.startsWith("xlsx")
    ? "xlsx"
    : op.op.startsWith("docx")
      ? "docx"
      : op.op.startsWith("pptx")
        ? "pptx"
        : "pdf";
export function opTarget(op: CollaborationBatchOp): string {
  switch (op.op) {
    case "xlsxSetCell":
    case "xlsxSetFormula":
      return `${op.sheetId ?? op.sheet ?? "sheet"}!${op.cell}`;
    case "xlsxAddSheet":
    case "xlsxRenameSheet":
    case "xlsxInsertRows":
    case "xlsxDeleteRows":
      return op.sheetId;
    case "docxInsertText":
    case "docxDeleteText":
      return op.storyId ?? "main";
    case "docxReplaceText":
      return "main";
    case "docxCreateComment":
    case "docxReplyComment":
      return `comment:${op.threadId}`;
    case "pptxCreateNode":
    case "pptxMoveNode":
    case "pptxDeleteNode":
      return op.nodeId;
    case "pdfAddHighlight":
      return op.pageId;
    case "pdfSetFormField":
      return op.fieldId;
  }
}

export function parseBatchPayload(
  bytes: Uint8Array,
  maxUpdateBytes: number,
  maxBatchSteps: number,
): CollaborationBatchPayload {
  if (bytes.byteLength === 0)
    throw err("unsupported", "Collaboration update payload is empty");
  if (bytes.byteLength > maxUpdateBytes)
    throw err(
      "limit-exceeded",
      `Collaboration update exceeds maxUpdateBytes (${maxUpdateBytes})`,
    );
  let raw: unknown;
  try {
    raw = JSON.parse(decoder.decode(bytes));
  } catch {
    throw err(
      "unsupported",
      "Cannot audit non-JSON collaboration update payload",
    );
  }
  if (!isRecord(raw))
    throw err("unsupported", "Collaboration update must be a JSON object");
  assertKeys(
    raw,
    ["schema", "format", "generation", "txId", "ops"],
    "collaboration batch",
  );
  if (raw.schema !== COLLABORATION_BATCH_SCHEMA)
    throw err(
      "unsupported",
      `Unsupported collaboration batch schema: ${String(raw.schema)}`,
    );
  if (!isFormat(raw.format))
    throw err(
      "unsupported",
      `Unsupported collaboration batch format: ${String(raw.format)}`,
    );
  const generation = reqStr(raw, "generation", "collaboration batch");
  const txId = reqStr(raw, "txId", "collaboration batch");
  if (!Array.isArray(raw.ops) || raw.ops.length === 0)
    throw err("invalid-operation", "Batch ops must be a non-empty array");
  if (raw.ops.length > maxBatchSteps)
    throw err(
      "limit-exceeded",
      `Batch op count (${raw.ops.length}) exceeds maxBatchSteps (${maxBatchSteps})`,
    );
  const ops = raw.ops.map(validateBatchOp);
  for (const op of ops) {
    if (opFormat(op) !== raw.format)
      throw err(
        "conflict",
        `Op "${op.op}" does not match batch format "${raw.format}"`,
      );
  }
  return {
    schema: COLLABORATION_BATCH_SCHEMA,
    format: raw.format,
    generation,
    txId,
    ops,
  };
}

/** Encode a deterministic semantic collaboration batch into UTF-8 bytes. */
export function encodeCollaborationBatch(
  batch: Omit<CollaborationBatchPayload, "schema">,
): Uint8Array {
  return encoder.encode(
    JSON.stringify({
      schema: COLLABORATION_BATCH_SCHEMA,
      format: batch.format,
      generation: batch.generation,
      txId: batch.txId,
      ops: batch.ops,
    }),
  );
}

export function assertGrantAllowsOps(
  grant: CollaborationGrant,
  replicaCaps: readonly CollaborationCapability[],
  expectedGen: string,
  ops: readonly CollaborationBatchOp[],
): void {
  if (grant.readOnly === true)
    throw err("forbidden", "Read-only grant cannot submit mutations");
  if (grant.generation !== undefined && grant.generation !== expectedGen)
    throw err(
      "wrong-generation",
      `Grant generation "${grant.generation}" does not match "${expectedGen}"`,
    );
  const effective = new Set(
    grant.capabilities.filter((cap) => replicaCaps.includes(cap)),
  );
  for (const op of ops) {
    const need = neededCap(op);
    if (
      need === "comment"
        ? !effective.has("comment") && !effective.has("edit")
        : !effective.has("edit")
    ) {
      throw err("forbidden", `Grant lacks "${need}" capability for ${op.op}`);
    }
  }
}
