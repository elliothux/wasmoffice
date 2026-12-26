import { execFileSync } from "node:child_process";
import {
  existsSync,
  mkdirSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const rootDir = dirname(fileURLToPath(import.meta.url));
const outDir = resolve(rootDir, "dist");

if (existsSync(outDir)) {
  rmSync(outDir, { recursive: true, force: true });
}
mkdirSync(outDir, { recursive: true });

execFileSync(
  "bun",
  [
    "build",
    resolve(rootDir, "src/index.ts"),
    resolve(rootDir, "src/vanilla-demo.ts"),
    resolve(rootDir, "src/vue-demo.ts"),
    resolve(rootDir, "src/svelte-demo.ts"),
    "--target",
    "browser",
    "--splitting",
    "--format",
    "esm",
    "--sourcemap=external",
    "--entry-naming",
    "[name].js",
    "--chunk-naming",
    "chunks/[name]-[hash].js",
    "--outdir",
    outDir,
  ],
  { stdio: "inherit" },
);

for (const htmlFile of ["vanilla.html", "vue.html", "svelte.html"]) {
  const html = readFileSync(resolve(rootDir, htmlFile), "utf8").replaceAll(
    "./dist/",
    "./",
  );
  writeFileSync(resolve(outDir, htmlFile), html, "utf8");
}

console.log(`Built web-element bundles into ${outDir}`);
