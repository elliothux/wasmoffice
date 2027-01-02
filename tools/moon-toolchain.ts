import { spawnSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";

export const MOONBIT_ARCHIVE_VERSIONS: Readonly<Record<string, string>> = {
  "0.1.20261224": "1.0.0-rc3+c15c49a0e-nightly",
};

export interface PinnedMoonSpec {
  readonly pinnedVersion: string;
  readonly archiveVersion: string;
}

export interface MoonToolchainInfo {
  readonly pinnedVersion: string;
  readonly archiveVersion: string;
  readonly moonVersion: string;
  readonly mooncVersion: string;
  readonly moonBin: string;
}

function resolvePlatformKey(): string {
  const key = `${process.platform}-${process.arch}`;
  if (key === "darwin-arm64") return "darwin-aarch64";
  if (key === "darwin-x64") return "darwin-x86_64";
  if (key === "linux-x64") return "linux-x86_64";
  if (key === "linux-arm64") return "linux-aarch64";
  throw new Error(`Unsupported platform for MoonBit toolchain: ${key}`);
}

export function readPinnedMoonSpec(repoRoot: string): PinnedMoonSpec {
  const filePath = path.join(repoRoot, "moon-toolchain");
  if (!fs.existsSync(filePath)) {
    throw new Error(`Missing pinned moon-toolchain file: ${filePath}`);
  }
  const pinnedVersion = fs.readFileSync(filePath, "utf-8").trim();
  const archiveVersion = MOONBIT_ARCHIVE_VERSIONS[pinnedVersion];
  if (archiveVersion === undefined) {
    throw new Error(`Unmapped moon-toolchain version '${pinnedVersion}'`);
  }
  return { pinnedVersion, archiveVersion };
}

function runChecked(cmd: string, args: readonly string[], cwd: string): string {
  const env = { ...process.env };
  delete env["MOON_HOME"];
  const res = spawnSync(cmd, [...args], {
    cwd,
    env,
    encoding: "utf-8",
    maxBuffer: 16 * 1024 * 1024,
  });
  if (res.status !== 0) {
    throw new Error(
      `${cmd} ${args.join(" ")} failed (exit ${res.status ?? -1}):\n${res.stdout}\n${res.stderr}`,
    );
  }
  return res.stdout;
}

function chmodExecutables(binDir: string): void {
  if (!fs.existsSync(binDir)) return;
  for (const name of fs.readdirSync(binDir)) {
    const full = path.join(binDir, name);
    if (fs.lstatSync(full).isFile() && !name.endsWith(".wasm")) {
      fs.chmodSync(full, 0o755);
    }
  }
  const tccPath = path.join(binDir, "internal", "tcc");
  if (fs.existsSync(tccPath) && fs.lstatSync(tccPath).isFile()) {
    fs.chmodSync(tccPath, 0o755);
  }
}

export function checkMoonToolchain(repoRoot: string): MoonToolchainInfo {
  const { pinnedVersion, archiveVersion } = readPinnedMoonSpec(repoRoot);
  const moonBin = path.join(repoRoot, "node_modules/.bin/moon");
  if (!fs.existsSync(moonBin)) {
    throw new Error(
      `Pinned moon missing at ${moonBin}. Run: bun tools/moon-toolchain.ts --ensure`,
    );
  }
  const output = runChecked(moonBin, ["version", "--all"], repoRoot);
  const moonVersion = /^moon\s+(\S+)/m.exec(output)?.[1] ?? "";
  const mooncVersion = /^moonc\s+v?(\S+)/m.exec(output)?.[1] ?? "";
  if (moonVersion !== pinnedVersion) {
    throw new Error(
      `MoonBit version mismatch: expected moon '${pinnedVersion}', got '${moonVersion || "<missing>"}'. Run: bun tools/moon-toolchain.ts --ensure\n${output.trim()}`,
    );
  }
  if (mooncVersion !== archiveVersion) {
    throw new Error(
      `moonc version mismatch: expected '${archiveVersion}', got '${mooncVersion || "<missing>"}'. Run: bun tools/moon-toolchain.ts --ensure\n${output.trim()}`,
    );
  }
  return { pinnedVersion, archiveVersion, moonVersion, mooncVersion, moonBin };
}

export function ensureMoonToolchain(repoRoot: string): MoonToolchainInfo {
  const { pinnedVersion, archiveVersion } = readPinnedMoonSpec(repoRoot);
  const cacheRoot = path.join(repoRoot, "node_modules/.cache/wasmoffice/moon");
  const targetDir = path.join(cacheRoot, pinnedVersion);
  const hasBin = fs.existsSync(path.join(targetDir, "bin/moon"));
  const hasCore = fs.existsSync(path.join(targetDir, "lib/core"));

  if (!hasBin || !hasCore) {
    const platformKey = resolvePlatformKey();
    const encoded = encodeURIComponent(archiveVersion);
    const binUrl = `https://cli.moonbitlang.com/binaries/${encoded}/moonbit-${platformKey}.tar.gz`;
    const coreUrl = `https://cli.moonbitlang.com/cores/core-${encoded}.tar.gz`;
    const stageDir = path.join(
      cacheRoot,
      `.tmp-${pinnedVersion}-${process.pid}`,
    );
    fs.rmSync(stageDir, { recursive: true, force: true });
    fs.mkdirSync(path.join(stageDir, "lib"), { recursive: true });
    const binTar = path.join(stageDir, "moonbit.tar.gz");
    const coreTar = path.join(stageDir, "core.tar.gz");
    try {
      runChecked(
        "curl",
        ["-fsSL", "--retry", "3", binUrl, "-o", binTar],
        repoRoot,
      );
      runChecked("tar", ["-xzf", binTar, "-C", stageDir], repoRoot);
      chmodExecutables(path.join(stageDir, "bin"));
      runChecked(
        "curl",
        ["-fsSL", "--retry", "3", coreUrl, "-o", coreTar],
        repoRoot,
      );
      runChecked(
        "tar",
        ["-xzf", coreTar, "-C", path.join(stageDir, "lib")],
        repoRoot,
      );
      fs.rmSync(binTar, { force: true });
      fs.rmSync(coreTar, { force: true });
      const homeDir = process.env["HOME"];
      if (homeDir !== undefined) {
        const homeReg = path.join(homeDir, ".moon/registry");
        const stageReg = path.join(stageDir, "registry");
        if (fs.existsSync(homeReg) && !fs.existsSync(stageReg)) {
          fs.symlinkSync(homeReg, stageReg);
        }
      }
      fs.rmSync(targetDir, { recursive: true, force: true });
      fs.renameSync(stageDir, targetDir);
    } catch (err) {
      fs.rmSync(stageDir, { recursive: true, force: true });
      throw err;
    }
  } else {
    chmodExecutables(path.join(targetDir, "bin"));
  }

  const binDir = path.join(repoRoot, "node_modules/.bin");
  fs.mkdirSync(binDir, { recursive: true });
  const linkPath = path.join(binDir, "moon");
  const expectedRel = `../.cache/wasmoffice/moon/${pinnedVersion}/bin/moon`;
  let currentRel: string | null = null;
  try {
    if (fs.lstatSync(linkPath).isSymbolicLink()) {
      currentRel = fs.readlinkSync(linkPath);
    }
  } catch {
    currentRel = null;
  }
  if (currentRel !== expectedRel) {
    fs.rmSync(linkPath, { force: true });
    fs.symlinkSync(expectedRel, linkPath);
  }
  return checkMoonToolchain(repoRoot);
}

function main(): void {
  const args = process.argv.slice(2);
  const repoRoot = path.resolve(
    path.dirname(new URL(import.meta.url).pathname),
    "..",
  );
  const wantEnsure = args.includes("--ensure");
  const wantCheck = args.includes("--check");
  if (!wantEnsure && !wantCheck) {
    console.error(
      "Usage: bun tools/moon-toolchain.ts [--ensure] [--check] [--json]",
    );
    process.exit(1);
  }
  const info = wantEnsure
    ? ensureMoonToolchain(repoRoot)
    : checkMoonToolchain(repoRoot);
  if (args.includes("--json")) {
    console.log(JSON.stringify(info));
  } else {
    console.log(
      `moon-toolchain OK: moon ${info.moonVersion}, moonc ${info.mooncVersion} (${info.moonBin})`,
    );
  }
}

if (import.meta.main) {
  try {
    main();
  } catch (err) {
    console.error(err instanceof Error ? err.message : String(err));
    process.exit(1);
  }
}
