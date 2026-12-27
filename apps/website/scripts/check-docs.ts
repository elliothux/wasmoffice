import { readdirSync, readFileSync, statSync } from "node:fs";
import { dirname, join, relative, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const scriptDir = dirname(fileURLToPath(import.meta.url));
const websiteRoot = resolve(scriptDir, "..");
const repoRoot = resolve(websiteRoot, "../..");
const docsLocales = ["en", "zh"] as const;

function walkFiles(dir: string): string[] {
  return readdirSync(dir)
    .flatMap((entry) => {
      const full = join(dir, entry);
      return statSync(full).isDirectory() ? walkFiles(full) : [full];
    })
    .sort();
}

const failures: string[] = [];
const fail = (msg: string) => failures.push(msg);

const requiredDocs = [
  "index.md",
  "get-started.mdx",
  "assets.md",
  "deployment.md",
  "formats/index.md",
  "formats/docx.md",
  "formats/xlsx.md",
  "formats/pptx.md",
  "formats/pdf.md",
  "sdks/react.md",
  "sdks/web.md",
  "sdks/node.md",
  "sdks/cli.mdx",
  "sdks/bindings.mdx",
  "sdks/collaboration.md",
  "sdks/runtime.md",
  "reference/packages.md",
  "reference/compatibility.md",
  "reference/architecture.md",
];

const docsByLocale = new Map<string, Set<string>>();
const allDocFiles: string[] = [];

for (const locale of docsLocales) {
  const docsRoot = join(websiteRoot, `src/content/docs/${locale}/docs`);
  const docFiles = walkFiles(docsRoot).filter((p) => /\.mdx?$/.test(p));
  const relDocs = new Set(docFiles.map((p) => relative(docsRoot, p)));
  docsByLocale.set(locale, relDocs);
  allDocFiles.push(...docFiles);

  for (const req of requiredDocs) {
    if (!relDocs.has(req)) {
      fail(`Missing required doc: ${locale}/docs/${req}`);
    }
  }
}

function docExists(url: string): boolean {
  let pathname: string;
  try {
    pathname = url.startsWith("http")
      ? new URL(url).pathname
      : new URL(url, "https://wasmoffice.dev").pathname;
  } catch {
    return true;
  }
  const match = pathname.match(/^\/(en|zh)\/docs\/(.*)$/);
  if (!match) return true;
  const loc = match[1]!;
  const relDocs = docsByLocale.get(loc);
  if (!relDocs) return false;
  const route = (match[2] ?? "").replace(/^\/+|\/+$/g, "");
  if (route === "") return relDocs.has("index.md");
  return [
    `${route}.md`,
    `${route}.mdx`,
    `${route}/index.md`,
    `${route}/index.mdx`,
  ].some((candidate) => relDocs.has(candidate));
}

// Validate internal /(en|zh)/docs/ links in Markdown + llms.txt
const llmsPath = join(websiteRoot, "public/llms.txt");
const linkCheckFiles = [...allDocFiles, llmsPath];
const mdLinkRe =
  /(?:https:\/\/wasmoffice\.dev)?(\/(?:en|zh)\/docs\/[a-zA-Z0-9/_-]*)/g;
for (const file of linkCheckFiles) {
  const content = readFileSync(file, "utf8");
  for (const match of content.matchAll(mdLinkRe)) {
    const target = match[1];
    if (target && !docExists(target)) {
      fail(`${relative(websiteRoot, file)} has broken doc link: ${target}`);
    }
  }
}

// Ensure home messages do not link to /ja/docs/, /ko/docs/, or /es/docs/
const homeDir = join(websiteRoot, "src/i18n/home");
for (const file of walkFiles(homeDir)) {
  if (!file.endsWith(".ts")) continue;
  const content = readFileSync(file, "utf8");
  if (/\/(?:ja|ko|es)\/docs\//.test(content)) {
    fail(
      `${relative(websiteRoot, file)} links to non-en/zh docs; use /en/docs/ fallback instead`,
    );
  }
}

// Validate docs-topics.ts routes across en and zh
const topicsText = readFileSync(join(websiteRoot, "src/docs-topics.ts"), "utf8");
for (const match of topicsText.matchAll(/route:\s*"([^"]*)"/g)) {
  const route = match[1] ?? "";
  for (const locale of docsLocales) {
    const url = route
      ? `/${locale}/docs/${route.replace(/^\/+/, "")}/`
      : `/${locale}/docs/`;
    if (!docExists(url)) {
      fail(`src/docs-topics.ts references missing doc route: ${url}`);
    }
  }
}

// Check package manager alternatives in docs
for (const file of allDocFiles) {
  const text = readFileSync(file, "utf8");
  if (/\bbun\s+(?:add|install)\b/.test(text)) {
    if (!/\bnpm\b/.test(text) || !/\bpnpm\b/.test(text)) {
      fail(
        `${relative(websiteRoot, file)} has bun add/install without npm/pnpm equivalents`,
      );
    }
  }
}

// Check sdk-release.json ABI alignment in en and zh assets.md
const sdkRelease = JSON.parse(
  readFileSync(join(repoRoot, "sdk-release.json"), "utf8"),
) as { version?: string; abi?: number };
if (typeof sdkRelease.abi === "number") {
  for (const locale of docsLocales) {
    const pkgDoc = readFileSync(
      join(websiteRoot, `src/content/docs/${locale}/docs/assets.md`),
      "utf8",
    );
    if (!pkgDoc.includes(`ABI ${sdkRelease.abi}`)) {
      fail(`${locale}/docs/assets.md does not mention ABI ${sdkRelease.abi}`);
    }
  }
}
if (typeof sdkRelease.version === "string") {
  const version = sdkRelease.version;
  const escapedVersion = version.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  const pinnedPackageRe = /@wasmoffice\/([a-z-]+)@([^\s`"'(),;]+)/g;
  for (const file of allDocFiles) {
    const docText = readFileSync(file, "utf8");
    for (const match of docText.matchAll(pinnedPackageRe)) {
      const pkg = match[1]!;
      const pinnedVersion = match[2]!;
      if (pinnedVersion !== version) {
        fail(
          `${relative(websiteRoot, file)} pins @wasmoffice/${pkg}@${pinnedVersion}, expected @wasmoffice/${pkg}@${version}`,
        );
      }
    }
  }
  const requiredPins = [
    `@wasmoffice/node@${version}`,
    `@wasmoffice/react@${version}`,
    `@wasmoffice/ui@${version}`,
    `@wasmoffice/wasm@${version}`,
  ];
  const exactVersionTokenRe = new RegExp("`" + escapedVersion + "`");
  for (const locale of docsLocales) {
    const getStartedText = readFileSync(
      join(websiteRoot, `src/content/docs/${locale}/docs/get-started.mdx`),
      "utf8",
    );
    for (const pin of requiredPins) {
      const pinRe = new RegExp(
        `${pin.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}(?![\\w.-])`,
      );
      if (!pinRe.test(getStartedText)) {
        fail(
          `${locale}/docs/get-started.mdx does not pin exact install version ${pin}`,
        );
      }
    }
    const packagesText = readFileSync(
      join(
        websiteRoot,
        `src/content/docs/${locale}/docs/reference/packages.md`,
      ),
      "utf8",
    );
    if (!exactVersionTokenRe.test(packagesText)) {
      fail(
        `${locale}/docs/reference/packages.md does not pin SDK version \`${version}\``,
      );
    }
  }
}

// Check hand-written source line count <= 1000
const sourceRoots = [join(websiteRoot, "src"), join(websiteRoot, "scripts")];
for (const root of sourceRoots) {
  for (const file of walkFiles(root)) {
    if (!/\.(ts|tsx|js|jsx|mjs|astro|css)$/.test(file)) continue;
    const lines = readFileSync(file, "utf8").split(/\r?\n/).length;
    if (lines > 1000) {
      fail(`${relative(websiteRoot, file)} exceeds 1000-line limit (${lines} lines)`);
    }
  }
}

if (failures.length > 0) {
  for (const msg of failures) console.error(`docs check: ${msg}`);
  process.exit(1);
}

console.log(
  `docs check: ${docsLocales.length} locales × ${requiredDocs.length} docs (${allDocFiles.length} total) verified, links & line limits OK`,
);
