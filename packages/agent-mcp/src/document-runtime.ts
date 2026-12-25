import {
  AgentError,
  CORE_TOOL_DEFINITIONS,
  DEFAULT_WITHHELD_PATTERNS,
  type DeckSessionManager,
  ToolCatalog,
  type SkillRegistry,
  type ToolExecutionResult,
  type ToolFormat,
  type ToolPolicy,
  type ToolReceipt,
} from "@wasmoffice/agent-core";
import {
  Docx,
  Pptx,
  Xlsx,
  inspect,
  openDocument,
  type OfficeDocumentSession,
} from "@wasmoffice/node";
import type { DocxCommand } from "@wasmoffice/docx/core";
import type { XlsxCommand } from "@wasmoffice/xlsx/core";
import type { PptxCommand } from "@wasmoffice/pptx/core";
import type { PdfCommand } from "@wasmoffice/pdf/core";
import { registerDeckTools } from "./document-runtime-deck.js";
import { inferFormatFromPath, type WorkspaceGuard } from "./workspace.js";

export interface DocumentRuntimeOptions {
  readonly workspace: WorkspaceGuard;
  readonly skills?: SkillRegistry | undefined;
  readonly catalog?: ToolCatalog | undefined;
  readonly policy?: Partial<ToolPolicy> | undefined;
  readonly nativeCliPath?: string | undefined;
  readonly fontDir?: string | undefined;
  readonly deckOutputDir?: string | undefined;
  readonly clock?: (() => string) | undefined;
}

export interface ManagedDeckState {
  readonly deckId: string;
  readonly manager: DeckSessionManager;
  pptxBytes?: Uint8Array | undefined;
  outputPath?: string | undefined;
  documentId?: string | undefined;
  revision: number;
}

export interface DocumentRuntime {
  readonly catalog: ToolCatalog;
  readonly workspace: WorkspaceGuard;
  readonly decks: ReadonlyMap<string, ManagedDeckState>;
  buildPolicy(overrides?: Partial<ToolPolicy>): Promise<ToolPolicy>;
  dispose(): Promise<void>;
}

const DEFAULT_MAX_OUTPUT_BYTES = 8 * 1024 * 1024;
const DEFAULT_MAX_TOOL_TIMEOUT_MS = 60_000;

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function extractTextFromBlock(block: unknown): string {
  if (!isRecord(block)) return "";
  if (typeof block.text === "string") return block.text;
  return "";
}

function findWithheldMarker(text: string): string | null {
  for (const re of DEFAULT_WITHHELD_PATTERNS) {
    if (re.test(text)) return re.source;
  }
  return null;
}

function makeReceipt(
  nextId: () => string,
  clock: () => string,
  revision: number,
  summary: string,
  options?: {
    readonly appliedSteps?: number | undefined;
    readonly undoable?: boolean | undefined;
  },
): ToolReceipt {
  return {
    receiptId: nextId(),
    committed: true,
    revision,
    summary,
    ...(options?.appliedSteps !== undefined
      ? { appliedSteps: options.appliedSteps }
      : {}),
    ...(options?.undoable !== undefined ? { undoable: options.undoable } : {}),
    timestamp: clock(),
  };
}

/**
 * Create a concrete Node.js document/deck runtime binding real `@wasmoffice/node`
 * handlers to every tool in `CORE_TOOL_DEFINITIONS`.
 */
export function createDocumentRuntime(
  options: DocumentRuntimeOptions,
): DocumentRuntime {
  const { workspace, skills } = options;
  const catalog = options.catalog ?? new ToolCatalog();
  const clock = options.clock ?? (() => new Date().toISOString());
  const openSessions = new Set<OfficeDocumentSession>();
  const decks = new Map<string, ManagedDeckState>();
  let receiptSeq = 1;
  const nextReceiptId = (): string => `rcpt_${receiptSeq++}`;

  const withSession = async <T>(
    documentId: string,
    signal: AbortSignal | undefined,
    fn: (session: OfficeDocumentSession, fullPath: string) => Promise<T>,
  ): Promise<T> => {
    const fullPath = await workspace.resolveReadPath(documentId);
    const fmt = inferFormatFromPath(fullPath);
    if (fmt === "unknown") {
      throw new AgentError(
        "INVALID_INPUT",
        `Unsupported document format: ${documentId}`,
      );
    }
    const openOpts = signal !== undefined ? { signal } : undefined;
    const session = await openDocument(fullPath, openOpts);
    openSessions.add(session);
    try {
      return await fn(session, fullPath);
    } finally {
      openSessions.delete(session);
      await session.close();
    }
  };

  const registerIfMissing = (
    name: string,
    handler: (
      args: Readonly<Record<string, unknown>>,
      context: {
        readonly policy: ToolPolicy;
        readonly signal?: AbortSignal | undefined;
      },
    ) => Promise<ToolExecutionResult>,
  ): void => {
    const def = CORE_TOOL_DEFINITIONS.find((d) => d.name === name);
    if (!def) {
      throw new AgentError(
        "INVALID_INPUT",
        `Unknown core tool definition: ${name}`,
      );
    }
    if (!catalog.has(name)) {
      catalog.register(def, handler);
    }
  };

  registerIfMissing("list_documents", async (args) => {
    const filterFmt = typeof args.format === "string" ? args.format : undefined;
    const docs = await workspace.listDocuments();
    const filtered = filterFmt
      ? docs.filter((d) => d.format === filterFmt)
      : docs;
    return {
      data: {
        documents: filtered.map((d) => ({
          id: d.id,
          name: d.relativePath,
          format: d.format,
          sizeBytes: d.sizeBytes,
        })),
      },
    };
  });

  registerIfMissing("inspect_document", async (args, ctx) => {
    const documentId = String(args.documentId);
    const mode = args.mode === "full" ? "full" : "quick";
    const fullPath = await workspace.resolveReadPath(documentId);
    const report = await inspect(fullPath, {
      mode,
      ...(ctx.signal !== undefined ? { signal: ctx.signal } : {}),
    });
    return { data: report };
  });

  registerIfMissing("get_outline", async (args, ctx) => {
    const documentId = String(args.documentId);
    const maxEntries =
      typeof args.maxItems === "number" ? args.maxItems : undefined;
    return await withSession(documentId, ctx.signal, async (session) => {
      const callOpts =
        ctx.signal !== undefined ? { signal: ctx.signal } : undefined;
      const revision = session.revision;
      if (session instanceof Docx) {
        const cmd: DocxCommand = {
          operation: "outlineDocx",
          revision,
          ...(maxEntries !== undefined ? { maxEntries } : {}),
        };
        return {
          data: await session.execute(cmd, callOpts),
          untrustedContent: true,
        };
      }
      if (session instanceof Xlsx) {
        const cmd: XlsxCommand = {
          operation: "outlineXlsx",
          revision,
          ...(maxEntries !== undefined ? { maxEntries } : {}),
        };
        return {
          data: await session.execute(cmd, callOpts),
          untrustedContent: true,
        };
      }
      if (session instanceof Pptx) {
        const cmd: PptxCommand = {
          operation: "outlinePptx",
          revision,
          ...(maxEntries !== undefined ? { maxEntries } : {}),
        };
        return {
          data: await session.execute(cmd, callOpts),
          untrustedContent: true,
        };
      }
      const cmd: PdfCommand = {
        operation: "outlinePdf",
        revision,
        ...(maxEntries !== undefined ? { maxEntries } : {}),
      };
      return {
        data: await session.execute(cmd, callOpts),
        untrustedContent: true,
      };
    });
  });

  registerIfMissing("read_blocks", async (args, ctx) => {
    const documentId = String(args.documentId);
    const offset = typeof args.offset === "number" ? args.offset : 0;
    const limit = typeof args.limit === "number" ? args.limit : 32;
    const page = typeof args.page === "number" ? args.page : undefined;
    return await withSession(documentId, ctx.signal, async (session) => {
      const blocks: unknown[] = [];
      let index = 0;
      let hasMore = false;
      const iter = session.blocks({
        ...(page !== undefined
          ? { startPage: page + 1, startSlide: page + 1 }
          : {}),
        ...(ctx.signal !== undefined ? { signal: ctx.signal } : {}),
      });
      for await (const block of iter) {
        if (index < offset) {
          index += 1;
          continue;
        }
        if (blocks.length >= limit) {
          hasMore = true;
          break;
        }
        blocks.push(block);
        index += 1;
      }
      return {
        data: {
          documentId,
          format: session.format,
          revision: session.revision,
          offset,
          limit,
          hasMore,
          blocks,
        },
        untrustedContent: true,
      };
    });
  });

  registerIfMissing("search_text", async (args, ctx) => {
    const documentId = String(args.documentId);
    const query = String(args.query);
    const matchCase =
      typeof args.matchCase === "boolean" ? args.matchCase : undefined;
    const maxHits = typeof args.maxHits === "number" ? args.maxHits : 50;
    return await withSession(documentId, ctx.signal, async (session) => {
      const hits: unknown[] = [];
      const stream = session.searchText(query, {
        ...(matchCase !== undefined ? { matchCase } : {}),
        limit: maxHits,
        ...(ctx.signal !== undefined ? { signal: ctx.signal } : {}),
      });
      for await (const hit of stream) {
        hits.push(hit);
        if (hits.length >= maxHits) break;
      }
      return {
        data: {
          documentId,
          format: session.format,
          revision: session.revision,
          query,
          hits,
        },
        untrustedContent: true,
      };
    });
  });

  registerIfMissing("get_location_preview", async (args, ctx) => {
    const documentId = String(args.documentId);
    const requestedRev = Number(args.revision);
    const targetPage = typeof args.page === "number" ? args.page : undefined;
    return await withSession(documentId, ctx.signal, async (session) => {
      if (requestedRev !== session.revision) {
        throw new AgentError(
          "STALE_CITATION",
          `Citation revision ${requestedRev} does not match current revision ${session.revision}`,
          { details: { expected: session.revision, actual: requestedRev } },
        );
      }
      let preview = "";
      let checked = 0;
      for await (const block of session.blocks({
        ...(targetPage !== undefined
          ? { startPage: targetPage + 1, startSlide: targetPage + 1 }
          : {}),
        ...(ctx.signal !== undefined ? { signal: ctx.signal } : {}),
      })) {
        const text = extractTextFromBlock(block);
        if (text.length > 0) {
          preview = text.slice(0, 500);
          break;
        }
        checked += 1;
        if (checked >= 20) break;
      }
      return {
        data: {
          documentId,
          revision: session.revision,
          preview,
        },
        untrustedContent: true,
      };
    });
  });

  registerIfMissing("audit_document", async (args, ctx) => {
    const documentId = String(args.documentId);
    return await withSession(documentId, ctx.signal, async (session) => {
      const report = await session.inspect({
        mode: "full",
        ...(ctx.signal !== undefined ? { signal: ctx.signal } : {}),
      });
      const findings: {
        code: string;
        severity: "warning" | "error";
        message: string;
      }[] = [];
      for (const risk of report.risks) {
        findings.push({
          code: risk.kind,
          severity: "warning",
          message: risk.message,
        });
      }
      let scanned = 0;
      let withheldHits = 0;
      for await (const block of session.blocks(
        ctx.signal !== undefined ? { signal: ctx.signal } : undefined,
      )) {
        const text = extractTextFromBlock(block);
        if (text.length > 0 && findWithheldMarker(text) !== null) {
          withheldHits += 1;
        }
        scanned += 1;
        if (scanned >= 200) break;
      }
      if (withheldHits > 0) {
        findings.push({
          code: "withheld-content-detected",
          severity: "error",
          message: `Detected ${withheldHits} block(s) containing withheld/redacted markers`,
        });
      }
      return {
        data: {
          documentId,
          format: session.format,
          revision: session.revision,
          status: report.status,
          scannedBlocks: scanned,
          screenshotSafe: withheldHits === 0,
          findings,
        },
      };
    });
  });

  registerIfMissing("replace_text", async (args, ctx) => {
    const documentId = String(args.documentId);
    const expectedRev = Number(args.revision);
    const search = String(args.search);
    const replacement = String(args.replacement);
    const matchCase =
      typeof args.matchCase === "boolean" ? args.matchCase : undefined;
    const wholeWord =
      typeof args.wholeWord === "boolean" ? args.wholeWord : undefined;
    const dryRun = args.dryRun === true;

    return await withSession(
      documentId,
      ctx.signal,
      async (session, fullPath) => {
        if (!(session instanceof Docx) && !(session instanceof Pptx)) {
          throw new AgentError(
            "INVALID_INPUT",
            `replace_text supports only docx and pptx (got ${session.format})`,
          );
        }
        if (expectedRev !== session.revision) {
          throw new AgentError(
            "STALE_REVISION",
            `Document revision changed (expected ${expectedRev}, current ${session.revision})`,
          );
        }
        if (dryRun) {
          let matches = 0;
          for await (const _hit of session.searchText(search, {
            ...(matchCase !== undefined ? { matchCase } : {}),
            limit: 200,
            ...(ctx.signal !== undefined ? { signal: ctx.signal } : {}),
          })) {
            matches += 1;
          }
          return {
            data: {
              documentId,
              dryRun: true,
              committed: false,
              revision: session.revision,
              estimatedMatches: matches,
            },
          };
        }
        await workspace.resolveWritePath(fullPath);
        const res = await session.replaceAllText(search, replacement, {
          ...(matchCase !== undefined ? { matchCase } : {}),
          ...(wholeWord !== undefined ? { wholeWord } : {}),
          ...(ctx.signal !== undefined ? { signal: ctx.signal } : {}),
        });
        await session.save(fullPath, {
          overwrite: true,
          ...(ctx.signal !== undefined ? { signal: ctx.signal } : {}),
        });
        const receipt = makeReceipt(
          nextReceiptId,
          clock,
          res.revision,
          `Replaced ${res.replacements} occurrence(s) in ${documentId}`,
          { appliedSteps: res.replacements, undoable: true },
        );
        return {
          data: {
            documentId,
            dryRun: false,
            committed: true,
            revision: res.revision,
            replacements: res.replacements,
            receipt,
          },
          receipt,
        };
      },
    );
  });

  registerIfMissing("apply_batch", async (args, ctx) => {
    const documentId = String(args.documentId);
    const expectedRev = Number(args.revision);
    const label = String(args.label);
    const commands = Array.isArray(args.commands) ? args.commands : [];
    const dryRun = args.dryRun === true;

    return await withSession(
      documentId,
      ctx.signal,
      async (session, fullPath) => {
        if (expectedRev !== session.revision) {
          throw new AgentError(
            "STALE_REVISION",
            `Document revision changed (expected ${expectedRev}, current ${session.revision})`,
          );
        }
        const addCommands = (tx: {
          add: (
            cmd: Record<string, unknown> & { readonly operation: string },
          ) => unknown;
        }): void => {
          for (const cmd of commands) {
            if (
              !isRecord(cmd) ||
              typeof cmd.operation !== "string" ||
              cmd.operation.length === 0
            ) {
              throw new AgentError(
                "INVALID_INPUT",
                'Each batch command must be an object with a non-empty string "operation"',
              );
            }
            tx.add(
              cmd as Record<string, unknown> & { readonly operation: string },
            );
          }
        };
        const callOpts =
          ctx.signal !== undefined ? { signal: ctx.signal } : undefined;
        if (dryRun) {
          const preview = await session.previewTransaction(
            label,
            addCommands,
            callOpts,
          );
          return {
            data: {
              documentId,
              dryRun: true,
              committed: false,
              changed: preview.changed,
              revision: preview.revision,
              appliedSteps: preview.appliedSteps,
              candidateId: preview.candidateId,
              summary: preview.summary,
            },
          };
        }
        await workspace.resolveWritePath(fullPath);
        const txRes = await session.transaction(label, addCommands, callOpts);
        if (!txRes.committed) {
          throw new AgentError(
            "TOOL_FAILED",
            `Batch "${label}" did not commit`,
          );
        }
        await session.save(fullPath, {
          overwrite: true,
          ...(ctx.signal !== undefined ? { signal: ctx.signal } : {}),
        });
        const receipt = makeReceipt(
          nextReceiptId,
          clock,
          txRes.revision,
          `Committed batch "${label}" (${txRes.appliedSteps} step(s)) to ${documentId}`,
          { appliedSteps: txRes.appliedSteps, undoable: true },
        );
        return {
          data: {
            documentId,
            dryRun: false,
            committed: true,
            changed: txRes.changed,
            revision: txRes.revision,
            appliedSteps: txRes.appliedSteps,
            summary: txRes.summary,
            receipt,
          },
          receipt,
        };
      },
    );
  });

  registerIfMissing("render_slide", async (args, ctx) => {
    const documentId = String(args.documentId);
    const pageIndex = Number(args.page);
    const maxWidth = typeof args.maxWidth === "number" ? args.maxWidth : 1024;
    const maxHeight =
      typeof args.maxHeight === "number" ? args.maxHeight : 1024;
    const maxEdge = Math.min(maxWidth, maxHeight);

    return await withSession(documentId, ctx.signal, async (session) => {
      // Scan target page blocks for withheld markers before rendering any screenshot.
      let scanned = 0;
      for await (const block of session.blocks({
        startPage: pageIndex + 1,
        startSlide: pageIndex + 1,
        ...(ctx.signal !== undefined ? { signal: ctx.signal } : {}),
      })) {
        const text = extractTextFromBlock(block);
        const hit = text.length > 0 ? findWithheldMarker(text) : null;
        if (hit !== null) {
          throw new AgentError(
            "REDACTED_SCREENSHOT_BLOCKED",
            `Screenshot blocked on page ${pageIndex} due to withheld marker`,
            { details: { documentId, page: pageIndex } },
          );
        }
        scanned += 1;
        if (scanned >= 64) break;
      }

      const target =
        session instanceof Pptx
          ? { kind: "slide" as const, slide: pageIndex + 1 }
          : session instanceof Xlsx
            ? {
                kind: "sheetPage" as const,
                sheetId: (await session.sheets())[0]?.id ?? "sheet1",
                page: pageIndex + 1,
              }
            : { kind: "page" as const, page: pageIndex + 1 };

      const img = await session.render({
        target,
        output: "png",
        background: "white",
        maxEdge,
        ...(ctx.signal !== undefined ? { signal: ctx.signal } : {}),
      });
      return {
        data: {
          documentId,
          format: session.format,
          page: pageIndex,
          width: img.width,
          height: img.height,
          mimeType: "image/png",
          dataBase64: Buffer.from(img.bytes).toString("base64"),
        },
      };
    });
  });

  registerIfMissing("get_skill", async (args) => {
    if (!skills) {
      throw new AgentError("INVALID_INPUT", "No skill registry configured");
    }
    const skillName = String(args.skill);
    const entry = skills.load(skillName);
    return {
      data: {
        id: entry.id,
        name: entry.name,
        description: entry.description,
        body: entry.body,
        references: entry.references ?? [],
      },
    };
  });

  registerDeckTools({
    workspace,
    decks,
    deckOutputDir: options.deckOutputDir,
    nativeCliPath: options.nativeCliPath,
    fontDir: options.fontDir,
    registerIfMissing,
    makeReceipt: (revision, summary, receiptOptions) =>
      makeReceipt(nextReceiptId, clock, revision, summary, receiptOptions),
  });

  const buildPolicy = async (
    overrides?: Partial<ToolPolicy>,
  ): Promise<ToolPolicy> => {
    const docs = await workspace.listDocuments();
    const docIds = docs.map((d) => d.id);
    const baseFormats: readonly ToolFormat[] = ["docx", "xlsx", "pptx", "pdf"];
    return {
      allowedCapabilities: overrides?.allowedCapabilities ??
        options.policy?.allowedCapabilities ?? [
          "docx",
          "xlsx",
          "pptx",
          "pdf",
          "render",
          "deck",
          "skill",
          "audit",
        ],
      allowedFormats:
        overrides?.allowedFormats ??
        options.policy?.allowedFormats ??
        baseFormats,
      allowedDocumentIds:
        overrides?.allowedDocumentIds ??
        options.policy?.allowedDocumentIds ??
        docIds,
      workspaceRoot: workspace.rootDir,
      allowWrites:
        overrides?.allowWrites ??
        options.policy?.allowWrites ??
        workspace.allowWrites,
      allowNetwork:
        overrides?.allowNetwork ?? options.policy?.allowNetwork ?? false,
      allowScreenshots:
        overrides?.allowScreenshots ??
        options.policy?.allowScreenshots ??
        false,
      maxOutputBytes:
        overrides?.maxOutputBytes ??
        options.policy?.maxOutputBytes ??
        DEFAULT_MAX_OUTPUT_BYTES,
      maxToolTimeoutMs:
        overrides?.maxToolTimeoutMs ??
        options.policy?.maxToolTimeoutMs ??
        DEFAULT_MAX_TOOL_TIMEOUT_MS,
    };
  };

  const dispose = async (): Promise<void> => {
    const sessions = [...openSessions];
    openSessions.clear();
    await Promise.allSettled(sessions.map((s) => s.close()));
  };

  return {
    catalog,
    workspace,
    decks,
    buildPolicy,
    dispose,
  };
}
