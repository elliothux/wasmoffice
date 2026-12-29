#!/usr/bin/env node
import { createHash, randomBytes } from "node:crypto";
import { constants, realpathSync } from "node:fs";
import {
  lstat,
  mkdir,
  open as fsOpen,
  readdir,
  readFile,
  realpath,
  rename,
  rm,
  writeFile,
} from "node:fs/promises";
import { dirname, join, relative, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import {
  assetsManifest,
  type AssetsManifest,
} from "@wasmoffice/wasm/assets.manifest";
import { sdkAbi } from "@wasmoffice/wasm/engine-source";
import type { OfficeFormat } from "./assets.js";
import {
  parseWorkerPackagesManifest,
  type WorkerPackageEntry,
} from "./parse-assets-manifest.js";

const allFormats: readonly OfficeFormat[] = ["docx", "xlsx", "pptx", "pdf"];
const allImporterFamilies = [
  "odf",
  "xml-packages",
  "publication",
  "legacy",
  "iwork",
] as const;
type ImporterFamily = (typeof allImporterFamilies)[number];
const sha256Pattern = /^[0-9a-f]{64}$/;
const maxExistingManifestBytes = 256 * 1024;
const maxExistingAssetBytes = 48 * 1024 * 1024;
const nonBlockReadFlags =
  constants.O_RDONLY |
  (constants.O_NOFOLLOW ?? 0) |
  (constants.O_NONBLOCK ?? 0);

const fontNoticeFiles = ["fonts/LICENSE-OFL.txt", "fonts/NOTICE"] as const;
const pdfNoticeFiles = ["adobe-cmaps.LICENSE"] as const;

export interface CopyAssetsOptions {
  readonly outDir: string;
  readonly formats?: readonly OfficeFormat[];
  readonly includeFonts?: boolean;
}

export interface CopiedAssetReport {
  readonly outDir: string;
  readonly version: string;
  readonly abi: number;
  readonly formats: readonly OfficeFormat[];
  readonly files: readonly string[];
}

interface VerifiedFontPackFile {
  readonly rel: string;
  readonly sha256: string;
}

function sha256Hex(bytes: Uint8Array): string {
  return createHash("sha256").update(bytes).digest("hex");
}

function isPlainObject(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function assertSafeRelativePath(rel: string, seen: Set<string>): void {
  if (
    typeof rel !== "string" ||
    rel.length === 0 ||
    rel.startsWith("/") ||
    rel.includes("\\") ||
    rel.includes("\0") ||
    rel.includes("?") ||
    rel.includes("#") ||
    /^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(rel)
  ) {
    throw new Error(`Invalid SDK asset relative path: ${String(rel)}`);
  }
  const segments = rel.split("/");
  if (segments.some((seg) => seg === "" || seg === "." || seg === "..")) {
    throw new Error(`Unsafe SDK asset relative path: ${rel}`);
  }
  if (seen.has(rel)) {
    throw new Error(`Duplicate SDK asset output path: ${rel}`);
  }
  seen.add(rel);
}

function isEnoent(error: unknown): boolean {
  return (
    typeof error === "object" &&
    error !== null &&
    "code" in error &&
    (error as { code?: unknown }).code === "ENOENT"
  );
}

function isSameOrAncestor(candidate: string, target: string): boolean {
  const rel = relative(candidate, target);
  return rel === "" || (!rel.startsWith("..") && !rel.includes("\0"));
}

async function assertSafeOutputDirectory(outDir: string): Promise<void> {
  const cwd = resolve(process.cwd());
  const resolvedOut = resolve(outDir);
  if (dirname(resolvedOut) === resolvedOut) {
    throw new Error(`Refusing filesystem root as asset output: ${resolvedOut}`);
  }
  if (isSameOrAncestor(resolvedOut, cwd)) {
    throw new Error(
      `Refusing current working directory or its ancestor as asset output: ${resolvedOut}`,
    );
  }
  let cursor = dirname(resolvedOut);
  const realCwd = await realpath(cwd).catch(() => cwd);
  while (true) {
    const isDarwinSystemLink =
      process.platform === "darwin" &&
      (cursor === "/var" || cursor === "/tmp" || cursor === "/etc");
    if (!isDarwinSystemLink) {
      try {
        const info = await lstat(cursor);
        if (info.isSymbolicLink()) {
          throw new Error(
            `Refusing symlink ancestor in asset output path: ${cursor}`,
          );
        }
        if (!info.isDirectory()) {
          throw new Error(
            `Asset output ancestor is not a directory: ${cursor}`,
          );
        }
      } catch (error) {
        if (!isEnoent(error)) throw error;
      }
    }
    const parent = dirname(cursor);
    if (parent === cursor) break;
    cursor = parent;
  }
  const realOut = await realpath(resolvedOut).catch(() => undefined);
  if (
    realOut &&
    (dirname(realOut) === realOut || isSameOrAncestor(realOut, realCwd))
  ) {
    throw new Error(
      `Refusing unsafe resolved asset output directory: ${realOut}`,
    );
  }
}

async function readRegularFileBounded(
  path: string,
  maxBytes: number,
): Promise<Uint8Array> {
  const handle = await fsOpen(path, nonBlockReadFlags);
  try {
    const info = await handle.stat();
    if (!info.isFile()) {
      throw new Error(`Refusing non-regular file in asset output: ${path}`);
    }
    if (info.size > maxBytes) {
      throw new Error(
        `Refusing oversized file (${info.size} bytes > ${maxBytes}) in asset output: ${path}`,
      );
    }
    const chunks: Uint8Array[] = [];
    const buf = Buffer.allocUnsafe(64 * 1024);
    let total = 0;
    while (true) {
      const { bytesRead } = await handle.read(buf, 0, buf.length, null);
      if (bytesRead === 0) break;
      total += bytesRead;
      if (total > maxBytes) {
        throw new Error(
          `Refusing oversized file (> ${maxBytes} bytes) in asset output: ${path}`,
        );
      }
      chunks.push(Uint8Array.from(buf.subarray(0, bytesRead)));
    }
    const out = new Uint8Array(total);
    let offset = 0;
    for (const chunk of chunks) {
      out.set(chunk, offset);
      offset += chunk.byteLength;
    }
    return out;
  } finally {
    await handle.close();
  }
}

async function sha256RegularFileBounded(
  path: string,
  maxBytes: number,
): Promise<string> {
  const handle = await fsOpen(path, nonBlockReadFlags);
  try {
    const info = await handle.stat();
    if (!info.isFile()) {
      throw new Error(`Refusing non-regular file in asset output: ${path}`);
    }
    if (info.size > maxBytes) {
      throw new Error(
        `Refusing oversized file (${info.size} bytes > ${maxBytes}) in asset output: ${path}`,
      );
    }
    const hash = createHash("sha256");
    const buf = Buffer.allocUnsafe(64 * 1024);
    let total = 0;
    while (true) {
      const { bytesRead } = await handle.read(buf, 0, buf.length, null);
      if (bytesRead === 0) break;
      total += bytesRead;
      if (total > maxBytes) {
        throw new Error(
          `Refusing oversized file (> ${maxBytes} bytes) in asset output: ${path}`,
        );
      }
      hash.update(buf.subarray(0, bytesRead));
    }
    return hash.digest("hex");
  } finally {
    await handle.close();
  }
}

function parseBundledFontPackEntries(
  rawBytes: Uint8Array,
  expectedManifestSha: string,
  label: string,
): readonly VerifiedFontPackFile[] {
  const actualManifestSha = sha256Hex(rawBytes);
  if (actualManifestSha !== expectedManifestSha) {
    throw new Error(
      `Bundled fonts.manifest.json integrity mismatch (${label}): expected ${expectedManifestSha}, got ${actualManifestSha}`,
    );
  }
  const parsed: unknown = JSON.parse(new TextDecoder().decode(rawBytes));
  if (
    !isPlainObject(parsed) ||
    parsed.schemaVersion !== 1 ||
    !Array.isArray(parsed.files)
  ) {
    throw new Error(`Invalid bundled fonts.manifest.json at ${label}`);
  }
  const entries: VerifiedFontPackFile[] = [
    { rel: "fonts/fonts.manifest.json", sha256: actualManifestSha },
  ];
  const seen = new Set<string>(["fonts/fonts.manifest.json"]);
  for (const item of parsed.files) {
    if (
      !isPlainObject(item) ||
      typeof item.file !== "string" ||
      typeof item.fileSha256 !== "string" ||
      !sha256Pattern.test(item.fileSha256)
    ) {
      throw new Error(`Invalid font file entry in ${label}`);
    }
    const rel = `fonts/${item.file}`;
    assertSafeRelativePath(rel, seen);
    entries.push({ rel, sha256: item.fileSha256 });
  }
  return entries;
}

async function loadVerifiedExistingDeployment(
  outDir: string,
  wasmDistDir: string,
): Promise<Map<string, string>> {
  const manifestPath = join(outDir, "assets.manifest.json");
  let rawBytes: Uint8Array;
  try {
    const info = await lstat(manifestPath);
    if (info.isSymbolicLink() || !info.isFile()) {
      throw new Error(
        `Refusing non-empty output directory without regular assets.manifest.json: ${outDir}`,
      );
    }
    rawBytes = await readRegularFileBounded(
      manifestPath,
      maxExistingManifestBytes,
    );
  } catch (error) {
    if (isEnoent(error)) {
      throw new Error(
        `Refusing non-empty output directory containing non-SDK files (missing assets.manifest.json): ${outDir}`,
      );
    }
    throw error;
  }
  let parsed: unknown;
  try {
    parsed = JSON.parse(new TextDecoder().decode(rawBytes));
  } catch {
    throw new Error(
      `Refusing non-empty output directory with invalid assets.manifest.json: ${outDir}`,
    );
  }
  if (
    !isPlainObject(parsed) ||
    Object.hasOwn(parsed, "fonts") ||
    Object.hasOwn(parsed, "defaultProfile") ||
    Object.hasOwn(parsed, "profile") ||
    parsed.version !== assetsManifest.version ||
    parsed.abi !== assetsManifest.abi ||
    !isPlainObject(parsed.engines) ||
    !isPlainObject(parsed.workers)
  ) {
    throw new Error(
      `Refusing non-empty output directory with unrecognized assets.manifest.json: ${outDir}`,
    );
  }
  const owned = new Map<string, string>([
    ["assets.manifest.json", sha256Hex(rawBytes)],
  ]);
  const deployedFormats = new Set<OfficeFormat>();
  for (const [key, entry] of Object.entries(parsed.engines)) {
    if (!allFormats.includes(key as OfficeFormat)) {
      throw new Error(
        `Refusing non-empty output directory with unknown engine "${key}" in assets.manifest.json: ${outDir}`,
      );
    }
    const format = key as OfficeFormat;
    const trustedEngine = assetsManifest.engines[format];
    if (
      !isPlainObject(entry) ||
      entry.file !== trustedEngine.file ||
      entry.sha256 !== trustedEngine.sha256
    ) {
      throw new Error(
        `Refusing non-empty output directory with untrusted engine entry "${key}" in assets.manifest.json: ${outDir}`,
      );
    }
    owned.set(trustedEngine.file, trustedEngine.sha256);
    deployedFormats.add(format);
  }
  const workerFormats = new Set<OfficeFormat>();
  for (const [key, entry] of Object.entries(parsed.workers)) {
    if (!allFormats.includes(key as OfficeFormat)) {
      throw new Error(
        `Refusing non-empty output directory with unknown worker "${key}" in assets.manifest.json: ${outDir}`,
      );
    }
    const format = key as OfficeFormat;
    const trustedWorker = assetsManifest.workers[format];
    if (
      !isPlainObject(entry) ||
      entry.file !== trustedWorker.file ||
      entry.sha256 !== trustedWorker.sha256
    ) {
      throw new Error(
        `Refusing non-empty output directory with untrusted worker entry "${key}" in assets.manifest.json: ${outDir}`,
      );
    }
    owned.set(trustedWorker.file, trustedWorker.sha256);
    workerFormats.add(format);
  }
  if (
    deployedFormats.size === 0 ||
    deployedFormats.size !== workerFormats.size ||
    [...deployedFormats].some((fmt) => !workerFormats.has(fmt))
  ) {
    throw new Error(
      `Refusing non-empty output directory without matching deployed format engines and workers in assets.manifest.json: ${outDir}`,
    );
  }
  if (parsed.inspect !== undefined) {
    const trustedInspect = assetsManifest.inspect;
    if (
      !isPlainObject(parsed.inspect) ||
      parsed.inspect.file !== trustedInspect.file ||
      parsed.inspect.sha256 !== trustedInspect.sha256
    ) {
      throw new Error(
        `Refusing non-empty output directory with untrusted inspect entry in assets.manifest.json: ${outDir}`,
      );
    }
    owned.set(trustedInspect.file, trustedInspect.sha256);
  }
  if (parsed.collaboration !== undefined) {
    const trustedCollaboration = assetsManifest.collaboration;
    if (
      !isPlainObject(parsed.collaboration) ||
      parsed.collaboration.file !== trustedCollaboration.file ||
      parsed.collaboration.sha256 !== trustedCollaboration.sha256
    ) {
      throw new Error(
        `Refusing non-empty output directory with untrusted collaboration entry in assets.manifest.json: ${outDir}`,
      );
    }
    owned.set(trustedCollaboration.file, trustedCollaboration.sha256);
  }
  if (parsed.importers !== undefined) {
    if (!isPlainObject(parsed.importers)) {
      throw new Error(
        `Refusing non-empty output directory with invalid importers map in assets.manifest.json: ${outDir}`,
      );
    }
    for (const [key, entry] of Object.entries(parsed.importers)) {
      if (!allImporterFamilies.includes(key as ImporterFamily)) {
        throw new Error(
          `Refusing non-empty output directory with unknown importer "${key}" in assets.manifest.json: ${outDir}`,
        );
      }
      const trustedImporter = assetsManifest.importers[key as ImporterFamily];
      if (
        !isPlainObject(entry) ||
        entry.file !== trustedImporter.file ||
        entry.sha256 !== trustedImporter.sha256
      ) {
        throw new Error(
          `Refusing non-empty output directory with untrusted importer entry "${key}" in assets.manifest.json: ${outDir}`,
        );
      }
      owned.set(trustedImporter.file, trustedImporter.sha256);
    }
  }
  if (parsed.bundledFontsManifestSha256 !== undefined) {
    if (
      parsed.bundledFontsManifestSha256 !==
      assetsManifest.bundledFontsManifestSha256
    ) {
      throw new Error(
        `Refusing non-empty output directory with untrusted bundledFontsManifestSha256 in assets.manifest.json: ${outDir}`,
      );
    }
    const existingFontsManifest = await readRegularFileBounded(
      join(outDir, "fonts/fonts.manifest.json"),
      maxExistingManifestBytes,
    );
    const fontEntries = parseBundledFontPackEntries(
      existingFontsManifest,
      assetsManifest.bundledFontsManifestSha256,
      join(outDir, "fonts/fonts.manifest.json"),
    );
    for (const entry of fontEntries) {
      owned.set(entry.rel, entry.sha256);
    }
    for (const notice of fontNoticeFiles) {
      const noticeBytes = await readRegularFileBounded(
        join(wasmDistDir, notice),
        maxExistingManifestBytes,
      );
      owned.set(notice, sha256Hex(noticeBytes));
    }
  }
  if (deployedFormats.has("pdf")) {
    for (const notice of pdfNoticeFiles) {
      const noticeBytes = await readRegularFileBounded(
        join(wasmDistDir, notice),
        maxExistingManifestBytes,
      );
      owned.set(notice, sha256Hex(noticeBytes));
    }
  }
  return owned;
}

async function assertOnlySdkOwnedEntries(
  outDir: string,
  ownedFiles: ReadonlyMap<string, string>,
  relDir = "",
  seen = new Set<string>(),
): Promise<void> {
  const dirPath = relDir ? join(outDir, relDir) : outDir;
  const entries = await readdir(dirPath);
  for (const name of entries) {
    const rel = relDir ? `${relDir}/${name}` : name;
    const full = join(outDir, rel);
    const info = await lstat(full);
    if (info.isSymbolicLink()) {
      throw new Error(`Refusing symlink target in asset output: ${full}`);
    }
    if (info.isDirectory()) {
      const hasOwnedChild = [...ownedFiles.keys()].some((item) =>
        item.startsWith(`${rel}/`),
      );
      if (!hasOwnedChild) {
        throw new Error(
          `Refusing to replace directory containing unrelated subdirectory "${rel}": ${outDir}`,
        );
      }
      await assertOnlySdkOwnedEntries(outDir, ownedFiles, rel, seen);
    } else if (!info.isFile()) {
      throw new Error(`Refusing non-regular file in asset output: ${full}`);
    } else {
      const expectedSha = ownedFiles.get(rel);
      if (expectedSha === undefined) {
        throw new Error(
          `Refusing to replace directory containing unrelated file "${rel}": ${outDir}`,
        );
      }
      const maxBytes =
        rel === "assets.manifest.json" || rel === "fonts/fonts.manifest.json"
          ? maxExistingManifestBytes
          : maxExistingAssetBytes;
      const actualSha = await sha256RegularFileBounded(full, maxBytes);
      if (actualSha !== expectedSha) {
        throw new Error(
          `Refusing to replace directory containing modified or non-SDK file "${rel}": ${outDir}`,
        );
      }
      seen.add(rel);
    }
  }
  if (relDir === "") {
    for (const expected of ownedFiles.keys()) {
      if (!seen.has(expected)) {
        throw new Error(
          `Refusing to replace directory missing declared SDK file "${expected}": ${outDir}`,
        );
      }
    }
  }
}

async function assertNoSymlinkPath(
  path: string,
  expectDir = false,
): Promise<boolean> {
  try {
    const info = await lstat(path);
    if (info.isSymbolicLink()) {
      throw new Error(`Refusing symlink target in asset output: ${path}`);
    }
    if (expectDir && !info.isDirectory()) {
      throw new Error(`Asset output path is not a directory: ${path}`);
    }
    if (!expectDir && info.isDirectory()) {
      throw new Error(`Asset output file collides with directory: ${path}`);
    }
    return true;
  } catch (error) {
    if (isEnoent(error)) return false;
    throw error;
  }
}

function resolvePackageFile(specifier: string): string {
  return fileURLToPath(import.meta.resolve(specifier));
}

async function readVerified(
  specifier: string,
  expectedSha256: string,
  label: string,
): Promise<Uint8Array> {
  if (!sha256Pattern.test(expectedSha256)) {
    throw new Error(`Invalid SHA-256 digest for ${label} (${specifier})`);
  }
  const path = resolvePackageFile(specifier);
  const bytes = new Uint8Array(await readFile(path));
  const actual = sha256Hex(bytes);
  if (actual !== expectedSha256) {
    throw new Error(
      `Asset integrity mismatch for ${label} (${specifier}): expected SHA-256 ${expectedSha256}, got ${actual}`,
    );
  }
  return bytes;
}

async function loadWorkerPackages(): Promise<
  Readonly<Record<OfficeFormat, WorkerPackageEntry>>
> {
  const path = resolvePackageFile(
    "@wasmoffice/wasm/worker-packages.generated.json",
  );
  const raw = JSON.parse(await readFile(path, "utf8")) as unknown;
  return parseWorkerPackagesManifest(raw);
}

/** Verify and copy same-build Wasm engines, Workers, bundled fonts pack, and dual manifests. */
export async function copySdkAssets(
  options: CopyAssetsOptions,
): Promise<CopiedAssetReport> {
  const formats = options.formats?.length
    ? [...new Set(options.formats)]
    : [...allFormats];
  for (const format of formats) {
    if (!allFormats.includes(format)) {
      throw new Error(`Unsupported format: ${String(format)}`);
    }
  }
  if (assetsManifest.abi !== sdkAbi) {
    throw new Error(
      `Unsupported @wasmoffice/wasm asset manifest ABI ${assetsManifest.abi}; expected ${sdkAbi}`,
    );
  }
  const workerPackages = await loadWorkerPackages();

  const outDir = resolve(options.outDir);
  const staged = new Map<string, Uint8Array>();
  const seenPaths = new Set<string>();
  const copied: string[] = [];

  const filteredEngines: Partial<
    Record<OfficeFormat, AssetsManifest["engines"][OfficeFormat]>
  > = {};
  const filteredWorkers: Partial<
    Record<OfficeFormat, AssetsManifest["workers"][OfficeFormat]>
  > = {};

  for (const format of formats) {
    const engine = assetsManifest.engines[format];
    assertSafeRelativePath(engine.file, seenPaths);
    const engineBytes = await readVerified(
      `@wasmoffice/wasm/${engine.file}`,
      engine.sha256,
      `${format} engine (@wasmoffice/wasm)`,
    );
    staged.set(engine.file, engineBytes);
    copied.push(engine.file);
    filteredEngines[format] = engine;

    const worker = assetsManifest.workers[format];
    const workerPkg = workerPackages[format];
    if (workerPkg.file !== worker.file || workerPkg.sha256 !== worker.sha256) {
      throw new Error(
        `worker-packages.generated.json mismatch for ${format}: does not match assets.manifest.json`,
      );
    }
    assertSafeRelativePath(worker.file, seenPaths);
    const workerBytes = await readVerified(
      workerPkg.exportPath,
      worker.sha256,
      `${format} worker (${workerPkg.package})`,
    );
    staged.set(worker.file, workerBytes);
    copied.push(worker.file);
    filteredWorkers[format] = worker;
  }

  const inspectEntry = assetsManifest.inspect;
  assertSafeRelativePath(inspectEntry.file, seenPaths);
  const inspectBytes = await readVerified(
    `@wasmoffice/wasm/${inspectEntry.file}`,
    inspectEntry.sha256,
    "format probe (inspect.wasm @wasmoffice/wasm)",
  );
  staged.set(inspectEntry.file, inspectBytes);
  copied.push(inspectEntry.file);

  const collaborationEntry = assetsManifest.collaboration;
  assertSafeRelativePath(collaborationEntry.file, seenPaths);
  const collaborationBytes = await readVerified(
    `@wasmoffice/wasm/${collaborationEntry.file}`,
    collaborationEntry.sha256,
    "collaboration engine (collaboration.wasm @wasmoffice/wasm)",
  );
  staged.set(collaborationEntry.file, collaborationBytes);
  copied.push(collaborationEntry.file);

  const filteredImporters: Partial<
    Record<ImporterFamily, AssetsManifest["importers"][ImporterFamily]>
  > = {};
  for (const family of allImporterFamilies) {
    const entry = assetsManifest.importers[family];
    assertSafeRelativePath(entry.file, seenPaths);
    const bytes = await readVerified(
      `@wasmoffice/wasm/${entry.file}`,
      entry.sha256,
      `${family} importer (${entry.file} @wasmoffice/wasm)`,
    );
    staged.set(entry.file, bytes);
    copied.push(entry.file);
    filteredImporters[family] = entry;
  }

  const includeFonts = options.includeFonts ?? true;
  const wasmDistDir = dirname(resolvePackageFile("@wasmoffice/wasm/docx.wasm"));
  const fontsManifestBytes = await readVerified(
    "@wasmoffice/wasm/fonts/fonts.manifest.json",
    assetsManifest.bundledFontsManifestSha256,
    "bundled fonts manifest (@wasmoffice/wasm)",
  );
  const fontEntries = parseBundledFontPackEntries(
    fontsManifestBytes,
    assetsManifest.bundledFontsManifestSha256,
    "@wasmoffice/wasm/fonts/fonts.manifest.json",
  );
  if (includeFonts) {
    assertSafeRelativePath("fonts/fonts.manifest.json", seenPaths);
    staged.set("fonts/fonts.manifest.json", fontsManifestBytes);
    copied.push("fonts/fonts.manifest.json");
    for (const entry of fontEntries) {
      if (entry.rel === "fonts/fonts.manifest.json") continue;
      assertSafeRelativePath(entry.rel, seenPaths);
      const fontBytes = await readVerified(
        `@wasmoffice/wasm/${entry.rel}`,
        entry.sha256,
        `bundled font ${entry.rel} (@wasmoffice/wasm)`,
      );
      staged.set(entry.rel, fontBytes);
      copied.push(entry.rel);
    }
    for (const notice of fontNoticeFiles) {
      const bytes = new Uint8Array(await readFile(join(wasmDistDir, notice)));
      assertSafeRelativePath(notice, seenPaths);
      staged.set(notice, bytes);
      copied.push(notice);
    }
  }
  if (formats.includes("pdf")) {
    for (const notice of pdfNoticeFiles) {
      const bytes = new Uint8Array(await readFile(join(wasmDistDir, notice)));
      assertSafeRelativePath(notice, seenPaths);
      staged.set(notice, bytes);
      copied.push(notice);
    }
  }

  const deployedManifest = {
    version: assetsManifest.version,
    abi: assetsManifest.abi,
    engines: filteredEngines,
    inspect: inspectEntry,
    collaboration: collaborationEntry,
    importers: filteredImporters,
    workers: filteredWorkers,
    ...(includeFonts
      ? {
          bundledFontsManifestSha256: assetsManifest.bundledFontsManifestSha256,
        }
      : {}),
  };
  assertSafeRelativePath("assets.manifest.json", seenPaths);
  staged.set(
    "assets.manifest.json",
    new TextEncoder().encode(`${JSON.stringify(deployedManifest, null, 2)}\n`),
  );
  copied.push("assets.manifest.json");

  await assertSafeOutputDirectory(outDir);
  let trustedExistingFiles: Map<string, string> | undefined;
  const outExists = await assertNoSymlinkPath(outDir, true);
  if (outExists) {
    const existingEntries = await readdir(outDir);
    if (existingEntries.length > 0) {
      trustedExistingFiles = await loadVerifiedExistingDeployment(
        outDir,
        wasmDistDir,
      );
      await assertOnlySdkOwnedEntries(outDir, trustedExistingFiles);
    }
    for (const rel of staged.keys()) {
      await assertNoSymlinkPath(join(outDir, rel), false);
    }
    const dirSet = new Set<string>();
    for (const rel of staged.keys()) {
      const parent = dirname(rel);
      if (parent !== ".") dirSet.add(parent);
    }
    for (const parent of dirSet) {
      await assertNoSymlinkPath(join(outDir, parent), true);
    }
  }

  const parentDir = dirname(outDir);
  await mkdir(parentDir, { recursive: true });
  const stageDir = join(
    parentDir,
    `.wasmoffice-assets-${process.pid}-${randomBytes(6).toString("hex")}`,
  );
  const backupDir = join(
    parentDir,
    `.wasmoffice-assets-backup-${process.pid}-${randomBytes(6).toString("hex")}`,
  );
  try {
    await mkdir(stageDir, { recursive: true });
    for (const [rel, bytes] of staged) {
      const stagedPath = join(stageDir, rel);
      await mkdir(dirname(stagedPath), { recursive: true });
      await writeFile(stagedPath, bytes);
    }
    if (!outExists) {
      await rename(stageDir, outDir);
    } else {
      await rename(outDir, backupDir);
      try {
        await rename(stageDir, outDir);
      } catch (error) {
        try {
          await rename(backupDir, outDir);
        } catch (rollbackError) {
          throw new Error(
            `Asset directory swap failed and rollback from ${backupDir} to ${outDir} also failed; backup preserved`,
            { cause: { error, rollbackError } },
          );
        }
        throw error;
      }
      try {
        await assertOnlySdkOwnedEntries(
          backupDir,
          trustedExistingFiles ?? new Map<string, string>(),
        );
      } catch (unexpectedError) {
        throw new Error(
          `Asset swap succeeded, but unexpected files appeared in backup ${backupDir}; backup preserved`,
          { cause: unexpectedError },
        );
      }
      await rm(backupDir, { recursive: true, force: true }).catch(
        () => undefined,
      );
    }
  } finally {
    await rm(stageDir, { recursive: true, force: true });
  }

  return {
    outDir,
    version: assetsManifest.version,
    abi: assetsManifest.abi,
    formats,
    files: copied,
  };
}

async function runCli(argv: readonly string[]): Promise<void> {
  const args = [...argv];
  if (args[0] === "copy") args.shift();
  let outDir = "";
  let formats: OfficeFormat[] | undefined;
  let includeFonts = true;
  for (let i = 0; i < args.length; i++) {
    const arg = args[i];
    if (arg === "--out" || arg === "-o") {
      outDir = args[++i] ?? "";
    } else if (arg === "--formats" || arg === "-f") {
      const raw = args[++i] ?? "";
      formats = raw
        .split(",")
        .map((value) => value.trim())
        .filter(Boolean) as OfficeFormat[];
    } else if (arg === "--no-fonts") {
      includeFonts = false;
    } else if (!arg?.startsWith("-") && !outDir) {
      outDir = arg ?? "";
    }
  }
  if (!outDir) {
    throw new Error(
      "Usage: wasmoffice-assets copy --out <dir> [--formats docx,xlsx,pptx,pdf] [--no-fonts]",
    );
  }
  const report = await copySdkAssets({
    outDir,
    ...(formats ? { formats } : {}),
    includeFonts,
  });
  process.stdout.write(
    `Copied ${report.files.length} verified SDK assets (${report.formats.join(", ")}) to ${report.outDir}\n`,
  );
}

function isCliEntrypoint(): boolean {
  if (typeof process === "undefined" || !process.argv[1]) return false;
  try {
    return (
      realpathSync(process.argv[1]) ===
      realpathSync(fileURLToPath(import.meta.url))
    );
  } catch {
    return false;
  }
}

if (isCliEntrypoint()) {
  runCli(process.argv.slice(2)).catch((error: unknown) => {
    process.stderr.write(
      `${error instanceof Error ? error.message : String(error)}\n`,
    );
    process.exitCode = 1;
  });
}
