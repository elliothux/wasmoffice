import { execFile } from "node:child_process";
import { mkdir, mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { promisify } from "node:util";
import {
  AgentError,
  compilePageToPptxCommands,
  filterCropRect,
  screenshotAllowed,
  type PptxCommandDescriptor,
  type ResolvedDeckElement,
  type ResolvedDeckPage,
} from "@wasmoffice/agent-core";
import { Pptx } from "@wasmoffice/node";
import type { PptxCommand, PptxQuery } from "@wasmoffice/pptx/core";
import { cropPngRgba } from "./png-crop.js";
import { populateNativeTableCells } from "./deck-pptx-table.js";

const execFileAsync = promisify(execFile);

export interface DeckBuildArtifact {
  readonly pptxBytes: Uint8Array;
  readonly slideIds: readonly string[];
  readonly revision: number;
  readonly warnings: readonly string[];
  readonly appliedCommands: number;
}

export interface RenderDeckOptions {
  readonly scale?: number | undefined;
  readonly maxWidth?: number | undefined;
  readonly maxHeight?: number | undefined;
  readonly pageIndex?: number | undefined;
  readonly elementId?: string | undefined;
  readonly outDir?: string | undefined;
  readonly nativeCliPath?: string | undefined;
  readonly fontDir?: string | undefined;
  readonly signal?: AbortSignal | undefined;
}

export interface RenderedDeckSlide {
  readonly pageIndex: number;
  readonly filename: string;
  readonly path?: string | undefined;
  readonly width: number;
  readonly height: number;
  readonly bytes: Uint8Array;
  readonly crop?:
    | {
        readonly elementId: string;
        readonly filename: string;
        readonly path?: string | undefined;
        readonly rect: {
          readonly x: number;
          readonly y: number;
          readonly width: number;
          readonly height: number;
        };
        readonly bytes: Uint8Array;
      }
    | undefined;
}

function normalizeObjectChange(
  change: Record<string, unknown>,
  attachmentBytes?: Uint8Array,
  svgAttachmentBytes?: Uint8Array,
): Record<string, unknown> {
  const next: Record<string, unknown> = { ...change };
  // PPTX core schema validates stroke.width in [0.1, 1000] even when color is null.
  if (
    next.action === "stroke" &&
    next.color === null &&
    (typeof next.width !== "number" ||
      !Number.isFinite(next.width) ||
      next.width < 0.1)
  ) {
    next.width = 0.1;
  }
  if (attachmentBytes !== undefined && next.action === "insertImage") {
    next.bytes = attachmentBytes;
  }
  if (svgAttachmentBytes !== undefined && next.action === "insertImage") {
    next.svgBytes = svgAttachmentBytes;
  }
  return next;
}

async function execDescriptor(
  pptx: Pptx,
  desc: PptxCommandDescriptor,
  slideId: string,
  profile: Record<string, string>,
  warnings: string[],
  signal?: AbortSignal,
): Promise<number> {
  const callOpts = signal !== undefined ? { signal } : undefined;
  if (desc.op === "editPptxSlides") {
    const cmd = {
      operation: "editPptxSlides",
      revision: pptx.revision,
      slide: slideId,
      change: desc.params.change,
      profile,
    } as PptxCommand;
    await pptx.execute(cmd, callOpts);
    return 1;
  }

  if (desc.op === "editPptxText") {
    const cmd = {
      operation: "replacePptx",
      revision: pptx.revision,
      text: desc.params.text,
      profile,
    } as PptxCommand;
    await pptx.execute(cmd, callOpts);
    return 1;
  }

  const normalized = normalizeObjectChange(
    desc.params.change,
    desc.attachmentBytes,
    desc.svgAttachmentBytes,
  );
  try {
    const cmd = {
      operation: "editPptxObjects",
      revision: pptx.revision,
      change: normalized,
      profile,
    } as PptxCommand;
    await pptx.execute(cmd, callOpts);
    return 1;
  } catch (err) {
    if (desc.fallback) {
      warnings.push(
        `Fallback applied for ${desc.fallback.kind}: ${err instanceof Error ? err.message : String(err)}`,
      );
      const fallbackPage: ResolvedDeckPage = {
        title: "",
        type: "content",
        layout: "blank",
        size: [1280, 720],
        background: {
          kind: "solid",
          color: { hex6: "FFFFFF", opacity: 1 },
        },
        elements: desc.fallback.elements,
      };
      const compiledFallback = compilePageToPptxCommands(fallbackPage, {
        slideId,
        revision: pptx.revision,
      });
      let count = 0;
      for (const fb of compiledFallback.commands) {
        // Skip the synthetic background command emitted for the fallback wrapper.
        if (
          fb.op === "editPptxSlides" &&
          fb.params.change.action === "background"
        ) {
          continue;
        }
        count += await execDescriptor(
          pptx,
          fb,
          slideId,
          profile,
          warnings,
          signal,
        );
      }
      return count;
    }
    throw err;
  }
}

const DEFERRED_TEXT_STYLE_ACTIONS = new Set([
  "textFormat",
  "textAlign",
  "textParagraph",
]);

async function renderPageToSlide(
  pptx: Pptx,
  page: ResolvedDeckPage,
  slideId: string,
  profile: Record<string, string>,
  warnings: string[],
  signal?: AbortSignal,
): Promise<number> {
  const compiled = compilePageToPptxCommands(page, {
    slideId,
    revision: pptx.revision,
  });
  warnings.push(...compiled.warnings);
  const callOpts = signal !== undefined ? { signal } : undefined;
  let applied = 0;
  let pendingText: string | null = null;
  let pendingObjectId = "";
  let pendingTextStyles: PptxCommandDescriptor[] = [];
  let pendingLayer: PptxCommandDescriptor | null = null;

  const flushPendingText = async (): Promise<void> => {
    if (pendingText === null || pendingObjectId.length === 0) {
      pendingText = null;
      pendingTextStyles = [];
      pendingLayer = null;
      return;
    }
    if (pendingText.length > 0) {
      await pptx.execute(
        {
          operation: "selectPptx",
          revision: pptx.revision,
          slide: slideId,
          object: pendingObjectId,
          objects: [pendingObjectId],
          mode: "text",
          anchor: 0,
          focus: 0,
        } as PptxCommand,
        callOpts,
      );
      await pptx.execute(
        {
          operation: "replacePptx",
          revision: pptx.revision,
          text: pendingText,
          profile,
        } as PptxCommand,
        callOpts,
      );
      applied += 1;
      // Re-select object mode so textFormat/textAlign/textParagraph apply to every paragraph.
      await pptx.execute(
        {
          operation: "selectPptx",
          revision: pptx.revision,
          slide: slideId,
          object: pendingObjectId,
          objects: [pendingObjectId],
          mode: "object",
          anchor: 0,
          focus: 0,
        } as PptxCommand,
        callOpts,
      );
      for (const styleCmd of pendingTextStyles) {
        applied += await execDescriptor(
          pptx,
          styleCmd,
          slideId,
          profile,
          warnings,
          signal,
        );
      }
    }
    if (pendingLayer !== null) {
      applied += await execDescriptor(
        pptx,
        pendingLayer,
        slideId,
        profile,
        warnings,
        signal,
      );
    }
    pendingText = null;
    pendingObjectId = "";
    pendingTextStyles = [];
    pendingLayer = null;
  };

  for (const desc of compiled.commands) {
    if (desc.op === "editPptxSlides") {
      await flushPendingText();
      applied += await execDescriptor(
        pptx,
        desc,
        slideId,
        profile,
        warnings,
        signal,
      );
      continue;
    }

    if (desc.op === "editPptxObjects") {
      const action = String(desc.params.change.action ?? "");
      if (action === "insert") {
        await flushPendingText();
        const origText =
          typeof desc.params.change.text === "string"
            ? desc.params.change.text
            : "";
        if (origText.length > 0) {
          const emptyInsert = (await pptx.execute(
            {
              operation: "editPptxObjects",
              revision: pptx.revision,
              change: { ...desc.params.change, text: "" },
              profile,
            } as PptxCommand,
            callOpts,
          )) as PptxQuery;
          applied += 1;
          pendingText = origText;
          pendingObjectId = emptyInsert.selection.object;
          continue;
        }
      } else if (action === "insertTable" && desc.tableData !== undefined) {
        await flushPendingText();
        const tableRes = (await pptx.execute(
          {
            operation: "editPptxObjects",
            revision: pptx.revision,
            change: normalizeObjectChange(desc.params.change),
            profile,
          } as PptxCommand,
          callOpts,
        )) as PptxQuery;
        applied += 1;
        const tableId = tableRes.selection?.object ?? "";
        if (tableId.length > 0) {
          applied += await populateNativeTableCells(
            pptx,
            slideId,
            tableId,
            desc.tableData,
            profile,
            warnings,
            signal,
          );
        }
        continue;
      } else if (
        action === "insertCustomShape" ||
        action === "insertTable" ||
        action === "insertChart" ||
        action === "insertImage"
      ) {
        await flushPendingText();
      } else if (pendingText !== null) {
        if (DEFERRED_TEXT_STYLE_ACTIONS.has(action)) {
          pendingTextStyles.push(desc);
          continue;
        }
        if (action === "layer") {
          pendingLayer = desc;
          continue;
        }
      }
    }

    applied += await execDescriptor(
      pptx,
      desc,
      slideId,
      profile,
      warnings,
      signal,
    );
  }
  await flushPendingText();
  return applied;
}

async function getPptxQuery(
  pptx: Pptx,
  signal?: AbortSignal,
): Promise<PptxQuery> {
  const callOpts = signal !== undefined ? { signal } : undefined;
  return await pptx.execute({ operation: "queryPptx" }, callOpts);
}

/**
 * Compile an ordered list of resolved deck pages into a real PPTX archive using
 * `@wasmoffice/node` `Pptx.create()`. Handles slide 0 (pre-created) and slides
 * 1..N-1 (created via `editPptxSlides { action: "add" }`).
 */
export async function buildDeckPptx(
  pages: readonly ResolvedDeckPage[],
  options?: {
    readonly signal?: AbortSignal | undefined;
    readonly profile?: Readonly<Record<string, string>> | undefined;
  },
): Promise<DeckBuildArtifact> {
  if (pages.length === 0) {
    throw new AgentError(
      "INVALID_INPUT",
      "Cannot build a deck with zero pages",
    );
  }
  const profile: Record<string, string> = options?.profile
    ? { ...options.profile }
    : {};
  const warnings: string[] = [];
  const slideIds: string[] = [];
  let appliedCommands = 0;

  const pptx = await Pptx.create(
    options?.signal !== undefined ? { signal: options.signal } : undefined,
  );
  try {
    const initialQuery = await getPptxQuery(pptx, options?.signal);
    const firstSlide = initialQuery.slides[0];
    if (!firstSlide) {
      throw new AgentError(
        "TOOL_FAILED",
        "Pptx.create() did not initialize slide 0",
      );
    }

    const firstPage = pages[0]!;
    const sizeCompiled = compilePageToPptxCommands(firstPage, {
      slideId: firstSlide.id,
      revision: pptx.revision,
    });
    const [widthPt, heightPt] = sizeCompiled.sizePt;

    await pptx.execute(
      {
        operation: "editPptxSlides",
        revision: pptx.revision,
        slide: firstSlide.id,
        change: { action: "size", width: widthPt, height: heightPt },
        profile,
      } as PptxCommand,
      options?.signal !== undefined ? { signal: options.signal } : undefined,
    );
    appliedCommands += 1;

    for (let i = 0; i < pages.length; i += 1) {
      const page = pages[i]!;
      let slideId: string;
      if (i === 0) {
        slideId = firstSlide.id;
        await pptx.execute(
          {
            operation: "selectPptx",
            revision: pptx.revision,
            slide: slideId,
            object: "",
            objects: [],
            mode: "object",
            anchor: 0,
            focus: 0,
          },
          options?.signal !== undefined
            ? { signal: options.signal }
            : undefined,
        );
      } else {
        const prevId = slideIds[slideIds.length - 1] ?? firstSlide.id;
        const added = (await pptx.execute(
          {
            operation: "editPptxSlides",
            revision: pptx.revision,
            slide: prevId,
            change: { action: "add" },
            profile,
          },
          options?.signal !== undefined
            ? { signal: options.signal }
            : undefined,
        )) as PptxQuery;
        appliedCommands += 1;
        const newSlide =
          added.slide.length > 0
            ? added.slide
            : (added.slides[added.slides.length - 1]?.id ?? "");
        if (!newSlide) {
          throw new AgentError(
            "TOOL_FAILED",
            `Failed to determine slide ID after adding slide ${i}`,
          );
        }
        slideId = newSlide;
      }
      slideIds.push(slideId);
      appliedCommands += await renderPageToSlide(
        pptx,
        page,
        slideId,
        profile,
        warnings,
        options?.signal,
      );
    }

    const pptxBytes = await pptx.saveBytes(
      options?.signal !== undefined ? { signal: options.signal } : undefined,
    );
    return {
      pptxBytes,
      slideIds,
      revision: pptx.revision,
      warnings,
      appliedCommands,
    };
  } finally {
    await pptx.close();
  }
}

/**
 * Rebuild ONLY `pageIndex` inside an existing PPTX buffer, deleting existing
 * objects on that slide and compiling the replacement page in-place while
 * leaving every other slide untouched.
 */
export async function replaceDeckSlideInPptx(
  existingPptxBytes: Uint8Array,
  pageIndex: number,
  replacementPage: ResolvedDeckPage,
  options?: {
    readonly signal?: AbortSignal | undefined;
    readonly profile?: Readonly<Record<string, string>> | undefined;
  },
): Promise<DeckBuildArtifact> {
  const profile: Record<string, string> = options?.profile
    ? { ...options.profile }
    : {};
  const warnings: string[] = [];
  let appliedCommands = 0;
  const callOpts =
    options?.signal !== undefined ? { signal: options.signal } : undefined;

  const pptx = await Pptx.open(existingPptxBytes, callOpts);
  try {
    const query = await getPptxQuery(pptx, options?.signal);
    const targetSlide = query.slides[pageIndex];
    if (!targetSlide) {
      throw new AgentError(
        "INVALID_INPUT",
        `Slide index ${pageIndex} out of range (0..${Math.max(0, query.slides.length - 1)})`,
      );
    }

    // Switch active selection to target slide so query.objects lists its objects.
    const selected = await pptx.execute(
      {
        operation: "selectPptx",
        revision: pptx.revision,
        slide: targetSlide.id,
        object: "",
        objects: [],
        mode: "object",
        anchor: 0,
        focus: 0,
      },
      callOpts,
    );

    const existingIds = selected.objects
      .filter((obj) => obj.parent.length === 0)
      .map((obj) => obj.id);

    if (existingIds.length > 0) {
      await pptx.execute(
        {
          operation: "selectPptx",
          revision: pptx.revision,
          slide: targetSlide.id,
          object: existingIds[0] ?? "",
          objects: existingIds,
          mode: "object",
          anchor: 0,
          focus: 0,
        },
        callOpts,
      );
      await pptx.execute(
        {
          operation: "editPptxObjects",
          revision: pptx.revision,
          change: { action: "delete" },
          profile,
        } as PptxCommand,
        callOpts,
      );
      appliedCommands += 1;
    }

    appliedCommands += await renderPageToSlide(
      pptx,
      replacementPage,
      targetSlide.id,
      profile,
      warnings,
      options?.signal,
    );

    const pptxBytes = await pptx.saveBytes(callOpts);
    return {
      pptxBytes,
      slideIds: query.slides.map((s) => s.id),
      revision: pptx.revision,
      warnings,
      appliedCommands,
    };
  } finally {
    await pptx.close();
  }
}

function findElementBounds(
  elements: readonly ResolvedDeckElement[],
  elementId: string,
):
  | {
      readonly x: number;
      readonly y: number;
      readonly width: number;
      readonly height: number;
    }
  | undefined {
  for (const el of elements) {
    if (el.id === elementId) {
      return { x: el.x, y: el.y, width: el.w, height: el.h };
    }
  }
  return undefined;
}

async function renderWithNativeCli(
  cliPath: string,
  pptxPath: string,
  slideNumber1Based: number,
  outPngPath: string,
  options: {
    readonly scale?: number | undefined;
    readonly maxEdge?: number | undefined;
    readonly fontDir?: string | undefined;
  },
): Promise<{
  readonly bytes: Uint8Array;
  readonly width: number;
  readonly height: number;
}> {
  const args = [
    "render",
    pptxPath,
    "--out",
    outPngPath,
    "--slide",
    String(slideNumber1Based),
    "--format",
    "png",
    "--force",
  ];
  if (options.maxEdge !== undefined) {
    args.push("--max-edge", String(options.maxEdge));
  } else if (options.scale !== undefined) {
    args.push("--scale", String(options.scale));
  }
  if (options.fontDir !== undefined) {
    args.push("--font-dir", options.fontDir);
  }
  const { stdout } = await execFileAsync(cliPath, args, {
    maxBuffer: 8 * 1024 * 1024,
  });
  const meta = JSON.parse(stdout) as { width?: number; height?: number };
  const bytes = await readFile(outPngPath);
  return {
    bytes,
    width: typeof meta.width === "number" ? meta.width : 0,
    height: typeof meta.height === "number" ? meta.height : 0,
  };
}

/**
 * Render numbered slide PNG thumbnails (`01.png`, `02.png`, ...) and optional
 * clamped element crop PNGs, strictly enforcing `screenshotAllowed` redaction.
 */
export async function renderDeckSlides(
  pptxBytes: Uint8Array,
  pages: readonly ResolvedDeckPage[],
  options: RenderDeckOptions = {},
): Promise<readonly RenderedDeckSlide[]> {
  const indices: number[] =
    options.pageIndex !== undefined
      ? [options.pageIndex]
      : pages.map((_, idx) => idx);

  for (const idx of indices) {
    const page = pages[idx];
    if (!page) {
      throw new AgentError(
        "INVALID_INPUT",
        `Deck page index ${idx} out of range (0..${Math.max(0, pages.length - 1)})`,
      );
    }
    const guard = screenshotAllowed(page);
    if (!guard.allowed) {
      throw new AgentError(
        "REDACTED_SCREENSHOT_BLOCKED",
        guard.reason ?? "Screenshot disabled due to restricted content",
        { details: { pageIndex: idx, blockedIds: guard.blockedIds } },
      );
    }
  }

  if (options.outDir !== undefined) {
    await mkdir(options.outDir, { recursive: true });
  }

  const maxEdge =
    options.maxWidth !== undefined || options.maxHeight !== undefined
      ? Math.min(options.maxWidth ?? 2048, options.maxHeight ?? 2048)
      : undefined;
  const scale = options.scale ?? 1;
  const callOpts =
    options.signal !== undefined ? { signal: options.signal } : undefined;
  const rendered: RenderedDeckSlide[] = [];

  if (options.nativeCliPath !== undefined) {
    const tmp = await mkdtemp(join(tmpdir(), "wasmoffice-deck-render-"));
    try {
      const pptxPath = join(tmp, "deck.pptx");
      await writeFile(pptxPath, pptxBytes);
      for (const idx of indices) {
        const page = pages[idx]!;
        const filename = `${String(idx + 1).padStart(2, "0")}.png`;
        const outPath = options.outDir
          ? join(options.outDir, filename)
          : join(tmp, filename);
        const result = await renderWithNativeCli(
          options.nativeCliPath,
          pptxPath,
          idx + 1,
          outPath,
          {
            scale,
            maxEdge,
            fontDir: options.fontDir,
          },
        );
        let cropInfo: RenderedDeckSlide["crop"];
        if (options.elementId !== undefined) {
          const bounds = findElementBounds(page.elements, options.elementId);
          if (!bounds) {
            throw new AgentError(
              "INVALID_INPUT",
              `Element "${options.elementId}" not found on slide ${idx}`,
            );
          }
          const actualScale =
            result.width > 0 ? result.width / page.size[0] : scale;
          const rect = filterCropRect(
            bounds,
            page.size[0],
            page.size[1],
            actualScale,
          );
          const cropBytes = cropPngRgba(result.bytes, rect);
          const cropFilename = `${String(idx + 1).padStart(2, "0")}-${options.elementId.replace(/[^a-zA-Z0-9_-]/g, "_")}.png`;
          const cropPath = options.outDir
            ? join(options.outDir, cropFilename)
            : undefined;
          if (cropPath !== undefined) {
            await writeFile(cropPath, cropBytes);
          }
          cropInfo = {
            elementId: options.elementId,
            filename: cropFilename,
            path: cropPath,
            rect,
            bytes: cropBytes,
          };
        }
        rendered.push({
          pageIndex: idx,
          filename,
          path: options.outDir ? outPath : undefined,
          width: result.width,
          height: result.height,
          bytes: result.bytes,
          crop: cropInfo,
        });
      }
      return rendered;
    } finally {
      await rm(tmp, { recursive: true, force: true });
    }
  }

  const pptx = await Pptx.open(pptxBytes, callOpts);
  try {
    for (const idx of indices) {
      const page = pages[idx]!;
      const filename = `${String(idx + 1).padStart(2, "0")}.png`;
      const img = await pptx.render({
        target: { kind: "slide", slide: idx + 1 },
        output: "png",
        background: "white",
        ...(maxEdge !== undefined ? { maxEdge } : { scale }),
        ...callOpts,
      });
      const outPath = options.outDir
        ? join(options.outDir, filename)
        : undefined;
      if (outPath !== undefined) {
        await writeFile(outPath, img.bytes);
      }

      let cropInfo: RenderedDeckSlide["crop"];
      if (options.elementId !== undefined) {
        const bounds = findElementBounds(page.elements, options.elementId);
        if (!bounds) {
          throw new AgentError(
            "INVALID_INPUT",
            `Element "${options.elementId}" not found on slide ${idx}`,
          );
        }
        const actualScale = img.width / page.size[0];
        const rect = filterCropRect(
          bounds,
          page.size[0],
          page.size[1],
          actualScale,
        );
        const cropBytes = cropPngRgba(img.bytes, rect);
        const cropFilename = `${String(idx + 1).padStart(2, "0")}-${options.elementId.replace(/[^a-zA-Z0-9_-]/g, "_")}.png`;
        const cropPath = options.outDir
          ? join(options.outDir, cropFilename)
          : undefined;
        if (cropPath !== undefined) {
          await writeFile(cropPath, cropBytes);
        }
        cropInfo = {
          elementId: options.elementId,
          filename: cropFilename,
          path: cropPath,
          rect,
          bytes: cropBytes,
        };
      }

      rendered.push({
        pageIndex: idx,
        filename,
        path: outPath,
        width: img.width,
        height: img.height,
        bytes: img.bytes,
        crop: cropInfo,
      });
    }
    return rendered;
  } finally {
    await pptx.close();
  }
}

/**
 * Convenience helper to render a standalone PPTX file on disk into numbered PNG
 * thumbnails (`01.png`, `02.png`, ...) with withheld-marker scanning enabled.
 */
export async function renderPptxFileThumbnails(
  pptxPath: string,
  outDir: string,
  options?: {
    readonly scale?: number | undefined;
    readonly maxEdge?: number | undefined;
    readonly nativeCliPath?: string | undefined;
    readonly fontDir?: string | undefined;
    readonly signal?: AbortSignal | undefined;
  },
): Promise<
  readonly {
    readonly slide: number;
    readonly filename: string;
    readonly path: string;
    readonly width: number;
    readonly height: number;
  }[]
> {
  await mkdir(outDir, { recursive: true });
  const callOpts =
    options?.signal !== undefined ? { signal: options.signal } : undefined;
  const pptx = await Pptx.open(pptxPath, callOpts);
  try {
    const slides = await pptx.slides(callOpts);
    const out: {
      slide: number;
      filename: string;
      path: string;
      width: number;
      height: number;
    }[] = [];
    for (let i = 0; i < slides.length; i += 1) {
      const filename = `${String(i + 1).padStart(2, "0")}.png`;
      const outPath = join(outDir, filename);
      if (options?.nativeCliPath !== undefined) {
        const res = await renderWithNativeCli(
          options.nativeCliPath,
          pptxPath,
          i + 1,
          outPath,
          {
            scale: options.scale,
            maxEdge: options.maxEdge,
            fontDir: options.fontDir,
          },
        );
        out.push({
          slide: i + 1,
          filename,
          path: outPath,
          width: res.width,
          height: res.height,
        });
      } else {
        const img = await pptx.render({
          target: { kind: "slide", slide: i + 1 },
          output: "png",
          background: "white",
          ...(options?.maxEdge !== undefined
            ? { maxEdge: options.maxEdge }
            : { scale: options?.scale ?? 1 }),
          ...callOpts,
        });
        await writeFile(outPath, img.bytes);
        out.push({
          slide: i + 1,
          filename,
          path: outPath,
          width: img.width,
          height: img.height,
        });
      }
    }
    return out;
  } finally {
    await pptx.close();
  }
}
