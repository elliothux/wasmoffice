import { mkdir, writeFile } from "node:fs/promises";
import { basename, dirname, join } from "node:path";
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
import { hydrateVisualElements } from "./deck-visual-hydrate.js";
import type { ManagedDeckState } from "./document-runtime.js";
import type { ResourceLibrary } from "./resource-library.js";
import type { WorkspaceGuard } from "./workspace.js";

const DIVERSE_CONTENT_LAYOUTS: readonly string[] = [
  "split_svg_diagram_right",
  "visual_kpi_hero",
  "visual_before_after",
  "split_svg_diagram_left",
  "full_canvas_architecture_svg",
  "native_chart_spotlight",
  "visual_timeline_roadmap",
  "executive_matrix_clean",
];

function sanitizeOutputFilename(raw: string): string {
  const trimmed = raw.trim();
  if (
    trimmed.length === 0 ||
    trimmed.includes("\0") ||
    trimmed.includes("/") ||
    trimmed.includes("\\") ||
    trimmed.includes("..") ||
    /^[a-zA-Z]:/.test(trimmed)
  ) {
    throw new AgentError(
      "INVALID_INPUT",
      `Invalid deck filename "${raw}". Provide a simple basename such as "product-intro.pptx".`,
    );
  }
  const clean = basename(trimmed);
  if (!clean || clean === "." || clean === "..") {
    throw new AgentError("INVALID_INPUT", `Invalid deck filename "${raw}".`);
  }
  return clean.toLowerCase().endsWith(".pptx") ? clean : `${clean}.pptx`;
}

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
  extras?: {
    readonly notes?: string | undefined;
    readonly background?: string | undefined;
  },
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
  return {
    title,
    type: fallbackType,
    layout: fallbackLayout,
    elements,
    ...(extras?.notes !== undefined && extras.notes.trim().length > 0
      ? { notes: extras.notes }
      : {}),
    ...(extras?.background !== undefined && extras.background.trim().length > 0
      ? { background: extras.background.trim() }
      : {}),
  };
}

function buildOutlineFromTitles(
  title: string,
  titles: readonly string[],
  customLayouts?: readonly string[],
): DeckOutline {
  const pages: DeckOutlinePage[] = titles.map((rawTitle, idx) => {
    const cleanTitle = rawTitle.trim() || `Slide ${idx + 1}`;
    const suppliedLayout = customLayouts?.[idx]?.trim();
    let pageType: DeckPageType;
    let layout: string;
    if (idx === 0) {
      pageType = "cover";
      layout =
        suppliedLayout && suppliedLayout.length > 0
          ? suppliedLayout
          : "cover_visual_hero";
    } else if (titles.length > 1 && idx === titles.length - 1) {
      pageType = "closing";
      layout =
        suppliedLayout && suppliedLayout.length > 0
          ? suppliedLayout
          : "closing_visual_cta";
    } else {
      pageType = "content";
      layout =
        suppliedLayout && suppliedLayout.length > 0
          ? suppliedLayout
          : (DIVERSE_CONTENT_LAYOUTS[
              (idx - 1) % DIVERSE_CONTENT_LAYOUTS.length
            ] ?? "split_svg_diagram_right");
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
  readonly resources: ResourceLibrary;
  readonly deckOutputDir?: string | undefined;
  readonly defaultRenderOutDir?: string | undefined;
  readonly nativeCliPath?: string | undefined;
  readonly fontPack?: string | undefined;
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
    const customLayouts = Array.isArray(args.layouts)
      ? args.layouts.map((item) => String(item))
      : undefined;
    const outline = buildOutlineFromTitles(title, outlineTitles, customLayouts);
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
        styleTokens: {
          colors: res.style.colors,
          backgrounds: res.style.backgrounds,
          fonts: res.style.fonts,
        },
        pageCount: res.outline.pages.length,
        outline: res.outline,
        warnings: res.warnings,
        receipt,
      },
      receipt,
    };
  });

  registerIfMissing("deck_page", async (args, ctx) => {
    const deckId = String(args.deckId);
    const state = decks.get(deckId);
    if (!state) {
      throw new AgentError("INVALID_INPUT", `Unknown deckId: "${deckId}"`);
    }
    const pageIndex = Number(args.pageIndex);
    const title = typeof args.title === "string" ? args.title : "";
    const layoutArg =
      typeof args.layout === "string" && args.layout.trim().length > 0
        ? args.layout.trim()
        : undefined;
    const notesArg =
      typeof args.notes === "string" && args.notes.trim().length > 0
        ? args.notes
        : undefined;
    const backgroundArg =
      typeof args.background === "string" && args.background.trim().length > 0
        ? args.background.trim()
        : undefined;
    const snapshot = state.manager.snapshot();
    const planned = snapshot.outline?.pages[pageIndex];
    const resolvedLayout = layoutArg ?? planned?.layout;
    let pageInput;
    if (typeof args.svg === "string" && args.svg.trim().length > 0) {
      pageInput = {
        svg: args.svg,
        ...(title ? { title } : {}),
        ...(planned?.type ? { type: planned.type } : {}),
        ...(resolvedLayout ? { layout: resolvedLayout } : {}),
        ...(notesArg !== undefined ? { notes: notesArg } : {}),
      };
    } else if (Array.isArray(args.elements)) {
      const hydrated = await hydrateVisualElements(args.elements, {
        resources: deps.resources,
        workspace,
        style: snapshot.style,
        signal: ctx.signal,
      });
      pageInput = toDeckPageSpec(
        title,
        hydrated,
        planned?.type,
        resolvedLayout,
        {
          notes: notesArg,
          background: backgroundArg,
        },
      );
    } else {
      throw new AgentError(
        "INVALID_INPUT",
        'deck_page requires either "elements" array or "svg" string',
      );
    }
    const res = state.manager.putPage(pageIndex, pageInput);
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
      const outName =
        typeof args.filename === "string" && args.filename.trim().length > 0
          ? sanitizeOutputFilename(args.filename)
          : `${deckId}.pptx`;
      const candidatePath = join(targetDir, outName);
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
    const layoutArg =
      typeof args.layout === "string" && args.layout.trim().length > 0
        ? args.layout.trim()
        : undefined;
    const notesArg =
      typeof args.notes === "string" && args.notes.trim().length > 0
        ? args.notes
        : undefined;
    const backgroundArg =
      typeof args.background === "string" && args.background.trim().length > 0
        ? args.background.trim()
        : undefined;
    const snapshot = state.manager.snapshot();
    const planned = snapshot.outline?.pages[pageIndex];
    const resolvedLayout = layoutArg ?? planned?.layout;
    let pageInput;
    if (typeof args.svg === "string" && args.svg.trim().length > 0) {
      pageInput = {
        svg: args.svg,
        ...(title ? { title } : {}),
        ...(planned?.type ? { type: planned.type } : {}),
        ...(resolvedLayout ? { layout: resolvedLayout } : {}),
        ...(notesArg !== undefined ? { notes: notesArg } : {}),
      };
    } else if (Array.isArray(args.elements)) {
      const hydrated = await hydrateVisualElements(args.elements, {
        resources: deps.resources,
        workspace,
        style: snapshot.style,
        signal: ctx.signal,
      });
      pageInput = toDeckPageSpec(
        title,
        hydrated,
        planned?.type,
        resolvedLayout,
        {
          notes: notesArg,
          background: backgroundArg,
        },
      );
    } else {
      throw new AgentError(
        "INVALID_INPUT",
        'deck_replace requires either "elements" array or "svg" string',
      );
    }
    const res = state.manager.replacePage(pageIndex, pageInput);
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
    let outDir: string | undefined;
    if (typeof args.outDir === "string" && args.outDir.trim().length > 0) {
      const sentinel = await workspace.resolveWritePath(
        join(args.outDir.trim(), ".wasmoffice-render-check"),
      );
      outDir = dirname(sentinel);
    } else if (deps.defaultRenderOutDir && workspace.allowWrites) {
      const sentinel = await workspace.resolveWritePath(
        join(deps.defaultRenderOutDir, deckId, ".wasmoffice-render-check"),
      );
      outDir = dirname(sentinel);
    }
    if (outDir !== undefined) {
      await mkdir(outDir, { recursive: true });
    }
    const slides = await renderDeckSlides(pptxBytes, built.pages, {
      pageIndex:
        typeof args.pageIndex === "number" ? args.pageIndex : undefined,
      elementId:
        typeof args.elementId === "string" ? args.elementId : undefined,
      maxWidth: typeof args.maxWidth === "number" ? args.maxWidth : undefined,
      maxHeight:
        typeof args.maxHeight === "number" ? args.maxHeight : undefined,
      outDir,
      nativeCliPath: deps.nativeCliPath,
      fontPack: deps.fontPack,
      signal: ctx.signal,
    });
    return {
      data: {
        deckId,
        ...(outDir !== undefined ? { outDir } : {}),
        slides: slides.map((s) => ({
          pageIndex: s.pageIndex,
          filename: s.filename,
          ...(s.path !== undefined ? { path: s.path } : {}),
          width: s.width,
          height: s.height,
          mimeType: "image/png",
          dataBase64: Buffer.from(s.bytes).toString("base64"),
          ...(s.crop !== undefined
            ? {
                crop: {
                  elementId: s.crop.elementId,
                  filename: s.crop.filename,
                  ...(s.crop.path !== undefined ? { path: s.crop.path } : {}),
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
