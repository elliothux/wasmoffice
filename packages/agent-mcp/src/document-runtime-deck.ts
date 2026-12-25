import { writeFile } from "node:fs/promises";
import { join } from "node:path";
import {
  AgentError,
  DeckSessionManager,
  type DeckOutline,
  type DeckOutlinePage,
  type DeckPageSpec,
  type DeckPageType,
  type ToolExecutionResult,
  type ToolReceipt,
} from "@wasmoffice/agent-core";
import {
  buildDeckPptx,
  renderDeckSlides,
  replaceDeckSlideInPptx,
} from "./deck-pptx.js";
import type { ManagedDeckState } from "./document-runtime.js";
import type { WorkspaceGuard } from "./workspace.js";

const DIVERSE_CONTENT_LAYOUTS: readonly string[] = [
  "executive_kpi_cards",
  "split_comparison",
  "process_steps",
  "hub_and_spoke",
  "horizontal_timeline",
  "numbered_editorial_list",
  "comparison_table",
  "chart_with_insight_card",
];

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function isDeckElement(
  value: Record<string, unknown>,
): value is DeckPageSpec["elements"][number] & Record<string, unknown> {
  return (
    typeof value.type === "string" &&
    typeof value.x === "number" &&
    typeof value.y === "number" &&
    typeof value.w === "number" &&
    (value.type === "row" ||
      value.type === "column" ||
      typeof value.h === "number")
  );
}

function toDeckPageSpec(
  title: string,
  rawElements: readonly unknown[],
  fallbackType: DeckPageType = "content",
  fallbackLayout = "blank",
): DeckPageSpec {
  const elements: DeckPageSpec["elements"] = [];
  for (const item of rawElements) {
    if (!isRecord(item) || !isDeckElement(item)) {
      throw new AgentError(
        "INVALID_INPUT",
        'Each deck element must be an object with "type", "x", "y", "w", and "h" (or row/column container)',
      );
    }
    elements.push(item);
  }
  return { title, type: fallbackType, layout: fallbackLayout, elements };
}

function buildOutlineFromTitles(
  title: string,
  titles: readonly string[],
): DeckOutline {
  const pages: DeckOutlinePage[] = titles.map((rawTitle, idx) => {
    const cleanTitle = rawTitle.trim() || `Slide ${idx + 1}`;
    let pageType: DeckPageType;
    let layout: string;
    if (idx === 0) {
      pageType = "cover";
      layout = "cover_typography_hero";
    } else if (titles.length > 1 && idx === titles.length - 1) {
      pageType = "closing";
      layout = "closing_summary";
    } else {
      pageType = "content";
      layout =
        DIVERSE_CONTENT_LAYOUTS[(idx - 1) % DIVERSE_CONTENT_LAYOUTS.length] ??
        "executive_kpi_cards";
    }
    return {
      title: cleanTitle,
      type: pageType,
      layout,
      brief: cleanTitle,
      image_queries: [],
    };
  });
  return {
    topic: title,
    core_hook: title,
    size: [1280, 720],
    pages,
  };
}

export interface DeckToolRegistrationDeps {
  readonly workspace: WorkspaceGuard;
  readonly decks: Map<string, ManagedDeckState>;
  readonly deckOutputDir?: string | undefined;
  readonly nativeCliPath?: string | undefined;
  readonly fontDir?: string | undefined;
  readonly registerIfMissing: (
    name: string,
    handler: (
      args: Readonly<Record<string, unknown>>,
      ctx: { readonly signal?: AbortSignal | undefined },
    ) => Promise<ToolExecutionResult>,
  ) => void;
  readonly makeReceipt: (
    revision: number,
    summary: string,
    options?: {
      readonly appliedSteps?: number | undefined;
      readonly undoable?: boolean | undefined;
    },
  ) => ToolReceipt;
}

/** Register deck_* tool handlers sharing workspace, receipt, and render options. */
export function registerDeckTools(deps: DeckToolRegistrationDeps): void {
  const { workspace, decks, registerIfMissing, makeReceipt } = deps;
  let deckSeq = 1;

  registerIfMissing("deck_start", async (args) => {
    const title = String(args.title);
    const theme = typeof args.theme === "string" ? args.theme : undefined;
    const rawOutline = Array.isArray(args.outline) ? args.outline : [];
    const outlineTitles = rawOutline.map((item) => String(item));
    const outline = buildOutlineFromTitles(title, outlineTitles);
    const manager = new DeckSessionManager();
    const res = manager.start({
      ...(theme !== undefined ? { style: theme } : {}),
      outline,
    });
    if (!res.ok) {
      throw new AgentError("INVALID_INPUT", res.message, {
        details: { code: res.code, errors: res.errors },
      });
    }
    const deckId = `deck_${deckSeq++}`;
    decks.set(deckId, { deckId, manager, revision: 0 });
    const receipt = makeReceipt(
      0,
      `Started deck "${deckId}" with ${outline.pages.length} slide(s)`,
      { appliedSteps: 1 },
    );
    return {
      data: {
        deckId,
        style: res.style.name,
        pageCount: res.outline.pages.length,
        outline: res.outline,
        warnings: res.warnings,
        receipt,
      },
      receipt,
    };
  });

  registerIfMissing("deck_page", async (args) => {
    const deckId = String(args.deckId);
    const state = decks.get(deckId);
    if (!state) {
      throw new AgentError("INVALID_INPUT", `Unknown deckId: "${deckId}"`);
    }
    const pageIndex = Number(args.pageIndex);
    const title = typeof args.title === "string" ? args.title : "";
    const elements = Array.isArray(args.elements) ? args.elements : [];
    const planned = state.manager.snapshot().outline?.pages[pageIndex];
    const pageSpec = toDeckPageSpec(
      title,
      elements,
      planned?.type,
      planned?.layout,
    );
    const res = state.manager.putPage(pageIndex, pageSpec);
    if (!res.ok) {
      throw new AgentError("INVALID_INPUT", res.message, {
        details: { code: res.code },
      });
    }
    state.revision += 1;
    const receipt = makeReceipt(
      state.revision,
      `Staged deck page ${pageIndex} for "${deckId}"`,
      { appliedSteps: 1 },
    );
    return {
      data: {
        deckId,
        pageIndex,
        audit: res.audit,
        redaction: res.redaction,
        warnings: res.warnings,
        receipt,
      },
      receipt,
    };
  });

  registerIfMissing("deck_build", async (args, ctx) => {
    const deckId = String(args.deckId);
    const state = decks.get(deckId);
    if (!state) {
      throw new AgentError("INVALID_INPUT", `Unknown deckId: "${deckId}"`);
    }
    const built = state.manager.build();
    if (!built.ok) {
      throw new AgentError(
        built.code === "MISSING_PAGE" ? "MISSING_PAGE" : "INVALID_INPUT",
        built.message,
        { details: { missingPages: built.missingPages } },
      );
    }
    const artifact = await buildDeckPptx(built.pages, { signal: ctx.signal });
    state.pptxBytes = artifact.pptxBytes;
    state.revision += 1;

    let outputPath: string | undefined;
    let documentId: string | undefined;
    if (workspace.allowWrites) {
      const targetDir = deps.deckOutputDir ?? workspace.rootDir;
      const candidatePath = join(targetDir, `${deckId}.pptx`);
      const resolvedPath = await workspace.resolveWritePath(candidatePath);
      await writeFile(resolvedPath, artifact.pptxBytes);
      outputPath = resolvedPath;
      documentId = workspace.registerGeneratedFile(resolvedPath);
      state.outputPath = resolvedPath;
      state.documentId = documentId;
    }

    const receipt = makeReceipt(
      state.revision,
      `Built deck "${deckId}" (${built.pages.length} slide(s), ${artifact.pptxBytes.byteLength} bytes)`,
      { appliedSteps: artifact.appliedCommands },
    );
    return {
      data: {
        deckId,
        slideCount: built.pages.length,
        bytesLength: artifact.pptxBytes.byteLength,
        auditOk: built.auditOk,
        warnings: artifact.warnings,
        ...(outputPath !== undefined ? { outputPath } : {}),
        ...(documentId !== undefined ? { documentId } : {}),
        receipt,
      },
      receipt,
    };
  });

  registerIfMissing("deck_replace", async (args, ctx) => {
    const deckId = String(args.deckId);
    const state = decks.get(deckId);
    if (!state) {
      throw new AgentError("INVALID_INPUT", `Unknown deckId: "${deckId}"`);
    }
    const pageIndex = Number(args.pageIndex);
    const title = typeof args.title === "string" ? args.title : "";
    const elements = Array.isArray(args.elements) ? args.elements : [];
    const planned = state.manager.snapshot().outline?.pages[pageIndex];
    const pageSpec = toDeckPageSpec(
      title,
      elements,
      planned?.type,
      planned?.layout,
    );
    const res = state.manager.replacePage(pageIndex, pageSpec);
    if (!res.ok) {
      throw new AgentError("INVALID_INPUT", res.message, {
        details: { code: res.code },
      });
    }
    if (state.pptxBytes !== undefined) {
      const replaced = await replaceDeckSlideInPptx(
        state.pptxBytes,
        pageIndex,
        res.page,
        { signal: ctx.signal },
      );
      state.pptxBytes = replaced.pptxBytes;
      if (state.outputPath !== undefined && workspace.allowWrites) {
        const resolved = await workspace.resolveWritePath(state.outputPath);
        await writeFile(resolved, replaced.pptxBytes);
      }
    }
    state.revision += 1;
    const receipt = makeReceipt(
      state.revision,
      `Replaced slide ${pageIndex} in deck "${deckId}"`,
      { appliedSteps: 1 },
    );
    return {
      data: {
        deckId,
        replacedPage: res.replacedPage,
        unchangedPages: res.unchangedPages,
        audit: res.audit,
        redaction: res.redaction,
        warnings: res.warnings,
        receipt,
      },
      receipt,
    };
  });

  registerIfMissing("deck_audit", async (args) => {
    const deckId = String(args.deckId);
    const state = decks.get(deckId);
    if (!state) {
      throw new AgentError("INVALID_INPUT", `Unknown deckId: "${deckId}"`);
    }
    const snapshot = state.manager.snapshot();
    const pageFilter =
      typeof args.pageIndex === "number" ? args.pageIndex : undefined;
    const pages =
      pageFilter !== undefined
        ? snapshot.pages.filter((p) => p.pageIndex === pageFilter)
        : snapshot.pages;
    return {
      data: {
        deckId,
        status: state.manager.status(),
        pages: pages.map((p) => ({
          pageIndex: p.pageIndex,
          audit: p.audit,
          redaction: p.redaction,
          warnings: p.warnings,
        })),
      },
    };
  });

  registerIfMissing("deck_render", async (args, ctx) => {
    const deckId = String(args.deckId);
    const state = decks.get(deckId);
    if (!state) {
      throw new AgentError("INVALID_INPUT", `Unknown deckId: "${deckId}"`);
    }
    const built = state.manager.build();
    if (!built.ok) {
      throw new AgentError(
        built.code === "MISSING_PAGE" ? "MISSING_PAGE" : "INVALID_INPUT",
        built.message,
        { details: { missingPages: built.missingPages } },
      );
    }
    const pptxBytes =
      state.pptxBytes ??
      (await buildDeckPptx(built.pages, { signal: ctx.signal })).pptxBytes;
    state.pptxBytes = pptxBytes;
    const slides = await renderDeckSlides(pptxBytes, built.pages, {
      pageIndex:
        typeof args.pageIndex === "number" ? args.pageIndex : undefined,
      elementId:
        typeof args.elementId === "string" ? args.elementId : undefined,
      maxWidth: typeof args.maxWidth === "number" ? args.maxWidth : undefined,
      maxHeight:
        typeof args.maxHeight === "number" ? args.maxHeight : undefined,
      nativeCliPath: deps.nativeCliPath,
      fontDir: deps.fontDir,
      signal: ctx.signal,
    });
    return {
      data: {
        deckId,
        slides: slides.map((s) => ({
          pageIndex: s.pageIndex,
          filename: s.filename,
          width: s.width,
          height: s.height,
          mimeType: "image/png",
          dataBase64: Buffer.from(s.bytes).toString("base64"),
          ...(s.crop !== undefined
            ? {
                crop: {
                  elementId: s.crop.elementId,
                  filename: s.crop.filename,
                  rect: s.crop.rect,
                  mimeType: "image/png",
                  dataBase64: Buffer.from(s.crop.bytes).toString("base64"),
                },
              }
            : {}),
        })),
      },
    };
  });
}
