import {
  AgentError,
  CORE_TOOL_DEFINITIONS,
  DEFAULT_WITHHELD_PATTERNS,
  measureSerializedBytes,
  type DeckSessionManager,
  ToolCatalog,
  type SkillRegistry,
  type ToolExecutionResult,
  type ToolFormat,
  type ToolPolicy,
  type ToolReceipt,
} from "@wasmoffice/agent-core";
import { Docx, Pptx, Xlsx, inspect } from "@wasmoffice/node";
import type { DocxCommand } from "@wasmoffice/docx/core";
import type { XlsxCommand } from "@wasmoffice/xlsx/core";
import type { PptxCommand } from "@wasmoffice/pptx/core";
import type { PdfCommand } from "@wasmoffice/pdf/core";
import { join } from "node:path";
import { registerDeckTools } from "./document-runtime-deck.js";
import { registerResourceTool } from "./document-runtime-resources.js";
import { ResourceLibrary } from "./resource-library.js";
import { defaultSkillsDir, readSkillReference } from "./skills-fs.js";
import {
  CONSERVATIVE_MAX_COUNT,
  assertOutputBudget,
  canonicalizeCommandsJson,
  conservativeReceiptId,
  createSessionCache,
  executeLocationPreview,
  externalRevisionOf,
  projectSummaryWithinBudget,
  readFingerprint,
  rewriteLocationRevision,
  storePendingPreview,
  takeVerifiedPendingCandidate,
  validateBatchCommands,
} from "./document-runtime-helpers.js";
import type { WorkspaceGuard } from "./workspace.js";

export interface DocumentRuntimeOptions {
  readonly workspace: WorkspaceGuard;
  readonly skills?: SkillRegistry | undefined;
  readonly catalog?: ToolCatalog | undefined;
  readonly policy?: Partial<ToolPolicy> | undefined;
  readonly nativeCliPath?: string | undefined;
  readonly fontPack?: string | undefined;
  readonly deckOutputDir?: string | undefined;
  readonly defaultRenderOutDir?: string | undefined;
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

function withExternalRevision(data: unknown, externalRev: number): unknown {
  if (isRecord(data) && typeof data.revision === "number") {
    return { ...data, revision: externalRev };
  }
  return data;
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
  const sessionCache = createSessionCache(workspace);
  const { withSession } = sessionCache;
  const decks = new Map<string, ManagedDeckState>();
  let receiptSeq = 1;
  const nextReceiptId = (): string => `rcpt_${receiptSeq++}`;
  const peekNextReceiptId = (): string => `rcpt_${receiptSeq}`;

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
    return await withSession(documentId, ctx.signal, async (entry) => {
      const { session } = entry;
      const callOpts =
        ctx.signal !== undefined ? { signal: ctx.signal } : undefined;
      const revision = session.revision;
      const externalRev = externalRevisionOf(entry);
      if (session instanceof Docx) {
        const cmd: DocxCommand = {
          operation: "outlineDocx",
          revision,
          ...(maxEntries !== undefined ? { maxEntries } : {}),
        };
        return {
          data: withExternalRevision(
            await session.execute(cmd, callOpts),
            externalRev,
          ),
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
          data: withExternalRevision(
            await session.execute(cmd, callOpts),
            externalRev,
          ),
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
          data: withExternalRevision(
            await session.execute(cmd, callOpts),
            externalRev,
          ),
          untrustedContent: true,
        };
      }
      const cmd: PdfCommand = {
        operation: "outlinePdf",
        revision,
        ...(maxEntries !== undefined ? { maxEntries } : {}),
      };
      return {
        data: withExternalRevision(
          await session.execute(cmd, callOpts),
          externalRev,
        ),
        untrustedContent: true,
      };
    });
  });

  registerIfMissing("read_blocks", async (args, ctx) => {
    const documentId = String(args.documentId);
    const offset = typeof args.offset === "number" ? args.offset : 0;
    const limit = typeof args.limit === "number" ? args.limit : 32;
    const page = typeof args.page === "number" ? args.page : undefined;
    return await withSession(documentId, ctx.signal, async (entry) => {
      const { session } = entry;
      const externalRev = externalRevisionOf(entry);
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
        blocks.push(rewriteLocationRevision(block, externalRev));
        index += 1;
      }
      return {
        data: {
          documentId,
          format: session.format,
          revision: externalRev,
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
    return await withSession(documentId, ctx.signal, async (entry) => {
      const { session } = entry;
      const externalRev = externalRevisionOf(entry);
      const hits: unknown[] = [];
      const stream = session.searchText(query, {
        ...(matchCase !== undefined ? { matchCase } : {}),
        limit: maxHits,
        ...(ctx.signal !== undefined ? { signal: ctx.signal } : {}),
      });
      for await (const hit of stream) {
        hits.push(rewriteLocationRevision(hit, externalRev));
        if (hits.length >= maxHits) break;
      }
      return {
        data: {
          documentId,
          format: session.format,
          revision: externalRev,
          query,
          hits,
        },
        untrustedContent: true,
      };
    });
  });

  registerIfMissing("get_location_preview", async (args, ctx) => {
    return await executeLocationPreview(sessionCache, args, ctx.signal);
  });

  registerIfMissing("audit_document", async (args, ctx) => {
    const documentId = String(args.documentId);
    return await withSession(documentId, ctx.signal, async (entry) => {
      const { session } = entry;
      const externalRev = externalRevisionOf(entry);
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
          revision: externalRev,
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
      async (entry, fullPath) => {
        const { session } = entry;
        if (!(session instanceof Docx) && !(session instanceof Pptx)) {
          throw new AgentError(
            "INVALID_INPUT",
            `replace_text supports only docx and pptx (got ${session.format})`,
          );
        }
        const currentRev = externalRevisionOf(entry);
        if (expectedRev !== currentRev) {
          throw new AgentError(
            "STALE_REVISION",
            `Document revision changed (expected ${expectedRev}, current ${currentRev})`,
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
              revision: currentRev,
              estimatedMatches: matches,
            },
          };
        }
        await workspace.resolveWritePath(fullPath);
        const projectedTimestamp = clock();
        // Use conservative upper-bound widths so budget failures reject before mutating memory.
        const maxProjectedCount = Math.max(
          expectedRev + 1,
          CONSERVATIVE_MAX_COUNT,
        );
        const projectedReceipt: ToolReceipt = {
          receiptId: conservativeReceiptId(peekNextReceiptId()),
          committed: true,
          revision: maxProjectedCount,
          summary: `Replaced ${CONSERVATIVE_MAX_COUNT} occurrence(s) in ${documentId}`,
          appliedSteps: CONSERVATIVE_MAX_COUNT,
          undoable: false,
          timestamp: projectedTimestamp,
        };
        assertOutputBudget(
          {
            documentId,
            dryRun: false,
            committed: true,
            revision: maxProjectedCount,
            replacements: CONSERVATIVE_MAX_COUNT,
            receipt: projectedReceipt,
          },
          ctx.policy.maxOutputBytes,
          "replace_text",
        );

        const beforeSessionRev = session.revision;
        let mutated = false;
        let saving = false;
        let inCommitCall = false;
        try {
          inCommitCall = true;
          const res = await session.replaceAllText(search, replacement, {
            ...(matchCase !== undefined ? { matchCase } : {}),
            ...(wholeWord !== undefined ? { wholeWord } : {}),
            ...(ctx.signal !== undefined ? { signal: ctx.signal } : {}),
          });
          inCommitCall = false;
          mutated =
            res.replacements > 0 || session.revision !== beforeSessionRev;
          const newExternalRev = entry.revisionOffset + res.revision;
          sessionCache.recordRevision(entry);
          const willBeUndoable =
            (res.replacements > 0 || entry.hasUndoHistory) &&
            sessionCache.isCurrent(entry);
          const receipt = makeReceipt(
            nextReceiptId,
            () => projectedTimestamp,
            newExternalRev,
            `Replaced ${res.replacements} occurrence(s) in ${documentId}`,
            { appliedSteps: res.replacements, undoable: willBeUndoable },
          );
          const responseData = {
            documentId,
            dryRun: false,
            committed: true,
            revision: newExternalRev,
            replacements: res.replacements,
            receipt,
          };
          assertOutputBudget(
            responseData,
            ctx.policy.maxOutputBytes,
            "replace_text",
          );
          saving = true;
          await session.save(fullPath, {
            overwrite: true,
            ...(ctx.signal !== undefined ? { signal: ctx.signal } : {}),
          });
          saving = false;
          entry.fingerprint = await readFingerprint(fullPath);
          if (res.replacements > 0) {
            entry.hasUndoHistory = true;
            entry.pendingPreviews.clear();
          }
          return {
            data: responseData,
            receipt,
          };
        } catch (error) {
          if (
            mutated ||
            saving ||
            session.revision !== beforeSessionRev ||
            (inCommitCall && ctx.signal?.aborted === true)
          ) {
            await sessionCache.evictAndClose(entry);
          }
          throw error;
        }
      },
    );
  });

  // Note: ordinary writes validate against the monotonic external revision
  // (revisionOffset + session.revision), which advances across reloads and
  // evictions so stale revisions cannot hit a reloaded file. Candidate
  // confirmations additionally bind an opaque runtime token to
  // sessionGeneration, documentId, fullPath, label, and canonical commands JSON.
  registerIfMissing("apply_batch", async (args, ctx) => {
    const documentId = String(args.documentId);
    const expectedRev = Number(args.revision);
    const label = String(args.label);
    const commands = Array.isArray(args.commands) ? args.commands : [];
    const dryRun = args.dryRun === true;
    const candidateId =
      typeof args.candidateId === "string" ? args.candidateId : undefined;

    return await withSession(
      documentId,
      ctx.signal,
      async (entry, fullPath) => {
        const { session } = entry;
        const currentRev = externalRevisionOf(entry);
        if (expectedRev !== currentRev) {
          throw new AgentError(
            "STALE_REVISION",
            `Document revision changed (expected ${expectedRev}, current ${currentRev})`,
          );
        }
        const addCommands = (tx: {
          add: (
            cmd: Record<string, unknown> & { readonly operation: string },
          ) => unknown;
        }): void => {
          validateBatchCommands(commands);
          for (const cmd of commands) {
            tx.add(
              cmd as Record<string, unknown> & { readonly operation: string },
            );
          }
        };
        const callOpts =
          ctx.signal !== undefined ? { signal: ctx.signal } : undefined;
        if (dryRun) {
          validateBatchCommands(commands);
          const canonicalCommandsJson = canonicalizeCommandsJson(commands);
          const preview = await session.previewTransaction(
            label,
            addCommands,
            callOpts,
          );
          const stored = storePendingPreview(entry, preview, {
            documentId,
            fullPath,
            label,
            canonicalCommandsJson,
          });
          return {
            data: {
              documentId,
              dryRun: true,
              committed: false,
              changed: preview.changed,
              revision: entry.revisionOffset + preview.revision,
              appliedSteps: preview.appliedSteps,
              ...(stored !== undefined ? { candidateId: stored.token } : {}),
              summary: preview.summary,
            },
          };
        }

        await workspace.resolveWritePath(fullPath);
        const projectedTimestamp = clock();
        const maxProjectedCount = Math.max(
          expectedRev + 1,
          commands.length,
          CONSERVATIVE_MAX_COUNT,
        );
        const projectedReceipt: ToolReceipt = {
          receiptId: conservativeReceiptId(peekNextReceiptId()),
          committed: true,
          revision: maxProjectedCount,
          summary: `Committed batch "${label}" (${maxProjectedCount} step(s)) to ${documentId}`,
          appliedSteps: maxProjectedCount,
          undoable: false,
          timestamp: projectedTimestamp,
        };
        const minimalProjected = {
          documentId,
          dryRun: false,
          committed: true,
          changed: true,
          revision: maxProjectedCount,
          appliedSteps: maxProjectedCount,
          receipt: projectedReceipt,
        };
        assertOutputBudget(
          minimalProjected,
          ctx.policy.maxOutputBytes,
          "apply_batch",
        );

        const beforeSessionRev = session.revision;
        let mutated = false;
        let saving = false;
        let inCommitCall = false;
        try {
          let txRes;
          if (candidateId !== undefined) {
            validateBatchCommands(commands);
            const canonicalCommandsJson = canonicalizeCommandsJson(commands);
            const pending = takeVerifiedPendingCandidate(entry, {
              candidateId,
              documentId,
              fullPath,
              label,
              canonicalCommandsJson,
            });
            inCommitCall = true;
            txRes = await session.commitPreview(pending.preview, callOpts);
            inCommitCall = false;
            mutated = txRes.changed || session.revision !== beforeSessionRev;
          } else {
            validateBatchCommands(commands);
            inCommitCall = true;
            txRes = await session.transaction(label, addCommands, callOpts);
            inCommitCall = false;
            mutated = txRes.changed || session.revision !== beforeSessionRev;
          }
          if (!txRes.committed) {
            throw new AgentError(
              "TOOL_FAILED",
              `Batch "${label}" did not commit`,
            );
          }
          const newExternalRev = entry.revisionOffset + txRes.revision;
          sessionCache.recordRevision(entry);
          const willBeUndoable =
            (txRes.changed || entry.hasUndoHistory) &&
            sessionCache.isCurrent(entry);
          const receipt = makeReceipt(
            nextReceiptId,
            () => projectedTimestamp,
            newExternalRev,
            `Committed batch "${label}" (${txRes.appliedSteps} step(s)) to ${documentId}`,
            { appliedSteps: txRes.appliedSteps, undoable: willBeUndoable },
          );
          const baseData: Record<string, unknown> = {
            documentId,
            dryRun: false,
            committed: true,
            changed: txRes.changed,
            revision: newExternalRev,
            appliedSteps: txRes.appliedSteps,
            receipt,
          };
          const baseBytes = measureSerializedBytes(baseData);
          assertOutputBudget(
            baseData,
            ctx.policy.maxOutputBytes,
            "apply_batch",
          );
          const projectedSummary = projectSummaryWithinBudget(
            txRes.summary,
            ctx.policy.maxOutputBytes - baseBytes - 12,
          );
          const responseData =
            projectedSummary !== undefined
              ? { ...baseData, summary: projectedSummary }
              : baseData;
          saving = true;
          await session.save(fullPath, {
            overwrite: true,
            ...(ctx.signal !== undefined ? { signal: ctx.signal } : {}),
          });
          saving = false;
          entry.fingerprint = await readFingerprint(fullPath);
          if (txRes.changed) {
            entry.hasUndoHistory = true;
            entry.pendingPreviews.clear();
          }
          return {
            data: responseData,
            receipt,
          };
        } catch (error) {
          if (
            mutated ||
            saving ||
            session.revision !== beforeSessionRev ||
            (inCommitCall && ctx.signal?.aborted === true)
          ) {
            await sessionCache.evictAndClose(entry);
          }
          throw error;
        }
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

    return await withSession(documentId, ctx.signal, async ({ session }) => {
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
    if (
      typeof args.relativePath === "string" &&
      args.relativePath.trim().length > 0
    ) {
      const relPath = args.relativePath.trim();
      const skillsRoot = defaultSkillsDir();
      const skillDir = join(skillsRoot, entry.name);
      const content = await readSkillReference(skillDir, relPath);
      return {
        data: {
          id: entry.id,
          name: entry.name,
          relativePath: relPath,
          content,
        },
      };
    }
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

  const resources = new ResourceLibrary({ skillsDir: defaultSkillsDir() });
  registerResourceTool({ workspace, resources, registerIfMissing });

  registerDeckTools({
    workspace,
    decks,
    resources,
    deckOutputDir: options.deckOutputDir,
    defaultRenderOutDir: options.defaultRenderOutDir,
    nativeCliPath: options.nativeCliPath,
    fontPack: options.fontPack,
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
    await sessionCache.dispose();
  };

  return {
    catalog,
    workspace,
    decks,
    buildPolicy,
    dispose,
  };
}
