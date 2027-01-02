---
name: wasmoffice-stage-tests
description: Select and run WasmOffice regression and acceptance checks while implementing, fixing, refactoring, testing or reviewing document behavior. Use proactively for DOCX, XLSX, PPTX, PDF, formulas, layout, rendering, SDK, or test-lab changes, including P58 and P59 work without a named phase. Covers focused reproduction, independent oracles, mutation tests, stage plans and evidence review. For documentation-only edits use the repository documentation checks.
---

# WasmOffice stage tests

Run commands from the repository root. Use the [testing guide](../../../internal/docs/references/testing.md#开发与阶段复验命令) for setup and the [roadmap](../../../internal/docs/references/roadmap.md#当前执行顺序) for ownership. Use the existing [runner](../../../internal/test-lab/tools/check-stage.py). Keep the private lab separate from public builds.

## Start before editing

Use the assigned operation and [handoff](../wasmoffice-harness/SKILL.md) as the acceptance boundary. Pick the complete required set before changing the implementation. Add neighboring regression checks as the impact becomes clear.

1. Identify the user operation, affected formats, and observable endpoints. Saving, reopening, calculation, screen pixels, hit testing, printing and export each need their own evidence. If the task omits a phase, route by behavior below. Check the owning subplan and the affected historical cases.
2. For P58, use `python3 internal/test-lab/tools/check-stage.py P58.8G --plan` to identify the operation, case, endpoint and platform. For P59, expand the parent stage first. For example, P59.3A uses `python3 internal/test-lab/tools/check-stage.py P59.3 --plan`. Read the matching IDs in `.temp/stage-check/P59.3/plan.json`. Use the runner's exact spelling, including non-English parameter names.
3. Reproduce the defect or add the smallest failing behavior check. Confirm the fixture actually contains the target and the failure is for the intended reason. Preserve baseline evidence before rerunning a command that replaces it. For a review, keep product code and historical evidence intact.
4. Check the [toolchain and build instructions](../../../internal/docs/references/development.md). The runner reads built artifacts. Use a current build for the baseline, then rebuild affected artifacts after source changes. Use `bun run build:candidate` for a fresh complete candidate. If the private lab or an environment is unavailable, run applicable public checks and name the gap.

## Iterate with the affected suites

Use `python3 internal/test-lab/tools/check-stage.py TARGET` with one target per invocation. Choose the smallest relevant set. Rerun after meaningful changes. Include all affected paths for shared code.

| Change | Focus during coding | Regression owner |
| --- | --- | --- |
| Individual integrity task | `P58.8F1` for dependency propagation, `P58.8F2` for slide copies, `P58.8F3` for filtered sheets. Follow the [task contract](../../../internal/docs/p58-8f-document-integrity.md#f1-执行任务) for additional required tests | P58.8F |
| Unsupported or stale formula, chart cache, sheet migration | `calc-safety`, `sheet-safety`, `oracle-controls` | P58.8F before P59.1/3 |
| Slide duplication, notes, related parts | `slide-safety`, `oracle-controls`, existing 8C tests | P58.8F before P59.5 |
| Transaction rollback, undo branch, saved output | `sequences`, `slide-safety`, `real` | P58.8G and P58.8F |
| Runner, evidence, missing platforms | `contract`, `oracle-controls`, `P58.8G` | P58.8G |
| Real input, roundtrip, protection, file identity | `real`, then `source-docx`, `source-xlsx`, `source-pptx` or `source-pdf` | P59.0 |
| Formula syntax, semantics or invalidation | `functions` for per-name probes, `formula` for dependency edits and saved caches | P59.1 |
| Create, extract, find, replace or cross-format resources | Affected format targets plus `real` and the specific workflow test | P59.2 |
| Spreadsheet structure, merges, filters, references | `xlsx`, `source-xlsx`, add `formula` for recalculation | P59.3 |
| Word text, tables, pagination or protection | `docx`, `source-docx`, add `export` for output | P59.4 |
| Slides, notes, pictures, themes or charts | `pptx`, `source-pptx`, add `screen` and `export` for visuals | P59.5 |
| PDF page identity, rotation, forms, graphics or redaction | `pdf`, `source-pdf`, plus the PDF operation tests below | P59.6 |
| Text geometry, hit testing, canvas, color or Office-to-PDF | `screen` for grid and slide probes, `export` for embedded images, `P58.8V` for both and real files | P58.8V and affected format |
| Integrated candidate | Follow 9A–9C below for P58. Use P59.7 for the P59 combined regression and acceptance | P58.9 or P59.7 |

The generated format groups cover specific operations. Add the missing operation test even if the format group passes. For example, the PDF page rotation group cannot establish redaction correctness. For screen work compare independent object geometry and actual ink, verify the requested backend, and check unchanged regions. Follow [8V](../../../internal/docs/p58-8v-visual-correctness.md) for tolerances and browser scope.

## Add P59 evidence with the implementation

- Extend `internal/test-lab/tests/stages/p59.N.test.ts` for the owning stage. Use [verify](../../../internal/test-lab/tests/stages/verify.ts) and the [P59.0 example](../../../internal/test-lab/tests/stages/p59.0.test.ts). Give each test its exact plan ID. Parameterize related cases. Use the production entry point and independently derived expectations.
- Return the actual output and a copy with one deliberate defect. The same checker must find zero discrepancies on the original and the specified reason on the mutant. Verify all requested backends and endpoints within that ID. Let the helper emit the receipt.
- For a quick rerun use `bun test ./internal/test-lab/tests/stages/p59.0.test.ts`, substituting the owning file. Investigate product, fixture, environment and checker failures separately. Preserve the frozen denominator, historical successes and assertion strength. Follow the testing guide when a reviewed change to fixtures or expectations is necessary.

## Finish at the requested scope

After the implementation and evidence reviews, rebuild changed artifacts. For a focused fix, rerun the reproducer, required task checks and affected regressions. Verify the final diff against the tested revision, including local changes. Report parent-stage gaps separately. For a whole P59 stage, run its name with `--accept`. This includes the stage regression. Use the bare stage name for development regression only. P59.7 includes the preceding workflow plans. Explain the cross-feature risk before a full run.

```sh
python3 internal/test-lab/tools/check-stage.py P59.3 --accept
```

Read the fresh `.temp/stage-check/<target>/report.json` or `acceptance.json`. Check `runs` even when the final status is incomplete. Inspect `acceptance.missing`, `unverified`, `duplicate`, `extra` and `failed`. Exit 0 covers the invoked scope, 1 indicates failure, and 2 indicates incomplete evidence or a blocked environment. A process error or stale report leaves the check unverified.

Report the candidate, commands, measured results, failing IDs, missing evidence and report paths. Require all subplan evidence before declaring stage completion, including applicable external references, holdouts, R4 browsers, and same-quality performance and O(Δ) checks. Keep the 100× goal visible. A focused pass establishes only the tested behavior.

## Earlier P58 work and integration

Use the [P58 plan](../../../internal/docs/p58-day-one-architecture-and-vello.md) and its linked subplans. Run [P58.8G](../../../internal/docs/p58-8g-acceptance.md) for regression and [P58.8F](../../../internal/docs/p58-8f-document-integrity.md) for integrity. Use P58.8V for visuals. Keep these checks separate from P59 feature coverage. For other P58 work use the commands below. Run the selected private unit files from `internal/test-lab` with `bun test --timeout 300000 tests/unit/<file>`. Check the suite's artifact and evidence writes before review-only runs.

| Owner | Relevant local checks |
| --- | --- |
| P58.0 | Select `p58-0a.test.ts` through `p58-0e.test.ts` by letter, including `p58-0c-contract.test.ts` for evidence checks. Follow 0E's frozen revisions for historical reproduction. |
| P58.1 | From root run `moon test --target native -p wasmoffice/core/transaction` and `moon test --target wasm-gc -p wasmoffice/core/transaction`. Substitute the affected `base` or `sequence` package as needed. |
| P58.2–6 | Select `p58-2*.test.ts`, `p58-3*.test.ts`, `p58-4.test.ts`, `p58-5*.test.ts` or `p58-6.test.ts`. Include the affected regression files. For raster changes also run `cargo test --manifest-path native/Cargo.toml -p wasmoffice-raster` from root. |
| P58.7–8 | Use `p58-7a.test.ts`, the 7B browser checks, `p58-7c.test.ts` or the matching `p58-8a-docx.test.ts`, `p58-8b-xlsx.test.ts`, `p58-8c-pptx.test.ts`, `p58-8d-pdf.test.ts`, `p58-8e-output.test.ts`. From root run `bun test packages/wasm/tests/headless-sdk.test.ts packages/wasm/tests/p58-8-sdk.test.ts` for shared SDK paths. |
| P58.8F/G | Run `python3 internal/test-lab/tools/check-stage.py P58.8F` and `python3 internal/test-lab/tools/check-stage.py P58.8G`. For product acceptance run `python3 internal/test-lab/tools/check-stage.py P58.8G --accept`. Read each missing ID and register the actual platform adapter in [p58_contract.py](../../../internal/test-lab/tools/p58_contract.py). A regression pass covers only its groups. |
| P58.9 | Follow [integration](../../../internal/docs/p58-9-integration.md). Verify 9A, collect fresh browser evidence and run `bun internal/test-lab/tools/p58-9-run-suites.ts` from root on the same candidate, then verify `p58-9b-l5.test.ts` and 9C readiness. Use `P58.9B --plan` and `P58.9C --plan` in the runner for the integration denominators. Run each with `--accept` at its checkpoint. The product, L5 preflight and final checks require 280, 286 and 304 platform results respectively. Collection refreshes private evidence. Keep external actions separately authorized. |

For 4C and 7B, run the applicable browser commands from root. Use `--list` for discovery only. Run real Safari serially on a prepared macOS host. Keep results distinct from WebKit.

```sh
(cd internal/test-lab && node_modules/.bin/playwright test -c p58-4c.playwright.config.ts)
(cd internal/test-lab/tests/browser && ../../node_modules/.bin/playwright test p58-7b.spec.ts --browser=all --workers=1)
bun internal/test-lab/tools/p58-4c-safari.ts --strict
bun internal/test-lab/tools/p58-7b-safari.ts --strict
```
