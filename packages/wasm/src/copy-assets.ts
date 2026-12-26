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
  assetManifest,
  type AssetManifest,
} from "@wasmoffice/wasm/asset-manifest";
import { sdkAbi } from "@wasmoffice/wasm/engine-source";
import type { OfficeFormat } from "./assets.js";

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
const maxExistingAssetBytes = 32 * 1024 * 1024;
const nonBlockReadFlags =
  constants.O_RDONLY |
  (constants.O_NOFOLLOW ?? 0) |
  (constants.O_NONBLOCK ?? 0);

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

function sha256Hex(bytes: Uint8Array): string {
  return createHash("sha256").update(bytes).digest("hex");
}

function assertSafeRelativePath(rel: string, seen: Set<string>): void {
  if (
    typeof rel !== "string" ||
    rel.length === 0 ||
    rel.startsWith("/") ||
    rel.includes("\\") ||
    rel.includes("\0") ||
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

const fontNoticeFiles = [
  "fonts/LICENSE-OFL.txt",
  "fonts/LICENSE-DejaVuMath.txt",
  "fonts/NOTICE",
] as const;
const pdfNoticeFiles = ["adobe-cmaps.LICENSE"] as const;

function isPlainObject(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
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
  // Check every existing ancestor directory for symlinks (allowing macOS system links /var, /tmp, /etc).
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

async function loadVerifiedExistingDeployment(
  outDir: string,
  wasmDistDir: string,
): Promise<Map<string, string>> {
  const manifestPath = join(outDir, "asset-manifest.json");
  let rawBytes: Uint8Array;
  try {
    const info = await lstat(manifestPath);
    if (info.isSymbolicLink() || !info.isFile()) {
      throw new Error(
        `Refusing non-empty output directory without regular asset-manifest.json: ${outDir}`,
      );
    }
    rawBytes = await readRegularFileBounded(
      manifestPath,
      maxExistingManifestBytes,
    );
  } catch (error) {
    if (isEnoent(error)) {
      throw new Error(
        `Refusing non-empty output directory containing non-SDK files (missing asset-manifest.json): ${outDir}`,
      );
    }
    throw error;
  }
  let parsed: unknown;
  try {
    parsed = JSON.parse(new TextDecoder().decode(rawBytes));
  } catch {
    throw new Error(
      `Refusing non-empty output directory with invalid asset-manifest.json: ${outDir}`,
    );
  }
  if (
    !isPlainObject(parsed) ||
    parsed.version !== assetManifest.version ||
    parsed.abi !== assetManifest.abi ||
    !isPlainObject(parsed.engines) ||
    !isPlainObject(parsed.workers)
  ) {
    throw new Error(
      `Refusing non-empty output directory with unrecognized asset-manifest.json: ${outDir}`,
    );
  }
  const owned = new Map<string, string>([
    ["asset-manifest.json", sha256Hex(rawBytes)],
  ]);
  const deployedFormats = new Set<OfficeFormat>();
  for (const [key, entry] of Object.entries(parsed.engines)) {
    if (!allFormats.includes(key as OfficeFormat)) {
      throw new Error(
        `Refusing non-empty output directory with unknown engine "${key}" in asset-manifest.json: ${outDir}`,
      );
    }
    const format = key as OfficeFormat;
    const trustedEngine = assetManifest.engines[format];
    if (
      !isPlainObject(entry) ||
      entry.file !== trustedEngine.file ||
      entry.sha256 !== trustedEngine.sha256
    ) {
      throw new Error(
        `Refusing non-empty output directory with untrusted engine entry "${key}" in asset-manifest.json: ${outDir}`,
      );
    }
    owned.set(trustedEngine.file, trustedEngine.sha256);
    deployedFormats.add(format);
  }
  const workerFormats = new Set<OfficeFormat>();
  for (const [key, entry] of Object.entries(parsed.workers)) {
    if (!allFormats.includes(key as OfficeFormat)) {
      throw new Error(
        `Refusing non-empty output directory with unknown worker "${key}" in asset-manifest.json: ${outDir}`,
      );
    }
    const format = key as OfficeFormat;
    const trustedWorker = assetManifest.workers[format];
    if (
      !isPlainObject(entry) ||
      entry.file !== trustedWorker.file ||
      entry.sha256 !== trustedWorker.sha256
    ) {
      throw new Error(
        `Refusing non-empty output directory with untrusted worker entry "${key}" in asset-manifest.json: ${outDir}`,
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
      `Refusing non-empty output directory without matching deployed format engines and workers in asset-manifest.json: ${outDir}`,
    );
  }
  if (parsed.inspect !== undefined) {
    const trustedInspect = assetManifest.inspect;
    if (
      !isPlainObject(parsed.inspect) ||
      parsed.inspect.file !== trustedInspect.file ||
      parsed.inspect.sha256 !== trustedInspect.sha256
    ) {
      throw new Error(
        `Refusing non-empty output directory with untrusted inspect entry in asset-manifest.json: ${outDir}`,
      );
    }
    owned.set(trustedInspect.file, trustedInspect.sha256);
  }
  if (parsed.collaboration !== undefined) {
    const trustedCollaboration = assetManifest.collaboration;
    if (
      !isPlainObject(parsed.collaboration) ||
      parsed.collaboration.file !== trustedCollaboration.file ||
      parsed.collaboration.sha256 !== trustedCollaboration.sha256
    ) {
      throw new Error(
        `Refusing non-empty output directory with untrusted collaboration entry in asset-manifest.json: ${outDir}`,
      );
    }
    owned.set(trustedCollaboration.file, trustedCollaboration.sha256);
  }
  if (parsed.importers !== undefined) {
    if (!isPlainObject(parsed.importers)) {
      throw new Error(
        `Refusing non-empty output directory with invalid importers map in asset-manifest.json: ${outDir}`,
      );
    }
    for (const [key, entry] of Object.entries(parsed.importers)) {
      if (!allImporterFamilies.includes(key as ImporterFamily)) {
        throw new Error(
          `Refusing non-empty output directory with unknown importer "${key}" in asset-manifest.json: ${outDir}`,
        );
      }
      const trustedImporter = assetManifest.importers[key as ImporterFamily];
      if (
        !isPlainObject(entry) ||
        entry.file !== trustedImporter.file ||
        entry.sha256 !== trustedImporter.sha256
      ) {
        throw new Error(
          `Refusing non-empty output directory with untrusted importer entry "${key}" in asset-manifest.json: ${outDir}`,
        );
      }
      owned.set(trustedImporter.file, trustedImporter.sha256);
    }
  }
  const trustedFonts = new Map(
    assetManifest.fonts.map((entry) => [entry.identity, entry]),
  );
  const rawFonts = parsed.fonts === undefined ? [] : parsed.fonts;
  if (!Array.isArray(rawFonts)) {
    throw new Error(
      `Refusing non-empty output directory with invalid fonts list in asset-manifest.json: ${outDir}`,
    );
  }
  for (const entry of rawFonts) {
    if (
      !isPlainObject(entry) ||
      typeof entry.identity !== "string" ||
      typeof entry.file !== "string" ||
      typeof entry.sha256 !== "string"
    ) {
      throw new Error(
        `Refusing non-empty output directory with invalid font entry in asset-manifest.json: ${outDir}`,
      );
    }
    const trusted = trustedFonts.get(entry.identity);
    if (
      !trusted ||
      trusted.file !== entry.file ||
      trusted.sha256 !== entry.sha256
    ) {
      throw new Error(
        `Refusing non-empty output directory with untrusted font "${entry.file}" in asset-manifest.json: ${outDir}`,
      );
    }
    owned.set(trusted.file, trusted.sha256);
  }
  if (rawFonts.length > 0) {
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
        rel === "asset-manifest.json"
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

/** Verify and copy same-build Wasm engines, Workers, fonts, and manifest to a static directory. */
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
  if (assetManifest.abi !== sdkAbi) {
    throw new Error(
      `Unsupported @wasmoffice/wasm asset manifest ABI ${assetManifest.abi}; expected ${sdkAbi}`,
    );
  }

  const outDir = resolve(options.outDir);
  const staged = new Map<string, Uint8Array>();
  const seenPaths = new Set<string>();
  const copied: string[] = [];

  const filteredEngines: Partial<
    Record<OfficeFormat, AssetManifest["engines"][OfficeFormat]>
  > = {};
  const filteredWorkers: Partial<
    Record<OfficeFormat, AssetManifest["workers"][OfficeFormat]>
  > = {};

  // Read and verify every required asset into memory before touching outDir.
  for (const format of formats) {
    const engine = assetManifest.engines[format];
    assertSafeRelativePath(engine.file, seenPaths);
    const engineBytes = await readVerified(
      `@wasmoffice/wasm/${engine.file}`,
      engine.sha256,
      `${format} engine (@wasmoffice/wasm)`,
    );
    staged.set(engine.file, engineBytes);
    copied.push(engine.file);
    filteredEngines[format] = engine;

    const worker = assetManifest.workers[format];
    assertSafeRelativePath(worker.file, seenPaths);
    const workerBytes = await readVerified(
      worker.exportPath,
      worker.sha256,
      `${format} worker (${worker.package})`,
    );
    staged.set(worker.file, workerBytes);
    copied.push(worker.file);
    filteredWorkers[format] = worker;
  }

  const inspectEntry = assetManifest.inspect;
  assertSafeRelativePath(inspectEntry.file, seenPaths);
  const inspectBytes = await readVerified(
    `@wasmoffice/wasm/${inspectEntry.file}`,
    inspectEntry.sha256,
    "format probe (inspect.wasm @wasmoffice/wasm)",
  );
  staged.set(inspectEntry.file, inspectBytes);
  copied.push(inspectEntry.file);

  const collaborationEntry = assetManifest.collaboration;
  assertSafeRelativePath(collaborationEntry.file, seenPaths);
  const collaborationBytes = await readVerified(
    `@wasmoffice/wasm/${collaborationEntry.file}`,
    collaborationEntry.sha256,
    "collaboration engine (collaboration.wasm @wasmoffice/wasm)",
  );
  staged.set(collaborationEntry.file, collaborationBytes);
  copied.push(collaborationEntry.file);

  const filteredImporters: Partial<
    Record<ImporterFamily, AssetManifest["importers"][ImporterFamily]>
  > = {};
  for (const family of allImporterFamilies) {
    const entry = assetManifest.importers[family];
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
  const copiedFonts = includeFonts ? assetManifest.fonts : [];
  if (includeFonts) {
    for (const font of assetManifest.fonts) {
      assertSafeRelativePath(font.file, seenPaths);
      const fontBytes = await readVerified(
        `@wasmoffice/wasm/${font.file}`,
        font.sha256,
        `bundled font ${font.file} (@wasmoffice/wasm)`,
      );
      staged.set(font.file, fontBytes);
      copied.push(font.file);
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
    version: assetManifest.version,
    abi: assetManifest.abi,
    engines: filteredEngines,
    inspect: inspectEntry,
    collaboration: collaborationEntry,
    importers: filteredImporters,
    workers: filteredWorkers,
    fonts: copiedFonts,
    defaultProfile: assetManifest.defaultProfile,
  };
  assertSafeRelativePath("asset-manifest.json", seenPaths);
  staged.set(
    "asset-manifest.json",
    new TextEncoder().encode(`${JSON.stringify(deployedManifest, null, 2)}\n`),
  );
  copied.push("asset-manifest.json");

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
      // Re-verify the moved backup contains only verified SDK files before deleting it.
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
    version: assetManifest.version,
    abi: assetManifest.abi,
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
