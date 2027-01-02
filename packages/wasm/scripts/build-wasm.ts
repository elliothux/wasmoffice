import { createHash } from "node:crypto";
import { spawnSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { checkMoonToolchain } from "../../../tools/moon-toolchain.js";

interface ArtifactSchemaEntry {
  id: string;
  moonPackage: string;
  wasmFile: string;
  kind: "headless" | "view" | "embedded" | "output";
  format: "docx" | "xlsx" | "pptx" | "pdf";
  exportPrefix: string;
}

interface SchemaFile {
  abiVersion: number;
  stagingBytes: number;
  artifacts: ArtifactSchemaEntry[];
}

interface ManifestArtifact {
  id: string;
  file: string;
  bytes: number;
  sha256: string;
  kind: "headless" | "view" | "embedded" | "output";
  format: "docx" | "xlsx" | "pptx" | "pdf";
  exportPrefix: string;
}

const SCRIPT_DIR = path.dirname(new URL(import.meta.url).pathname);
const PKG_DIR = path.resolve(SCRIPT_DIR, "..");
const REPO_ROOT = path.resolve(PKG_DIR, "../..");
const SCHEMA_PATH = path.join(REPO_ROOT, "tools/gen-sdk/schema.json");
const DIST_DIR = path.join(PKG_DIR, "dist");
const MOON_BIN = path.join(REPO_ROOT, "node_modules/.bin/moon");

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function loadSchema(): SchemaFile {
  const raw: unknown = JSON.parse(fs.readFileSync(SCHEMA_PATH, "utf-8"));
  if (!isRecord(raw)) {
    throw new Error("Invalid tools/gen-sdk/schema.json");
  }
  const abiVersion = raw["abiVersion"];
  const stagingBytes = raw["stagingBytes"];
  const artifacts = raw["artifacts"];
  if (
    typeof abiVersion !== "number" ||
    typeof stagingBytes !== "number" ||
    !Array.isArray(artifacts)
  ) {
    throw new Error("Malformed schema fields in tools/gen-sdk/schema.json");
  }
  const parsed: ArtifactSchemaEntry[] = [];
  for (const item of artifacts) {
    if (!isRecord(item)) {
      throw new Error("Malformed artifact entry");
    }
    const id = item["id"];
    const moonPackage = item["moonPackage"];
    const wasmFile = item["wasmFile"];
    const kind = item["kind"];
    const format = item["format"];
    const exportPrefix = item["exportPrefix"];
    if (
      typeof id !== "string" ||
      typeof moonPackage !== "string" ||
      typeof wasmFile !== "string" ||
      (kind !== "headless" &&
        kind !== "view" &&
        kind !== "embedded" &&
        kind !== "output") ||
      (format !== "docx" &&
        format !== "xlsx" &&
        format !== "pptx" &&
        format !== "pdf") ||
      typeof exportPrefix !== "string"
    ) {
      throw new Error("Malformed artifact entry fields");
    }
    parsed.push({ id, moonPackage, wasmFile, kind, format, exportPrefix });
  }
  return { abiVersion, stagingBytes, artifacts: parsed };
}

function resolveCompiledWasm(moonPackage: string): string {
  const segments = moonPackage.split("/");
  const last = segments[segments.length - 1];
  if (last === undefined || last.length === 0) {
    throw new Error(`Invalid moonPackage: ${moonPackage}`);
  }
  return path.join(
    REPO_ROOT,
    "_build/wasm-gc/release/build",
    moonPackage,
    `${last}.wasm`,
  );
}

function tryGitHead(dir: string): string | null {
  if (!fs.existsSync(path.join(dir, ".git"))) return null;
  const res = spawnSync("git", ["rev-parse", "HEAD"], {
    cwd: dir,
    encoding: "utf-8",
  });
  if (res.status !== 0) return null;
  const sha = res.stdout.trim();
  return /^[0-9a-f]{40}$/.test(sha) ? sha : null;
}

function resolveGitHeads(repoRoot: string): {
  readonly rootHead: string | null;
  readonly internalHead: string | null;
} {
  const rootHead = tryGitHead(repoRoot);
  let internalHead = tryGitHead(path.join(repoRoot, "internal"));
  if (internalHead === null && rootHead !== null) {
    const res = spawnSync("git", ["ls-tree", "HEAD", "internal"], {
      cwd: repoRoot,
      encoding: "utf-8",
    });
    if (res.status === 0) {
      const sha = res.stdout.trim().split(/\s+/)[2] ?? "";
      if (/^[0-9a-f]{40}$/.test(sha)) internalHead = sha;
    }
  }
  return { rootHead, internalHead };
}

const toolchainInfo = checkMoonToolchain(REPO_ROOT);
const gitHeads = resolveGitHeads(REPO_ROOT);
const schema = loadSchema();
const buildRes = spawnSync(
  MOON_BIN,
  [
    "-C",
    path.join(REPO_ROOT, "modules/ffi-wasm"),
    "build",
    "--target",
    "wasm-gc",
    "--release",
    "--deny-warn",
  ],
  { cwd: REPO_ROOT, stdio: "inherit" },
);
if (buildRes.status !== 0) {
  throw new Error(`moon build failed with status ${buildRes.status ?? -1}`);
}

fs.mkdirSync(DIST_DIR, { recursive: true });
const manifestArtifacts: ManifestArtifact[] = [];

for (const artifact of schema.artifacts) {
  const srcPath = resolveCompiledWasm(artifact.moonPackage);
  if (!fs.existsSync(srcPath)) {
    throw new Error(`Compiled Wasm artifact missing: ${srcPath}`);
  }
  const bytes = fs.readFileSync(srcPath);
  const dstPath = path.join(DIST_DIR, artifact.wasmFile);
  fs.writeFileSync(dstPath, bytes);
  const sha256 = createHash("sha256").update(bytes).digest("hex");
  manifestArtifacts.push({
    id: artifact.id,
    file: artifact.wasmFile,
    bytes: bytes.byteLength,
    sha256,
    kind: artifact.kind,
    format: artifact.format,
    exportPrefix: artifact.exportPrefix,
  });
}

const manifest = {
  abiVersion: schema.abiVersion,
  stagingBytes: schema.stagingBytes,
  toolchain: {
    pinnedVersion: toolchainInfo.pinnedVersion,
    moonVersion: toolchainInfo.moonVersion,
    mooncVersion: toolchainInfo.mooncVersion,
  },
  git: {
    rootHead: gitHeads.rootHead,
    internalHead: gitHeads.internalHead,
  },
  artifacts: manifestArtifacts,
};
fs.writeFileSync(
  path.join(DIST_DIR, "manifest.json"),
  `${JSON.stringify(manifest, null, 2)}\n`,
  "utf-8",
);

console.log("Built WasmGC artifacts:");
for (const entry of manifestArtifacts) {
  console.log(
    `  ${entry.id.padEnd(14)} ${entry.file.padEnd(20)} ${String(entry.bytes).padStart(8)} B  sha256:${entry.sha256.slice(0, 12)}`,
  );
}
