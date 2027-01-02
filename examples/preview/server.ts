import { createHash } from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import { makeFallbackSfnt } from "./fallback-font.js";

const PREVIEW_DIR = import.meta.dir;
const REPO_ROOT = path.resolve(PREVIEW_DIR, "../..");
const WASM_DIST_DIR = path.join(REPO_ROOT, "packages/wasm/dist");
const SURFACE_CSS_DIR = path.join(REPO_ROOT, "packages/web-core");
const RASTER_CRATE_DIR = path.join(
  REPO_ROOT,
  "native/crates/wasmoffice-raster",
);
const PREVIEW_TEMP_DIR = path.join(REPO_ROOT, ".temp/preview");
const RASTER_OUT_DIR = path.join(PREVIEW_TEMP_DIR, "raster");
const RASTER_STAMP_PATH = path.join(RASTER_OUT_DIR, ".source-sha256");
const APP_ENTRY_PATH = path.join(PREVIEW_DIR, "app.ts");

const STRICT_CSP =
  "default-src 'self'; script-src 'self' 'wasm-unsafe-eval'; style-src 'self'; style-src-attr 'none'; img-src 'self' data: blob:; connect-src 'self'; worker-src 'self' blob:; object-src 'none'";

const REQUIRED_WASM_FILES = [
  "view-docx.wasm",
  "view-xlsx.wasm",
  "view-pptx.wasm",
  "view-pdf.wasm",
  "output-docx.wasm",
  "output-xlsx.wasm",
  "output-pptx.wasm",
] as const;

const ALLOWED_WASM_FILES: ReadonlySet<string> = new Set<string>(
  REQUIRED_WASM_FILES,
);

const ALLOWED_RASTER_FILES: ReadonlySet<string> = new Set<string>([
  "wasmoffice_raster.js",
  "wasmoffice_raster_bg.wasm",
]);

interface ResolvedFont {
  readonly family: string;
  readonly source: string;
  readonly bytes: Uint8Array;
}

function parsePort(argv: readonly string[]): number {
  let raw = process.env["PORT"];
  for (let i = 2; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === "--port") {
      raw = argv[i + 1];
      i += 1;
    } else if (arg !== undefined && arg.startsWith("--port=")) {
      raw = arg.slice("--port=".length);
    }
  }
  if (raw === undefined || raw.trim() === "") return 4173;
  const parsed = Number(raw);
  if (!Number.isInteger(parsed) || parsed < 0 || parsed > 65535) {
    console.error(
      `[preview] Invalid port '${raw}'. Expected integer 0..65535.`,
    );
    process.exit(1);
  }
  return parsed;
}

function checkWasmArtifacts(): void {
  const missing = REQUIRED_WASM_FILES.filter(
    (file) => !fs.existsSync(path.join(WASM_DIST_DIR, file)),
  );
  if (missing.length > 0) {
    console.error(
      `[preview] Missing Wasm artifacts in packages/wasm/dist: ${missing.join(", ")}\nRun 'bun run build:wasm' first, then retry 'bun run preview'.`,
    );
    process.exit(1);
  }
}

function collectFiles(dir: string, out: string[]): void {
  const entries = fs.readdirSync(dir, { withFileTypes: true });
  entries.sort((a, b) => a.name.localeCompare(b.name));
  for (const entry of entries) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) collectFiles(full, out);
    else if (entry.isFile()) out.push(full);
  }
}

function computeRasterSha256(): string {
  const files = [path.join(RASTER_CRATE_DIR, "Cargo.toml")];
  const rootCargo = path.join(REPO_ROOT, "native/Cargo.toml");
  if (fs.existsSync(rootCargo)) files.push(rootCargo);
  collectFiles(path.join(RASTER_CRATE_DIR, "src"), files);
  files.sort((a, b) =>
    path.relative(REPO_ROOT, a).localeCompare(path.relative(REPO_ROOT, b)),
  );
  const hash = createHash("sha256");
  for (const file of files) {
    hash.update(path.relative(REPO_ROOT, file));
    hash.update("\0");
    hash.update(fs.readFileSync(file));
    hash.update("\0");
  }
  hash.update("features:cpu,gpu,wasm\0");
  return hash.digest("hex");
}

function ensureRasterModule(): "cached" | "rebuilt" {
  const jsPath = path.join(RASTER_OUT_DIR, "wasmoffice_raster.js");
  const wasmPath = path.join(RASTER_OUT_DIR, "wasmoffice_raster_bg.wasm");
  const expectedSha = computeRasterSha256();
  const stamp = fs.existsSync(RASTER_STAMP_PATH)
    ? fs.readFileSync(RASTER_STAMP_PATH, "utf8").trim()
    : "";
  if (
    fs.existsSync(jsPath) &&
    fs.existsSync(wasmPath) &&
    stamp === expectedSha
  ) {
    return "cached";
  }

  fs.mkdirSync(RASTER_OUT_DIR, { recursive: true });
  console.log(
    "[preview] Building browser Vello raster module via wasm-pack...",
  );
  const result = Bun.spawnSync(
    [
      "wasm-pack",
      "build",
      RASTER_CRATE_DIR,
      "--target",
      "web",
      "--release",
      "--out-dir",
      RASTER_OUT_DIR,
      "--",
      "--no-default-features",
      "--features",
      "cpu,gpu,wasm",
    ],
    { cwd: REPO_ROOT, stdout: "inherit", stderr: "inherit" },
  );
  if (result.exitCode !== 0) {
    console.error(
      `[preview] wasm-pack failed with exit code ${result.exitCode}.`,
    );
    process.exit(1);
  }
  fs.writeFileSync(RASTER_STAMP_PATH, `${expectedSha}\n`, "utf8");
  return "rebuilt";
}

async function bundleBrowserApp(): Promise<void> {
  fs.mkdirSync(PREVIEW_TEMP_DIR, { recursive: true });
  const buildResult = await Bun.build({
    entrypoints: [APP_ENTRY_PATH],
    outdir: PREVIEW_TEMP_DIR,
    target: "browser",
    format: "esm",
    naming: "app.js",
    external: ["/raster/wasmoffice_raster.js"],
  });
  if (!buildResult.success) {
    console.error("[preview] Failed to bundle examples/preview/app.ts:");
    for (const log of buildResult.logs) {
      console.error(`  [${log.level}] ${log.message}`);
    }
    process.exit(1);
  }
}

function readU16BE(bytes: Uint8Array, offset: number): number {
  return ((bytes[offset] ?? 0) << 8) | (bytes[offset + 1] ?? 0);
}

function readU32BE(bytes: Uint8Array, offset: number): number {
  return (
    (((bytes[offset] ?? 0) << 24) |
      ((bytes[offset + 1] ?? 0) << 16) |
      ((bytes[offset + 2] ?? 0) << 8) |
      (bytes[offset + 3] ?? 0)) >>>
    0
  );
}

function isSingleFaceTrueTypeSfnt(bytes: Uint8Array): boolean {
  if (bytes.byteLength < 12) return false;
  const sfntVersion = readU32BE(bytes, 0);
  if (sfntVersion !== 0x00010000 && sfntVersion !== 0x74727565) return false;
  const numTables = readU16BE(bytes, 4);
  const dirEnd = 12 + numTables * 16;
  if (numTables === 0 || dirEnd > bytes.byteLength) return false;
  let hasHead = false;
  let hasMaxp = false;
  let hasLoca = false;
  let hasGlyf = false;
  for (let i = 0; i < numTables; i += 1) {
    const base = 12 + i * 16;
    const tag = readU32BE(bytes, base);
    const offset = readU32BE(bytes, base + 8);
    const length = readU32BE(bytes, base + 12);
    if (offset + length > bytes.byteLength) return false;
    if (tag === 0x68656164) hasHead = true;
    else if (tag === 0x6d617870) hasMaxp = true;
    else if (tag === 0x6c6f6361) hasLoca = true;
    else if (tag === 0x676c7966) hasGlyf = true;
  }
  return hasHead && hasMaxp && hasLoca && hasGlyf;
}

function sanitizeFontFamilyHeader(raw: string): string {
  let out = "";
  for (let i = 0; i < raw.length; i += 1) {
    const code = raw.charCodeAt(i);
    if (code >= 0x20 && code <= 0x7e) {
      out += raw[i] ?? "";
    }
  }
  const trimmed = out.trim();
  return trimmed.length > 0 ? trimmed : "PreviewFont";
}

function resolveFont(unicode: boolean): ResolvedFont {
  const candidates: Array<{ readonly path: string; readonly family: string }> =
    [];
  if (unicode) {
    const envUnicode = process.env["WASMOFFICE_PREVIEW_UNICODE_FONT"];
    if (envUnicode) {
      candidates.push({ path: envUnicode, family: "Arial Unicode MS" });
    }
    candidates.push({
      path: "/System/Library/Fonts/Supplemental/Arial Unicode.ttf",
      family: "Arial Unicode MS",
    });
  }
  const envFont = process.env["WASMOFFICE_PREVIEW_FONT"];
  if (envFont) {
    candidates.push({
      path: envFont,
      family: path.basename(envFont).replace(/\.ttf$/i, ""),
    });
  }
  candidates.push(
    { path: "/System/Library/Fonts/Supplemental/Arial.ttf", family: "Arial" },
    { path: "/Library/Fonts/Arial.ttf", family: "Arial" },
    {
      path: "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
      family: "DejaVu Sans",
    },
    {
      path: "/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf",
      family: "Liberation Sans",
    },
    {
      path: "/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf",
      family: "Noto Sans",
    },
    { path: "C:\\Windows\\Fonts\\arial.ttf", family: "Arial" },
  );
  for (const c of candidates) {
    try {
      if (!fs.statSync(c.path).isFile()) continue;
      const bytes = fs.readFileSync(c.path);
      if (!isSingleFaceTrueTypeSfnt(bytes)) continue;
      return {
        family: sanitizeFontFamilyHeader(c.family),
        source: c.path,
        bytes,
      };
    } catch {
      continue;
    }
  }
  return {
    family: "WasmOffice Fallback",
    source: "built-in SFNT fallback",
    bytes: makeFallbackSfnt(),
  };
}

function makeHeaders(
  contentType: string,
  extra?: Readonly<Record<string, string>>,
): Headers {
  const headers = new Headers({
    "Content-Type": contentType,
    "Content-Security-Policy": STRICT_CSP,
    "Cache-Control": "no-store",
    "X-Content-Type-Options": "nosniff",
  });
  if (extra !== undefined) {
    for (const [k, v] of Object.entries(extra)) headers.set(k, v);
  }
  return headers;
}

function notFound(): Response {
  return new Response("Not Found", {
    status: 404,
    headers: makeHeaders("text/plain; charset=utf-8"),
  });
}

function serveFile(
  dir: string,
  filename: string,
  contentType: string,
): Response {
  let realDir: string;
  let realTarget: string;
  try {
    realDir = fs.realpathSync(dir);
    realTarget = fs.realpathSync(path.join(dir, filename));
  } catch {
    return notFound();
  }
  const prefix = realDir.endsWith(path.sep) ? realDir : `${realDir}${path.sep}`;
  if (!realTarget.startsWith(prefix)) return notFound();
  try {
    if (!fs.statSync(realTarget).isFile()) return notFound();
  } catch {
    return notFound();
  }
  return new Response(Bun.file(realTarget), {
    status: 200,
    headers: makeHeaders(contentType),
  });
}

async function main(): Promise<void> {
  const port = parsePort(process.argv);
  checkWasmArtifacts();
  const rasterStatus = ensureRasterModule();
  await bundleBrowserApp();
  const regularFont = resolveFont(false);
  const unicodeFont = resolveFont(true);

  const server = Bun.serve({
    hostname: "127.0.0.1",
    port,
    fetch(request: Request): Response {
      if (request.method !== "GET" && request.method !== "HEAD") {
        return new Response("Method Not Allowed", {
          status: 405,
          headers: makeHeaders("text/plain; charset=utf-8"),
        });
      }
      const url = new URL(request.url);
      const p = url.pathname;
      if (p === "/" || p === "/index.html") {
        return serveFile(PREVIEW_DIR, "index.html", "text/html; charset=utf-8");
      }
      if (p === "/styles.css") {
        return serveFile(PREVIEW_DIR, "styles.css", "text/css; charset=utf-8");
      }
      if (p === "/surface.css") {
        return serveFile(
          SURFACE_CSS_DIR,
          "surface.css",
          "text/css; charset=utf-8",
        );
      }
      if (p === "/app.js") {
        return serveFile(
          PREVIEW_TEMP_DIR,
          "app.js",
          "text/javascript; charset=utf-8",
        );
      }
      if (p === "/font") {
        const font =
          url.searchParams.get("unicode") === "1" ? unicodeFont : regularFont;
        return new Response(new Uint8Array(font.bytes), {
          status: 200,
          headers: makeHeaders("font/ttf", {
            "X-WasmOffice-Font-Family": sanitizeFontFamilyHeader(font.family),
          }),
        });
      }
      if (p.startsWith("/raster/")) {
        const file = p.slice("/raster/".length);
        if (!ALLOWED_RASTER_FILES.has(file)) return notFound();
        const ct = file.endsWith(".wasm")
          ? "application/wasm"
          : "text/javascript; charset=utf-8";
        return serveFile(RASTER_OUT_DIR, file, ct);
      }
      if (p.startsWith("/wasm/")) {
        const file = p.slice("/wasm/".length);
        if (!ALLOWED_WASM_FILES.has(file)) return notFound();
        return serveFile(WASM_DIST_DIR, file, "application/wasm");
      }
      return notFound();
    },
  });

  console.log(
    `WasmOffice SDK Preview running at http://127.0.0.1:${server.port}`,
  );
  console.log(
    `  Wasm artifacts: ${REQUIRED_WASM_FILES.length}/${REQUIRED_WASM_FILES.length} ready (packages/wasm/dist)`,
  );
  console.log(`  Raster module : ${rasterStatus} (.temp/preview/raster)`);
  console.log(
    `  Default font  : ${regularFont.family} (${regularFont.source})`,
  );
  console.log(
    `  Unicode font  : ${unicodeFont.family} (${unicodeFont.source})`,
  );

  const shutdown = (): void => {
    server.stop(true);
    process.exit(0);
  };
  process.on("SIGINT", shutdown);
  process.on("SIGTERM", shutdown);
}

await main();
