---
name: release-sdk
description: End-to-end release runbook for publishing @wasmoffice/* packages to npm and deploying wasmoffice.dev via Cloudflare Workers Builds. Use when bumping SDK versions, organizing release docs/website/README, opening a release PR to release, tagging vX.Y.Z, verifying live npm and Cloudflare assets, or recording post-publish evidence.
---

# Release SDK

Follow the root [AGENTS.md](../../../AGENTS.md) and [internal/docs/references/README.md](../../../internal/docs/references/README.md) rules. Keep code, comments, commits, GitHub text, and root `README.md` in English; preserve each document's existing language.

Release **one complete slice** on `main` before merging to `release`: packages, lockfile, root `README.md`, `internal/docs/`, and `apps/website/` must land together in the same `main -> release` PR so npm and Cloudflare Workers Builds publish matching content.

> [!IMPORTANT]
> Commits, pushes, PR merges, tags, npm publishes, and deployments require explicit user authorization. Do not run `cf deploy` directly from local macOS—Linux CI/Workers Builds outputs different Wasm byte counts and SHA-256 digests than macOS.

## 1. Pre-release version bump (`main`)

Update every version reference atomically from `PREV` to `NEXT` (keep `abi` from `sdk-release.json` unless intentionally bumped):

1. `sdk-release.json` (`version`, `abi`).
2. All 10 `packages/*/package.json` (including internal `@wasmoffice/*` `dependencies` and `peerDependencies`). Note: `devtools` stays private and excluded from npm publishing.
3. `apps/website/package.json`.
4. Regenerate `bun.lock` with `bun install --ignore-scripts` and verify with `bun install --frozen-lockfile --ignore-scripts`.
5. Website & examples:
   - `apps/website/src/data/examples.ts`
   - `apps/website/src/content/docs/{en,zh}/docs/get-started.mdx`
   - `apps/website/src/content/docs/{en,zh}/docs/reference/packages.md`
   - `apps/website/src/content/docs/{en,zh}/docs/index.md`
   - `apps/website/src/content/docs/{en,zh}/docs/reference/compatibility.md` (use published Linux `asset-manifest.json` Wasm sizes once built; clearly label any temporary local pre-release sizes).
  - `internal/docs/releases/X.Y.Z.md` (repo-archived release notes synced with the GitHub Release body: summary, `## What's new`, `## Packages`, `## Published Wasm Sizes`, `## Fixed`, `## Known limitations`, `## Verification`, `## Thanks`, and compare link — modelled on `open-compute` release notes, never fabricating contributor handles or issue IDs).
6. Private `internal/test-lab/` checks: prefer reading `sdk-release.json` dynamically; update any hardcoded version pins (for example `tests/integration/node-sdk-regressions.test.ts`).
7. Search for stray old-version strings before moving on:
   ```sh
   git grep -n "<PREV>" README.md apps/ internal/docs/ examples/ packages/ sdk-release.json
   ```
   Keep historical baseline entries intact (for example, `internal/docs/p30-sdk-distribution.md` historical sections and `internal/docs/implemented/*` historical records).

## 2. Docs, Website, and README alignment (`main`)

Complete all doc organization **before** opening the release PR so Cloudflare deploys up-to-date docs with the release:

1. Follow [internal/docs/references/README.md](../../../internal/docs/references/README.md):
   - Condense completed phase docs to delivery outcomes and durable boundaries, move them from `internal/docs/*.md` to `internal/docs/implemented/`, keep their original phase ID and kebab-case filename, and update `internal/docs/README.md`, `internal/docs/implemented/README.md`, and every inbound link (`git grep` old paths).
   - Keep only active proposals and open deferred work under `internal/docs/`.
   - Use exact status labels (`research`, `planned`, `implemented`, `blocked`); never present unverified plans as published capabilities.
   - Cite dates as `YYYY-MM-DD`; keep raw logs, timing tables, and full hash lists in private `internal/test-lab/` or `.temp/`.
2. Update all version/link entry points together:
   - Root `README.md` (keep strictly to introduction, **WIP** status, version + link anchor, documentation links, and license).
   - `internal/docs/README.md`
   - `internal/docs/references/roadmap.md`
   - `internal/docs/references/sdk.md`
   - `internal/docs/references/development.md`
   - `internal/docs/references/formats/shared.md`
   - `internal/docs/p30-sdk-distribution.md` (keep prior releases as historical baselines; add the new release section/anchor for candidate facts, and avoid claiming live registry status until verified).
3. Validate docs and whitespace:
   ```sh
   bun run apps/website/scripts/check-docs.ts && git diff --check
   ```

## 3. Local verification & commit order

1. Build, check, and pack the SDK:
   ```sh
   bun run format && bun run build && bun run check && bun run pack:sdk
   ```
2. Verify packed tarballs in `.temp/p24/tarballs/` (9 archives: `wasm`, `web-core`, `ui`, `docx`, `xlsx`, `pptx`, `pdf`, `node`, `react`; exclude `devtools`):
   - Run an isolated `npm install -> rm -rf node_modules -> npm ci` smoke test for Node 26 and React 19 (`wasmoffice-assets copy --out public/wasmoffice`).
   - Run focused `internal/test-lab/` static checks (`format:check`, `typecheck`, `lint`, `check:lines`) and affected integration/browser suites.
   - Ensure any new Playwright browser test titles are registered in `internal/test-lab/cases/suites.json` so `EvidenceReporter` does not fail with `Unplanned browser test`.
   - Ensure every new `ReadOnly` protocol wire operation is classified as `"skip"` in `packages/web-core/src/recovery-journal.ts`.
3. Commit and push **`internal/` `main` FIRST**, then update the parent gitlink and commit/push root `main`.

## 4. Release PR and Full CI

1. Open a PR from `main` to `release` covering code, packages, `README.md`, `internal/` gitlink, and `apps/website/`.
2. Wait for Full CI (`.github/workflows/ci.yml`, `pull_request` event) to pass completely:
   - `build-and-prepare`, `moon-tests`, `node-and-unit`, `quality-visual-chaos`, all 12 `browser-shards`, and `merge-and-qualify`.
   - Do not weaken assertions, thresholds, or suite coverage to pass CI.
3. Merge using a **merge commit** (never squash or rebase—`.github/workflows/release.yml` requires `merge_commit_sha === origin/release HEAD` from a PR targeting `release`):
   ```sh
   gh pr merge <PR_NUMBER> --merge
   git fetch origin release
   test "$(gh pr view <PR_NUMBER> --json mergeCommit -q .mergeCommit.oid)" = "$(git rev-parse origin/release)"
   ```

## 5. Publish to npm

`.github/workflows/release.yml` enforces:
- Strict SemVer annotated tag `vX.Y.Z` matching `sdk-release.json`.
- `GITHUB_SHA === origin/release HEAD`.
- `origin/release HEAD` is the `merge_commit_sha` of a merged PR targeting `release`.
- At least one successful `ci.yml` `pull_request` run on that PR's `head.sha`.
- Validates annotated tag via GitHub API (`gh api "repos/${GITHUB_REPOSITORY}/git/ref/tags/${GITHUB_REF_NAME}" --jq '.object.type' == "tag"`), because `actions/checkout@v4` may fetch tag refs as dereferenced commits.

Steps:
1. Create and push the annotated tag pointing to exact `origin/release` HEAD:
   ```sh
   git tag -a vX.Y.Z origin/release -m "Release vX.Y.Z"
   git push origin vX.Y.Z
   ```
2. Watch `.github/workflows/release.yml` (publishes `wasm`, `web-core`, `ui`, `docx`, `xlsx`, `pptx`, `pdf`, `node`, `react` in order with `--access public --provenance`; skips already-published versions).
   - Fallback if tag trigger fails before publishing (once gates are met): `gh workflow run release.yml --ref release -f dry_run=false`.
3. Wait for npm async processing (typically 1–5 minutes per package) until all 9 packages report `dist-tags.latest === "X.Y.Z"` on `https://registry.npmjs.org/@wasmoffice%2F<pkg>`.

## 6. Verify live npm and Cloudflare deployment

Merging to `release` automatically triggers **Cloudflare Workers Builds** for `wasmoffice-website` (`branch: release`, `root_directory: apps/website`, `build_command: bash scripts/ci-build.sh`, `deploy_command: bunx --no-install cf deploy --prebuilt --mode production`, `path_includes`: `apps/website/**`, `packages/**`, `modules/**`, `package.json`, `bun.lock`).

1. **Cloudflare deployment check** (read-only):
   - Check latest deployment timestamp: `cf -q workers deployments list --script-name wasmoffice-website`.
   - Check build config by script ID if needed: `cf -q builds workers get <SCRIPT_ID>`.
   - Verify live headers:
     - `https://wasmoffice.dev/wasmoffice/asset-manifest.json`: `HTTP/2 200`, `content-type: application/json; charset=utf-8`, `cache-control: no-cache`, matching `version` and `abi`.
     - `https://wasmoffice.dev/wasmoffice/docx.wasm`: `HTTP/2 200`, `content-type: application/wasm`, `cache-control: public, max-age=3600`.
   - Verify live doc pages (`/en/docs/`, `/zh/docs/`, `/en/docs/get-started/`, `/zh/docs/get-started/`, `/en/docs/reference/packages/`, `/zh/docs/reference/packages/`) all reference `X.Y.Z`.
2. **Wasm parity check**:
   - Extract `package/dist/asset-manifest.json` from `npm pack @wasmoffice/wasm@X.Y.Z` in a temp dir.
   - Confirm engine `size` and `sha256` match `https://wasmoffice.dev/wasmoffice/asset-manifest.json` byte-for-byte.
3. **Isolated live npm install check** (under `.temp/p30-live-verify/`):
   - Node.js 26: `npm install --save-exact --registry=https://registry.npmjs.org @wasmoffice/node@X.Y.Z`; verify `Docx.create()`, `Xlsx` formula `=A1+B1` -> `42`, `save("out.xlsx")`, `inspect(..., { mode: "quick" })`, and `openDocument(...)`.
   - React 19: `npm install --save-exact --registry=https://registry.npmjs.org @wasmoffice/react@X.Y.Z @wasmoffice/ui@X.Y.Z @wasmoffice/wasm@X.Y.Z react@19.3.1 react-dom@19.3.1`; run `npx wasmoffice-assets copy --out public/wasmoffice` and assert `asset-manifest.json` matches `version: "X.Y.Z"` and expected `abi`.
4. Clean up `.temp/p30-live-verify/` and temporary CI logs.

## 7. GitHub Release & post-publish record

For package-only SDK releases, publish a **notes-only GitHub Release with zero binary assets** (npm hosts the packages and Sigstore provenance; avoid duplicating tarballs that can drift from the registry):

1. Finalize `internal/docs/releases/X.Y.Z.md` with exact live registry facts (`dist.unpackedSize`, `dist.fileCount`, provenance run URL, Full CI run URL, Cloudflare deployment ID, Linux `asset-manifest.json` Wasm byte counts, isolated Node/React smoke results, and genuine `## Thanks` entries only).
2. Create the GitHub Release pointing to the verified annotated tag (requires user authorization):
   ```sh
   gh release create vX.Y.Z \
     --verify-tag \
     --title "wasmoffice X.Y.Z" \
     --notes-file internal/docs/releases/X.Y.Z.md
   ```
   Do **not** pass tarball asset arguments unless the release explicitly introduces standalone binaries.
3. Update `internal/docs/p30-sdk-distribution.md` and `apps/website/src/content/docs/{en,zh}/docs/reference/compatibility.md` with the exact published Linux values.
4. Run `bun run apps/website/scripts/check-docs.ts && git diff --check`.
5. Commit and push `internal/` `main` first, then update the parent gitlink and push root `main`. Keep `main` and `release` doc versions aligned—do not leave `README.md`, `internal/docs/`, or `apps/website/` version bumps behind on `main` during future releases; fold those into Step 2 before merging to `release`.
