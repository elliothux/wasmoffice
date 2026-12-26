import { spawn } from "node:child_process";
import { createHash } from "node:crypto";
import { AgentError } from "@wasmoffice/agent-core";

const MAX_SVG_BYTES = 512 * 1024;
const MAX_CACHE_ENTRIES = 256;
const PNG_SIGNATURE = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a] as const;

const FORBIDDEN_PATTERNS: readonly {
  readonly re: RegExp;
  readonly label: string;
}[] = [
  { re: /<script\b/i, label: "<script>" },
  { re: /<foreignObject\b/i, label: "<foreignObject>" },
  { re: /\bon[a-z]+\s*=/i, label: "inline event handler" },
  { re: /javascript\s*:/i, label: "javascript: URL" },
  { re: /<!ENTITY\b/i, label: "XML ENTITY declaration" },
];

const HREF_ATTR_RE = /\b(?:xlink:)?href\s*=\s*(?:"([^"]*)"|'([^']*)')/gi;

const rasterCache = new Map<string, Uint8Array>();

export interface RasterizeSvgOptions {
  readonly width: number;
  readonly height: number;
  readonly signal?: AbortSignal | undefined;
}

function clampDimension(value: number): number {
  if (!Number.isFinite(value)) return 96;
  return Math.max(16, Math.min(2048, Math.round(value)));
}

function hasPngSignature(bytes: Uint8Array): boolean {
  if (bytes.byteLength < PNG_SIGNATURE.length) return false;
  for (let i = 0; i < PNG_SIGNATURE.length; i += 1) {
    if (bytes[i] !== PNG_SIGNATURE[i]) return false;
  }
  return true;
}

/**
 * Validate SVG markup before passing it to an external rasterizer.
 * Rejects scripts, event handlers, foreignObject, XML entities, and external URLs.
 */
export function sanitizeSvgMarkup(rawSvg: string): string {
  const svg = rawSvg.trim();
  if (svg.length === 0) {
    throw new AgentError("INVALID_INPUT", "SVG markup must not be empty");
  }
  const byteLength = Buffer.byteLength(svg, "utf8");
  if (byteLength > MAX_SVG_BYTES) {
    throw new AgentError(
      "BUDGET_EXCEEDED",
      `SVG markup exceeds ${MAX_SVG_BYTES}-byte limit`,
    );
  }
  if (!/<svg\b/i.test(svg)) {
    throw new AgentError(
      "INVALID_INPUT",
      "SVG markup must contain an <svg> root element",
    );
  }
  for (const rule of FORBIDDEN_PATTERNS) {
    if (rule.re.test(svg)) {
      throw new AgentError(
        "FORBIDDEN",
        `SVG markup contains disallowed construct: ${rule.label}`,
      );
    }
  }
  HREF_ATTR_RE.lastIndex = 0;
  let match = HREF_ATTR_RE.exec(svg);
  while (match !== null) {
    const val = (match[1] ?? match[2] ?? "").trim();
    const safeLocal = val.length === 0 || val.startsWith("#");
    const safeData = /^data:image\/(?:png|jpeg|jpg|gif);base64,/i.test(val);
    if (!safeLocal && !safeData) {
      throw new AgentError(
        "FORBIDDEN",
        `SVG markup contains disallowed external href: ${val.slice(0, 80)}`,
      );
    }
    match = HREF_ATTR_RE.exec(svg);
  }
  return svg;
}

function runBinary(
  bin: string,
  args: readonly string[],
  input: Buffer,
  signal?: AbortSignal,
): Promise<{
  readonly code: number | null;
  readonly stdout: Buffer;
  readonly stderr: string;
  readonly notFound: boolean;
}> {
  return new Promise((resolveRun) => {
    let stdoutChunks: Buffer[] = [];
    let stderrText = "";
    let settled = false;
    const child = spawn(bin, args, {
      stdio: ["pipe", "pipe", "pipe"],
      ...(signal ? { signal } : {}),
    });
    const finish = (result: {
      code: number | null;
      stdout: Buffer;
      stderr: string;
      notFound: boolean;
    }) => {
      if (settled) return;
      settled = true;
      resolveRun(result);
    };
    child.on("error", (err: NodeJS.ErrnoException) => {
      finish({
        code: -1,
        stdout: Buffer.alloc(0),
        stderr: err.message,
        notFound: err.code === "ENOENT",
      });
    });
    child.stdout.on("data", (chunk: Buffer) => {
      stdoutChunks.push(chunk);
    });
    child.stderr.on("data", (chunk: Buffer) => {
      stderrText += chunk.toString("utf8");
    });
    child.on("close", (code) => {
      finish({
        code,
        stdout: Buffer.concat(stdoutChunks),
        stderr: stderrText,
        notFound: false,
      });
    });
    child.stdin.on("error", () => {
      /* Process may exit before consuming full stdin. */
    });
    child.stdin.end(input);
  });
}

/** Detect which local SVG rasterizer binary is available on PATH. */
export async function detectSvgRasterizer(): Promise<
  "rsvg-convert" | "magick" | null
> {
  const probe = (bin: string, arg: string) =>
    runBinary(bin, [arg], Buffer.alloc(0));
  const rsvg = await probe("rsvg-convert", "--version");
  if (!rsvg.notFound && rsvg.code === 0) return "rsvg-convert";
  const magick = await probe("magick", "-version");
  if (!magick.notFound && magick.code === 0) return "magick";
  return null;
}

/**
 * Sanitize and rasterize SVG markup into transparent PNG bytes using
 * `rsvg-convert` (preferred) or ImageMagick `magick` fallback.
 */
export async function rasterizeSvgToPng(
  rawSvg: string,
  options: RasterizeSvgOptions,
): Promise<Uint8Array> {
  const svg = sanitizeSvgMarkup(rawSvg);
  const width = clampDimension(options.width);
  const height = clampDimension(options.height);
  const cacheKey = createHash("sha256")
    .update(`${width}x${height}\0${svg}`)
    .digest("hex");
  const cached = rasterCache.get(cacheKey);
  if (cached) {
    rasterCache.delete(cacheKey);
    rasterCache.set(cacheKey, cached);
    return cached.slice();
  }

  const input = Buffer.from(svg, "utf8");
  let result = await runBinary(
    "rsvg-convert",
    ["-w", String(width), "-h", String(height), "-f", "png"],
    input,
    options.signal,
  );
  if (result.notFound) {
    result = await runBinary(
      "magick",
      [
        "-background",
        "none",
        "svg:-",
        "-resize",
        `${width}x${height}`,
        "png:-",
      ],
      input,
      options.signal,
    );
  }
  if (result.notFound) {
    throw new AgentError(
      "TOOL_FAILED",
      "No SVG rasterizer found on PATH (install librsvg/rsvg-convert or ImageMagick).",
    );
  }
  if (result.code !== 0) {
    throw new AgentError(
      "INVALID_INPUT",
      `SVG rasterization failed (exit ${String(result.code)}): ${result.stderr.trim().slice(0, 240)}`,
    );
  }
  const pngBytes = new Uint8Array(result.stdout);
  if (!hasPngSignature(pngBytes)) {
    throw new AgentError(
      "TOOL_FAILED",
      "SVG rasterizer did not return a valid PNG byte stream",
    );
  }
  rasterCache.set(cacheKey, pngBytes);
  if (rasterCache.size > MAX_CACHE_ENTRIES) {
    const oldest = rasterCache.keys().next().value;
    if (oldest !== undefined) rasterCache.delete(oldest);
  }
  return pngBytes.slice();
}
