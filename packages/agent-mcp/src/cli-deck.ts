import { readFile, writeFile } from "node:fs/promises";
import { resolve } from "node:path";
import {
  AgentError,
  DeckSessionManager,
  type DeckOutline,
  type DeckPageInput,
  type DeckPageSpec,
  type DeckSessionSnapshot,
  type DeckStyle,
} from "@wasmoffice/agent-core";
import {
  buildDeckPptx,
  renderDeckSlides,
  renderPptxFileThumbnails,
  replaceDeckSlideInPptx,
} from "./deck-pptx.js";

export interface ParsedDeckFlags {
  readonly flags: Map<string, string[]>;
  readonly booleans: Set<string>;
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function firstFlag(parsed: ParsedDeckFlags, name: string): string | undefined {
  return parsed.flags.get(name)?.[0];
}

function requireFlag(parsed: ParsedDeckFlags, name: string): string {
  const val = firstFlag(parsed, name);
  if (val === undefined || val.length === 0) {
    throw new AgentError("INVALID_INPUT", `Missing required flag --${name}`);
  }
  return val;
}

function parseIntFlag(
  parsed: ParsedDeckFlags,
  name: string,
  fallback?: number,
): number {
  const raw = firstFlag(parsed, name);
  if (raw === undefined) {
    if (fallback !== undefined) return fallback;
    throw new AgentError(
      "INVALID_INPUT",
      `Missing required integer flag --${name}`,
    );
  }
  const num = Number(raw);
  if (!Number.isInteger(num) || num < 0) {
    throw new AgentError(
      "INVALID_INPUT",
      `Flag --${name} must be a non-negative integer (got "${raw}")`,
    );
  }
  return num;
}

function parseNumberFlag(
  parsed: ParsedDeckFlags,
  name: string,
): number | undefined {
  const raw = firstFlag(parsed, name);
  if (raw === undefined) return undefined;
  const num = Number(raw);
  if (!Number.isFinite(num) || num <= 0) {
    throw new AgentError(
      "INVALID_INPUT",
      `Flag --${name} must be a positive finite number (got "${raw}")`,
    );
  }
  return num;
}

async function readJsonFile(path: string, cwd: string): Promise<unknown> {
  const full = resolve(cwd, path);
  const raw = await readFile(full, "utf8");
  try {
    return JSON.parse(raw);
  } catch (cause) {
    throw new AgentError("INVALID_INPUT", `Failed to parse JSON file ${path}`, {
      cause,
    });
  }
}

async function loadStyleArg(
  styleArg: string | undefined,
  cwd: string,
): Promise<string | Partial<DeckStyle> | undefined> {
  if (styleArg === undefined) return undefined;
  if (
    styleArg.endsWith(".json") ||
    styleArg.includes("/") ||
    styleArg.includes("\\")
  ) {
    const parsed = await readJsonFile(styleArg, cwd);
    if (!isRecord(parsed)) {
      throw new AgentError(
        "INVALID_INPUT",
        `Style file ${styleArg} must contain a JSON object`,
      );
    }
    return parsed as Partial<DeckStyle>;
  }
  return styleArg;
}

async function loadSnapshot(
  statePath: string,
  cwd: string,
): Promise<DeckSessionManager> {
  const raw = await readJsonFile(statePath, cwd);
  if (!isRecord(raw) || raw.v !== 1 || !Array.isArray(raw.pages)) {
    throw new AgentError(
      "INVALID_INPUT",
      `Invalid deck state file: ${statePath}`,
    );
  }
  const snapshot: DeckSessionSnapshot = {
    v: 1,
    style:
      raw.style === null || raw.style === undefined
        ? null
        : (raw.style as DeckStyle),
    outline:
      raw.outline === null || raw.outline === undefined
        ? null
        : (raw.outline as DeckOutline),
    pages: raw.pages as DeckSessionSnapshot["pages"],
  };
  const manager = new DeckSessionManager();
  manager.restore(snapshot);
  return manager;
}

async function saveSnapshot(
  statePath: string,
  manager: DeckSessionManager,
  cwd: string,
): Promise<string> {
  const full = resolve(cwd, statePath);
  await writeFile(full, JSON.stringify(manager.snapshot(), null, 2), "utf8");
  return full;
}

function isDeckPageSpec(
  value: Record<string, unknown>,
): value is DeckPageSpec & Record<string, unknown> {
  return (
    typeof value.title === "string" &&
    typeof value.type === "string" &&
    typeof value.layout === "string" &&
    Array.isArray(value.elements)
  );
}

function isDeckOutline(
  value: Record<string, unknown>,
): value is DeckOutline & Record<string, unknown> {
  return (
    typeof value.topic === "string" &&
    typeof value.core_hook === "string" &&
    Array.isArray(value.pages)
  );
}

async function loadPageInput(
  parsed: ParsedDeckFlags,
  cwd: string,
): Promise<DeckPageInput> {
  const specPath = firstFlag(parsed, "spec");
  const svgPath = firstFlag(parsed, "svg");
  if ((specPath !== undefined) === (svgPath !== undefined)) {
    throw new AgentError(
      "INVALID_INPUT",
      "Specify exactly one of --spec <file> or --svg <file>",
    );
  }
  if (svgPath !== undefined) {
    const svg = await readFile(resolve(cwd, svgPath), "utf8");
    return { svg };
  }
  const raw = await readJsonFile(specPath!, cwd);
  if (!isRecord(raw) || !isDeckPageSpec(raw)) {
    throw new AgentError(
      "INVALID_INPUT",
      `Page spec ${specPath} must contain string "title", "type", "layout" and an "elements" array`,
    );
  }
  return raw;
}

function normalizeDeckBuildInput(
  rawSpec: unknown,
  styleOverride: string | Partial<DeckStyle> | undefined,
  outlineOverride: DeckOutline | undefined,
): {
  readonly style: string | Partial<DeckStyle> | undefined;
  readonly outline: DeckOutline;
  readonly pages: readonly DeckPageInput[];
} {
  if (!isRecord(rawSpec) || !Array.isArray(rawSpec.pages)) {
    throw new AgentError(
      "INVALID_INPUT",
      'Deck spec JSON must contain a "pages" array',
    );
  }
  const pages = rawSpec.pages.map((p, idx) => {
    if (!isRecord(p)) {
      throw new AgentError(
        "INVALID_INPUT",
        `Deck page ${idx} must be an object`,
      );
    }
    if (typeof p.svg === "string") {
      return p as DeckPageInput;
    }
    if (!isDeckPageSpec(p)) {
      throw new AgentError(
        "INVALID_INPUT",
        `Deck page ${idx} must contain "title", "type", "layout", and "elements" (or "svg")`,
      );
    }
    return p;
  });

  const outline: DeckOutline =
    outlineOverride ??
    (isRecord(rawSpec.outline) && isDeckOutline(rawSpec.outline)
      ? rawSpec.outline
      : {
          topic:
            typeof rawSpec.title === "string" ? rawSpec.title : "Presentation",
          core_hook:
            typeof rawSpec.title === "string" ? rawSpec.title : "Presentation",
          size: [1280, 720],
          pages: pages.map((p, idx) => ({
            title:
              typeof p.title === "string" && p.title.length > 0
                ? p.title
                : `Slide ${idx + 1}`,
            type:
              idx === 0
                ? "cover"
                : pages.length > 1 && idx === pages.length - 1
                  ? "closing"
                  : "content",
            layout:
              idx === 0
                ? "cover_typography_hero"
                : pages.length > 1 && idx === pages.length - 1
                  ? "closing_summary"
                  : idx % 2 === 1
                    ? "executive_kpi_cards"
                    : "split_comparison",
            brief: typeof p.title === "string" ? p.title : `Slide ${idx + 1}`,
            image_queries: [],
          })),
        });

  const style =
    styleOverride ??
    (typeof rawSpec.style === "string" || isRecord(rawSpec.style)
      ? (rawSpec.style as string | Partial<DeckStyle>)
      : undefined);

  return { style, outline, pages };
}

export async function runDeckCommand(
  subcommand: string,
  parsed: ParsedDeckFlags,
  cwd: string,
): Promise<unknown> {
  switch (subcommand) {
    case "start": {
      const styleArg = firstFlag(parsed, "style");
      const outlinePath = requireFlag(parsed, "outline");
      const statePath = requireFlag(parsed, "state");
      const style = await loadStyleArg(styleArg, cwd);
      const rawOutline = await readJsonFile(outlinePath, cwd);
      if (!isRecord(rawOutline) || !isDeckOutline(rawOutline)) {
        throw new AgentError(
          "INVALID_INPUT",
          `Outline file ${outlinePath} must contain "topic", "core_hook", and a "pages" array`,
        );
      }
      const manager = new DeckSessionManager();
      const res = manager.start({
        ...(style !== undefined ? { style } : {}),
        outline: rawOutline,
      });
      if (!res.ok) {
        throw new AgentError("INVALID_INPUT", res.message, {
          details: { code: res.code, errors: res.errors },
        });
      }
      const savedPath = await saveSnapshot(statePath, manager, cwd);
      return {
        ok: true,
        statePath: savedPath,
        style: res.style.name,
        pageCount: res.outline.pages.length,
        warnings: res.warnings,
      };
    }

    case "page": {
      const statePath = requireFlag(parsed, "state");
      const pageIndex = parseIntFlag(parsed, "index");
      const pageInput = await loadPageInput(parsed, cwd);
      const manager = await loadSnapshot(statePath, cwd);
      const res = manager.putPage(pageIndex, pageInput);
      if (!res.ok) {
        throw new AgentError("INVALID_INPUT", res.message, {
          details: { code: res.code },
        });
      }
      await saveSnapshot(statePath, manager, cwd);
      return {
        ok: true,
        pageIndex: res.pageIndex,
        audit: res.audit,
        redaction: res.redaction,
        warnings: res.warnings,
      };
    }

    case "commit": {
      const statePath = requireFlag(parsed, "state");
      const outPath = resolve(cwd, requireFlag(parsed, "out"));
      const renderDir = firstFlag(parsed, "render-dir");
      const scale = parseNumberFlag(parsed, "scale");
      const fontPack = firstFlag(parsed, "font-pack");
      const manager = await loadSnapshot(statePath, cwd);
      const built = manager.build();
      if (!built.ok) {
        throw new AgentError(
          built.code === "MISSING_PAGE" ? "MISSING_PAGE" : "INVALID_INPUT",
          built.message,
          { details: { missingPages: built.missingPages } },
        );
      }
      const artifact = await buildDeckPptx(built.pages);
      await writeFile(outPath, artifact.pptxBytes);
      let thumbnails:
        | readonly {
            readonly pageIndex: number;
            readonly filename: string;
            readonly path?: string | undefined;
            readonly width: number;
            readonly height: number;
          }[]
        | undefined;
      if (renderDir !== undefined) {
        const rendered = await renderDeckSlides(
          artifact.pptxBytes,
          built.pages,
          {
            outDir: resolve(cwd, renderDir),
            scale,
            fontPack:
              fontPack !== undefined ? resolve(cwd, fontPack) : undefined,
          },
        );
        thumbnails = rendered.map((r) => ({
          pageIndex: r.pageIndex,
          filename: r.filename,
          path: r.path,
          width: r.width,
          height: r.height,
        }));
      }
      return {
        ok: true,
        outputPath: outPath,
        slideCount: built.pages.length,
        bytesLength: artifact.pptxBytes.byteLength,
        auditOk: built.auditOk,
        warnings: artifact.warnings,
        ...(thumbnails !== undefined ? { thumbnails } : {}),
      };
    }

    case "build": {
      const specPath = requireFlag(parsed, "spec");
      const outPath = resolve(cwd, requireFlag(parsed, "out"));
      const styleArg = firstFlag(parsed, "style");
      const outlinePath = firstFlag(parsed, "outline");
      const renderDir = firstFlag(parsed, "render-dir");
      const scale = parseNumberFlag(parsed, "scale");
      const fontPack = firstFlag(parsed, "font-pack");

      const rawSpec = await readJsonFile(specPath, cwd);
      const styleOverride = await loadStyleArg(styleArg, cwd);
      const outlineOverride =
        outlinePath !== undefined
          ? ((await readJsonFile(outlinePath, cwd)) as DeckOutline)
          : undefined;
      const input = normalizeDeckBuildInput(
        rawSpec,
        styleOverride,
        outlineOverride,
      );

      const manager = new DeckSessionManager();
      const started = manager.start({
        ...(input.style !== undefined ? { style: input.style } : {}),
        outline: input.outline,
      });
      if (!started.ok) {
        throw new AgentError("INVALID_INPUT", started.message, {
          details: { code: started.code, errors: started.errors },
        });
      }
      const warnings: string[] = [];
      for (let i = 0; i < input.pages.length; i += 1) {
        const pageRes = manager.putPage(i, input.pages[i]!);
        if (!pageRes.ok) {
          throw new AgentError("INVALID_INPUT", pageRes.message, {
            details: { code: pageRes.code, pageIndex: i },
          });
        }
        warnings.push(...pageRes.warnings);
      }
      const built = manager.build();
      if (!built.ok) {
        throw new AgentError(
          built.code === "MISSING_PAGE" ? "MISSING_PAGE" : "INVALID_INPUT",
          built.message,
          { details: { missingPages: built.missingPages } },
        );
      }
      const artifact = await buildDeckPptx(built.pages);
      await writeFile(outPath, artifact.pptxBytes);
      warnings.push(...artifact.warnings);

      let thumbnails:
        | readonly {
            readonly pageIndex: number;
            readonly filename: string;
            readonly path?: string | undefined;
            readonly width: number;
            readonly height: number;
          }[]
        | undefined;
      if (renderDir !== undefined) {
        const rendered = await renderDeckSlides(
          artifact.pptxBytes,
          built.pages,
          {
            outDir: resolve(cwd, renderDir),
            scale,
            fontPack:
              fontPack !== undefined ? resolve(cwd, fontPack) : undefined,
          },
        );
        thumbnails = rendered.map((r) => ({
          pageIndex: r.pageIndex,
          filename: r.filename,
          path: r.path,
          width: r.width,
          height: r.height,
        }));
      }
      return {
        ok: true,
        outputPath: outPath,
        slideCount: built.pages.length,
        bytesLength: artifact.pptxBytes.byteLength,
        auditOk: built.auditOk,
        warnings,
        ...(thumbnails !== undefined ? { thumbnails } : {}),
      };
    }

    case "replace": {
      const statePath = requireFlag(parsed, "state");
      const pageIndex = parseIntFlag(parsed, "index");
      const outPath = resolve(cwd, requireFlag(parsed, "out"));
      const pageInput = await loadPageInput(parsed, cwd);
      const manager = await loadSnapshot(statePath, cwd);
      const res = manager.replacePage(pageIndex, pageInput);
      if (!res.ok) {
        throw new AgentError("INVALID_INPUT", res.message, {
          details: { code: res.code },
        });
      }
      const existingBytes = await readFile(outPath);
      const replaced = await replaceDeckSlideInPptx(
        existingBytes,
        pageIndex,
        res.page,
      );
      await writeFile(outPath, replaced.pptxBytes);
      await saveSnapshot(statePath, manager, cwd);
      return {
        ok: true,
        outputPath: outPath,
        replacedPage: res.replacedPage,
        unchangedPages: res.unchangedPages,
        audit: res.audit,
        redaction: res.redaction,
        warnings: [...res.warnings, ...replaced.warnings],
      };
    }

    case "audit": {
      const statePath = requireFlag(parsed, "state");
      const manager = await loadSnapshot(statePath, cwd);
      const snapshot = manager.snapshot();
      return {
        ok: snapshot.pages.every((p) => p.audit.ok),
        status: manager.status(),
        pages: snapshot.pages.map((p) => ({
          pageIndex: p.pageIndex,
          audit: p.audit,
          redaction: p.redaction,
          warnings: p.warnings,
        })),
      };
    }

    case "render": {
      const inputPath = resolve(cwd, requireFlag(parsed, "input"));
      const outDir = resolve(cwd, requireFlag(parsed, "out-dir"));
      const scale = parseNumberFlag(parsed, "scale");
      const fontPack = firstFlag(parsed, "font-pack");
      const files = await renderPptxFileThumbnails(inputPath, outDir, {
        scale,
        fontPack: fontPack !== undefined ? resolve(cwd, fontPack) : undefined,
      });
      return {
        ok: true,
        inputPath,
        outDir,
        slides: files,
      };
    }

    default:
      throw new AgentError(
        "INVALID_INPUT",
        `Unknown deck subcommand: "${subcommand}"`,
      );
  }
}
